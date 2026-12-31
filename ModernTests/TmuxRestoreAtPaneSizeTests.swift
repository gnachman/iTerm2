//
//  TmuxRestoreAtPaneSizeTests.swift
//  ModernTests
//
//  A tmux window that is zoomed opens unzoomed, so the zoomed pane's session starts at its
//  unzoomed size, but tmux captured its screen and cursor at the zoomed size. They have to be
//  restored at the size tmux captured them at, or the cursor isn't where the screen says. If the
//  window stays zoomed, the pane keeps that size until the zoom gives it the same size.
//

import XCTest
@testable import iTerm2SharedARC

final class TmuxRestoreAtPaneSizeTests: XCTestCase {
    private var sessions = [PTYSession]()

    override func tearDown() {
        for session in sessions {
            if let task = session.shell as? iTermTask {
                TaskNotifier.sharedInstance().deregister(task)
            }
        }
        sessions = []
        super.tearDown()
    }

    /// Scrollback, then a 36-row screen with "TOP" and a prompt on its first two rows, as tmux
    /// captures it from a cleared 164x36 pane.
    private func history() throws -> TmuxHistory {
        let screen = ["TOP", "prompt$"] + Array(repeating: "", count: 34)
        let response = (["OLD1", "OLD2", "OLD3", "OLD4", "OLD5"] + screen).joined(separator: "\n")
        var rtl = ObjCBool(false)
        let lines = try XCTUnwrap(TmuxHistoryParser.sharedInstance().parseDumpHistoryResponse(
            response,
            ambiguousIsDoubleWidth: false,
            unicodeVersion: 9,
            alternateScreen: false,
            // SWIFT-MIGRATION-SHIM: The parser reports the right-to-left flag through a BOOL pointer because -[TmuxWindowOpener dumpHistoryResponse:paneAndAlternate:], in Objective-C, receives it that way.
            rtlFound: &rtl))
        let history = TmuxHistory()
        history.data = lines as? [Data]
        return history
    }

    /// A session for a pane whose cell in the layout is `columns` x `rows`, restored as the app
    /// does, with tmux's screen and its state for a 164x36 pane with the cursor after the prompt.
    /// tmux reports that no line scrolled since the screen was cleared. `staysZoomed` says the
    /// pane's window is zoomed in tmux and will be zoomed after opening.
    private func restoredSession(columns: Int, rows: Int, staysZoomed: Bool = false) throws -> PTYSession {
        var state: [String: Any] = [kStateDictCursorX: 8,
                                    kStateDictCursorY: 1,
                                    kStateDictScrollRegionUpper: 0,
                                    kStateDictScrollRegionLower: 35,
                                    kStateDictPaneWidth: 164,
                                    kStateDictPaneHeight: 36,
                                    kStateDictHistoryScrolled: "0"]
        if staysZoomed {
            state[kTmuxWindowOpenerStateZoomed] = true
        }
        let leaf: [AnyHashable: Any] = [kLayoutDictWindowPaneKey: 6,
                                        kLayoutDictWidthKey: columns,
                                        kLayoutDictHeightKey: rows,
                                        kLayoutDictHistoryKey: try history(),
                                        kLayoutDictStateKey: state]
        let arrangement = PTYSession.arrangement(fromTmuxParsedLayout: leaf,
                                                 bookmark: [:],
                                                 tmuxController: nil,
                                                 window: 9)
        let view = SessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let session = try XCTUnwrap(PTYSession(fromArrangement: arrangement,
                                               named: nil,
                                               in: view,
                                               with: nil,
                                               for: .paneObject,
                                               partialAttachments: nil,
                                               options: nil))
        sessions.append(session)
        return session
    }

    private func trackedCount(_ session: PTYSession) -> Int? {
        var count: Int?
        session.screen.performBlock(joinedThreads: { _, mutableState, _ in
            count = mutableState.tmuxScrolledLines.count
        })
        return count
    }

    private func firstRows(_ session: PTYSession, _ count: Int) -> [String] {
        let rows = session.screen.compactLineDump().components(separatedBy: "\n").prefix(count)
        return rows.map { $0.replacingOccurrences(of: ".", with: "") }
    }

    /// The pane's cell is the size tmux captured it at.
    func testAPaneRestoredAtItsOwnSize() throws {
        let session = try restoredSession(columns: 164, rows: 36)
        XCTAssertEqual(firstRows(session, 2), ["TOP", "prompt$"])
        XCTAssertEqual(session.screen.cursorX(), 9)
        XCTAssertEqual(session.screen.cursorY(), 2)
        XCTAssertEqual(trackedCount(session), 0)
    }

    /// The pane is zoomed in a window that stays zoomed, and its unzoomed cell is smaller. It keeps
    /// tmux's size, screen, cursor and count of scrolled lines, so the zoom changes nothing.
    func testAZoomedPaneInAWindowThatStaysZoomedKeepsTmuxsSize() throws {
        let session = try restoredSession(columns: 38, rows: 8, staysZoomed: true)
        XCTAssertEqual(session.screen.width(), 164)
        XCTAssertEqual(session.screen.height(), 36)
        XCTAssertEqual(firstRows(session, 3), ["TOP", "prompt$", ""])
        XCTAssertEqual(session.screen.cursorX(), 9)
        XCTAssertEqual(session.screen.cursorY(), 2)
        XCTAssertEqual(trackedCount(session), 0)
    }

    /// The pane was zoomed when tmux captured it, but tmux unzooms the window as it opens, as
    /// with tmux before 3.3. The pane shrinks to its cell as it does in tmux. Growing again
    /// brings scrollback onto the screen, as resizing does, but the cursor stays after the
    /// prompt, so what the shell writes next lands where tmux puts it.
    func testAPaneUnzoomedAsItOpensKeepsItsCursorAfterThePrompt() throws {
        let session = try restoredSession(columns: 38, rows: 8)
        XCTAssertEqual(session.screen.width(), 38)
        XCTAssertEqual(session.screen.height(), 8)
        session.setSize(VT100GridSizeMake(164, 36))
        let rows = session.screen.compactLineDump().components(separatedBy: "\n").map {
            $0.replacingOccurrences(of: ".", with: "")
        }
        let cursorRow = Int(session.screen.cursorY()) - 1
        XCTAssertEqual(rows[cursorRow], "prompt$")
        XCTAssertEqual(rows[cursorRow - 1], "TOP")
        XCTAssertEqual(session.screen.cursorX(), 9)
    }
}
