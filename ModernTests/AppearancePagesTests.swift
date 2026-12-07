//
//  AppearancePagesTests.swift
//  ModernTests
//
//  The new Settings window's Appearance › General, Windows, Tabs and Dimming pages.
//

import XCTest
@testable import iTerm2SharedARC

final class AppearancePagesTests: XCTestCase {
    private func render(_ page: SettingsPage, _ context: FakeSettingsConditionContext) -> SettingsForm {
        XCTAssertEqual(page.define().validate(), [], "\(type(of: page))")
        let form = SettingsFormRenderer(context: context).render(page.define())
        form.refresh(in: context)
        return form
    }

    func testPagesValidate() {
        for page in [AppearanceGeneralPage(), AppearanceWindowsPage(), AppearanceTabsPage(), AppearanceDimmingPage()] as [SettingsPage] {
            XCTAssertEqual(page.define().validate(), [], "\(type(of: page))")
        }
    }

    /// Out of the Dock, the menu bar icon is the only way back to Settings: shown checked and
    /// can't be turned off, and its text can be edited.
    func testMenuBarIconIsForcedWhileExcludedFromDock() throws {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Bool>.showMenuBarItem)] = false
        context.states = [AppearanceGeneralPage.menuBarIconIsForced]
        let form = render(AppearanceGeneralPage(), context)
        let checkbox = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Bool>.showMenuBarItem)) as? NSButton)
        XCTAssertFalse(checkbox.isEnabled)
        XCTAssertEqual(checkbox.state, .on)
        let text = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<String>.menuBarItemString)) as? NSControl)
        XCTAssertTrue(text.isEnabled)

        context.states = []
        form.refresh(in: context)
        XCTAssertTrue(checkbox.isEnabled)
        XCTAssertEqual(checkbox.state, .off)
        XCTAssertFalse(text.isEnabled, "Its text is for an icon that's shown")
    }

    /// “Show tab numbers” and the like are shown the right way round for settings that hide.
    func testInvertedCheckboxes() throws {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Bool>.hideTabNumber)] = true
        context.values[SettingReference(GlobalKey<Bool>.hideTab)] = false
        let form = render(AppearanceTabsPage(), context)
        XCTAssertEqual((form.control(for: SettingReference(GlobalKey<Bool>.hideTabNumber)) as? NSButton)?.state, .off)
        XCTAssertEqual((form.control(for: SettingReference(GlobalKey<Bool>.hideTab)) as? NSButton)?.state, .on)
        // The tab bar always shows, so the window never resizes for it.
        XCTAssertEqual((form.control(for: SettingReference(GlobalKey<Bool>.preserveWindowSizeWhenTabBarVisibilityChanges)) as? NSButton)?.isEnabled, false)
    }
}
