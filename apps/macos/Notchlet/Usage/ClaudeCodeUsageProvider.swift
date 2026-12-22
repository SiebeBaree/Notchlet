import Foundation
import os

/// Reads the OAuth token Claude Code stored at login (keychain, with
/// `.credentials.json` as fallback, then, for the default account, the one
/// Claude Desktop keeps for its Code tab) and calls the endpoint behind its
/// `/usage` screen. Claude Code rotates the token every 8 hours while it
/// runs; once it has expired, Notchlet refreshes it the way a second Claude
/// Code process would (`ClaudeCodeCredentialStore`). Desktop's token is
/// only ever read (`ClaudeDesktopTokenCache`).
///
/// One instance per account (`ClaudeCodeAccount`), each with its own
/// token, transcripts and settings.
///
/// The endpoint locks a token out for hours once it is asked too often, and
/// Claude Code asks it too, so Notchlet asks at most every 5 minutes and
/// first takes the answer Claude Code saved in `.claude.json` when that
/// is recent. Claude Code never asks for saved resets, so a few times a day
/// Notchlet asks itself anyway.
struct ClaudeCodeUsageProvider: HTTPUsageProvider {
    let claudeAccount: ClaudeCodeAccount
    let id: String
    let name: String
    let kind = "claude-code"
    let logoAssetName = "ClaudeLogo"
    let signInHint: String
    let minimumInterval: TimeInterval = 5 * 60

    static let keychainOption = AuthOption(id: "keychain", label: "Claude Code")
    static let fileOption = AuthOption(id: "file", label: "Credentials file")
    static let desktopOption = AuthOption(id: "desktop", label: "Claude Desktop")
    let authOptions: [AuthOption]
    let history: (any UsageHistorySource)?
    let secrets: (any SecretScanSource)?
    /// Which account reads shared transcripts and which links lead to the
    /// folder can change after launch.
    var setup: AnyHashable? { claudeAccount }
    var account: ProviderAccount? { claudeAccount.account }
    let statusPage: StatusPage? = .claude

    /// A found account is signed in by definition; the default one counts
    /// as soon as Claude Code or Claude Desktop has been used.
    var isInstalled: Bool {
        !claudeAccount.isDefault || CredentialSupport.homePathExists(".claude") || ClaudeDesktopTokenCache.isPresent
    }

    private nonisolated static let sessionDuration: TimeInterval = 5 * 3600
    private nonisolated static let weekDuration: TimeInterval = 7 * 24 * 3600

    private static let usageEndpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    private nonisolated static let resetsInterval: TimeInterval = 6 * 3600

    /// `cedar_ember` is the endpoint's name for saved resets, and undocumented.
    /// Refused, it stays out of the request until the resets are due again.
    var usageURL: URL {
        resetsRequest.withLock(\.isRefused)
            ? Self.usageEndpoint
            : Self.usageEndpoint.appending(queryItems: [URLQueryItem(name: "cedar_ember", value: "1")])
    }

    private nonisolated struct ResetsRequest {
        /// Not right at launch, so relaunching never adds a request.
        var dueAt = Date.now.addingTimeInterval(10 * 60)
        var isRefused = false
    }

    private let resetsRequest = OSAllocatedUnfairLock(initialState: ResetsRequest())
    private let store: ClaudeCodeCredentialStore
    private let desktop = ClaudeDesktopTokenCache.Reader()

    /// Desktop signs in one account, the one in the default folder.
    init(account: ClaudeCodeAccount = .default) {
        claudeAccount = account
        id = account.providerID
        name = account.name
        signInHint = account.isDefault
            ? "Run claude to sign in"
            : "Run CLAUDE_CONFIG_DIR=\(account.shellPath) claude to sign in"
        authOptions = account.isDefault
            ? [Self.keychainOption, Self.fileOption, Self.desktopOption]
            : [Self.keychainOption, Self.fileOption]
        history = account.transcriptDirectories.isEmpty
            ? nil : ClaudeCodeHistorySource(projectsDirectories: account.transcriptDirectories)
        secrets = account.transcriptDirectories.isEmpty
            ? nil : ClaudeCodeSecretSource(projectsDirectories: account.transcriptDirectories)
        store = ClaudeCodeCredentialStore(configDir: account.configDir, links: account.links)
    }

