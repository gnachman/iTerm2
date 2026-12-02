//
//  TmuxTabSelectionEndToEndTests.swift
//  iTerm2 ModernTests
//
//  The selected-tab context menu with real tmux tabs. NOT a unit test: like
//  TmuxWorkgroupEndToEndHarness, it starts a private tmux server and launches
//  a real session running `tmux -CC attach`, so the test host has real tmux
//  Integration tabs, whose closing finishes only when tmux reports the window
//  gone. It opens windows, so it also needs ITERM2_ONSCREEN_TESTS=1. Run it
//  with
//
//    TEST_RUNNER_ITERM2_TMUX_E2E=1 TEST_RUNNER_ITERM2_ONSCREEN_TESTS=1 \
//      TEST_RUNNER_ITERM2_TMUX_PATH=/opt/homebrew/bin/tmux \
//      tools/run_tests.expect ModernTests/TmuxTabSelectionEndToEndTests
//
//  otherwise every test skips.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TmuxTabSelectionEndToEndTests: XCTestCase, iTermWarningHandler {
    private var server: TmuxTestServer!
    private var gatewaySessions = [PTYSession]()
    /// Warnings other than the ones closing tabs is expected to show.
    private var unexpectedWarnings = [String]()
    private var closeWarnings = 0
    private var savedOpenTmuxWindowsIn: Int32?
    private let timeout: TimeInterval = 30

    override func setUpWithError() throws {
        try super.setUpWithError()
        let environment = ProcessInfo.processInfo.environment
        guard environment["ITERM2_TMUX_E2E"] == "1" else {
            throw XCTSkip("End-to-end test; see the top of TmuxTabSelectionEndToEndTests.swift")
        }
        // It opens real windows in the test host.
        try OnscreenTestGate.skipUnlessEnabled()
        let path = environment["ITERM2_TMUX_PATH"] ?? "/opt/homebrew/bin/tmux"
        server = try TmuxTestServer(tmuxPath: path)
        iTermWarning.setWarningHandler(self)
        // The tmux windows must be tabs of one window to be selected together.
        savedOpenTmuxWindowsIn = iTermPreferences.int(forKey: kPreferenceKeyOpenTmuxWindowsIn)
        iTermPreferences.setInt(1 /* kOpenTmuxWindowsAsNativeTabsInNewWindow */, forKey: kPreferenceKeyOpenTmuxWindowsIn)
    }

    // Closing tmux tabs asks once whether to close them (a tmux tab's jobs
    // are hidden from iTerm2, so it always asks), then for each tab whether
    // to kill or hide its tmux window. Kill, as a user closing them would.
    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        switch identifier {
        case "NoSyncCloseTabGroup":
            closeWarnings += 1
            return .alertFirstButtonReturn
        case "ClosingTmuxTabKillsTmuxWindows":
            if let index = alert.buttons.firstIndex(where: { $0.title == "Kill" }) {
                return NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index)
            }
            unexpectedWarnings.append("no Kill button: \(alert.buttons.map(\.title))")
            return .alertSecondButtonReturn
        default:
            unexpectedWarnings.append("\(identifier ?? "nil"): \(alert.informativeText)")
            return .alertFirstButtonReturn
        }
    }

    override func tearDown() {
        for session in gatewaySessions {
            session.tmuxController?.detach()
        }
        server?.kill()
        for session in gatewaySessions {
            // Find the window first: a terminated session no longer knows it.
            let window = session.delegate?.realParentWindow()?.window
            session.terminate()
            window?.close()
        }
        gatewaySessions = []
        if let savedOpenTmuxWindowsIn {
            iTermPreferences.setInt(savedOpenTmuxWindowsIn, forKey: kPreferenceKeyOpenTmuxWindowsIn)
            self.savedOpenTmuxWindowsIn = nil
        }
        XCTAssertEqual(unexpectedWarnings, [], "Warnings would have put up modal alerts")
        // nil, though declared nonnull, is how alerts are shown again.
        _ = (iTermWarning.self as AnyObject).perform(#selector(iTermWarning.setWarningHandler(_:)), with: nil)
        super.tearDown()
    }

    // MARK: - Helpers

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

    /// Makes `count` tmux windows on the server, attaches the test host to it, and returns the
    /// terminal window with a tab for each, in tmux's order.
    private func attachWithTabs(_ count: Int,
                                file: StaticString = #filePath, line: UInt = #line) throws -> PseudoTerminal {
        for _ in 1..<count {
            _ = try server.lines(["new-window", "-d", "-a", "-t", "s:{end}", "exec sleep 86400"])
        }
        var profile = (ProfileModel.sharedInstance()?.defaultProfile() as? [AnyHashable: Any]) ?? [:]
        profile[KEY_GUID] = UUID().uuidString
        profile[KEY_NAME] = "tmux tab selection e2e"
        profile[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeCustomValue
        profile[KEY_COMMAND_LINE] = ([server.tmuxPath] + server.baseArguments + ["-CC", "attach", "-t", "s"])
            .joined(separator: " ")
        var launched: PTYSession?
        iTermSessionLauncher.launchBookmark(profile, in: nil, respectTabbingMode: false) { launched = $0 }
        waitUntil("the gateway session to launch", file: file, line: line) { launched != nil }
        let gateway = try XCTUnwrap(launched, file: file, line: line)
        // Tear-down kills the server, which ends the gateway, often within the few seconds that
        // count as a short-lived session. The modal warning about that would stall the run.
        gateway.isSingleUseSession = true
        gatewaySessions.append(gateway)
        waitUntil("the first window's session", file: file, line: line) {
            gateway.tmuxController?.session(forWindowPane: 0) != nil || gateway.exited
        }
        XCTAssertFalse(gateway.exited, "tmux -CC attach exited:\n\(gateway.screen.compactLineDumpWithContinuationMarks())",
                       file: file, line: line)
        let first = try XCTUnwrap(gateway.tmuxController?.session(forWindowPane: 0), file: file, line: line)
        let terminal = try XCTUnwrap(first.delegate?.realParentWindow() as? PseudoTerminal, file: file, line: line)
        waitUntil("a tab for each tmux window", file: file, line: line) {
            (terminal.tabs() ?? []).count == count && (terminal.tabs() ?? []).allSatisfy { $0.isTmuxTab }
        }
        XCTAssertEqual((terminal.tabs() ?? []).count, count, "the tmux windows open as tabs of one window",
                       file: file, line: line)
        terminal.tabBarControl()?.updateWithoutAnimation()
        return terminal
    }

    // Make `tabs[selected]` the selection with `tabs[active]` on show.
    private func select(_ selected: [Int], showing active: Int, in terminal: PseudoTerminal) throws {
        let all = terminal.tabs() ?? []
        terminal.tabView().selectTabViewItem(try XCTUnwrap(all[active].tabViewItem))
        let bar = try XCTUnwrap(terminal.tabBarControl())
        bar.updateWithoutAnimation()
        bar.multiSelectedTabViewItemsForTesting = try selected.map { try XCTUnwrap(all[$0].tabViewItem) }
        XCTAssertEqual(bar.multiSelectedTabViewItems.count, selected.count, "precondition")
        XCTAssertTrue(terminal.currentTab() === all[active], "precondition")
    }

    private func contextMenu(for tab: PTYTab, in terminal: PseudoTerminal) throws -> NSMenu {
        let item = try XCTUnwrap(tab.tabViewItem)
        let tabView = try XCTUnwrap(item.tabView)
        return try XCTUnwrap(terminal.tabView(tabView, menuFor: item))
    }

    private func items(in menu: NSMenu, action: String) -> [NSMenuItem] {
        return menu.items.filter { $0.action == NSSelectorFromString(action) }
    }

    // MARK: - Tests

    // tmux tabs can't be duplicated, so a selection with one has no Duplicate item at all.
    func testASelectionOfTmuxTabsHasNoDuplicateItem() throws {
        let terminal = try attachWithTabs(4)
        let all = terminal.tabs() ?? []
        try select([0, 1, 2], showing: 0, in: terminal)
        let menu = try contextMenu(for: all[1], in: terminal)
        XCTAssertEqual(items(in: menu, action: "closeSelectedTabs:").count, 1, "the menu is the selection's")
        XCTAssertEqual(items(in: menu, action: "duplicateSelectedTabs:").count, 0)
        XCTAssertEqual(items(in: menu, action: "duplicateTab:").count, 0)
    }

    // Close Other Tabs with the tab on show outside the selection shows the first selected tab
    // before anything closes. tmux tabs close only once tmux reports their windows gone, after
    // the action returns; the first selected tab stays on show until then and after.
    func testCloseOtherTabsKeepsTheFirstSelectedTabOnShowWhileTmuxTabsClose() throws {
        let terminal = try attachWithTabs(4)
        let all = terminal.tabs() ?? []
        try select([1, 3], showing: 0, in: terminal)
        let menu = try contextMenu(for: all[1], in: terminal)
        let menuItem = try XCTUnwrap(items(in: menu, action: "closeTabsOutsideSelection:").first)

        _ = terminal.perform(NSSelectorFromString("closeTabsOutsideSelection:"), with: menuItem)

        XCTAssertEqual(closeWarnings, 1, "asks once")
        XCTAssertTrue(terminal.currentTab() === all[1], "the first selected tab is on show at once")
        XCTAssertTrue((terminal.tabs() ?? []).contains { $0 === all[0] },
                      "precondition: the tmux tab on show has not closed yet")
        var shownWhileClosing = Set<ObjectIdentifier>()
        waitUntil("the other tmux tabs to close") {
            if let current = terminal.currentTab() {
                shownWhileClosing.insert(ObjectIdentifier(current))
            }
            return (terminal.tabs() ?? []).elementsEqual([all[1], all[3]], by: ===)
        }
        XCTAssertEqual(shownWhileClosing, [ObjectIdentifier(all[1])], "no other tab was shown while they closed")
        XCTAssertTrue(terminal.currentTab() === all[1])
        let windows = try server.lines(["list-windows", "-t", "s", "-F", "#{window_id}"])
        XCTAssertEqual(windows.count, 2, "their tmux windows were killed: \(windows)")
    }
}
