import Foundation

/// The betterleaks binary shipped next to the app binary;
/// `Scripts/fetch-betterleaks.sh` pins the version. Validation stays off:
/// the scanner never calls a vendor's API to test a key.
nonisolated enum Betterleaks {
    /// Nil without the vendored binary, and always on Intel: the helper
    /// ships as arm64 only.
    static let executable: URL? = {
        #if arch(x86_64)
            return nil
        #else
            guard let url = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "betterleaks"),
                  FileManager.default.isExecutableFile(atPath: url.path)
            else { return nil }
            return url
        #endif
    }()

    static var isAvailable: Bool { executable != nil }

    /// Noise on real transcripts, or public by design: Brave's rule is a
    /// bare `BSA` prefix and matched random strings, the curl header rule
    /// matches placeholders like YOUR_TOKEN, IBM's matched an ordinary
    /// word, Mapbox's public tokens are meant to be embedded client side, and
    /// base64-encoded JWTs cannot be checked for expiry. The false positive
    /// reports say what joins this list next. A rule betterleaks does not
    /// know fails every scan.
    static let disabledRules = [
        "brave-search-api-key",
        "curl-auth-header",
        "ibm-cloud-user-api-key",
        "jwt-base64",
        "mapbox-api-token",
    ]

    /// Lower confidence rules matched test fixtures far more than keys.
    private static let confidence = "high"
    static var rulesVersion: String { "2.0.3/\(confidence)/\(disabledRules.joined(separator: ","))" }
    private static let maxFileMegabytes = 256
    private static let timeout = Duration.seconds(600)

    enum ScanError: Error {
        case unavailable
        case failed(status: Int32)
        case timedOut
    }

    static func scan(_ input: SecretScanInput, executable: URL? = Self.executable) async throws -> [SecretMatch] {
        guard let executable else { throw ScanError.unavailable }
        switch input {
        case let .files(urls):
            var results: [SecretMatch] = []
            for paths in fileBatches(urls) {
                try Task.checkCancellation()
                let report = try await run(executable, fileArguments(paths) + options, input: nil)
                results += try matches(from: report)
            }
            return results
        case let .text(data):
            let report = try await run(executable, ["stdin"] + options, input: data)
            return try matches(from: report)
        }
    }

    /// What a pattern of our own matches in the files, compressed ones
    /// included. Not at background priority, since someone waits for it.
    static func matches(of pattern: String, keyword: String, in urls: [URL]) async throws -> [SecretMatch] {
        guard let executable else { throw ScanError.unavailable }
        let config = """
        [[rules]]
        id = "\(keyword)"
        regex = '''\(pattern)'''
        keywords = ["\(keyword)"]
        """
        var results: [SecretMatch] = []
        for paths in fileBatches(urls) {
            let report = try await run(
                executable, fileArguments(paths) + outputOptions, input: nil, background: false,
                allowsIncomplete: true, environment: ["BETTERLEAKS_CONFIG_TOML": config]
            )
            results += try matches(from: report)
        }
        return results
    }

    /// Stay below both Foundation's 4096-argument limit and macOS's
    /// argument byte limit, leaving room for options and the environment.
    static func fileBatches(_ urls: [URL]) -> [[String]] {
        var batches: [[String]] = []
        var batch: [String] = []
        var bytes = 0
        for url in urls {
            let path = url.path
            let size = path.utf8.count + 1
            if !batch.isEmpty, batch.count >= 256 || bytes + size > 128 * 1024 {
                batches.append(batch)
                batch = []
                bytes = 0
            }
            batch.append(path)
            bytes += size
        }
        if !batch.isEmpty {
            batches.append(batch)
        }
        return batches
    }

    private static func fileArguments(_ paths: [String]) -> [String] {
        ["fs"] + paths + ["--max-target-megabytes", String(maxFileMegabytes)]
    }

    private static let outputOptions = [
        "--silent", "--exit-code", "0", "--log-level", "error", "--output", "-",
        "--validate=false", "--analyze=false",
    ]

    private static let options: [String] = {
        var arguments = outputOptions + ["--confidence", confidence]
        for rule in disabledRules {
            arguments += ["--disable-rule", rule]
        }
        return arguments
    }()

    /// Line numbers are 1-based; the file is empty for piped input.
    static func matches(from report: Data) throws -> [SecretMatch] {
        try JSONDecoder().decode(Report.self, from: report).findings.map { finding in
            SecretMatch(
                ruleID: finding.ruleID,
                description: finding.description,
                secret: finding.match.value,
                file: finding.location.path.flatMap { $0.isEmpty ? nil : URL(filePath: $0) },
                line: finding.location.startLine
            )
        }
    }

    private struct Report: Decodable {
        var findings: [Finding]
    }

    private struct Finding: Decodable {
        struct Match: Decodable {
            var value: String
        }

        struct Location: Decodable {
            var path: String?
            var startLine: Int

            enum CodingKeys: String, CodingKey {
                case path
                case startLine = "start_line"
            }
        }

        var ruleID: String
        var description: String
        var match: Match
        var location: Location

        enum CodingKeys: String, CodingKey {
            case ruleID = "rule_id"
            case description, match, location
        }
    }

    /// The working directory is a temporary one so a `.betterleaks.toml`
    /// or ignore file of the user's never changes the rules, and the
    /// environment is minimal for the same reason. betterleaks exits with 1
    /// when it could not open a file, which `allowsIncomplete` accepts: Codex
    /// can move a thread after it was listed.
    private static func run(
        _ executable: URL, _ arguments: [String], input: Data?, background: Bool = true,
        allowsIncomplete: Bool = false, environment: [String: String] = [:]
    ) async throws -> Data {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let scan = Task {
            try await ChildProcess.run(
                executable,
                arguments,
                input: input,
                background: background,
                environment: ["HOME": home, "GOMAXPROCS": "2"].merging(environment) { $1 },
                currentDirectory: FileManager.default.temporaryDirectory
            )
        }
        let deadline = Task {
            // Time asleep does not count, betterleaks is suspended too.
            try await Task.sleep(for: timeout, clock: .suspending)
            scan.cancel()
        }
        defer { deadline.cancel() }
        let exit: ChildProcess.Exit
        do {
            exit = try await withTaskCancellationHandler { try await scan.value } onCancel: { scan.cancel() }
        } catch is CancellationError where !Task.isCancelled {
            throw ScanError.timedOut
        }
        guard exit.status == 0 || (allowsIncomplete && exit.status == 1) else {
            throw ScanError.failed(status: exit.status)
        }
        return exit.output
    }
}
