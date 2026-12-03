//
//  TerminfoDevProbeTests.swift
//  iTerm2
//
//  Replays the byte sequences that terminfo.dev's iTerm2 probes send and
//  checks the result on a real VT100Screen.
//

import XCTest
@testable import iTerm2SharedARC

private class TerminfoDevProbeSession: FakeSession {
    var sentReports = [Data]()

    override func screenSendReport(_ data: Data) {
        sentReports.append(data)
    }
}

final class TerminfoDevProbeTests: XCTestCase {
    private var session = TerminfoDevProbeSession()

    override func setUp() {
        super.setUp()
        session = TerminfoDevProbeSession()
    }

    private func makeScreen(width: Int32 = 10, height: Int32 = 4) -> VT100Screen {
        session.configuration.unicodeVersion = 9
        session.configuration.maxScrollbackLines = 1000
        session.configuration.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            screen.destructivelySetScreenWidth(width, height: height, mutableState: mutableState)
        })
        return screen
    }

    private func feed(_ screen: VT100Screen, _ string: String) {
        screen.inject(Data(string.utf8))
        screen.waitForQueuedTokensForTesting()
    }

    private func firstLine(_ screen: VT100Screen) -> String {
        return String(screen.compactLineDump().split(separator: "\n").first ?? "")
    }

    private func reports(_ screen: VT100Screen) -> String {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline && session.sentReports.isEmpty {
            screen.waitForQueuedTokensForTesting()
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        return session.sentReports.map { String(decoding: $0, as: UTF8.self) }.joined()
    }

    // MARK: - Selective erase

    // terminfo.dev erase.selective: DECSCA-protected "P" must survive DECSED 2.
    func testDECSEDPreservesDECSCAProtectedASCII() {
        let screen = makeScreen()
        feed(screen, "\u{1b}[1\"qP\u{1b}[0\"qABCDE\u{1b}[1;1H\u{1b}[?2J")
        // Selective erase writes spaces, as xterm does.
        XCTAssertEqual(firstLine(screen), "P         ")
    }

    // terminfo.dev editing.decsera: DECSERA over columns 1-5 keeps the protected "P" and the
    // "Z" outside the rectangle.
    func testDECSERAPreservesDECSCAProtectedASCII() {
        let screen = makeScreen()
        feed(screen, "\u{1b}[1\"qP\u{1b}[0\"qABCDZ\u{1b}[2;1H\u{1b}[1;1;1;5${")
        XCTAssertEqual(firstLine(screen), "P    Z....")
    }

    // Cells erased while DECSCA is on must not become protected, so a later DECSED clears
    // whatever is written into them.
    func testCellsErasedDuringDECSCAAreNotProtected() {
        let screen = makeScreen()
        feed(screen, "\u{1b}[1\"q\u{1b}[2J\u{1b}[0\"q\u{1b}[1;3HX\u{1b}[?2J")
        XCTAssertEqual(firstLine(screen), "          ")
    }

    // MARK: - XTSAVE / XTRESTORE

    private func autowrapProbe(_ modes: String) -> String {
        // Writes ten X's and then "!". With DECAWM on the "!" wraps to line 2; with it off the
        // "!" overwrites the last X.
        return modes + "\u{1b}[2J\u{1b}[HXXXXXXXXXX!"
    }

    // terminfo.dev modes.xtrestore: after DECAWM off, save, DECAWM on, restore, DECAWM is off.
    func testXTRESTORERestoresResetMode() {
        let screen = makeScreen()
        feed(screen, autowrapProbe("\u{1b}[?7l\u{1b}[?7s\u{1b}[?7h\u{1b}[?7r"))
        XCTAssertEqual(screen.compactLineDump(), "XXXXXXXXX!\n..........\n..........\n..........")
    }

    // terminfo.dev modes.xtsave: XTSAVE captures the value at save time.
    func testXTRESTORERestoresSetMode() {
        let screen = makeScreen()
        feed(screen, autowrapProbe("\u{1b}[?7h\u{1b}[?7s\u{1b}[?7l\u{1b}[?7r"))
        XCTAssertEqual(screen.compactLineDump(), "XXXXXXXXXX\n!.........\n..........\n..........")
    }

    // A second XTSAVE replaces the first.
    func testXTSAVEOverwritesEarlierSave() {
        let screen = makeScreen()
        feed(screen, autowrapProbe("\u{1b}[?7h\u{1b}[?7s\u{1b}[?7l\u{1b}[?7s\u{1b}[?7h\u{1b}[?7r"))
        XCTAssertEqual(screen.compactLineDump(), "XXXXXXXXX!\n..........\n..........\n..........")
    }

    // XTRESTORE of a mode that was never saved leaves it alone, and CSI ? Pm r is not DECSTBM.
    func testXTRESTOREOfUnsavedModeDoesNothing() {
        let screen = makeScreen()
        feed(screen, autowrapProbe("\u{1b}[?7l\u{1b}[?7r"))
        XCTAssertEqual(screen.compactLineDump(), "XXXXXXXXX!\n..........\n..........\n..........")
    }

    // MARK: - XTGETXRES

    // terminfo.dev device.xtgetxres: like xterm, one not-found reply for the first name, which
    // ends the query. The trailing “;” says more names followed.
    func testXTGETXRESRepliesNotFound() {
        let screen = makeScreen()
        feed(screen, "\u{1b}P+Q736176654c696e6573;7465726d4e616d65\u{1b}\\")
        XCTAssertEqual(reports(screen), "\u{1b}P0+R736176654c696e6573;\u{1b}\\")
    }

    func testXTGETXRESSingleName() {
        XCTAssertEqual(XTGETXRESReply.reply(forNames: "6162"), "\u{1b}P0+R6162\u{1b}\\")
    }

    // xterm sends nothing when no hex digits begin the request.
    func testXTGETXRESWithoutNamesHasNoReply() {
        XCTAssertNil(XTGETXRESReply.reply(forNames: ""))
        XCTAssertNil(XTGETXRESReply.reply(forNames: ";6162"))
        XCTAssertNil(XTGETXRESReply.reply(forNames: "zz"))

        // And the terminal doesn't send an empty report. A DA1 afterward shows the query was
        // processed, so its reply must be the only one.
        let screen = makeScreen()
        feed(screen, "\u{1b}P+Q\u{1b}\\\u{1b}[c")
        XCTAssertFalse(reports(screen).contains("+R"))
    }
}
