//
//  KittyClipAcrossCellSizeTests.swift
//  ModernTests
//
//  How a kitty graphics placement clipped by scrolling inside a scroll region, and its X and Y
//  offsets, are kept when the cell size changes, as kitty 0.51.1 keeps them: the clip is a change
//  to the part of the image the placement shows, in the image's own pixels
//  (scroll_filter_margins_func in kitty/graphics.c), so the same part of the image is shown at
//  any cell size; and the offsets are limited to the new cell size and kept that way
//  (grman_rescale).
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class KittyClipAcrossCellSizeTests: XCTestCase {
    private final class Delegate: NSObject, KittyImageControllerDelegate {
        var cellSize = NSSize(width: 10, height: 17)
        var cursor = VT100GridAbsCoord(x: 0, y: 0)
        func kittyImageControllerReport(message: String) {}
        func kittyImageControllerPlacementsDidChange() {}
        func kittyImageControllerCursorCoord() -> VT100GridAbsCoord {
            return cursor
        }
        func kittyImageControllerMoveCursor(dx: Int, dy: Int) {}
        func kittyImageControllerCellSize() -> NSSize {
            return cellSize
        }
        func kittyImageControllerScreenAbsLine() -> Int64 {
            return 0
        }
    }

    private var delegates = [Delegate]()

    private func makeController() -> (KittyImageController, Delegate) {
        let delegate = Delegate()
        delegates.append(delegate)
        let controller = KittyImageController()
        controller.delegate = delegate
        return (controller, delegate)
    }

    // Puts an opaque image of the given size in pixels at the delegate's cursor, without moving
    // the cursor and without a reply.
    private func put(_ controller: KittyImageController, width: Int, height: Int, extraKeys: String = "") {
        let pixels = Data(repeating: 0xff, count: width * height * 4).base64EncodedString()
        controller.execute(command: KittyImageCommand("a=T,f=32,s=\(width),v=\(height),i=1,C=1,q=2\(extraKeys);" + pixels)!)
    }

    private func setCellSize(_ size: NSSize, _ controller: KittyImageController, _ delegate: Delegate) {
        delegate.cellSize = size
        controller.cellSizeDidChange()
    }

    // A two-row image with no c or r on row 5, in region 5..10, scrolled up one row loses its top
    // row, 17 of its 34 pixels. At a 34-pixel cell height kitty still shows the image's bottom 17
    // pixels, at their own size, on row 5.
    func testClipAtTheRegionTopKeepsThePartOfTheImageAcrossACellSizeChange() {
        let (controller, delegate) = makeController()
        delegate.cursor = VT100GridAbsCoord(x: 0, y: 5)
        put(controller, width: 10, height: 34)
        controller.scroll(regionTop: 5, regionBottom: 10, by: -1, clips: true)
        XCTAssertEqual(controller.draws().first?.destinationFrame, NSRect(x: 0, y: 85, width: 10, height: 17))
        // The source frame is measured from the image's bottom.
        XCTAssertEqual(controller.draws().first?.sourceFrame, NSRect(x: 0, y: 0, width: 10, height: 17))
        setCellSize(NSSize(width: 10, height: 34), controller, delegate)
        let draws = controller.draws()
        XCTAssertEqual(draws.count, 1)
        XCTAssertEqual(draws.first?.destinationFrame, NSRect(x: 0, y: 170, width: 10, height: 17))
        XCTAssertEqual(draws.first?.sourceFrame, NSRect(x: 0, y: 0, width: 10, height: 17))
    }

    // The same at the region's bottom: a two-row image on rows 9-10 of region 5..10 scrolled down
    // one row keeps its top 17 pixels, which kitty still shows after the cell height doubles.
    func testClipAtTheRegionBottomKeepsThePartOfTheImageAcrossACellSizeChange() {
        let (controller, delegate) = makeController()
        delegate.cursor = VT100GridAbsCoord(x: 0, y: 9)
        put(controller, width: 10, height: 34)
        controller.scroll(regionTop: 5, regionBottom: 10, by: 1, clips: true)
        setCellSize(NSSize(width: 10, height: 34), controller, delegate)
        let draws = controller.draws()
        XCTAssertEqual(draws.count, 1)
        XCTAssertEqual(draws.first?.destinationFrame, NSRect(x: 0, y: 340, width: 10, height: 17))
        XCTAssertEqual(draws.first?.sourceFrame, NSRect(x: 0, y: 17, width: 10, height: 17))
    }

    // kitty limits the X and Y offsets to the cell size when it changes and keeps the limited
    // values, so after the font gets smaller and then larger again the image starts at the
    // smaller offsets.
    func testOffsetsLimitedByASmallerCellStayLimited() {
        let (controller, delegate) = makeController()
        delegate.cellSize = NSSize(width: 10, height: 20)
        delegate.cursor = VT100GridAbsCoord(x: 1, y: 1)
        put(controller, width: 4, height: 4, extraKeys: ",X=8,Y=15")
        XCTAssertEqual(controller.draws().first?.destinationFrame.origin, NSPoint(x: 18, y: 35))
        setCellSize(NSSize(width: 5, height: 10), controller, delegate)
        XCTAssertEqual(controller.draws().first?.destinationFrame.origin, NSPoint(x: 9, y: 19))
        setCellSize(NSSize(width: 10, height: 20), controller, delegate)
        XCTAssertEqual(controller.draws().first?.destinationFrame.origin, NSPoint(x: 14, y: 29))
    }
}
