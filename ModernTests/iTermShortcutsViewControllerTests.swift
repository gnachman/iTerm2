//
//  iTermShortcutsViewControllerTests.swift
//  ModernTests
//
//  The classic Settings window's Shortcuts pane holds an inner tab view with
//  two tabs, Actions and Snippets. These tests load PreferencePanel.xib
//  without showing its window and reach the pane through the panel's outlet.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermShortcutsViewControllerTests: XCTestCase {
    private static let actionsTab = "Actions"
    private static let snippetsTab = "Snippets"

    // One panel serves every test in the class, because loading the xib is
    // slow. Each test selects the inner tab it starts from, so the order the
    // tests run in does not matter.
    private static var panel: PreferencePanel?
    private static var pane: iTermPreferencesBaseViewController?

    override class func setUp() {
        super.setUp()
        let panel = PreferencePanel(profileModel: ProfileModel.sharedInstance(),
                                    editCurrentSessionMode: false)
        _ = panel.window
        self.panel = panel
        pane = panel.value(forKey: "_shortcutsViewController") as? iTermPreferencesBaseViewController
    }

    override class func tearDown() {
        panel?.close()
        pane = nil
        panel = nil
        super.tearDown()
    }

    private struct Reveal {
        var willChangeTab: Bool
        var selectedTab: String?
        var view: NSView?
    }

    // Selects the inner tab `startTab`, then asks the pane to reveal the
    // search document whose identifier is `documentIdentifier`, the way the
    // Settings window does when the user chooses a search result. The flag
    // starts out as the opposite of the correct answer, so a pane that
    // never wrote it would fail too.
    private func reveal(_ documentIdentifier: String, from startTab: String, target: String) throws -> Reveal {
        let pane = try XCTUnwrap(Self.pane, "PreferencePanel.xib should connect the Shortcuts pane")
        let tabView = try XCTUnwrap(pane.tabView())
        tabView.selectTabViewItem(withIdentifier: startTab)
        XCTAssertEqual(tabView.selectedTabViewItem?.identifier as? String, startTab)
        let document = try XCTUnwrap(pane.searchableViewControllerDocuments().first {
            $0.identifier == documentIdentifier
        })
        var flag = ObjCBool(startTab == target)
        let view = pane.searchableViewControllerRevealItem(for: document,
                                                            forQuery: "",
                                                            willChangeTab: &flag)
        return Reveal(willChangeTab: flag.boolValue,
                      selectedTab: tabView.selectedTabViewItem?.identifier as? String,
                      view: view)
    }

    // The Settings window keeps the search highlight up longer after a tab
    // switch, so the pane must say YES exactly when it changed the selected
    // inner tab.
    func testRevealingActionsFromSnippetsReportsATabChange() throws {
        let result = try reveal(kPreferenceKeyActions, from: Self.snippetsTab, target: Self.actionsTab)
        XCTAssertEqual(result.selectedTab, Self.actionsTab)
        XCTAssertTrue(result.willChangeTab)
        XCTAssertNotNil(result.view)
    }

    func testRevealingActionsFromActionsReportsNoTabChange() throws {
        let result = try reveal(kPreferenceKeyActions, from: Self.actionsTab, target: Self.actionsTab)
        XCTAssertEqual(result.selectedTab, Self.actionsTab)
        XCTAssertFalse(result.willChangeTab)
        XCTAssertNotNil(result.view)
    }

    func testRevealingSnippetsFromActionsReportsATabChange() throws {
        let result = try reveal(kPreferenceKeySnippets, from: Self.actionsTab, target: Self.snippetsTab)
        XCTAssertEqual(result.selectedTab, Self.snippetsTab)
        XCTAssertTrue(result.willChangeTab)
        XCTAssertNotNil(result.view)
    }

    func testRevealingSnippetsFromSnippetsReportsNoTabChange() throws {
        let result = try reveal(kPreferenceKeySnippets, from: Self.snippetsTab, target: Self.snippetsTab)
        XCTAssertEqual(result.selectedTab, Self.snippetsTab)
        XCTAssertFalse(result.willChangeTab)
        XCTAssertNotNil(result.view)
    }
}
