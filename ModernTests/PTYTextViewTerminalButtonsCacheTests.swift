//
//  PTYTextViewTerminalButtonsCacheTests.swift
//  ModernTests
//
//  -terminalButtons walks the mark tree. A draw used to call it five or six times per frame, so
//  inside -performBlockWithFlickerFixerGrid: (the scope of both renderers' frame setup) it is
//  computed once and reused. Outside that scope every call computes afresh.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYTextViewTerminalButtonsCacheTests: MetalPerFrameStateTestCase {
    // Every call during a draw returns the list computed by the first.
    func testCallsDuringADrawShareOneList() {
        let screen = screen(withTextAtCursor: "x")
        let view = makeView(screen)
        var first: NSArray?
        var second: NSArray?
        view.textView.performBlock(flickerFixerGrid: {
            first = view.textView.terminalButtons as NSArray
            second = view.textView.terminalButtons as NSArray
        })
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second)
    }

    // A call after the draw does not get the draw's list, so mouse handling sees fresh buttons.
    func testCallsOutsideADrawComputeAfresh() {
        let screen = screen(withTextAtCursor: "x")
        let view = makeView(screen)
        var duringDraw: NSArray?
        view.textView.performBlock(flickerFixerGrid: {
            duringDraw = view.textView.terminalButtons as NSArray
        })
        let afterDraw = view.textView.terminalButtons as NSArray
        let again = view.textView.terminalButtons as NSArray
        XCTAssertFalse(afterDraw === duringDraw)
        XCTAssertFalse(afterDraw === again)
    }
}
