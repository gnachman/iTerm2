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
}