    /// Claude Code's saved answer belongs to its own login, so it stands in
    /// only for the options that read that login.
    func fetchUsage() async throws -> UsageSnapshot {
        let selection = ProviderAuthSettings.selection(for: id, options: authOptions)
        if resetsRequest.withLock({ $0.dueAt > .now }),
           let option = selection.resolve(authOptions).first, option != Self.desktopOption,
           let data = try? Data(contentsOf: claudeAccount.globalConfigURL),
           let saved = Self.savedUsage(fromConfig: data, authOptionID: option.id),
           saved.fetchedAt.timeIntervalSinceNow > -minimumInterval,
           // From before a limit reset, so what it says is over.
           saved.windows.allSatisfy({ $0.resetsAt.map { $0 > .now } ?? true })
        {
            return saved
        }
        resetsRequest.withLock { request in
            if request.dueAt <= .now {
                request = ResetsRequest(dueAt: .now.addingTimeInterval(Self.resetsInterval))
            }
        }
        return try await fetchFromEndpoint()
    }

    func simplifyRequest() -> Bool {
        resetsRequest.withLock { request in
            let wasAsking = !request.isRefused
            request.isRefused = true
            return wasAsking
        }
    }

    /// The `cachedUsageUtilization` Claude Code writes after each of its own
    /// usage requests, when it belongs to the account signed in there.
    nonisolated static func savedUsage(fromConfig data: Data, authOptionID: String) -> UsageSnapshot? {
        struct Config: Decodable {
            struct Account: Decodable {
                var accountUuid: String?
                var organizationType: String?
                var organizationRateLimitTier: String?
            }

            struct Saved: Decodable {
                var fetchedAtMs: Double
                var accountUuid: String?
                var utilization: UsageResponse
            }

            var oauthAccount: Account?
            var cachedUsageUtilization: Saved?
        }

        guard let config = try? decoder.decode(Config.self, from: data),
              let account = config.oauthAccount, let saved = config.cachedUsageUtilization,
              account.accountUuid != nil, saved.accountUuid == account.accountUuid
        else { return nil }
        let windows = windows(from: saved.utilization)
        guard !windows.isEmpty else { return nil }
        return UsageSnapshot(
            windows: windows,
            fetchedAt: Date(timeIntervalSince1970: saved.fetchedAtMs / 1000),
            authOptionID: authOptionID,
            // "claude_max" here is "max" in the credentials.
            plan: UsagePlan.claude(
                subscriptionType: account.organizationType.map { $0.replacingOccurrences(of: "claude_", with: "") },
                rateLimitTier: account.organizationRateLimitTier
            ),
            extraUsage: extraUsage(from: saved.utilization),
            accountKey: account.accountUuid.map(ProviderAccount.key)
        )
    }

    private struct Cached: Sendable {
        let optionID: String
        let accessToken: String
        let expiresAt: Date
        /// Desktop's token says nothing about the plan or the account.
        var plan: UsagePlan?
        var accountKey: String?
    }

    /// Reused until it expires or someone signs in to another account:
    /// every option's read spawns a process and a token lasts hours. A
    /// rejected request clears it.
    private let cache = OSAllocatedUnfairLock<Cached?>(initialState: nil)
    /// A refresh token the server rejected, skipped until Claude Code
    /// stores a different one.
    private let deadRefreshToken = OSAllocatedUnfairLock<String?>(initialState: nil)

