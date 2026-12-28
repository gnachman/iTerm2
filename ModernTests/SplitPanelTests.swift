//
//  SplitPanelTests.swift
//  ModernTests
//
//  Characterization tests for SplitPanel, the sheet that asks which profile
//  to split the current pane with. It is the File's Owner of
//  SplitPanel.xib. PseudoTerminal calls +showPanelWithParent:isVertical:,
//  which loads the nib, sets the prompt, shows the panel as a sheet on the
//  parent's window, runs it modally and returns the GUID of the chosen
//  profile, or nil when the user cancels.
//
//  Nothing is put on screen and no modal session runs. The application
//  object's class is replaced while a test runs, so that -runModalForWindow:
//  hands the panel to the test instead of running a modal loop, and
//  -stopModal is counted instead of acting. The parent's window records the
//  sheet it is asked to begin and end instead of showing it.
//

import AppKit
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

// Selectors of the panel that its header does not declare, sent through
// AnyObject. Each has a Swift name of its own so that no other declaration of
// the same selector makes the lookup ambiguous.
@objc private protocol SplitPanelPrivateSelectors {
    @objc(_close) func splitPanelStopModalSession()
    @objc(sheetDidEnd:returnCode:contextInfo:)
    // SWIFT-MIGRATION-UNSAFE(system): AppKit's sheet did-end selector convention passes the context as void *, which the declaration must match to send the same selector.
    func splitPanelSheetDidEnd(_ sheet: NSWindow?, returnCode: Int, contextInfo: UnsafeMutableRawPointer?)
    // The class method, sent to the class object.
    @objc(showPanelWithParent:isVertical:)
    func splitPanelShow(withParent parent: NSWindowController?, isVertical: Bool) -> String?
}

// Takes the place of the application's class while a test runs. It adds no
// instance variables, so the swap is safe.
private final class SplitPanelModalRecorder: iTermApplication {
    static var stopModalCount = 0
    static var runModalWindows: [NSWindow] = []
    // Called with the window -runModalForWindow: was given, in place of the
    // modal session the user would see.
    static var onRunModal: ((NSWindow) -> Void)?
    // What -modalWindow answers while this class is in place.
    static var modalWindowForTesting: NSWindow?

    override func stopModal() {
        Self.stopModalCount += 1
    }

    override func runModal(for window: NSWindow) -> NSApplication.ModalResponse {
        Self.runModalWindows.append(window)
        Self.onRunModal?(window)
        return .stop
    }

    override var modalWindow: NSWindow? {
        return Self.modalWindowForTesting
    }

    static func reset() {
        stopModalCount = 0
        runModalWindows = []
        onRunModal = nil
        modalWindowForTesting = nil
    }
}

// A parent window that records the sheets it is asked to begin and end
// instead of showing them.
private final class SplitPanelSheetRecordingWindow: NSWindow {
    var begunSheets: [NSWindow] = []
    var sheetCompletionHandlers: [((NSApplication.ModalResponse) -> Void)?] = []
    var endedSheets: [NSWindow] = []

    override func beginSheet(_ sheetWindow: NSWindow,
                             completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        begunSheets.append(sheetWindow)
        sheetCompletionHandlers.append(handler)
    }

    override func endSheet(_ sheetWindow: NSWindow) {
        endedSheets.append(sheetWindow)
    }
}

// A profile list whose selected GUID is whatever the test says. It adds no
// instance variables, so a list loaded from the nib can be given this class.
// That replaces the list's answer without replacing the panel's outlet.
private final class SplitPanelStubProfileListView: ProfileListView {
    static var selectedGuids: [ObjectIdentifier: String] = [:]

    override var selectedGuid: String? {
        return Self.selectedGuids[ObjectIdentifier(self)]
    }
}

final class SplitPanelTests: XCTestCase {
    private let verticalPromptKey = "SplitPanel.VerticalPrompt"
    private let horizontalPromptKey = "SplitPanel.HorizontalPrompt"

    override func tearDown() {
        SplitPanelModalRecorder.reset()
        SplitPanelStubProfileListView.selectedGuids = [:]
        super.tearDown()
    }

    // MARK: - Helpers

