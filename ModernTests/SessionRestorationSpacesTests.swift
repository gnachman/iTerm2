//
//  SessionRestorationSpacesTests.swift
//  ModernTests
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

/// A window whose visibility is set by the test, so no window has to go on screen.
private final class StubWindow: NSWindow {
    var stubIsVisible = true
    var stubIsMiniaturized = false
    override var isVisible: Bool { stubIsVisible }
    override var isMiniaturized: Bool { stubIsMiniaturized }
}

final class SessionRestorationSpacesTests: XCTestCase {
    private let space: [String: Any] = ["UUID": "6A1B5A4C-0000-4000-8000-000000000001",
                                        "Display": "Main",
                                        "Index": 2]
    private let otherSpace: [String: Any] = ["UUID": "6A1B5A4C-0000-4000-8000-000000000002",
                                             "Display": "Main",
                                             "Index": 3]
    private var moves = [(NSWindow, [String: Any])]()
    private var enabled = true
    private var nextLaunchRestoresSpaces = true
    private var appIsHidden = false
    private var appIsActive = true
    private var onAnotherSpace = true
    private var facts: LaunchRestorationFacts!
    private var center: NotificationCenter!

    override func setUp() {
        super.setUp()
        facts = LaunchRestorationFacts()
        center = NotificationCenter()
    }

    private func makeSpaces(restoresWindowsToTheirSpaces: Bool = true) -> SessionRestorationSpaces {
        let spaces = SessionRestorationSpaces(facts: facts,
                                              settingIsOn: { [unowned self] in enabled },
                                              nextLaunchRestoresSpaces: { [unowned self] in nextLaunchRestoresSpaces },
                                              appIsHidden: { [unowned self] in appIsHidden },
                                              appIsActive: { [unowned self] in appIsActive },
                                              notificationCenter: center,
                                              move: { [unowned self] window, value in
            moves.append((window, value))
        },
                                              isOnAnotherSpace: { [unowned self] _ in onAnotherSpace })
        spaces.restoresWindowsToTheirSpaces = restoresWindowsToTheirSpaces
        return spaces
    }

