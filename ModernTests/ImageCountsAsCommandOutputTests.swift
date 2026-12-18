//
//  ImageCountsAsCommandOutputTests.swift
//  ModernTests
//
//  With shell integration, a running command that has drawn nothing and then moves the cursor
//  above the start of its output has the screen moved into the scrollback first (the advanced
//  setting “Save the screen to scrollback when an app moves the cursor above the prompt”). An
//  inline image (OSC 1337 File=) or a sixel image is output, as printed text is, so a command
//  whose first output is such an image may move the cursor over it without the screen, and the
//  image with it, being moved into the scrollback.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class ImageCountsAsCommandOutputTests: XCTestCase {
    private var session = FakeSession()

    override func setUp() {
        super.setUp()
        // These tests are about when the screen is saved on a cursor move above the running
        // command's output, which this advanced setting controls.
        pinAdvancedSetting("SaveScrollbackWhenCursorMovesAbovePrompt", to: true)
    }

    private lazy var pngBase64: String = {
        let image = NSImage(size: NSSize(width: 20, height: 20))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 20, height: 20).fill()
        image.unlockFocus()
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return rep.representation(using: .png, properties: [:])!.base64EncodedString()
    }()

    /// Feeds raw bytes through the real parser and flushes the token executor.
    private func feed(_ screen: VT100Screen, _ string: String) {
        screen.inject(string.data(using: .utf8)!)
        screen.waitForQueuedTokensForTesting()
    }

    /// A 10x6 screen showing AAAA and BBBB, with a running command whose output begins at the
    /// start of the third row, where the cursor is, and which has printed nothing yet.
    private func makeRunningCommandScreen() -> VT100Screen {
        session = FakeSession()
        session.configuration.cellSize = NSSize(width: 7, height: 14)
        session.configuration.maxScrollbackLines = 1000
        session.configuration.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalEnabled = true
            ms.terminal!.termType = "xterm"
            ms.terminal!.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(10, height: 6, mutableState: ms)
            for line in ["AAAA", "BBBB"] {
                ms.appendString(atCursor: line)
                ms.appendCarriageReturnLineFeed()
            }
        })
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.setCoordinateOfCommandStart(VT100GridAbsCoord(x: 0, y: 2))
            ms.terminalCommandDidEnd()
            XCTAssertEqual(ms.startOfRunningCommandOutput.y, 2, "precondition")
        })
        return screen
    }

    private func numberOfScrollbackLines(_ screen: VT100Screen) -> Int32 {
        var result = Int32(-1)
        screen.performBlock(joinedThreads: { _, ms, _ in
            result = ms.numberOfScrollbackLines
        })
        return result
    }

    private func isImageCell(_ screen: VT100Screen, x: Int32, y: Int32) -> Bool {
        var result = false
        screen.performBlock(joinedThreads: { _, ms, _ in
            result = ms.currentGrid.character(at: VT100GridCoord(x: x, y: y)).image != 0
        })
        return result
    }

    private func assertScreenNotSaved(_ screen: VT100Screen,
                                      file: StaticString = #filePath,
                                      line: UInt = #line) {
        XCTAssertEqual(numberOfScrollbackLines(screen), 0,
                       "the screen should not have been moved into the scrollback",
                       file: file, line: line)
        let rows = screen.compactLineDump().components(separatedBy: "\n")
        XCTAssertEqual(Array(rows.prefix(2)), ["AAAA......", "BBBB......"],
                       "the text above the command's output should still be on the screen",
                       file: file, line: line)
        XCTAssertTrue(isImageCell(screen, x: 0, y: 2),
                      "the image should still be on the screen where the output begins",
                      file: file, line: line)
    }

    func testInlineImageAsFirstOutputIsNotSavedWhenTheCursorMovesAboveIt() {
        let screen = makeRunningCommandScreen()
        feed(screen, "\u{1b}]1337;File=inline=1;width=2;height=2;preserveAspectRatio=0:\(pngBase64)\u{07}")
        XCTAssertTrue(isImageCell(screen, x: 0, y: 2), "precondition: the image was drawn")
        feed(screen, "\u{1b}[1;1H")
        assertScreenNotSaved(screen)
    }

    func testSixelImageAsFirstOutputIsNotSavedWhenTheCursorMovesAboveIt() {
        let screen = makeRunningCommandScreen()
        feed(screen, "\u{1b}Pq#0;2;100;0;0#0~~~~~~-~~~~~~\u{1b}\\")
        XCTAssertTrue(isImageCell(screen, x: 0, y: 2), "precondition: the image was drawn")
        feed(screen, "\u{1b}[1;1H")
        assertScreenNotSaved(screen)
    }

    /// Without any output from the command, the same cursor move does save the screen, so the
    /// tests above see the effect of the image and not of some other condition.
    func testCursorMoveAboveOutputWithNothingDrawnSavesTheScreen() {
        let screen = makeRunningCommandScreen()
        feed(screen, "\u{1b}[1;1H")
        XCTAssertGreaterThan(numberOfScrollbackLines(screen), 0)
    }
}
