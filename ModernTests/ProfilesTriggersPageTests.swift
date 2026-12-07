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
