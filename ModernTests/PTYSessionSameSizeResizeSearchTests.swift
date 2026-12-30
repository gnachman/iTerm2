//
//  PTYSessionSameSizeResizeSearchTests.swift
//  ModernTests
//
//  Issue 13313: in tmux integration, when another pane became active, tmux
//  pushed a window layout update and iTerm2 re-applied the layout, calling
//  -[PTYSession setSize:] on every pane with the size it already had. setSize:
//  cleared the search results and re-ran the search, scrolling to the first
//  result, so a pane the user had scrolled away from its search jumped back to
//  it. A resize to the same size changes nothing about the screen, so it must
//  leave the search and the scroll position alone. A real resize must still
//  re-run the search (issue 12716).
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionSameSizeResizeSearchTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture!

    override func setUpWithError() throws {
        try super.setUpWithError()
        // Enabling Metal after the window appears relays out the session, and a
        // resize changes the search results. Keep the window still.
        setPreferences([kPreferenceKeyUseMetal: false])
        fixture = TerminalWindowTestFixture(engageLayoutEngine: false)
        settle()
    }

    override func tearDown() {
        fixture?.close()
        fixture = nil
        super.tearDown()
    }

    // MARK: - Fixture plumbing

    private var session: PTYSession {
        guard let session = fixture.terminal.currentSession() else {
            it_fatalError("No current session")
        }
        return session
    }

    private var textview: PTYTextView {
        guard let textview = session.textview else {
            it_fatalError("Session has no text view")
        }
        return textview
    }

    private var helper: iTermFindOnPageHelper {
        return textview.findOnPageHelper
    }

    /// Sets preferences for the rest of the test, restoring them afterward.
    private func setPreferences(_ values: [String: Any]) {
        let ud = iTermUserDefaults.userDefaults()
        for (key, value) in values {
            let saved = ud.object(forKey: key)
            addTeardownBlock {
                if let saved {
                    ud.set(saved, forKey: key)
                } else {
                    ud.removeObject(forKey: key)
                }
            }
            ud.set(value, forKey: key)
        }
    }

    private func spin(until condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 15)
        while !condition() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        return condition()
    }

    /// Runs the work already queued on the main queue and run loop, then the
    /// work that queued.
    private func drainMainQueue() {
        for _ in 0..<2 {
            var dispatched = false
            var performed = false
            DispatchQueue.main.async {
                dispatched = true
            }
            RunLoop.main.perform {
                performed = true
            }
            XCTAssertTrue(spin(until: { dispatched && performed }), "The main queue did not drain")
        }
    }

    /// Lets the window finish laying out: waits until the grid and the scroll
    /// view have stayed put for a run of consecutive run loop passes.
    private func settle() {
        drainMainQueue()
        fixture.window.layoutIfNeeded()
        var lastSize = session.screen.size
        var lastFrame = session.view?.scrollview.frame ?? .zero
        var stablePasses = 0
        let stable = spin {
            let size = session.screen.size
            let frame = session.view?.scrollview.frame ?? .zero
            if size.width == lastSize.width && size.height == lastSize.height && NSEqualRects(frame, lastFrame) {
                stablePasses += 1
            } else {
                stablePasses = 0
                lastSize = size
                lastFrame = frame
            }
            return stablePasses >= 30
        }
        XCTAssertTrue(stable, "The window did not stop resizing")
    }

    // MARK: - Content and search

    /// Fills the session with enough lines to scroll, with “NEEDLE” on one
    /// line near the top, so its result is off screen once scrolled to the end.
    private func appendLinesWithNeedleNearTop() {
        let screen = session.screen
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            for i in 0..<300 {
                mutableState.appendString(atCursor: i == 10 ? "NEEDLE here" : "filler \(i)")
                mutableState.appendCarriageReturnLineFeed()
            }
        })
        screen.waitForQueuedTokensForTesting()
        // Redrawing removes the search results on lines written since the last
        // redraw. Get that out of the way before searching.
        _ = textview.refresh()
    }

    private func waitForSearchToFinish() {
        XCTAssertTrue(spin(until: { !helper.findInProgress }), "Search did not finish")
    }

    private func resultLines() -> [Int64] {
        return helper.searchResults.array.map { $0.safeAbsStartY }.sorted()
    }

    /// Searches for NEEDLE (which scrolls to it), then scrolls to the end, away
    /// from the result. Returns the visible line range at the end.
    private func searchThenScrollAway() throws -> VT100GridRange {
        appendLinesWithNeedleNearTop()
        session.showFindPanel()
        let driver = try XCTUnwrap(session.view?.findDriver)
        driver.refreshSearchResults(forQuery: "NEEDLE", mode: .caseSensitiveSubstring)
        waitForSearchToFinish()
        XCTAssertEqual(resultLines().count, 1, "Setup: exactly one line contains NEEDLE")

        textview.scrollEnd()
        drainMainQueue()
        let visible = textview.rangeOfVisibleLines
        let needleLine = Int32(10)
        XCTAssertFalse(visible.location <= needleLine && needleLine < visible.location + visible.length,
                       "Setup: after scrolling to the end the result is off screen (visible \(visible.location)+\(visible.length))")
        return visible
    }

    // MARK: - Tests

    /// The bug: re-applying a tmux layout set the pane's existing size and the
    /// pane scrolled back to its search result.
    func testSettingTheSameSizeDoesNotScrollToTheSearchResult() throws {
        let before = try searchThenScrollAway()

        session.setSize(session.screen.size)
        waitForSearchToFinish()
        drainMainQueue()

        let after = textview.rangeOfVisibleLines
        XCTAssertEqual(after.location, before.location,
                       "Setting the size the session already has must not scroll it")
        XCTAssertEqual(after.length, before.length)
    }

    /// Nothing about the screen changed, so the results found so far are still
    /// right: keep them rather than clearing them and searching again.
    func testSettingTheSameSizeKeepsTheSearchResults() throws {
        _ = try searchThenScrollAway()
        let before = resultLines()

        session.setSize(session.screen.size)

        XCTAssertFalse(helper.findInProgress, "Setting the same size must not start a new search")
        XCTAssertEqual(resultLines(), before, "Setting the same size must keep the search results")
    }

    /// Issue 12716: when the size really changes, the search still runs again
    /// so the results match the reflowed text.
    func testChangingTheSizeStillRefreshesTheSearch() throws {
        _ = try searchThenScrollAway()

        let size = session.screen.size
        session.setSize(VT100GridSizeMake(size.width - 5, size.height))
        // The old result would survive a skipped refresh (it's in history, off
        // screen), so check that a new search started rather than only
        // counting results afterward.
        XCTAssertTrue(helper.findInProgress, "A real resize must start a new search")
        waitForSearchToFinish()

        XCTAssertEqual(resultLines().count, 1, "A real resize must search again and find the result")
    }
}
