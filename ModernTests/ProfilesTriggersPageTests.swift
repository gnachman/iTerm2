//
//  ProfilesTriggersPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Triggers page.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesTriggersPageTests: XCTestCase {
    private let guid = "ProfilesTriggersPageTests"

    private func makeModel(_ values: [String: Any] = [:]) -> ProfileModel {
        let model = ProfileModel(name: "ProfilesTriggersPageTests")!
        var profile: [String: Any] = [KEY_GUID: guid, KEY_NAME: "Triggers"]
        profile.merge(values) { _, new in new }
        model.addBookmark(profile)
        model.setDefaultByGuid(guid)
        return model
    }

    private func show(_ model: ProfileModel) throws -> (SettingsPageViewController, TriggersEditor) {
        XCTAssertEqual(ProfilesTriggersPage().define().validate(), [])
        let controller = SettingsPageViewController(page: ProfilesTriggersPage(), profileModel: model)
        controller.select(profileGuid: guid)
        _ = controller.view
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "triggers.editor") as? TriggersEditor)
        return (controller, editor)
    }

    /// The classic panel is in the page, without its Close button, showing the triggers above
    /// the one selected.
    func testPanelIsInThePage() throws {
        let (controller, editor) = try show(makeModel())
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 1200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        XCTAssertNotNil(editor.triggerController)
        XCTAssertTrue(editor.triggerController?.hostWindow === window, "Its sheets and alerts go to the page's window")
        func all(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap(all)
        }
        let views = all(editor)
        XCTAssertNil(views.compactMap { $0 as? NSSplitView }.first, "Stacked, not side by side")
        let close = views.compactMap { $0 as? NSButton }.first { $0.action == NSSelectorFromString("closeTriggersSheet:") }
        XCTAssertTrue(close?.isHidden ?? true)
    }

    /// Each change is stored as it's made.
    func testChangesAreStored() throws {
        let model = makeModel()
        let (controller, editor) = try show(model)
        defer {
            withExtendedLifetime(controller) {}
        }
        let trigger: [String: Any] = ["regex": "error", "action": "BellTrigger", "parameter": ""]
        editor.triggerChanged(try XCTUnwrap(editor.triggerController), newValue: [trigger])
        let stored = try XCTUnwrap(model.bookmark(withGuid: guid)?[KEY_TRIGGERS] as? [[String: Any]])
        XCTAssertEqual(stored.first?["regex"] as? String, "error")
        editor.triggerSetUseInterpolatedStrings(true)
        XCTAssertEqual(model.bookmark(withGuid: guid)?[KEY_TRIGGERS_USE_INTERPOLATED_STRINGS] as? Bool, true)
    }

    /// What's typed is saved at once, so quitting mid-edit keeps it, but sessions get it at
    /// most every few seconds and when the edit ends, so they don't reload on every keystroke.
    func testTypingIsSavedAtOnceAndReachesSessionsAtMostEveryFewSeconds() throws {
        let model = try XCTUnwrap(FlushCountingProfileModel(name: "ProfilesTriggersPageTests"))
        model.addBookmark([KEY_GUID: guid, KEY_NAME: "Triggers"])
        model.setDefaultByGuid(guid)
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Other"])
        let (controller, editor) = try show(model)
        var scheduled = [(delay: TimeInterval, block: () -> Void)]()
        controller.scheduleDeferredCommit = { delay, block in
            scheduled.append((delay, block))
        }
        editor.currentEventType = { .keyDown }
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 1200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        var reloads = 0
        let observer = NotificationCenter.default.addObserver(forName: NSNotification.Name(kReloadAllProfiles),
                                                              object: nil, queue: nil) { _ in reloads += 1 }
        defer {
            NotificationCenter.default.removeObserver(observer)
        }
        // Stands in for one of the panel's fields (a regex, a parameter) being typed in.
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        editor.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        let controllerOfPanel = try XCTUnwrap(editor.triggerController)
        model.flushes = 0
        editor.triggerChanged(controllerOfPanel, newValue: [["regex": ".", "action": "BellTrigger", "parameter": ""]])
        editor.triggerChanged(controllerOfPanel, newValue: [["regex": ".*foo", "action": "BellTrigger", "parameter": ""]])
        XCTAssertEqual(model.flushes, 2, "Each keystroke is saved")
        XCTAssertEqual(reloads, 0, "Sessions don't reload on every keystroke")
        XCTAssertEqual(scheduled.count, 1, "One reload is due for both")
        let delay = try XCTUnwrap(scheduled.first?.delay)
        XCTAssertGreaterThanOrEqual(delay, 2)
        XCTAssertLessThanOrEqual(delay, 5)
        let stored = try XCTUnwrap(model.bookmark(withGuid: guid)?[KEY_TRIGGERS] as? [[String: Any]])
        XCTAssertEqual(stored.first?["regex"] as? String, ".*foo")
        scheduled[0].block()
        XCTAssertEqual(reloads, 1, "Sessions get it a few seconds later, though the field keeps focus")

        // Ending the edit gives sessions what was typed at once.
        editor.triggerChanged(controllerOfPanel, newValue: [["regex": ".*fooo", "action": "BellTrigger", "parameter": ""]])
        XCTAssertEqual(scheduled.count, 2)
        window.makeFirstResponder(nil)
        XCTAssertEqual(reloads, 2)
        scheduled[1].block()
        XCTAssertEqual(reloads, 2, "Nothing is left to give them")

        // Choosing another profile while typing gives sessions the edit too.
        XCTAssertTrue(window.makeFirstResponder(field))
        editor.triggerChanged(controllerOfPanel, newValue: [["regex": "bar", "action": "BellTrigger", "parameter": ""]])
        XCTAssertEqual(reloads, 2)
        controller.select(profileGuid: "other")
        XCTAssertEqual(reloads, 3)
    }

    /// Leaving Settings for a terminal while a trigger field keeps focus gives sessions what was
    /// typed at once, so it can be tried there.
    func testWindowResigningKeyGivesSessionsWhatWasTyped() throws {
        let model = makeModel()
        let (controller, editor) = try show(model)
        controller.scheduleDeferredCommit = { _, _ in }
        editor.currentEventType = { .keyDown }
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 1200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        var reloads = 0
        let observer = NotificationCenter.default.addObserver(forName: NSNotification.Name(kReloadAllProfiles),
                                                              object: nil, queue: nil) { _ in reloads += 1 }
        defer {
            NotificationCenter.default.removeObserver(observer)
        }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        editor.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        editor.triggerChanged(try XCTUnwrap(editor.triggerController),
                              newValue: [["regex": "foo", "action": "BellTrigger", "parameter": ""]])
        XCTAssertEqual(reloads, 0)
        // Another window's resigning key is no reason.
        let other = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: other)
        XCTAssertEqual(reloads, 0)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertEqual(reloads, 1)
    }

    /// A change made other than by typing (a checkbox, a menu) goes to sessions right away, even
    /// while a field keeps focus, since buttons and menus don't take it.
    func testClickingGoesToSessionsAtOnceWhileAFieldHasFocus() throws {
        let model = makeModel()
        let (controller, editor) = try show(model)
        controller.scheduleDeferredCommit = { _, _ in }
        editor.currentEventType = { .leftMouseUp }
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 1200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        var reloads = 0
        let observer = NotificationCenter.default.addObserver(forName: NSNotification.Name(kReloadAllProfiles),
                                                              object: nil, queue: nil) { _ in reloads += 1 }
        defer {
            NotificationCenter.default.removeObserver(observer)
        }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        editor.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        editor.triggerChanged(try XCTUnwrap(editor.triggerController), newValue: [])
        XCTAssertEqual(reloads, 1)
    }

    /// Undo restores what an edit replaced, and is forgotten when another profile is chosen, so
    /// it can't change a profile that isn't shown.
    func testUndoIsForTheProfileShown() throws {
        let model = makeModel()
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Other"])
        let (controller, editor) = try show(model)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 1200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        defer {
            window.close()
        }
        let undoManager = try XCTUnwrap(window.undoManager)
        undoManager.groupsByEvent = false
        let trigger: [String: Any] = ["regex": "error", "action": "BellTrigger", "parameter": ""]
        undoManager.beginUndoGrouping()
        editor.triggerChanged(try XCTUnwrap(editor.triggerController), newValue: [trigger])
        undoManager.endUndoGrouping()
        XCTAssertTrue(undoManager.canUndo)
        undoManager.undo()
        XCTAssertEqual((model.bookmark(withGuid: guid)?[KEY_TRIGGERS] as? [Any])?.count ?? 0, 0)
        undoManager.redo()
        XCTAssertEqual((model.bookmark(withGuid: guid)?[KEY_TRIGGERS] as? [Any])?.count, 1)
        controller.select(profileGuid: "other")
        XCTAssertFalse(undoManager.canUndo, "Another profile's edits aren't undone here")
    }

    /// In a wide window, the list and the selected trigger's editor go side by side, and the
    /// page is shorter for it.
    func testSideBySideWhenWide() throws {
        let (controller, editor) = try show(makeModel())
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 514, height: 1400),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        let table = try XCTUnwrap(editor.triggerController?.tableView)
        let list = try XCTUnwrap(table.enclosingScrollView)
        func frame(_ view: NSView) -> NSRect {
            view.convert(view.bounds, to: editor)
        }
        // Its own height, not the page's: the list fills the rest of the window.
        let stackedHeight = editor.minimumFillHeight
        // The editor's container: a plain view, the panel's split view's right side.
        let detail = try XCTUnwrap(list.superview?.subviews.first { type(of: $0) == NSView.self && !$0.isHidden })
        XCTAssertLessThanOrEqual(frame(detail).maxY, frame(list).minY + 1, "Stacked: the editor is under the list")

        window.setContentSize(NSSize(width: 1100, height: 1400))
        window.layoutIfNeeded()
        window.layoutIfNeeded()
        XCTAssertLessThanOrEqual(frame(list).maxX, frame(detail).minX, "Side by side")
        XCTAssertGreaterThan(frame(detail).maxY, frame(list).minY, "Beside the list, not under it")
        XCTAssertLessThan(editor.minimumFillHeight, stackedHeight)
    }

    /// The list, its controls just under it (with the panel's help button), a divider, and the
    /// selected trigger's editor.
    func testLayout() throws {
        let (controller, editor) = try show(makeModel())
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 514, height: 1400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        func all(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap(all)
        }
        func frame(_ view: NSView) -> NSRect {
            view.convert(view.bounds, to: editor)
        }
        let views = all(editor)
        let table = try XCTUnwrap(editor.triggerController?.tableView)
        let list = try XCTUnwrap(table.enclosingScrollView)
        let classicAdd = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first { $0.action == NSSelectorFromString("addTrigger:") })
        XCTAssertTrue(classicAdd.isHidden, "A segmented control stands in for the square buttons")
        let add = try XCTUnwrap(views.compactMap { $0 as? SettingsListButtons }.first)
        let panelHelp = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first { $0.bezelStyle == .helpButton })
        let panelCheckbox = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first {
            $0.action == #selector(TriggerController.toggleUseInterpolatedStrings(_:))
        })
        let separator = try XCTUnwrap(views.compactMap { $0 as? NSBox }.first { $0.boxType == .separator })
        XCTAssertTrue(panelHelp.isHidden, "The help is beside the section's title")
        XCTAssertTrue(panelCheckbox.isHidden, "The checkbox is the page's, below")
        func allViews(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap(allViews)
        }
        XCTAssertEqual(allViews(controller.view).filter { $0 is SettingsFormHelpButton }.count, 1)
        XCTAssertNotNil(controller.form?.control(for: SettingReference(ProfileKey<Bool>.triggersUseInterpolatedStrings)))
        // At least its own height, and taller to fill the window.
        XCTAssertGreaterThan(frame(list).height, 300, "The list fills the window")
        XCTAssertGreaterThan(frame(list).width, 300)
        XCTAssertLessThan(frame(add).maxY, frame(list).minY)
        XCTAssertGreaterThan(frame(add).minY, frame(separator).maxY, "The controls are just under the list")
    }

    /// Triggers in interactive apps is for terminal profiles.
    func testInteractiveAppsIsForTerminals() throws {
        let context = FakeSettingsConditionContext()
        context.profileType = .browser
        let form = SettingsFormRenderer(context: context).render(ProfilesTriggersPage().define())
        form.refresh(in: context)
        XCTAssertTrue(try XCTUnwrap(form.control(for: SettingReference(ProfileKey<Bool>.enableTriggersInInteractiveApps))).isHiddenOrHasHiddenAncestor)
    }
}

/// Counts saves of the profiles.
private final class FlushCountingProfileModel: ProfileModel {
    var flushes = 0

    override func flush() {
        flushes += 1
        super.flush()
    }
}
