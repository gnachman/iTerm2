//
//  AlternateScreenScrollbackTests.swift
//  ModernTests
//
//  With the profile setting “Save lines to scrollback in alternate screen mode” turned off, lines
//  that scroll off the top of the alternate screen are discarded, whatever scrolled them: a line
//  feed, Scroll Up (CSI S), or a tab that wraps to the next line at the bottom of the screen. With
//  the setting on, they all go to the scrollback. These tests feed the sequences through the real
//  parser and compare the scrollback before and after.
//

import XCTest
@testable import iTerm2SharedARC

final class AlternateScreenScrollbackTests: XCTestCase {
    private static let width: Int32 = 10
    private static let height: Int32 = 4

    private var session = FakeSession()

    private func makeScreen(saveToScrollbackInAlternateScreen: Bool) -> VT100Screen {
        session = FakeSession()
        session.configuration.unicodeVersion = 9
        session.configuration.maxScrollbackLines = 1000
        session.configuration.saveToScrollbackInAlternateScreen = saveToScrollbackInAlternateScreen
        session.configuration.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(Self.width,
                                               height: Self.height,
                                               mutableState: mutableState)
        })
        return screen
    }

    /// Feeds a string through the real parser and executes the resulting tokens.
    private func feed(_ screen: VT100Screen, _ string: String) {
        screen.inject(Data(string.utf8))
        screen.waitForQueuedTokensForTesting()
    }

    private func csi(_ s: String) -> String {
        return "\u{1b}[" + s
    }

    /// Prints "main" on the main screen, switches to the alternate screen, and fills it with the
    /// rows A, B, C and D, leaving the cursor at the end of D on the last row.
    private func enterAlternateScreenWithFullScreen(_ screen: VT100Screen) {
        feed(screen, "main")
        feed(screen, csi("?1049h"))
        feed(screen, csi("1;1H") + "A\r\nB\r\nC\r\nD")
    }

    private func numberOfScrollbackLines(_ screen: VT100Screen) -> Int32 {
        var result = Int32(-1)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = mutableState.numberOfScrollbackLines
        })
        return result
    }

    // MARK: - Saving off

    func testLineFeedInAlternateScreenWithSavingOffDiscardsTheLine() {
        let screen = makeScreen(saveToScrollbackInAlternateScreen: false)
        enterAlternateScreenWithFullScreen(screen)
        let before = numberOfScrollbackLines(screen)
        feed(screen, "\n")
        XCTAssertEqual(numberOfScrollbackLines(screen), before)
        XCTAssertEqual(screen.compactLineDump(), "B.........\nC.........\nD.........\n..........")
    }

    func testScrollUpInAlternateScreenWithSavingOffDiscardsTheLines() {
        let screen = makeScreen(saveToScrollbackInAlternateScreen: false)
        enterAlternateScreenWithFullScreen(screen)
        let before = numberOfScrollbackLines(screen)
        feed(screen, csi("2S"))
        XCTAssertEqual(screen.compactLineDump(), "C.........\nD.........\n..........\n..........",
                       "precondition: the screen scrolled up by two rows")
        XCTAssertEqual(numberOfScrollbackLines(screen), before,
                       "CSI S should not add lines to the scrollback")
        feed(screen, csi("?1049l"))
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       "main......\n..........\n..........\n..........",
                       "the scrolled lines should not appear in the main screen's scrollback")
    }

    func testTabWrappingAtTheBottomOfAlternateScreenWithSavingOffDiscardsTheLine() {
        withAdvancedSetting("TabsWrapAround", true) {
            XCTAssertTrue(iTermAdvancedSettingsModel.tabsWrapAround(), "precondition")
            let screen = makeScreen(saveToScrollbackInAlternateScreen: false)
            enterAlternateScreenWithFullScreen(screen)
            let before = numberOfScrollbackLines(screen)
            // Move to the last column of the last row, where a tab cannot advance and so wraps.
            feed(screen, csi("4;10H") + "\t")
            let rows = screen.compactLineDump().components(separatedBy: "\n")
            XCTAssertEqual(Array(rows.prefix(3)), ["B.........", "C.........", "D........."],
                           "precondition: the tab wrapped and scrolled the screen up by one row")
            XCTAssertEqual(numberOfScrollbackLines(screen), before,
                           "a wrapping tab should not add a line to the scrollback")
        }
    }

    // MARK: - Saving on

    func testScrollUpInAlternateScreenWithSavingOnKeepsTheLines() {
        let screen = makeScreen(saveToScrollbackInAlternateScreen: true)
        enterAlternateScreenWithFullScreen(screen)
        let before = numberOfScrollbackLines(screen)
        feed(screen, csi("2S"))
        XCTAssertEqual(numberOfScrollbackLines(screen), before + 2)
    }

    func testScrollUpInMainScreenKeepsTheLines() {
        let screen = makeScreen(saveToScrollbackInAlternateScreen: false)
        feed(screen, "A\r\nB\r\nC\r\nD")
        let before = numberOfScrollbackLines(screen)
        feed(screen, csi("2S"))
        XCTAssertEqual(numberOfScrollbackLines(screen), before + 2)
    }
}
