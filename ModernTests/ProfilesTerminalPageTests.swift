//
//  ProfilesTerminalPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Terminal page, and the combo box the window's renderer
//  gained for it.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesTerminalPageTests: XCTestCase {
    private let guid = "ProfilesTerminalPageTests"

    private func makeModel(_ values: [String: Any] = [:]) -> ProfileModel {
        let model = ProfileModel(name: "ProfilesTerminalPageTests")!
        var profile: [String: Any] = [KEY_GUID: guid, KEY_NAME: "Terminal"]
        profile.merge(values) { _, new in new }
        model.addBookmark(profile)
        model.setDefaultByGuid(guid)
        return model
    }

    private func show(_ model: ProfileModel, page: SettingsPage = ProfilesTerminalPage()) -> SettingsPageViewController {
        XCTAssertEqual(page.define().validate(), [])
        let controller = SettingsPageViewController(page: page, profileModel: model)
        controller.select(profileGuid: guid)
        _ = controller.view
        return controller
    }

    private func profile(_ model: ProfileModel) throws -> [AnyHashable: Any] {
        try XCTUnwrap(model.bookmark(withGuid: guid))
    }

    private func set(_ value: Any, _ key: String, in model: ProfileModel, controller: SettingsPageViewController) throws {
        iTermProfilePreferences.setObject(value, forKey: key, inProfile: try profile(model), model: model)
        controller.form?.refresh(in: controller)
    }

    private func control<T>(_ controller: SettingsPageViewController, _ key: ProfileKey<T>) throws -> NSView {
        try XCTUnwrap(controller.form?.control(for: SettingReference(key)))
    }

    private func node(_ controller: SettingsPageViewController, _ id: String) throws -> NSView {
        try XCTUnwrap(controller.form?.control(forNodeIdentifier: id))
    }

    /// Unlimited scrollback blanks and disables the number of lines, which is kept.
    func testUnlimitedScrollback() throws {
        let model = makeModel([KEY_SCROLLBACK_LINES: 2000])
        let controller = show(model)
        let lines = try XCTUnwrap(try control(controller, ProfileKey<Int>.scrollbackLines) as? NSTextField)
        XCTAssertEqual(lines.stringValue, "2000")
        XCTAssertTrue(lines.isEnabled)
        try set(true, KEY_UNLIMITED_SCROLLBACK, in: model, controller: controller)
        XCTAssertEqual(lines.stringValue, "")
        XCTAssertFalse(lines.isEnabled)
        XCTAssertEqual(try profile(model)[KEY_SCROLLBACK_LINES] as? Int, 2000)
        // Unlimited is beside the number, in its row, with its own title.
        let unlimited = try XCTUnwrap(try control(controller, ProfileKey<Bool>.unlimitedScrollback) as? NSButton)
        XCTAssertEqual(unlimited.title, "Unlimited")
        XCTAssertTrue(unlimited.superview === lines.superview)
    }

    /// Scrollback lines are stored when editing ends: typing 5000 mustn't pass through 5, which
    /// open sessions would follow, losing their history.
    func testScrollbackLinesAreStoredWhenEditingEnds() throws {
        let model = makeModel([KEY_SCROLLBACK_LINES: 10000])
        let controller = show(model)
        let lines = try XCTUnwrap(try control(controller, ProfileKey<Int>.scrollbackLines) as? SettingsFormTextField)
        lines.stringValue = "5"
        lines.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: lines))
        XCTAssertEqual(try profile(model)[KEY_SCROLLBACK_LINES] as? Int, 10000)
        lines.stringValue = "5000"
        lines.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: lines))
        XCTAssertEqual(try profile(model)[KEY_SCROLLBACK_LINES] as? Int, 5000)
    }

    /// A number being typed is stored when the page's edits are committed (as when Settings
    /// closes), not lost.
    func testPendingScrollbackIsStoredOnCommit() throws {
        let model = makeModel([KEY_SCROLLBACK_LINES: 10000])
        let controller = show(model)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 700, height: 1200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
        }
        let lines = try XCTUnwrap(try control(controller, ProfileKey<Int>.scrollbackLines) as? SettingsFormTextField)
        XCTAssertTrue(window.makeFirstResponder(lines))
        lines.currentEditor()?.string = "4000"
        controller.commitPendingEdits()
        XCTAssertEqual(try profile(model)[KEY_SCROLLBACK_LINES] as? Int, 4000)
    }

    /// “A session may cause the window to resize” is the opposite of what's stored, and the
    /// unfocused-session choice under it needs it on.
    func testWindowResizingIsInverted() throws {
        let model = makeModel([KEY_DISABLE_WINDOW_RESIZING: false])
        let controller = show(model)
        let resize = try XCTUnwrap(try control(controller, ProfileKey<Bool>.disableWindowResizing) as? NSButton)
        let unfocused = try XCTUnwrap(try control(controller, ProfileKey<Bool>.disableWindowResizingByUnfocusedSessions) as? NSButton)
        XCTAssertEqual(resize.state, .on)
        XCTAssertTrue(unfocused.isEnabled)
        resize.performClick(nil)
        XCTAssertEqual(try profile(model)[KEY_DISABLE_WINDOW_RESIZING] as? Bool, true)
        XCTAssertFalse(unfocused.isEnabled)
    }

    /// Every encoding is offered, and the profile's is chosen.
    func testCharacterEncodings() throws {
        let controller = show(makeModel([KEY_CHARACTER_ENCODING: Int(String.Encoding.utf8.rawValue)]))
        let popup = try XCTUnwrap(try control(controller, ProfileKey<Int>.characterEncoding) as? NSPopUpButton)
        XCTAssertEqual(popup.numberOfItems, NSString.it_sortedAvailableStringEncodings().count)
        XCTAssertEqual(popup.selectedTag(), Int(String.Encoding.utf8.rawValue))
    }

    /// The terminal type is typed or chosen from suggestions, and stored as it's typed.
    func testTerminalTypeComboBox() throws {
        let model = makeModel([KEY_TERMINAL_TYPE: "xterm-256color"])
        let controller = show(model)
        let box = try XCTUnwrap(try control(controller, ProfileKey<String>.terminalType) as? SettingsFormComboBox)
        XCTAssertEqual(box.stringValue, "xterm-256color")
        XCTAssertEqual(box.numberOfItems, ProfilesTerminalPage.terminalTypes.count)
        box.stringValue = "screen"
        box.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: box))
        XCTAssertEqual(try profile(model)[KEY_TERMINAL_TYPE] as? String, "screen")
        // Choosing a suggestion stores it as the list closes.
        box.selectItem(withObjectValue: "rxvt")
        box.comboBoxWillDismiss(Notification(name: NSComboBox.willDismissNotification, object: box))
        XCTAssertEqual(try profile(model)[KEY_TERMINAL_TYPE] as? String, "rxvt")
    }

    /// A session's TERM and locale are set when it starts, so Edit Session can't change them.
    func testEditSessionCantChangeWhatsSetAtStart() throws {
        let context = FakeSettingsConditionContext()
        context.isEditingCurrentSession = true
        let form = SettingsFormRenderer(context: context).render(ProfilesTerminalPage().define())
        form.refresh(in: context)
        XCTAssertFalse(try XCTUnwrap(form.control(for: SettingReference(ProfileKey<String>.terminalType)) as? NSControl).isEnabled)
        // The locale is on Session.
        let session = SettingsFormRenderer(context: context).render(ProfilesSessionPage().define())
        session.refresh(in: context)
        XCTAssertFalse(try XCTUnwrap(session.control(for: SettingReference(ProfileKey<Int>.setLocalEnvironmentVars)) as? NSControl).isEnabled)
    }

    /// The summary says what the locale choice sets; only a custom locale has Change….
    func testLocaleSummary() throws {
        let model = makeModel([KEY_SET_LOCALE_VARS: Int(iTermSetLocalVarsMode.doNotSet.rawValue)])
        let controller = show(model, page: ProfilesSessionPage())
        let summary = try XCTUnwrap(try node(controller, "terminal.locale") as? LocaleSummary)
        XCTAssertEqual(summary.text, "$LANG will not be set.")
        XCTAssertFalse(summary.showsChangeButton)
        try set(Int(iTermSetLocalVarsMode.custom.rawValue), KEY_SET_LOCALE_VARS, in: model, controller: controller)
        XCTAssertTrue(summary.showsChangeButton)
        XCTAssertEqual(summary.text, "No locale selected.")
        try set("de_DE.UTF-8", KEY_CUSTOM_LOCALE, in: model, controller: controller)
        XCTAssertTrue(summary.text.hasPrefix("LANG=de_DE.UTF-8"))
    }

    /// The bell sound menu has the system alert, a file the profile names that isn't installed,
    /// and Other….
    func testBellSounds() throws {
        let controller = show(makeModel([KEY_BELL_SOUND: "/nonexistent/Ding.aiff"]))
        let bell = try XCTUnwrap(try node(controller, "terminal.bellSound") as? BellSoundPopUp)
        XCTAssertEqual(bell.titles.first, "System Alert Sound")
        XCTAssertEqual(bell.titles.last, "Other…")
        XCTAssertTrue(bell.titles.contains(iTermBellSound.displayName(forProfileValue: "/nonexistent/Ding.aiff")))
    }

    /// The alert filters are in a popover from Notification Center alerts, which they need on.
    func testAlertFilters() throws {
        let model = makeModel([KEY_BOOKMARK_USER_NOTIFICATIONS: false])
        let controller = show(model)
        let button = try XCTUnwrap(try node(controller, "terminal.filterAlerts") as? SettingsFormPopoverButton)
        XCTAssertFalse(button.isEnabled)
        let bellAlert = try control(controller, ProfileKey<Bool>.sendBellAlert)
        XCTAssertTrue(bellAlert.isDescendant(of: button.popoverContent))
        try set(true, KEY_BOOKMARK_USER_NOTIFICATIONS, in: model, controller: controller)
        XCTAssertTrue(button.isEnabled)
    }
}
