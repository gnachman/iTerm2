//
//  ToolProfilesTests.swift
//  ModernTests
//
//  Characterization tests for ToolProfiles, the toolbelt's Profiles tool. It
//  shows the shared profile model in a list, a popup menu that chooses how to
//  open the selected profiles (new tab, new window, horizontal split,
//  vertical split or floating pane) and a button that opens them that way.
//  Choosing a row in the list (a double click or Return) opens the selection
//  too, in a way picked by the modifier keys held.
//
//  The toolbelt creates the tool from its registered class and reaches its
//  methods by selector, and the open button sends the popup's selected
//  action to the tool by name, so these tests find the class by name and
//  send its methods through @objc protocols.
//
//  Opening a profile would open windows, so the tests replace two methods
//  while they run: the controller's current terminal becomes a recorder that
//  notes each split and floating pane it is asked for, and the session
//  launcher's launch method notes each launch instead of making a session.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The tool's methods, sent by selector as the toolbelt, the list, the open
// button and the notification center send them.
@objc private protocol ToolProfilesSelectors {
    @objc(open:)
    func toolProfilesOpen(_ sender: Any?)

    @objc(profileTableRowSelected:)
    func toolProfilesRowSelected(_ profileTable: Any?)

    @objc(relayout)
    func toolProfilesRelayout()

    @objc(shutdown)
    func toolProfilesShutdown()

    @objc(windowBackgroundColorDidChange)
    func toolProfilesWindowBackgroundColorDidChange()

    @objc(minimumHeight)
    func toolProfilesMinimumHeight() -> CGFloat

    @objc(restorableState)
    func toolProfilesRestorableState() -> NSDictionary?

    @objc(restoreFromState:)
    func toolProfilesRestore(fromState state: NSDictionary?)
}

// The tool's class methods.
@objc private protocol ToolProfilesClassSelectors {
    @objc(supportedProfileTypes)
    func toolProfilesSupportedProfileTypes() -> ProfileType

    @objc(isDynamic)
    func toolProfilesIsDynamic() -> Bool
}

// What the tool asked for, in order.
private enum ToolProfilesEvent: Equatable {
    // A launch of the profile with this GUID, in the terminal the recorder
    // stands for (true) or in no terminal (false).
    case launch(guid: String?, inCurrentTerminal: Bool, respectTabbingMode: Bool, hasCompletion: Bool)
    // A split of the current terminal's current session.
    case split(vertically: Bool, before: Bool, guid: String?, targetIsCurrentSession: Bool, hasCompletion: Bool, hasReady: Bool)
    case floatingPane(guid: String?)
}

private enum ToolProfilesRecording {
    static var events = [ToolProfilesEvent]()
    static var terminal: ToolProfilesRecordingTerminal?
    // The list views whose reloadData ran, one entry per call.
    static var reloadedLists = [ObjectIdentifier]()
}

// Stands in for the current terminal. It answers the messages the tool
// sends to a PseudoTerminal.
private final class ToolProfilesRecordingTerminal: NSObject {
    let session = NSObject()

    @objc(currentSession)
    func toolProfilesCurrentSession() -> AnyObject? {
        return session
    }

    @objc(asyncSplitVertically:before:profile:targetSession:completion:ready:)
    func toolProfilesSplit(vertically: Bool,
                           before: Bool,
                           profile: NSDictionary?,
                           targetSession: AnyObject?,
                           completion: AnyObject?,
                           ready: AnyObject?) {
        ToolProfilesRecording.events.append(.split(vertically: vertically,
                                                   before: before,
                                                   guid: profile?[KEY_GUID] as? String,
                                                   targetIsCurrentSession: targetSession === session,
                                                   hasCompletion: completion != nil,
                                                   hasReady: ready != nil))
    }

    @objc(newFloatingPaneWithProfile:)
    func toolProfilesNewFloatingPane(profile: NSDictionary?) {
        ToolProfilesRecording.events.append(.floatingPane(guid: profile?[KEY_GUID] as? String))
    }
}

extension iTermController {
    // Exchanged with -currentTerminal while a test records launches.
    @objc func toolProfilesTest_currentTerminal() -> AnyObject? {
        return ToolProfilesRecording.terminal
    }
}

