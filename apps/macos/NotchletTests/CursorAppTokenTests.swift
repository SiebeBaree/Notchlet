import Foundation
@testable import Notchlet
import Testing

struct CursorAppTokenTests {
    /// A JWT with `sub` "auth0|user_123" expiring in 2100, sealed the way the
    /// app does it under the password below.
    private let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJhdXRoMHx1c2VyXzEyMyIsImV4cCI6NDEwMjQ0NDgwMH0.sig"
    private let sealed = """
    cursor-safe-storage:v1:djEwUq8jH4rci2yN+EOLd428qK8lhjfGTaq6SzyZtWe0vwhT5bZ2SxtvrHiCn3Jjan+40mkbnqLMZIENp+Q/2o1zYPcT\
    +MbQI8JWqU4+JVUOE9xQdBPzr3tuTLyFa2Kis0lHLxf4P8Eeb/SF3/FWALdx0Q==
    """
    private let password = "notchlet-test-password"

    @Test func sealedTokenOpensToTheJWTAndItsCookie() throws {
        let token = try #require(CursorAppToken.unseal(sealed, password: password))
        #expect(token == jwt)
        #expect(CursorUsageProvider.sessionCookie(token: token) == "WorkosCursorSessionToken=user_123%3A%3A\(jwt)")
    }

    @Test func wrongPasswordOrMalformedValueOpensToNothing() {
        #expect(CursorAppToken.unseal(sealed, password: "wrong") == nil)
        #expect(CursorAppToken.unseal("cursor-safe-storage:v1:not base64", password: password) == nil)
        #expect(CursorAppToken.unseal(jwt, password: password) == nil)
    }

    @Test func plaintextTokensNeverTouchTheKeychain() async throws {
        var reads = 0
        let reader = CursorAppToken.Reader(readPassword: {
            reads += 1
            return password
        })
        #expect(try await reader.token(from: jwt) == jwt)
        #expect(reads == 0)
    }

    @Test func thePasswordIsReadOnceAcrossRotations() async throws {
        var reads = 0
        let reader = CursorAppToken.Reader(readPassword: {
            reads += 1
            return password
        })
        #expect(try await reader.token(from: sealed) == jwt)
        #expect(try await reader.token(from: sealed) == jwt)
        #expect(reads == 1)
    }

    @Test func deniedAccessWaitsForAnExplicitRetry() async throws {
        var reads = 0
        let reader = CursorAppToken.Reader(readPassword: {
            reads += 1
            return reads == 1 ? nil : password
        })
        for _ in 0 ..< 2 {
            do {
                _ = try await reader.token(from: sealed)
                Issue.record("Expected paused Keychain access")
            } catch ProviderError.notAvailable(.keychainAccess) {} catch {
                Issue.record("Unexpected error: \(error)")
            }
        }
        #expect(reads == 1)
        reader.retryAccess()
        #expect(try await reader.token(from: sealed) == jwt)
        #expect(reads == 2)
    }
}