    // Runs the block with the application's class replaced by
    // SplitPanelModalRecorder.
    private func withModalRecorder<T>(_ block: () throws -> T) rethrows -> T {
        let app = NSApplication.shared
        let originalClass: AnyClass? = object_getClass(app)
        SplitPanelModalRecorder.reset()
        object_setClass(app, SplitPanelModalRecorder.self)
        defer {
            if let originalClass {
                object_setClass(app, originalClass)
            }
        }
        return try block()
    }

    private func loadedPanel() throws -> SplitPanel {
        let panel = SplitPanel(windowNibName: "SplitPanel")
        _ = try XCTUnwrap(panel.window)
        return panel
    }

    private func outlet<T>(_ key: String, of panel: SplitPanel, as type: T.Type) throws -> T {
        return try XCTUnwrap(panel.value(forKey: key) as? T, key)
    }

    private func splitButton(_ panel: SplitPanel) throws -> NSButton {
        return try outlet("splitButton_", of: panel, as: NSButton.self)
    }

    private func buttons(in view: NSView) -> [NSButton] {
        return ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons(in: $0) }
    }

    private func makeStubList(selectedGuid: String?) throws -> SplitPanelStubProfileListView {
        let model = try XCTUnwrap(ProfileModel(name: "SplitPanelTests"))
        let list = try XCTUnwrap(SplitPanelStubProfileListView(frame: NSRect(x: 0, y: 0, width: 200, height: 200),
                                                              model: model))
        SplitPanelStubProfileListView.selectedGuids[ObjectIdentifier(list)] = selectedGuid
        return list
    }

    // Makes the panel's own profile list, loaded from the nib, answer the
    // given GUID as its selection.
    private func stubSelection(of panel: SplitPanel, selectedGuid: String?) throws {
        let list = try outlet("bookmarks_", of: panel, as: ProfileListView.self)
        object_setClass(list, SplitPanelStubProfileListView.self)
        SplitPanelStubProfileListView.selectedGuids[ObjectIdentifier(list)] = selectedGuid
    }

    private func asDelegate(_ panel: SplitPanel) throws -> ProfileListViewDelegate {
        return try XCTUnwrap((panel as AnyObject) as? ProfileListViewDelegate)
    }

    private func prompt(forKey key: String, english: String) -> String {
        return Bundle.main.localizedString(forKey: key, value: english, table: nil)
    }

    private func makeParent() -> (NSWindowController, SplitPanelSheetRecordingWindow) {
        let window = SplitPanelSheetRecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                                                    styleMask: [.titled],
                                                    backing: .buffered,
                                                    defer: true)
        window.isReleasedWhenClosed = false
        return (NSWindowController(window: window), window)
    }

    // MARK: - The class and the nib

    func testClassIsFoundByItsRuntimeName() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("SplitPanel"))
        XCTAssertTrue(cls === SplitPanel.self)
        XCTAssertTrue(class_getSuperclass(cls) === NSWindowController.self)
    }

    func testTheNibMakesThePanelItsOwnerAndConnectsEveryOutlet() throws {
        let panel = try loadedPanel()
        XCTAssertEqual(NSStringFromClass(type(of: panel)), "SplitPanel")
        let window = try XCTUnwrap(panel.window)
        XCTAssertFalse(window.isVisible)
        let list = try outlet("bookmarks_", of: panel, as: ProfileListView.self)
        let label = try outlet("label_", of: panel, as: NSTextField.self)
        let button = try splitButton(panel)
        for view in [list, label, button] as [NSView] {
            XCTAssertTrue(view.window === window)
        }
        XCTAssertTrue(panel.label === label)
        XCTAssertTrue(list.delegate === panel)
    }

    func testTheNibsButtonsSendTheirActionsToThePanel() throws {
        let panel = try loadedPanel()
        let contentView = try XCTUnwrap(panel.window?.contentView)
        let found = buttons(in: contentView)
        XCTAssertEqual(Set(found.compactMap { $0.action.map(NSStringFromSelector) }), ["split:", "cancel:"])
        for button in found {
            XCTAssertTrue(button.target === panel, button.title)
            XCTAssertTrue(panel.responds(to: try XCTUnwrap(button.action)), button.title)
        }
        XCTAssertTrue(try splitButton(panel).action == NSSelectorFromString("split:"))
    }

    func testThePanelAdoptsTheProfileListDelegateProtocol() throws {
        let panel = SplitPanel(windowNibName: "SplitPanel")
        XCTAssertTrue(panel.conforms(to: ProfileListViewDelegate.self))
        for name in ["profileTableSelectionDidChange:",
                     "profileTableSelectionWillChange:",
                     "profileTableRowSelected:",
                     "sheetDidEnd:returnCode:contextInfo:",
                     "_close"] {
            XCTAssertTrue(panel.responds(to: NSSelectorFromString(name)), name)
        }
    }

    // MARK: - Loading

    func testTheSplitButtonIsDisabledOnceTheNibIsLoaded() throws {
        let panel = try loadedPanel()
        XCTAssertFalse(try splitButton(panel).isEnabled)
    }

    func testAFreshPanelHasNoGuidParentOrOrientation() throws {
        let panel = SplitPanel(windowNibName: "SplitPanel")
        XCTAssertNil(panel.guid)
        XCTAssertNil(panel.parent)
        XCTAssertFalse(panel.isVertical)
    }

    func testPropertiesKeepWhatWasSet() throws {
        let panel = SplitPanel(windowNibName: "SplitPanel")
        let (parent, _) = makeParent()
        panel.parent = parent
        panel.isVertical = true
        panel.guid = "GUID-1"
        XCTAssertTrue(panel.parent === parent)
        XCTAssertTrue(panel.isVertical)
        XCTAssertEqual(panel.guid, "GUID-1")
    }

    func testGuidIsCopied() throws {
        let panel = SplitPanel(windowNibName: "SplitPanel")
        let mutable = NSMutableString(string: "GUID-A")
        panel.setValue(mutable, forKey: "guid")
        mutable.append("-changed")
        XCTAssertEqual(panel.guid, "GUID-A")
    }

    // MARK: - Actions

    func testCancelClearsTheGuidAndStopsTheModalSession() throws {
        let panel = try loadedPanel()
        panel.guid = "GUID-BEFORE"
        withModalRecorder {
            panel.cancel(nil)
        }
        XCTAssertNil(panel.guid)
        XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 1)
    }

    func testSplitTakesTheListsSelectionAndStopsTheModalSession() throws {
        let panel = try loadedPanel()
        try stubSelection(of: panel, selectedGuid: "GUID-CHOSEN")
        withModalRecorder {
            panel.split(nil)
        }
        XCTAssertEqual(panel.guid, "GUID-CHOSEN")
        XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 1)
    }

    func testSplitWithNoSelectionGivesNilAndStillStops() throws {
        let panel = try loadedPanel()
        panel.guid = "GUID-BEFORE"
        try stubSelection(of: panel, selectedGuid: nil)
        withModalRecorder {
            panel.split(nil)
        }
        XCTAssertNil(panel.guid)
        XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 1)
    }

    func testTheSplitButtonSendsSplit() throws {
        let panel = try loadedPanel()
        try stubSelection(of: panel, selectedGuid: "GUID-BUTTON")
        let button = try splitButton(panel)
        withModalRecorder {
            XCTAssertTrue(NSApplication.shared.sendAction(NSSelectorFromString("split:"), to: button.target, from: button))
        }
        XCTAssertEqual(panel.guid, "GUID-BUTTON")
        XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 1)
    }

    func testCloseStopsTheModalSession() throws {
        let panel = SplitPanel(windowNibName: "SplitPanel")
        withModalRecorder {
            (panel as AnyObject).splitPanelStopModalSession?()
        }
        XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 1)
    }

    func testSheetDidEndStopsTheModalSessionAndKeepsTheGuid() throws {
        let panel = try loadedPanel()
        panel.guid = "GUID-KEPT"
        withModalRecorder {
            (panel as AnyObject).splitPanelSheetDidEnd?(panel.window, returnCode: 0, contextInfo: nil)
        }
        XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 1)
        XCTAssertEqual(panel.guid, "GUID-KEPT")
    }

    // MARK: - ProfileListViewDelegate

    func testSelectionChangeEnablesTheSplitButtonOnlyWithASelection() throws {
        let panel = try loadedPanel()
        let delegate = try asDelegate(panel)
        let button = try splitButton(panel)
        delegate.profileTableSelectionDidChange?(try makeStubList(selectedGuid: "GUID-1"))
        XCTAssertTrue(button.isEnabled)
        delegate.profileTableSelectionDidChange?(try makeStubList(selectedGuid: nil))
        XCTAssertFalse(button.isEnabled)
    }

    func testSelectionChangeFromNoTableDisablesTheSplitButton() throws {
        let panel = try loadedPanel()
        let button = try splitButton(panel)
        button.isEnabled = true
        try asDelegate(panel).profileTableSelectionDidChange?(nil)
        XCTAssertFalse(button.isEnabled)
    }

    func testSelectionChangeReadsTheTableItIsGivenNotTheOutlet() throws {
        let panel = try loadedPanel()
        try stubSelection(of: panel, selectedGuid: nil)
        try asDelegate(panel).profileTableSelectionDidChange?(try makeStubList(selectedGuid: "GUID-ARG"))
        XCTAssertTrue(try splitButton(panel).isEnabled)
    }

    func testSelectionWillChangeDoesNothing() throws {
        let panel = try loadedPanel()
        panel.guid = "GUID-SAME"
        let button = try splitButton(panel)
        let delegate = try asDelegate(panel)
        let argument = try makeStubList(selectedGuid: "GUID-OTHER")
        withModalRecorder {
            delegate.profileTableSelectionWillChange?(argument)
        }
        XCTAssertFalse(button.isEnabled)
        XCTAssertEqual(panel.guid, "GUID-SAME")
        XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 0)
    }

    func testRowSelectedTakesTheOutletsSelectionAndStops() throws {
        let panel = try loadedPanel()
        try stubSelection(of: panel, selectedGuid: "GUID-ROW")
        let delegate = try asDelegate(panel)
        withModalRecorder {
            delegate.profileTableRowSelected?(nil)
        }
        XCTAssertEqual(panel.guid, "GUID-ROW")
        XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 1)
    }

    func testRowSelectedWithNoSelectionDoesNothing() throws {
        let panel = try loadedPanel()
        panel.guid = "GUID-SAME"
        try stubSelection(of: panel, selectedGuid: nil)
        let delegate = try asDelegate(panel)
        let argument = try makeStubList(selectedGuid: "GUID-ARG")
        withModalRecorder {
            delegate.profileTableRowSelected?(argument)
        }
        XCTAssertEqual(panel.guid, "GUID-SAME")
        XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 0)
    }

    // MARK: - showPanelWithParent:isVertical:

    // Shows the panel with the given parent and orientation. In place of the
    // modal session, the block is called with the panel.
    private func show(parent: NSWindowController?,
                      vertical: Bool,
                      whileModal block: @escaping (SplitPanel) -> Void) -> (String?, SplitPanel?) {
        var shownPanel: SplitPanel?
        let result: String? = withModalRecorder {
            SplitPanelModalRecorder.onRunModal = { window in
                guard let panel = window.windowController as? SplitPanel else {
                    XCTFail("The modal window's controller is not a SplitPanel")
                    return
                }
                shownPanel = panel
                block(panel)
            }
            let shown: String?? = (SplitPanel.self as AnyObject).splitPanelShow?(withParent: parent, isVertical: vertical)
            XCTAssertTrue(shown != nil, "SplitPanel answers +showPanelWithParent:isVertical:")
            return shown ?? nil
        }
        return (result, shownPanel)
    }

    func testShowPanelReturnsTheGuidChosenWhileModal() throws {
        let (parent, parentWindow) = makeParent()
        var stateWhileModal: (NSWindowController?, Bool, Bool)?
        let (result, shownPanel) = show(parent: parent, vertical: false) { panel in
            stateWhileModal = (panel.parent, panel.isVertical, (try? self.splitButton(panel).isEnabled) ?? true)
            panel.guid = "GUID-SHOWN"
        }
        XCTAssertEqual(result, "GUID-SHOWN")
        let panel = try XCTUnwrap(shownPanel)
        let state = try XCTUnwrap(stateWhileModal)
        XCTAssertTrue(state.0 === parent)
        XCTAssertFalse(state.1)
        XCTAssertFalse(state.2, "The split button starts disabled")
        XCTAssertEqual(SplitPanelModalRecorder.runModalWindows.count, 1)
        XCTAssertTrue(SplitPanelModalRecorder.runModalWindows.first === panel.window)
        XCTAssertEqual(parentWindow.begunSheets.count, 1)
        XCTAssertTrue(parentWindow.begunSheets.first === panel.window)
        XCTAssertEqual(parentWindow.endedSheets.count, 1)
        XCTAssertTrue(parentWindow.endedSheets.first === panel.window)
    }

    func testShowPanelReturnsNilWhenCanceled() throws {
        let (parent, _) = makeParent()
        let (result, shownPanel) = show(parent: parent, vertical: true) { panel in
            panel.guid = "GUID-DISCARDED"
            panel.cancel(nil)
        }
        XCTAssertNil(result)
        XCTAssertNotNil(shownPanel)
    }

    // With no parent there is no sheet, so the panel runs as an ordinary
    // modal window and still returns the GUID chosen while it was modal.
    func testShowPanelWithNoParentRunsThePanelAsAnOrdinaryModalWindow() throws {
        let (result, shownPanel) = show(parent: nil, vertical: false) { panel in
            panel.guid = "GUID-NO-PARENT"
        }
        XCTAssertEqual(result, "GUID-NO-PARENT")
        let panel = try XCTUnwrap(shownPanel)
        XCTAssertNil(panel.parent)
        XCTAssertEqual(SplitPanelModalRecorder.runModalWindows.count, 1)
        XCTAssertTrue(SplitPanelModalRecorder.runModalWindows.first === panel.window)
    }

    func testShowPanelPromptsForAVerticalSplit() throws {
        let (parent, _) = makeParent()
        var promptWhileModal: String?
        var verticalWhileModal: Bool?
        _ = show(parent: parent, vertical: true) { panel in
            promptWhileModal = panel.label?.stringValue
            verticalWhileModal = panel.isVertical
        }
        XCTAssertEqual(promptWhileModal,
                       prompt(forKey: verticalPromptKey, english: "Split current pane vertically with profile:"))
        XCTAssertEqual(verticalWhileModal, true)
    }

    func testShowPanelPromptsForAHorizontalSplit() throws {
        let (parent, _) = makeParent()
        var promptWhileModal: String?
        _ = show(parent: parent, vertical: false) { panel in
            promptWhileModal = panel.label?.stringValue
        }
        XCTAssertEqual(promptWhileModal,
                       prompt(forKey: horizontalPromptKey, english: "Split current pane horizontally with profile:"))
    }

    func testShowPanelClosesThePanelAfterTheSheetEnds() throws {
        let (parent, parentWindow) = makeParent()
        var closedWindows: [NSWindow] = []
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                              object: nil,
                                                              queue: nil) { note in
            if let window = note.object as? NSWindow, window.windowController is SplitPanel {
                closedWindows.append(window)
            }
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
        }
        var closedWhileModal = 0
        let (_, shownPanel) = show(parent: parent, vertical: false) { _ in
            closedWhileModal = closedWindows.count
            XCTAssertEqual(parentWindow.endedSheets.count, 0, "The sheet ends only after the modal session")
        }
        let panel = try XCTUnwrap(shownPanel)
        XCTAssertEqual(closedWhileModal, 0)
        XCTAssertEqual(closedWindows.count, 1)
        XCTAssertTrue(closedWindows.first === panel.window)
    }

    // The sheet's completion handler runs a turn of the run loop after the
    // sheet ends. It stops the modal session only while the panel's window is
    // still the modal window, so that it never stops another modal session
    // that began in the meantime.
    func testTheSheetHandlerStopsOnlyThePanelsOwnModalSession() throws {
        let (parent, parentWindow) = makeParent()
        let (_, shownPanel) = show(parent: parent, vertical: false) { _ in }
        let panel = try XCTUnwrap(shownPanel)
        let handler = try XCTUnwrap(parentWindow.sheetCompletionHandlers.first ?? nil)
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                             styleMask: [.borderless],
                             backing: .buffered,
                             defer: true)
        other.isReleasedWhenClosed = false
        withModalRecorder {
            SplitPanelModalRecorder.modalWindowForTesting = other
            handler(.stop)
            XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 0)
            SplitPanelModalRecorder.modalWindowForTesting = nil
            handler(.stop)
            XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 0)
            SplitPanelModalRecorder.modalWindowForTesting = panel.window
            handler(.stop)
            XCTAssertEqual(SplitPanelModalRecorder.stopModalCount, 1)
        }
    }
}
