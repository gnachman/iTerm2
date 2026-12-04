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

    /// Not shorter than its minimum: the page scrolls instead.
    func testMinimumHeight() throws {
        let (controller, window) = show(ActionsPage(), height: 150)
        defer {
            window.close()
        }
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "actions.editor"))
        XCTAssertGreaterThanOrEqual(editor.frame.height, 300)
        let scroll = try XCTUnwrap(controller.view as? NSScrollView)
        XCTAssertGreaterThan(try XCTUnwrap(scroll.documentView).frame.height, scroll.contentView.bounds.height, "It scrolls")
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
