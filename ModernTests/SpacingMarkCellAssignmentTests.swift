//
//  SpacingMarkCellAssignmentTests.swift
//  iTerm2
//
//  Whether a spacing combining mark in a script that needs cross-cell shaping (Devanagari's ा)
//  gets a cell of its own has to match the wcwidth of the host whose programs write the text, or
//  line editors erase the wrong cells. macOS gives such marks no width and glibc gives them one.
//

import XCTest
@testable import iTerm2SharedARC

final class SpacingMarkCellAssignmentTests: XCTestCase {
    private var session = FakeSession()

    // क followed by the spacing vowel sign ा.
    private let ka = "\u{0915}"
    private let aa = "\u{093E}"

    private func makeScreen(joinCrossCellSpacingMarks: Bool) -> VT100Screen {
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal!.termType = "xterm-256color"
            mutableState.terminal!.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(20, height: 4, mutableState: mutableState)
            let config = VT100MutableScreenConfiguration()
            config.joinCrossCellSpacingMarks = joinCrossCellSpacingMarks
            mutableState.setConfig(config)
        })
        return screen
    }

    private func write(_ chunks: [String], join: Bool) -> VT100Screen {
        let screen = makeScreen(joinCrossCellSpacingMarks: join)
        for chunk in chunks {
            screen.inject(chunk.data(using: .utf8)!)
            screen.waitForQueuedTokensForTesting()
        }
        return screen
    }

    private func firstLine(_ screen: VT100Screen) -> String {
        return screen.screenCharArray(forLine: screen.numberOfLines() - screen.height()).stringValue
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Host

    func testHostDecision() {
        XCTAssertFalse(iTermJoinCrossCellSpacingMarksForHost(false, nil))
        XCTAssertFalse(iTermJoinCrossCellSpacingMarksForHost(false, "Darwin"))
        XCTAssertTrue(iTermJoinCrossCellSpacingMarksForHost(true, nil), "An unknown host is taken to be macOS")
        XCTAssertTrue(iTermJoinCrossCellSpacingMarksForHost(true, "Darwin"))
        XCTAssertTrue(iTermJoinCrossCellSpacingMarksForHost(true, "Darwin 24.0.0"))
        XCTAssertFalse(iTermJoinCrossCellSpacingMarksForHost(true, "Linux"))
        XCTAssertFalse(iTermJoinCrossCellSpacingMarksForHost(true, "FreeBSD"))
    }

    // MARK: - Cells

    func testJoinedMarkSharesItsLettersCell() {
        let screen = write([ka + aa + "x"], join: true)
        XCTAssertEqual(screen.cursorX(), 3)
        XCTAssertEqual(firstLine(screen), ka + aa + "x")
    }

    func testUnjoinedMarkHasItsOwnCell() {
        let screen = write([ka + aa + "x"], join: false)
        XCTAssertEqual(screen.cursorX(), 4)
        XCTAssertEqual(firstLine(screen), ka + aa + "x")
    }

    // The mark arrives in a later write, so it merges into the predecessor already on the screen.
    func testJoinedMarkInLaterWriteMergesIntoPredecessor() {
        let screen = write([ka, aa + "x"], join: true)
        XCTAssertEqual(screen.cursorX(), 3)
        XCTAssertEqual(firstLine(screen), ka + aa + "x")
    }

    func testUnjoinedMarkInLaterWriteTakesTheNextCell() {
        let screen = write([ka, aa + "x"], join: false)
        XCTAssertEqual(screen.cursorX(), 4)
        XCTAssertEqual(firstLine(screen), ka + aa + "x")
    }

    // A line editor that counts the mark as zero-width (macOS) erases कx with two backspaces.
    func testMacOSStyleEraseWithJoinedMarks() {
        let screen = write(["$ " + ka + aa + "x", "\u{8}\u{8}  \u{8}\u{8}"], join: true)
        XCTAssertEqual(firstLine(screen), "$")
        XCTAssertEqual(screen.cursorX(), 3)
    }

    // A line editor that gives the mark a column (glibc) erases it with three.
    func testLinuxStyleEraseWithUnjoinedMarks() {
        let screen = write(["$ " + ka + aa + "x", "\u{8}\u{8}\u{8}   \u{8}\u{8}\u{8}"], join: false)
        XCTAssertEqual(firstLine(screen), "$")
        XCTAssertEqual(screen.cursorX(), 3)
    }
}
