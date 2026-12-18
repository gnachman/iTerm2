import XCTest
@testable import it2core

/// A cookie in the environment may have been issued for single use and spent by another client in
/// the same session. When iTerm2 refuses it, it2 connects as if it had none.
final class EnvironmentCookieRetryTests: XCTestCase {
    func testEnvironmentCookieIsReportedAsSuch() throws {
        let outcome = try CookieAuth.getCredentials(localSocketPath: "/nonexistent",
                                                    environment: ["ITERM2_COOKIE": "c", "ITERM2_KEY": "k"],
                                                    connectIfTrusted: { XCTFail(); return false })
        XCTAssertEqual(outcome, .environment(cookie: "c", key: "k"))
    }

    func testRefusalRetriesIgnoringEnvironment() throws {
        var attempts: [Bool] = []
        var noted = false
        let result = try SocketChannel.retryingWithoutEnvironmentCookie(alreadyRefused: false,
                                                                        noteRefused: { noted = true }) { ignoring in
            attempts.append(ignoring)
            if !ignoring {
                throw SocketChannel.EnvironmentCookieRefused()
            }
            return "connected"
        }
        XCTAssertEqual(result, "connected")
        XCTAssertEqual(attempts, [false, true])
        XCTAssertTrue(noted)
    }

    func testAcceptedEnvironmentCookieIsNotRetried() throws {
        var attempts: [Bool] = []
        _ = try SocketChannel.retryingWithoutEnvironmentCookie(alreadyRefused: false,
                                                               noteRefused: { XCTFail() }) { ignoring in
            attempts.append(ignoring)
            return 0
        }
        XCTAssertEqual(attempts, [false])
    }

    func testOtherErrorsAreNotRetried() {
        var attempts: [Bool] = []
        XCTAssertThrowsError(try SocketChannel.retryingWithoutEnvironmentCookie(alreadyRefused: false,
                                                                                noteRefused: { XCTFail() }) { ignoring -> Int in
            attempts.append(ignoring)
            throw IT2Error.connectionError("socket gone")
        })
        XCTAssertEqual(attempts, [false])
    }

    func testAlreadyRefusedSkipsEnvironmentCookie() throws {
        var attempts: [Bool] = []
        _ = try SocketChannel.retryingWithoutEnvironmentCookie(alreadyRefused: true,
                                                               noteRefused: { XCTFail() }) { ignoring in
            attempts.append(ignoring)
            return 0
        }
        XCTAssertEqual(attempts, [true])
    }
}
