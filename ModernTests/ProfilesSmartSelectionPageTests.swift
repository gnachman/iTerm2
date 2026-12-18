//
//  ProfilesSmartSelectionPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Smart Selection page, and the panel's own XIB.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesSmartSelectionPageTests: XCTestCase {
    private let guid = "ProfilesSmartSelectionPageTests"

    /// The panel loads from its own XIB with its outlets connected.
    func testPanelLoadsFromItsOwnNib() throws {
        let controller = SmartSelectionController(windowNibName: "SmartSelectionPanel")
        let window = try XCTUnwrap(controller.window)
        XCTAssertNotNil(controller.value(forKey: "tableView_"))
        XCTAssertNotNil(controller.value(forKey: "contextMenuPrefsController_"))
        func all(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap(all)
        }
        let close = all(try XCTUnwrap(window.contentView)).compactMap { $0 as? NSButton }.first {
            $0.action == #selector(SmartSelectionController.closeSmartSelectionSheet(_:))
        }
        XCTAssertTrue(close?.target === controller, "Close ends the sheet itself")
    }

    /// With no rule selected, the selected rule's place shrinks to the note that says so, as in
    /// Triggers.
    func testDetailShrinksWithNothingSelected() throws {
        let model = ProfileModel(name: "ProfilesSmartSelectionPageTests")!
        model.addBookmark([KEY_GUID: guid, KEY_NAME: "Smart Selection"])
        model.setDefaultByGuid(guid)
        let controller = SettingsPageViewController(page: ProfilesSmartSelectionPage(), profileModel: model)
        controller.select(profileGuid: guid)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 514, height: 1200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "smartSelection.editor") as? SmartSelectionEditor)
        let table = try XCTUnwrap(editor.smartSelectionController.value(forKey: "tableView_") as? NSTableView)
        XCTAssertGreaterThan(table.numberOfRows, 0)
        func settledHeight() -> CGFloat {
            SettingsPanes.turnRunLoop(until: { false }, maxTurns: 3)
            window.layoutIfNeeded()
            // Its own height, not the page's: the list fills the rest of the window.
            return editor.minimumFillHeight
        }
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        let selected = settledHeight()
        table.deselectAll(nil)
        let unselected = settledHeight()
        XCTAssertLessThan(unselected, selected - 100)
        let note = try XCTUnwrap(editor.smartSelectionController.value(forKey: "_noRuleSelected") as? NSTextField)
        XCTAssertFalse(note.isHiddenOrHasHiddenAncestor)
        let noteFrame = note.convert(note.bounds, to: editor)
        XCTAssertTrue(editor.bounds.contains(noteFrame), "The note shows")
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        XCTAssertEqual(settledHeight(), selected, accuracy: 1)
    }

    /// The rules are above the selected rule, not beside it, and the sheet's Close button is
    /// hidden.
    func testPanelIsStackedInThePage() throws {
        XCTAssertEqual(ProfilesSmartSelectionPage().define().validate(), [])
        let model = ProfileModel(name: "ProfilesSmartSelectionPageTests")!
        model.addBookmark([KEY_GUID: guid, KEY_NAME: "Smart Selection"])
        model.setDefaultByGuid(guid)
        let controller = SettingsPageViewController(page: ProfilesSmartSelectionPage(), profileModel: model)
        controller.select(profileGuid: guid)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 514, height: 1200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "smartSelection.editor") as? SmartSelectionEditor)
        let table = try XCTUnwrap(editor.smartSelectionController.value(forKey: "tableView_") as? NSTableView)
        let detail = try XCTUnwrap(editor.smartSelectionController.value(forKey: "_detailView") as? NSView)
        let tableFrame = table.enclosingScrollView!.convert(table.enclosingScrollView!.bounds, to: editor)
        let detailFrame = detail.convert(detail.bounds, to: editor)
        XCTAssertGreaterThanOrEqual(tableFrame.minY, detailFrame.maxY, "The rules are above the rule")
        // As tall as in the classic window's panel.
        let nib = SmartSelectionController(windowNibName: "SmartSelectionPanel")
        let classicTable = try XCTUnwrap(nib.window.flatMap { _ in nib.value(forKey: "tableView_") as? NSTableView })
        // At least as tall as in the classic window's panel, and taller to fill the window.
        XCTAssertGreaterThan(tableFrame.height, classicTable.enclosingScrollView!.frame.height + 100)
        XCTAssertTrue(editor.smartSelectionController.hostWindow === window, "Its Actions sheet goes to the page's window")
        XCTAssertLessThanOrEqual(detailFrame.maxX, editor.bounds.maxX + 1, "The rule fits the page")
        XCTAssertLessThanOrEqual(tableFrame.maxX, editor.bounds.maxX + 1)
        func all(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap(all)
        }
        let close = all(editor).compactMap { $0 as? NSButton }.first {
            $0.action == #selector(SmartSelectionController.closeSmartSelectionSheet(_:))
        }
        XCTAssertTrue(close?.isHidden ?? true)

        // The rules' controls just under them, then a divider; the playground as wide as the rules.
        let classicAdd = try XCTUnwrap(all(editor).compactMap { $0 as? NSButton }.first { $0.action == #selector(SmartSelectionController.addRule(_:)) })
        XCTAssertTrue(classicAdd.isHidden, "A segmented control stands in for the square buttons")
        let add = try XCTUnwrap(all(editor).compactMap { $0 as? SettingsListButtons }.first)
        let separator = try XCTUnwrap(all(editor).compactMap { $0 as? NSBox }.first { $0.boxType == .separator && $0.superview === table.enclosingScrollView?.superview })
        XCTAssertLessThan(add.convert(add.bounds, to: editor).maxY, tableFrame.minY)
        XCTAssertGreaterThan(add.convert(add.bounds, to: editor).minY, separator.convert(separator.bounds, to: editor).maxY)
        XCTAssertGreaterThanOrEqual(separator.convert(separator.bounds, to: editor).minY, detailFrame.maxY)
        // The playground is in a section of its own, as wide as the rules.
        let playground = try XCTUnwrap((editor.smartSelectionController.value(forKey: "_playgroundTextView") as? NSView)?.enclosingScrollView)
        XCTAssertFalse(playground.isDescendant(of: editor))
        XCTAssertTrue(playground.isDescendant(of: try XCTUnwrap(controller.form?.control(forNodeIdentifier: "smartSelection.playground"))))
        XCTAssertGreaterThanOrEqual(playground.convert(playground.bounds, to: nil).width,
                                    table.enclosingScrollView!.convert(table.enclosingScrollView!.bounds, to: nil).width - 3)
        let help = try XCTUnwrap(all(editor).compactMap { $0 as? NSButton }.first { $0.bezelStyle == .helpButton })
        XCTAssertTrue(help.isHidden, "The help is beside the section's title")
        let log = try XCTUnwrap(all(editor).compactMap { $0 as? NSButton }.first { $0.action == #selector(SmartSelectionController.logDebugInfoChanged(_:)) })
        XCTAssertTrue(log.isHidden, "The checkbox is the page's, in Debugging")
        XCTAssertEqual(all(controller.view).filter { $0 is SettingsFormHelpButton }.count, 1)
        XCTAssertNotNil(controller.form?.control(forNodeIdentifier: "smartSelection.logging"))
    }
}
