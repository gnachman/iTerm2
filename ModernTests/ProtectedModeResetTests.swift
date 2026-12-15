//
//  ProtectedModeResetTests.swift
//  ModernTests
//
//  SPA (ESC V) puts the screen in ISO protected mode, where erasing spares protected characters
//  and fills the cells it erases with spaces. EPA (ESC W) stops protecting new characters but
//  keeps the screen in ISO mode, as xterm does. A soft reset (DECSTR) or a full reset (RIS) ends
//  ISO mode, so that later erasing clears cells again.
//

import XCTest
@testable import iTerm2SharedARC

final class ProtectedModeResetTests: PendingWrapTestCase {
    /// Protects "c" with SPA and EPA, as esctest's test_ED_respectsISOProtection does.
    private func protectWithSPAAndEPA() {
        feed(csi("1;1H") + "ab" + esc("V") + "c" + esc("W"))
    }

    func testAfterEPAErasingStillSparesProtectedCharacters() {
        protectWithSPAAndEPA()
        feed(csi("1;1H") + csi("K"))
        XCTAssertEqual(rows[0], "  c       ")
    }

    func testDECSTREndsISOModeSoErasingClearsCells() {
        protectWithSPAAndEPA()
        feed(csi("!p") + csi("2;1H") + "abcdefghij" + csi("2;5H") + csi("K"))
        XCTAssertEqual(rows[1], "abcd......")
    }

    func testRISEndsISOModeSoErasingClearsCells() {
        protectWithSPAAndEPA()
        feed(esc("c") + csi("2;1H") + "abcdefghij" + csi("2;5H") + csi("K"))
        XCTAssertEqual(rows[1], "abcd......")
    }

    func testDECSTREndsISOModeSoEraseInDisplayClearsCells() {
        protectWithSPAAndEPA()
        feed(csi("!p") + csi("2J") + csi("3;1H") + "abc" + csi("3;1H") + csi("J"))
        XCTAssertEqual(rows[0], "..........")
        XCTAssertEqual(rows[2], "..........")
    }
}
