//
//  EditSessionGeneralPageTests.swift
//  ModernTests
//
//  Edit Session's own General page (EditSessionGeneralPage), and the title components menu and
//  profile actions it shares with the classic Edit Session panel.
//

import XCTest
@testable import iTerm2SharedARC

final class TitleComponentsMenuTests: XCTestCase {
    private func choose(_ tag: iTermTitleComponents, from original: iTermTitleComponents) -> iTermTitleComponents {
        iTermTitleComponents(rawValue: TitleComponentsMenu.components(afterChoosing: tag.rawValue,
                                                                      original: original.rawValue))
    }

    /// Names are radio buttons: choosing one turns the others off, and choosing the one that's on
    /// turns it off. Other components are left alone.
    func testNamesAreExclusive() {
        XCTAssertEqual(choose(.profileName, from: [.sessionName, .host]), [.profileName, .host])
        XCTAssertEqual(choose(.sessionName, from: [.sessionName, .host]), [.host])
        // The AI-generated name is a name too.
        XCTAssertEqual(choose(.AI, from: [.sessionName]), [.AI])
        XCTAssertEqual(choose(.sessionName, from: [.AI]), [.sessionName])
    }

    /// The job, or the job with its arguments, not both.
    func testJobOrCommandLine() {
        XCTAssertEqual(choose(.commandLine, from: [.job, .TTY]), [.commandLine, .TTY])
        XCTAssertEqual(choose(.job, from: [.commandLine]), [.job])
        XCTAssertEqual(choose(.host, from: [.job]), [.job, .host])
    }

    /// A script's title replaces every built-in component, and choosing one goes back to them.
    func testCustomIsAlone() {
        XCTAssertEqual(choose(.custom, from: [.job, .sessionName]), [.custom])
        XCTAssertEqual(choose(.job, from: [.custom]), [.job])
    }

    func testAIIsOfferedWhenEnabledOrChosen() {
        XCTAssertTrue(TitleComponentsMenu.shouldOfferAIComponent(settingEnabled: true, components: 0))
        XCTAssertTrue(TitleComponentsMenu.shouldOfferAIComponent(settingEnabled: false,
                                                                 components: iTermTitleComponents.AI.rawValue))
        XCTAssertFalse(TitleComponentsMenu.shouldOfferAIComponent(settingEnabled: false,
                                                                  components: iTermTitleComponents.job.rawValue))
    }
}

final class EditSessionProfileActionsTests: XCTestCase, iTermWarningHandler {
    private var savedWarningHandler: iTermWarningHandler?

    override func setUp() {
        super.setUp()
        savedWarningHandler = iTermWarning.warningHandler()
        iTermWarning.setWarningHandler(self)
    }

    override func tearDown() {
        iTermWarning.setWarningHandler(savedWarningHandler)
        super.tearDown()
    }

