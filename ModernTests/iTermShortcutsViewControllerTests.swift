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

    // Reads one of the pane's outlets by key-value coding. The key is the
    // outlet's Objective-C name, such as `_tabView`. Key-value coding finds an
    // instance variable with exactly that name or an Objective-C getter with
    // that name, so the read works whether the outlet is an Objective-C
    // instance variable or a Swift property exposed to Objective-C under that
    // name.
    private func outlet<T>(_ key: String, as type: T.Type) throws -> T {
        let pane = try XCTUnwrap(Self.pane, "PreferencePanel.xib should connect the Shortcuts pane")
        return try XCTUnwrap(pane.value(forKey: key) as? T, "The outlet \(key) should be connected")
    }

    // The superclass sizes the Settings window around the pane's inner tab
    // view, so the pane must return the tab view from its nib, whose two
    // items are identified as Actions and Snippets.
    func testTabViewIsTheInnerTabViewFromTheNib() throws {
        let pane = try XCTUnwrap(Self.pane)
        let outletTabView = try outlet("_tabView", as: NSTabView.self)
        let tabView = try XCTUnwrap(pane.tabView())
        XCTAssertTrue(tabView === outletTabView)
        XCTAssertEqual(tabView.tabViewItems.map { $0.identifier as? String },
                       [Self.actionsTab, Self.snippetsTab])
    }

    // The superclass makes the Settings window at least this wide while the
    // pane is shown.
    func testMinimumWidthIs778() throws {
        let pane = try XCTUnwrap(Self.pane)
        XCTAssertEqual(pane.minimumWidth(), 778)
    }

    // When the nib loads, the pane lets the Actions editor show every kind
    // of profile, not only terminal profiles.
    func testActionsEditorOffersEveryProfileType() throws {
        let editor = try outlet("_actionsViewController", as: iTermActionsEditingViewController.self)
        XCTAssertEqual(editor.profileType, .all)
    }

    // When the nib loads, the pane puts the Actions editor's view into the
    // Actions tab's container view, filling it.
    func testActionsEditorViewFillsTheActionsContainer() throws {
        let editor = try outlet("_actionsViewController", as: iTermActionsEditingViewController.self)
        let container = try outlet("_actionsView", as: NSView.self)
        XCTAssertTrue(editor.view.superview === container)
        XCTAssertEqual(editor.view.frame, container.bounds)
    }

    // When the nib loads, the pane puts the Snippets editor's view into the
    // Snippets tab's container view, filling it.
    func testSnippetsEditorViewFillsTheSnippetsContainer() throws {
        let editor = try outlet("_snippetsViewController", as: iTermSnippetsEditingViewController.self)
        let container = try outlet("_snippetsView", as: NSView.self)
        XCTAssertTrue(editor.view.superview === container)
        XCTAssertEqual(editor.view.frame, container.bounds)
    }

    // The two editors each add one search document to the pane, and those
    // are the only documents it has. Each document names the pane as its
    // owner by the pane's class name, which the Settings window uses to
    // find the pane again when the user chooses a search result, and each
    // document's view lies inside its editor's container.
    func testSearchDocumentsAreTheActionsAndSnippetsEditors() throws {
        let pane = try XCTUnwrap(Self.pane)
        XCTAssertEqual(NSStringFromClass(type(of: pane)), "iTermShortcutsViewController")
        XCTAssertEqual(pane.documentOwnerIdentifier(), "iTermShortcutsViewController")
        let documents = try XCTUnwrap(pane.searchableViewControllerDocuments())
        XCTAssertEqual(documents.map(\.identifier).sorted(),
                       [kPreferenceKeyActions, kPreferenceKeySnippets].sorted())
        for document in documents {
            XCTAssertEqual(document.ownerIdentifier, "iTermShortcutsViewController")
        }
        let actionsContainer = try outlet("_actionsView", as: NSView.self)
        let snippetsContainer = try outlet("_snippetsView", as: NSView.self)
        let actionsView = try XCTUnwrap(pane.viewForSearchDocument(withIdentifier: kPreferenceKeyActions))
        let snippetsView = try XCTUnwrap(pane.viewForSearchDocument(withIdentifier: kPreferenceKeySnippets))
        XCTAssertTrue(actionsView.isDescendant(of: actionsContainer))
        XCTAssertTrue(snippetsView.isDescendant(of: snippetsContainer))
    }

    // Revealing the Actions document returns the Actions tab's container,
    // which the Settings window then highlights.
    func testRevealingActionsReturnsTheActionsContainer() throws {
        let container = try outlet("_actionsView", as: NSView.self)
        let result = try reveal(kPreferenceKeyActions, from: Self.snippetsTab, target: Self.actionsTab)
        XCTAssertTrue(result.view === container)
    }

    // Revealing the Snippets document returns the Snippets container, which
    // is a view inside the Snippets tab rather than the tab's own view.
    func testRevealingSnippetsReturnsTheSnippetsContainer() throws {
        let container = try outlet("_snippetsView", as: NSView.self)
        let result = try reveal(kPreferenceKeySnippets, from: Self.actionsTab, target: Self.snippetsTab)
        XCTAssertTrue(result.view === container)
    }

    // Asks the pane to reveal `document` with the Actions tab selected and
    // the flag preset to true, then checks that the pane declined: it
    // returns no view, keeps the Actions tab selected and leaves the flag
    // as it was.
    private func assertPaneDeclinesToReveal(_ document: iTermPreferencesSearchDocument?) throws {
        let pane = try XCTUnwrap(Self.pane)
        let tabView = try XCTUnwrap(pane.tabView())
        tabView.selectTabViewItem(withIdentifier: Self.actionsTab)
        var flag = ObjCBool(true)
        let view = pane.searchableViewControllerRevealItem(for: document,
                                                            forQuery: "",
                                                            // SWIFT-MIGRATION-SHIM: the reveal method takes the flag by pointer because PreferencePanel, in Objective-C, passes the address of a BOOL.
                                                            willChangeTab: &flag)
        XCTAssertNil(view)
        XCTAssertEqual(tabView.selectedTabViewItem?.identifier as? String, Self.actionsTab)
        XCTAssertTrue(flag.boolValue)
    }

    // A document the pane does not own is not revealed.
    func testRevealingAnotherDocumentDoesNothing() throws {
        let document = iTermPreferencesSearchDocument(displayName: "Not a Shortcuts setting",
                                                      identifier: "NotAShortcutsDocument",
                                                      keywordPhrases: [],
                                                      profileTypes: .all)
        try assertPaneDeclinesToReveal(document)
    }

    // A missing document is treated like a document the pane does not own.
    func testRevealingNoDocumentDoesNothing() throws {
        try assertPaneDeclinesToReveal(nil)
    }
}
