//
//  WorkgroupPeerSwapStandInTests.swift
//  ModernTests
//
//  While a filter (or Instant Replay, or another overlay) is showing, the tab holds a synthetic
//  stand-in rather than the workgroup member it stands in for. Switching to another peer, as
//  clicking its result in Global Search does, must end the stand-in and swap the peer in.
//

import XCTest
@testable import iTerm2SharedARC

final class WorkgroupPeerSwapStandInTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture!

    override func setUp() {
        super.setUp()
        fixture = TerminalWindowTestFixture()
    }

    override func tearDown() {
        fixture.close()
        fixture = nil
        super.tearDown()
    }

    private struct Group {
        var tab: PTYTab
        var leader: PTYSession
        var peer: PTYSession
        var port: PTYSessionPeerPort
    }

    /// The leader is in the window's tab and the peer is in none.
    private func makeGroup() -> Group {
        let tab = fixture.terminal.currentTab()!
        let leader = tab.activeSession!
        let peer = PTYSession(synthetic: false)!
        peer.profile = leader.profile
        fixture.terminal.setupSession(peer, with: nil)
        peer.delegate = nil
        let port = PTYSessionPeerPort(peers: ["ROOT": iTermPromise(value: leader),
                                              "P1": iTermPromise(value: peer)],
                                      activeSessionIdentifier: "ROOT",
                                      leaderIdentifier: "ROOT")
        return Group(tab: tab, leader: leader, peer: peer, port: port)
    }

    /// Opens a filter on the session and returns its stand-in.
    private func filter(_ session: PTYSession, in tab: PTYTab) throws -> PTYSession {
        tab.session(session, setFilter: "needle")
        let standIn = try XCTUnwrap(tab.activeSession)
        XCTAssertTrue(standIn.live === session, "precondition: the tab shows a stand-in")
        XCTAssertFalse(contains(tab, session), "precondition: the tab doesn't hold the live session")
        return standIn
    }

    private func contains(_ tab: PTYTab, _ session: PTYSession) -> Bool {
        return tab.sessions().contains { $0 === session }
    }

    private func assertShowsOnlyPeer(_ group: Group,
                                     insteadOf standIn: PTYSession,
                                     file: StaticString = #filePath,
                                     line: UInt = #line) {
        XCTAssertEqual(group.tab.sessions().count, 1, file: file, line: line)
        XCTAssertTrue(contains(group.tab, group.peer), "the peer is in the tab", file: file, line: line)
        XCTAssertTrue(group.tab.activeSession === group.peer, file: file, line: line)
        XCTAssertTrue(group.port.activeSession === group.peer, file: file, line: line)
        XCTAssertNotNil(group.peer.view?.superview, file: file, line: line)
        XCTAssertNil(group.leader.view?.superview, file: file, line: line)
        XCTAssertNil(standIn.live, "the stand-in is retired", file: file, line: line)
        XCTAssertFalse(group.leader.exited, file: file, line: line)
        XCTAssertEqual(group.leader.contentSubscribers?.count ?? 0, 0,
                       "the filter stops reading the hidden session",
                       file: file, line: line)
    }

    func testRevealingNeverShownPeerEndsFilter() throws {
        let group = makeGroup()
        let standIn = try filter(group.leader, in: group.tab)
        group.peer.reveal()
        assertShowsOnlyPeer(group, insteadOf: standIn)
    }

    // A peer that was shown before keeps the tab as its delegate while hidden.
    func testRevealingPreviouslyShownPeerEndsFilter() throws {
        let group = makeGroup()
        group.peer.reveal()
        group.leader.reveal()
        XCTAssertTrue(contains(group.tab, group.leader), "precondition: the leader is back")
        XCTAssertTrue(group.peer.delegate === group.tab, "precondition: the peer kept its tab")
        let standIn = try filter(group.leader, in: group.tab)
        group.peer.reveal()
        assertShowsOnlyPeer(group, insteadOf: standIn)
    }

    func testSwitchingBackAfterFilterEndedShowsLiveSession() throws {
        let group = makeGroup()
        _ = try filter(group.leader, in: group.tab)
        group.peer.reveal()
        group.leader.reveal()
        XCTAssertTrue(contains(group.tab, group.leader))
        XCTAssertFalse(contains(group.tab, group.peer))
        XCTAssertTrue(group.tab.activeSession === group.leader)
    }

    // Other stand-ins, such as the one for taking a screenshot, have no filter.
    func testRevealingPeerEndsStandInWithoutFilter() throws {
        let group = makeGroup()
        let standIn = try XCTUnwrap(group.tab.enterScreenshotMode(for: group.leader))
        XCTAssertTrue(standIn.live === group.leader, "precondition: the tab shows a stand-in")
        group.peer.reveal()
        assertShowsOnlyPeer(group, insteadOf: standIn)
    }

    /// Gives the session a status bar.
    private func showStatusBar(in session: PTYSession) throws {
        var profile = try XCTUnwrap(session.profile)
        profile[KEY_SHOW_STATUS_BAR] = true
        session.profile = profile
        session.setPreferencesFromAddressBookEntry(profile)
        XCTAssertNotNil(session.statusBarViewController, "precondition")
    }

    /// Does what Shell > Make Screenshot does: shows the panel for a stand-in and leaves screenshot
    /// mode when the panel closes. `closed` is called each time the panel reports that it closed.
    private func makeScreenshot(of session: PTYSession,
                                in tab: PTYTab,
                                closed: @escaping () -> Void) throws -> PTYSession {
        let standIn = try XCTUnwrap(tab.enterScreenshotMode(for: session))
        let textView = try XCTUnwrap(standIn.textview)
        let info = iTermScreenshotTerminalInfo(totalLines: Int(standIn.screen.numberOfLines()),
                                               visibleLines: Int(standIn.screen.height()),
                                               firstVisibleLine: 0,
                                               lineHeight: textView.lineHeight,
                                               terminalHeight: textView.frame.height,
                                               textView: textView)
        iTermScreenshotPanel.show(forSession: standIn, terminalInfo: info, tab: tab) { _ in
            closed()
            tab.exitScreenshotMode(for: standIn)
        }
        return standIn
    }

    // Taking the stand-in's view out of the window closes the panel, which leaves screenshot mode.
    // That must not end the stand-in a second time while it is already being ended.
    func testRevealingPeerWhileScreenshotPanelIsOpenKeepsStatusBar() throws {
        let group = makeGroup()
        try showStatusBar(in: group.leader)
        let statusBar = try XCTUnwrap(group.leader.statusBarViewController)
        var timesClosed = 0
        let standIn = try makeScreenshot(of: group.leader, in: group.tab) { timesClosed += 1 }
        XCTAssertTrue(standIn.statusBarViewController === statusBar, "precondition")

        group.peer.reveal()
        assertShowsOnlyPeer(group, insteadOf: standIn)
        XCTAssertEqual(timesClosed, 1, "the panel closes")
        XCTAssertTrue(group.leader.statusBarViewController === statusBar)
        // The view gets this from its find driver, so it's nil if the driver was lost.
        XCTAssertTrue(group.leader.view?.findDriverDelegate === group.leader)

        group.leader.reveal()
        XCTAssertTrue(group.tab.activeSession === group.leader)
        XCTAssertTrue(group.leader.statusBarViewController === statusBar)
    }

    // The usual way out of screenshot mode: the panel closes first.
    func testClosingScreenshotPanelKeepsStatusBar() throws {
        let group = makeGroup()
        try showStatusBar(in: group.leader)
        let statusBar = try XCTUnwrap(group.leader.statusBarViewController)
        var timesClosed = 0
        let standIn = try makeScreenshot(of: group.leader, in: group.tab) { timesClosed += 1 }
        iTermScreenshotPanel.closePanel(forSession: standIn)
        XCTAssertEqual(timesClosed, 1)
        XCTAssertNil(standIn.live)
        XCTAssertTrue(group.tab.activeSession === group.leader)
        XCTAssertTrue(group.leader.statusBarViewController === statusBar)
    }

    // The swap is refused while a session holds the tab's resize lock, so the filter must stay.
    func testRefusedSwapKeepsFilter() throws {
        let group = makeGroup()
        let standIn = try filter(group.leader, in: group.tab)
        group.tab.lockedSession = standIn
        group.peer.reveal()
        group.tab.lockedSession = nil
        XCTAssertTrue(contains(group.tab, standIn))
        XCTAssertTrue(standIn.live === group.leader)
        XCTAssertNotNil(standIn.filter)
    }

    // A filter in a pane outside the peer group is left alone.
    func testRevealingPeerKeepsFilterOfUnrelatedPane() throws {
        let group = makeGroup()
        let other = fixture.split(group.leader, vertically: true)
        group.tab.setActiveSession(other)
        let standIn = try filter(other, in: group.tab)
        group.peer.reveal()
        XCTAssertTrue(contains(group.tab, group.peer))
        XCTAssertTrue(contains(group.tab, standIn))
        XCTAssertTrue(standIn.live === other)
    }

    // Workgroups switch peers by themselves, which must not take focus from the tab in front.
    func testSwitchingPeerInBackgroundTabKeepsFocus() throws {
        let group = makeGroup()
        let standIn = try filter(group.leader, in: group.tab)
        let front = fixture.addTab()
        XCTAssertFalse(fixture.terminal.currentTab() === group.tab, "precondition: in the background")
        fixture.window.makeFirstResponder(front.mainResponder)
        let responder = fixture.window.firstResponder
        group.peer.revealAsPeerWithoutActivatingWindow()
        assertShowsOnlyPeer(group, insteadOf: standIn)
        XCTAssertTrue(fixture.window.firstResponder === responder)
    }

    // A text field being edited is not itself the first responder; the window's field editor is.
    func testSwitchingPeerInBackgroundTabKeepsEditingTextField() throws {
        let group = makeGroup()
        let standIn = try filter(group.leader, in: group.tab)
        _ = fixture.addTab()
        let field = NSTextField(string: "typing")
        field.frame = NSRect(x: 0, y: 0, width: 100, height: 22)
        fixture.window.contentView!.addSubview(field)
        defer { field.removeFromSuperview() }
        XCTAssertTrue(fixture.window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        editor.selectedRange = NSRange(location: 2, length: 1)
        group.peer.revealAsPeerWithoutActivatingWindow()
        assertShowsOnlyPeer(group, insteadOf: standIn)
        XCTAssertTrue(field.currentEditor() === editor, "the field is still being edited")
        XCTAssertTrue(fixture.window.firstResponder === editor)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 2, length: 1))
    }

    /// Starts Instant Replay on the session and returns its stand-in.
    private func replay(_ session: PTYSession, in tab: PTYTab) throws -> PTYSession {
        session.screen.save(toDvr: nil)
        try XCTUnwrap(tab.realParentWindow()).replay(session)
        let standIn = try XCTUnwrap(tab.activeSession)
        XCTAssertTrue(standIn.live === session, "precondition: the tab shows a replay")
        XCTAssertNotNil(standIn.dvr)
        XCTAssertNotNil(standIn.savedWindowFrameForInstantReplay)
        return standIn
    }

    func testSwitchingPeerInBackgroundTabDuringReplayKeepsWindowFrame() throws {
        // Make the other tab first because creating a session ends the replay in the current tab.
        fixture.addTab()
        fixture.terminal.tabView().selectTabViewItem(at: 0)
        let group = makeGroup()
        let standIn = try replay(group.leader, in: group.tab)
        fixture.terminal.tabView().selectTabViewItem(at: 1)
        XCTAssertFalse(fixture.terminal.currentTab() === group.tab, "precondition: in the background")
        var frame = fixture.window.frame
        frame.origin.x += 30
        frame.size.width += 80
        frame.size.height += 60
        fixture.window.setFrame(frame, display: true)
        let before = fixture.window.frame
        XCTAssertTrue(standIn.live === group.leader, "precondition: still replaying")
        let saved = try XCTUnwrap(standIn.savedWindowFrameForInstantReplay).rectValue
        XCTAssertNotEqual(before, saved, "precondition")
        group.peer.revealAsPeerWithoutActivatingWindow()
        assertShowsOnlyPeer(group, insteadOf: standIn)
        XCTAssertEqual(fixture.window.frame, before)
    }

    func testSwitchingPeerDuringReplayClosesPanel() throws {
        let group = makeGroup()
        let standIn = try replay(group.leader, in: group.tab)
        XCTAssertTrue(fixture.terminal.inInstantReplay(), "precondition")
        group.peer.reveal()
        assertShowsOnlyPeer(group, insteadOf: standIn)
        XCTAssertFalse(fixture.terminal.inInstantReplay())
    }

    /// The view is nullable. A live session without one has no find driver or status bar view to
    /// give to its stand-in.
    func testStandInForSessionWithoutAView() throws {
        let live = try XCTUnwrap(PTYSession(synthetic: false))
        let standIn = try XCTUnwrap(PTYSession(synthetic: true))
        standIn.view = SessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertNil(live.view, "precondition")
        standIn.live = live
        XCTAssertTrue(standIn.live === live)
        standIn.live = nil
    }

    // MARK: - Stacked stand-ins

    /// Filters the leader, then makes a screenshot of the filtered session.
    private func stackStandIns(_ group: Group) throws -> (filter: PTYSession, screenshot: PTYSession) {
        let filter = try self.filter(group.leader, in: group.tab)
        let screenshot = try makeScreenshot(of: filter, in: group.tab) {}
        XCTAssertTrue(screenshot.live === filter, "precondition")
        XCTAssertTrue(filter.live === group.leader, "precondition")
        XCTAssertFalse(contains(group.tab, filter), "precondition")
        return (filter, screenshot)
    }

    func testRevealingPeerEndsStackedStandIns() throws {
        let group = makeGroup()
        try showStatusBar(in: group.leader)
        let statusBar = try XCTUnwrap(group.leader.statusBarViewController)
        let standIns = try stackStandIns(group)
        group.peer.reveal()
        assertShowsOnlyPeer(group, insteadOf: standIns.screenshot)
        XCTAssertNil(standIns.filter.live)
        XCTAssertTrue(group.leader.statusBarViewController === statusBar)
    }

    func testGlobalSearchLooksThroughStackedStandIns() throws {
        let group = makeGroup()
        let standIns = try stackStandIns(group)
        let searched = PTYSession.sessionsToSearchGlobally(inTabs: group.tab.sessions())
        XCTAssertEqual(Set(searched.map { $0.guid }), [group.leader.guid, group.peer.guid])
        group.leader.revealForGlobalSearch()
        XCTAssertNil(standIns.screenshot.live)
        XCTAssertNil(standIns.filter.live)
        XCTAssertTrue(group.tab.activeSession === group.leader)
    }

    // A filtered session without peers is searched as filtered. Its results are in the stand-in.
    func testGlobalSearchRevealsFilterUnderScreenshot() throws {
        let tab = fixture.terminal.currentTab()!
        let session = tab.activeSession!
        let filter = try self.filter(session, in: tab)
        let screenshot = try makeScreenshot(of: filter, in: tab) {}
        filter.revealForGlobalSearch()
        XCTAssertNil(screenshot.live)
        XCTAssertTrue(tab.activeSession === filter)
        XCTAssertTrue(filter.live === session, "the filter stays")
    }

    // MARK: - Automatic switches

    private func assertSwitchesAutomaticallyOnlyWithoutOverlay(_ group: Group,
                                                               standIn: PTYSession,
                                                               line: UInt = #line) {
        let live = standIn.live
        group.peer.revealAsPeerAutomatically()
        XCTAssertTrue(contains(group.tab, standIn), "the overlay stays", line: line)
        XCTAssertNotNil(live, line: line)
        XCTAssertTrue(standIn.live === live, line: line)
        XCTAssertEqual(group.port.activeSessionIdentifier, "ROOT",
                       "the port stays in step with the pane", line: line)

        group.tab.endStandIn(covering: group.leader)
        group.peer.revealAsPeerAutomatically()
        assertShowsOnlyPeer(group, insteadOf: standIn, line: line)
    }

    func testAutomaticSwitchKeepsFilter() throws {
        let group = makeGroup()
        let standIn = try filter(group.leader, in: group.tab)
        assertSwitchesAutomaticallyOnlyWithoutOverlay(group, standIn: standIn)
    }

    func testAutomaticSwitchKeepsReplay() throws {
        let group = makeGroup()
        let standIn = try replay(group.leader, in: group.tab)
        assertSwitchesAutomaticallyOnlyWithoutOverlay(group, standIn: standIn)
    }

    func testAutomaticSwitchKeepsScreenshotPanelOpen() throws {
        let group = makeGroup()
        var timesClosed = 0
        let standIn = try makeScreenshot(of: group.leader, in: group.tab) { timesClosed += 1 }
        group.peer.revealAsPeerAutomatically()
        XCTAssertEqual(timesClosed, 0)
        assertSwitchesAutomaticallyOnlyWithoutOverlay(group, standIn: standIn)
    }

    func testAutomaticSwitchKeepsStackedStandIns() throws {
        let group = makeGroup()
        let standIns = try stackStandIns(group)
        assertSwitchesAutomaticallyOnlyWithoutOverlay(group, standIn: standIns.screenshot)
    }

    // The automatic review request starts the review but leaves the filter alone.
    func testAutomaticReviewRequestKeepsFilter() throws {
        let tab = fixture.terminal.currentTab()!
        let leader = tab.activeSession!
        let spawner = FakeWorkgroupSpawner()
        spawner.sessionFactory = { [fixture] in
            let session = PTYSession(synthetic: false)!
            session.profile = leader.profile
            fixture!.terminal.setupSession(session, with: nil)
            session.delegate = nil
            return session
        }
        let root = WGFix.makeRoot()
        let review = WGFix.makePeer(parentID: root.uniqueIdentifier, mode: .codeReview)
        let instance = try XCTUnwrap(iTermWorkgroupInstance.enter(
            workgroup: WGFix.wrap(name: "review", sessions: [root, review]),
            on: leader,
            spawner: spawner))
        defer { instance.teardown() }
        let reviewer = try XCTUnwrap(spawner.session(forConfigID: review.uniqueIdentifier))
        reviewer.workgroupSessionMode = .codeReview
        var started = 0
        func present() throws {
            let view: SessionView = try XCTUnwrap(reviewer.view)
            view.presentCodeReviewPromptOverlay(defaultPrompt: "Review") { _ in started += 1 }
        }
        try present()

        let standIn = try filter(leader, in: tab)
        XCTAssertTrue(instance.requestCodeReviewFromSoleReviewSession())
        XCTAssertEqual(started, 1)
        XCTAssertTrue(contains(tab, standIn))
        XCTAssertEqual(instance.peerPort.activeSessionIdentifier, root.uniqueIdentifier)

        tab.endStandIn(covering: leader)
        try present()
        XCTAssertTrue(instance.requestCodeReviewFromSoleReviewSession())
        XCTAssertTrue(tab.activeSession === reviewer, "with no overlay, it switches")
    }

    // MARK: - Global Search

    // Search while the leader is filtered, click a result in the hidden peer, then one in the leader.
    func testGlobalSearchResultsSurviveRevealingHiddenPeer() throws {
        let group = makeGroup()
        let standIn = try filter(group.leader, in: group.tab)
        let searched = PTYSession.sessionsToSearchGlobally(inTabs: group.tab.sessions())
        XCTAssertEqual(Set(searched.map { $0.guid }), [group.leader.guid, group.peer.guid])
        let peer = try XCTUnwrap(searched.first { $0 === group.peer })
        let leader = try XCTUnwrap(searched.first { $0 === group.leader })

        peer.revealForGlobalSearch()
        assertShowsOnlyPeer(group, insteadOf: standIn)

        leader.revealForGlobalSearch()
        XCTAssertTrue(contains(group.tab, leader))
        XCTAssertFalse(contains(group.tab, peer))
        XCTAssertTrue(group.tab.activeSession === leader)
    }

    /// Leaves a replay of the leader in a background tab, in a window resized since it began.
    private func replayInBackgroundTab() throws -> (group: Group, standIn: PTYSession, originalFrame: NSRect) {
        // Make the other tab first because creating a session ends the replay in the current tab.
        fixture.addTab()
        fixture.terminal.tabView().selectTabViewItem(at: 0)
        let group = makeGroup()
        let standIn = try replay(group.leader, in: group.tab)
        let original = try XCTUnwrap(standIn.savedWindowFrameForInstantReplay).rectValue
        fixture.terminal.tabView().selectTabViewItem(at: 1)
        var frame = fixture.window.frame
        frame.size.width -= 80
        frame.size.height -= 60
        fixture.window.setFrame(frame, display: true)
        XCTAssertNotEqual(fixture.window.frame, original, "precondition")
        XCTAssertFalse(fixture.terminal.currentTab() === group.tab, "precondition: in the background")
        XCTAssertTrue(standIn.live === group.leader, "precondition: still replaying")
        return (group, standIn, original)
    }

    // Unlike a switch the user didn't ask for, revealing brings the tab forward, so leaving the
    // replay puts the window back as usual.
    func testGlobalSearchRevealOfReplayedSessionInBackgroundTabRestoresWindowFrame() throws {
        let (group, standIn, originalFrame) = try replayInBackgroundTab()
        group.leader.revealForGlobalSearch()
        XCTAssertNil(standIn.live)
        XCTAssertTrue(fixture.terminal.currentTab() === group.tab)
        XCTAssertTrue(group.tab.activeSession === group.leader)
        XCTAssertEqual(fixture.window.frame, originalFrame)
    }

    func testGlobalSearchRevealOfPeerOfReplayedSessionInBackgroundTabRestoresWindowFrame() throws {
        let (group, standIn, originalFrame) = try replayInBackgroundTab()
        group.peer.revealForGlobalSearch()
        assertShowsOnlyPeer(group, insteadOf: standIn)
        XCTAssertTrue(fixture.terminal.currentTab() === group.tab)
        XCTAssertEqual(fixture.window.frame, originalFrame)
    }

    // The leader is the selected peer, so no swap happens that would end its filter.
    func testGlobalSearchRevealsFilteredLeaderByEndingFilter() throws {
        let group = makeGroup()
        let standIn = try filter(group.leader, in: group.tab)
        _ = fixture.addTab()
        group.leader.revealForGlobalSearch()
        XCTAssertNil(standIn.live)
        XCTAssertTrue(contains(group.tab, group.leader))
        XCTAssertTrue(group.tab.activeSession === group.leader)
        XCTAssertTrue(fixture.terminal.currentTab() === group.tab)
        XCTAssertTrue(fixture.window.firstResponder === group.leader.mainResponder)
    }
}
