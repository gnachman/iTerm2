//
//  iTermApplicationFunctionKeyStateTests.swift
//  ModernTests
//
//  iTermApplication tracks whether the fn key is held, using the flags-changed events whose key
//  code is the fn key, and reports it through it_functionPressed. The fn flag is bit 23 of the
//  modifier flags. On Intel, BOOL is a signed char, so storing the masked flags into a BOOL
//  without comparing them with zero keeps only the low byte, and the key always reads as up.
//  This test passes on both architectures when the comparison is present.
//

import XCTest
import Carbon.HIToolbox
@testable import iTerm2SharedARC

final class iTermApplicationFunctionKeyStateTests: XCTestCase {
    private func flagsChangedEventForFunctionKey(down: Bool) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged,
                                              location: .zero,
                                              modifierFlags: down ? [.function] : [],
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: "",
                                              charactersIgnoringModifiers: "",
                                              isARepeat: false,
                                              keyCode: UInt16(kVK_Function)))
    }

    func testFunctionKeyStateFollowsFlagsChangedEvents() throws {
        let app = try XCTUnwrap(NSApp as? iTermApplication)
        // Leave the key up however the test ends, so later tests see no fn key held.
        defer {
            if let up = try? flagsChangedEventForFunctionKey(down: false) {
                app.sendEvent(up)
            }
        }

        app.sendEvent(try flagsChangedEventForFunctionKey(down: true))
        XCTAssertTrue(app.it_functionPressed(), "pressing fn must be remembered")

        app.sendEvent(try flagsChangedEventForFunctionKey(down: false))
        XCTAssertFalse(app.it_functionPressed(), "releasing fn must be remembered")
    }
}
