import Foundation

/// Whether a leaked key is also committed to the project its chat was
/// about, which is worse than a key in a chat: everyone with the
/// repository has it. Looks at the latest commit on this Mac and nowhere
/// else.
nonisolated enum SecretGitCheck {
    enum Result: Codable, Equatable, Sendable {
        /// The first file that has it, from the repository's name down.
        case found(file: String, others: Int)
        case notFound
        /// macOS will ask before Notchlet may look in this folder, so
        /// someone has to want it to.
        case needsAccess
        /// No chat, folder or repository left to look in.
        case impossible
    }

    /// Not `/usr/bin/git`: without the developer tools that one opens an
    /// installer.
    static let executable = [
        "/Library/Developer/CommandLineTools/usr/bin/git", "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
        "/opt/homebrew/bin/git", "/usr/local/bin/git",
    ].first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(filePath: $0) }

    /// A finding does not have the key anymore, so its line of the chat is
    /// scanned once more.
    @concurrent
    static func run(
        _ finding: SecretFinding, mayAsk: Bool,
        scan: @Sendable (SecretScanInput) async throws -> [SecretMatch]
    ) async throws -> Result {
        guard let git = executable, let chat = try chat(of: finding), let folder = chat.folder,
              let repository = Repository.containing(folder)
        else { return .impossible }
        guard mayAsk || !repository.isProtected else { return .needsAccess }
        let matches = try await scan(.text(chat.line))
        guard let secret = matches.first(where: { SecretFinding.id(of: $0.secret) == finding.id })?.secret
        else { return .impossible }
        let exit = try await ChildProcess.run(
            git,
            // The key goes through stdin, since anyone can list arguments.
            ["-C", repository.root.path, "-c", "core.fsmonitor=false", "grep",
             "--files-with-matches", "--fixed-strings", "--null", "--full-name", "-f", "-", "HEAD", "--", ":/"],
            input: Data(pattern(for: secret).utf8),
            background: true,
            // A partial clone would download what it is missing.
            environment: ["HOME": Repository.homeDirectory, "GIT_NO_LAZY_FETCH": "1", "GIT_OPTIONAL_LOCKS": "0"]
        )
        switch exit.status {
        case 0:
            let files = String(decoding: exit.output, as: UTF8.self).split(separator: "\0")
            guard let first = files.first else { return .notFound }
            return .found(file: "\(repository.name)/\(first.trimmingPrefix("HEAD:"))", others: files.count - 1)
        case 1:
            return .notFound
        default:
            return repository.isProtected ? .needsAccess : .impossible
        }
    }

    /// Git takes each line for a pattern of its own, and a private key has
    /// many, of which one is enough. The last of its full lines, since the
    /// first ones are the same in every key of that kind.
    static func pattern(for secret: String) -> String {
        let lines = secret.replacing("\\n", with: "\n").components(separatedBy: .newlines)
        let length = lines.map(\.count).max()
        return lines.last { $0.count == length } ?? secret
    }

    /// The line a key was found on and the folder the agent ran in by then:
    /// Claude Code names it on every line, Codex at the start and with each
    /// turn.
    private static func chat(of finding: SecretFinding) throws -> (line: Data, folder: String?)? {
        guard let location = finding.locations.first(where: {
            $0.file.map(FileManager.default.fileExists(atPath:)) ?? false
        }), let file = location.file else { return nil }
        let marker = LineMarker(#""cwd":"#)
        var number = 0
        var line: Data?
        var folder: String?
        try LineReader.forEachLine(in: URL(filePath: file), from: 0, limit: location.line) { data in
            number += 1
            if marker.isIn(data), let record = try? JSONDecoder().decode(Record.self, from: data) {
                folder = record.cwd ?? record.payload?.cwd ?? folder
            }
            if number == location.line {
                line = data.subdata(in: data.startIndex ..< data.endIndex)
            }
        }
        return line.map { ($0, folder) }
    }

    private struct Record: Decodable {
        struct Payload: Decodable {
            var cwd: String?
        }

        var cwd: String?
        var payload: Payload?
    }
}
