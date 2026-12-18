//
//  ColorMapMirrorLayoutTests.swift
//  ModernTests
//
//  A change to the color map is made on the mutation queue and then copied to
//  the main thread's color map by a side effect (see
//  -[VT100ScreenMutableState mutateColorMap:]). A new background color then
//  reaches the window through -[PseudoTerminal tabSessionDidChangeBackgroundColor:],
//  which in one synchronous pass updates the tab colors and the window's
//  background, the title and border views, and transparency. The last two can
//  resize sessions, and a resize joins threads, which asserts during an
//  ordinary (unpaused) side effect. That happened for real when closing a tab
//  revealed a session whose appearance then changed while side effects ran.
//
//  A real border toggle can't be produced reliably here, so these tests check
//  a stand-in: whenever the window's appearance is updated
//  (iTermWindowAppearanceDidChange, posted from -[PseudoTerminal
//  setBackgroundColor:] in that same pass), and whenever the session's view or
//  the window's content view changes size, joining threads must be allowed.
//  That is the condition the assertion in -[VT100Screen
//  performBlockWithJoinedThreads:] checks.
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

final class ColorMapMirrorLayoutTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture!

    override func setUp() {
        super.setUp()
        // -[PseudoTerminal tabSessionDidChangeBackgroundColor:] updates the tab
        // colors, and with them the window's background, only in the Minimal style.
        setPreferences([kPreferenceKeyTabStyle: Int(iTermPreferencesTabStyle.TAB_STYLE_MINIMAL.rawValue)])
        let fixture = TerminalWindowTestFixture()
        self.fixture = fixture
        // Teardown blocks run last in, first out, so the window closes before the
        // preferences it was made with are restored.
        addTeardownBlock {
            fixture.close()
        }
    }

    override func tearDown() {
        fixture = nil
        super.tearDown()
    }

    // Finishes the work left over from making the window: a join runs pending side
    // effects, and draining the main queue runs what they deferred.
    private func settle(_ screen: VT100Screen) {
        screen.performBlock(joinedThreads: { _, _, _ in })
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        wait(for: [drained], timeout: 15)
    }

    private struct Event {
        let name: String
        let joinPermitted: Bool
        let stack: [String]
    }

    private static func sameColor(_ a: NSColor?, _ b: NSColor) -> Bool {
        guard let a = a?.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else {
            return false
        }
        return abs(a.redComponent - b.redComponent) < 0.002 &&
            abs(a.greenComponent - b.greenComponent) < 0.002 &&
            abs(a.blueComponent - b.blueComponent) < 0.002
    }

    // Changes the session's background with `change` and checks the stand-in described above.
    private func checkBackgroundChange(_ change: (VT100Screen, NSColor) -> Void,
                                       file: StaticString = #filePath,
                                       line: UInt = #line) throws {
        let session = try XCTUnwrap(fixture.terminal.currentSession(), file: file, line: line)
        let screen = try XCTUnwrap(session.screen, file: file, line: line)
        let window = fixture.window
        let contentView = try XCTUnwrap(window.contentView, file: file, line: line)
        let sessionView: NSView = try XCTUnwrap(session.view, file: file, line: line)
        let mutableState: VT100ScreenMutableState = screen.mutableState
        settle(screen)
        let newBackground = screen.colorMap.color(forKey: kColorMapBackground)?.isDark == true
            ? NSColor(srgbRed: 0.95, green: 0.9, blue: 0.8, alpha: 1)
            : NSColor(srgbRed: 0.05, green: 0.1, blue: 0.2, alpha: 1)

        var events = [Event]()
        func record(_ name: String) {
            events.append(Event(name: name,
                                joinPermitted: !mutableState.performingSideEffect || mutableState.performingPausedSideEffect,
                                stack: Thread.callStackSymbols))
        }
        let reachedWindow = expectation(description: "the new background reaches the window")
        reachedWindow.assertForOverFulfill = false
        let center = NotificationCenter.default
        var observers = [NSObjectProtocol]()
        // iTermWindowAppearanceDidChange (NSWindow+iTerm.h), whose header Swift can't see.
        observers.append(center.addObserver(forName: NSNotification.Name("iTermWindowAppearanceDidChange"),
                                            object: window,
                                            queue: nil) { _ in
            // Count only updates made after the change reached the main thread's color map.
            guard Self.sameColor(screen.colorMap.color(forKey: kColorMapBackground), newBackground) else {
                return
            }
            record("window appearance")
            reachedWindow.fulfill()
        })
        for (name, view) in [("session view", sessionView), ("content view", contentView)] {
            observers.append(center.addObserver(forName: NSView.frameDidChangeNotification,
                                                object: view,
                                                queue: nil) { _ in
                record("\(name) frame")
            })
        }
        defer {
            observers.forEach { center.removeObserver($0) }
        }

        // The window is told after the main thread's color map has the new background (the
        // observer checks), which shows the mirror ran. Don't check the color map afterward:
        // `change` sets only the color map, not the profile, and the Minimal style's appearance
        // update then makes the session reload its colors from the profile.
        change(screen, newBackground)
        wait(for: [reachedWindow], timeout: 15)

        for event in events where !event.joinPermitted {
            XCTFail("\(event.name) changed during an unpaused side effect, where resizing a session asserts:\n" +
                    event.stack.joined(separator: "\n"),
                    file: file, line: line)
        }
    }

    // The color map is changed outside any side effect, so the mirror runs in
    // the join's own drain of the side-effect queue.
    func testBackgroundMirrorReachesWindowOnlyWhereJoiningIsAllowed() throws {
        try checkBackgroundChange { screen, color in
            screen.setColorsFrom([NSNumber(value: kColorMapBackground): color], harmonize: false)
        }
    }

    // As when AppKit changes a session's appearance while side effects run: the
    // color map is changed from inside an ordinary side effect. Side effects
    // don't nest, so the mirror runs after that side effect returns, in the
    // same drain.
    func testBackgroundChangedDuringSideEffectReachesWindowOnlyWhereJoiningIsAllowed() throws {
        try checkBackgroundChange { screen, color in
            let mutableState: VT100ScreenMutableState = screen.mutableState
            mutableState.addSideEffect({ _ in
                screen.setColorsFrom([NSNumber(value: kColorMapBackground): color], harmonize: false)
            }, name: "change background during a side effect")
            mutableState.tokenExecutor.executeSideEffectsImmediately(syncFirst: false)
        }
    }
}
