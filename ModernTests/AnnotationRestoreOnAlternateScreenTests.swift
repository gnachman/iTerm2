//
//  AnnotationRestoreOnAlternateScreenTests.swift
//  ModernTests
//
//  While the alternate screen is shown, the annotations on the main screen's visible rows are kept
//  in the saved interval tree. A session restored in that state does not make views for them,
//  because they are not on screen. When the alternate screen is left they move back into the main
//  tree, and the screen must then tell its delegate about each one that has no view, so that the
//  text view makes one; otherwise the annotation is never drawn.
//

import XCTest
@testable import iTerm2SharedARC

final class AnnotationRestoreOnAlternateScreenTests: XCTestCase {
    /// A stand-in for the view that the text view makes for an annotation. The text view's view
    /// controller becomes the annotation's delegate, which is how the screen can tell that an
    /// annotation already has a view.
    private final class FakeNoteView: NSObject, PTYAnnotationDelegate {
        /// How many times the annotation asked its view to hide.
        var hideRequests = 0

        func annotationDidRequestHide(_ annotation: any PTYAnnotationReading) {
            hideRequests += 1
        }
        func annotationStringDidChange(_ annotation: any PTYAnnotationReading) {}
        func annotationWillBeRemoved(_ annotation: any PTYAnnotationReading) {}
        func setNoteHidden(_ hidden: Bool) -> Bool { return true }
        func highlight() {}
    }

    /// Records every annotation the screen asks its delegate to make a view for, and makes a fake
    /// view for each, as PTYSession and PTYTextView do.
    private final class NoteRecordingSession: FakeSession {
        var addedNotes = [(note: any PTYAnnotationReading, visible: Bool)]()
        var views = [FakeNoteView]()

        override func screenDidAddNote(_ note: any PTYAnnotationReading, focus: Bool, visible: Bool) {
            addedNotes.append((note: note, visible: visible))
            let view = FakeNoteView()
            views.append(view)
            note.delegate = view
        }

        /// The views made for the annotations whose text is `text`, in the order they were made.
        func views(forNoteWithText text: String) -> [FakeNoteView] {
            return zip(addedNotes, views).filter { $0.0.note.stringValue == text }.map { $0.1 }
        }
    }

