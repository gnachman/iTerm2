//
//  SessionRestorationSpacesTests.swift
//  ModernTests
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

/// A window whose visibility is set by the test, so no window has to go on screen.
private final class StubWindow: NSWindow {
    var stubIsVisible = true
    override var isVisible: Bool { stubIsVisible }
}

final class SessionRestorationSpacesTests: XCTestCase {
    private let space: [String: Any] = ["UUID": "6A1B5A4C-0000-4000-8000-000000000001",
                                        "Display": "Main",
                                        "Index": 2]
    private var moves = [(NSWindow, [String: Any])]()

    private func makeSpaces(restoresWindowsToTheirSpaces: Bool = true) -> SessionRestorationSpaces {
        let spaces = SessionRestorationSpaces { [unowned self] window, value in
            moves.append((window, value))
        }
        spaces.restoresWindowsToTheirSpaces = restoresWindowsToTheirSpaces
        return spaces
    }

    private func makeWindow() -> StubWindow {
        StubWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.titled],
                   backing: .buffered,
                   defer: true)
    }

    // The case this exists for: macOS has no saved state for the window, so AppKit doesn't put it
    // on its Space, and iTerm2 moves it there once its restoration has finished.
    func testWindowMacOSDoesNotRestoreMovesToSavedSpaceAfterRestoring() {
        let spaces = makeSpaces()
        let window = makeWindow()
        spaces.window(window, willBeRestoredToSpace: space, macOSRestoresWindow: false)
        XCTAssertTrue(moves.isEmpty, "Must wait until the window is on screen at its saved frame")

        spaces.windowDidFinishRestoring(window)
        XCTAssertEqual(moves.count, 1)
        XCTAssertTrue(moves.first?.0 === window)
        XCTAssertEqual(moves.first.map { $0.1 as NSDictionary }, space as NSDictionary)
    }

    func testWindowMovesOnlyOnce() {
        let spaces = makeSpaces()
        let window = makeWindow()
        spaces.window(window, willBeRestoredToSpace: space, macOSRestoresWindow: false)
        spaces.windowDidFinishRestoring(window)
        spaces.windowDidFinishRestoring(window)
        XCTAssertEqual(moves.count, 1)
    }

    // AppKit puts the windows it restores on their Spaces itself.
    func testWindowMacOSRestoresIsLeftToMacOS() {
        let spaces = makeSpaces()
        let window = makeWindow()
        spaces.window(window, willBeRestoredToSpace: space, macOSRestoresWindow: true)
        spaces.windowDidFinishRestoring(window)
        XCTAssertTrue(moves.isEmpty)
    }

    // With “Restore windows to same Spaces” off, windows open on the current Space.
    func testNothingMovesWhenWindowsDoNotGoBackToTheirSpaces() {
        let spaces = makeSpaces(restoresWindowsToTheirSpaces: false)
        let window = makeWindow()
        spaces.window(window, willBeRestoredToSpace: space, macOSRestoresWindow: false)
        spaces.windowDidFinishRestoring(window)
        XCTAssertTrue(moves.isEmpty)
    }

    // Moving a window that isn't on screen wouldn't stick: ordering it in later puts it on the
    // current Space.
    func testWindowNotOnScreenIsNotMoved() {
        let spaces = makeSpaces()
        let window = makeWindow()
        window.stubIsVisible = false
        spaces.window(window, willBeRestoredToSpace: space, macOSRestoresWindow: false)
        spaces.windowDidFinishRestoring(window)
        XCTAssertTrue(moves.isEmpty)
    }

    func testWindowWithoutSavedSpaceIsNotMoved() {
        let spaces = makeSpaces()
        spaces.windowDidFinishRestoring(makeWindow())
        spaces.windowDidFinishRestoring(nil)
        XCTAssertTrue(moves.isEmpty)
    }

    // The Space is saved in the window's restorable state the way an arrangement holds it, so the
    // restored arrangement gives it back as a dictionary under the same key.
    func testSpaceRoundTripsThroughRestorableState() throws {
        let encoder = iTermGraphEncoder(key: "", identifier: "", generation: 1)
        let adapter = iTermGraphEncoderAdapter(graphEncoder: encoder)
        adapter.setObject(space, forKey: iTermWindowSpace.arrangementKey)
        let record = try XCTUnwrap(encoder.record)
        let arrangement = try XCTUnwrap(record.propertyListValue as? NSDictionary)
        XCTAssertEqual(arrangement[iTermWindowSpace.arrangementKey] as? NSDictionary,
                       space as NSDictionary)
    }
}
