//
//  ColorMapMirrorPauseTests.swift
//  ModernTests
//
//  -[VT100ScreenMutableState mutateColorMap:] changes the mutation queue's
//  color map and then copies the change to the main thread's color map in a
//  side effect. That side effect must not pause token execution: programs that
//  change colors often (tmux switching cursor colors between panes, for
//  example) were very slow while every change stopped the parser until the
//  main thread caught up. Issue 13305.
//

import XCTest
@testable import iTerm2SharedARC

private final class ColorChangeSpy: SpyingScreenDelegate {
    var onColorChange: ((iTermColorMapKey) -> Void)?

    override func immutableColorMap(_ colorMap: (any iTermColorMapReading)!,
                                    didChangeColorForKey theKey: iTermColorMapKey,
                                    from before: NSColor!,
                                    to after: NSColor!) {
        onColorChange?(theKey)
    }
}

final class ColorMapMirrorPauseTests: XCTestCase {
    // OSC 104 resets a color above 15 on the mutation queue alone, through
    // mutateColorMap:. Its copy to the main thread must run in a side effect
    // that doesn't pause token execution.
    func testResettingAnIndexedColorDoesNotPauseTokenExecution() {
        let spy = ColorChangeSpy()
        let harness = TerminalTestHarness(delegate: spy)
        let key = kColorMap8bitBase + 100
        // Make the color differ from its default so the reset changes it.
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.setColor(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), forKey: key)
        })

        let mutableState: VT100ScreenMutableState = harness.screen.mutableState
        var pausedAtChange = [Bool]()
        spy.onColorChange = { changedKey in
            if changedKey == key {
                pausedAtChange.append(mutableState.performingPausedSideEffect)
            }
        }

        harness.send(Array("\u{1b}]104;100\u{07}".utf8))
        harness.sync()

        XCTAssertEqual(pausedAtChange, [false],
                       "The reset should reach the main thread once, in a side effect that doesn't pause token execution")
    }
}
