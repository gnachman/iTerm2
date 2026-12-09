//
//  ConformanceLevelTests.swift
//  ModernTests
//
//  DECSCL (CSI Pl ; Pc " p) sets the conformance level. DECSCL is a VT220 feature, but whether
//  it is accepted depends on the terminal type, not on the current level, as in xterm: after a
//  program lowers the level to VT100, DECSCL can raise it again.
//

import XCTest
@testable import iTerm2SharedARC

final class ConformanceLevelTests: PendingWrapTestCase {
    private var emulationLevel: iTermEmulationLevel {
        var level = iTermEmulationLevel.level100
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            level = mutableState.terminal!.emulationLevel
        })
        return level
    }

    func testDECSCLLowersTheLevel() {
        feed(csi("61\"p"))
        XCTAssertEqual(emulationLevel, iTermEmulationLevel.level100)
    }

    func testDECSCLRaisesTheLevelAfterItWasLoweredToVT100() {
        feed(csi("61\"p"))
        feed(csi("65;1\"p"))
        XCTAssertEqual(emulationLevel, iTermEmulationLevel.level500)
    }

    func testAVT100TerminalTypeIgnoresDECSCL() {
        screen = makeScreen(width: Self.width, height: Self.height, termType: "VT100")
        feed(csi("65;1\"p"))
        XCTAssertEqual(emulationLevel, iTermEmulationLevel.level100)
    }
}
