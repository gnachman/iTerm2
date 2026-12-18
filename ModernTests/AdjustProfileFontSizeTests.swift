//
//  AdjustProfileFontSizeTests.swift
//  ModernTests
//
//  With View > Size Changes Update Profile on, Make Text Bigger and Make Text
//  Smaller save the new size to the shared profile. For a browser session the
//  size is the page zoom, so a browser profile's Browser Zoom must be saved
//  along with the fonts. A terminal profile does not use the zoom, so its
//  Browser Zoom is left alone.
//

import XCTest
@testable import iTerm2SharedARC

final class AdjustProfileFontSizeTests: XCTestCase {
    private func browserProfile(browserZoom: Double?) -> [AnyHashable: Any] {
        var profile: [AnyHashable: Any] = [KEY_NORMAL_FONT: "Monaco 12",
                                           KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeBrowserValue]
        if let browserZoom {
            profile[KEY_BROWSER_ZOOM] = browserZoom
        }
        return profile
    }

    // One step bigger raises the saved zoom by 5 percent and the font by one point.
    func testGrowingByOneStepRaisesBrowserZoomByFive() throws {
        let grown = iTermAdjustFontSizeHelper.profile(browserProfile(browserZoom: 100), withFontSizeGrownBy: 1)
        let zoom = try XCTUnwrap(grown[KEY_BROWSER_ZOOM] as? NSNumber).doubleValue
        XCTAssertEqual(zoom, 105, accuracy: 0.001)
        XCTAssertEqual(grown[KEY_NORMAL_FONT] as? String, "Monaco 13")
    }

    // One step smaller lowers the saved zoom by 5 percent and the font by one point.
    func testShrinkingByOneStepLowersBrowserZoomByFive() throws {
        let grown = iTermAdjustFontSizeHelper.profile(browserProfile(browserZoom: 120), withFontSizeGrownBy: -1)
        let zoom = try XCTUnwrap(grown[KEY_BROWSER_ZOOM] as? NSNumber).doubleValue
        XCTAssertEqual(zoom, 115, accuracy: 0.001)
        XCTAssertEqual(grown[KEY_NORMAL_FONT] as? String, "Monaco 11")
    }

    // A browser profile that has no saved zoom starts from the default of 100 percent.
    func testGrowingAProfileWithoutZoomStartsFromTheDefault() throws {
        let grown = iTermAdjustFontSizeHelper.profile(browserProfile(browserZoom: nil), withFontSizeGrownBy: 1)
        let zoom = try XCTUnwrap(grown[KEY_BROWSER_ZOOM] as? NSNumber).doubleValue
        XCTAssertEqual(zoom, 105, accuracy: 0.001)
    }

    // A terminal profile gains no Browser Zoom; only its font grows.
    func testGrowingATerminalProfileSavesNoBrowserZoom() {
        let grown = iTermAdjustFontSizeHelper.profile([KEY_NORMAL_FONT: "Monaco 12"], withFontSizeGrownBy: 1)
        XCTAssertNil(grown[KEY_BROWSER_ZOOM])
        XCTAssertEqual(grown[KEY_NORMAL_FONT] as? String, "Monaco 13")
    }
}
