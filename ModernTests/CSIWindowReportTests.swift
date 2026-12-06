//
//  CSIWindowReportTests.swift
//  iTerm2 ModernTests
//
//  Regression test for issue 13035's secondary observation: `CSI 16 t` (report
//  character cell size) was never answered because the CSI parser had no case for
//  parameter 16, so the sequence was classified as unsupported. `CSI 14 t` and
//  `CSI 18 t` were answered normally. The fix adds the 16 case and a handler that
//  replies `CSI 6 ; height ; width t`.
//
//  Issue 13267: the reply must be in device pixels (points times the backing scale
//  factor), as in xterm, Ghostty, and kitty, because that is the unit iTerm2 uses to
//  turn image pixels into cells. It used to be in points.
//

import XCTest
@testable import iTerm2SharedARC

final class CSIWindowReportTests: XCTestCase {
    private func waitForReport(_ harness: TerminalTestHarness,
                               timeout: TimeInterval = 5) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            harness.sync()
            if let data = harness.delegate.sentReports.first {
                return String(data: data, encoding: .utf8)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        return harness.delegate.sentReports.first.flatMap { String(data: $0, encoding: .utf8) }
    }

    /// `CSI 16 t` must produce a `CSI 6 ; height ; width t` reply. Before the fix
    /// it produced no reply at all.
    func testReportCellSize() {
        let harness = TerminalTestHarness(width: 80, height: 24)
        harness.send(Array("\u{1B}[16t".utf8))
        let reply = waitForReport(harness)

        XCTAssertNotNil(reply, "CSI 16t must be answered (it was silently unsupported before the fix)")
        if let reply {
            let pattern = "^\u{1B}\\[6;[0-9]+;[0-9]+t$"
            XCTAssertNotNil(reply.range(of: pattern, options: .regularExpression),
                            "CSI 16t reply must be ESC[6;<height>;<width>t; got \(reply.debugDescription)")
        }
    }

    private func cellSizeReply(cellSize: NSSize, backingScaleFactor: CGFloat) -> String? {
        let harness = TerminalTestHarness(width: 80, height: 24)
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            let config = VT100MutableScreenConfiguration()
            config.cellSize = cellSize
            config.backingScaleFactor = backingScaleFactor
            config.isDirty = true
            mutableState.setConfig(config)
        })
        harness.send(Array("\u{1B}[16t".utf8))
        return waitForReport(harness)
    }

    /// On a Retina display the reply is in device pixels, not points.
    func testReportCellSizeIsInDevicePixelsOnRetina() {
        XCTAssertEqual(cellSizeReply(cellSize: NSSize(width: 7, height: 14), backingScaleFactor: 2),
                       "\u{1B}[6;28;14t")
    }

    /// Fractional point sizes are scaled before rounding, so a 7.5 x 15.5 point cell is
    /// exactly 15 x 31 pixels at 2x rather than 16 x 32 (rounded points doubled).
    func testReportCellSizeScalesBeforeRounding() {
        XCTAssertEqual(cellSizeReply(cellSize: NSSize(width: 7.5, height: 15.5), backingScaleFactor: 2),
                       "\u{1B}[6;31;15t")
    }

    /// On a non-Retina display pixels and points are the same.
    func testReportCellSizeAtScaleOne() {
        XCTAssertEqual(cellSizeReply(cellSize: NSSize(width: 7, height: 14), backingScaleFactor: 1),
                       "\u{1B}[6;14;7t")
    }

    /// Without a window the scale can be 0. Treat it as 1 rather than reporting 0 x 0.
    func testReportCellSizeWithUnknownScale() {
        XCTAssertEqual(cellSizeReply(cellSize: NSSize(width: 7, height: 14), backingScaleFactor: 0),
                       "\u{1B}[6;14;7t")
    }

    /// `CSI 14 t` (text area size) must still be answered with a
    /// `CSI 4 ; height ; width t` reply, to guard against the 16 case
    /// accidentally disturbing its neighbor.
    func testReportTextAreaSizeStillWorks() {
        let harness = TerminalTestHarness(width: 80, height: 24)
        harness.send(Array("\u{1B}[14t".utf8))
        let reply = waitForReport(harness)

        XCTAssertNotNil(reply, "CSI 14t must be answered")
        if let reply {
            let pattern = "^\u{1B}\\[4;[0-9]+;[0-9]+t$"
            XCTAssertNotNil(reply.range(of: pattern, options: .regularExpression),
                            "CSI 14t reply must be ESC[4;<height>;<width>t; got \(reply.debugDescription)")
        }
    }
}