extension iTermSessionLauncher {
    // Exchanged with +launchBookmark:inTerminal:respectTabbingMode:completion:
    // while a test records launches.
    @objc(toolProfilesTest_launchBookmark:inTerminal:respectTabbingMode:completion:)
    class func toolProfilesTestLaunch(_ bookmark: NSDictionary?,
                                      inTerminal terminal: AnyObject?,
                                      respectTabbingMode: Bool,
                                      completion: AnyObject?) {
        let inCurrentTerminal = terminal != nil && terminal === ToolProfilesRecording.terminal
        ToolProfilesRecording.events.append(.launch(guid: bookmark?[KEY_GUID] as? String,
                                                    inCurrentTerminal: inCurrentTerminal,
                                                    respectTabbingMode: respectTabbingMode,
                                                    hasCompletion: completion != nil))
    }
}

extension ProfileListView {
    // Exchanged with -reloadData while a test counts reloads. After the
    // exchange this name runs the original method.
    @objc func toolProfilesTest_reloadData() {
        ToolProfilesRecording.reloadedLists.append(ObjectIdentifier(self))
        toolProfilesTest_reloadData()
    }
}

final class ToolProfilesTests: XCTestCase {
    private let frame = NSRect(x: 0, y: 0, width: 200, height: 300)
    private var savedProfileList: Any?
    private var addedGuids = [String]()

    override func setUp() {
        super.setUp()
        savedProfileList = iTermUserDefaults.userDefaults().object(forKey: KEY_NEW_BOOKMARKS)
        ToolProfilesRecording.events = []
        ToolProfilesRecording.terminal = nil
        ToolProfilesRecording.reloadedLists = []
    }

    override func tearDown() {
        for guid in addedGuids {
            ProfileModel.sharedInstance()?.removeProfile(withGuid: guid)
        }
        addedGuids = []
        // Put the test host's saved profile list back exactly as it was.
        let defaults = iTermUserDefaults.userDefaults()
        if let savedProfileList {
            defaults.set(savedProfileList, forKey: KEY_NEW_BOOKMARKS)
        } else {
            defaults.removeObject(forKey: KEY_NEW_BOOKMARKS)
        }
        ToolProfilesRecording.events = []
        ToolProfilesRecording.terminal = nil
        ToolProfilesRecording.reloadedLists = []
        super.tearDown()
    }

    // MARK: - Helpers

