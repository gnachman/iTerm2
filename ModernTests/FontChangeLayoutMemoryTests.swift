//
//  FontChangeLayoutMemoryTests.swift
//  ModernTests
//
//  FontChangeLayoutMemory remembers a tab's layout for each combination of its panes' fonts, so a
//  font round trip restores the window exactly, but only while nothing else has changed the layout.
//

import XCTest
@testable import iTerm2SharedARC

final class FontChangeLayoutMemoryTests: XCTestCase {
    private func layout(_ width: CGFloat, _ height: CGFloat, panes: [CGFloat] = [100, 100]) -> FontChangeLayout {
        var x: CGFloat = 0
        var frames = [NSRect(x: 0, y: 0, width: width, height: height)]
        for paneWidth in panes {
            frames.append(NSRect(x: x, y: 0, width: paneWidth, height: height))
            x += paneWidth + 1
        }
        return FontChangeLayout(windowSize: NSSize(width: width, height: height + 30), viewFrames: frames)
    }

    func testRoundTripRestoresTheOriginalLayout() {
        let memory = FontChangeLayoutMemory()
        let original = layout(900, 650)
        let grown = layout(980, 700, panes: [180, 100])

        memory.willChangeFont(signature: "small", layout: original)
        XCTAssertNil(memory.layout(signature: "big"))
        memory.didFit(layout: grown)

        memory.willChangeFont(signature: "big", layout: grown)
        XCTAssertEqual(memory.layout(signature: "small"), original)
    }

    func testRepeatedRoundTripsKeepRestoringTheSameLayouts() {
        let memory = FontChangeLayoutMemory()
        let original = layout(900, 650)
        let grown = layout(980, 700, panes: [180, 100])

        memory.willChangeFont(signature: "small", layout: original)
        memory.didFit(layout: grown)
        for _ in 0..<5 {
            memory.willChangeFont(signature: "big", layout: grown)
            XCTAssertEqual(memory.layout(signature: "small"), original)
            memory.didFit(layout: original)

            memory.willChangeFont(signature: "small", layout: original)
            XCTAssertEqual(memory.layout(signature: "big"), grown)
            memory.didFit(layout: grown)
        }
    }

    // Resizing the window between font changes makes the new size the one to keep.
    func testAnotherLayoutChangeForgetsRememberedLayouts() {
        let memory = FontChangeLayoutMemory()
        let original = layout(900, 650)
        let grown = layout(980, 700, panes: [180, 100])
        let resizedByUser = layout(1000, 700, panes: [180, 120])

        memory.willChangeFont(signature: "small", layout: original)
        memory.didFit(layout: grown)

        memory.willChangeFont(signature: "big", layout: resizedByUser)
        XCTAssertNil(memory.layout(signature: "small"))
        XCTAssertEqual(memory.layout(signature: "big"), resizedByUser)
    }

    // A profile switch can relay out the panes inside the window (adding or removing a status
    // bar) without resizing it. That doesn't count as the user changing the layout.
    func testRelayoutWithoutResizingTheWindowKeepsRememberedLayouts() {
        let memory = FontChangeLayoutMemory()
        let original = layout(900, 650)
        let grown = layout(980, 700, panes: [180, 100])
        let relaidOut = FontChangeLayout(windowSize: grown.windowSize,
                                         viewFrames: [NSRect(x: 0, y: 0, width: 980, height: 680)])

        memory.willChangeFont(signature: "small", layout: original)
        memory.didFit(layout: grown)

        memory.willChangeFont(signature: "big", layout: relaidOut)
        XCTAssertEqual(memory.layout(signature: "small"), original)
    }

    // Coming back to fonts the tab has had replaces the old memory with the layout now, so a
    // divider moved since is where the next round trip comes back to.
    func testNewerLayoutForTheSameFontsReplacesTheOlderOne() {
        let memory = FontChangeLayoutMemory()
        let original = layout(900, 650)
        let grown = layout(980, 700, panes: [180, 100])
        let dividerMoved = layout(900, 650, panes: [120, 80])

        memory.willChangeFont(signature: "small", layout: original)
        memory.didFit(layout: grown)
        memory.willChangeFont(signature: "big", layout: grown)
        memory.didFit(layout: original)

        memory.willChangeFont(signature: "small", layout: dividerMoved)
        memory.didFit(layout: grown)
        memory.willChangeFont(signature: "big", layout: grown)
        XCTAssertEqual(memory.layout(signature: "small"), dividerMoved)
    }

    func testResetForgetsEverything() {
        let memory = FontChangeLayoutMemory()
        memory.willChangeFont(signature: "small", layout: layout(900, 650))
        memory.didFit(layout: layout(980, 700))
        memory.reset()
        XCTAssertTrue(memory.isEmpty)
        XCTAssertNil(memory.layout(signature: "small"))
    }

    // Fitting without a remembered layout to compare against doesn't start a memory by itself.
    func testDidFitWithoutMemoriesRemembersNothing() {
        let memory = FontChangeLayoutMemory()
        memory.didFit(layout: layout(900, 650))
        XCTAssertTrue(memory.isEmpty)
        memory.willChangeFont(signature: "small", layout: layout(910, 650))
        XCTAssertEqual(memory.layout(signature: "small"), layout(910, 650))
    }

    func testTooManyFontsStartsOver() {
        let memory = FontChangeLayoutMemory()
        let fixed = layout(900, 650)
        for i in 0..<FontChangeLayoutMemory.capacity {
            memory.willChangeFont(signature: "font\(i)", layout: fixed)
            memory.didFit(layout: fixed)
        }
        XCTAssertNotNil(memory.layout(signature: "font0"))
        memory.willChangeFont(signature: "one more", layout: fixed)
        XCTAssertNil(memory.layout(signature: "font0"))
        XCTAssertEqual(memory.layout(signature: "one more"), fixed)
    }
}
