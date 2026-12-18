//
//  PasswordInputCursorRedrawTests.swift
//  ModernTests
//
//  At a password prompt the cursor is drawn as a key. The legacy renderer draws only the parts of
//  the view that were marked as needing display, so when a session starts or stops being at a
//  password prompt it must ask for the cursor's cell to be redrawn. Otherwise the cursor keeps its
//  old look until something unrelated redraws the view.
//

import XCTest
@testable import iTerm2SharedARC

// Records the redraw requests that the text view sends to its session instead of passing them on.
private final class RedrawSpySession: PTYSession {
    var redrawRequests = [NSRect]()

    override func textViewNeedsDisplay(in rect: NSRect) {
        redrawRequests.append(rect)
        super.textViewNeedsDisplay(in: rect)
    }
}

final class PasswordInputCursorRedrawTests: XCTestCase {
    private var session: RedrawSpySession!
    private var parent: iTermHeadlessWindowController!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let profile = try XCTUnwrap(ProfileModel.sharedInstance()?.defaultBookmark())
        session = try XCTUnwrap(RedrawSpySession(synthetic: true))
        session.profile = profile
        let frameSize = NSSize(width: 800, height: 400)
        parent = iTermHeadlessWindowController(frame: NSRect(origin: .zero, size: frameSize))
        session.setScreenSize(frameSize, parent: parent)
        session.setPreferencesFromAddressBookEntry(profile)
        session.screen.waitForQueuedTokensForTesting()
    }

    override func tearDown() {
        session?.updatePasswordInput(false)
        session = nil
        parent = nil
        super.tearDown()
    }

    // The cursor's frame in the coordinates of the redraw requests, which are those of the legacy
    // renderer's view.
    private func cursorFrameInRedrawCoordinates() throws -> NSRect {
        let textview = try XCTUnwrap(session.textview)
        var frame = textview.cursorFrame
        frame.origin.y -= textview.virtualOffset
        return frame
    }

    // A request with an empty rect asks for the whole view to be redrawn.
    private func redrawsCursor(_ requests: [NSRect], cursorFrame: NSRect) -> Bool {
        return requests.contains { $0.isEmpty || $0.intersects(cursorFrame) }
    }

    func testEnteringPasswordInputRedrawsCursor() throws {
        let cursorFrame = try cursorFrameInRedrawCoordinates()
        XCTAssertFalse(cursorFrame.isEmpty, "Precondition: the cursor should have a frame")
        session.redrawRequests.removeAll()

        session.updatePasswordInput(true)

        XCTAssertTrue(session.passwordInput)
        XCTAssertTrue(redrawsCursor(session.redrawRequests, cursorFrame: cursorFrame),
                      "Requests: \(session.redrawRequests)")
    }

    func testLeavingPasswordInputRedrawsCursor() throws {
        session.updatePasswordInput(true)
        let cursorFrame = try cursorFrameInRedrawCoordinates()
        session.redrawRequests.removeAll()

        session.updatePasswordInput(false)

        XCTAssertFalse(session.passwordInput)
        XCTAssertTrue(redrawsCursor(session.redrawRequests, cursorFrame: cursorFrame),
                      "Requests: \(session.redrawRequests)")
    }

    // The state is checked on every display update, so an unchanged state must not cost a redraw.
    func testUnchangedPasswordInputDoesNotRedraw() throws {
        session.updatePasswordInput(true)
        session.redrawRequests.removeAll()

        session.updatePasswordInput(true)

        XCTAssertEqual(session.redrawRequests, [])
    }
}
