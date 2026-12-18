//
//  KittyGeometryTests.swift
//  ModernTests
//
//  Where kitty graphics placements go and how big they are, as kitty 0.51.1 does it: the cells a
//  placement covers (kitty's effective rows and columns) come from the image's real pixel size,
//  its clipped source rectangle, its c and r keys and its X and Y offsets clamped to the cell;
//  the cursor moves past those cells, wrapping at the right edge and scrolling at the bottom; a
//  relative placement uses its own pixel offsets; placements with equal z are drawn in the order
//  their images were transmitted; images with z >= 0 are drawn over the text; and both renderers
//  put an image's left edge on its cell's left edge. Unless a test says otherwise the screen is
//  196x44 cells of 14x34 pixels, as in the QA runs these expectations come from, and positions
//  are 1-based (row, column) as CSI 6 n reports them.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class KittyGeometryTests: XCTestCase {
    // Records the replies the terminal sends to the program.
    private final class ReportingSession: FakeSession {
        var reports = [String]()
        override func screenSendReport(_ data: Data) {
            reports.append(String(decoding: data, as: UTF8.self))
        }
    }

    private var session = ReportingSession()

    override func setUp() {
        super.setUp()
        session = ReportingSession()
    }

    private static let cellSize = NSSize(width: 14, height: 34)

    private func makeScreen(width: Int32 = 196, height: Int32 = 44,
                            saveToScrollbackInAlternateScreen: Bool = false) -> VT100Screen {
        let config = VT100MutableScreenConfiguration()
        config.saveToScrollbackInAlternateScreen = saveToScrollbackInAlternateScreen
        config.sessionGuid = "KittyGeometryTests"
        config.cellSize = Self.cellSize
        config.backingScaleFactor = 1
        config.maxScrollbackLines = 1000
        config.unicodeVersion = 9
        config.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.setConfig(config)
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(width, height: height, mutableState: mutableState)
        })
        return screen
    }

    private func feed(_ screen: VT100Screen, _ string: String) {
        screen.inject(Data(string.utf8))
        screen.waitForQueuedTokensForTesting()
        screen.performBlock(joinedThreads: { _, _, _ in })
        screen.waitForQueuedTokensForTesting()
    }

    private func kitty(_ keys: String, payload: String = "") -> String {
        return "\u{1b}_G\(keys);\(payload)\u{1b}\\"
    }

    private func goto(_ row: Int, _ column: Int) -> String {
        return "\u{1b}[\(row);\(column)H"
    }

    private struct Position: Equatable, CustomStringConvertible {
        var row: Int
        var column: Int
        var description: String {
            return "(\(row),\(column))"
        }
    }

    private func at(_ row: Int, _ column: Int) -> Position {
        return Position(row: row, column: column)
    }

    // The cursor as CSI 6 n would report it.
    private func cursor(_ screen: VT100Screen) -> Position {
        var result = Position(row: 0, column: 0)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let cursor = mutableState.currentGrid.cursor
            result = Position(row: Int(cursor.y) + 1, column: Int(cursor.x) + 1)
        })
        return result
    }

    private func linesScrolledOff(_ screen: VT100Screen) -> Int64 {
        var result = Int64(-1)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = Int64(mutableState.numberOfScrollbackLines) + mutableState.cumulativeScrollbackOverflow
        })
        return result
    }

    // Moves the cursor to (row, column), sends the command and returns where the cursor ends up.
    private func cursorAfter(_ screen: VT100Screen, from row: Int, _ column: Int, _ keys: String,
                             payload: String = "") -> Position {
        feed(screen, goto(row, column) + kitty(keys, payload: payload))
        return cursor(screen)
    }

    // A non-virtual placement as drawn: the image, the 1-based screen rows it covers (rows above
    // the screen are zero or negative), and its frame in pixels relative to the screen's top left.
    private struct Drawn: Equatable, CustomStringConvertible {
        var imageID: UInt32
        var firstRow: Int64
        var lastRow: Int64
        var frame: NSRect

        var description: String {
            return "image \(imageID) rows \(firstRow)-\(lastRow) frame \(frame)"
        }
    }

    private func drawn(_ screen: VT100Screen) -> [Drawn] {
        var result = [Drawn]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let top = Int64(mutableState.numberOfScrollbackLines) + mutableState.cumulativeScrollbackOverflow
            let cell = Self.cellSize
            for draw in mutableState.kittyImageDraws where !draw.virtual {
                var frame = draw.destinationFrame
                frame.origin.y -= CGFloat(top) * cell.height
                result.append(Drawn(imageID: draw.imageID,
                                    firstRow: Int64(floor(frame.minY / cell.height)) + 1,
                                    lastRow: Int64(ceil(frame.maxY / cell.height)) - 1 + 1,
                                    frame: frame))
            }
        })
        return result
    }

    private func frames(_ screen: VT100Screen, imageID: UInt32) -> [NSRect] {
        return drawn(screen).filter { $0.imageID == imageID }.map(\.frame)
    }

    // A PNG of the given size in pixels, base64 encoded.
    private static func png(width: Int, height: Int) -> String {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                   pixelsWide: width,
                                   pixelsHigh: height,
                                   bitsPerSample: 8,
                                   samplesPerPixel: 4,
                                   hasAlpha: true,
                                   isPlanar: false,
                                   colorSpaceName: .deviceRGB,
                                   bytesPerRow: width * 4,
                                   bitsPerPixel: 32)!
        let bytes = rep.bitmapData!
        for i in 0..<(width * height) {
            bytes[i * 4] = 0xff
            bytes[i * 4 + 1] = 0
            bytes[i * 4 + 2] = 0
            bytes[i * 4 + 3] = 0xff
        }
        return rep.representation(using: .png, properties: [:])!.base64EncodedString()
    }

    // Raw RGBA pixels, base64 encoded.
    private static func rgba(width: Int, height: Int) -> String {
        return Data(repeating: 0xff, count: width * height * 4).base64EncodedString()
    }

    // MARK: - Cursor after a put

    // kitty moves the cursor right by the columns the image covers and down by its rows less one.
    // A column past the last one wraps to the first column of the next row, including when the
    // image ends exactly at the right edge.
    func testCursorMovesPastTheCellsCoveredAndWrapsAtTheRightEdge() {
        let screen = makeScreen()
        feed(screen, kitty("a=t,i=1301,f=100,q=2", payload: Self.png(width: 14 * 3, height: 34 * 2)))
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=p,i=1301,q=2"), at(2, 4))
        XCTAssertEqual(cursorAfter(screen, from: 5, 10, "a=p,i=1301,q=2"), at(6, 13))
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=p,i=1301,c=4,r=3,q=2"), at(3, 5))
        XCTAssertEqual(cursorAfter(screen, from: 5, 10, "a=p,i=1301,C=1,q=2"), at(5, 10))
        XCTAssertEqual(cursorAfter(screen, from: 3, 195, "a=p,i=1301,q=2"), at(5, 1))
        XCTAssertEqual(cursorAfter(screen, from: 3, 194, "a=p,i=1301,q=2"), at(5, 1))
        XCTAssertEqual(cursorAfter(screen, from: 3, 192, "a=p,i=1301,q=2"), at(4, 195))
        XCTAssertEqual(cursorAfter(screen, from: 7, 1, "a=p,i=1301,c=3,r=1,q=2"), at(7, 4))
    }

    // A put on the last row scrolls the screen by the rows that do not fit, and the image just
    // placed moves up with the text, so it ends on the last row. One row higher there is room
    // and nothing scrolls.
    func testPutOnTheLastRowScrollsAndTheImageEndsOnTheLastRow() {
        let screen = makeScreen()
        feed(screen, kitty("a=t,i=1301,f=100,q=2", payload: Self.png(width: 14 * 3, height: 34 * 2)))
        XCTAssertEqual(cursorAfter(screen, from: 44, 1, "a=p,i=1301,q=2"), at(44, 4))
        XCTAssertEqual(linesScrolledOff(screen), 1)
        XCTAssertEqual(drawn(screen).map { $0.firstRow...$0.lastRow }, [43...44])

        let other = makeScreen()
        feed(other, kitty("a=t,i=1301,f=100,q=2", payload: Self.png(width: 14 * 3, height: 34 * 2)))
        XCTAssertEqual(cursorAfter(other, from: 43, 1, "a=p,i=1301,q=2"), at(44, 4))
        XCTAssertEqual(linesScrolledOff(other), 0)
    }

    // An image taller than the screen scrolls the screen until its bottom row is the last row.
    func testImageTallerThanTheScreenEndsWithItsBottomRowOnTheLastRow() {
        let screen = makeScreen()
        feed(screen, kitty("a=t,i=1301,f=100,q=2", payload: Self.png(width: 14 * 3, height: 34 * 2)))
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=p,i=1301,c=3,r=49,q=2"), at(44, 4))
        XCTAssertEqual(drawn(screen).map { $0.firstRow...$0.lastRow }, [-4...44])
    }

    // In an alternate screen that keeps no scrollback kitty scrolls at most one screenful of lines
    // and then moves the images alone for the rest of the rows, so an image taller than that
    // still ends with its last row on the last screen row. A 100-row image put at row 1 of the
    // 44-row screen needs 56 rows of scrolling: 44 by line feeds and 12 by moving the image.
    func testImageTallerThanTheAlternateScreenMovesTheRestOfTheWay() {
        let screen = makeScreen()
        feed(screen, "\u{1b}[?1049h")
        let png = Self.png(width: 14 * 3, height: 34 * 2)
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=T,i=1311,f=100,c=3,r=100,q=2", payload: png), at(44, 4))
        XCTAssertEqual(drawn(screen).map { $0.firstRow...$0.lastRow }, [1...44])
    }

    // On the main screen kitty scrolls at most one screenful plus as many lines as the scrollback
    // holds (here 1000) and then moves the images alone. A 1100-row image put at row 1 of the
    // 44-row screen needs 1056 rows of scrolling: 1044 by line feeds and 12 by moving the image,
    // so its last row is on the last screen row.
    func testImageTallerThanTheScreenAndScrollbackMovesTheRestOfTheWay() {
        let screen = makeScreen()
        let png = Self.png(width: 14 * 3, height: 34 * 2)
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=T,i=1312,f=100,c=3,r=1100,q=2", payload: png), at(44, 4))
        XCTAssertEqual(drawn(screen).map(\.lastRow), [44])
    }

    // With left and right margins set, scrolling moves only the text between them, so no
    // placement moves with a line feed, and the rows that move only the images after a tall put
    // must not move them either. In the alternate screen a 100-row image put at row 1 needs 56
    // such rows; image 1321 at row 5 stays there.
    func testImageOnlyRowsMoveNothingWithLeftAndRightMargins() {
        let screen = makeScreen()
        feed(screen, "\u{1b}[?1049h\u{1b}[?69h\u{1b}[10;20s")
        let png = Self.png(width: 14 * 2, height: 34)
        feed(screen, goto(5, 1) + kitty("a=T,i=1321,f=100,C=1,q=2", payload: png))
        feed(screen, goto(1, 1) + kitty("a=T,i=1322,f=100,c=3,r=100,q=2", payload: png))
        XCTAssertEqual(drawn(screen).filter { $0.imageID == 1321 }.map { $0.firstRow...$0.lastRow }, [5...5])
    }

    // A guard for the invariant that the alternate screen keeps no scrollback for kitty's moves
    // exactly when it keeps none for line feeds: with the alternate screen saving lines to the
    // scrollback, a 100-row image put at row 1 of the alternate screen pushes lines into the
    // scrollback and the image ends on the last row with its top above the screen.
    func testAlternateScreenSavingToScrollbackScrollsLikeTheMainScreen() {
        let screen = makeScreen(saveToScrollbackInAlternateScreen: true)
        feed(screen, "\u{1b}[?1049h")
        let png = Self.png(width: 14 * 3, height: 34 * 2)
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=T,i=1323,f=100,c=3,r=100,q=2", payload: png), at(44, 4))
        XCTAssertEqual(drawn(screen).map { $0.firstRow...$0.lastRow }, [-55...44])
    }

    // A guard for the invariant that the rows a tall put moves only the images: with lines going
    // to the scrollback, the placements ending on the screen move up into it and those in the
    // scrollback stay; without, the screen scrolls as a whole, so a placement pushed wholly above
    // its top is removed. Cells are 10x20 pixels, the screen's top is line 40 and it is 44 rows
    // high.
    func testMovingOnlyTheImagesShiftsOrScrolls() {
        for linesGoToScrollback in [true, false] {
            let (controller, delegate) = makeController()
            transmit(controller, 1)
            for (placement, line) in [(1, 10), (2, 41), (3, 50)] {
                delegate.cursor = VT100GridAbsCoord(x: 0, y: Int64(line))
                run(controller, "a=p,i=1,p=\(placement),c=1,r=1,C=1,q=2")
            }
            controller.moveImagesOnly(linesGoToScrollback: linesGoToScrollback, screenTop: 40, height: 44, amount: 3)
            let lines = controller.draws().map { [Int($0.placementID), Int($0.destinationFrame.minY / 20)] }
            if linesGoToScrollback {
                XCTAssertEqual(lines, [[1, 10], [2, 38], [3, 47]])
            } else {
                XCTAssertEqual(lines, [[1, 10], [3, 47]])
            }
        }
    }

    // kitty's cursor is clamped to the screen, not to the scroll region, unless the cursor was
    // inside the region before the wrap and origin mode is on. So a one-row image that wraps at
    // the region's bottom scrolls the region by one line and leaves the cursor one row below the
    // region, and with origin mode on it stays on the region's last row.
    func testWrapAtTheBottomOfAScrollRegionFollowsKittysClamp() {
        let screen = makeScreen()
        feed(screen, kitty("a=t,i=1301,f=100,q=2", payload: Self.png(width: 14 * 3, height: 34)))
        feed(screen, "\u{1b}[1;8r")
        XCTAssertEqual(cursorAfter(screen, from: 8, 195, "a=p,i=1301,q=2"), at(9, 1))

        let decom = makeScreen()
        feed(decom, kitty("a=t,i=1301,f=100,q=2", payload: Self.png(width: 14 * 3, height: 34)))
        feed(decom, "\u{1b}[1;8r\u{1b}[?6h")
        XCTAssertEqual(cursorAfter(decom, from: 8, 195, "a=p,i=1301,q=2"), at(8, 1))
    }

    // kitty has no left and right margins, so the cursor wraps at the screen's right edge even
    // when they are set.
    func testCursorWrapsAtTheScreenEdgeWithLeftAndRightMarginsSet() {
        let screen = makeScreen()
        feed(screen, kitty("a=t,i=1301,f=100,q=2", payload: Self.png(width: 14 * 3, height: 34 * 2)))
        feed(screen, "\u{1b}[?69h\u{1b}[10;20s")
        XCTAssertEqual(cursorAfter(screen, from: 3, 195, "a=p,i=1301,q=2"), at(5, 1))
    }

    // After a full line of text the cursor waits past the last column. kitty puts the image there
    // and the cursor wraps to the first column, below the image's rows.
    func testPutWithAPendingWrapWrapsTheCursor() {
        let screen = makeScreen()
        feed(screen, kitty("a=t,i=1301,f=100,q=2", payload: Self.png(width: 14 * 3, height: 34 * 2)))
        feed(screen, goto(1, 1) + String(repeating: "x", count: 196))
        feed(screen, kitty("a=p,i=1301,q=2"))
        XCTAssertEqual(cursor(screen), at(3, 1))
    }

    // The alternate screen moves the cursor the same way.
    func testCursorAfterAPutInTheAlternateScreen() {
        let screen = makeScreen()
        feed(screen, "\u{1b}[?1049h")
        feed(screen, kitty("a=t,i=1301,f=100,q=2", payload: Self.png(width: 14 * 3, height: 34 * 2)))
        XCTAssertEqual(cursorAfter(screen, from: 44, 1, "a=p,i=1301,q=2"), at(44, 4))
        XCTAssertEqual(cursorAfter(screen, from: 3, 195, "a=p,i=1301,q=2"), at(5, 1))
    }

    // MARK: - Size from the image

    // With only r or only c, the other dimension comes from the PNG's real size and aspect ratio.
    func testOnlyRowsOrOnlyColumnsOfAPNGUseItsAspectRatio() {
        let screen = makeScreen()
        let png = Self.png(width: 14 * 3, height: 34 * 4)
        XCTAssertEqual(cursorAfter(screen, from: 1, 10, "a=T,i=1402,f=100,r=8,q=2", payload: png), at(8, 16))
        XCTAssertEqual(frames(screen, imageID: 1402), [NSRect(x: 9 * 14, y: 0, width: 84, height: 272)])
        XCTAssertEqual(cursorAfter(screen, from: 1, 20, "a=T,i=1403,f=100,c=6,q=2", payload: png), at(8, 26))
        XCTAssertEqual(frames(screen, imageID: 1403), [NSRect(x: 19 * 14, y: 0, width: 84, height: 272)])
        XCTAssertEqual(cursorAfter(screen, from: 1, 30, "a=T,i=1404,f=100,r=2,q=2", payload: png), at(2, 32))
        XCTAssertEqual(frames(screen, imageID: 1404), [NSRect(x: 29 * 14, y: 0, width: 21, height: 68)])
    }

    // For a PNG the image's own size is used and s and v are ignored.
    func testPNGIgnoresSAndV() {
        let screen = makeScreen()
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=T,i=1501,f=100,s=140,v=102,q=2",
                                   payload: Self.png(width: 1, height: 1)), at(1, 2))
        XCTAssertEqual(frames(screen, imageID: 1501), [NSRect(x: 0, y: 0, width: 1, height: 1)])
        XCTAssertEqual(cursorAfter(screen, from: 3, 1, "a=T,i=1502,f=100,s=1,v=1,q=2",
                                   payload: Self.png(width: 42, height: 68)), at(4, 4))
        XCTAssertEqual(frames(screen, imageID: 1502), [NSRect(x: 0, y: 68, width: 42, height: 68)])
    }

    // kitty drops a command with a number too large for 32 bits: no reply, nothing stored, and
    // the cursor stays.
    func testWidthTooLargeForThirtyTwoBitsDropsTheCommand() {
        let screen = makeScreen()
        session.reports = []
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=T,i=1503,f=100,s=18446744073709551615,v=1",
                                   payload: Self.png(width: 1, height: 1)), at(1, 1))
        XCTAssertEqual(session.reports, [])
        XCTAssertEqual(drawn(screen), [])
    }

    // MARK: - Source rectangle

    private func transmitCropImage(_ screen: VT100Screen) {
        feed(screen, kitty("a=t,i=1601,f=32,s=84,v=136,q=2", payload: Self.rgba(width: 84, height: 136)))
    }

    // The source rectangle is clipped to the 84x136 image and sizes the placement when c and r
    // are absent; with only c the aspect ratio is the crop's.
    func testSourceRectangleIsClippedAndSizesThePlacement() {
        let screen = makeScreen()
        transmitCropImage(screen)
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=p,i=1601,x=14,y=34,w=28,h=34,p=1,q=2"), at(1, 3))
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=p,i=1601,x=56,w=1400,p=2,q=2"), at(4, 3))
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=p,i=1601,y=102,h=3400,p=3,q=2"), at(1, 7))
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=p,i=1601,x=0,y=0,w=28,h=34,c=4,p=4,q=2"), at(2, 5))
        XCTAssertEqual(frames(screen, imageID: 1601).map(\.size),
                       [NSSize(width: 28, height: 34),
                        NSSize(width: 28, height: 136),
                        NSSize(width: 84, height: 34),
                        NSSize(width: 56, height: 68)])
    }

    // A guard for the invariant that a crop inside the image shows exactly that part of the
    // image: for x=14,y=34,w=28,h=34 the rectangle from (1/6, 1/4) to (1/2, 1/2) of the image,
    // measured from its top left. The draw's source frame is measured from the image's bottom
    // left.
    func testSourceRectangleOfACropInsideTheImage() {
        let screen = makeScreen()
        transmitCropImage(screen)
        feed(screen, goto(2, 2) + kitty("a=p,i=1601,x=14,y=34,w=28,h=34,q=2"))
        var sources = [NSRect]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            sources = mutableState.kittyImageDraws.map(\.sourceFrame)
        })
        XCTAssertEqual(sources, [NSRect(x: 14, y: 136 - 34 - 34, width: 28, height: 34)])
    }

    // A crop that starts past the image's right edge: kitty replies OK, draws nothing, and moves
    // the cursor down by the image's rows and not right.
    func testCropWhollyOutsideTheImageDrawsNothing() {
        let screen = makeScreen()
        transmitCropImage(screen)
        session.reports = []
        XCTAssertEqual(cursorAfter(screen, from: 1, 1, "a=p,i=1601,x=98,w=14"), at(4, 1))
        XCTAssertEqual(session.reports, ["\u{1b}_Gi=1601;OK\u{1b}\\"])
        XCTAssertEqual(drawn(screen), [])
    }

    // MARK: - Cell offsets

    // X and Y are clamped to the cell size less one; without c and r the image keeps its size and
    // the offset adds to the cells covered. With c and r the image is shrunk to end exactly at
    // the end of the c x r box, and the offset is not added to the cells covered.
    func testCellOffsetsAreClampedAndDoNotGrowAGivenBox() {
        let screen = makeScreen()
        feed(screen, kitty("a=t,i=4101,f=100,q=2", payload: Self.png(width: 28, height: 68)))
        XCTAssertEqual(cursorAfter(screen, from: 2, 2, "a=p,i=4101,X=47,Y=75,p=1,q=2"), at(4, 5))
        XCTAssertEqual(frames(screen, imageID: 4101), [NSRect(x: 14 + 13, y: 34 + 33, width: 28, height: 68)])
        feed(screen, kitty("a=d,d=i,i=4101,q=2"))
        XCTAssertEqual(cursorAfter(screen, from: 2, 2, "a=p,i=4101,X=5,Y=7,p=2,q=2"), at(4, 5))
        XCTAssertEqual(frames(screen, imageID: 4101), [NSRect(x: 14 + 5, y: 34 + 7, width: 28, height: 68)])
        feed(screen, kitty("a=d,d=i,i=4101,q=2"))
        XCTAssertEqual(cursorAfter(screen, from: 2, 2, "a=p,i=4101,X=5,Y=7,c=2,r=2,p=3,q=2"), at(3, 4))
        XCTAssertEqual(frames(screen, imageID: 4101), [NSRect(x: 14 + 5, y: 34 + 7, width: 23, height: 61)])
    }

    // The cells a placement covers with c=2,r=1,X=5 at the top left (cells of 10x20 pixels) are
    // columns 1 and 2 only, so a delete of column 3 leaves it and a delete of column 2 removes it.
    func testDeleteByColumnUsesTheCellsCoveredNotTheOffsetImage() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=32,s=1,v=1,i=1,q=2;" + Self.rgba(width: 1, height: 1))
        run(controller, "a=p,i=1,p=1,c=2,r=1,X=5,C=1,q=2")
        run(controller, "a=d,d=x,x=3")
        XCTAssertTrue(controller.hasPlacement(imageID: 1, placementID: 1))
        run(controller, "a=d,d=x,x=2")
        XCTAssertFalse(controller.hasPlacement(imageID: 1, placementID: 1))
        XCTAssertEqual(delegate.moves, [])
    }

    // MARK: - Relative placements

    // A relative placement is at its parent's cell plus H and V cells plus its own X and Y; the
    // parent's own X and Y are not inherited.
    func testRelativePlacementUsesItsOwnPixelOffsets() {
        let screen = makeScreen()
        feed(screen, kitty("a=t,i=3601,f=100,q=2", payload: Self.png(width: 28, height: 34)))
        feed(screen, kitty("a=t,i=3602,f=100,q=2", payload: Self.png(width: 28, height: 34)))
        feed(screen, goto(2, 2) + kitty("a=p,i=3601,C=1,X=5,Y=5,q=2"))
        feed(screen, kitty("a=p,i=3602,P=3601,H=5,X=3,Y=4,q=2"))
        XCTAssertEqual(frames(screen, imageID: 3601).map(\.origin), [NSPoint(x: 14 + 5, y: 34 + 5)])
        XCTAssertEqual(frames(screen, imageID: 3602).map(\.origin), [NSPoint(x: 6 * 14 + 3, y: 34 + 4)])
    }

    // When scrolling inside a region clips a parent at the region's top, kitty moves the parent's
    // start row down to the region's top, so its children move down with it. Region 3..8, a
    // two-row parent at rows 5-6, three line feeds at row 8: the parent shows only row 3 (its
    // bottom half) and a child relative to it with H=5 is drawn on row 3 as well.
    func testChildOfAParentClippedAtARegionTopFollowsTheParentsVisibleTop() {
        let screen = makeScreen()
        feed(screen, kitty("a=t,i=3701,f=100,q=2", payload: Self.png(width: 28, height: 68)))
        feed(screen, kitty("a=t,i=3702,f=100,q=2", payload: Self.png(width: 28, height: 34)))
        feed(screen, "\u{1b}[3;8r")
        feed(screen, goto(5, 1) + kitty("a=p,i=3701,C=1,q=2"))
        feed(screen, goto(20, 1) + kitty("a=p,i=3702,P=3701,H=5,q=2"))
        feed(screen, goto(8, 1) + "\n\n\n")
        let result = drawn(screen)
        XCTAssertEqual(result.filter { $0.imageID == 3701 }.map { $0.firstRow...$0.lastRow }, [3...3])
        XCTAssertEqual(result.filter { $0.imageID == 3702 }.map { $0.firstRow...$0.lastRow }, [3...3])
        XCTAssertEqual(result.filter { $0.imageID == 3702 }.map(\.frame.minX), [5 * 14])
    }

    // MARK: - Draw order

    private final class Delegate: NSObject, KittyImageControllerDelegate {
        var reports = [String]()
        var cursor = VT100GridAbsCoord(x: 0, y: 0)
        var moves = [[Int]]()
        func kittyImageControllerReport(message: String) {
            reports.append(message)
        }
        func kittyImageControllerPlacementsDidChange() {}
        func kittyImageControllerCursorCoord() -> VT100GridAbsCoord {
            return cursor
        }
        func kittyImageControllerMoveCursor(dx: Int, dy: Int) {
            moves.append([dx, dy])
        }
        func kittyImageControllerCellSize() -> NSSize {
            return NSSize(width: 10, height: 20)
        }
        func kittyImageControllerScreenAbsLine() -> Int64 {
            return 0
        }
    }

    // KittyImageController.delegate is weak, so the tests keep their delegates alive here.
    private var delegates = [Delegate]()

    private func makeController() -> (KittyImageController, Delegate) {
        let delegate = Delegate()
        delegates.append(delegate)
        let controller = KittyImageController()
        controller.delegate = delegate
        return (controller, delegate)
    }

    private func run(_ controller: KittyImageController, _ apc: String) {
        controller.execute(command: KittyImageCommand(apc)!)
    }

    private func transmit(_ controller: KittyImageController, _ id: Int) {
        run(controller, "a=t,f=32,s=1,v=1,i=\(id),q=2;" + Self.rgba(width: 1, height: 1))
    }

    private func put(_ controller: KittyImageController, _ id: Int, extraKeys: String = "") {
        run(controller, "a=p,i=\(id),c=4,r=2,C=1,q=2" + extraKeys)
    }

    // Among placements with the same z, kitty draws the image transmitted first at the bottom,
    // whatever the ids and whatever the order of the puts. These are the three examples from the
    // QA run; the draws are listed bottom to top.
    func testEqualZIsOrderedByImageTransmissionOrder() {
        do {
            let (controller, _) = makeController()
            transmit(controller, 1801)
            transmit(controller, 1802)
            put(controller, 1802)
            put(controller, 1801)
            XCTAssertEqual(controller.draws().map(\.imageID), [1801, 1802])
        }
        do {
            let (controller, _) = makeController()
            transmit(controller, 1812)
            transmit(controller, 1811)
            put(controller, 1812)
            put(controller, 1811)
            XCTAssertEqual(controller.draws().map(\.imageID), [1812, 1811])
        }
        do {
            let (controller, _) = makeController()
            transmit(controller, 1822)
            transmit(controller, 1821)
            put(controller, 1821)
            put(controller, 1822)
            XCTAssertEqual(controller.draws().map(\.imageID), [1822, 1821])
        }
    }

    // Within one image, placements are drawn in the order they were made, and all of them before
    // the placements of an image transmitted later. z still comes first.
    func testPlacementsOfOneImageStayTogetherInCreationOrder() {
        let (controller, _) = makeController()
        transmit(controller, 1)
        transmit(controller, 2)
        put(controller, 1, extraKeys: ",p=1")
        put(controller, 2, extraKeys: ",p=1")
        put(controller, 1, extraKeys: ",p=2")
        put(controller, 2, extraKeys: ",p=2,z=-1")
        XCTAssertEqual(controller.draws().map { [$0.imageID, $0.placementID] },
                       [[2, 2], [1, 1], [1, 2], [2, 1]])
    }

    // MARK: - Layers

    // kitty draws images with z below -1073741824 under the cells' non-default backgrounds,
    // images with z from -1073741824 to -1 between the backgrounds and the text, and images with
    // z of 0 or more, the default, over the text. Both renderers take each layer's draws from
    // the same function; this checks the values on each side of every boundary.
    func testLayerBoundaries() {
        let (controller, _) = makeController()
        let zs: [Int32] = [Int32.min, -1073741825, -1073741824, -1, 0, 1, Int32.max]
        for (i, z) in zs.enumerated() {
            transmit(controller, i + 1)
            put(controller, i + 1, extraKeys: ",z=\(z)")
        }
        let draws = controller.draws()
        func ids(_ layer: KittyImageLayer) -> [UInt32] {
            return KittyImageLayers.draws(in: layer, from: draws).map(\.imageID)
        }
        XCTAssertEqual(ids(.belowCellBackgrounds), [1, 2])
        XCTAssertEqual(ids(.underText), [3, 4])
        XCTAssertEqual(ids(.overText), [5, 6, 7])
        XCTAssertEqual(KittyImageLayers.layer(forZIndex: -1073741825), .belowCellBackgrounds)
        XCTAssertEqual(KittyImageLayers.layer(forZIndex: -1073741824), .underText)
        XCTAssertEqual(KittyImageLayers.layer(forZIndex: -1), .underText)
        XCTAssertEqual(KittyImageLayers.layer(forZIndex: 0), .overText)
    }

    // MARK: - Renderer frames

    // The legacy renderer draws in the text view's coordinates, in points, where the text of
    // column n starts at the side margin plus n cell widths. A draw at column 4 (56 pixels at a
    // scale of 2, so 28 points) must start at the side margin plus 28 points.
    func testLegacyRendererPutsTheImageOnItsCell() {
        let frame = NSRect(x: 56, y: 68, width: 28, height: 68)
        let destination = iTermKittyImageDraw.legacyDestination(for: frame,
                                                                 scale: 2,
                                                                 sideMargin: 5,
                                                                 scrollbackOverflowHeight: 17)
        XCTAssertEqual(destination, NSRect(x: 5 + 28, y: 34 - 17, width: 14, height: 34))
    }

    // The Metal renderer's quad is in device pixels of the viewport, where the cell renderers put
    // column n at the left margin plus n cell widths. A draw at column 4 (56 pixels) with a left
    // margin of 10 pixels must start at x = 66.
    func testMetalRendererPutsTheImageOnItsCell() {
        let frame = NSRect(x: 56, y: 68, width: 28, height: 68)
        let quad = KittyImageRendererTransientState.quadFrame(destinationFrame: frame,
                                                              scaledVisibleRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                                              extraTopMargin: 0,
                                                              leftMargin: 10,
                                                              scrollbackOverflowHeight: 0,
                                                              viewportHeight: 300)
        XCTAssertEqual(quad.minX, 66)
        XCTAssertEqual(quad.width, 28)
        // The viewport's y axis points up, so the top of the draw, 68 pixels from the top, is at
        // 300 - 68 = 232.
        XCTAssertEqual(quad.maxY, 232)
    }
}
