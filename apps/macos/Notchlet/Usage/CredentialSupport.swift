import Foundation

/// Reading CLI credentials: home directory files, keychain items and JWT
/// claims. SQLite databases too, which only the history reads.
enum CredentialSupport {
    /// Paths are relative to the home directory. Providers use this to tell
    /// whether their CLI is installed.
    static func homePathExists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: homeURL(relativePath).path)
    }

    static func homeJSON<T: Decodable>(_ relativePath: String) -> T? {
        guard let data = try? Data(contentsOf: homeURL(relativePath)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func homeURL(_ relativePath: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: relativePath)
    }

    /// CLI-created items can trust this tool across token rotation. Items
    /// owned by desktop apps can still require macOS permission.
    static func keychainData(service: String, account: String? = nil) async -> Data? {
        var arguments = ["find-generic-password", "-s", service]
        if let account {
            arguments += ["-a", account]
        }
        guard let output = await run(security, arguments + ["-w"]) else { return nil }
        return decodeKeychainOutput(output)
    }

    static func keychainJSON<T: Decodable>(service: String) async -> T? {
        guard let data = await keychainData(service: service) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func keychainString(service: String, account: String) async -> String? {
        guard let data = await keychainData(service: service, account: account) else { return nil }
        let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// `security -w` prints the payload as text, or as `0x…` hex when it is
    /// not plain text. Either way this yields the stored bytes.
    static func decodeKeychainOutput(_ output: Data) -> Data {
        let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("0x") else { return Data(text.utf8) }
        let hex = text.dropFirst(2).prefix { $0.isHexDigit }
        return data(fromHex: String(hex))
    }

    /// The command goes in on stdin with the value hex-encoded, the way
    /// Claude Code writes its own item, so nothing secret appears in an
    /// argument list. A name that could break the quoting is refused rather
    /// than escaped by guesswork.
    static func writeKeychainItem(service: String, account: String, value: Data) async -> Bool {
        guard isPlainKeychainName(service), isPlainKeychainName(account) else { return false }
        let hex = value.map { String(format: "%02x", $0) }.joined()
        let command = "add-generic-password -U -a \"\(account)\" -s \"\(service)\" -X \"\(hex)\"\n"
        return await run(security, ["-i"], input: Data(command.utf8)) != nil
    }

    static func isPlainKeychainName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains { $0 == "\"" || $0 == "\\" || $0.isNewline }
    }

    /// An item that is already gone counts as removed; a locked keychain
    /// does not.
    static func deleteKeychainItem(service: String, account: String) async -> Bool {
        let itemNotFound: Int32 = 44
        guard let exit = try? await ChildProcess.run(
            security,
            ["delete-generic-password", "-s", service, "-a", account]
        )
        else { return false }
        return exit.status == 0 || exit.status == itemNotFound
    }

    /// The JSON array `/usr/bin/sqlite3 -json` prints, empty when nothing
    /// matches, nil when the database could not be read. Read-only, so the
    /// app's database is never touched.
    ///
    /// With the app closed, a WAL-mode database has no `-shm` sidecar and a
    /// read-only connection cannot create one, so SQLite refuses to open
    /// it; the retry with `immutable=1` skips locking, which is safe exactly
    /// when no `-wal` file exists.
    static func sqliteRows(path: URL, sql: String) async -> Data? {
        let options = ["-batch", "-readonly", "-cmd", ".timeout 1000", "-json"]
        var output = await run(sqlite3, options + [path.path, sql])
        if output == nil, !FileManager.default.fileExists(atPath: path.path + "-wal"),
           let encoded = path.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        {
            output = await run(sqlite3, options + ["file:\(encoded)?immutable=1", sql])
        }
        return output
    }

    /// Bytes from a hex string as `hex()` prints it; empty when malformed
    /// (non-hex digits or an odd digit count).
    static func data(fromHex hex: String) -> Data {
        guard hex.count % 2 == 0 else { return Data() }
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) {
            guard let byte = UInt8(hex[index ..< next], radix: 16) else { return Data() }
            data.append(byte)
            index = next
        }
        return data
    }

    private static let security = URL(filePath: "/usr/bin/security")
    private static let sqlite3 = URL(filePath: "/usr/bin/sqlite3")

    /// The tool's standard output when it exits cleanly.
    private static func run(_ tool: URL, _ arguments: [String], input: Data? = nil) async -> Data? {
        guard let exit = try? await ChildProcess.run(tool, arguments, input: input),
              exit.status == 0 else { return nil }
        return exit.output
    }

    /// Unverified: the server does the real validation.
    nonisolated static func jwtExpiry(of token: String) -> Date? {
        guard let exp = jwtClaims(of: token)?["exp"] as? TimeInterval else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    nonisolated static func jwtClaims(of token: String) -> [String: Any]? {
        let segments = token.split(separator: ".")
        guard segments.count == 3 else { return nil }
        var base64 = segments[1]
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}