    /// Answers Replace.
    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        .alertFirstButtonReturn
    }

    /// Replace saves the profiles by flushing the model. It used to crash: it passed
    /// ProfileModel's rawData method itself, not the profiles, to user defaults.
    func testReplaceSavesTheProfiles() throws {
        let model = try XCTUnwrap(SaveRecordingProfileModel(name: "EditSessionProfileActionsTests"))
        model.addBookmark([KEY_GUID: "shared", KEY_NAME: "Shared", KEY_BADGE_FORMAT: "old"])
        model.savedGuids = []
        EditSessionProfileActions.copy(sessionProfile: [KEY_GUID: "session", KEY_NAME: "Session",
                                                        KEY_BADGE_FORMAT: "new"],
                                       toProfileWithGuid: "shared",
                                       window: nil,
                                       model: model)
        let replaced = try XCTUnwrap(model.bookmark(withGuid: "shared"))
        XCTAssertEqual(replaced[KEY_BADGE_FORMAT] as? String, "new")
        XCTAssertEqual(replaced[KEY_NAME] as? String, "Shared")
        XCTAssertEqual(model.savedGuids, [["shared"]], "It saves through the model")
        // And what it saved can be stored in user defaults.
        XCTAssertTrue(PropertyListSerialization.propertyList(model.rawData() as Any, isValidFor: .binary))
    }

    /// Copying a session's settings to a profile keeps the profile's name and guid, and leaves
    /// out what means something only for the session.
    func testCopiedProfile() throws {
        let source: [AnyHashable: Any] = [
            KEY_GUID: "session", KEY_NAME: "Session", KEY_ORIGINAL_GUID: "shared",
            KEY_SESSION_HOTKEY: ["keyCode": 1], KEY_BADGE_FORMAT: "badge",
            KEY_TRIGGERS: [["regex": "x", kTriggerPerformanceKey: [1]]],
        ]
        let destination: [AnyHashable: Any] = [KEY_GUID: "shared", KEY_NAME: "Shared", KEY_BADGE_FORMAT: "old"]
        let result = EditSessionProfileActions.profile(copying: source, to: destination)
        XCTAssertEqual(result[KEY_GUID] as? String, "shared")
        XCTAssertEqual(result[KEY_NAME] as? String, "Shared")
        XCTAssertEqual(result[KEY_BADGE_FORMAT] as? String, "badge")
        XCTAssertNil(result[KEY_ORIGINAL_GUID])
        XCTAssertNil(result[KEY_SESSION_HOTKEY])
        let triggers = try XCTUnwrap(result[KEY_TRIGGERS] as? [[AnyHashable: Any]])
        XCTAssertEqual(triggers.count, 1)
        XCTAssertEqual(triggers[0]["regex"] as? String, "x")
        XCTAssertNil(triggers[0][kTriggerPerformanceKey])
    }

    /// A session from a dynamic profile copied to an ordinary profile doesn't make it dynamic.
    func testCopyingDoesNotMakeAProfileDynamic() {
        let source: [AnyHashable: Any] = [
            KEY_GUID: "session",
            KEY_NAME: "Session",
            KEY_DYNAMIC_PROFILE: true,
            KEY_DYNAMIC_PROFILE_FILENAME: "/tmp/a.json",
            KEY_DYNAMIC_PROFILE_REWRITABLE: false,
            KEY_DYNAMIC_PROFILE_PARENT_NAME: "Parent",
            KEY_DYNAMIC_PROFILE_PARENT_GUID: "parent",
        ]
        let destination: [AnyHashable: Any] = [KEY_GUID: "shared", KEY_NAME: "Shared"]
        let result = EditSessionProfileActions.profile(copying: source, to: destination)
        for key in EditSessionProfileActions.dynamicProfileKeys {
            XCTAssertNil(result[key], key)
        }
    }

    /// A dynamic profile copied to keeps its own file and its rewritable flag.
    func testCopyingKeepsTheDestinationsDynamicKeys() {
        let source: [AnyHashable: Any] = [KEY_GUID: "session", KEY_NAME: "Session",
                                          KEY_DYNAMIC_PROFILE: true,
                                          KEY_DYNAMIC_PROFILE_FILENAME: "/tmp/a.json",
                                          KEY_DYNAMIC_PROFILE_REWRITABLE: false]
        let destination: [AnyHashable: Any] = [KEY_GUID: "shared", KEY_NAME: "Shared",
                                               KEY_DYNAMIC_PROFILE: true,
                                               KEY_DYNAMIC_PROFILE_FILENAME: "/tmp/b.json",
                                               KEY_DYNAMIC_PROFILE_REWRITABLE: true]
        let result = EditSessionProfileActions.profile(copying: source, to: destination)
        XCTAssertEqual(result[KEY_DYNAMIC_PROFILE] as? Bool, true)
        XCTAssertEqual(result[KEY_DYNAMIC_PROFILE_FILENAME] as? String, "/tmp/b.json")
        XCTAssertEqual(result[KEY_DYNAMIC_PROFILE_REWRITABLE] as? Bool, true)
    }
}

final class EditSessionGeneralPageTests: XCTestCase, iTermObject {
    private let nameSetting = SettingReference(ProfileKey<String>.name)
    private let tmuxPaneTitle = SettingReference(ProfileKey<String>.tmuxPaneTitle)
    private let components = SettingReference(ProfileKey<Int>.titleComponents)
    private let allowTitleSetting = SettingReference(ProfileKey<Bool>.allowTitleSetting)

    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    private func render(_ context: FakeSettingsConditionContext) -> (EditSessionGeneralPage, SettingsForm) {
        let page = EditSessionGeneralPage()
        let nodes = page.define()
        XCTAssertEqual(nodes.validate(), [])
        let form = SettingsFormRenderer(context: context).render(nodes)
        form.refresh(in: context)
        return (page, form)
    }

