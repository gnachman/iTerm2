//
//  WindowVisibilityTests.swift
//  ModernTests
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

/// A window whose visibility signals are set by the test, since a real window's occlusion state
/// comes from the window server.
private final class StubWindow: NSWindow {
    var stubIsVisible = true
    var stubIsMiniaturized = false
    var stubOcclusionState: NSWindow.OcclusionState = .visible

    override var isVisible: Bool { stubIsVisible }
    override var isMiniaturized: Bool { stubIsMiniaturized }
    override var occlusionState: NSWindow.OcclusionState { stubOcclusionState }
}

final class WindowVisibilityTests: XCTestCase {
    private func makeWindow() -> StubWindow {
        StubWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.titled],
                   backing: .buffered,
                   defer: true)
    }

    func testUncoveredOnScreenWindowShowsContent() {
        XCTAssertTrue(WindowVisibility.windowShowsContent(makeWindow()))
    }

    // The case this predicate exists for: a window that is fully covered or on another Space is
    // still isVisible and not miniaturized; only its occlusion state says it can't be seen.
    func testCoveredOrOtherSpaceWindowDoesNotShowContent() {
        let window = makeWindow()
        window.stubOcclusionState = []
        XCTAssertTrue(window.isVisible)
        XCTAssertFalse(window.isMiniaturized)
        XCTAssertFalse(WindowVisibility.windowShowsContent(window))
    }

    func testOrderedOutWindowDoesNotShowContent() {
        let window = makeWindow()
        window.stubIsVisible = false
        XCTAssertFalse(WindowVisibility.windowShowsContent(window))
    }

    func testMiniaturizedWindowDoesNotShowContent() {
        let window = makeWindow()
        window.stubIsMiniaturized = true
        XCTAssertFalse(WindowVisibility.windowShowsContent(window))
    }

    func testNoWindowDoesNotShowContent() {
        XCTAssertFalse(WindowVisibility.windowShowsContent(nil))
    }
}