    func authHeaders(for option: AuthOption) async throws -> [String: String] {
        let accountKey = option == Self.desktopOption
            ? nil
            : ClaudeCodeAccounts.oauthAccount(at: claudeAccount.globalConfigURL)?.accountUuid.map(ProviderAccount.key)
        if let cached = cache.withLock({ $0 }), cached.optionID == option.id, cached.accountKey == accountKey,
           cached.expiresAt > .now
        {
            return Self.headers(token: cached.accessToken)
        }
        if option.id == Self.desktopOption.id {
            guard let token = try await desktop.read() else {
                throw ProviderError.notAvailable(.signedOut)
            }
            guard token.expiresAt > .now else {
                throw ProviderError.notAvailable(.expired)
            }
            let fresh = Cached(optionID: option.id, accessToken: token.accessToken, expiresAt: token.expiresAt)
            cache.withLock { $0 = fresh }
            return Self.headers(token: token.accessToken)
        }
        let backend: ClaudeCodeCredentialStore.Backend = option.id == Self.fileOption.id ? .file : .keychain
        guard let stored = await store.read(backend),
              let credentials = ClaudeTokenRefresh.Credentials(json: stored.json)
        else {
            throw ProviderError.notAvailable(.signedOut)
        }
        let current = if credentials.isExpired() {
            try await refresh(backend, expired: credentials)
        } else {
            credentials
        }
        let fresh = Cached(
            optionID: option.id, accessToken: current.accessToken, expiresAt: current.expiresAt,
            plan: current.plan, accountKey: accountKey
        )
        cache.withLock { $0 = fresh }
        return Self.headers(token: current.accessToken)
    }

    /// The usage response never names the plan; the credentials do.
    func plan(from data: Data) -> UsagePlan? {
        cache.withLock { $0?.plan }
    }

    var accountKey: String? {
        cache.withLock { $0?.accountKey }
    }

    /// Detached so a cancelled poll cannot abandon it halfway: once the
    /// server has rotated the token, the write-back has to happen or Claude
    /// Code is left with a dead refresh token.
    private func refresh(
        _ backend: ClaudeCodeCredentialStore.Backend,
        expired: ClaudeTokenRefresh.Credentials
    ) async throws -> ClaudeTokenRefresh.Credentials {
        if let dead = deadRefreshToken.withLock({ $0 }), dead == expired.refreshToken {
            throw ProviderError.notAvailable(.expired)
        }
        let store = store
        let outcome = await Task.detached { await store.refreshIfExpired(backend) }.value
        switch outcome {
        case let .current(credentials):
            return credentials
        case .noCredentials:
            throw ProviderError.notAvailable(.signedOut)
        case let .cannotRefresh(deadToken):
            deadRefreshToken.withLock { $0 = deadToken }
            throw ProviderError.notAvailable(.expired)
        case .lockBusy, .failed:
            throw ProviderError.requestFailed
        }
    }

    func retryCredentialAccess() {
        desktop.retryAccess()
    }

    func forgetCredentials(for option: AuthOption) -> Bool {
        cache.withLock { cached in
            let hadCredentials = cached?.optionID == option.id
            cached = nil
            return hadCredentials
        }
    }

    private static func headers(token: String) -> [String: String] {
        [
            "Authorization": "Bearer \(token)",
            "anthropic-beta": "oauth-2025-04-20",
        ]
    }

    func parseWindows(from data: Data) throws -> [UsageWindow] {
        try Self.windows(from: Self.decoder.decode(UsageResponse.self, from: data))
    }

    /// Camel-case keys pass through untouched, so `~/.claude.json` decodes
    /// with it too.
    private nonisolated static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    /// The usage response, as the endpoint sends it and as Claude Code saves it.
    private nonisolated struct UsageResponse: Decodable {
        struct Limit: Decodable {
            struct Scope: Decodable {
                struct Model: Decodable { var displayName: String? }
                var model: Model?
            }

            var kind: String
            var percent: Double
            var resetsAt: String?
            var scope: Scope?
        }

        struct Spend: Decodable {
            struct Amount: Decodable {
                var amountMinor: Double
                var currency: String
                var exponent: Int
            }

            var enabled: Bool
            var used: Amount?
        }

        struct Resets: Decodable {
            struct Grant: Decodable {
                var resetsLeft: Int
                var paused: Bool
                var startsAt: String?
                var endsAt: String?
                var clears: [String]?
            }

            var eligible: Bool
            var grants: [Lossy<Grant>]
        }

        var limits: [Limit]
        var spend: Lossy<Spend>?
        var cedarEmber: Lossy<Resets>?
    }

