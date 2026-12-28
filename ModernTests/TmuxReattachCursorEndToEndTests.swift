//
//  TmuxReattachCursorEndToEndTests.swift
//  iTerm2 ModernTests
//
//  Issue 13300 repro: after reattaching with tmux -CC, a pane's cursor in iTerm2 disagreed with
//  tmux's. NOT a unit test: like TmuxWorkgroupEndToEndHarness it starts a private tmux server and
//  attaches a real session, opening windows in the test host. Run it with
//  TEST_RUNNER_ITERM2_TMUX_E2E=1 TEST_RUNNER_ITERM2_ONSCREEN_TESTS=1 tools/run_tests.expect
//  ModernTests/TmuxReattachCursorEndToEndTests
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TmuxReattachCursorEndToEndTests: XCTestCase, iTermWarningHandler {
    private var server: TmuxTestServer!
    private var gatewaySessions = [PTYSession]()
    private var warnings = [String]()
    private let timeout: TimeInterval = 30
    // ITERM2_BASH_PATH picks the shell. Otherwise Homebrew's bash, falling back to the system's.
    private let bash: String = {
        let environment = ProcessInfo.processInfo.environment
        let path = environment["ITERM2_BASH_PATH"] ??
            (FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/bash") ? "/opt/homebrew/bin/bash" : "/bin/bash")
        return path + " --noprofile --norc"
    }()

    override func setUpWithError() throws {
        try super.setUpWithError()
        let environment = ProcessInfo.processInfo.environment
        guard environment["ITERM2_TMUX_E2E"] == "1" else {
            throw XCTSkip("End-to-end repro; set ITERM2_TMUX_E2E=1")
        }
        try OnscreenTestGate.skipUnlessEnabled()
        let path = environment["ITERM2_TMUX_PATH"] ?? "/opt/homebrew/bin/tmux"
        try MainActor.assumeIsolated {
            server = try TmuxTestServer(tmuxPath: path)
        }
        iTermWarning.setWarningHandler(self)
    }

    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        warnings.append("\(identifier ?? "nil"): \(alert.informativeText)")
        return .alertFirstButtonReturn
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            _ = TmuxWorkgroupEndToEndHarness.endGateways(gatewaySessions, server: server)
            gatewaySessions = []
        }
        _ = (iTermWarning.self as AnyObject).perform(#selector(iTermWarning.setWarningHandler(_:)), with: nil)
        super.tearDown()
    }

    private func waitUntil(_ what: String,
                           file: StaticString = #filePath, line: UInt = #line,
                           _ condition: () throws -> Bool) rethrows {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while try !condition() {
            if Date() > deadline {
                XCTFail("Timed out waiting for \(what)", file: file, line: line)
                return
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    // Tests with more than one tmux window need them to be tabs of one window, which isn't the
    // default.
    private func openTmuxWindowsAsTabs() {
        let saved = iTermPreferences.int(forKey: kPreferenceKeyOpenTmuxWindowsIn)
        iTermPreferences.setInt(Int32(iTermOpenTmuxWindowsMode.openTmuxWindowsAsNativeTabsInNewWindow.rawValue),
                                forKey: kPreferenceKeyOpenTmuxWindowsIn)
        addTeardownBlock {
            iTermPreferences.setInt(saved, forKey: kPreferenceKeyOpenTmuxWindowsIn)
        }
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    // Like waitUntil, but a timeout isn't a failure. Returns whether the condition became true.
    @discardableResult
    private func poll(_ condition: () throws -> Bool) rethrows -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while try !condition() {
            if Date() > deadline {
                return false
            }
            spin(0.05)
        }
        return true
    }

    private func attach(file: StaticString = #filePath, line: UInt = #line) throws -> PTYSession {
        var profile = (ProfileModel.sharedInstance()?.defaultProfile() as? [AnyHashable: Any]) ?? [:]
        profile[KEY_GUID] = UUID().uuidString
        profile[KEY_NAME] = "tmux reattach cursor e2e"
        profile[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeCustomValue
        profile[KEY_COMMAND_LINE] = ([server.tmuxPath] + server.baseArguments + ["-CC", "attach", "-t", "s"])
            .joined(separator: " ")
        var launched: PTYSession?
        iTermSessionLauncher.launchBookmark(profile, in: nil, respectTabbingMode: false) { launched = $0 }
        waitUntil("the gateway session to launch", file: file, line: line) { launched != nil }
        let gateway = try XCTUnwrap(launched, file: file, line: line)
        gateway.isSingleUseSession = true
        gatewaySessions.append(gateway)
        waitUntil("pane 0's session", file: file, line: line) {
            gateway.tmuxController?.session(forWindowPane: 0) != nil || gateway.exited
        }
        XCTAssertFalse(gateway.exited, "tmux -CC attach exited:\n\(gateway.screen.compactLineDumpWithContinuationMarks())",
                       file: file, line: line)
        return gateway
    }

    private struct PaneState: Equatable, CustomStringConvertible {
        var width: Int32
        var height: Int32
        var x: Int32
        var y: Int32
        var description: String { "\(width)x\(height) cursor (\(x),\(y))" }
    }

    private func tmuxState(_ pane: Int) throws -> PaneState {
        let line = try XCTUnwrap(try server.lines(["display", "-p", "-t", "%\(pane)",
                                                   "#{pane_width} #{pane_height} #{cursor_x} #{cursor_y}"]).first)
        let f = line.split(separator: " ").compactMap { Int32($0) }
        return PaneState(width: f[0], height: f[1], x: f[2], y: f[3])
    }

    private func itermState(_ session: PTYSession) -> PaneState {
        var result = PaneState(width: 0, height: 0, x: -1, y: -1)
        session.screen.performBlock(joinedThreads: { _, mutableState, _ in
            let grid = mutableState.currentGrid
            result = PaneState(width: grid.size.width, height: grid.size.height, x: grid.cursor.x, y: grid.cursor.y)
        })
        return result
    }

    private func screenText(_ session: PTYSession) -> String {
        var text = ""
        session.screen.performBlock(joinedThreads: { _, mutableState, _ in
            text = mutableState.currentGrid.compactLineDump()
        })
        return text
    }

    // Each row of iTerm2's screen, without trailing spaces, as tmux's capture-pane -p gives them.
    private func rows(_ session: PTYSession) -> [String] {
        var result = [String]()
        session.screen.performBlock(joinedThreads: { _, mutableState, _ in
            let grid = mutableState.currentGrid
            for y in 0..<grid.size.height {
                var row = ""
                for x in 0..<grid.size.width {
                    let s = grid.stringForCharacter(at: VT100GridCoordMake(x, y)) ?? ""
                    row += s.isEmpty ? " " : s
                }
                result.append(String(row.reversed().drop(while: { $0 == " " }).reversed()))
            }
        })
        return result
    }

    // The count of scrolled lines iTerm2 follows for the pane, or nil when it is unknown.
    // tmux's count of lines scrolled since the pane's screen was last cleared.
    private func tmuxHistoryScrolled(_ pane: Int) throws -> Int {
        let value = try server.lines(["display", "-p", "-t", "%\(pane)", "#{history_scrolled}"]).first ?? ""
        return try XCTUnwrap(Int(value), "history_scrolled is \(value)")
    }

    private func trackedCount(_ session: PTYSession) -> Int? {
        var count: Int?
        session.screen.performBlock(joinedThreads: { _, mutableState, _ in
            count = mutableState.tmuxScrolledLines.count
        })
        return count
    }

    private func tmuxRows(_ pane: Int, height: Int32) throws -> [String] {
        var lines = try server.lines(["capture-pane", "-p", "-t", "%\(pane)"])
        while lines.count < Int(height) {
            lines.append("")
        }
        return Array(lines.prefix(Int(height)))
    }

    private func sendKeys(_ pane: Int, _ text: String) throws {
        _ = try server.lines(["send-keys", "-t", "%\(pane)", text, "Enter"])
    }

    private func report(_ gateway: PTYSession, panes: [Int], log: Bool = true) throws -> [String] {
        var mismatches = [String]()
        for pane in panes {
            let session = try XCTUnwrap(gateway.tmuxController?.session(forWindowPane: Int32(pane)))
            let tmux = try tmuxState(pane)
            let iterm = itermState(session)
            if log {
                NSLog("13300: %%%d tmux=%@ iterm=%@", pane, tmux.description, iterm.description)
            }
            if tmux != iterm {
                mismatches.append("%\(pane): tmux \(tmux), iTerm2 \(iterm)\n\(screenText(session))")
            }
        }
        return mismatches
    }

    private func settle(_ gateway: PTYSession, panes: [Int]) throws {
        // Wait for iTerm2's grids to match tmux's pane sizes, then give iTerm2's cursors time to
        // catch up with tmux's. If they never do, report() says how they differ.
        try waitUntil("sizes to agree") {
            try panes.allSatisfy { pane in
                guard let session = gateway.tmuxController?.session(forWindowPane: Int32(pane)) else {
                    return false
                }
                let t = try tmuxState(pane)
                let i = itermState(session)
                return t.width == i.width && t.height == i.height
            }
        }
        try poll {
            try report(gateway, panes: panes, log: false).isEmpty
        }
    }

    func testReattachKeepsCursorInStep() throws {
        // The reporter's ~/.tmux.conf, applied to the private server.
        for args in [["set", "-g", "mouse", "on"],
                     ["set", "-g", "history-limit", "50000"],
                     ["set", "-g", "set-clipboard", "on"],
                     ["set", "-g", "default-terminal", "tmux-256color"],
                     ["set", "-as", "terminal-features", ",xterm-256color:clipboard"],
                     ["set", "-g", "base-index", "1"],
                     ["set", "-g", "pane-base-index", "1"],
                     ["set", "-g", "renumber-windows", "on"],
                     ["set", "-s", "escape-time", "10"],
                     ["set", "-g", "status-position", "top"],
                     ["set", "-g", "default-command", bash]] {
            _ = try server.lines(args)
        }
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])

        let gateway = try attach()
        // 2x2: %0 top-left, %1 top-right, %2 bottom-left, %3 bottom-right.
        _ = try server.lines(["split-window", "-h", "-t", "%0", bash])
        _ = try server.lines(["split-window", "-v", "-t", "%0", bash])
        _ = try server.lines(["split-window", "-v", "-t", "%1", bash])
        let panes = [0, 1, 2, 3]
        try settle(gateway, panes: panes)
        for pane in panes {
            try sendKeys(pane, "seq 1 300")
        }
        try waitUntil("seq to finish in every pane") {
            try panes.allSatisfy { pane in
                try server.lines(["capture-pane", "-p", "-t", "%\(pane)"]).contains("300")
            }
        }
        for pane in [1, 2] {
            try sendKeys(pane, "clear; echo a; echo b")
        }
        try settle(gateway, panes: panes)
        XCTAssertEqual(try report(gateway, panes: panes), [], "before resizing")

        // Make the window smaller, then restore its original size.
        let session = try XCTUnwrap(gateway.tmuxController?.session(forWindowPane: 3))
        let window = try XCTUnwrap(session.delegate?.realParentWindow()?.window)
        let original = window.frame
        NSLog("13300: original frame %@", NSStringFromRect(original))
        window.setFrame(NSRect(x: original.minX, y: original.minY + 120,
                               width: original.width - 150, height: original.height - 120),
                        display: true)
        try settle(gateway, panes: panes)
        window.setFrame(original, display: true)
        try settle(gateway, panes: panes)
        NSLog("13300: restored frame %@", NSStringFromRect(window.frame))
        XCTAssertEqual(try report(gateway, panes: panes), [], "after resizing")

        // Detach from outside, as the reporter did, then reattach.
        _ = try server.lines(["detach-client", "-s", "s"])
        waitUntil("the client to detach") { gateway.tmuxController == nil }
        try waitUntil("tmux to drop the client") {
            try server.lines(["list-clients"]).allSatisfy { $0.isEmpty }
        }
        let again = try attach()
        try settle(again, panes: panes)
        XCTAssertEqual(try report(again, panes: panes), [], "after reattaching")
        XCTAssertEqual(warnings, [])
    }

    // tmux 3.6 and later write a cell for a tab over blank cells, so clearing a screen that holds
    // only a tab resets tmux's count of scrolled lines; before 3.6 it doesn't. Either way, growing
    // the pane afterwards must bring back as many lines in iTerm2 as in tmux, which shows in where
    // the cursor ends up.
    func testClearingAScreenWithOnlyATabThenGrowing() throws {
        _ = try server.lines(["set", "-g", "default-command", bash])
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])
        let gateway = try attach()
        let panes = [0]
        try settle(gateway, panes: panes)
        let initial = try tmuxState(0)

        try sendKeys(0, "seq 1000 1300")
        try waitUntil("seq to finish") {
            try server.lines(["capture-pane", "-p", "-t", "%0"]).contains("1300")
        }
        // Clear, then scroll some lines into history so the count isn't zero.
        try sendKeys(0, "printf '\\033[H\\033[2J'; seq 1 \(initial.height + 8)")
        try waitUntil("the second seq") {
            try server.lines(["capture-pane", "-p", "-t", "%0"]).contains("\(initial.height + 8)")
        }
        // Blank every row without clearing, leave only a tab, then clear. Brace expansion rather
        // than seq, which can print malloc warnings under the test runner's environment.
        try sendKeys(0, "printf '\\033[H'; for i in {1..200}; do printf '\\033[2K\\033[B'; done; printf '\\033[H\\t\\033[2J\\033[H'")
        // The command homes the cursor before the loop too, so wait for the prompt printed after
        // the final clear: the cursor back on the top row, past the prompt.
        try waitUntil("the tab and clear") {
            let state = try tmuxState(0)
            return state.y == 0 && state.x > 0
        }
        try settle(gateway, panes: panes)
        XCTAssertEqual(try report(gateway, panes: panes), [], "before growing")

        let session = try XCTUnwrap(gateway.tmuxController?.session(forWindowPane: 0))
        let window = try XCTUnwrap(session.delegate?.realParentWindow()?.window)
        let original = window.frame
        window.setFrame(NSRect(x: original.minX, y: original.minY - 200,
                               width: original.width, height: original.height + 200),
                        display: true)
        try settle(gateway, panes: panes)
        XCTAssertGreaterThan(try tmuxState(0).height, initial.height)
        XCTAssertEqual(try report(gateway, panes: panes), [], "after growing")
        XCTAssertEqual(warnings, [])
    }

    // A pane taller than the profile's default size, cleared before detaching. On reattach the
    // pane must show only what tmux shows, not the lines it hid when the screen was cleared.
    func testReattachAfterClearInTallPane() throws {
        _ = try server.lines(["set", "-g", "default-command", bash])
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])
        let gateway = try attach()
        let panes = [0]
        try settle(gateway, panes: panes)
        let initial = try tmuxState(0)
        let session = try XCTUnwrap(gateway.tmuxController?.session(forWindowPane: 0))
        let window = try XCTUnwrap(session.delegate?.realParentWindow()?.window)
        let original = window.frame
        window.setFrame(NSRect(x: original.minX, y: original.minY - 200,
                               width: original.width, height: original.height + 200),
                        display: true)
        try settle(gateway, panes: panes)
        let tall = try tmuxState(0)
        XCTAssertGreaterThan(tall.height, initial.height, "the pane should be taller than the gateway's size")

        try sendKeys(0, "seq 1000 1300")
        try waitUntil("seq to finish") {
            try server.lines(["capture-pane", "-p", "-t", "%0"]).contains("1300")
        }
        // ESC[2J rather than clear(1), which also sends ESC[3J when the terminfo entry has E3,
        // and that would empty tmux's history and leave nothing to bring back.
        try sendKeys(0, "printf '\\033[H\\033[2J'; seq 1 5")
        try waitUntil("the clear and seq") {
            let lines = try server.lines(["capture-pane", "-p", "-t", "%0"])
            return !lines.contains("1300") && lines.contains("5")
        }
        XCTAssertTrue(try server.lines(["capture-pane", "-p", "-S", "-", "-t", "%0"]).contains("1300"),
                      "tmux should still have the cleared lines in its history")
        try settle(gateway, panes: panes)
        XCTAssertEqual(try report(gateway, panes: panes), [], "before detaching")

        _ = try server.lines(["detach-client", "-s", "s"])
        waitUntil("the client to detach") { gateway.tmuxController == nil }
        try waitUntil("tmux to drop the client") {
            try server.lines(["list-clients"]).allSatisfy { $0.isEmpty }
        }
        let again = try attach()
        // Before tmux 3.4 attaching can size the window to the gateway's size and then grow it
        // back, so wait for the pane to be tall again before comparing.
        try waitUntil("the pane to grow back to \(tall.height) rows") {
            guard let session = again.tmuxController?.session(forWindowPane: 0) else {
                return false
            }
            return try tmuxState(0).height == tall.height && itermState(session).height == tall.height
        }
        try settle(again, panes: panes)
        XCTAssertEqual(try report(again, panes: panes), [], "after reattaching")
        let reattached = try XCTUnwrap(again.tmuxController?.session(forWindowPane: 0))
        XCTAssertFalse(screenText(reattached).contains("1300"),
                       "lines tmux hid by clearing came back:\n\(screenText(reattached))")
        XCTAssertEqual(warnings, [])
    }

    // Cleared, then a few lines scrolled, before detaching. tmux brings back only those few lines
    // when the pane grows. Only tmux versions with the history_scrolled format say how many there
    // are, so on others iTerm2 can't know after reattaching and the test is skipped.
    func testGrowingAfterReattachBringsBackOnlyLinesScrolledSinceClear() throws {
        try growAfterReattach(widthChange: 0)
    }

    // The same, but the pane also gets narrower, so tmux rewraps its history as it grows.
    func testGrowingAndNarrowingAfterReattachBringsBackOnlyLinesScrolledSinceClear() throws {
        try growAfterReattach(widthChange: -300)
    }

    private func growAfterReattach(widthChange: CGFloat) throws {
        guard try server.lines(["display", "-p", "-t", "%0", "#{history_scrolled}"]).first?.isEmpty == false else {
            throw XCTSkip("This tmux has no history_scrolled format")
        }
        _ = try server.lines(["set", "-g", "default-command", bash])
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])
        let gateway = try attach()
        let panes = [0]
        try settle(gateway, panes: panes)
        let initial = try tmuxState(0)

        try sendKeys(0, "seq 1000 1300")
        try waitUntil("seq to finish") {
            try server.lines(["capture-pane", "-p", "-t", "%0"]).contains("1300")
        }
        // ESC[2J rather than clear(1), which can also send ESC[3J and empty tmux's history. Lines
        // of 100 digits, so they wrap when the pane is made narrower.
        let last = initial.height + 3
        try sendKeys(0, "printf '\\033[H\\033[2J'; for i in {1..\(last)}; do printf '%0100d\\n' $i; done")
        try waitUntil("the clear and long lines") {
            try server.lines(["capture-pane", "-p", "-t", "%0"]).contains(String(format: "%0100d", last))
        }
        try settle(gateway, panes: panes)
        let scrolledBeforeDetaching = try XCTUnwrap(Int(try XCTUnwrap(
            try server.lines(["display", "-p", "-t", "%0", "#{history_scrolled}"]).first)))
        XCTAssertGreaterThan(scrolledBeforeDetaching, 0)

        _ = try server.lines(["detach-client", "-s", "s"])
        waitUntil("the client to detach") { gateway.tmuxController == nil }
        try waitUntil("tmux to drop the client") {
            try server.lines(["list-clients"]).allSatisfy { $0.isEmpty }
        }
        let again = try attach()
        try settle(again, panes: panes)
        XCTAssertEqual(try report(again, panes: panes), [], "after reattaching")
        XCTAssertNotNil(trackedCount(try XCTUnwrap(again.tmuxController?.session(forWindowPane: 0))),
                        "the count tmux reported should be used")

        // Scroll a few more lines after attaching, so the count iTerm2 follows starts from the
        // one tmux reported.
        try sendKeys(0, "seq 2001 2003")
        try waitUntil("the third seq") {
            try server.lines(["capture-pane", "-p", "-t", "%0"]).contains("2003")
        }
        try settle(again, panes: panes)
        let scrolled = try XCTUnwrap(Int(try XCTUnwrap(
            try server.lines(["display", "-p", "-t", "%0", "#{history_scrolled}"]).first)))

        let session = try XCTUnwrap(again.tmuxController?.session(forWindowPane: 0))
        let window = try XCTUnwrap(session.delegate?.realParentWindow()?.window)
        let original = window.frame
        window.setFrame(NSRect(x: original.minX, y: original.minY - 400,
                               width: original.width + widthChange, height: original.height + 400),
                        display: true)
        try settle(again, panes: panes)
        let grown = try tmuxState(0)
        XCTAssertGreaterThan(Int(grown.height - initial.height), scrolled,
                             "the pane should grow by more rows than tmux can bring back")
        XCTAssertEqual(try report(again, panes: panes), [], "after growing")
        XCTAssertEqual(rows(session), try tmuxRows(0, height: grown.height))
        XCTAssertFalse(rows(session).contains("1300"), "lines tmux hid by clearing came back")
        XCTAssertEqual(warnings, [])
    }

    // Reattaching to a zoomed pane opens its window unzoomed and then zooms it. The pane is loaded
    // at its zoomed size, which tmux's count is for, so iTerm2 takes the count right away.
    func testReattachingToAZoomedPaneTakesTheCountAfterTheZoom() throws {
        guard try server.lines(["display", "-p", "-t", "%0", "#{history_scrolled}"]).first?.isEmpty == false else {
            throw XCTSkip("This tmux has no history_scrolled format")
        }
        _ = try server.lines(["set", "-g", "default-command", bash])
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])
        let gateway = try attach()
        _ = try server.lines(["split-window", "-v", "-t", "%0", bash])
        waitUntil("the second pane") {
            gateway.tmuxController?.session(forWindowPane: 1) != nil
        }
        _ = try server.lines(["resize-pane", "-Z", "-t", "%0"])
        try waitUntil("the pane to zoom") {
            try server.lines(["display", "-p", "-t", "%0", "#{window_zoomed_flag}"]).first == "1"
        }
        try settle(gateway, panes: [0])
        let zoomed = try tmuxState(0)
        // Clear, then scroll a few lines, so tmux's count is small but not 0.
        try sendKeys(0, "printf '\\033[H\\033[2J'; printf '%s\\n' {101..\(100 + zoomed.height + 3)}")
        try waitUntil("the lines") {
            try server.lines(["capture-pane", "-p", "-t", "%0"]).contains("\(100 + zoomed.height + 3)")
        }
        try settle(gateway, panes: [0])

        _ = try server.lines(["detach-client", "-s", "s"])
        waitUntil("the client to detach") { gateway.tmuxController == nil }
        try waitUntil("tmux to drop the client") {
            try server.lines(["list-clients"]).allSatisfy { $0.isEmpty }
        }
        let again = try attach()
        waitUntil("the pane to be zoomed in iTerm2") {
            guard let session = again.tmuxController?.session(forWindowPane: 0) else {
                return false
            }
            return itermState(session).height == zoomed.height
        }
        try settle(again, panes: [0])
        let session = try XCTUnwrap(again.tmuxController?.session(forWindowPane: 0))
        let tmuxCount = try tmuxHistoryScrolled(0)
        XCTAssertGreaterThan(tmuxCount, 0)
        XCTAssertEqual(trackedCount(session), tmuxCount)
        XCTAssertEqual(rows(session), try tmuxRows(0, height: zoomed.height), "after reattaching")

        // Grow by more than the count. tmux brings back only the lines scrolled since the clear.
        let window = try XCTUnwrap(session.delegate?.realParentWindow()?.window)
        let original = window.frame
        window.setFrame(NSRect(x: original.minX, y: original.minY - 200,
                               width: original.width, height: original.height + 200),
                        display: true)
        try waitUntil("the pane to grow") {
            try tmuxState(0).height > zoomed.height
        }
        try settle(again, panes: [0])
        let grown = try tmuxState(0)
        XCTAssertGreaterThan(Int(grown.height - zoomed.height), tmuxCount)
        XCTAssertEqual(try report(again, panes: [0]), [], "after growing")
        XCTAssertEqual(rows(session), try tmuxRows(0, height: grown.height), "after growing")
        XCTAssertEqual(warnings, [])
    }

    // While the alternate screen shows, tmux's main screen keeps the size it had when the
    // alternate screen was entered, so a pane resized since then has a count for another size.
    // Reattaching there leaves the count unknown, with or without tmux reporting the saved size.
    func testReattachingInTheAlternateScreenLeavesTheCountUnknown() throws {
        guard try server.lines(["display", "-p", "-t", "%0", "#{history_scrolled}"]).first?.isEmpty == false else {
            throw XCTSkip("This tmux has no history_scrolled format")
        }
        _ = try server.lines(["set", "-g", "default-command", bash])
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])
        let gateway = try attach()
        _ = try server.lines(["split-window", "-v", "-t", "%0", bash])
        waitUntil("the second pane") {
            gateway.tmuxController?.session(forWindowPane: 1) != nil
        }
        try settle(gateway, panes: [0, 1])
        try sendKeys(0, "printf '\\033[?1049h'")
        try waitUntil("the alternate screen") {
            try server.lines(["display", "-p", "-t", "%0", "#{alternate_on}"]).first == "1"
        }
        let before = try tmuxState(0)
        _ = try server.lines(["resize-pane", "-t", "%0", "-D", "5"])
        try waitUntil("the pane to grow") {
            try tmuxState(0).height == before.height + 5
        }
        try settle(gateway, panes: [0, 1])

        _ = try server.lines(["detach-client", "-s", "s"])
        waitUntil("the client to detach") { gateway.tmuxController == nil }
        try waitUntil("tmux to drop the client") {
            try server.lines(["list-clients"]).allSatisfy { $0.isEmpty }
        }
        let again = try attach()
        try settle(again, panes: [0, 1])
        XCTAssertNil(trackedCount(try XCTUnwrap(again.tmuxController?.session(forWindowPane: 0))))
        XCTAssertEqual(warnings, [])
    }

    // Reattaching while the alternate screen shows, with the pane at the size it had when the
    // alternate screen was entered. tmux's count applies to the main screen as loaded, so after
    // leaving the alternate screen, growing brings back only the lines scrolled since the clear.
    func testGrowingAfterReattachingInTheAlternateScreen() throws {
        _ = try server.lines(["set", "-g", "default-command", bash])
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])
        let gateway = try attach()
        let panes = [0]
        try settle(gateway, panes: panes)
        let initial = try tmuxState(0)
        // Clear, then scroll a few lines, so tmux's count is small but not 0. Brace expansion
        // rather than seq, which can print malloc warnings under the test runner.
        try sendKeys(0, "printf '\\033[H\\033[2J'; printf '%s\\n' {101..\(100 + initial.height + 3)}")
        try waitUntil("the lines") {
            try server.lines(["capture-pane", "-p", "-t", "%0"]).contains("\(100 + initial.height + 3)")
        }
        try sendKeys(0, "printf '\\033[?1049h\\033[HALT'")
        try waitUntil("the alternate screen") {
            try server.lines(["display", "-p", "-t", "%0", "#{alternate_on}"]).first == "1"
        }
        guard try server.lines(["display", "-p", "-t", "%0", "#{alternate_saved_width}"]).first?.isEmpty == false else {
            throw XCTSkip("This tmux has no alternate_saved_width format")
        }
        try settle(gateway, panes: panes)

        _ = try server.lines(["detach-client", "-s", "s"])
        waitUntil("the client to detach") { gateway.tmuxController == nil }
        try waitUntil("tmux to drop the client") {
            try server.lines(["list-clients"]).allSatisfy { $0.isEmpty }
        }
        let again = try attach()
        try settle(again, panes: panes)
        let session = try XCTUnwrap(again.tmuxController?.session(forWindowPane: 0))
        let tmuxCount = try tmuxHistoryScrolled(0)
        XCTAssertGreaterThan(tmuxCount, 0)
        XCTAssertEqual(trackedCount(session), tmuxCount)

        try sendKeys(0, "printf '\\033[?1049l'")
        try waitUntil("the main screen") {
            try server.lines(["display", "-p", "-t", "%0", "#{alternate_on}"]).first == "0"
        }
        try settle(again, panes: panes)
        XCTAssertEqual(try report(again, panes: panes), [], "after leaving the alternate screen")
        XCTAssertEqual(rows(session), try tmuxRows(0, height: initial.height), "after leaving the alternate screen")

        // Grow by more than the count.
        let countBeforeGrowing = try tmuxHistoryScrolled(0)
        let window = try XCTUnwrap(session.delegate?.realParentWindow()?.window)
        let original = window.frame
        window.setFrame(NSRect(x: original.minX, y: original.minY - 200,
                               width: original.width, height: original.height + 200),
                        display: true)
        try waitUntil("the pane to grow") {
            try tmuxState(0).height > initial.height
        }
        try settle(again, panes: panes)
        let grown = try tmuxState(0)
        XCTAssertGreaterThan(Int(grown.height - initial.height), countBeforeGrowing)
        XCTAssertEqual(try report(again, panes: panes), [], "after growing")
        XCTAssertEqual(rows(session), try tmuxRows(0, height: grown.height), "after growing")
        XCTAssertEqual(warnings, [])
    }

    // Detached while the alternate screen shows, as with a full screen program. After reattaching,
    // leaving the alternate screen must restore tmux's main screen and its cursor.
    func testLeavingTheAlternateScreenAfterReattaching() throws {
        _ = try server.lines(["set", "-g", "default-command", bash])
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])
        let gateway = try attach()
        let panes = [0]
        try settle(gateway, panes: panes)
        let initial = try tmuxState(0)
        // Brace expansion rather than seq, which can print malloc warnings under the test runner.
        try sendKeys(0, "printf '%s\\n' {1..\(initial.height + 5)}")
        try waitUntil("the lines") {
            try server.lines(["capture-pane", "-p", "-t", "%0"]).contains("\(initial.height + 5)")
        }
        try sendKeys(0, "printf '\\033[?1049h\\033[HALT'")
        try waitUntil("the alternate screen") {
            try server.lines(["display", "-p", "-t", "%0", "#{alternate_on}"]).first == "1"
        }
        try settle(gateway, panes: panes)

        _ = try server.lines(["detach-client", "-s", "s"])
        waitUntil("the client to detach") { gateway.tmuxController == nil }
        try waitUntil("tmux to drop the client") {
            try server.lines(["list-clients"]).allSatisfy { $0.isEmpty }
        }
        let again = try attach()
        try settle(again, panes: panes)
        XCTAssertEqual(try report(again, panes: panes), [], "after reattaching")
        let session = try XCTUnwrap(again.tmuxController?.session(forWindowPane: 0))
        XCTAssertEqual(rows(session), try tmuxRows(0, height: initial.height), "after reattaching")

        try sendKeys(0, "printf '\\033[?1049l'")
        try waitUntil("the main screen") {
            try server.lines(["display", "-p", "-t", "%0", "#{alternate_on}"]).first == "0"
        }
        try settle(again, panes: panes)
        XCTAssertEqual(try report(again, panes: panes), [], "after leaving the alternate screen")
        XCTAssertEqual(rows(session), try tmuxRows(0, height: initial.height), "after leaving the alternate screen")
        XCTAssertEqual(warnings, [])
    }

    // A pane of a side-by-side split, zoomed when reattaching, grown, then unzoomed. Each step must
    // match tmux's rows and cursor.
    func testGrowingAndUnzoomingASideBySidePaneAfterReattaching() throws {
        guard try server.lines(["display", "-p", "-t", "%0", "#{history_scrolled}"]).first?.isEmpty == false else {
            throw XCTSkip("This tmux has no history_scrolled format")
        }
        _ = try server.lines(["set", "-g", "default-command", bash])
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])
        let gateway = try attach()
        _ = try server.lines(["split-window", "-h", "-t", "%0", bash])
        waitUntil("the second pane") {
            gateway.tmuxController?.session(forWindowPane: 1) != nil
        }
        let panes = [0]
        try settle(gateway, panes: [0, 1])
        _ = try server.lines(["resize-pane", "-Z", "-t", "%0"])
        try waitUntil("the pane to zoom") {
            try server.lines(["display", "-p", "-t", "%0", "#{window_zoomed_flag}"]).first == "1"
        }
        try settle(gateway, panes: panes)
        let zoomed = try tmuxState(0)
        // Brace expansion rather than seq, which can print malloc warnings under the test runner.
        try sendKeys(0, "printf '%s\\n' {1..30}; printf '\\033[H\\033[2J'; printf '%s\\n' {101..\(100 + zoomed.height + 5)}")
        try waitUntil("the lines") {
            try server.lines(["capture-pane", "-p", "-t", "%0"]).contains("\(100 + zoomed.height + 5)")
        }
        try settle(gateway, panes: panes)

        _ = try server.lines(["detach-client", "-s", "s"])
        waitUntil("the client to detach") { gateway.tmuxController == nil }
        try waitUntil("tmux to drop the client") {
            try server.lines(["list-clients"]).allSatisfy { $0.isEmpty }
        }
        let again = try attach()
        waitUntil("the pane to be zoomed in iTerm2") {
            guard let session = again.tmuxController?.session(forWindowPane: 0) else {
                return false
            }
            return itermState(session).height == zoomed.height
        }
        try settle(again, panes: panes)
        let session = try XCTUnwrap(again.tmuxController?.session(forWindowPane: 0))
        XCTAssertEqual(try report(again, panes: panes), [], "after reattaching")
        XCTAssertEqual(rows(session), try tmuxRows(0, height: zoomed.height), "after reattaching")
        let tmuxCount = try tmuxHistoryScrolled(0)
        XCTAssertEqual(trackedCount(session), tmuxCount)

        // Grow while zoomed. tmux brings back only the lines scrolled since the clear.
        let window = try XCTUnwrap(session.delegate?.realParentWindow()?.window)
        let original = window.frame
        window.setFrame(NSRect(x: original.minX, y: original.minY - 200,
                               width: original.width, height: original.height + 200),
                        display: true)
        try waitUntil("the pane to grow") {
            try tmuxState(0).height > zoomed.height
        }
        try settle(again, panes: panes)
        let grown = try tmuxState(0)
        XCTAssertGreaterThan(Int(grown.height - zoomed.height), tmuxCount)
        XCTAssertEqual(try report(again, panes: panes), [], "after growing")
        XCTAssertEqual(rows(session), try tmuxRows(0, height: grown.height), "after growing")

        _ = try server.lines(["resize-pane", "-Z", "-t", "%0"])
        try waitUntil("the pane to unzoom") {
            try server.lines(["display", "-p", "-t", "%0", "#{window_zoomed_flag}"]).first == "0"
        }
        let unzoomed = try tmuxState(0)
        waitUntil("the pane to be unzoomed in iTerm2") {
            itermState(session).width == unzoomed.width
        }
        try settle(again, panes: [0, 1])
        XCTAssertEqual(try report(again, panes: panes), [], "after unzooming")
        XCTAssertEqual(rows(session), try tmuxRows(0, height: unzoomed.height), "after unzooming")
        XCTAssertEqual(warnings, [])
    }

    // A pane zoomed when reattaching, whose screen was cleared and holds only a line and a prompt,
    // so most of it is blank. iTerm2 must show tmux's rows with the cursor after the prompt, put
    // what the shell writes next where tmux does, and still match after unzooming.
    func testReattachingToAZoomedPaneWithAShortScreen() throws {
        try reattachToAZoomedPaneWithAShortScreen(float: false)
    }

    // The same for a zoomed floating pane, which fills the tab in front of the tiled panes.
    func testReattachingToAZoomedFloatWithAShortScreen() throws {
        try reattachToAZoomedPaneWithAShortScreen(float: true)
    }

    private func reattachToAZoomedPaneWithAShortScreen(float: Bool) throws {
        _ = try server.lines(["set", "-g", "default-command", bash])
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])
        let gateway = try attach()
        let pane: Int
        if float {
            _ = try server.lines(["new-pane", "-d", "-x", "40", "-y", "10", "-X", "20", "-Y", "8", "-t", "%0"])
            guard try server.lines(["list-panes", "-a", "-F", "#{pane_id}"]).contains("%1") else {
                throw XCTSkip("This tmux has no floating panes")
            }
            pane = 1
        } else {
            _ = try server.lines(["split-window", "-v", "-t", "%0", bash])
            pane = 0
        }
        waitUntil("the second pane") {
            gateway.tmuxController?.session(forWindowPane: 1) != nil
        }
        try settle(gateway, panes: [pane])
        let unzoomedBefore = try tmuxState(pane)
        _ = try server.lines(["resize-pane", "-Z", "-t", "%\(pane)"])
        try waitUntil("the pane to zoom") {
            try server.lines(["display", "-p", "-t", "%\(pane)", "#{window_zoomed_flag}"]).first == "1"
        }
        try settle(gateway, panes: [pane])
        let zoomed = try tmuxState(pane)
        XCTAssertGreaterThan(zoomed.height, unzoomedBefore.height)
        // Scrollback, then a cleared screen with one line and a prompt. Brace expansion rather
        // than seq, which can print malloc warnings under the test runner.
        try sendKeys(pane, "printf '%s\\n' {1..30}; printf '\\033[H\\033[2J'; echo TOP")
        try waitUntil("the cleared screen") {
            try server.lines(["capture-pane", "-p", "-t", "%\(pane)"]).first == "TOP"
        }
        try settle(gateway, panes: [pane])

        _ = try server.lines(["detach-client", "-s", "s"])
        waitUntil("the client to detach") { gateway.tmuxController == nil }
        try waitUntil("tmux to drop the client") {
            try server.lines(["list-clients"]).allSatisfy { $0.isEmpty }
        }
        let again = try attach()
        waitUntil("the pane's session") {
            again.tmuxController?.session(forWindowPane: Int32(pane)) != nil
        }
        try settle(again, panes: [pane])
        let session = try XCTUnwrap(again.tmuxController?.session(forWindowPane: Int32(pane)))
        let reattached = try tmuxState(pane)
        XCTAssertEqual([reattached.width, reattached.height], [zoomed.width, zoomed.height],
                       "tmux's pane is still zoomed after reattaching")
        XCTAssertEqual(try report(again, panes: [pane]), [], "after reattaching")
        XCTAssertEqual(rows(session), try tmuxRows(pane, height: zoomed.height), "after reattaching")
        if let tmuxCount = Int(try server.lines(["display", "-p", "-t", "%\(pane)", "#{history_scrolled}"]).first ?? "") {
            XCTAssertEqual(trackedCount(session), tmuxCount)
        }

        try sendKeys(pane, "echo AFTER")
        try waitUntil("the output") {
            try server.lines(["capture-pane", "-p", "-t", "%\(pane)"]).contains("AFTER")
        }
        try settle(again, panes: [pane])
        XCTAssertEqual(try report(again, panes: [pane]), [], "after typing")
        XCTAssertEqual(rows(session), try tmuxRows(pane, height: zoomed.height), "after typing")

        _ = try server.lines(["resize-pane", "-Z", "-t", "%\(pane)"])
        try waitUntil("the pane to unzoom") {
            try server.lines(["display", "-p", "-t", "%\(pane)", "#{window_zoomed_flag}"]).first == "0"
        }
        let unzoomed = try tmuxState(pane)
        waitUntil("the pane to be unzoomed in iTerm2") {
            itermState(session).height == unzoomed.height
        }
        try settle(again, panes: [pane])
        XCTAssertEqual(try report(again, panes: [pane]), [], "after unzooming")
        XCTAssertEqual(rows(session), try tmuxRows(pane, height: unzoomed.height), "after unzooming")
        XCTAssertEqual(warnings, [])
    }

    // A float zoomed in a window whose tab is in the background after reattaching. Selecting the
    // tab must focus the float, not the tiled pane it covers: selecting that pane makes tmux unzoom.
    func testSelectingABackgroundTabKeepsItsFloatZoomed() throws {
        openTmuxWindowsAsTabs()
        _ = try server.lines(["set", "-g", "default-command", bash])
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])
        let gateway = try attach()
        _ = try server.lines(["new-pane", "-d", "-x", "40", "-y", "10", "-X", "20", "-Y", "8", "-t", "%0"])
        guard try server.lines(["list-panes", "-a", "-F", "#{pane_id}"]).contains("%1") else {
            throw XCTSkip("This tmux has no floating panes")
        }
        waitUntil("the float") {
            gateway.tmuxController?.session(forWindowPane: 1) != nil
        }
        _ = try server.lines(["resize-pane", "-Z", "-t", "%1"])
        try waitUntil("the float to zoom") {
            try server.lines(["display", "-p", "-t", "%1", "#{window_zoomed_flag}"]).first == "1"
        }
        // A second window, current in tmux when the client detaches.
        _ = try server.lines(["new-window", "-t", "s", bash])
        waitUntil("the second window") {
            gateway.tmuxController?.session(forWindowPane: 2) != nil
        }
        _ = try server.lines(["select-window", "-t", "@1"])
        try waitUntil("the second window to be current") {
            try server.lines(["display", "-p", "-t", "s", "#{window_id}"]).first == "@1"
        }

        _ = try server.lines(["detach-client", "-s", "s"])
        waitUntil("the client to detach") { gateway.tmuxController == nil }
        try waitUntil("tmux to drop the client") {
            try server.lines(["list-clients"]).allSatisfy { $0.isEmpty }
        }
        let again = try attach()
        waitUntil("both windows") {
            again.tmuxController?.session(forWindowPane: 1) != nil &&
                again.tmuxController?.session(forWindowPane: 2) != nil
        }
        let tab = try XCTUnwrap(again.tmuxController?.window(0))
        let float = try XCTUnwrap(again.tmuxController?.session(forWindowPane: 1))
        waitUntil("the zoomed float to be the tab's active session") {
            tab.activeSession === float
        }
        let term = try XCTUnwrap(tab.realParentWindow())
        XCTAssertFalse(term.currentTab() === tab, "window 0's tab is in the background")
        try XCTAssertEqual(server.lines(["display", "-p", "-t", "%1", "#{window_zoomed_flag} #{pane_active}"]),
                           ["1 1"], "tmux has the float zoomed and active before the tab is selected")

        term.tabView().selectTabViewItem(tab.tabViewItem)
        XCTAssertTrue(tab.activeSession === float, "the float stays active in iTerm2")
        // iTerm2 tells tmux about the newly selected window after any select-pane, and tmux runs
        // a client's commands in order, so once the window is current tmux has seen both.
        try waitUntil("tmux to select the window") {
            try server.lines(["display", "-p", "-t", "s", "#{window_id}"]).first == "@0"
        }
        try XCTAssertEqual(server.lines(["display", "-p", "-t", "%1", "#{window_zoomed_flag} #{pane_active}"]),
                           ["1 1"], "tmux keeps the float zoomed and active")
        XCTAssertEqual(warnings, [])
    }

    // Attaching selects the tab of tmux's current window, not the last one to open, and leaves
    // tmux's current window alone.
    func testReattachingSelectsTmuxsCurrentWindow() throws {
        openTmuxWindowsAsTabs()
        _ = try server.lines(["set", "-g", "default-command", bash])
        _ = try server.lines(["respawn-pane", "-k", "-t", "%0", bash])
        let gateway = try attach()
        _ = try server.lines(["new-window", "-t", "s", bash])
        waitUntil("the second window") {
            gateway.tmuxController?.session(forWindowPane: 1) != nil
        }
        _ = try server.lines(["select-window", "-t", "@0"])
        try waitUntil("the first window to be current") {
            try server.lines(["display", "-p", "-t", "s", "#{window_id}"]).first == "@0"
        }

        _ = try server.lines(["detach-client", "-s", "s"])
        waitUntil("the client to detach") { gateway.tmuxController == nil }
        try waitUntil("tmux to drop the client") {
            try server.lines(["list-clients"]).allSatisfy { $0.isEmpty }
        }
        let again = try attach()
        waitUntil("both windows") {
            again.tmuxController?.session(forWindowPane: 1) != nil
        }
        let first = try XCTUnwrap(again.tmuxController?.window(0))
        let second = try XCTUnwrap(again.tmuxController?.window(1))
        let term = try XCTUnwrap(first.realParentWindow())
        XCTAssertTrue(second.realParentWindow() === term, "the windows are tabs of one window")
        waitUntil("the first window's tab to be selected") {
            term.currentTab() === first
        }
        // tmux answers a client's commands in order, so once this is answered tmux has run any
        // select-window iTerm2 sent while attaching.
        var answered = false
        let reply = TmuxTestReply { _ in answered = true }
        again.tmuxController?.gateway.sendCommand("display -p x",
                                                  responseTarget: reply,
                                                  responseSelector: #selector(TmuxTestReply.handle(_:)))
        waitUntil("tmux to answer") { answered }
        try XCTAssertEqual(server.lines(["display", "-p", "-t", "s", "#{window_id}"]), ["@0"],
                           "tmux's current window is unchanged")
        XCTAssertEqual(warnings, [])
    }
}
