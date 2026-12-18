//
//  ProgressBarFadeTests.swift
//  ModernTests
//
//  A flat tab progress bar fades out below its solid band so it reads as part of the tab it sits in,
//  not the one on the other side of the border. The band must be at the visual top, which depends on
//  how AppKit flips the layers of a non-flipped bar inside the flipped tab bar.
//

import XCTest
@testable import iTerm2SharedARC

final class ProgressBarFadeTests: XCTestCase {
    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    private var window: NSWindow!
    private var bar: iTermProgressBarView!

    override func setUp() {
        super.setUp()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                          styleMask: [.borderless],
                          backing: .buffered,
                          defer: false)
        window.isReleasedWhenClosed = false
        let parent = FlippedView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        parent.wantsLayer = true
        window.contentView = parent
        bar = iTermProgressBarView(frame: NSRect(x: 0, y: 0, width: 200, height: 8))
        bar.heightValue = 8
        parent.addSubview(bar)
        bar.state = .indeterminate
    }

    override func tearDown() {
        window.close()
        window = nil
        bar = nil
        super.tearDown()
    }

    private var contentLayer: CALayer? {
        bar.layer?.sublayers?.first
    }

    private func layOut() {
        bar.layer?.layoutIfNeeded()
    }

    func testFadeMasksContentWithOpaqueEndAtVisualTop() throws {
        bar.fadeLength = 6
        layOut()
        let content = try XCTUnwrap(contentLayer)
        XCTAssertEqual(content.frame, bar.layer?.bounds)
        let mask = try XCTUnwrap(content.mask as? CAGradientLayer)
        // AppKit flips both the tab bar's layer and the bar's, so the flips cancel and unit-space y=1
        // is the top of the bar on screen.
        XCTAssertFalse(content.contentsAreFlipped())
        XCTAssertEqual(mask.startPoint.y, 1)
        XCTAssertEqual(mask.endPoint.y, 0)
        let alphas = (mask.colors as? [CGColor] ?? []).map { $0.alpha }
        XCTAssertEqual(alphas.first, 1)
        XCTAssertEqual(alphas.last, 0)
        // The 2pt band is opaque; the fade starts where it ends.
        XCTAssertEqual(mask.locations?[1].doubleValue ?? -1, 2.0 / 8.0, accuracy: 0.0001)
    }

    func testFadedBarHasNoBackground() {
        bar.darkMode = true
        bar.fadeLength = 6
        XCTAssertEqual(bar.layer?.backgroundColor?.alpha, 0)
    }

    func testNoFadeMeansNoMaskAndOriginalBackground() throws {
        bar.darkMode = true
        bar.fadeLength = 6
        layOut()
        bar.fadeLength = 0
        layOut()
        XCTAssertNil(try XCTUnwrap(contentLayer).mask)
        XCTAssertEqual(bar.layer?.backgroundColor?.alpha, 1)
    }
}