    /// `maxScrollbackLines` limits the scrollback when it is given; otherwise it is unlimited.
    private func makeScreen(session: NoteRecordingSession,
                            width: Int32 = 10,
                            height: Int32 = 4,
                            maxScrollbackLines: UInt32? = nil) -> VT100Screen {
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalEnabled = true
            ms.terminal!.termType = "xterm"
            screen.destructivelySetScreenWidth(width, height: height, mutableState: ms)
            if let maxScrollbackLines {
                // This is what applying a profile's scrollback limit does.
                ms.maxScrollbackLines = maxScrollbackLines
                ms.linebuffer.setMaxLines(Int32(maxScrollbackLines))
            }
        })
        return screen
    }

    /// The number of lines of scrollback, and how many lines have been dropped from its top
    /// since the screen was made.
    private func scrollback(_ screen: VT100Screen) -> (lines: Int32, overflow: Int64) {
        var result = (lines: Int32(0), overflow: Int64(0))
        screen.performBlock(joinedThreads: { _, ms, _ in
            result = (lines: ms.numberOfScrollbackLines, overflow: ms.cumulativeScrollbackOverflow)
        })
        return result
    }

    /// Adds an annotation with the text `text` to the first `length` cells of `row`, where row 0
    /// is the first line of scrollback, and waits until its side effects have run.
    private func addNote(_ screen: VT100Screen, text: String, row: Int32, length: Int32) {
        let note = PTYAnnotation()
        note.stringValue = text
        screen.addNote(note, in: VT100GridCoordRangeMake(0, row, length, row), focus: false, visible: true)
        screen.waitForQueuedTokensForTesting()
        drainMainQueue()
    }

    /// Saves `original` as a session is saved when the app quits and restores it into a new
    /// screen of the same size, the way a relaunch does. `includeRestorationBanner` is true when
    /// the job did not survive, so a new shell is started under the restored contents.
    /// `maxScrollbackLines` limits the new screen's scrollback when it is given, and `prepare`,
    /// when given, runs on the new screen before the restore.
    private func saveAndRestore(_ original: VT100Screen,
                                into session: NoteRecordingSession,
                                width: Int32 = 10,
                                height: Int32 = 4,
                                maxScrollbackLines: UInt32? = nil,
                                prepare: ((VT100Screen) -> Void)? = nil,
                                includeRestorationBanner: Bool) -> VT100Screen {
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        original.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let state = encoder.mutableDictionary

        let screen = makeScreen(session: session, width: width, height: height,
                                maxScrollbackLines: maxScrollbackLines)
        prepare?(screen)
        screen.restore(from: (state as? [AnyHashable: Any])!,
                       includeRestorationBanner: includeRestorationBanner,
                       reattached: !includeRestorationBanner,
                       isArchive: false,
                       largeContentProvider: nil)
        screen.waitForQueuedTokensForTesting()
        drainMainQueue()
        return screen
    }

    /// The absolute line on which the annotation starts.
    private func absoluteLine(of note: any PTYAnnotationReading, in screen: VT100Screen) -> Int64? {
        guard let interval = note.entry?.interval else {
            return nil
        }
        return screen.absCoordRange(for: interval).start.y
    }

    /// The text of the line at absolute line `absLine`, from the scrollback and the screen, with
    /// trailing empty cells removed.
    private func text(ofAbsoluteLine absLine: Int64, in screen: VT100Screen) -> String? {
        var overflow = Int64(0)
        screen.performBlock(joinedThreads: { _, ms, _ in
            overflow = ms.cumulativeScrollbackOverflow
        })
        let lines = screen.compactLineDumpWithHistory().components(separatedBy: "\n")
        let index = Int(absLine - overflow)
        guard index >= 0 && index < lines.count else {
            return nil
        }
        return String(lines[index].reversed().drop(while: { $0 == "." }).reversed())
    }

    /// The absolute line of every prompt mark in the interval tree of the screen that is shown.
    private func promptMarkLines(_ screen: VT100Screen) -> [Int64] {
        var result = [Int64]()
        screen.performBlock(joinedThreads: { _, ms, _ in
            result = ms.intervalTree.allObjects().compactMap { obj -> Int64? in
                guard let mark = obj as? VT100ScreenMark,
                      mark.isPrompt,
                      let interval = mark.entry?.interval else {
                    return nil
                }
                return ms.absCoordRange(for: interval).start.y
            }.sorted()
        })
        return result
    }

    private func feed(_ screen: VT100Screen, _ string: String) {
        screen.inject(string.data(using: .utf8)!)
        screen.waitForQueuedTokensForTesting()
        drainMainQueue()
    }

    /// Some side effects, such as the one that tells the delegate about a newly added
    /// annotation, are dispatched to the main queue. The main queue runs blocks in order, so once
    /// a block enqueued now has run, those have run too.
    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        wait(for: [drained], timeout: 60)
    }

    private let enterAlternateScreen = "\u{1b}[?1049h"
    private let leaveAlternateScreen = "\u{1b}[?1049l"

    /// The annotation is on the main screen's first row, and the session is saved while the
    /// alternate screen is shown. After restoring it, leaving the alternate screen must make a
    /// visible view for the annotation.
    func testLeavingTheAlternateScreenAfterRestoringMakesAViewForAnAnnotationOnTheMainScreen() {
        let originalSession = NoteRecordingSession()
        let original = makeScreen(session: originalSession)
        feed(original, "hello")
        let note = PTYAnnotation()
        note.stringValue = "a note"
        original.addNote(note, in: VT100GridCoordRangeMake(0, 0, 5, 0), focus: false, visible: true)
        original.waitForQueuedTokensForTesting()
        drainMainQueue()
        feed(original, enterAlternateScreen)

        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        original.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let state = encoder.mutableDictionary

        let session = NoteRecordingSession()
        let screen = makeScreen(session: session)
        screen.restore(from: (state as? [AnyHashable: Any])!,
                       includeRestorationBanner: false,
                       reattached: false,
                       isArchive: false,
                       largeContentProvider: nil)
        screen.waitForQueuedTokensForTesting()
        drainMainQueue()
        XCTAssertEqual(session.addedNotes.count, 0,
                       "precondition: the annotation is not on the alternate screen, so it has no view yet")

        feed(screen, leaveAlternateScreen)
        XCTAssertEqual(screen.compactLineDump().components(separatedBy: "\n").first, "hello.....",
                       "precondition: the main screen is shown")
        XCTAssertEqual(session.addedNotes.count, 1, "the annotation gets a view")
        if let added = session.addedNotes.first {
            XCTAssertEqual(added.note.stringValue, "a note")
            XCTAssertTrue(added.visible)
        }
    }

    /// In a session that was not restored, the annotation got its view when it was added, so
    /// switching to the alternate screen and back must not make a second one.
    func testSwitchingScreensDoesNotMakeASecondViewForAnAnnotationThatHasOne() {
        let session = NoteRecordingSession()
        let screen = makeScreen(session: session)
        feed(screen, "hello")
        let note = PTYAnnotation()
        screen.addNote(note, in: VT100GridCoordRangeMake(0, 0, 5, 0), focus: false, visible: true)
        screen.waitForQueuedTokensForTesting()
        drainMainQueue()
        XCTAssertEqual(session.addedNotes.count, 1, "precondition")

        feed(screen, enterAlternateScreen)
        feed(screen, leaveAlternateScreen)
        XCTAssertEqual(session.addedNotes.count, 1)
    }

    // MARK: - Restoring without the job

    /// The session is saved while the alternate screen is shown, with an annotation on the main
    /// screen's first row, and restored without its job, so the main screen is shown under a
    /// restoration banner. The annotation must get exactly one visible view, on its text's row.
    func testRestoringWithoutTheJobMakesAViewForAnAnnotationOnTheMainScreen() {
        let originalSession = NoteRecordingSession()
        let original = makeScreen(session: originalSession, width: 80, height: 6)
        feed(original, "hello")
        addNote(original, text: "a note", row: 0, length: 5)
        feed(original, enterAlternateScreen)

        let session = NoteRecordingSession()
        let screen = saveAndRestore(original, into: session, width: 80, height: 6,
                                    includeRestorationBanner: true)
        XCTAssertEqual(screen.compactLineDump().components(separatedBy: "\n").first?.hasPrefix("hello"), true,
                       "precondition: the main screen is shown")
        XCTAssertEqual(session.addedNotes.count, 1, "the annotation gets exactly one view")
        guard let added = session.addedNotes.first else {
            return
        }
        XCTAssertEqual(added.note.stringValue, "a note")
        XCTAssertTrue(added.visible)
        XCTAssertEqual(session.views.first?.hideRequests, 0, "the view is not hidden")
        guard let line = absoluteLine(of: added.note, in: screen) else {
            XCTFail("the annotation is in no interval tree")
            return
        }
        XCTAssertEqual(text(ofAbsoluteLine: line, in: screen), "hello",
                       "the annotation is on the row of the text it annotates")
    }

    /// As above, but the cursor is on the main screen's last row, so appending the restoration
    /// banner scrolls the screen. The annotation must follow its text.
    func testRestoringWithoutTheJobKeepsTheAnnotationOnItsTextWhenTheBannerScrolls() {
        let originalSession = NoteRecordingSession()
        let original = makeScreen(session: originalSession, width: 80, height: 4)
        feed(original, "one\r\ntwo\r\nthree\r\nhello")
        addNote(original, text: "a note", row: 3, length: 5)
        feed(original, enterAlternateScreen)

        let session = NoteRecordingSession()
        let screen = saveAndRestore(original, into: session, width: 80, height: 4,
                                    includeRestorationBanner: true)
        XCTAssertNotEqual(screen.compactLineDump().components(separatedBy: "\n").last?.hasPrefix("hello"), true,
                          "precondition: the banner scrolled the screen")
        XCTAssertEqual(session.addedNotes.count, 1, "the annotation gets exactly one view")
        guard let added = session.addedNotes.first else {
            return
        }
        XCTAssertTrue(added.visible)
        guard let line = absoluteLine(of: added.note, in: screen) else {
            XCTFail("the annotation is in no interval tree")
            return
        }
        XCTAssertEqual(line, 3, "the annotated text is on absolute line 3")
        XCTAssertEqual(text(ofAbsoluteLine: line, in: screen), "hello",
                       "the annotation is on the row of the text it annotates")
    }

    /// After a restore without the job, a new full-screen program must not show the main
    /// screen's annotation on the alternate screen, and leaving the alternate screen must not
    /// make a second view for it.
    func testEnteringTheAlternateScreenAfterRestoringWithoutTheJobDoesNotShowTheMainScreensAnnotation() {
        let originalSession = NoteRecordingSession()
        let original = makeScreen(session: originalSession, width: 80, height: 6)
        feed(original, "hello")
        addNote(original, text: "a note", row: 0, length: 5)
        feed(original, enterAlternateScreen)

        let session = NoteRecordingSession()
        let screen = saveAndRestore(original, into: session, width: 80, height: 6,
                                    includeRestorationBanner: true)
        let viewsAfterRestore = session.addedNotes.count

        feed(screen, enterAlternateScreen)
        XCTAssertEqual(session.addedNotes.count, viewsAfterRestore,
                       "no view is made on the alternate screen")
        for view in session.views(forNoteWithText: "a note") {
            XCTAssertGreaterThan(view.hideRequests, 0,
                                 "the main screen's annotation is hidden on the alternate screen")
        }

        feed(screen, leaveAlternateScreen)
        XCTAssertEqual(session.addedNotes.count, 1, "the annotation has exactly one view")
        XCTAssertEqual(session.addedNotes.first?.visible, true)
    }

    /// An annotation made on the alternate screen belongs to the program that was running. When
    /// the session is restored without that program, the annotation must not be shown on the
    /// main screen.
    func testRestoringWithoutTheJobDoesNotShowAnAnnotationMadeOnTheAlternateScreen() {
        let originalSession = NoteRecordingSession()
        let original = makeScreen(session: originalSession, width: 80, height: 6)
        feed(original, "hello")
        addNote(original, text: "main note", row: 0, length: 5)
        feed(original, enterAlternateScreen)
        feed(original, "\u{1b}[2;1Hvimtext")
        addNote(original, text: "alt note", row: 1, length: 7)

        let session = NoteRecordingSession()
        let screen = saveAndRestore(original, into: session, width: 80, height: 6,
                                    includeRestorationBanner: true)
        XCTAssertEqual(screen.compactLineDump().components(separatedBy: "\n").first?.hasPrefix("hello"), true,
                       "precondition: the main screen is shown")
        for view in session.views(forNoteWithText: "alt note") {
            XCTAssertGreaterThan(view.hideRequests, 0,
                                 "a view made for the alternate screen's annotation is hidden")
        }
        let mainViews = session.views(forNoteWithText: "main note")
        XCTAssertEqual(mainViews.count, 1, "the main screen's annotation gets exactly one view")
        XCTAssertEqual(mainViews.first?.hideRequests, 0, "the main screen's annotation is shown")
    }

    /// Prompt marks on the main screen's visible rows are kept in the same saved interval tree
    /// as its annotations while the alternate screen is shown. After a restore without the job
    /// they must be back in the main screen's interval tree, on their rows.
    func testRestoringWithoutTheJobBringsBackPromptMarksOnTheMainScreen() {
        let originalSession = NoteRecordingSession()
        let original = makeScreen(session: originalSession, width: 80, height: 6)
        feed(original, "\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}vim\r\n")
        XCTAssertEqual(promptMarkLines(original), [0], "precondition")
        feed(original, enterAlternateScreen)

        let session = NoteRecordingSession()
        let screen = saveAndRestore(original, into: session, width: 80, height: 6,
                                    includeRestorationBanner: true)
        XCTAssertEqual(promptMarkLines(screen), [0], "the prompt mark is back on its row")
        XCTAssertNotNil(screen.lastPromptMark(), "the prompt mark can be navigated to")
    }

    /// The main screen has scrollback whose first lines were dropped because the scrollback is
    /// limited, so the top of the screen is not at absolute line 0 when the session is saved.
    /// After a restore without the job, the annotation must still be on its text.
    func testRestoringWithoutTheJobKeepsTheAnnotationOnItsTextWhenScrollbackWasDropped() {
        let originalSession = NoteRecordingSession()
        let original = makeScreen(session: originalSession, width: 80, height: 4, maxScrollbackLines: 2)
        feed(original, (0..<8).map { "line\($0)\r\n" }.joined() + "hello")
        let originalScrollback = scrollback(original)
        XCTAssertGreaterThan(originalScrollback.overflow, 0, "precondition: lines were dropped")
        XCTAssertGreaterThan(originalScrollback.lines, 0, "precondition: there is scrollback")
        addNote(original, text: "a note", row: originalScrollback.lines + 3, length: 5)
        feed(original, enterAlternateScreen)

        let session = NoteRecordingSession()
        let screen = saveAndRestore(original, into: session, width: 80, height: 4, maxScrollbackLines: 2,
                                    includeRestorationBanner: true)
        let notes = session.addedNotes.filter { $0.note.stringValue == "a note" }
        XCTAssertEqual(notes.count, 1, "the annotation gets exactly one view")
        guard let added = notes.first else {
            return
        }
        XCTAssertTrue(added.visible)
        guard let line = absoluteLine(of: added.note, in: screen) else {
            XCTFail("the annotation is in no interval tree")
            return
        }
        XCTAssertEqual(text(ofAbsoluteLine: line, in: screen), "hello",
                       "the annotation is on the row of the text it annotates")
    }

    /// The screen that the session is restored into has already dropped lines from its
    /// scrollback, so its absolute line numbers do not start at 0. The annotation must still be
    /// placed relative to the top of the screen as it was saved.
    func testRestoringWithoutTheJobIntoAScreenThatDroppedLinesKeepsTheAnnotationOnItsText() {
        let originalSession = NoteRecordingSession()
        let original = makeScreen(session: originalSession, width: 80, height: 4, maxScrollbackLines: 2)
        feed(original, "one\r\ntwo\r\nthree\r\nhello")
        let originalScrollback = scrollback(original)
        addNote(original, text: "a note", row: originalScrollback.lines + 3, length: 5)
        feed(original, enterAlternateScreen)

        let session = NoteRecordingSession()
        let screen = saveAndRestore(original, into: session, width: 80, height: 4, maxScrollbackLines: 2,
                                    prepare: { newScreen in
            self.feed(newScreen, (0..<10).map { "x\($0)\r\n" }.joined())
            XCTAssertGreaterThan(self.scrollback(newScreen).overflow, 0, "precondition: lines were dropped")
        }, includeRestorationBanner: true)
        let notes = session.addedNotes.filter { $0.note.stringValue == "a note" }
        XCTAssertEqual(notes.count, 1, "the annotation gets exactly one view")
        guard let added = notes.first else {
            return
        }
        guard let line = absoluteLine(of: added.note, in: screen) else {
            XCTFail("the annotation is in no interval tree")
            return
        }
        XCTAssertEqual(text(ofAbsoluteLine: line, in: screen), "hello",
                       "the annotation is on the row of the text it annotates")
    }

    /// An annotation made on the alternate screen that starts in the scrollback and ends on the
    /// screen belongs partly to the program that is gone. After a restore without the job, it
    /// must not reach into the main screen.
    func testRestoringWithoutTheJobKeepsAnAlternateScreenAnnotationThatSpansScrollbackOffTheMainScreen() {
        let originalSession = NoteRecordingSession()
        let original = makeScreen(session: originalSession, width: 80, height: 4)
        feed(original, "one\r\ntwo\r\nthree\r\nfour\r\nhello")
        let originalScrollback = scrollback(original)
        XCTAssertGreaterThan(originalScrollback.lines, 0, "precondition: there is scrollback")
        feed(original, enterAlternateScreen)
        feed(original, "\u{1b}[2;1Hvimtext")
        let note = PTYAnnotation()
        note.stringValue = "alt note"
        original.addNote(note,
                         in: VT100GridCoordRangeMake(0, originalScrollback.lines - 1, 7, originalScrollback.lines + 1),
                         focus: false,
                         visible: true)
        original.waitForQueuedTokensForTesting()
        drainMainQueue()
        let savedScreenTop = originalScrollback.overflow + Int64(originalScrollback.lines)

        let session = NoteRecordingSession()
        let screen = saveAndRestore(original, into: session, width: 80, height: 4,
                                    includeRestorationBanner: true)
        XCTAssertEqual(text(ofAbsoluteLine: savedScreenTop, in: screen), "two",
                       "precondition: the main screen's text is where it was saved")
        XCTAssertTrue(session.addedNotes.contains { $0.note.stringValue == "alt note" },
                      "precondition: the alternate screen's annotation was restored")
        for added in session.addedNotes where added.note.stringValue == "alt note" {
            guard let interval = added.note.entry?.interval else {
                continue
            }
            let range = screen.absCoordRange(for: interval)
            XCTAssertLessThan(range.end.y, savedScreenTop,
                              "the alternate screen's annotation does not reach the main screen")
        }
    }
}
