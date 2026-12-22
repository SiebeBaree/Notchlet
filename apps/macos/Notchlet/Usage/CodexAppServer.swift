import Foundation

/// Asks `codex app-server` for an account's limits, the way the Codex app
/// does. Codex renews an expired token before it asks, under its own lock,
/// so this is how an account idle for more than ten days comes back without
/// Notchlet ever touching the refresh token: OpenAI rejects one used twice.
/// Also the only one that knows when a saved reset expires. One run takes
/// about a second, so with a valid token it is only made for that: once a
/// day and when the number of resets changed.
nonisolated enum CodexAppServer {
    /// Where the installers put it. The npm package is a Node script, which
    /// finds Node beside it on the PATH set below.
    static func executable(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let paths = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
            + [".local/bin", ".bun/bin", ".npm-global/bin", ".volta/bin"]
            .map { home.appending(path: "\($0)/codex").path }
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        return URL(filePath: path)
    }

    struct Limits: Sendable {
        var windows: [UsageWindow]
        var planType: String?
        /// Nil when Codex only knows how many there are.
        var savedResets: [SavedReset]?
        var extraUsage: ExtraUsage?
    }

    /// Throws `.notAvailable(.expired)` when Codex could not renew the login.
    @concurrent
    static func limits(executable: URL, codexHome: URL, timeout: Duration = .seconds(20)) async throws -> Limits {
        let session = Session()
        var environment = ProcessInfo.processInfo.environment
        environment["CODEX_HOME"] = codexHome.path
        environment["PATH"] = "\(executable.deletingLastPathComponent().path):/usr/bin:/bin:/usr/sbin:/sbin"
        try session.start(executable, ["-s", "read-only", "-a", "never", "app-server"], environment: environment)
        defer { session.stop() }
        let reply = try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Data.self) { group in
                group.addTask { try await session.rateLimits() }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    session.stop()
                    throw ProviderError.requestFailed
                }
                defer { group.cancelAll() }
                guard let reply = try await group.next() else { throw ProviderError.requestFailed }
                return reply
            }
        } onCancel: {
            session.stop()
        }
        return try parse(reply)
    }

    /// The JSON-RPC reply to `account/rateLimits/read`: `rateLimits` mirrors
    /// the usage endpoint's two windows in minutes instead of seconds.
    static func parse(_ reply: Data) throws -> Limits {
        struct Reply: Decodable {
            struct Failure: Decodable { var message: String? }

            struct Result: Decodable {
                struct Snapshot: Decodable {
                    var primary: Window?
                    var secondary: Window?
                    var planType: String?
                    var credits: Credits?
                }

                struct Credits: Decodable {
                    var hasCredits: Bool
                    var balance: String?
                }

                struct Resets: Decodable {
                    struct Reset: Decodable {
                        var status: String
                        var expiresAt: TimeInterval?
                    }

                    var credits: [Reset]?
                }

                struct Window: Decodable {
                    var usedPercent: Double
                    var windowDurationMins: Double?
                    var resetsAt: TimeInterval?
                }

                var rateLimits: Snapshot
                var rateLimitResetCredits: Resets?
            }

            var result: Result?
            var error: Failure?
        }

        let decoded = try JSONDecoder().decode(Reply.self, from: reply)
        guard let limits = decoded.result?.rateLimits else {
            // Codex keeps the stale token when renewing fails, so the usage
            // read behind this reply is what reports it.
            let message = decoded.error?.message?.lowercased() ?? ""
            let signedOut = ["401", "unauthorized", "auth", "login", "sign in"].contains { message.contains($0) }
            throw signedOut ? ProviderError.notAvailable(.expired) : ProviderError.requestFailed
        }

        func window(_ snapshot: Reply.Result.Window?, id: String, fallback: TimeInterval) -> UsageWindow? {
            guard let snapshot else { return nil }
            let duration = snapshot.windowDurationMins.map { $0 * 60 } ?? fallback
            return UsageWindow(
                id: id,
                label: UsageWindow.label(forDuration: duration),
                duration: duration,
                usedFraction: min(max(snapshot.usedPercent / 100, 0), 1),
                resetsAt: snapshot.resetsAt.map(Date.init(timeIntervalSince1970:))
            )
        }

        // The same ids as the usage endpoint's windows, so notifications
        // already sent for a limit stay sent.
        return Limits(
            windows: [
                window(limits.primary, id: "primary", fallback: 5 * 3600),
                window(limits.secondary, id: "secondary", fallback: 7 * 24 * 3600),
            ].compactMap(\.self),
            planType: limits.planType,
            savedResets: decoded.result?.rateLimitResetCredits?.credits?
                .filter { $0.status == "available" }
                .map {
                    SavedReset(
                        windowIDs: CodexUsageProvider.resetWindowIDs,
                        expiresAt: $0.expiresAt.map(Date.init(timeIntervalSince1970:))
                    )
                },
            extraUsage: limits.credits.map {
                ExtraUsage(isOn: $0.hasCredits, creditsLeft: $0.balance.flatMap(Double.init))
            }
        )
    }

    /// `Process` is not Sendable; this carries one across the timeout
    /// task. The app-server quits when stdin closes, before it answers, so
    /// stdin stays open until the reply is in.
    private final class Session: @unchecked Sendable {
        private let process = Process()
        private let input = Pipe()
        private let output = Pipe()
        private let lock = NSLock()
        private var stopped = false

        func start(_ executable: URL, _ arguments: [String], environment: [String: String]) throws {
            process.executableURL = executable
            process.arguments = arguments
            process.environment = environment
            process.currentDirectoryURL = FileManager.default.temporaryDirectory
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            // A child that exits during a write must not take the app down
            // with SIGPIPE.
            guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            try lock.withLock { try process.run() }
        }

        func rateLimits() async throws -> Data {
            var lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
            try send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"notchlet","version":"1"}}}"#)
            _ = try await reply(to: 1, from: &lines)
            try send(#"{"method":"initialized","params":{}}"#)
            try send(#"{"id":2,"method":"account/rateLimits/read","params":{}}"#)
            return try await reply(to: 2, from: &lines)
        }

        /// Notifications arrive between replies and are skipped.
        private func reply(
            to id: Int, from lines: inout AsyncLineSequence<FileHandle.AsyncBytes>.AsyncIterator
        ) async throws -> Data {
            struct Envelope: Decodable { var id: Int? }
            while let line = try await lines.next() {
                let data = Data(line.utf8)
                if (try? JSONDecoder().decode(Envelope.self, from: data))?.id == id {
                    return data
                }
            }
            throw ProviderError.requestFailed
        }

        private func send(_ message: String) throws {
            try input.fileHandleForWriting.write(contentsOf: Data((message + "\n").utf8))
        }

        func stop() {
            lock.withLock {
                guard !stopped else { return }
                stopped = true
                if process.isRunning {
                    process.terminate()
                }
                try? input.fileHandleForWriting.close()
            }
        }
    }
}