    private func unitClass() throws -> NSView.Type {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("ToolProfiles"))
        return try XCTUnwrap(cls as? NSView.Type)
    }

    private func makeTool() throws -> NSView {
        return try unitClass().init(frame: frame)
    }

    private func listView(of tool: NSView) throws -> ProfileListView {
        return try XCTUnwrap(tool.subviews.compactMap { $0 as? ProfileListView }.first)
    }

    private func popup(of tool: NSView) throws -> NSPopUpButton {
        return try XCTUnwrap(tool.subviews.compactMap { $0 as? NSPopUpButton }.first)
    }

    // The open button is the one button that is not the popup.
    private func openButton(of tool: NSView) throws -> NSButton {
        return try XCTUnwrap(tool.subviews.compactMap { $0 as? NSButton }.first { !($0 is NSPopUpButton) })
    }

    // Adds a profile to the shared model and returns its GUID. tearDown
    // removes it.
    private func addProfile() throws -> String {
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        var profile = model.defaultBookmark() ?? [:]
        let guid = try XCTUnwrap(ProfileModel.freshGuid())
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "ToolProfilesTests \(guid)"
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        model.addBookmark(profile)
        addedGuids.append(guid)
        return guid
    }

    // Selects the one row of the profile with `guid`.
    private func select(_ guid: String, in tool: NSView) throws {
        let list = try listView(of: tool)
        list.selectRow(byGuid: guid)
        XCTAssertEqual(list.selectedGuids, Set([guid]))
    }

    // The GUIDs of the profiles the list shows, from the top row down.
    private func guidsInRowOrder(of tool: NSView) throws -> [String] {
        let list = try listView(of: tool)
        let table = try XCTUnwrap(list.tableView())
        let dataSource = try XCTUnwrap(list.dataSource())
        return try (0..<table.numberOfRows).map { row in
            let index = try XCTUnwrap(Int32(exactly: row))
            let profile = try XCTUnwrap(dataSource.profile(at: index))
            return try XCTUnwrap(profile[KEY_GUID] as? String)
        }
    }

    // Runs `body` with the current terminal replaced by a recorder and each
    // launch recorded instead of made.
    private func recordingLaunches(_ body: () throws -> Void) throws {
        ToolProfilesRecording.terminal = ToolProfilesRecordingTerminal()
        let launcherMetaclass: AnyClass = try XCTUnwrap(object_getClass(iTermSessionLauncher.self))
        var bodyError: Error?
        try withExchangedMethod(iTermController.self,
                                #selector(getter: iTermController.currentTerminal),
                                #selector(iTermController.toolProfilesTest_currentTerminal)) {
            do {
                try withExchangedMethod(launcherMetaclass,
                                        NSSelectorFromString("launchBookmark:inTerminal:respectTabbingMode:completion:"),
                                        #selector(iTermSessionLauncher.toolProfilesTestLaunch(_:inTerminal:respectTabbingMode:completion:))) {
                    do {
                        try body()
                    } catch {
                        bodyError = error
                    }
                }
            } catch {
                bodyError = error
            }
        }
        if let bodyError {
            throw bodyError
        }
    }

    // Runs `body` with each ProfileListView reload recorded.
    private func countingReloads(_ body: () -> Void) throws {
        try withExchangedMethod(ProfileListView.self,
                                #selector(ProfileListView.reloadData),
                                #selector(ProfileListView.toolProfilesTest_reloadData),
                                body)
    }

    private func keyDownEvent(modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                              location: .zero,
                                              modifierFlags: modifiers,
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: "\r",
                                              charactersIgnoringModifiers: "\r",
                                              isARepeat: false,
                                              keyCode: 36))
    }

    // Makes a Return key-down with `modifiers` the application's current
    // event by posting it to the front of the queue and taking it off
    // again; nothing dispatches it.
    private func makeReturnKeyDownCurrent(modifiers: NSEvent.ModifierFlags) throws {
        let event = try keyDownEvent(modifiers: modifiers)
        let app = NSApplication.shared
        app.postEvent(event, atStart: true)
        let taken = app.nextEvent(matching: .keyDown, until: .distantPast, inMode: .eventTracking, dequeue: true)
        XCTAssertEqual(taken?.type, .keyDown)
        XCTAssertEqual(app.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask),
                       modifiers.intersection(.deviceIndependentFlagsMask))
    }

    private func chooseRow(withModifiers modifiers: NSEvent.ModifierFlags) throws -> [ToolProfilesEvent] {
        let tool = try makeTool()
        let guid = try addProfileAndSelect(in: tool)
        try makeReturnKeyDownCurrent(modifiers: modifiers)
        try recordingLaunches {
            (tool as AnyObject).toolProfilesRowSelected?(try listView(of: tool))
        }
        XCTAssertFalse(guid.isEmpty)
        return ToolProfilesRecording.events
    }

    private func addProfileAndSelect(in tool: NSView) throws -> String {
        let guid = try addProfile()
        try listView(of: tool).reloadData()
        try select(guid, in: tool)
        return guid
    }

    // Chooses the popup item at `index`, selects one new profile and presses
    // the open button's action. Returns the profile's GUID and what the tool
    // asked for.
    private func open(withItemAt index: Int) throws -> (guid: String, events: [ToolProfilesEvent]) {
        let tool = try makeTool()
        let guid = try addProfileAndSelect(in: tool)
        try popup(of: tool).selectItem(at: index)
        try recordingLaunches {
            (tool as AnyObject).toolProfilesOpen?(nil)
        }
        return (guid, ToolProfilesRecording.events)
    }

    // MARK: - How the toolbelt makes the tool

    func testTheToolbeltMakesTheToolFromItsRegisteredName() throws {
        let allTools = try XCTUnwrap(iTermToolbeltView.allTools())
        XCTAssertTrue(allTools.contains { ($0 as? String) == kProfilesToolName })
        let toolbelt = try XCTUnwrap(iTermToolbeltView(frame: NSRect(x: 0, y: 0, width: 250, height: 500), delegate: nil))
        defer {
            toolbelt.shutdown()
        }
        if !toolbelt.showingTool(withName: kProfilesToolName) {
            toolbelt.toggleTool(withName: kProfilesToolName)
        }
        let tool = try XCTUnwrap(toolbelt.tool(withName: kProfilesToolName) as? NSView)
        XCTAssertEqual(ObjectIdentifier(type(of: tool)), ObjectIdentifier(try unitClass()))
        XCTAssertNotNil(try listView(of: tool))
    }

    // This mirrors -[iTermToolbeltView classIsDynamic:]. That method treats a
    // tool class as dynamic, made only with a URL and an identifier from the
    // dynamic tools registry, when its instances answer
    // -initWithFrame:URL:identifier:, unless +isDynamic returns NO. The
    // Profiles tool is built in and must be made with -initWithFrame:.
    func testTheToolbeltDoesNotTreatTheToolAsDynamic() throws {
        let cls = try unitClass()
        guard class_respondsToSelector(cls, NSSelectorFromString("initWithFrame:URL:identifier:")) else {
            return
        }
        let metaclass: AnyClass = try XCTUnwrap(object_getClass(cls))
        XCTAssertTrue(class_respondsToSelector(metaclass, NSSelectorFromString("isDynamic")))
        XCTAssertEqual((cls as AnyObject).toolProfilesIsDynamic?(), false)
    }

    func testTheToolSupportsTerminalAndBrowserProfiles() throws {
        let types = (try unitClass() as AnyObject).toolProfilesSupportedProfileTypes?()
        XCTAssertEqual(types, ProfileType([.terminal, .browser]))
    }

    func testTheMinimumHeightIs110() throws {
        XCTAssertEqual((try makeTool() as AnyObject).toolProfilesMinimumHeight?(), 110)
    }

    func testTheToolIsFlipped() throws {
        XCTAssertTrue(try makeTool().isFlipped)
    }

    // MARK: - Initial layout and setup

    func testTheInitialLayout() throws {
        let tool = try makeTool()
        let list = try listView(of: tool)
        let button = try openButton(of: tool)
        let popup = try popup(of: tool)
        XCTAssertEqual(tool.subviews, [list, button, popup])

        // The list fills the tool above the popup's 26 points and a 5 point margin.
        XCTAssertEqual(list.frame, NSRect(x: 0, y: 0, width: 200, height: 269))
        XCTAssertEqual(list.autoresizingMask, [.width, .height])

        // The button starts at the left of a 23 point strip at the bottom and
        // is then sized to fit its image.
        XCTAssertEqual(button.frame.origin, NSPoint(x: 0, y: 277))
        XCTAssertGreaterThan(button.frame.width, 0)
        XCTAssertEqual(button.autoresizingMask, [.minYMargin])

        // The popup is 26 points tall at the bottom, leaving the button's
        // width and a 5 point margin on the right.
        XCTAssertEqual(popup.frame, NSRect(x: 0, y: 274, width: 200 - button.frame.width - 5, height: 26))
        XCTAssertEqual(popup.autoresizingMask, [.minYMargin, .width])
    }

    func testTheListIsSetUpForTheToolbelt() throws {
        let tool = try makeTool()
        let list = try listView(of: tool)
        XCTAssertTrue(list.delegate === tool)
        XCTAssertTrue(list.dataSource()?.underlyingModel() === ProfileModel.sharedInstance())
        XCTAssertEqual(list.value(forKey: "font") as? NSFont, NSFont.it_toolbelt())
        let table = try XCTUnwrap(list.tableView())
        XCTAssertNil(table.headerView)
        XCTAssertTrue(table.allowsMultipleSelection)
        XCTAssertEqual(table.enclosingScrollView?.drawsBackground, false)
        XCTAssertEqual(table.enclosingScrollView?.scrollerStyle, .overlay)
        XCTAssertEqual(table.backgroundColor, NSColor.clear)
    }

    func testTheOpenButton() throws {
        let tool = try makeTool()
        let button = try openButton(of: tool)
        XCTAssertEqual(button.bezelStyle, .regularSquare)
        XCTAssertFalse(button.isBordered)
        XCTAssertEqual(button.imageScaling, .scaleProportionallyUpOrDown)
        XCTAssertEqual(button.imagePosition, .imageOnly)
        let image = try XCTUnwrap(button.image)
        XCTAssertEqual(image.accessibilityDescription, "Open Profile")
        XCTAssertTrue(button.target === tool)
        XCTAssertEqual(button.action, NSSelectorFromString("open:"))
    }

    func testThePopupMenu() throws {
        let tool = try makeTool()
        let popup = try popup(of: tool)
        let items = popup.itemArray
        XCTAssertEqual(items.map(\.title),
                       ["New Tab", "New Window", "New Horizontal Split", "New Vertical Split", "New Floating Pane"])
        XCTAssertEqual(items.map { $0.action.map(NSStringFromSelector) },
                       ["toolProfilesNewTab:",
                        "toolProfilesNewWindow:",
                        "toolProfilesNewHorizontalSplit:",
                        "toolProfilesNewVerticalSplit:",
                        "toolProfilesNewFloatingPane:"])
        for item in items {
            XCTAssertTrue(item.target === tool, item.title)
            XCTAssertEqual(item.keyEquivalent, "", item.title)
        }
        XCTAssertFalse(popup.pullsDown)
        XCTAssertEqual(popup.indexOfSelectedItem, 0)
        XCTAssertEqual(popup.cell?.controlSize, .small)
        XCTAssertEqual(popup.cell?.font, NSFont.systemFont(ofSize: NSFont.smallSystemFontSize))
    }

    func testTheButtonsAreEnabledOnlyWithASelection() throws {
        let tool = try makeTool()
        let list = try listView(of: tool)
        let button = try openButton(of: tool)
        let popup = try popup(of: tool)
        for control in [button, popup] as [NSControl] {
            let info = try XCTUnwrap(control.infoForBinding(.enabled))
            XCTAssertTrue(info[.observedObject] as AnyObject === list)
            XCTAssertEqual(info[.observedKeyPath] as? String, "hasSelection")
        }
        list.deselectAll()
        XCTAssertFalse(button.isEnabled)
        XCTAssertFalse(popup.isEnabled)
        _ = try addProfileAndSelect(in: tool)
        XCTAssertTrue(button.isEnabled)
        XCTAssertTrue(popup.isEnabled)
    }

    // MARK: - Relayout

    func testRelayoutPlacesTheButtonAfterThePopup() throws {
        let tool = try makeTool()
        let list = try listView(of: tool)
        let button = try openButton(of: tool)
        let popup = try popup(of: tool)
        let buttonSize = button.frame.size
        tool.frame = NSRect(x: 0, y: 0, width: 300, height: 400)
        (tool as AnyObject).toolProfilesRelayout?()

        XCTAssertEqual(list.frame, NSRect(x: 0, y: 0, width: 300, height: 369))
        XCTAssertEqual(popup.frame, NSRect(x: 0, y: 374, width: 300 - buttonSize.width, height: 26))
        // The button is centered on the popup's height, one point higher.
        XCTAssertEqual(button.frame, NSRect(x: 300 - buttonSize.width,
                                            y: (26 - buttonSize.height) / 2 + 374 - 1,
                                            width: buttonSize.width,
                                            height: buttonSize.height))
    }

    // MARK: - Reloading

    func testTheRefreshTerminalNotificationReloadsTheList() throws {
        let tool = try makeTool()
        let list = try listView(of: tool)
        try countingReloads {
            NotificationCenter.default.post(name: .refreshTerminal, object: nil)
        }
        XCTAssertEqual(ToolProfilesRecording.reloadedLists.filter { $0 == ObjectIdentifier(list) }.count, 1)
    }

    func testAWindowBackgroundColorChangeReloadsTheList() throws {
        let tool = try makeTool()
        let list = try listView(of: tool)
        try countingReloads {
            (tool as AnyObject).toolProfilesWindowBackgroundColorDidChange?()
        }
        XCTAssertEqual(ToolProfilesRecording.reloadedLists, [ObjectIdentifier(list)])
    }

    // MARK: - Opening through the popup and the open button

    func testOpenWithNewTabLaunchesInTheCurrentTerminal() throws {
        let (guid, events) = try open(withItemAt: 0)
        XCTAssertEqual(events, [.launch(guid: guid, inCurrentTerminal: true, respectTabbingMode: false, hasCompletion: false)])
    }

    func testOpenWithNewWindowLaunchesInNoTerminal() throws {
        let (guid, events) = try open(withItemAt: 1)
        XCTAssertEqual(events, [.launch(guid: guid, inCurrentTerminal: false, respectTabbingMode: false, hasCompletion: false)])
    }

    func testOpenWithNewHorizontalSplitSplitsTheCurrentSession() throws {
        let (guid, events) = try open(withItemAt: 2)
        XCTAssertEqual(events, [.split(vertically: false, before: false, guid: guid, targetIsCurrentSession: true, hasCompletion: false, hasReady: false)])
    }

    func testOpenWithNewVerticalSplitSplitsTheCurrentSession() throws {
        let (guid, events) = try open(withItemAt: 3)
        XCTAssertEqual(events, [.split(vertically: true, before: false, guid: guid, targetIsCurrentSession: true, hasCompletion: false, hasReady: false)])
    }

    func testOpenWithNewFloatingPaneAddsAFloatingPane() throws {
        let (guid, events) = try open(withItemAt: 4)
        XCTAssertEqual(events, [.floatingPane(guid: guid)])
    }

    // Every selected profile is opened, in the order in which the list shows
    // the profiles from top to bottom. Twelve profiles are selected because a
    // set of that many GUIDs almost never enumerates them in the list's order,
    // so opening them in set order would fail here.
    func testOpenOpensEverySelectedProfileInTheListsOrder() throws {
        let tool = try makeTool()
        var added = [String]()
        for _ in 0..<12 {
            added.append(try addProfile())
        }
        let list = try listView(of: tool)
        list.reloadData()
        let table = try XCTUnwrap(list.tableView())
        table.selectAll(nil)
        let expected = try guidsInRowOrder(of: tool)
        XCTAssertTrue(Set(added).isSubset(of: Set(expected)))
        try recordingLaunches {
            (tool as AnyObject).toolProfilesOpen?(nil)
        }
        XCTAssertEqual(ToolProfilesRecording.events,
                       expected.map { .launch(guid: $0, inCurrentTerminal: true, respectTabbingMode: false, hasCompletion: false) })
    }

    // MARK: - Choosing a row

    func testChoosingARowWithNoModifierOpensANewTab() throws {
        let events = try chooseRow(withModifiers: [])
        XCTAssertEqual(events.count, 1)
        guard case .launch(_, inCurrentTerminal: true, respectTabbingMode: false, hasCompletion: false)? = events.first else {
            XCTFail("\(events)")
            return
        }
    }

    func testChoosingARowWithControlOpensAHorizontalSplit() throws {
        let events = try chooseRow(withModifiers: [.control])
        XCTAssertEqual(events.count, 1)
        guard case .split(vertically: false, before: false, _, targetIsCurrentSession: true, hasCompletion: false, hasReady: false)? = events.first else {
            XCTFail("\(events)")
            return
        }
    }

    // Control is tested before Option, so it wins when both are held.
    func testChoosingARowWithControlAndOptionOpensAHorizontalSplit() throws {
        let events = try chooseRow(withModifiers: [.control, .option])
        XCTAssertEqual(events.count, 1)
        guard case .split(vertically: false, _, _, _, _, _)? = events.first else {
            XCTFail("\(events)")
            return
        }
    }

    func testChoosingARowWithOptionOpensAVerticalSplit() throws {
        let events = try chooseRow(withModifiers: [.option])
        XCTAssertEqual(events.count, 1)
        guard case .split(vertically: true, before: false, _, targetIsCurrentSession: true, hasCompletion: false, hasReady: false)? = events.first else {
            XCTFail("\(events)")
            return
        }
    }

    func testChoosingARowWithShiftOpensANewWindow() throws {
        let events = try chooseRow(withModifiers: [.shift])
        XCTAssertEqual(events.count, 1)
        guard case .launch(_, inCurrentTerminal: false, respectTabbingMode: false, hasCompletion: false)? = events.first else {
            XCTFail("\(events)")
            return
        }
    }

    // Choosing a row with several profiles selected opens every one of them,
    // in the order in which the list shows them from top to bottom. Option
    // makes each one a vertical split of the current session.
    func testChoosingARowOpensEverySelectedProfileInTheListsOrder() throws {
        let tool = try makeTool()
        var added = [String]()
        for _ in 0..<12 {
            added.append(try addProfile())
        }
        let list = try listView(of: tool)
        list.reloadData()
        let table = try XCTUnwrap(list.tableView())
        table.selectAll(nil)
        let expected = try guidsInRowOrder(of: tool)
        XCTAssertTrue(Set(added).isSubset(of: Set(expected)))
        try makeReturnKeyDownCurrent(modifiers: [.option])
        try recordingLaunches {
            (tool as AnyObject).toolProfilesRowSelected?(list)
        }
        XCTAssertEqual(ToolProfilesRecording.events,
                       expected.map { .split(vertically: true, before: false, guid: $0, targetIsCurrentSession: true, hasCompletion: false, hasReady: false) })
    }

    // MARK: - Shutdown

    func testShutdownLeavesTheToolAsItWas() throws {
        let tool = try makeTool()
        let guid = try addProfileAndSelect(in: tool)
        let popup = try popup(of: tool)
        popup.selectItem(at: 3)
        let frames = tool.subviews.map(\.frame)
        try recordingLaunches {
            (tool as AnyObject).toolProfilesShutdown?()
        }
        XCTAssertEqual(ToolProfilesRecording.events, [])
        XCTAssertEqual(try listView(of: tool).selectedGuids, Set([guid]))
        XCTAssertEqual(popup.indexOfSelectedItem, 3)
        XCTAssertEqual(tool.subviews.map(\.frame), frames)
    }

    // MARK: - Restorable state

    func testTheRestorableStateHoldsTheListsState() throws {
        let tool = try makeTool()
        let list = try listView(of: tool)
        let state = try XCTUnwrap((tool as AnyObject).toolProfilesRestorableState?())
        XCTAssertEqual(state.allKeys as? [String], ["iTermToolProfilesProfileListViewState"])
        let listState = try XCTUnwrap(list.restorableState as NSDictionary?)
        XCTAssertEqual(state["iTermToolProfilesProfileListViewState"] as? NSDictionary, listState)
    }

    // The list opens its tags when the state it is given says they were open.
    private func listStateWithOpenTags() throws -> NSDictionary {
        let source = try listView(of: try makeTool())
        source.setTagsOpen(true, animated: false)
        source.tagsFraction = 0.25
        let state = try XCTUnwrap(source.restorableState as NSDictionary?)
        XCTAssertEqual(state.count, 2)
        return state
    }

    func testRestoringFromStatePassesTheListsStateToTheList() throws {
        let listState = try listStateWithOpenTags()
        let tool = try makeTool()
        let list = try listView(of: tool)
        XCTAssertFalse(list.tagsVisible)
        (tool as AnyObject).toolProfilesRestore?(fromState: ["iTermToolProfilesProfileListViewState": listState])
        XCTAssertTrue(list.tagsVisible)
        XCTAssertEqual(list.tagsFraction, 0.25, accuracy: 0.001)
    }

    // A state without the tool's key gives the list nothing to restore, even
    // when the state holds the list's own keys.
    func testRestoringFromStateWithoutTheToolsKeyLeavesTheList() throws {
        let listState = try listStateWithOpenTags()
        let tool = try makeTool()
        let list = try listView(of: tool)
        (tool as AnyObject).toolProfilesRestore?(fromState: listState)
        XCTAssertFalse(list.tagsVisible)
    }

    // MARK: - Teardown

    // When the tool goes away it unbinds both buttons' enabled state from
    // the list, which may outlive it.
    func testTheToolUnbindsTheButtonsWhenItGoesAway() throws {
        weak var weakTool: NSView?
        var list: ProfileListView?
        var button: NSButton?
        var popup: NSPopUpButton?
        try autoreleasepool {
            let tool = try makeTool()
            weakTool = tool
            list = try listView(of: tool)
            button = try openButton(of: tool)
            popup = try self.popup(of: tool)
            XCTAssertNotNil(button?.infoForBinding(.enabled))
            XCTAssertNotNil(popup?.infoForBinding(.enabled))
        }
        XCTAssertNil(weakTool)
        XCTAssertNotNil(list)
        XCTAssertNil(try XCTUnwrap(button).infoForBinding(.enabled))
        XCTAssertNil(try XCTUnwrap(popup).infoForBinding(.enabled))
    }
}
