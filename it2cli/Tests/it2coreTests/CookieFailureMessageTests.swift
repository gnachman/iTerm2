import Carbon
import XCTest
@testable import it2core

/// When a plain command gets no cookie and iTerm2 then refuses it, the error says why there was no
/// cookie, rather than suggesting the Python API is off.
final class CookieFailureMessageTests: XCTestCase {
    func testDeniedAutomationPointsToPrivacySettings() throws {
        let message = try XCTUnwrap(CookieAuth.failureMessage(error: OSStatus(errAEEventNotPermitted),
                                                              timeout: 120))
        XCTAssertTrue(message.contains("Privacy & Security > Automation"), message)
        XCTAssertFalse(message.contains("Python API"), message)
    }

    func testTimeoutSaysHowLongItWaited() throws {
        let message = try XCTUnwrap(CookieAuth.failureMessage(error: OSStatus(errAETimeout), timeout: 120))
        XCTAssertTrue(message.contains("120 seconds"), message)
    }

    func testOtherFailuresKeepTheUsualMessage() {
        XCTAssertNil(CookieAuth.failureMessage(error: OSStatus(procNotFound), timeout: 120))
    }
}
