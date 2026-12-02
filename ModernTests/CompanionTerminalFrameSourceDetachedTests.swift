//
//  CompanionTerminalFrameSourceDetachedTests.swift
//  ModernTests
//
//  A session that is not on screen (a hidden workgroup peer) has its textview
//  detached, so nothing reports its changes. The companion stream's frame
//  source has to find them itself, including output that redraws cells in
//  place without scrolling or moving the cursor, like a spinner.
//

import XCTest
@testable import iTerm2SharedARC

final class CompanionTerminalFrameSourceDetachedTests: XCTestCase {
    private var session: PTYSession!

    override func setUpWithError() throws {
        let frameSize = NSSize(width: 400, height: 300)
        session = try XCTUnwrap(PTYSession(synthetic: true))
        // Every session the app sizes has a profile, which supplies its font and colors.
        session.profile = try XCTUnwrap(ProfileModel.sharedInstance()?.defaultBookmark())
        let parent = iTermHeadlessWindowController(frame: NSRect(origin: .zero, size: frameSize))
        session.setScreenSize(frameSize, parent: parent)
        try XCTUnwrap(session.textview).dataSource = nil
    }

    override func tearDown() {
        session = nil
    }

    private func write(_ string: String) {
        session.inject(string.data(using: .utf8)!)
        session.screen.waitForQueuedTokensForTesting()
    }

    func testOverwritingACellInPlaceIsAChange() {
        let source = CompanionTerminalFrameSource(session: session)
        write("A")
        source.tick()
        let before = source.contentLastChangedAt
        // Replace the A with a B, leaving the cursor where it was.
        write("\rB")
        source.tick()
        XCTAssertGreaterThan(source.contentLastChangedAt, before)
    }

    func testTickWithoutOutputIsNotAChange() {
        let source = CompanionTerminalFrameSource(session: session)
        write("A")
        source.tick()
        let before = source.contentLastChangedAt
        source.tick()
        XCTAssertEqual(source.contentLastChangedAt, before)
    }

    /// After the session scrolls, its scroll state is kept until it is shown
    /// again (for the textview to apply), so every later sync copies all the
    /// lines. Idle output after that must still not count as a change.
    func testTickWithoutOutputAfterScrollingIsNotAChange() {
        let source = CompanionTerminalFrameSource(session: session)
        write(String(repeating: "x\r\n", count: 100))
        source.tick()
        let before = source.contentLastChangedAt
        source.tick()
        XCTAssertEqual(source.contentLastChangedAt, before)
        source.tick()
        XCTAssertEqual(source.contentLastChangedAt, before)
    }

    /// Output after scrolling still counts.
    func testOutputAfterScrollingIsAChange() {
        let source = CompanionTerminalFrameSource(session: session)
        write(String(repeating: "x\r\n", count: 100))
        source.tick()
        source.tick()
        let before = source.contentLastChangedAt
        write("A\rB")
        source.tick()
        XCTAssertGreaterThan(source.contentLastChangedAt, before)
    }

    /// The mutation thread can sync on its own between ticks. What that sync
    /// brought in still counts as a change.
    func testChangeBroughtInByAnotherSyncIsAChange() {
        let source = CompanionTerminalFrameSource(session: session)
        write("A")
        source.tick()
        let before = source.contentLastChangedAt
        write("\rB")
        _ = session.syncCheckingTriggers(.none, resetOverflow: false)
        source.tick()
        XCTAssertGreaterThan(source.contentLastChangedAt, before)
    }
}
