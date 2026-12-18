//
//  PTYSessionAlternateScreenTextViewTests.swift
//  ModernTests
//
//  When the terminal enters or leaves the alternate screen, PTYSession tells
//  its text view, which passes the news to its mouse handler. The mouse
//  handler then forgets a scroll made in a full-screen program and withdraws
//  the offer to make the scroll wheel send arrow keys, so that neither
//  survives at the shell prompt after the program exits.
//
//  The session here has no window. Its text view is replaced by one that
//  records what it is told.
//

import XCTest
@testable import iTerm2SharedARC

private final class AlternateScreenRecordingTextView: PTYTextView {
    var changes = [Bool]()

    override func softAlternateScreenModeDidChange(to enabled: Bool) {
        changes.append(enabled)
        super.softAlternateScreenModeDidChange(to: enabled)
    }
}

final class PTYSessionAlternateScreenTextViewTests: XCTestCase {
    func testSessionTellsTheTextViewWhenTheAlternateScreenIsEnteredAndLeft() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = ProfileModel.sharedInstance().defaultBookmark()
        let textView = try XCTUnwrap(AlternateScreenRecordingTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100)))
        session.textview = textView
        defer {
            session.textview = nil
            session.terminate()
        }

        session.screenSoftAlternateScreenModeDidChange(to: true, showingAltScreen: true)
        session.screenSoftAlternateScreenModeDidChange(to: false, showingAltScreen: false)

        XCTAssertEqual(textView.changes, [true, false])
    }
}