    func extraUsage(from data: Data) -> ExtraUsage? {
        (try? Self.decoder.decode(UsageResponse.self, from: data)).flatMap(Self.extraUsage)
    }

    private nonisolated static func extraUsage(from response: UsageResponse) -> ExtraUsage? {
        guard let spend = response.spend?.value else { return nil }
        return ExtraUsage(
            isOn: spend.enabled,
            spent: spend.used.map {
                .init(amount: $0.amountMinor / pow(10, Double($0.exponent)), currency: $0.currency)
            }
        )
    }

    func savedResets(from data: Data) -> [SavedReset]? {
        guard !resetsRequest.withLock(\.isRefused) else { return nil }
        return Self.savedResets(from: data)
    }

    /// One entry per reset, a grant can hold several. A grant that is paused,
    /// not started, over or unreadable does not count.
    nonisolated static func savedResets(from data: Data, now: Date = .now) -> [SavedReset] {
        guard let response = try? decoder.decode(UsageResponse.self, from: data),
              let resets = response.cedarEmber?.value, resets.eligible
        else { return [] }
        return resets.grants.compactMap(\.value).flatMap { grant -> [SavedReset] in
            let startsAt = grant.startsAt.flatMap(UsageDate.parse)
            let endsAt = grant.endsAt.flatMap(UsageDate.parse)
            guard !grant.paused, 1 ... 50 ~= grant.resetsLeft,
                  (startsAt == nil) == (grant.startsAt == nil), (endsAt == nil) == (grant.endsAt == nil),
                  startsAt ?? now <= now
            else { return [] }
            let reset = SavedReset(windowIDs: (grant.clears ?? []).compactMap(windowID), expiresAt: endsAt)
            return reset.isUsable(at: now) ? Array(repeating: reset, count: grant.resetsLeft) : []
        }
    }

    /// "five_hour", "seven_day" and "seven_day_<model>" are the endpoint's
    /// names for the limits below.
    private nonisolated static func windowID(forCleared name: String) -> String? {
        switch name {
        case "five_hour": "session"
        case "seven_day": "weekly"
        default: name.hasPrefix("seven_day_") ? "weekly-\(name.dropFirst("seven_day_".count))" : nil
        }
    }

    /// The rolling session, the weekly all-models window and any
    /// model-scoped weekly window.
    private nonisolated static func windows(from response: UsageResponse) -> [UsageWindow] {
        response.limits.compactMap { limit in
            let resetsAt = limit.resetsAt.flatMap(UsageDate.parse)
            let usedFraction = min(max(limit.percent / 100, 0), 1)
            switch limit.kind {
            case "session":
                return UsageWindow(
                    id: "session",
                    label: UsageWindow.label(forDuration: sessionDuration),
                    duration: sessionDuration,
                    usedFraction: usedFraction,
                    resetsAt: resetsAt
                )
            case "weekly_all":
                return UsageWindow(
                    id: "weekly",
                    label: UsageWindow.label(forDuration: weekDuration),
                    duration: weekDuration,
                    usedFraction: usedFraction,
                    resetsAt: resetsAt
                )
            case "weekly_scoped":
                guard let model = limit.scope?.model?.displayName else { return nil }
                return UsageWindow(
                    id: "weekly-\(model.lowercased())",
                    label: model,
                    duration: weekDuration,
                    usedFraction: usedFraction,
                    resetsAt: resetsAt
                )
            default:
                return nil
            }
        }
    }
}
