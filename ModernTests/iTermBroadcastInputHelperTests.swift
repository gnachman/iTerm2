//
//  iTermBroadcastInputHelperTests.swift
//  ModernTests
//
//  Characterization tests of iTermBroadcastInputHelper, which decides which
//  sessions of a window receive broadcast input. The helper learns about the
//  window's tabs and sessions only through its delegate, so these tests give
//  it a fake window: tabs of session identifiers, a current tab and session,
//  the tabs that broadcast to all of their panes, and the sessions that have
//  exited.
//

import XCTest
@testable import iTerm2SharedARC

/// A window as the broadcast helper sees it through its delegate.
private final class FakeBroadcastWindow: NSObject, iTermBroadcastInputHelperDelegate {
    /// Each tab's session identifiers, in order.
    var tabs: [[String]] = [["a", "b", "c"], ["d", "e"]]
    var currentTabIndex = 0
    var currentSession: String? = "a"
    var exited = Set<String>()
    /// Indexes of the tabs whose panes all receive broadcast input.
    var broadcastingTabs = Set<Int>()

    /// The delegate calls that change something, in order.
    var events = [String]()

    private func live(_ sessions: [String], includeExited: Bool) -> [String] {
        includeExited ? sessions : sessions.filter { !exited.contains($0) }
    }

    func broadcastInputHelperSessions(inCurrentTab helper: iTermBroadcastInputHelper,
                                      includeExited: Bool) -> [String] {
        live(tabs[currentTabIndex], includeExited: includeExited)
    }

    func broadcastInputHelper(_ helper: iTermBroadcastInputHelper,
                              sessionsInTabWithSession session: String,
                              includeExited: Bool) -> [String] {
        live(tabs.first { $0.contains(session) } ?? [], includeExited: includeExited)
    }

    func broadcastInputHelperSessions(inAllTabs helper: iTermBroadcastInputHelper,
                                      includeExited: Bool) -> [String] {
        live(tabs.flatMap { $0 }, includeExited: includeExited)
    }

    func broadcastInputHelperCurrentSession(_ helper: iTermBroadcastInputHelper) -> String? {
        currentSession
    }

    func broadcastInputHelperDidUpdate(_ helper: iTermBroadcastInputHelper) {
        events.append("didUpdate")
    }

    func broadcastInputHelperCurrentTabIsBroadcasting(_ helper: iTermBroadcastInputHelper) -> Bool {
        broadcastingTabs.contains(currentTabIndex)
    }

    func broadcastInputHelperAnyTabIsBroadcasting(_ helper: iTermBroadcastInputHelper) -> Bool {
        !broadcastingTabs.isEmpty
    }

    func broadcastInputHelperSetNoTabBroadcasting(_ helper: iTermBroadcastInputHelper) {
        events.append("setNoTabBroadcasting")
        broadcastingTabs.removeAll()
    }

    func broadcastInputHelper(_ helper: iTermBroadcastInputHelper,
                              setCurrentTabBroadcasting broadcasting: Bool) {
        events.append("setCurrentTabBroadcasting:\(broadcasting)")
        if broadcasting {
            broadcastingTabs.insert(currentTabIndex)
        } else {
            broadcastingTabs.remove(currentTabIndex)
        }
    }

    func broadcastInputHelperWindow(forWarnings helper: iTermBroadcastInputHelper) -> NSWindow? {
        nil
    }

    func broadcastInputHelper(_ helper: iTermBroadcastInputHelper,
                              tabWithSessionIsBroadcasting sessionID: String) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.contains(sessionID) }) else {
            return false
        }
        return broadcastingTabs.contains(index)
    }
}

/// Answers every warning with a chosen button and records what it showed.
private final class BroadcastWarningRecorder: NSObject, iTermWarningHandler {
    var response: NSApplication.ModalResponse = .alertFirstButtonReturn
    var texts = [String]()
    var identifiers = [String?]()
    var buttons = [[String]]()
    var offeredToRemember = [Bool]()

    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        texts.append(alert.informativeText)
        identifiers.append(identifier)
        buttons.append(alert.buttons.map { $0.title })
        offeredToRemember.append(alert.showsSuppressionButton)
        return response
    }
}

final class iTermBroadcastInputHelperTests: XCTestCase {
    private var window: FakeBroadcastWindow!
    private var helper: iTermBroadcastInputHelper!
    private var warnings: BroadcastWarningRecorder!
    private var previousWarningHandler: iTermWarningHandler?
    private var notificationCount = 0
    private var observer: NSObjectProtocol?

