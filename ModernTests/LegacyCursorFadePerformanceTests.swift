//
//  LegacyCursorFadePerformanceTests.swift
//  ModernTests
//
//  How long the legacy renderer takes to draw a 200-column screen with a block cursor, not
//  fading and halfway through a Smooth Blink fade. The times are reported, not checked.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class LegacyCursorFadePerformanceTests: LegacyCursorDrawingTestCase {
    // Runs only when ITERM_CURSOR_FADE_BENCHMARK is set, because it takes seconds and checks
    // nothing.
    override func setUpWithError() throws {
        try super.setUpWithError()
        guard ProcessInfo.processInfo.environment["ITERM_CURSOR_FADE_BENCHMARK"] != nil else {
            throw XCTSkip("Set ITERM_CURSOR_FADE_BENCHMARK to measure the legacy cursor fade")
        }
    }

    private func measureDrawing(fadeAlpha: CGFloat?) {
        let line = String(repeating: "abcdefghij", count: 20)
        let screen = makeScreen(columns: 200)
        feed(screen, goto(2, 1) + line)
        feed(screen, gotoCursor)
        let options = Options(fadeAlpha: fadeAlpha, columns: 200)
        measure {
            for _ in 0..<20 {
                _ = render(screen, cursor: .block, options: options)
            }
        }
    }

    func testDrawingWithACursorThatIsNotFading() {
        measureDrawing(fadeAlpha: nil)
    }

    func testDrawingWithACursorHalfwayThroughAFade() {
        measureDrawing(fadeAlpha: 0.5)
    }
}