    private func makeWindow() -> StubWindow {
        StubWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.titled],
                   backing: .buffered,
                   defer: true)
    }

    // Restores one window the way session restoration does: its Space is registered before its
    // tabs are restored, restoring its first tab orders it in (unless it was saved minimized), and
    // then its restoration finishes.
    private func restore(_ window: StubWindow, with spaces: SessionRestorationSpaces) {
        let isVisible = window.stubIsVisible
        window.stubIsVisible = false
        spaces.window(window, willBeRestoredToSpace: space)
        window.stubIsVisible = isVisible
        spaces.windowDidFinishRestoring(window)
    }

    private func finishLaunching(relaunchedByLoginWindow: Bool = false) {
        facts.applicationDidFinishLaunching(relaunchedByLoginWindow: relaunchedByLoginWindow)
    }

    // The case this exists for: macOS has no saved state for iTerm2, so AppKit asks to restore no
    // window. Once the launch's facts are known, iTerm2 moves each window to its Space before it
    // is ordered in, which restoring its first tab does. Until its restoration has finished, it
    // is not ordered front, for any of its tabs, so macOS doesn't switch to its desktop. It is
    // moved again once its restoration has finished, which does nothing if it is already there.
    func testWindowMovesToSavedSpaceBeforeItIsOrderedInWhenAppKitRestoresNothing() {
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsVisible = false
        finishLaunching()
        spaces.window(window, willBeRestoredToSpace: space)
        XCTAssertEqual(moves.count, 1, "Moves before it is ordered in")
        XCTAssertTrue(moves.first?.0 === window)
        XCTAssertEqual(moves.first.map { $0.1 as NSDictionary }, space as NSDictionary)

        XCTAssertTrue(spaces.shouldOrderInBehind(window, isBeingRestored: true), "Its desktop isn't the current one")
        window.stubIsVisible = true
        XCTAssertTrue(spaces.shouldOrderInBehind(window, isBeingRestored: true), "Asked again for each tab")
        XCTAssertEqual(moves.count, 1)
        XCTAssertTrue(spaces.isWaitingToMove(window), "Until its restoration has finished")

        spaces.windowDidFinishRestoring(window)
        XCTAssertEqual(moves.count, 2)
        XCTAssertFalse(spaces.isWaitingToMove(window))
        XCTAssertFalse(spaces.shouldOrderInBehind(window, isBeingRestored: true), "Ordered front as usual from now on")
    }

    // A window whose saved desktop is the current one is ordered front, as usual.
    func testWindowOnTheCurrentDesktopIsOrderedFront() {
        onAnotherSpace = false
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsVisible = false
        finishLaunching()
        spaces.window(window, willBeRestoredToSpace: space)
        XCTAssertEqual(moves.count, 1)
        XCTAssertFalse(spaces.shouldOrderInBehind(window, isBeingRestored: true))
    }

    // While iTerm2 isn't active, ordering a window front doesn't switch desktops, so it is ordered
    // front as usual. The answer follows iTerm2 becoming active while the window is restored.
    func testWindowIsOrderedFrontWhileITermIsNotActive() {
        appIsActive = false
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsVisible = false
        finishLaunching()
        spaces.window(window, willBeRestoredToSpace: space)
        XCTAssertEqual(moves.count, 1, "Moved before it is ordered in all the same")
        XCTAssertFalse(spaces.shouldOrderInBehind(window, isBeingRestored: true))
        appIsActive = true
        XCTAssertTrue(spaces.shouldOrderInBehind(window, isBeingRestored: true))
    }

    // Once a window's own tabs are restored, showing it (the user switches to it, say) orders it
    // front, also while other windows are still being restored.
    func testWindowIsOrderedFrontWhenItIsNotBeingRestored() {
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsVisible = false
        finishLaunching()
        spaces.window(window, willBeRestoredToSpace: space)
        XCTAssertFalse(spaces.shouldOrderInBehind(window, isBeingRestored: false))
    }

    // A window whose restoration finishes while iTerm2 is hidden stays registered, to be moved
    // again when iTerm2 is unhidden, but from then on it is ordered front as usual.
    func testWindowIsOrderedFrontOnceRestoredWhileHidden() {
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsVisible = false
        finishLaunching()
        spaces.window(window, willBeRestoredToSpace: space)
        XCTAssertTrue(spaces.shouldOrderInBehind(window, isBeingRestored: true))
        appIsHidden = true
        spaces.windowDidFinishRestoring(window)
        XCTAssertFalse(spaces.shouldOrderInBehind(window, isBeingRestored: true))
    }

    // Only a window moved before it was ordered in is kept from being ordered front: not one
    // registered before the launch's facts were known, not one that isn't being restored, and
    // not one whose moves were cancelled.
    func testOnlyAWindowMovedBeforeItsOrderInIsKeptFromTheFront() {
        let spaces = makeSpaces()
        let early = makeWindow()
        early.stubIsVisible = false
        spaces.window(early, willBeRestoredToSpace: space)
        XCTAssertFalse(spaces.shouldOrderInBehind(early, isBeingRestored: true))
        XCTAssertFalse(spaces.shouldOrderInBehind(makeWindow(), isBeingRestored: true))

        finishLaunching()
        let cancelled = makeWindow()
        cancelled.stubIsVisible = false
        spaces.window(cancelled, willBeRestoredToSpace: space)
        spaces.cancelMoves()
        XCTAssertFalse(spaces.shouldOrderInBehind(cancelled, isBeingRestored: true))
    }

    // A window whose restoration starts before the launch's facts are known can't be moved before
    // it is ordered in. It is ordered in as usual and moved once they are known.
    func testWindowOrderedInBeforeTheFactsAreKnownMovesWhenTheyAre() {
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsVisible = false
        spaces.window(window, willBeRestoredToSpace: space)
        XCTAssertFalse(spaces.shouldOrderInBehind(window, isBeingRestored: true))
        window.stubIsVisible = true
        XCTAssertTrue(moves.isEmpty)
        finishLaunching()
        XCTAssertEqual(moves.count, 1)
        XCTAssertTrue(spaces.isWaitingToMove(window))
        XCTAssertFalse(spaces.shouldOrderInBehind(window, isBeingRestored: true))
    }

    // The setting can be turned off, and AppKit can ask for a window, while a window is being
    // restored. It is then ordered front as usual and not moved again.
    func testWindowIsOrderedFrontOnceTheSettingIsOffOrAppKitRestoresAWindow() {
        let spaces = makeSpaces()
        finishLaunching()
        let first = makeWindow()
        first.stubIsVisible = false
        spaces.window(first, willBeRestoredToSpace: space)
        XCTAssertEqual(moves.count, 1)
        enabled = false
        XCTAssertFalse(spaces.shouldOrderInBehind(first, isBeingRestored: true))
        spaces.windowDidFinishRestoring(first)
        XCTAssertEqual(moves.count, 1)

        enabled = true
        let second = makeWindow()
        second.stubIsVisible = false
        spaces.window(second, willBeRestoredToSpace: space)
        XCTAssertEqual(moves.count, 2)
        facts.appKitWillRestoreWindow(identifier: "late")
        XCTAssertFalse(spaces.shouldOrderInBehind(second, isBeingRestored: true))
        second.stubIsVisible = true
        spaces.windowDidFinishRestoring(second)
        XCTAssertEqual(moves.count, 2)
    }

    // Whether a window joins all Spaces comes from its first tab's profile, after the window was
    // registered. Such a window is ordered front as usual, not moved again, and nothing waits
    // for it.
    func testWindowThatTurnsOutToJoinAllSpacesIsNotMovedAgain() {
        let spaces = makeSpaces()
        finishLaunching()
        let window = makeWindow()
        window.stubIsVisible = false
        spaces.window(window, willBeRestoredToSpace: space)
        XCTAssertEqual(moves.count, 1, "Moved before it is ordered in, before that was known")
        window.collectionBehavior.insert(.canJoinAllSpaces)
        XCTAssertFalse(spaces.shouldOrderInBehind(window, isBeingRestored: true), "It is on every desktop")
        window.stubIsVisible = true
        spaces.windowDidFinishRestoring(window)
        XCTAssertEqual(moves.count, 1)
        XCTAssertFalse(spaces.isWaitingToMove(window))
    }

    // A window that is minimized, or belongs to a hidden iTerm2, isn't moved before its
    // restoration has finished, nor kept from the front: it takes the later path.
    func testWindowNotOnScreenDoesNotMoveBeforeItsRestorationHasFinished() {
        let spaces = makeSpaces()
        let minimized = makeWindow()
        minimized.stubIsMiniaturized = true
        finishLaunching()
        spaces.window(minimized, willBeRestoredToSpace: space)
        XCTAssertFalse(spaces.shouldOrderInBehind(minimized, isBeingRestored: true))
        XCTAssertTrue(moves.isEmpty)

        appIsHidden = true
        let hidden = makeWindow()
        hidden.stubIsVisible = false
        spaces.window(hidden, willBeRestoredToSpace: space)
        XCTAssertFalse(spaces.shouldOrderInBehind(hidden, isBeingRestored: true))
        XCTAssertTrue(moves.isEmpty)
    }

    // The decision behind iTermWindowSpace.isOnAnotherSpace(_:): a window on one Space that isn't
    // the one its display shows, whatever that one is.
    func testIsOnAnotherSpace() {
        XCTAssertTrue(iTermWindowSpace.isOnAnotherSpace(spaceIDs: [4], currentSpaceID: 3))
        XCTAssertFalse(iTermWindowSpace.isOnAnotherSpace(spaceIDs: [3], currentSpaceID: 3))
        XCTAssertTrue(iTermWindowSpace.isOnAnotherSpace(spaceIDs: [4], currentSpaceID: 99),
                      "A full screen app's Space is current")
        XCTAssertFalse(iTermWindowSpace.isOnAnotherSpace(spaceIDs: [], currentSpaceID: 3))
        XCTAssertFalse(iTermWindowSpace.isOnAnotherSpace(spaceIDs: [3, 4], currentSpaceID: 3))
        XCTAssertFalse(iTermWindowSpace.isOnAnotherSpace(spaceIDs: nil, currentSpaceID: 3))
        XCTAssertFalse(iTermWindowSpace.isOnAnotherSpace(spaceIDs: [4], currentSpaceID: nil))
    }

    // iTerm2's restoration can finish before applicationDidFinishLaunching, when whether
    // loginwindow relaunched iTerm2 becomes known. The move waits for it.
    func testMoveWaitsForApplicationDidFinishLaunching() {
        let spaces = makeSpaces()
        let window = makeWindow()
        restore(window, with: spaces)
        XCTAssertTrue(moves.isEmpty)
        XCTAssertTrue(spaces.isWaitingToMove(window), "The Spaces notice must wait for this window")
        finishLaunching()
        XCTAssertEqual(moves.count, 2, "Once as soon as the facts are known, and once for the finished restoration")
        XCTAssertFalse(spaces.isWaitingToMove(window))
    }

    // After a restart or logout, loginwindow relaunches iTerm2 and AppKit restores Spaces itself.
    func testNothingMovesWhenRelaunchedByLoginWindow() {
        let spaces = makeSpaces()
        let window = makeWindow()
        restore(window, with: spaces)
        finishLaunching(relaunchedByLoginWindow: true)
        XCTAssertTrue(moves.isEmpty)
        XCTAssertFalse(spaces.isWaitingToMove(window))
    }

    // Launch-wide: one window AppKit restores means macOS has saved state and is placing windows,
    // so no window moves, including ones AppKit asked about after iTerm2 had loaded them.
    func testNothingMovesWhenAppKitRestoresAnyWindow() {
        let spaces = makeSpaces()
        let first = makeWindow()
        let second = makeWindow()
        restore(first, with: spaces)
        facts.appKitWillRestoreWindow(identifier: "some window")
        restore(second, with: spaces)
        finishLaunching()
        XCTAssertTrue(moves.isEmpty)
        XCTAssertFalse(spaces.isWaitingToMove(first))
        XCTAssertFalse(spaces.isWaitingToMove(second))
    }

    // A window that would be moved again (here, minimized) is not moved if AppKit turns out to be
    // restoring windows after all.
    func testLateAppKitRestorationStopsRemainingMoves() {
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsMiniaturized = true
        restore(window, with: spaces)
        finishLaunching()
        XCTAssertEqual(moves.count, 1)

        facts.appKitWillRestoreWindow(identifier: "late")
        window.stubIsMiniaturized = false
        center.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        XCTAssertEqual(moves.count, 1)
        XCTAssertFalse(spaces.isWaitingToMove(window))
    }

    // Finishing a window's restoration again moves it no further.
    func testWindowMovesOnlyOnce() {
        let spaces = makeSpaces()
        let window = makeWindow()
        finishLaunching()
        restore(window, with: spaces)
        XCTAssertEqual(moves.count, 2, "Before it is ordered in, and once restored")
        spaces.windowDidFinishRestoring(window)
        XCTAssertEqual(moves.count, 2)
    }

    // With “Restore windows to same Spaces” off, windows open on the current Space.
    func testNothingMovesWhenWindowsDoNotGoBackToTheirSpaces() {
        let spaces = makeSpaces(restoresWindowsToTheirSpaces: false)
        finishLaunching()
        restore(makeWindow(), with: spaces)
        XCTAssertTrue(moves.isEmpty)
    }

    // The advanced setting turns the whole thing off.
    func testNothingMovesWhenTheAdvancedSettingIsOff() {
        enabled = false
        let spaces = makeSpaces()
        finishLaunching()
        restore(makeWindow(), with: spaces)
        XCTAssertTrue(moves.isEmpty)
    }

    // A minimized window waits to be moved again. If the user turns the advanced setting off
    // meanwhile, it stays where it is when it comes back.
    func testMinimizedWindowIsNotMovedAgainAfterTheSettingIsTurnedOff() {
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsMiniaturized = true
        finishLaunching()
        restore(window, with: spaces)
        XCTAssertEqual(moves.count, 1)

        enabled = false
        window.stubIsMiniaturized = false
        center.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        XCTAssertEqual(moves.count, 1)
        XCTAssertFalse(spaces.isWaitingToMove(window))
    }

    // “Restore Windows to Current Space” in the Spaces notice cancels the moves still to come.
    func testCancelledMinimizedWindowIsNotMovedWhenDeminiaturized() {
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsMiniaturized = true
        finishLaunching()
        restore(window, with: spaces)
        XCTAssertEqual(moves.count, 1)

        spaces.cancelMoves()
        window.stubIsMiniaturized = false
        center.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        XCTAssertEqual(moves.count, 1)
        XCTAssertFalse(spaces.isWaitingToMove(window))
    }

    // A window minimized at quit is restored minimized. It is moved at once, and again when it is
    // deminiaturized, in case showing it put it on the current Space. Meanwhile the Spaces notice
    // doesn't wait for it.
    func testMinimizedWindowMovesAtOnceAndAgainWhenDeminiaturized() {
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsMiniaturized = true
        finishLaunching()
        restore(window, with: spaces)
        XCTAssertEqual(moves.count, 1, "Moves while minimized")
        XCTAssertFalse(spaces.isWaitingToMove(window))

        window.stubIsMiniaturized = false
        center.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        XCTAssertEqual(moves.count, 2)
        XCTAssertEqual(moves.last.map { $0.1 as NSDictionary }, space as NSDictionary)

        center.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        XCTAssertEqual(moves.count, 2, "Moves again only once")
    }

    // iTerm2 launched hidden (a login item set to Hide, or `open -j`): its windows aren't on
    // screen. They are moved at once and again when iTerm2 is unhidden.
    func testWindowsOfAHiddenLaunchMoveAtOnceAndAgainWhenUnhidden() {
        appIsHidden = true
        let spaces = makeSpaces()
        let first = makeWindow()
        let second = makeWindow()
        first.stubIsVisible = false
        second.stubIsVisible = false
        restore(first, with: spaces)
        restore(second, with: spaces)
        finishLaunching()
        XCTAssertEqual(moves.count, 2, "Moves while hidden")
        XCTAssertFalse(spaces.isWaitingToMove(first), "The Spaces notice must not wait for them")
        XCTAssertFalse(spaces.isWaitingToMove(second))

        appIsHidden = false
        first.stubIsVisible = true
        second.stubIsVisible = true
        center.post(name: NSApplication.didUnhideNotification, object: nil)
        XCTAssertEqual(moves.count, 4)

        center.post(name: NSApplication.didUnhideNotification, object: nil)
        XCTAssertEqual(moves.count, 4, "Moves again only once")
    }

    // A window still minimized when iTerm2 is unhidden waits for its own deminiaturize.
    func testMinimizedWindowOfAHiddenLaunchWaitsUntilDeminiaturized() {
        appIsHidden = true
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsMiniaturized = true
        finishLaunching()
        restore(window, with: spaces)
        XCTAssertEqual(moves.count, 1)

        appIsHidden = false
        center.post(name: NSApplication.didUnhideNotification, object: nil)
        XCTAssertEqual(moves.count, 2, "Tried again, still minimized")

        window.stubIsMiniaturized = false
        center.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        XCTAssertEqual(moves.count, 3)
        center.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        XCTAssertEqual(moves.count, 3)
    }

    // A window that isn't on screen when its restoration has finished (and isn't minimized or
    // hidden with the app) isn't moved then: ordering it in later would put it on the current
    // Space anyway. It was moved before it was to be ordered in, which is harmless.
    func testOrderedOutWindowIsNotMovedOnceRestored() {
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsVisible = false
        finishLaunching()
        restore(window, with: spaces)
        XCTAssertEqual(moves.count, 1)
        XCTAssertFalse(spaces.isWaitingToMove(window))
    }

    func testWindowWithoutSavedSpaceIsNotMoved() {
        let spaces = makeSpaces()
        finishLaunching()
        spaces.windowDidFinishRestoring(makeWindow())
        spaces.windowDidFinishRestoring(nil)
        XCTAssertTrue(moves.isEmpty)
    }

    // MARK: - What a save records

    func testSaveRecordsTheCurrentSpaceOfAWindowThatIsNotWaiting() {
        let spaces = makeSpaces()
        XCTAssertEqual(spaces.spaceToSave(for: makeWindow(), current: { otherSpace }).map { $0 as NSDictionary },
                       otherSpace as NSDictionary)
    }

    // Until a restored window is moved, the window server reports the Space it happens to be on.
    // A save then (the one at the end of restoration, or quitting before a minimized window comes
    // back) keeps the Space it was restored from, without asking the window server.
    func testSaveKeepsTheRestoredSpaceUntilTheWindowIsMoved() {
        let spaces = makeSpaces()
        let window = makeWindow()
        restore(window, with: spaces)
        XCTAssertEqual(spaces.spaceToSave(for: window, current: { XCTFail("Must not ask"); return otherSpace })
                        .map { $0 as NSDictionary },
                       space as NSDictionary)

        finishLaunching()
        XCTAssertEqual(moves.count, 2)
        XCTAssertEqual(spaces.spaceToSave(for: window, current: { otherSpace }).map { $0 as NSDictionary },
                       otherSpace as NSDictionary, "Once moved, the window server knows")
    }

    func testSaveKeepsTheRestoredSpaceOfAMinimizedWindowUntilItIsDeminiaturized() {
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsMiniaturized = true
        finishLaunching()
        restore(window, with: spaces)
        XCTAssertEqual(spaces.spaceToSave(for: window, current: { nil }).map { $0 as NSDictionary },
                       space as NSDictionary)

        window.stubIsMiniaturized = false
        center.post(name: NSWindow.didDeminiaturizeNotification, object: window)
        XCTAssertEqual(spaces.spaceToSave(for: window, current: { otherSpace }).map { $0 as NSDictionary },
                       otherSpace as NSDictionary)
    }

    // With the advanced setting off, nothing is saved and the window server isn't asked.
    func testSaveRecordsNothingWhenTheAdvancedSettingIsOff() {
        enabled = false
        let spaces = makeSpaces()
        XCTAssertNil(spaces.spaceToSave(for: makeWindow(), current: { XCTFail("Must not ask"); return otherSpace }))
    }

    // With “Restore windows to same Spaces” off and no update restart pending, the next launch
    // won't use a saved Space, so nothing is saved and the window server isn't asked.
    func testSaveRecordsNothingWhenTheNextLaunchWontRestoreSpaces() {
        nextLaunchRestoresSpaces = false
        let spaces = makeSpaces()
        XCTAssertNil(spaces.spaceToSave(for: makeWindow(), current: { XCTFail("Must not ask"); return otherSpace }))
    }

    // The value a save records goes into the window's restorable state through the graph
    // encoder adapter, and comes back as a dictionary under the arrangement's key.
    func testSpaceValueRoundTripsThroughTheGraphEncoderAdapter() throws {
        let encoder = iTermGraphEncoder(key: "", identifier: "", generation: 1)
        let adapter = iTermGraphEncoderAdapter(graphEncoder: encoder)
        adapter.setObject(space, forKey: iTermWindowSpace.arrangementKey)
        let record = try XCTUnwrap(encoder.record)
        let arrangement = try XCTUnwrap(record.propertyListValue as? NSDictionary)
        XCTAssertEqual(arrangement[iTermWindowSpace.arrangementKey] as? NSDictionary,
                       space as NSDictionary)
    }
}
