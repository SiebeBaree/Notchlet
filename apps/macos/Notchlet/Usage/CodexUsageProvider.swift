import Foundation
import os

/// Reads the tokens in an account's `auth.json` and calls the endpoint
/// behind the CLI's `/status` screen. Which windows exist is decided
/// server-side per plan (5h+weekly on Plus, weekly only on Pro, monthly on
/// Go), so durations and labels come from the response. Notchlet never
/// refreshes a token: OpenAI rejects a reused refresh token, so a refresh
/// behind the CLI's back could sign it out. Once one expired, Codex renews
/// it itself through `CodexAppServer`.
///
/// One instance per account (`CodexAccount`), each with its own token,
/// threads and settings.
struct CodexUsageProvider: HTTPUsageProvider {
    let codexAccount: CodexAccount
    let id: String
    let name: String
    let kind = "codex"
    let logoAssetName = "OpenAILogo"
    let usageURL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!
    let signInHint: String

    static let cliOption = AuthOption(id: "cli", label: "Codex CLI")
    let authOptions = [Self.cliOption]
    let history: (any UsageHistorySource)?
    let secrets: (any SecretScanSource)?
    /// Who signed in there and which thread folders it reads can change
    /// after launch.
    var setup: AnyHashable? { codexAccount }
    var account: ProviderAccount? { codexAccount.account }
    let statusPage: StatusPage? = .openAI

    init(account: CodexAccount = .default) {
        codexAccount = account
        id = account.providerID
        name = account.name
        signInHint = account.isDefault ? "Run codex login" : "Run CODEX_HOME=\(account.shellPath) codex login"
        history = account.threadRoots.isEmpty ? nil : CodexHistorySource(roots: account.threadRoots)
        secrets = account.threadRoots.isEmpty ? nil : CodexSecretSource(roots: account.threadRoots)
    }

    /// A found account is installed by definition.
    var isInstalled: Bool {
        !codexAccount.isDefault || FileManager.default.fileExists(atPath: codexAccount.home.path)
    }

    func fetchUsage() async throws -> UsageSnapshot {
        do {
            return try await addingResetExpiries(to: fetchFromEndpoint())
        } catch ProviderError.notAvailable(.expired) {
            guard let codex = CodexAppServer.executable() else { throw ProviderError.notAvailable(.expired) }
            let limits = try await CodexAppServer.limits(executable: codex, codexHome: codexAccount.home)
            return UsageSnapshot(
                windows: limits.windows,
                fetchedAt: .now,
                authOptionID: Self.cliOption.id,
                plan: UsagePlan.chatGPT(planType: limits.planType),
                savedResets: limits.savedResets,
                extraUsage: limits.extraUsage
            )
        }
    }

    private struct ResetDetails {
        let count: Int
        let readAt: Date
        let resets: [SavedReset]
    }

    private let resetDetails = OSAllocatedUnfairLock<ResetDetails?>(initialState: nil)

    /// The usage endpoint only counts saved resets and the one that lists
    /// them answers 429 most of the time. Codex itself knows when each
    /// expires, so it is asked when the count changes and once a day.
    private func addingResetExpiries(to snapshot: UsageSnapshot) async -> UsageSnapshot {
        guard let counted = snapshot.savedResets, !counted.isEmpty else { return snapshot }
        var snapshot = snapshot
        if let known = resetDetails.withLock({ $0 }), known.count == counted.count,
           known.readAt.timeIntervalSinceNow > -24 * 3600
        {
            snapshot.savedResets = known.resets
            return snapshot
        }
        if let codex = CodexAppServer.executable(),
           let limits = try? await CodexAppServer.limits(executable: codex, codexHome: codexAccount.home),
           let detailed = limits.savedResets, detailed.count == counted.count
        {
            snapshot.savedResets = detailed
        }
        let details = ResetDetails(count: counted.count, readAt: .now, resets: snapshot.savedResets ?? counted)
        resetDetails.withLock { $0 = details }
        return snapshot
    }

    func authHeaders(for option: AuthOption) throws -> [String: String] {
        struct Auth: Decodable {
            struct Tokens: Decodable {
                var accessToken: String
                var accountId: String?

                enum CodingKeys: String, CodingKey {
                    case accessToken = "access_token"
                    case accountId = "account_id"
                }
            }

            var tokens: Tokens
        }

        // An API-key login has no tokens object; the endpoint only answers
        // ChatGPT logins.
        guard let data = try? Data(contentsOf: codexAccount.authURL),
              let auth = try? JSONDecoder().decode(Auth.self, from: data)
        else {
            throw ProviderError.notAvailable(codexAccount.keepsLoginInKeychain ? .inKeychain : .signedOut)
        }
        guard let expiry = CredentialSupport.jwtExpiry(of: auth.tokens.accessToken), expiry > .now else {
            throw ProviderError.notAvailable(.expired)
        }
        var headers = ["Authorization": "Bearer \(auth.tokens.accessToken)"]
        if let accountId = auth.tokens.accountId {
            headers["ChatGPT-Account-Id"] = accountId
        }
        return headers
    }

    func plan(from data: Data) -> UsagePlan? {
        struct Response: Decodable { var planType: String? }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return UsagePlan.chatGPT(planType: (try? decoder.decode(Response.self, from: data))?.planType)
    }

    /// A saved Codex reset empties every limit.
    nonisolated static let resetWindowIDs = ["primary", "secondary"]

    func savedResets(from data: Data) -> [SavedReset]? {
        struct Response: Decodable {
            struct Resets: Decodable { var availableCount: Int }
            var rateLimitResetCredits: Resets?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let resets = (try? decoder.decode(Response.self, from: data))?.rateLimitResetCredits else { return nil }
        let count = min(max(resets.availableCount, 0), 50)
        return Array(repeating: SavedReset(windowIDs: Self.resetWindowIDs), count: count)
    }

    func extraUsage(from data: Data) -> ExtraUsage? {
        struct Response: Decodable {
            struct Credits: Decodable {
                var hasCredits: Bool
                var balance: String?
            }

            var credits: Credits?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return (try? decoder.decode(Response.self, from: data))?.credits.map {
            ExtraUsage(isOn: $0.hasCredits, creditsLeft: $0.balance.flatMap(Double.init))
        }
    }

    /// `rate_limit.primary_window` and `secondary_window`, either of which
    /// can be null.
    func parseWindows(from data: Data) throws -> [UsageWindow] {
        struct Response: Decodable {
            struct RateLimit: Decodable {
                var primaryWindow: Window?
                var secondaryWindow: Window?
            }

            struct Window: Decodable {
                var usedPercent: Double
                var limitWindowSeconds: TimeInterval?
                var resetAt: TimeInterval? // unix epoch seconds
            }

            var rateLimit: RateLimit?
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let rateLimit = try decoder.decode(Response.self, from: data).rateLimit

        func window(_ snapshot: Response.Window?, id: String, fallbackDuration: TimeInterval) -> UsageWindow? {
            guard let snapshot else { return nil }
            let duration = snapshot.limitWindowSeconds ?? fallbackDuration
            return UsageWindow(
                id: id,
                label: UsageWindow.label(forDuration: duration),
                duration: duration,
                usedFraction: min(max(snapshot.usedPercent / 100, 0), 1),
                resetsAt: snapshot.resetAt.map(Date.init(timeIntervalSince1970:))
            )
        }

        return [
            window(rateLimit?.primaryWindow, id: "primary", fallbackDuration: 5 * 3600),
            window(rateLimit?.secondaryWindow, id: "secondary", fallbackDuration: 7 * 24 * 3600),
        ].compactMap(\.self)
    }
}
