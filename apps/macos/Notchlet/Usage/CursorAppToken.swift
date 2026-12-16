import Foundation

/// Recent Grok Build app versions (formerly Cursor; seen on 3.34) seal the
/// auth tokens at rest: when `cursor.storage.authTokenEncryptionAtRest` is on, the
/// `cursorAuth/accessToken` and `cursorAuth/refreshToken` values in its state
/// database are `cursor-safe-storage:v1:` followed by the base64 of an
/// Electron safeStorage blob, keyed by the "Cursor Safe Storage" keychain
/// item. Older installs, and launches where the app found no trustworthy
/// keychain, still store the bare JWT, so both forms are read.
enum CursorAppToken {
    nonisolated static let sealedPrefix = "cursor-safe-storage:v1:"
    nonisolated static let keychainService = "Cursor Safe Storage"
    nonisolated static let keychainAccount = "Cursor Key"

    nonisolated static func isSealed(_ stored: String) -> Bool {
        stored.hasPrefix(sealedPrefix)
    }

    /// Nil when the value is not sealed, not base64, or does not open with
    /// this password. A wrong key still yields valid padding about once in
    /// 256 tries, so anything but printable ASCII counts as not opening.
    nonisolated static func unseal(_ stored: String, password: String) -> String? {
        guard isSealed(stored),
              let sealed = Data(base64Encoded: String(stored.dropFirst(sealedPrefix.count))),
              let plaintext = ClaudeDesktopTokenCache.decrypt(sealed, password: password),
              !plaintext.isEmpty, plaintext.allSatisfy({ (0x21 ... 0x7E).contains($0) })
        else { return nil }
        return String(decoding: plaintext, as: UTF8.self)
    }

    /// Shared so the usage gauge and the history export ask for the
    /// keychain password once between them.
    static let shared = Reader()

    /// Session-only, like Claude Desktop's: the storage key is never copied
    /// to disk and the item's permissions are never changed. The app
    /// rotates the token under the same key, so only the password is kept;
    /// the stored value is opened afresh on every read. A denied or wrong
    /// key waits for an explicit retry instead of prompting on every fetch.
    @MainActor
    final class Reader {
        private let readPassword: () async -> String?
        private var password: String?
        private var pendingPassword: Task<String?, Never>?
        private var accessBlocked = false

        init(readPassword: @escaping () async -> String? = {
            await CredentialSupport.keychainString(service: keychainService, account: keychainAccount)
        }) {
            self.readPassword = readPassword
        }

        func retryAccess() {
            guard pendingPassword == nil, accessBlocked else { return }
            password = nil
            accessBlocked = false
        }

        /// The usable token for a value read from the state database. A
        /// plaintext value passes through without touching the keychain.
        func token(from stored: String) async throws -> String {
            guard CursorAppToken.isSealed(stored) else { return stored }
            guard !accessBlocked else { throw ProviderError.notAvailable(.keychainAccess) }
            if password == nil {
                // Refresh rescheduling must not cancel a permission dialog or
                // launch another read while the user is answering the first.
                if pendingPassword == nil {
                    pendingPassword = Task {
                        let value = await readPassword()
                        password = value
                        accessBlocked = value == nil
                        pendingPassword = nil
                        return value
                    }
                }
                _ = await pendingPassword?.value
            }
            guard let password, let token = CursorAppToken.unseal(stored, password: password) else {
                accessBlocked = true
                throw ProviderError.notAvailable(.keychainAccess)
            }
            return token
        }
    }
}
