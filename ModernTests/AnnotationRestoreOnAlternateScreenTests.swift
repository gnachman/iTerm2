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
        func annotationDidRequestHide(_ annotation: any PTYAnnotationReading) {}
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
    }

    private func makeScreen(session: NoteRecordingSession) -> VT100Screen {
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalEnabled = true
            ms.terminal!.termType = "xterm"
            screen.destructivelySetScreenWidth(10, height: 4, mutableState: ms)
        })
        return screen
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
}