    override func setUp() {
        super.setUp()
        window = FakeBroadcastWindow()
        helper = iTermBroadcastInputHelper()
        helper.delegate = window
        warnings = BroadcastWarningRecorder()
        previousWarningHandler = iTermWarning.warningHandler()
        iTermWarning.setWarningHandler(warnings)
        notificationCount = 0
        observer = NotificationCenter.default.addObserver(
            forName: Notification.Name("iTermBroadcastDomainsDidChangeNotification"),
            object: nil,
            queue: nil) { [weak self] _ in
                self?.notificationCount += 1
            }
    }

    override func tearDown() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        iTermWarning.setWarningHandler(previousWarningHandler)
        helper = nil
        window = nil
        warnings = nil
        super.tearDown()
    }

    /// Puts the helper in a mode, accepting the warning, and forgets what that recorded.
    private func enter(_ mode: BroadcastMode) {
        helper.broadcastMode = mode
        XCTAssertEqual(helper.broadcastMode, mode)
        resetRecords()
    }

    /// Makes the helper broadcast to custom domains and forgets what that recorded.
    private func enterCustom(_ domains: Set<Set<String>>) {
        helper.broadcastDomains = domains
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_CUSTOM)
        resetRecords()
    }

    private func resetRecords() {
        window.events = []
        warnings.texts = []
        warnings.identifiers = []
        warnings.buttons = []
        warnings.offeredToRemember = []
        notificationCount = 0
    }

    private func broadcastSessionIDs() -> Set<String>? {
        // A private method with no caller; it is reached by its selector.
        helper.perform(NSSelectorFromString("broadcastSessionIDs"))?.takeUnretainedValue() as? Set<String>
    }

    // MARK: - init

    func testNewHelperIsOffWithNoDomainsAndNoSources() {
        let fresh = iTermBroadcastInputHelper()
        XCTAssertEqual(fresh.broadcastMode, .BROADCAST_OFF)
        XCTAssertEqual(fresh.broadcastDomains, [])
        XCTAssertEqual(fresh.sources, Set<String>())
    }

    // MARK: - broadcastMode

    func testAllPanesReadsAsOffWhileTheCurrentTabIsNotBroadcasting() {
        enter(.BROADCAST_TO_ALL_PANES)
        window.currentTabIndex = 1
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_OFF)
        window.currentTabIndex = 0
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_TO_ALL_PANES)
    }

    // MARK: - toggleSession:

    func testToggleWhileOffMakesADomainOfTheSessionAndTheCurrentSession() {
        helper.toggleSession("c")
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_CUSTOM)
        XCTAssertEqual(helper.broadcastDomains, [["a", "c"]])
        XCTAssertEqual(window.events, ["didUpdate"])
        XCTAssertEqual(notificationCount, 1)
        XCTAssertEqual(warnings.texts, [])
    }

    func testToggleWithNoCurrentSessionMakesADomainOfTheSessionAlone() {
        window.currentSession = nil
        helper.toggleSession("c")
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_CUSTOM)
        XCTAssertEqual(helper.broadcastDomains, [["c"]])
    }

    func testToggleWhileBroadcastingToAllPanesRemovesTheSessionFromTheCurrentTab() {
        window.exited = ["c"]
        enter(.BROADCAST_TO_ALL_PANES)
        helper.toggleSession("b")
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_CUSTOM)
        // Exited sessions stay in the domain.
        XCTAssertEqual(helper.broadcastDomains, [["a", "c"]])
        XCTAssertEqual(window.events, ["setCurrentTabBroadcasting:false", "didUpdate"])
        XCTAssertEqual(notificationCount, 1)
    }

    func testToggleWhileBroadcastingToAllTabsRemovesTheSessionFromAllSessions() {
        window.exited = ["e"]
        enter(.BROADCAST_TO_ALL_TABS)
        helper.toggleSession("d")
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_CUSTOM)
        XCTAssertEqual(helper.broadcastDomains, [["a", "b", "c", "e"]])
        XCTAssertEqual(window.events, ["didUpdate"])
    }

    func testToggleAddsTheSessionToTheOnlyDomain() {
        enterCustom([["b", "c"]])
        helper.toggleSession("e")
        XCTAssertEqual(helper.broadcastDomains, [["b", "c", "e"]])
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_CUSTOM)
    }

    func testToggleRemovesTheSessionAndDropsDomainsLeftWithOneSession() {
        enterCustom([["a", "b"], ["c", "d", "e"]])
        helper.toggleSession("a")
        XCTAssertEqual(helper.broadcastDomains, [["c", "d", "e"]])
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_CUSTOM)
        helper.toggleSession("d")
        XCTAssertEqual(helper.broadcastDomains, [["c", "e"]])
    }

    func testToggleRemovingTheLastDomainTurnsBroadcastingOff() {
        enterCustom([["a", "b"]])
        helper.toggleSession("b")
        XCTAssertEqual(helper.broadcastDomains, [])
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_OFF)
        XCTAssertEqual(window.events, ["didUpdate"])
        XCTAssertEqual(notificationCount, 1)
    }

    func testToggleWithTwoDomainsAddsTheSessionToTheCurrentSessionsDomain() {
        enterCustom([["a", "b"], ["c", "d"]])
        window.currentSession = "c"
        helper.toggleSession("e")
        XCTAssertEqual(helper.broadcastDomains, [["a", "b"], ["c", "d", "e"]])
    }

    func testToggleWithTwoDomainsAndTheCurrentSessionInNeitherAddsToOne() {
        enterCustom([["a", "b"], ["c", "d"]])
        window.currentSession = "e"
        helper.toggleSession("e")
        let domains = helper.broadcastDomains
        XCTAssertTrue(domains == [["a", "b", "e"], ["c", "d"]] || domains == [["a", "b"], ["c", "d", "e"]],
                      "\(domains)")
    }

    // MARK: - broadcastDomains

    func testSettingDomainsDropsUnknownSessionsAndDomainsOfOneSession() {
        window.exited = ["e"]
        helper.broadcastDomains = [["a", "b", "nonexistent"], ["c", "gone"], ["d", "e"]]
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_CUSTOM)
        // Exited sessions are valid members.
        XCTAssertEqual(helper.broadcastDomains, [["a", "b"], ["d", "e"]])
        XCTAssertEqual(window.events, ["setNoTabBroadcasting", "didUpdate"])
        XCTAssertEqual(notificationCount, 1)
        XCTAssertEqual(warnings.texts, [])
    }

    func testSettingOverlappingDomainsGivesEachSessionOneDomain() {
        helper.broadcastDomains = [["a", "b"], ["b", "c"]]
        // Which domain keeps the shared session is not specified.
        let domains = helper.broadcastDomains
        XCTAssertTrue(domains == [["a", "b"]] || domains == [["b", "c"]], "\(domains)")
    }

    func testSettingDomainsReplacesAllPanesBroadcasting() {
        enter(.BROADCAST_TO_ALL_PANES)
        helper.broadcastDomains = [["d", "e"]]
        XCTAssertEqual(window.broadcastingTabs, [])
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_CUSTOM)
        XCTAssertEqual(helper.broadcastDomains, [["d", "e"]])
    }

    func testSettingNoValidDomainsWhileOffDoesNothing() {
        helper.broadcastDomains = [["a"], ["nonexistent", "gone"]]
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_OFF)
        XCTAssertEqual(helper.broadcastDomains, [])
        XCTAssertEqual(window.events, [])
        XCTAssertEqual(notificationCount, 0)
    }

    func testSettingNoDomainsWhileCustomTurnsBroadcastingOff() {
        enterCustom([["a", "b"]])
        helper.broadcastDomains = []
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_OFF)
        XCTAssertEqual(helper.broadcastDomains, [])
        XCTAssertEqual(window.events, ["setNoTabBroadcasting", "didUpdate"])
        XCTAssertEqual(notificationCount, 1)
    }

    // MARK: - setBroadcastMode:

    func testTurningOnAllTabsWarnsAndStopsTheCurrentTabBroadcasting() {
        window.broadcastingTabs = [1]
        window.exited = ["e"]
        helper.broadcastMode = .BROADCAST_TO_ALL_TABS
        // The count includes exited sessions.
        XCTAssertEqual(warnings.texts, ["Keyboard input will be sent to 5 panes across all tabs in this window."])
        XCTAssertEqual(warnings.identifiers, ["NoSyncSuppressBroadcastInputWarning"])
        XCTAssertEqual(warnings.buttons, [[iTermLocalizedOK(), iTermLocalizedCancel()]])
        XCTAssertEqual(warnings.offeredToRemember, [true])
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_TO_ALL_TABS)
        XCTAssertEqual(window.events, ["setCurrentTabBroadcasting:false", "didUpdate"])
        XCTAssertEqual(window.broadcastingTabs, [1])
        XCTAssertEqual(notificationCount, 1)
    }

    func testDecliningTheWarningLeavesBroadcastingOff() {
        warnings.response = .alertSecondButtonReturn
        helper.broadcastMode = .BROADCAST_TO_ALL_TABS
        XCTAssertEqual(warnings.texts.count, 1)
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_OFF)
        XCTAssertEqual(window.events, [])
        XCTAssertEqual(notificationCount, 0)
    }

    func testTurningOnAllPanesWarnsAndMakesTheCurrentTabBroadcast() {
        window.currentTabIndex = 1
        window.exited = ["e"]
        helper.broadcastMode = .BROADCAST_TO_ALL_PANES
        // The count leaves out exited sessions.
        XCTAssertEqual(warnings.texts, ["Keyboard input will be sent to all panes in the current tab."])
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_TO_ALL_PANES)
        XCTAssertEqual(window.events, ["setCurrentTabBroadcasting:true", "didUpdate"])
        XCTAssertEqual(window.broadcastingTabs, [1])
        XCTAssertEqual(notificationCount, 1)

        // The mode reads as off in a tab that is not broadcasting, so turning on
        // another tab warns again.
        resetRecords()
        window.currentTabIndex = 0
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_OFF)
        helper.broadcastMode = .BROADCAST_TO_ALL_PANES
        XCTAssertEqual(warnings.texts, ["Keyboard input will be sent to 3 panes in the current tab."])
        XCTAssertEqual(window.broadcastingTabs, [0, 1])
    }

    func testChoosingAllPanesAgainTurnsTheCurrentTabOff() {
        enter(.BROADCAST_TO_ALL_PANES)
        helper.broadcastMode = .BROADCAST_TO_ALL_PANES
        XCTAssertEqual(warnings.texts, [])
        XCTAssertEqual(window.events, ["setCurrentTabBroadcasting:false", "didUpdate"])
        XCTAssertEqual(window.broadcastingTabs, [])
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_OFF)
        XCTAssertEqual(notificationCount, 1)
    }

    func testChoosingAllTabsAgainOnlyNotifies() {
        enter(.BROADCAST_TO_ALL_TABS)
        helper.broadcastMode = .BROADCAST_TO_ALL_TABS
        XCTAssertEqual(warnings.texts, [])
        XCTAssertEqual(window.events, ["didUpdate"])
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_TO_ALL_TABS)
        XCTAssertEqual(notificationCount, 1)
    }

    func testChoosingOffFromAllTabsDoesNotWarn() {
        enter(.BROADCAST_TO_ALL_TABS)
        helper.broadcastMode = .BROADCAST_OFF
        XCTAssertEqual(warnings.texts, [])
        XCTAssertEqual(window.events, ["setCurrentTabBroadcasting:false", "didUpdate"])
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_OFF)
        XCTAssertEqual(notificationCount, 1)
    }

    func testChoosingCustomFromOffWarnsAndKeepsNoDomains() {
        helper.broadcastMode = .BROADCAST_CUSTOM
        XCTAssertEqual(warnings.texts, ["Keyboard input will be sent to multiple sessions."])
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_CUSTOM)
        XCTAssertEqual(helper.broadcastDomains, [])
        XCTAssertEqual(window.events, ["setCurrentTabBroadcasting:false", "didUpdate"])
    }

    func testChoosingCustomAgainKeepsTheDomainsWithoutWarning() {
        enterCustom([["a", "b"]])
        helper.broadcastMode = .BROADCAST_CUSTOM
        XCTAssertEqual(warnings.texts, [])
        XCTAssertEqual(helper.broadcastMode, .BROADCAST_CUSTOM)
        XCTAssertEqual(helper.broadcastDomains, [["a", "b"]])
        XCTAssertEqual(window.events, ["setCurrentTabBroadcasting:false", "didUpdate"])
    }

    func testWarningForAllTabsWithOneSession() {
        window.tabs = [["a"]]
        helper.broadcastMode = .BROADCAST_TO_ALL_TABS
        XCTAssertEqual(warnings.texts, ["Keyboard input will be sent to all panes in all tabs in this window."])
    }

    // MARK: - shouldBroadcastToSessionWithID:fromSessionWithGUID:

    func testShouldBroadcastWhileOffOrToAllTabs() {
        XCTAssertFalse(helper.shouldBroadcastToSession(withID: "a", fromSessionWithGUID: "a"))
        enter(.BROADCAST_TO_ALL_TABS)
        XCTAssertTrue(helper.shouldBroadcastToSession(withID: "a", fromSessionWithGUID: "a"))
        XCTAssertTrue(helper.shouldBroadcastToSession(withID: "nonexistent", fromSessionWithGUID: nil))
    }

    func testShouldBroadcastToAllPanesAsksWhetherTheSessionsTabBroadcasts() {
        enter(.BROADCAST_TO_ALL_PANES)
        XCTAssertTrue(helper.shouldBroadcastToSession(withID: "b", fromSessionWithGUID: "a"))
        XCTAssertFalse(helper.shouldBroadcastToSession(withID: "d", fromSessionWithGUID: "a"))
        XCTAssertFalse(helper.shouldBroadcastToSession(withID: "nonexistent", fromSessionWithGUID: "a"))
    }

    func testShouldBroadcastToCustomDomainsOnlyToTheirMembers() {
        enterCustom([["a", "b"], ["d", "e"]])
        XCTAssertTrue(helper.shouldBroadcastToSession(withID: "b", fromSessionWithGUID: nil))
        XCTAssertTrue(helper.shouldBroadcastToSession(withID: "e", fromSessionWithGUID: "a"))
        XCTAssertFalse(helper.shouldBroadcastToSession(withID: "c", fromSessionWithGUID: "c"))
    }

    func testABroadcastSourceStopsOtherSendersInItsDomain() {
        enterCustom([["a", "b", "c"], ["d", "e"]])
        helper.sources = ["a"]
        XCTAssertTrue(helper.shouldBroadcastToSession(withID: "b", fromSessionWithGUID: "a"))
        XCTAssertFalse(helper.shouldBroadcastToSession(withID: "b", fromSessionWithGUID: "c"))
        // With no sender the source does not matter.
        XCTAssertTrue(helper.shouldBroadcastToSession(withID: "b", fromSessionWithGUID: nil))
        // The other domain has no source.
        XCTAssertTrue(helper.shouldBroadcastToSession(withID: "d", fromSessionWithGUID: "e"))
        helper.sources = nil
        XCTAssertTrue(helper.shouldBroadcastToSession(withID: "b", fromSessionWithGUID: "c"))
    }

    // MARK: - domainContainingSession:

    func testDomainContainingSessionInEachMode() {
        window.exited = ["e"]
        XCTAssertNil(helper.domainContainingSession("a"))

        enter(.BROADCAST_TO_ALL_TABS)
        XCTAssertEqual(helper.domainContainingSession("a"), ["a", "b", "c", "d", "e"])

        helper.broadcastMode = .BROADCAST_OFF
        window.currentTabIndex = 1
        enter(.BROADCAST_TO_ALL_PANES)
        XCTAssertNil(helper.domainContainingSession("a"))
        XCTAssertEqual(helper.domainContainingSession("d"), ["d", "e"])

        enterCustom([["a", "b"], ["c", "d"]])
        XCTAssertEqual(helper.domainContainingSession("d"), ["c", "d"])
        XCTAssertNil(helper.domainContainingSession("e"))
    }

    // MARK: - currentDomain

    func testCurrentDomainInEachMode() {
        window.exited = ["c"]
        XCTAssertEqual(helper.currentDomain(), [])

        enter(.BROADCAST_TO_ALL_TABS)
        XCTAssertEqual(helper.currentDomain(), ["a", "b", "c", "d", "e"])

        helper.broadcastMode = .BROADCAST_OFF
        enter(.BROADCAST_TO_ALL_PANES)
        XCTAssertEqual(helper.currentDomain(), ["a", "b", "c"])
        window.currentTabIndex = 1
        XCTAssertEqual(helper.currentDomain(), [])

        enterCustom([["a", "b"], ["d", "e"]])
        XCTAssertEqual(helper.currentDomain(), ["a", "b"])
        window.currentSession = "c"
        XCTAssertNil(helper.currentDomain())
    }

    // MARK: - broadcastSessionIDs

    func testBroadcastSessionIDsLeaveOutExitedSessions() {
        window.exited = ["c", "e"]
        XCTAssertEqual(broadcastSessionIDs(), [])

        enter(.BROADCAST_TO_ALL_TABS)
        XCTAssertEqual(broadcastSessionIDs(), ["a", "b", "d"])

        helper.broadcastMode = .BROADCAST_OFF
        enter(.BROADCAST_TO_ALL_PANES)
        XCTAssertEqual(broadcastSessionIDs(), ["a", "b"])

        enterCustom([["a", "b", "c"], ["d", "e"]])
        XCTAssertEqual(broadcastSessionIDs(), ["a", "b"])
    }
}
