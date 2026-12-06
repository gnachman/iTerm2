//
//  PTYSessionColorCacheDuringSetupTests.swift
//  ModernTests
//
//  PTYSession caches the badge color and the tab color when it loads a profile's colors, and
//  falls back to reading the profile when asked for one before that first load. Development
//  builds check every full profile reload for colors-scope keys read outside the colors load,
//  and they crash when they find one. A session whose title comes from a custom title function
//  evaluates its title while the first reload is setting up the session, before the colors load
//  has filled the cache. The new title updates the badge, the badge asks for its color, and the
//  fallback read of the profile must not count as a read outside the colors load.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionColorCacheDuringSetupTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture?

    override func tearDown() {
        fixture?.close()
        fixture = nil
        super.tearDown()
    }

    /// The default profile with its title taken from a custom title function that no running
    /// script provides.
    private func profileWithCustomTitleFunction() -> [AnyHashable: Any] {
        guard var profile = ProfileModel.sharedInstance().defaultBookmark() else {
            it_fatalError("No default profile")
        }
        profile[KEY_TITLE_COMPONENTS] = NSNumber(value: iTermTitleComponents.custom.rawValue)
        profile[KEY_TITLE_FUNC] = iTermTuple<NSString, NSString>(object: "Name and Badge",
                                                                  andObject: "com.iterm2.example.name-and-badge").plistValue
        return profile
    }

    /// Opening a window with this profile sets up a session, which runs the first full profile
    /// reload. Development builds assert during that reload that no colors-scope key such as
    /// Badge Color is read outside reloadColorsFromProfile:, so the test fails if setting up the
    /// session trips that assertion.
    func testSessionWithCustomTitleFunctionSetsUpWithoutColorsScopeLeak() {
        let profile = profileWithCustomTitleFunction()
        let fixture = TerminalWindowTestFixture(profile: profile)
        self.fixture = fixture
        guard let session = fixture.terminal.currentSession() else {
            XCTFail("The window has no session")
            return
        }
        let expected = iTermProfilePreferences.color(forKey: KEY_BADGE_COLOR,
                                                     dark: session.screen.colorMap.darkMode,
                                                     profile: profile)
        XCTAssertEqual(session.textViewBadgeColor(), expected)
    }
}
