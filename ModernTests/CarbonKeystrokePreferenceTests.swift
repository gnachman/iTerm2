//
//  CarbonKeystrokePreferenceTests.swift
//  iTerm2 ModernTests
//
//  The character -> keystroke reverse map must keep the simplest keystroke that
//  produces a character. A layout can produce the same character from several keys
//  (e.g. "/" from the slash key unmodified and from some other key with Shift); the
//  map must not let a later, more-modified key replace the unmodified one.
//

import XCTest
import Carbon.HIToolbox
@testable import iTerm2SharedARC

final class CarbonKeystrokePreferenceTests: XCTestCase {
    private let shift = UInt32(shiftKey)
    private let option = UInt32(optionKey)

    func testUnmodifiedKeyBeatsShiftedKeyWithDifferentKeyCode() {
        // The reported bug: "/" was mapped to Shift + key code 77 instead of the
        // plain slash key, so phone-typed "/" reached Claude Code as a Shift combo.
        XCTAssertFalse(carbonKeystrokeIsPreferred(keyCode: 77, modifiers: shift,
                                                  over: UInt16(kVK_ANSI_Slash), modifiers: 0))
        XCTAssertTrue(carbonKeystrokeIsPreferred(keyCode: UInt16(kVK_ANSI_Slash), modifiers: 0,
                                                 over: 77, modifiers: shift))
    }

    func testFewerModifiersWinOnSameKeyCode() {
        XCTAssertFalse(carbonKeystrokeIsPreferred(keyCode: UInt16(kVK_ANSI_A), modifiers: shift | option,
                                                  over: UInt16(kVK_ANSI_A), modifiers: option))
    }

    func testEqualRankKeepsExisting() {
        XCTAssertFalse(carbonKeystrokeIsPreferred(keyCode: UInt16(kVK_ANSI_B), modifiers: 0,
                                                  over: UInt16(kVK_ANSI_A), modifiers: 0))
    }

    func testNonKeypadBeatsKeypadEvenWithMoreModifiers() {
        // "*" is keypad-multiply unmodified and Shift+8 on the main keyboard; the
        // main-keyboard key is the one a typist means.
        XCTAssertTrue(carbonKeystrokeIsPreferred(keyCode: UInt16(kVK_ANSI_8), modifiers: shift,
                                                 over: UInt16(kVK_ANSI_KeypadMultiply), modifiers: 0))
        XCTAssertFalse(carbonKeystrokeIsPreferred(keyCode: UInt16(kVK_ANSI_KeypadDivide), modifiers: 0,
                                                  over: UInt16(kVK_ANSI_Slash), modifiers: 0))
    }
}