    private func context() -> FakeSettingsConditionContext {
        let context = FakeSettingsConditionContext()
        context.profileIdentifier = "EditSessionGeneralPageTests"
        context.values[nameSetting] = "Name"
        context.values[components] = Int(iTermTitleComponents.job.rawValue)
        context.values[allowTitleSetting] = true
        return context
    }

    private func type(_ text: String, in field: SettingsFormTextField) {
        field.stringValue = text
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    private func endEditing(_ field: SettingsFormTextField) {
        field.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
    }

    /// Typing a name stores it and puts the name in the title. Ending editing tells the session.
    func testSessionName() throws {
        let context = context()
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let field = try XCTUnwrap(form.control(forNodeIdentifier: "session.name") as? SettingsFormTextField)
        XCTAssertEqual(field.stringValue, "Name")
        XCTAssertNotNil(field.delegate as? iTermFunctionCallTextFieldDelegate, "Completes interpolated strings")

        var ended = [String?]()
        let token = NotificationCenter.default.addObserver(forName: NSNotification.Name(kProfileSessionNameDidEndEditing),
                                                           object: nil, queue: nil) { ended.append($0.object as? String) }
        defer { NotificationCenter.default.removeObserver(token) }
        type("Renamed", in: field)
        XCTAssertEqual(context.values[nameSetting] as? String, "Renamed")
        XCTAssertEqual(context.values[components] as? Int,
                       Int(iTermTitleComponents([.job, .sessionName]).rawValue))
        endEditing(field)
        XCTAssertEqual(ended, ["EditSessionGeneralPageTests"])
    }

    /// Typing saves the name (which reloads every session) at most every so often, and when
    /// editing ends.
    func testTypedNameIsSavedRateLimited() throws {
        let context = context()
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let field = try XCTUnwrap(form.control(forNodeIdentifier: "session.name") as? SettingsFormTextField)
        type("R", in: field)
        XCTAssertEqual(context.values[nameSetting] as? String, "R")
        type("Re", in: field)
        type("Ren", in: field)
        XCTAssertEqual(context.values[nameSetting] as? String, "R")
        XCTAssertEqual(field.stringValue, "Ren")
        form.refresh(in: context)
        XCTAssertEqual(field.stringValue, "Ren")
        endEditing(field)
        XCTAssertEqual(context.values[nameSetting] as? String, "Ren")
        XCTAssertEqual(context.values[components] as? Int,
                       Int(iTermTitleComponents([.job, .sessionName]).rawValue))
    }

    /// Leaving the page saves a name typed and not yet saved.
    func testLeavingThePageSavesTheTypedName() throws {
        let context = context()
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let field = try XCTUnwrap(form.control(forNodeIdentifier: "session.name") as? SettingsFormTextField)
        type("R", in: field)
        type("Re", in: field)
        page.commitPendingEdits(context: context)
        XCTAssertEqual(context.values[nameSetting] as? String, "Re")
    }

    /// A tmux session's name is its pane's title: shown, and set when editing ends (not with
    /// every keystroke, which would go to the server).
    func testTmuxSessionName() throws {
        let context = context()
        context.values[tmuxPaneTitle] = "Pane"
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let field = try XCTUnwrap(form.control(forNodeIdentifier: "session.name") as? SettingsFormTextField)
        XCTAssertEqual(field.stringValue, "Pane")
        // Being edited, so what's typed isn't replaced by the pane's title.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(form.view)
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertTrue(field.isBeingEdited)
        defer { window.close() }
        type("Renamed", in: field)
        XCTAssertEqual(field.stringValue, "Renamed")
        XCTAssertEqual(context.values[tmuxPaneTitle] as? String, "Pane")
        endEditing(field)
        XCTAssertEqual(context.values[tmuxPaneTitle] as? String, "Renamed")
    }

    /// The lock is on when programs can't rename the session.
    func testLock() throws {
        let context = context()
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let lock = try XCTUnwrap(form.control(forNodeIdentifier: "session.nameLock") as? SessionNameLockButton)
        XCTAssertEqual(lock.state, .off)
        lock.performClick(nil)
        XCTAssertEqual(context.values[allowTitleSetting] as? Bool, false)
        XCTAssertEqual(lock.state, .on)
        context.values[allowTitleSetting] = true
        form.refresh(in: context)
        XCTAssertEqual(lock.state, .off)
    }

    /// Terminal-only parts are hidden for a browser session.
    func testBrowserSessionHasNoTerminalParts() throws {
        let context = context()
        context.profileType = .browser
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        XCTAssertTrue(try XCTUnwrap(form.control(forNodeIdentifier: "session.nameLock")).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try XCTUnwrap(form.control(for: SettingReference(ProfileKey<String>.badgeText))).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try XCTUnwrap(form.control(for: SettingReference(ProfileKey<Bool>.preventAutomaticProfileSwitching))).isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(try XCTUnwrap(form.control(forNodeIdentifier: "session.name")).isHiddenOrHasHiddenAncestor)
    }

    /// The menu shows the chosen components with checkmarks and a sample title, and choosing one
    /// changes them as Profiles › General's does.
    func testTitleComponents() throws {
        let context = context()
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let popup = try XCTUnwrap(form.control(forNodeIdentifier: "session.titleComponents") as? TitleComponentsPopUpButton)
        let job = try XCTUnwrap(popup.menu?.items.first { $0.tag == Int(iTermTitleComponents.job.rawValue) })
        XCTAssertEqual(job.state, .on)
        XCTAssertEqual(popup.title, TitleComponentsMenu.previewTitle(components: iTermTitleComponents.job.rawValue))
        let commandLine = try XCTUnwrap(popup.menu?.items.firstIndex { $0.tag == Int(iTermTitleComponents.commandLine.rawValue) })
        popup.menu?.performActionForItem(at: commandLine)
        XCTAssertEqual(context.values[components] as? Int, Int(iTermTitleComponents.commandLine.rawValue))
        XCTAssertEqual(popup.menu?.items.first { $0.tag == Int(iTermTitleComponents.job.rawValue) }?.state, .off)
    }

    /// The window's title is the session's window's, not the profile's.
    func testWindowTitleIsTheSessionsWindows() throws {
        let sessionVariables = iTermVariables(context: .session, owner: self)
        let tabVariables = iTermVariables(context: .tab, owner: self)
        let windowVariables = iTermVariables(context: .window, owner: self)
        // As sessions and tabs link them (weakly, since a window's variables lead back to its
        // tab's).
        let scope = iTermVariableScope.newSessionScope(with: sessionVariables)
        scope.setValue(tabVariables, forVariableNamed: iTermVariableKeySessionTab, weak: true)
        iTermVariableScope.newTabScope(with: tabVariables).setValue(windowVariables,
                                                                   forVariableNamed: iTermVariableKeyTabWindow,
                                                                   weak: true)
        scope.tab?.window?.windowTitleOverrideFormat = "Before"

        let context = context()
        context.editedSession = SettingsEditedSession(scope: scope)
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form, scope, tabVariables, windowVariables)) {} }
        let field = try XCTUnwrap(form.control(forNodeIdentifier: "session.windowTitle") as? SettingsFormTextField)
        XCTAssertEqual(field.stringValue, "Before")
        type("After", in: field)
        XCTAssertEqual(scope.tab?.window?.windowTitleOverrideFormat, "After")
        type("", in: field)
        XCTAssertNil(scope.tab?.window?.windowTitleOverrideFormat)
    }

    /// Recording a hotkey stores it and tells a tmux session.
    /// The profile list has one column, so no header.
    func testProfileListHasNoHeader() throws {
        let (page, form) = render(context())
        defer { withExtendedLifetime((page, form)) {} }
        let chooser = try XCTUnwrap(form.control(forNodeIdentifier: "session.profile") as? EditSessionProfileChooser)
        XCTAssertNil(chooser.list.tableView().headerView)
    }

    func testHotkey() throws {
        let context = context()
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let field = try XCTUnwrap(form.control(forNodeIdentifier: "session.hotkey") as? SessionHotkeyField)
        var changed = [String?]()
        let token = NotificationCenter.default.addObserver(forName: NSNotification.Name(kProfileSessionHotkeyDidChange),
                                                           object: nil, queue: nil) { changed.append($0.object as? String) }
        defer { NotificationCenter.default.removeObserver(token) }
        let shortcut = iTermShortcut(keyCode: 0, hasKeyCode: true, modifiers: [.command, .option],
                                     characters: "a", charactersIgnoringModifiers: "a")
        field.input.shortcut = shortcut
        field.shortcutInputView(field.input, didReceiveKeyPress: nil)
        let stored = try XCTUnwrap(context.values[SettingReference(ProfileKey<[String: Any]>.sessionHotkey)] as? [AnyHashable: Any])
        XCTAssertEqual(iTermShortcut(dictionary: stored)?.stringValue, shortcut.stringValue)
        XCTAssertEqual(changed, ["EditSessionGeneralPageTests"])
    }

    /// Leaving the page or closing the window while the name is being edited finishes the edit:
    /// a tmux pane is renamed and the session told, once.
    func testLeavingThePageFinishesTheNameEdit() throws {
        let context = context()
        context.values[tmuxPaneTitle] = "Pane"
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let field = try XCTUnwrap(form.control(forNodeIdentifier: "session.name") as? SettingsFormTextField)
        var ended = 0
        let token = NotificationCenter.default.addObserver(forName: NSNotification.Name(kProfileSessionNameDidEndEditing),
                                                           object: nil, queue: nil) { _ in ended += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        page.commitPendingEdits(context: context)
        XCTAssertEqual(ended, 0, "Nothing was typed")
        type("Renamed", in: field)
        page.commitPendingEdits(context: context)
        XCTAssertEqual(context.values[tmuxPaneTitle] as? String, "Renamed")
        XCTAssertEqual(ended, 1)
        page.commitPendingEdits(context: context)
        XCTAssertEqual(ended, 1)
    }

    /// A tmux tab's title is its window's name, which changes when the server replies; until
    /// then, the field keeps what was typed.
    func testTmuxTabTitleKeepsWhatWasTypedUntilTheServerRenames() throws {
        let sessionVariables = iTermVariables(context: .session, owner: self)
        let tabVariables = iTermVariables(context: .tab, owner: self)
        let scope = iTermVariableScope.newSessionScope(with: sessionVariables)
        scope.setValue(tabVariables, forVariableNamed: iTermVariableKeySessionTab, weak: true)
        let tab = iTermVariableScope.newTabScope(with: tabVariables)
        tab.setValue("EditSessionGeneralPageTests.tab", forVariableNamed: iTermVariableKeyTabID)
        tab.setValue("old", forVariableNamed: iTermVariableKeyTabTmuxWindowName)

        let context = context()
        context.editedSession = SettingsEditedSession(scope: scope, isTmux: true)
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form, scope, tabVariables)) {} }
        let field = try XCTUnwrap(form.control(forNodeIdentifier: "session.tabTitle") as? SettingsFormTextField)
        XCTAssertEqual(field.stringValue, "old")
        type("new", in: field)
        endEditing(field)
        XCTAssertEqual(field.stringValue, "new")
        // The server renames the window.
        tab.setValue("new", forVariableNamed: iTermVariableKeyTabTmuxWindowName)
        form.refresh(in: context)
        XCTAssertEqual(field.stringValue, "new")
        // And later renames it again, from elsewhere.
        tab.setValue("other", forVariableNamed: iTermVariableKeyTabTmuxWindowName)
        form.refresh(in: context)
        XCTAssertEqual(field.stringValue, "other")
    }

    /// The tmux server chooses a window's name, but the field's text is saved as an interpolated
    /// string. Editing the name must not let its expressions call functions.
    func testTmuxWindowNameInTabTitleFieldCannotCallFunctions() throws {
        func fieldText(windowName: String, overrideFormat: String?) throws -> String {
            let scope = iTermVariableScope()
            let tabVariables = iTermVariables(context: .tab, owner: self)
            scope.add(iTermVariables(context: .session, owner: self), toScopeNamed: nil)
            scope.setValue(tabVariables, forVariableNamed: iTermVariableKeySessionTab, weak: true)
            let tab = try XCTUnwrap(scope.tab) as iTermVariableScope
            tab.setValue("tab-1", forVariableNamed: iTermVariableKeyTabID)
            tab.setValue(windowName, forVariableNamed: iTermVariableKeyTabTmuxWindowName)
            tab.setValue(overrideFormat, forVariableNamed: iTermVariableKeyTabTitleOverrideFormat)
            let context = context()
            context.editedSession = SettingsEditedSession(scope: scope, isTmux: true)
            let (page, form) = render(context)
            defer { withExtendedLifetime((page, form, scope, tabVariables)) {} }
            return try XCTUnwrap(form.control(forNodeIdentifier: "session.tabTitle") as? SettingsFormTextField).stringValue
        }
        XCTAssertEqual(try fieldText(windowName: "plain", overrideFormat: nil), "plain")
        XCTAssertEqual(try fieldText(windowName: #"\(f())"#, overrideFormat: nil), #"\!\(f())"#)
        XCTAssertEqual(try fieldText(windowName: #"\(f())"#, overrideFormat: #"\(g())"#), #"\!\(f())"#)
        XCTAssertEqual(try fieldText(windowName: #"\(f())"#, overrideFormat: #"\!\(f())"#), #"\!\(f())"#)
        // The user gave the tab this title, which also became the window's name.
        XCTAssertEqual(try fieldText(windowName: #"\(f())"#, overrideFormat: #"\(f())"#), #"\(f())"#)
    }

    /// A tmux pane's title comes from the server, or a program in the pane, but the field's text is
    /// saved as an interpolated string.
    func testTmuxPaneTitleInNameFieldCannotCallFunctions() throws {
        let context = context()
        context.values[nameSetting] = "Profile"
        context.values[tmuxPaneTitle] = #"\(f())"#
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let field = try XCTUnwrap(form.control(forNodeIdentifier: "session.name") as? SettingsFormTextField)
        XCTAssertEqual(field.stringValue, #"\!\(f())"#)
        type(field.stringValue + "x", in: field)
        endEditing(field)
        XCTAssertEqual(context.values[nameSetting] as? String, #"\!\(f())x"#)
        XCTAssertEqual(context.values[tmuxPaneTitle] as? String, #"\(f())x"#, "The pane's title is literal")
        form.refresh(in: context)
        XCTAssertEqual(field.stringValue, #"\!\(f())x"#)

        // A call that the user typed is allowed.
        type(#"\(g())"#, in: field)
        endEditing(field)
        XCTAssertEqual(context.values[nameSetting] as? String, #"\(g())"#)
        XCTAssertEqual(context.values[tmuxPaneTitle] as? String, #"\(g())"#)
        form.refresh(in: context)
        XCTAssertEqual(field.stringValue, #"\(g())"#)
    }

    /// Tabbing through a tmux session's name without typing leaves the pane's title alone (it
    /// would otherwise become the profile's name).
    func testEndingEditingWithoutTypingChangesNothing() throws {
        let context = context()
        context.values[tmuxPaneTitle] = "vim"
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let field = try XCTUnwrap(form.control(forNodeIdentifier: "session.name") as? SettingsFormTextField)
        var ended = 0
        let token = NotificationCenter.default.addObserver(forName: NSNotification.Name(kProfileSessionNameDidEndEditing),
                                                           object: nil, queue: nil) { _ in ended += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        endEditing(field)
        XCTAssertEqual(context.values[tmuxPaneTitle] as? String, "vim")
        XCTAssertEqual(ended, 0)
        // Typing, then leaving the page and the field's editing ending: finished once.
        type("Renamed", in: field)
        page.commitPendingEdits(context: context)
        endEditing(field)
        XCTAssertEqual(ended, 1)
    }

    /// A group's text fields (and the title menu) start at the same place, just after the widest
    /// of their titles, and reach the row's trailing edge (or the lock beside the name).
    func testFieldsLineUpAndStretch() throws {
        let context = context()
        context.values[SettingReference(GlobalKey<Int>.tabStyleWithAutomaticOption)] = Int(iTermPreferencesTabStyle.TAB_STYLE_MINIMAL.rawValue)
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 675, height: 2000))
        form.view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(form.view)
        NSLayoutConstraint.activate([
            form.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            form.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            form.view.topAnchor.constraint(equalTo: container.topAnchor),
        ])
        container.layoutSubtreeIfNeeded()
        func frame(_ view: NSView?) throws -> NSRect {
            let view = try XCTUnwrap(view)
            return view.convert(view.bounds, to: container)
        }
        let fields = [
            form.control(forNodeIdentifier: "session.name"),
            form.control(for: SettingReference(ProfileKey<String>.badgeText)),
            form.control(for: SettingReference(ProfileKey<String>.subtitle)),
            form.control(forNodeIdentifier: "session.titleComponents"),
            form.control(forNodeIdentifier: "session.tabTitle"),
            form.control(forNodeIdentifier: "session.windowTitle"),
        ]
        let frames = try fields.map(frame)
        for (index, other) in frames.enumerated() {
            XCTAssertEqual(other.minX, frames[0].minX, accuracy: 0.5, "field \(index)")
        }
        // Clear of the widest title, by the gap.
        // Where each title's text ends (its frame may be wider).
        let titleEnds = fields.compactMap { $0?.superview?.superview }.flatMap(\.subviews).compactMap { view -> CGFloat? in
            guard let label = view as? NSTextField, !label.isEditable, !label.isHidden, let cell = label.cell else {
                return nil
            }
            return label.convert(label.bounds, to: container).minX + cell.cellSize.width
        }
        XCTAssertEqual(titleEnds.count, fields.count)
        let widest = try XCTUnwrap(titleEnds.max())
        XCTAssertGreaterThanOrEqual(frames[0].minX, widest + 12)
        XCTAssertLessThan(frames[0].minX, widest + 24)
        // Wide: past the fixed width a lone field gets, and all the way to the row's end, the
        // pop-up menu too.
        XCTAssertGreaterThan(frames[1].width, SettingsFormRenderer.stringFieldWidth)
        for index in [2, 3, 4, 5] {
            XCTAssertEqual(frames[index].maxX, frames[1].maxX, accuracy: 0.5, "field \(index)")
        }
        // The name stops at its lock.
        let lock = try frame(form.control(forNodeIdentifier: "session.nameLock"))
        XCTAssertLessThanOrEqual(frames[0].maxX, lock.minX)
        XCTAssertGreaterThan(lock.minX, frames[0].minX)
    }

    /// The subtitle needs a tall enough tab bar; without one, a button offers it instead.
    func testSubtitle() throws {
        let style = SettingReference(GlobalKey<Int>.tabStyleWithAutomaticOption)
        let context = context()
        context.values[style] = Int(iTermPreferencesTabStyle.TAB_STYLE_MINIMAL.rawValue)
        context.values[SettingReference(ProfileKey<String>.subtitle)] = "Sub"
        let (page, form) = render(context)
        defer { withExtendedLifetime((page, form)) {} }
        let field = try XCTUnwrap(form.control(for: SettingReference(ProfileKey<String>.subtitle)) as? SettingsFormTextField)
        let request = try XCTUnwrap(form.control(forNodeIdentifier: "session.tallTabBarRequest"))
        XCTAssertEqual(field.stringValue, "Sub")
        XCTAssertNotNil(field.delegate as? iTermFunctionCallTextFieldDelegate)
        XCTAssertFalse(field.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(request.isHiddenOrHasHiddenAncestor)

        // Compact tabs need a tall tab bar: without one, Enable Tall Tab Bar brings the field.
        let originalHeight = iTermAdvancedSettingsModel.defaultTabBarHeight()
        defer { iTermAdvancedSettingsModel.setDefaultTabBarHeight(originalHeight) }
        iTermAdvancedSettingsModel.setDefaultTabBarHeight(24)
        context.values[style] = Int(iTermPreferencesTabStyle.TAB_STYLE_COMPACT.rawValue)
        form.refresh(in: context)
        XCTAssertTrue(field.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(request.isHiddenOrHasHiddenAncestor)
        var refreshed = 0
        let token = NotificationCenter.default.addObserver(forName: .refreshTerminal, object: nil, queue: nil) { _ in
            refreshed += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }
        try XCTUnwrap(request as? TallTabBarRequest).button.performClick(nil)
        XCTAssertEqual(iTermAdvancedSettingsModel.defaultTabBarHeight(), 28)
        XCTAssertEqual(refreshed, 1)
        form.refresh(in: context)
        XCTAssertFalse(field.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(request.isHiddenOrHasHiddenAncestor)
    }
}

/// Remembers the profiles in the model each time it's saved.
final class SaveRecordingProfileModel: ProfileModel {
    var savedGuids = [Set<String>]()

    override func flush() {
        savedGuids.append(Set(guids().compactMap { $0 as? String }))
        super.flush()
    }
}
