import Foundation

/// Limits come from `agy usage --json`, the CLI's own quota call, which
/// spends nothing. Google's terms forbid other apps from using
/// Antigravity's sign-in, so its keychain item is never read and the CLI is
/// the only way in. Each run starts a large binary, hence the 10-minute
/// floor, and skips the log file agy otherwise writes per run and never
/// deletes.
struct AntigravityUsageProvider: UsageProvider {
    let id = "antigravity"
    let name = "Antigravity"
    let logoAssetName = "AntigravityLogo"
    let minimumInterval: TimeInterval = 10 * 60

    static let cliOption = AuthOption(id: "cli", label: "Antigravity CLI")
    let authOptions = [Self.cliOption]
    let history: (any UsageHistorySource)? = AntigravityHistorySource()

    var isInstalled: Bool {
        Self.executable() != nil
    }

    var signInHint: String {
        Self.executable() == nil ? "Install the Antigravity CLI" : "Run agy to sign in"
    }

    /// The installer puts agy in `~/.local/bin`; Homebrew in its prefix.
    private static func executable() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appending(path: ".local/bin/agy"),
            URL(filePath: "/opt/homebrew/bin/agy"),
            URL(filePath: "/usr/local/bin/agy"),
        ].first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    func fetchUsage() async throws -> UsageSnapshot {
        guard let executable = Self.executable() else {
            throw ProviderError.notAvailable(.signedOut)
        }
        let exit = try await Self.run(executable)
        guard exit.status == 0 else {
            // Signed out is exit 1 with "Please sign in to view account
            // usage" on stderr; anything else is worth a retry.
            let message = String(decoding: exit.errorOutput, as: UTF8.self)
            if message.localizedCaseInsensitiveContains("sign in") {
                throw ProviderError.notAvailable(.signedOut)
            }
            throw ProviderError.requestFailed
        }
        return try UsageSnapshot(
            windows: Self.windows(from: exit.output),
            fetchedAt: .now,
            authOptionID: Self.cliOption.id
        )
    }

    /// The call answers in about three seconds; a hung one is killed.
    private nonisolated static func run(_ executable: URL) async throws -> ChildProcess.Exit {
        let environment = ProcessInfo.processInfo.environment.merging(["AGY_CLI_DISABLE_AUTO_UPDATE": "true"]) { $1 }
        return try await withThrowingTaskGroup(of: ChildProcess.Exit?.self) { group in
            group.addTask {
                try await ChildProcess.run(
                    executable,
                    ["--log-file", "/dev/null", "usage", "--json"],
                    capturesErrors: true,
                    environment: environment,
                    currentDirectory: FileManager.default.temporaryDirectory
                )
            }
            group.addTask {
                try await Task.sleep(for: .seconds(20))
                return nil
            }
            defer { group.cancelAll() }
            guard let exit = try await group.next() ?? nil else {
                throw ProviderError.requestFailed
            }
            return exit
        }
    }

    /// Groups of models share a limit; a group can have a 5-hour and a
    /// weekly one. With one group the labels are plain ("Weekly"), with
    /// several they carry the group ("Gemini weekly"). A disabled limit or
    /// one counted in credits rather than a fraction is left out.
    nonisolated static func windows(from data: Data) throws -> [UsageWindow] {
        struct Response: Decodable {
            struct Command: Decodable {
                struct Usage: Decodable {
                    var groups: [Group]
                }

                var data: Usage
            }

            struct Group: Decodable {
                var name: String
                var buckets: [Bucket]
            }

            struct Bucket: Decodable {
                var id: String
                var window: String?
                var remainingFraction: Double?
                var resetTime: String?
                var disabled: Bool?
            }

            var status: String
            var command: Command
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let response = try decoder.decode(Response.self, from: data)
        guard response.status == "SUCCESS" else { throw ProviderError.requestFailed }

        let groups = response.command.data.groups.map { group in
            (name: group.name, limits: group.buckets.compactMap { bucket -> (Response.Bucket, TimeInterval, Double)? in
                guard bucket.disabled != true, let remaining = bucket.remainingFraction,
                      let duration = bucket.window.flatMap(duration(of:)) else { return nil }
                return (bucket, duration, remaining)
            })
        }.filter { !$0.limits.isEmpty }

        return groups.flatMap { group in
            group.limits.map { bucket, duration, remaining in
                let length = UsageWindow.label(forDuration: duration)
                return UsageWindow(
                    id: bucket.id,
                    label: groups.count == 1 ? length : "\(shortName(of: group.name)) \(length.lowercased())",
                    duration: duration,
                    usedFraction: min(max(1 - remaining, 0), 1),
                    // agy reports the Unix epoch for a limit not yet used.
                    resetsAt: bucket.resetTime.flatMap(UsageDate.parse)
                        .flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
                )
            }
        }
    }

    /// "weekly" today; "5h" and "7d" are the forms the CLI's other limits use.
    nonisolated static func duration(of window: String) -> TimeInterval? {
        let day: TimeInterval = 24 * 3600
        let value = window.lowercased()
        switch value {
        case "daily": return day
        case "weekly": return 7 * day
        case "monthly": return 30 * day
        default:
            guard let unit = value.last, let count = Double(value.dropLast()), count > 0 else { return nil }
            switch unit {
            case "h": return count * 3600
            case "d": return count * day
            case "w": return count * 7 * day
            default: return nil
            }
        }
    }

    /// "Gemini Models" reads as "Gemini" beside a limit.
    private nonisolated static func shortName(of group: String) -> String {
        for suffix in [" Models", " models"] where group.hasSuffix(suffix) {
            return String(group.dropLast(suffix.count))
        }
        return group
    }
}
