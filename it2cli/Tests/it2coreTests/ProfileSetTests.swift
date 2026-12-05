import XCTest
@testable import it2core

// Unit tests for the friendly profile-property spellings. These only exercise
// pure value conversions; they never talk to a running iTerm2.
final class ProfileSetTests: XCTestCase {
    func testBackgroundImageModeNamesMapToProfileValues() {
        // Raw values are the on-disk iTermBackgroundImageMode values and must
        // not change, or saved profiles would render their image differently.
        XCTAssertEqual(BackgroundImageModeArgument(rawValue: "stretch")?.profileValue, 0)
        XCTAssertEqual(BackgroundImageModeArgument(rawValue: "tile")?.profileValue, 1)
        XCTAssertEqual(BackgroundImageModeArgument(rawValue: "fill")?.profileValue, 2)
        XCTAssertEqual(BackgroundImageModeArgument(rawValue: "fit")?.profileValue, 3)
    }

    func testUnknownBackgroundImageModeIsRejected() {
        XCTAssertNil(BackgroundImageModeArgument(rawValue: "cover"))
        XCTAssertNil(BackgroundImageModeArgument(rawValue: ""))
    }

    func testParsesProfileSet() throws {
        let command = try IT2.parseAsRoot(
            ["profile", "set", "Default", "background-image-mode", "fill"])
        XCTAssertTrue(command is Profile.Set, "expected Profile.Set, got \(type(of: command))")
    }
}