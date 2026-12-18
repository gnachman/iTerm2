//
//  SettingsHostedEditorTests.swift
//  ModernTests
//
//  Classic editors hosted in pages of the new Settings window, filling the page's height.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsHostedEditorTests: XCTestCase {
    private func show(_ page: SettingsPage, height: CGFloat) -> (SettingsPageViewController, NSWindow) {
        XCTAssertEqual(page.define().validate(), [])
        let controller = SettingsPageViewController(page: page)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 785, height: height),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        window.layoutIfNeeded()
        return (controller, window)
    }

    private func all(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(all)
    }

    /// The editor takes the height the window has to spare, and the page doesn't scroll.
    func testFillsTheHeight() throws {
        for page in [ActionsPage(), SnippetsPage()] as [SettingsPage] {
            let (controller, window) = show(page, height: 700)
            defer {
                window.close()
            }
            let identifier = page is ActionsPage ? "actions.editor" : "snippets.editor"
            let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: identifier) as? SettingsHostedEditor)
            let scroll = try XCTUnwrap(controller.view as? NSScrollView)
            let document = try XCTUnwrap(scroll.documentView)
            XCTAssertGreaterThan(editor.frame.height, 500, "\(identifier) fills the page")
            XCTAssertLessThanOrEqual(document.frame.height, scroll.contentView.bounds.height + 1, "No scrolling")
            XCTAssertTrue(editor.viewController.isViewLoaded)
            XCTAssertTrue(editor.viewController.view.isDescendant(of: editor))
            XCTAssertEqual(editor.viewController.view.frame.size.height, editor.bounds.height, accuracy: 1)
            XCTAssertNotNil(all(editor).first { $0 is NSTableView }, "The editor's list is shown")
            // Nothing runs past the editor's right edge (the XIBs were made wider than the page).
            for view in all(editor.viewController.view) where !view.isHidden && view.superview === editor.viewController.view {
                XCTAssertLessThanOrEqual(view.frame.maxX, editor.bounds.width + 1, "\(identifier): \(view)")
            }

            // Taller window, taller editor.
            let before = editor.frame.height
            window.setContentSize(NSSize(width: 785, height: 900))
            window.layoutIfNeeded()
            window.layoutIfNeeded()
            XCTAssertEqual(editor.frame.height, before + 200, accuracy: 2)
        }
    }

    /// Workgroups' editor (built in code) fills the page too.
    func testWorkgroups() throws {
        let (controller, window) = show(WorkgroupsPage(), height: 700)
        defer {
            window.close()
        }
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "workgroups.editor") as? SettingsHostedEditor)
        XCTAssertGreaterThan(editor.frame.height, 500)
        XCTAssertNotNil(all(editor).first { $0 is NSTableView })
    }

    /// Arrangements: the classic editor's XIB, loaded by a WindowArrangements of the page's own,
    /// filling the page with its list and preview.
    func testArrangements() throws {
        let (controller, window) = show(ArrangementsPage(), height: 700)
        defer {
            window.close()
        }
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "arrangements.editor") as? SettingsHostedEditor)
        XCTAssertGreaterThan(editor.frame.height, 500)
        let arrangements = try XCTUnwrap(editor.viewController as? WindowArrangements)
        let table = try XCTUnwrap(arrangements.value(forKey: "tableView_") as? NSTableView)
        XCTAssertTrue(table.isDescendant(of: editor))
        let preview = try XCTUnwrap(arrangements.value(forKey: "previewView_") as? NSView)
        XCTAssertLessThanOrEqual(preview.convert(preview.bounds, to: editor).maxX, editor.bounds.width + 1, "The preview fits")
        XCTAssertGreaterThan(table.enclosingScrollView!.frame.height, 400, "The list is as tall as the page allows")
        // The preview grows with the page.
        let before = preview.frame.size
        window.setContentSize(NSSize(width: 785, height: 900))
        window.layoutIfNeeded()
        window.layoutIfNeeded()
        XCTAssertEqual(preview.frame.height, before.height + 200, accuracy: 2, "The preview grows with the page")
    }

    /// Leaving the page forgets the editor's undo: it isn't for another page.
    func testUndoIsForgottenWhenLeavingThePage() throws {
        let (controller, window) = show(ActionsPage(), height: 700)
        defer {
            window.close()
        }
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "actions.editor") as? SettingsHostedEditor)
        let undoManager = try XCTUnwrap(window.undoManager)
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: editor.viewController) { _ in }
        undoManager.endUndoGrouping()
        XCTAssertTrue(undoManager.canUndo)
        window.contentView = nil
        XCTAssertFalse(undoManager.canUndo)
    }

    /// The classic window's Arrangements tab loads the same editor.
    func testClassicArrangementsTab() throws {
        let model = SettingsTestPanel.makeProfileModel()
        let connected: Bool = SettingsTestPanel.withPanel(profileModel: model) { panel in
            let arrangements = panel.arrangements()
            guard let table = arrangements.value(forKey: "tableView_") as? NSView else {
                return false
            }
            guard let container = arrangements.value(forKey: "_arrangementsContainer") as? NSView else {
                return false
            }
            return table.isDescendant(of: container)
        }
        XCTAssertTrue(connected)
    }

    /// Advanced: the classic pane's editor, from its own nib, filling the page.
    func testAdvanced() throws {
        let (controller, window) = show(AdvancedPage(), height: 700)
        defer {
            window.close()
        }
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "advanced.editor") as? SettingsHostedEditor)
        XCTAssertGreaterThan(editor.frame.height, 500)
        let advanced = editor.viewController
        let table = try XCTUnwrap(advanced.value(forKey: "_tableView") as? NSTableView)
        XCTAssertTrue(table.isDescendant(of: editor))
        XCTAssertGreaterThan(table.numberOfRows, 10, "The advanced settings are listed")
        // Its columns fit: no horizontal scrolling, nothing cut off.
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        XCTAssertLessThanOrEqual(table.frame.width, scroll.contentView.bounds.width + 1, "The table fits its scroll view")
        for key in ["_searchField", "_excludeDefaults"] {
            let view = try XCTUnwrap(advanced.value(forKey: key) as? NSView)
            XCTAssertLessThanOrEqual(view.convert(view.bounds, to: editor).maxX, editor.bounds.width + 1, key)
        }
    }

    /// The classic window's Advanced pane loads the same nib.
    func testClassicAdvancedPane() throws {
        let model = SettingsTestPanel.makeProfileModel()
        let rows: Int = SettingsTestPanel.withPanel(profileModel: model) { panel in
            let advanced = panel.window?.contentView.flatMap {
                SettingsPanes.otherTabViewControllers(under: $0).compactMap { $0 as? iTermAdvancedSettingsViewController }.first
            }
            return (advanced?.value(forKey: "_tableView") as? NSTableView)?.numberOfRows ?? -1
        }
        XCTAssertGreaterThan(rows, 10)
    }

    /// Pointer › Bindings: the classic editor's XIB, loaded by a PointerPrefsController of the
    /// page's own, filling the page with its table, buttons below it.
    func testPointerBindings() throws {
        let (controller, window) = show(PointerBindingsPage(), height: 700)
        defer {
            window.close()
        }
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "pointer.bindings.editor") as? SettingsHostedEditor)
        let bindings = try XCTUnwrap(editor.owner as? PointerPrefsController)
        let table = try XCTUnwrap(bindings.value(forKey: "tableView_") as? NSTableView)
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        let frame = scroll.convert(scroll.bounds, to: editor)
        XCTAssertGreaterThan(frame.height, 400, "The table is as tall as the page allows")
        XCTAssertLessThanOrEqual(frame.maxX, editor.bounds.width + 1, "It fits")
        XCTAssertGreaterThan(table.numberOfRows, 0, "The bindings are listed")
        XCTAssertLessThanOrEqual(table.frame.width, scroll.contentView.bounds.width + 1, "No horizontal scrolling")
        func all(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(all) }
        let loadDefaults = try XCTUnwrap(all(editor).compactMap { $0 as? NSButton }.first { $0.action == NSSelectorFromString("loadDefaults:") })
        XCTAssertLessThan(loadDefaults.convert(loadDefaults.bounds, to: editor).maxY, frame.minY, "The buttons are below the table")
    }

    /// The classic window's Bindings tab loads the same editor.
    func testClassicPointerBindingsTab() throws {
        let model = SettingsTestPanel.makeProfileModel()
        let connected: Bool = SettingsTestPanel.withPanel(profileModel: model) { panel in
            let pointer = panel.window?.contentView.flatMap {
                SettingsPanes.viewControllers(under: $0).compactMap { $0 as? PointerPreferencesViewController }.first
            }
            // Including unselected tabs' views, which aren't in the view tree.
            func all(_ view: NSView) -> [NSView] {
                var children = view.subviews
                if let tabView = view as? NSTabView {
                    children += tabView.tabViewItems.compactMap(\.view).filter { $0.superview == nil }
                }
                return children + children.flatMap(all)
            }
            guard let pane = pointer?.view,
                  let table = all(pane).compactMap({ $0 as? NSTableView }).first(where: { $0.dataSource is PointerPrefsController }),
                  let bindings = table.dataSource as? PointerPrefsController,
                  let container = bindings.value(forKey: "_bindingsContainer") as? NSView else {
                return false
            }
            // At the classic layout's place and size, which the window is sized to.
            let editor = bindings.editorView
            return table.isDescendant(of: container) && table.numberOfRows > 0
                && editor?.frame.size == NSSize(width: 891, height: 334)
        }
        XCTAssertTrue(connected)
    }

    /// Not shorter than its minimum: the page scrolls instead.
    func testMinimumHeight() throws {
        let (controller, window) = show(ActionsPage(), height: 150)
        defer {
            window.close()
        }
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "actions.editor"))
        XCTAssertGreaterThanOrEqual(editor.frame.height, 300)
        // The page says how tall it needs to be (the Settings window keeps it that tall). Too
        // short anyway, it scrolls rather than cut off the editor.
        let scroll = try XCTUnwrap(controller.view as? NSScrollView)
        let required = try XCTUnwrap(controller.requiredHeight)
        XCTAssertEqual(required, try XCTUnwrap(scroll.documentView).frame.height, accuracy: 1)
        XCTAssertTrue(scroll.hasVerticalScroller)
        window.setContentSize(NSSize(width: window.frame.width, height: required + 50))
        window.layoutIfNeeded()
        window.layoutIfNeeded()
        XCTAssertFalse(scroll.hasVerticalScroller, "No scrolling around the editor's own scroll view while it fits")
    }

    /// The Settings window can't be made too short for a page that fills its height, and grows
    /// when it shows one.
    func testWindowKeepsAFillingPageTallEnough() throws {
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false)
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(NSSize(width: window.contentRect(forFrameRect: window.frame).width, height: 320))
        controller.select(identifierPath: [ActionsPage.identifier])
        window.layoutIfNeeded()
        // The window adjusts after layout settles.
        SettingsPanes.turnRunLoop(until: { window.contentMinSize.height > SettingsContentViewController.minimumContentHeight })
        window.layoutIfNeeded()
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let required = try XCTUnwrap(page.requiredHeight)
        let clip = try XCTUnwrap((page.view as? NSScrollView)?.contentView)
        XCTAssertGreaterThanOrEqual(clip.bounds.height + 1, required, "Everything shows")
        XCTAssertGreaterThan(window.contentMinSize.height, SettingsContentViewController.minimumContentHeight)
        // A page that scrolls lets it be short again.
        controller.select(identifierPath: ["general", GeneralClosingPage.identifier])
        XCTAssertTrue(SettingsPanes.turnRunLoop(until: {
            window.contentMinSize.height == SettingsContentViewController.minimumContentHeight
        }))
    }

    /// At most one view fills the page.
    func testOneFillingViewPerPage() {
        let nodes: [SettingsNode] = [
            .section([
                .custom(id: "a") { _ in NSView() }.fillsHeight(),
                .custom(id: "b") { _ in NSView() }.fillsHeight(),
            ]),
        ]
        XCTAssertFalse(nodes.validate().isEmpty)
    }
}
