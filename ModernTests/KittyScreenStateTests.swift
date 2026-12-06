//
//  KittyScreenStateTests.swift
//  ModernTests
//
//  How kitty graphics placements follow the screen, as kitty 0.51.1 does it: the main and the
//  alternate screen have separate images and placements; clearing the screen or resetting the
//  terminal deletes the placements on the screen and frees images left without any; scrolling
//  moves placements with the text, inside a scroll region too, clipping a placement at the
//  region's edge; and placements are drawn again at once when the cell size changes. The cell
//  is 14x34 pixels, as in the QA runs these expectations come from.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class KittyScreenStateTests: XCTestCase {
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

    // Raw RGBA pixels of a 4x2-cell image (56x68 pixels), base64 encoded.
    private static let fourByTwo = Data(repeating: 0xff, count: 56 * 68 * 4).base64EncodedString()

    private func makeConfig(cellSize: NSSize = KittyScreenStateTests.cellSize,
                            scale: CGFloat = 1,
                            maxScrollbackLines: Int32,
                            configure: (VT100MutableScreenConfiguration) -> Void) -> VT100MutableScreenConfiguration {
        let config = VT100MutableScreenConfiguration()
        config.sessionGuid = "KittyScreenStateTests"
        config.cellSize = cellSize
        config.backingScaleFactor = scale
        config.maxScrollbackLines = maxScrollbackLines
        config.unicodeVersion = 9
        configure(config)
        config.isDirty = true
        return config
    }

    private func makeScreen(width: Int32 = 40,
                            height: Int32 = 20,
                            maxScrollbackLines: Int32 = 1000,
                            configure: (VT100MutableScreenConfiguration) -> Void = { _ in }) -> VT100Screen {
        let config = makeConfig(maxScrollbackLines: maxScrollbackLines, configure: configure)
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

    private func inspect(_ screen: VT100Screen, _ block: (VT100ScreenMutableState) -> Void) {
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            block(mutableState)
        })
    }

    private func kitty(_ keys: String, payload: String = "") -> String {
        return "\u{1b}_G\(keys);\(payload)\u{1b}\\"
    }

    // Moves the cursor to a 1-based row and column and transmits and displays a 4x2-cell image
    // there without moving the cursor and without a reply.
    private func put(_ id: Int, row: Int, column: Int = 1, extraKeys: String = "") -> String {
        return "\u{1b}[\(row);\(column)H" + kitty("a=T,f=32,s=56,v=68,i=\(id),C=1,q=2\(extraKeys)",
                                                   payload: Self.fourByTwo)
    }

    private func notFound(_ id: Int) -> String {
        return "\u{1B}_Gi=\(id);ENOENT:Put command refers to non-existent image with id: \(id) and number: 0\u{1B}\\"
    }

    private func ok(_ id: Int) -> String {
        return "\u{1B}_Gi=\(id);OK\u{1B}\\"
    }

    // Sends a put of image `id` and returns the reply, which says whether the image exists.
    private func putReply(_ screen: VT100Screen, _ id: Int) -> String? {
        session.reports = []
        feed(screen, kitty("a=p,i=\(id),C=1"))
        return session.reports.last
    }

    // A non-virtual placement as drawn: the image and the 1-based screen rows and columns it
    // covers. Rows above the screen are zero or negative.
    private struct Drawn: Equatable, CustomStringConvertible {
        var imageID: UInt32
        var firstRow: Int64
        var lastRow: Int64
        var firstColumn: Int64

        var description: String {
            return "image \(imageID) rows \(firstRow)-\(lastRow) column \(firstColumn)"
        }
    }

    private func drawn(_ screen: VT100Screen) -> [Drawn] {
        var result = [Drawn]()
        inspect(screen) { mutableState in
            let top = Int64(mutableState.numberOfScrollbackLines) + mutableState.cumulativeScrollbackOverflow
            let cell = Self.cellSize
            for draw in mutableState.kittyImageDraws where !draw.virtual {
                let frame = draw.destinationFrame
                result.append(Drawn(imageID: draw.imageID,
                                    firstRow: Int64(floor(frame.minY / cell.height)) - top + 1,
                                    lastRow: Int64(ceil(frame.maxY / cell.height)) - 1 - top + 1,
                                    firstColumn: Int64(floor(frame.minX / cell.width)) + 1))
            }
        }
        return result
    }

    private func image(_ id: UInt32, rows: ClosedRange<Int64>, column: Int64 = 1) -> Drawn {
        return Drawn(imageID: id, firstRow: rows.lowerBound, lastRow: rows.upperBound, firstColumn: column)
    }

    // MARK: - Separate stores for the main and alternate screens

    // kitty keeps one set of images and placements per screen. In the alternate screen the main
    // screen's image is not drawn and its id is unknown; an image made in the alternate screen is
    // neither drawn nor known after leaving it, while the main image is drawn again; entering the
    // alternate screen again with 1049 clears it, so its image is gone.
    func testMainAndAlternateScreensHaveSeparateImages() {
        let screen = makeScreen()
        feed(screen, put(1001, row: 3, column: 3))
        XCTAssertEqual(drawn(screen), [image(1001, rows: 3...4, column: 3)])

        feed(screen, "\u{1b}[?1049h")
        XCTAssertEqual(drawn(screen), [])
        XCTAssertEqual(putReply(screen, 1001), notFound(1001))

        feed(screen, put(1002, row: 8, column: 8))
        XCTAssertEqual(drawn(screen), [image(1002, rows: 8...9, column: 8)])

        feed(screen, "\u{1b}[?1049l")
        XCTAssertEqual(drawn(screen), [image(1001, rows: 3...4, column: 3)])
        XCTAssertEqual(putReply(screen, 1002), notFound(1002))

        feed(screen, "\u{1b}[?1049h")
        XCTAssertEqual(putReply(screen, 1002), notFound(1002))
    }

    // kitty switches image stores for 47 as for 1049 but 47 clears nothing, so the alternate
    // screen's image is still there on the next visit.
    func testMode47KeepsTheAlternateScreensImages() {
        let screen = makeScreen()
        feed(screen, "\u{1b}[?47h" + put(1003, row: 2))
        feed(screen, "\u{1b}[?47l")
        XCTAssertEqual(drawn(screen), [])
        feed(screen, "\u{1b}[?47h")
        XCTAssertEqual(drawn(screen), [image(1003, rows: 2...3)])
    }

    // A chunked upload in progress belongs to the screen where it started, as kitty keeps one
    // upload per screen: chunks sent in the other screen begin a separate upload there, and the
    // first upload completes when its screen is shown again.
    func testChunkedUploadBelongsToTheScreenWhereItStarted() {
        let screen = makeScreen()
        let data = Self.fourByTwo
        let half = data.index(data.startIndex, offsetBy: (data.count / 2) / 4 * 4)
        feed(screen, "\u{1b}[2;1H" + kitty("a=T,f=32,s=56,v=68,i=1010,C=1,q=2,m=1", payload: String(data[..<half])))
        feed(screen, "\u{1b}[?1049h")
        feed(screen, put(1011, row: 5))
        XCTAssertEqual(drawn(screen), [image(1011, rows: 5...6)])
        feed(screen, "\u{1b}[?1049l")
        feed(screen, kitty("m=0", payload: String(data[half...])))
        XCTAssertEqual(drawn(screen), [image(1010, rows: 2...3)])
    }

    // MARK: - Clearing and resetting

    // kitty's ED 2 in the alternate screen deletes the placements on the screen and frees the
    // images left without placements.
    func testEraseDisplayInAlternateScreenDeletesPlacementsAndFreesImages() {
        let screen = makeScreen()
        feed(screen, "\u{1b}[?1049h" + put(1102, row: 3, column: 3) + "\u{1b}[1;1H\u{1b}[2J")
        XCTAssertEqual(drawn(screen), [])
        XCTAssertEqual(putReply(screen, 1102), notFound(1102))
    }

    // ED 2 on the main screen moves the screen's text into the scrollback, and a placement on
    // that text goes with it. As kitty does when it clears, an image that has no placements,
    // such as one that was only transmitted, is freed.
    func testEraseDisplayOnMainScreenKeepsPlacementsWithTheirTextAndFreesBareImages() {
        let screen = makeScreen()
        feed(screen, "text on row 1\r\n" + put(1103, row: 3, column: 3))
        feed(screen, kitty("a=t,f=32,s=56,v=68,i=1104,q=2", payload: Self.fourByTwo))
        feed(screen, "\u{1b}[1;1H\u{1b}[2J")
        // The screen's first four rows, through the image's last row, went into the scrollback.
        XCTAssertEqual(drawn(screen), [image(1103, rows: -1...0, column: 3)])
        XCTAssertEqual(putReply(screen, 1104), notFound(1104))
    }

    private func screenTop(_ screen: VT100Screen) -> Int64 {
        var result: Int64 = 0
        inspect(screen) { mutableState in
            result = Int64(mutableState.numberOfScrollbackLines) + mutableState.cumulativeScrollbackOverflow
        }
        return result
    }

    // ED 2 on the main screen moves the screen's rows into the scrollback up to the last
    // non-empty one or the last row a placement covers, whichever is lower, and no further: with
    // the screen's text erased and an image on rows 10-11, eleven rows go, both with plenty of
    // scrollback and with a full one that has dropped lines.
    func testEraseDisplayMovesRowsOnlyThroughTheLastImageRow() {
        for maxScrollbackLines: Int32 in [1000, 50] {
            let screen = makeScreen(maxScrollbackLines: maxScrollbackLines)
            feed(screen, String(repeating: "history line\r\n", count: 100) + "\u{1b}[1;1H\u{1b}[J")
            feed(screen, put(1120, row: 10) + "\u{1b}[1;1H")
            let before = screenTop(screen)
            feed(screen, "\u{1b}[2J")
            XCTAssertEqual(screenTop(screen) - before, 11, "scrollback \(maxScrollbackLines)")
            XCTAssertEqual(drawn(screen), [image(1120, rows: -1...0)], "scrollback \(maxScrollbackLines)")
        }
    }

    // An image on the first two rows of a new screen goes into the scrollback with its two rows
    // on ED 2, so it is kept.
    func testEraseDisplayMovesAnImageOnTheFirstRowsIntoTheScrollback() {
        let screen = makeScreen()
        feed(screen, put(1121, row: 1) + "\u{1b}[2J")
        XCTAssertEqual(screenTop(screen), 2)
        XCTAssertEqual(drawn(screen), [image(1121, rows: -1...0)])
    }

    // kitty's RIS deletes the placements on the main screen and frees the images left without
    // placements. Here the screen has no text, so nothing moves into the scrollback and the
    // placement goes.
    func testResetDeletesPlacementsOnTheMainScreenAndFreesImages() {
        let screen = makeScreen()
        feed(screen, put(1105, row: 3, column: 3) + "\u{1b}[1;1H\u{1b}c")
        XCTAssertEqual(drawn(screen), [])
        XCTAssertEqual(putReply(screen, 1105), notFound(1105))
    }

    // RIS in the alternate screen returns to the main screen and, as in kitty, deletes every
    // placement of the alternate screen and frees its images. iTerm2 moves the main screen's text
    // into the scrollback (here five rows), and the main placement on that text goes with it.
    func testResetInAlternateScreenDeletesItsPlacementsAndKeepsMainOnesWithTheirText() {
        let screen = makeScreen()
        feed(screen, String(repeating: "main\r\n", count: 5) + put(1107, row: 3, column: 3))
        feed(screen, "\u{1b}[?1049h" + put(1106, row: 3, column: 3) + "\u{1b}[1;1H\u{1b}c")
        XCTAssertEqual(drawn(screen), [image(1107, rows: -2...(-1), column: 3)])
        XCTAssertEqual(putReply(screen, 1106), notFound(1106))
        XCTAssertEqual(putReply(screen, 1107), ok(1107))
    }

    // kitty keeps placements for ED 0 from the home position, ED 1 and DECSTR. In the alternate
    // screen iTerm2 saves the screen's text into the scrollback for ED 0 from home, and the
    // placement must stay on the screen where kitty keeps it.
    func testEraseBelowEraseAboveAndSoftResetKeepPlacements() {
        let cases: [(String, Bool)] = [
            ("\u{1b}[1;1H\u{1b}[J", false),
            ("\u{1b}[1;1H\u{1b}[J", true),
            ("\u{1b}[10;1H\u{1b}[1J", false),
            ("\u{1b}[!p", false),
        ]
        for (index, (sequence, alternate)) in cases.enumerated() {
            let screen = makeScreen { config in
                config.saveToScrollbackInAlternateScreen = true
            }
            let id = 1110 + index
            feed(screen, (alternate ? "\u{1b}[?1049h" : "") + put(id, row: 3, column: 3) + sequence)
            XCTAssertEqual(drawn(screen), [image(UInt32(id), rows: 3...4, column: 3)],
                           "case \(index), alternate \(alternate)")
            XCTAssertEqual(putReply(screen, id), ok(id), "case \(index)")
        }
    }

    // A virtual placement is drawn where its placeholder characters are, so it must not make
    // ED 2 push extra lines into the scrollback: only the two lines of text go.
    func testVirtualPlacementDoesNotAddLinesToTheScrollbackOnEraseDisplay() {
        let screen = makeScreen(height: 40)
        feed(screen, "MARK-A on row 1")
        feed(screen, kitty("a=t,f=32,s=56,v=68,i=4201,q=2", payload: Self.fourByTwo))
        feed(screen, "\u{1b}[30;1H" + kitty("a=p,i=4201,U=1,c=2,r=2,q=2"))
        feed(screen, "\u{1b}[2;1HMARK-B on row 2\u{1b}[3;1H\u{1b}[2J")
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.numberOfScrollbackLines, 2)
        }
    }

    // MARK: - Clearing the scrollback

    // ED 3 erases the scrollback. A placement in it goes with it, and a placement on the screen
    // stays on its text, so it scrolls away with that text later instead of reappearing over
    // other lines.
    func testClearScrollbackKeepsOnScreenPlacementsOnTheirText() {
        let screen = makeScreen { config in
            config.clearScrollbackAllowed = true
        }
        feed(screen, put(900, row: 1))
        feed(screen, String(repeating: "history line\r\n", count: 100))
        feed(screen, put(901, row: 10, column: 20))
        feed(screen, "\u{1b}[3J")
        XCTAssertEqual(drawn(screen), [image(901, rows: 10...11, column: 20)])
        inspect(screen) { mutableState in
            XCTAssertFalse(mutableState.kittyImageController.hasPlacement(imageID: 900, placementID: 0))
        }
        feed(screen, "\u{1b}[20;1H" + String(repeating: "\r\nmore output", count: 40))
        XCTAssertEqual(drawn(screen), [image(901, rows: -30...(-29), column: 20)])
    }

    // Edit > Clear Scrollback Buffer takes the same path as ED 3.
    func testClearScrollbackBufferCommandKeepsOnScreenPlacementsOnTheirText() {
        let screen = makeScreen()
        feed(screen, String(repeating: "history line\r\n", count: 100))
        feed(screen, put(902, row: 10, column: 20))
        inspect(screen) { mutableState in
            mutableState.clearScrollbackBuffer()
        }
        XCTAssertEqual(drawn(screen), [image(902, rows: 10...11, column: 20)])
    }

    // Clearing from a line to the end (as Clear to Start of Selection does) erases the
    // placements on the erased text, so they do not reappear over new output.
    func testClearFromLineToEndRemovesPlacementsOnTheErasedText() {
        let screen = makeScreen()
        feed(screen, String(repeating: "history line\r\n", count: 30))
        feed(screen, put(903, row: 2) + put(904, row: 10))
        var line: Int64 = 0
        inspect(screen) { mutableState in
            line = Int64(mutableState.numberOfScrollbackLines) + mutableState.cumulativeScrollbackOverflow + 5
            mutableState.clearFromAbsoluteLine(toEnd: line)
        }
        XCTAssertEqual(drawn(screen), [image(903, rows: 2...3)])
        feed(screen, "\u{1b}[20;1H" + String(repeating: "\r\nmore output", count: 5))
        XCTAssertEqual(drawn(screen), [image(903, rows: -3...(-2))])
    }

    // MARK: - Scrolling

    // As in kitty, SD moves placements down with the text.
    func testScrollDownMovesPlacements() {
        let screen = makeScreen()
        feed(screen, put(1201, row: 5) + "\u{1b}[2T")
        XCTAssertEqual(drawn(screen), [image(1201, rows: 7...8)])
    }

    // As in kitty, RI at the top row moves placements down with the text.
    func testReverseIndexAtTheTopMovesPlacements() {
        let screen = makeScreen()
        feed(screen, put(1202, row: 5) + "\u{1b}[1;1H\u{1b}M")
        XCTAssertEqual(drawn(screen), [image(1202, rows: 6...7)])
    }

    // A guard that passes with or without this change: SU and line feeds at the bottom move
    // placements, and IL and DL do not, as in kitty.
    func testScrollUpLineFeedInsertAndDeleteLinesAsBefore() {
        let cases: [(String, ClosedRange<Int64>)] = [
            ("\u{1b}[S", 4...5),
            ("\u{1b}[20;1H\n\n", 3...4),
            ("\u{1b}[1;1H\u{1b}[L", 5...6),
            ("\u{1b}[1;1H\u{1b}[M", 5...6),
        ]
        for (index, (sequence, rows)) in cases.enumerated() {
            let screen = makeScreen()
            feed(screen, put(1210 + index, row: 5) + sequence)
            XCTAssertEqual(drawn(screen), [image(UInt32(1210 + index), rows: rows)], "case \(index)")
        }
    }

    // In the alternate screen with its lines not saved, line feeds at the bottom move the
    // placements up with the text, as kitty does.
    func testLineFeedsInAlternateScreenWithoutSavingMovePlacements() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = false
        }
        feed(screen, "\u{1b}[?1049h" + put(1203, row: 5) + "\u{1b}[20;1H\n\n")
        XCTAssertEqual(drawn(screen), [image(1203, rows: 3...4)])
    }

    // In region 3..8 a line feed at row 8 moves a placement inside the region up a row.
    func testLineFeedInRegionMovesPlacementInsideIt() {
        let screen = makeScreen()
        feed(screen, put(1204, row: 4) + "\u{1b}[3;8r\u{1b}[8;1H\n")
        XCTAssertEqual(drawn(screen), [image(1204, rows: 3...4)])
    }

    // A guard that passes with or without this change: a placement outside region 3..8 does not
    // move.
    func testLineFeedInRegionLeavesPlacementOutsideIt() {
        let screen = makeScreen()
        feed(screen, put(1205, row: 12) + "\u{1b}[3;8r\u{1b}[8;1H\n")
        XCTAssertEqual(drawn(screen), [image(1205, rows: 12...13)])
    }

    // In region 1..8 the scrolled lines enter the scrollback, but a placement below the region
    // stays where it is on the screen.
    func testRegionAtTheTopDoesNotMovePlacementBelowIt() {
        let screen = makeScreen { config in
            config.appendToScrollbackWithStatusBar = true
        }
        feed(screen, put(1206, row: 12) + "\u{1b}[1;8r\u{1b}[8;1H\n")
        XCTAssertEqual(drawn(screen), [image(1206, rows: 12...13)])
    }

    // Many wraps in one write inside region 1..8, with a full scrollback dropping a line for each
    // one, leave the placement below the region where it is.
    func testWrapsInOneWriteInRegionAtTheTopDoNotMovePlacementBelowIt() {
        for maxScrollbackLines: Int32 in [1000, 5] {
            let screen = makeScreen(maxScrollbackLines: maxScrollbackLines) { config in
                config.appendToScrollbackWithStatusBar = true
            }
            feed(screen, String(repeating: "filler\r\n", count: 30))
            feed(screen, put(1207, row: 12) + "\u{1b}[1;8r\u{1b}[8;1H")
            feed(screen, String(repeating: "x", count: 40 * 10 + 5))
            XCTAssertEqual(drawn(screen), [image(1207, rows: 12...13)], "scrollback \(maxScrollbackLines)")
        }
    }

    // Line feeds in region 1..8 interleaved with line feeds at the bottom of the whole screen:
    // only the whole-screen ones move the placement below the region, one row each. Each line
    // feed is its own operation; several scrolls within one operation are covered by the test of
    // wraps above.
    func testRegionLineFeedsInterleavedWithWholeScreenLineFeeds() {
        for maxScrollbackLines: Int32 in [1000, 5] {
            let screen = makeScreen(maxScrollbackLines: maxScrollbackLines) { config in
                config.appendToScrollbackWithStatusBar = true
            }
            feed(screen, String(repeating: "filler\r\n", count: 30))
            feed(screen, put(1208, row: 12))
            let regionLineFeeds = "\u{1b}[1;8r\u{1b}[8;1Hx\nx\nx\n"
            let wholeScreenLineFeed = "\u{1b}[r\u{1b}[20;1Hy\n"
            feed(screen, regionLineFeeds + wholeScreenLineFeed + regionLineFeeds + wholeScreenLineFeed + regionLineFeeds)
            XCTAssertEqual(drawn(screen), [image(1208, rows: 10...11)], "scrollback \(maxScrollbackLines)")
        }
    }

    // A clipped placement scrolled again inside the region loses another row each time: a
    // three-row placement on rows 3-5 of region 3..8 shows its bottom two thirds on rows 3-4
    // after one scroll and its bottom third on row 3 after two.
    func testClipOfAPlacementGrowsAsItScrollsFurther() {
        let screen = makeScreen()
        feed(screen, put(1223, row: 3, extraKeys: ",c=4,r=3") + "\u{1b}[3;8r\u{1b}[8;1H\n")
        XCTAssertEqual(drawn(screen), [image(1223, rows: 3...4)])
        inspect(screen) { mutableState in
            let draw = mutableState.kittyImageDraws.first
            XCTAssertEqual(draw?.destinationFrame.height ?? 0, 68, accuracy: 0.001)
            XCTAssertEqual(draw?.sourceFrame.minY ?? -1, 0, accuracy: 0.001)
            XCTAssertEqual(draw?.sourceFrame.height ?? 0, 68 * 2 / 3, accuracy: 0.001)
        }
        feed(screen, "\n")
        XCTAssertEqual(drawn(screen), [image(1223, rows: 3...3)])
        inspect(screen) { mutableState in
            let draw = mutableState.kittyImageDraws.first
            XCTAssertEqual(draw?.destinationFrame.height ?? 0, 34, accuracy: 0.001)
            XCTAssertEqual(draw?.sourceFrame.minY ?? -1, 0, accuracy: 0.001)
            XCTAssertEqual(draw?.sourceFrame.height ?? 0, 68 / 3, accuracy: 0.001)
        }
        feed(screen, "\n")
        XCTAssertEqual(drawn(screen), [])
    }

    // In region 3..8 a placement on rows 5-6 scrolled up three rows has its top half above the
    // region, so kitty clips it: only row 3 is drawn, showing the bottom half of the image.
    func testRegionScrollClipsPlacementAtTheRegionTop() {
        let screen = makeScreen()
        feed(screen, put(1209, row: 5) + "\u{1b}[3;8r\u{1b}[8;1H\n\n\n")
        XCTAssertEqual(drawn(screen), [image(1209, rows: 3...3)])
        inspect(screen) { mutableState in
            let top = CGFloat(mutableState.numberOfScrollbackLines) + CGFloat(mutableState.cumulativeScrollbackOverflow)
            let draws = mutableState.kittyImageDraws
            XCTAssertEqual(draws.count, 1)
            XCTAssertEqual(draws.first?.destinationFrame, NSRect(x: 0, y: (top + 2) * 34, width: 56, height: 34))
            // The source is measured from the bottom of the image, so its bottom half starts at 0.
            XCTAssertEqual(draws.first?.sourceFrame, NSRect(x: 0, y: 0, width: 56, height: 34))
        }
        // One more scroll takes the rest of it out of the region, and kitty removes it.
        feed(screen, "\n")
        XCTAssertEqual(drawn(screen), [])
        inspect(screen) { mutableState in
            XCTAssertFalse(mutableState.kittyImageController.hasPlacement(imageID: 1209, placementID: 0))
        }
    }

    // A clipped placement covers only its visible rows: a delete by position on a clipped-away
    // row leaves it, and one on its visible row deletes it.
    func testClippedPlacementIsDeletedOnlyByItsVisibleRows() {
        let screen = makeScreen()
        feed(screen, put(1220, row: 5) + "\u{1b}[3;8r\u{1b}[8;1H\n\n\n\u{1b}[r")
        feed(screen, kitty("a=d,d=p,x=1,y=2,q=2"))
        XCTAssertEqual(drawn(screen), [image(1220, rows: 3...3)])
        feed(screen, kitty("a=d,d=p,x=1,y=3,q=2"))
        XCTAssertEqual(drawn(screen), [])
    }

    // A placement pushed past the region's bottom by SD is clipped there, and removed once it
    // has left the region.
    func testScrollDownInRegionClipsPlacementAtTheRegionBottom() {
        let screen = makeScreen()
        feed(screen, put(1221, row: 6) + "\u{1b}[3;8r\u{1b}[2T")
        XCTAssertEqual(drawn(screen), [image(1221, rows: 8...8)])
        inspect(screen) { mutableState in
            // The top half of the image, measured from the image's bottom, starts at 34.
            XCTAssertEqual(mutableState.kittyImageDraws.first?.sourceFrame,
                           NSRect(x: 0, y: 34, width: 56, height: 34))
        }
        feed(screen, "\u{1b}[T")
        XCTAssertEqual(drawn(screen), [])
    }

    // Moving the screen's content to the bottom (as showing the composer does) moves the
    // placements on the screen with it.
    func testMovingContentToTheBottomMovesPlacements() {
        let screen = makeScreen()
        feed(screen, "line 1\r\nline 2\r\n" + put(1222, row: 1, column: 10) + "\u{1b}[3;1H")
        inspect(screen) { mutableState in
            mutableState.moveScreenContentToBottom()
        }
        // Three lines are in use, so the content moves down 17 rows.
        XCTAssertEqual(drawn(screen), [image(1222, rows: 18...19, column: 10)])
    }

    // With left and right margins set (DECSLRM) only the text between them scrolls, and kitty
    // has no such margins, so a line feed at the bottom leaves the placement where it is.
    func testLeftAndRightMarginsKeepPlacementsInPlace() {
        let screen = makeScreen()
        feed(screen, put(1224, row: 5) + "\u{1b}[?69h\u{1b}[5;20s\u{1b}[20;10H\n")
        XCTAssertEqual(drawn(screen), [image(1224, rows: 5...6)])
        feed(screen, "\u{1b}[1;10H\u{1b}M\u{1b}[T")
        XCTAssertEqual(drawn(screen), [image(1224, rows: 5...6)])
    }

    // As kitty's scroll without margins does, SD in the alternate screen pushes a placement
    // below the screen without removing it, and line feeds at the bottom bring it back.
    func testPlacementPushedBelowTheAlternateScreenComesBack() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = false
        }
        feed(screen, "\u{1b}[?1049h" + put(1225, row: 18) + "\u{1b}[3T")
        XCTAssertEqual(drawn(screen), [image(1225, rows: 21...22)])
        feed(screen, "\u{1b}[20;1H\n\n\n")
        XCTAssertEqual(drawn(screen), [image(1225, rows: 18...19)])
    }

    // When the composer makes room and the scrollback has no lines to bring back, the screen's
    // text moves down, and the placements on it move with it.
    func testComposerMovingTextDownMovesPlacements() {
        let screen = makeScreen()
        feed(screen, "line 1\r\nline 2\r\n" + put(1226, row: 1, column: 10) + "\u{1b}[3;1H")
        let config = makeConfig(maxScrollbackLines: 1000) { config in
            config.useLineStyleMarks = true
            config.desiredComposerRows = 5
        }
        inspect(screen) { mutableState in
            mutableState.setConfig(config)
        }
        // The cursor's row 3 moves to row 15, above the five rows of the composer.
        XCTAssertEqual(drawn(screen), [image(1226, rows: 14...15, column: 10)])
    }

    // MARK: - Screens shown in turn

    // Guards that the main screen's image stays on its rows when the alternate screen saves lines
    // to a full scrollback that drops the lines once holding the image's rows.
    // While the alternate screen is shown and saves its lines to the scrollback, the main screen's
    // text stays on its rows, so when it is shown again its image is still at rows 3-4, as in
    // kitty, also when the scrollback is full and has dropped the lines that once held the
    // image's rows.
    func testMainScreenPlacementStaysOnItsRowsWhileTheAlternateScreenSavesLines() {
        for maxScrollbackLines: Int32 in [1000, 3] {
            let screen = makeScreen(maxScrollbackLines: maxScrollbackLines) { config in
                config.saveToScrollbackInAlternateScreen = true
            }
            feed(screen, put(1301, row: 3, column: 3))
            feed(screen, "\u{1b}[?1049h\u{1b}[20;1H" + String(repeating: "\n", count: 30) + "\u{1b}[?1049l")
            XCTAssertEqual(drawn(screen), [image(1301, rows: 3...4, column: 3)], "scrollback \(maxScrollbackLines)")
        }
    }

    // A guard that passes with or without this change: a main screen placement already in the
    // scrollback stays with its text there while the alternate screen adds lines after it.
    func testMainScreenPlacementInTheScrollbackStaysWithItsText() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = true
        }
        feed(screen, put(1302, row: 1) + "\u{1b}[20;1H" + String(repeating: "\n", count: 22))
        XCTAssertEqual(drawn(screen), [image(1302, rows: -21...(-20))])
        feed(screen, "\u{1b}[?1049h\u{1b}[20;1H\n\n\n\n\n\u{1b}[?1049l")
        XCTAssertEqual(drawn(screen), [image(1302, rows: -26...(-25))])
    }

    // With mode 47 the alternate screen keeps its text and images while hidden; when the main
    // screen scrolls in between, the alternate screen's image is still on its rows when shown.
    func testAlternateScreenPlacementStaysOnItsRowsWhileTheMainScreenScrolls() {
        let screen = makeScreen()
        feed(screen, "\u{1b}[?47h" + put(1303, row: 5) + "\u{1b}[?47l")
        feed(screen, "\u{1b}[20;1H\n\n\n\u{1b}[?47h")
        XCTAssertEqual(drawn(screen), [image(1303, rows: 5...6)])
    }

    // While the alternate screen is shown, the scrollback above it holds the main screen's
    // history, and the main screen's images there are drawn with their text. Those on the hidden
    // main screen itself are not.
    func testMainScreenImagesInTheScrollbackAreDrawnWhileTheAlternateScreenIsShown() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = false
        }
        feed(screen, put(1304, row: 18) + "\u{1b}[20;1H" + String(repeating: "\n", count: 30))
        feed(screen, put(1305, row: 5))
        feed(screen, "\u{1b}[?1049h" + put(1306, row: 8))
        XCTAssertEqual(drawn(screen), [image(1304, rows: -12...(-11)), image(1306, rows: 8...9)])
        XCTAssertEqual(putReply(screen, 1304), notFound(1304))
    }

    // An image placed in the alternate screen that scrolled into the scrollback (the alternate
    // screen saves its lines there) is drawn with its text after the main screen is shown again,
    // as the main screen's images in the scrollback are drawn while the alternate screen is
    // shown. The alternate screen's image still on its hidden screen is not drawn.
    func testAlternateScreenImagesInTheScrollbackAreDrawnAfterLeavingIt() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = true
        }
        feed(screen, "\u{1b}[?1049h" + put(1307, row: 3) + "\u{1b}[20;1H" + String(repeating: "\n", count: 30))
        feed(screen, put(1308, row: 8))
        XCTAssertEqual(drawn(screen), [image(1307, rows: -27...(-26)), image(1308, rows: 8...9)])
        feed(screen, "\u{1b}[?1049l")
        XCTAssertEqual(drawn(screen), [image(1307, rows: -27...(-26))])
        XCTAssertEqual(putReply(screen, 1307), notFound(1307), "the image still belongs to the alternate screen")
    }

    // Entering the alternate screen again clears that screen and deletes the placements on it,
    // but the alternate screen's images already in the shared scrollback stay there with their
    // text, for 1049 and for 1047 alike.
    func testReenteringTheAlternateScreenKeepsItsImagesInTheScrollback() {
        for mode in [1049, 1047] {
            let screen = makeScreen { config in
                config.saveToScrollbackInAlternateScreen = true
            }
            feed(screen, "\u{1b}[?\(mode)h" + put(1312, row: 3) + "\u{1b}[20;1H" + String(repeating: "\n", count: 30))
            feed(screen, put(1313, row: 8) + "\u{1b}[?\(mode)l\u{1b}[?\(mode)h")
            XCTAssertEqual(drawn(screen), [image(1312, rows: -27...(-26))], "mode \(mode)")
            feed(screen, "\u{1b}[?\(mode)l")
            XCTAssertEqual(drawn(screen), [image(1312, rows: -27...(-26))], "mode \(mode)")
        }
    }

    // A reset deletes the alternate screen's placements on that screen, as kitty does, but keeps
    // those in the shared scrollback, as kitty keeps the main screen's images in its scrollback.
    func testResetKeepsTheAlternateScreensImagesInTheScrollback() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = true
        }
        feed(screen, "\u{1b}[?1049h" + put(1314, row: 3) + "\u{1b}[20;1H" + String(repeating: "\n", count: 30))
        feed(screen, "\u{1b}c")
        XCTAssertEqual(drawn(screen).map(\.imageID), [1314])
    }

    // Folding lines replaces them with one line, so the text below moves up, and unfolding moves
    // it down again. The images below move with their text. An image that starts on a folded
    // line is kept with the fold: it is not drawn while the lines are folded, and is back in its
    // place after they are unfolded.
    func testImagesMoveWithTheirTextWhenLinesAreFoldedAndUnfolded() {
        let screen = makeScreen()
        feed(screen, put(1309, row: 3) + put(1310, row: 10, column: 5))
        XCTAssertEqual(drawn(screen), [image(1309, rows: 3...4), image(1310, rows: 10...11, column: 5)])
        // Rows 2 to 5 (absolute lines 1 to 4) become one line.
        let range = NSRange(location: 1, length: 3)
        screen.foldAbsLineRange(range)
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(drawn(screen), [image(1310, rows: 7...8, column: 5)])
        screen.removeFolds(in: range, completion: nil)
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(drawn(screen), [image(1309, rows: 3...4), image(1310, rows: 10...11, column: 5)])
    }

    // An image that starts on a folded line and ends below the fold is kept with the fold, rather
    // than sliding up over the lines above it. An image that starts above the fold stays on its
    // first line.
    func testImagesCrossingTheEdgesOfAFoldGoWithTheirFirstLine() {
        let screen = makeScreen()
        feed(screen, put(1315, row: 5, extraKeys: ",c=4,r=4") + put(1316, row: 1, column: 10, extraKeys: ",c=4,r=3"))
        XCTAssertEqual(drawn(screen), [image(1315, rows: 5...8), image(1316, rows: 1...3, column: 10)])
        let range = NSRange(location: 1, length: 3)
        screen.foldAbsLineRange(range)
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(drawn(screen), [image(1316, rows: 1...3, column: 10)])
        screen.removeFolds(in: range, completion: nil)
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(drawn(screen), [image(1315, rows: 5...8), image(1316, rows: 1...3, column: 10)])
    }

    // Moves the cursor to a 1-based row and transmits and displays a 4x2-cell image with no id
    // there, without moving the cursor and without a reply.
    private func putWithoutId(row: Int) -> String {
        return "\u{1b}[\(row);1H" + kitty("a=T,f=32,s=56,v=68,C=1,q=2", payload: Self.fourByTwo)
    }

    // A pixel of opaque white in RGBA, base64 encoded.
    private static let onePixel = Data([255, 255, 255, 255]).base64EncodedString()

    private func fold(_ screen: VT100Screen, _ range: NSRange) {
        screen.foldAbsLineRange(range)
        screen.waitForQueuedTokensForTesting()
    }

    private func unfold(_ screen: VT100Screen, _ range: NSRange) {
        screen.removeFolds(in: range, completion: nil)
        screen.waitForQueuedTokensForTesting()
    }

    // An image with no id whose only placement is held by a fold is not freed by ED 2, which
    // frees the images left with no placements; after unfolding it is drawn on its rows, which
    // moved into the scrollback with their text.
    func testFoldKeepsAnImageWithNoIdAcrossEraseDisplay() {
        let screen = makeScreen()
        feed(screen, (1...8).map { "line \($0)" }.joined(separator: "\r\n") + putWithoutId(row: 3))
        let range = NSRange(location: 1, length: 3)
        fold(screen, range)
        feed(screen, "\u{1b}[2J")
        unfold(screen, range)
        // The image was put on absolute line 2.
        let top = screenTop(screen)
        XCTAssertEqual(drawn(screen), [image(0, rows: (2 - top + 1)...(3 - top + 1))])
    }

    // The same across a query and across the start of a new transmission, each of which frees the
    // images with no id and no placements.
    func testFoldKeepsAnImageWithNoIdAcrossAQueryAndATransmission() {
        for sequence in [kitty("a=q,i=50,f=32,s=1,v=1", payload: Self.onePixel),
                         kitty("a=t,i=51,f=32,s=1,v=1,q=2", payload: Self.onePixel)] {
            let screen = makeScreen()
            feed(screen, putWithoutId(row: 3))
            let range = NSRange(location: 1, length: 3)
            fold(screen, range)
            feed(screen, sequence)
            unfold(screen, range)
            XCTAssertEqual(drawn(screen), [image(0, rows: 3...4)], sequence)
        }
    }

    // While a fold holds an image's placement the image stays in the store. When the fold's mark
    // is removed for good without being unfolded (here, by clearing the scrollback that holds
    // it), the image is freed during that clear, as an image with no id and no placements is.
    func testImageHeldByAFoldIsReleasedWithTheFold() {
        let screen = makeScreen { config in
            config.clearScrollbackAllowed = true
        }
        feed(screen, putWithoutId(row: 3))
        fold(screen, NSRange(location: 1, length: 3))
        feed(screen, kitty("a=t,i=61,f=32,s=1,v=1,q=2", payload: Self.onePixel))
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.storedImageCount, 2, "the fold holds the image")
        }
        feed(screen, "\u{1b}[20;1H" + String(repeating: "\n", count: 30) + "\u{1b}[3J")
        feed(screen, kitty("a=t,i=62,f=32,s=1,v=1,q=2", payload: Self.onePixel))
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.storedImageCount, 2, "images 61 and 62")
        }
    }

    // A placement put back by unfolding has its offsets limited to the cell size at that time,
    // as every placement's offsets are when the cell size changes, so the smaller offsets stay
    // after the font gets larger again.
    func testUnfoldedPlacementHasItsOffsetsLimitedToTheCellSize() {
        let screen = makeScreen()
        func setCellSize(_ cellSize: NSSize) {
            let config = makeConfig(cellSize: cellSize, maxScrollbackLines: 1000) { _ in }
            inspect(screen) { mutableState in
                mutableState.setConfig(config)
            }
        }
        feed(screen, put(1318, row: 3, extraKeys: ",X=10,Y=20"))
        let range = NSRange(location: 1, length: 3)
        fold(screen, range)
        setCellSize(NSSize(width: 7, height: 17))
        unfold(screen, range)
        setCellSize(Self.cellSize)
        inspect(screen) { mutableState in
            // Absolute line 2 at 34 pixels a line, plus the Y offset limited to 16.
            XCTAssertEqual(mutableState.kittyImageDraws.first?.destinationFrame.origin, NSPoint(x: 6, y: 84))
        }
    }

    // A fold on the main screen that reaches onto the screen leaves the hidden alternate
    // screen's images where they are on that screen.
    func testFoldReachingTheScreenLeavesTheHiddenAlternateScreensImages() {
        let screen = makeScreen()
        feed(screen, String(repeating: "x\r\n", count: 30))
        feed(screen, "\u{1b}[?47h" + put(1317, row: 1) + "\u{1b}[?47l")
        let range = NSRange(location: 5, length: 10)
        screen.foldAbsLineRange(range)
        screen.waitForQueuedTokensForTesting()
        feed(screen, "\u{1b}[?47h")
        XCTAssertEqual(drawn(screen), [image(1317, rows: 1...2)])
    }

    // A delete command that selects by image also deletes the placements of that image that a
    // fold holds, so they do not come back when the lines are unfolded. The uppercase letters
    // also free the image at once, since its only placements were the held ones.
    func testDeleteByImageReachesPlacementsHeldByAFold() {
        let cases: [(letter: String, imageKeys: String, deleteKeys: String)] = [
            ("i", "i=1402", "i=1402"),
            ("I", "i=1402", "i=1402"),
            ("n", "I=7", "I=7"),
            ("N", "I=7", "I=7"),
            ("r", "i=1402", "x=1400,y=1410"),
            ("R", "i=1402", "x=1400,y=1410"),
        ]
        for testCase in cases {
            let screen = makeScreen()
            feed(screen, "\u{1b}[3;1H" + kitty("a=T,f=32,s=56,v=68,\(testCase.imageKeys),C=1,q=2",
                                                payload: Self.fourByTwo))
            let range = NSRange(location: 1, length: 3)
            fold(screen, range)
            feed(screen, kitty("a=d,d=\(testCase.letter),\(testCase.deleteKeys)"))
            if testCase.letter.uppercased() == testCase.letter {
                inspect(screen) { mutableState in
                    XCTAssertEqual(mutableState.kittyImageController.storedImageCount, 0, "d=\(testCase.letter)")
                }
            }
            unfold(screen, range)
            XCTAssertEqual(drawn(screen), [], "d=\(testCase.letter)")
        }
    }

    // kitty's delete by column (d=x) and by z-index (d=z) test no row, so they select a
    // placement wherever its rows are; they also delete the placements a fold holds. The
    // uppercase letters free the image, whose only placement was the held one.
    func testDeleteByColumnOrZIndexReachesPlacementsHeldByAFold() {
        for (letter, keys) in [("x", "x=2"), ("X", "x=2"), ("z", "z=0"), ("Z", "z=0")] {
            let screen = makeScreen()
            feed(screen, put(1408, row: 3))
            let range = NSRange(location: 1, length: 3)
            fold(screen, range)
            feed(screen, kitty("a=d,d=\(letter),\(keys)"))
            if letter.uppercased() == letter {
                inspect(screen) { mutableState in
                    XCTAssertEqual(mutableState.kittyImageController.storedImageCount, 0, "d=\(letter)")
                }
            }
            unfold(screen, range)
            XCTAssertEqual(drawn(screen), [], "d=\(letter)")
        }
    }

    // A put with the image id and placement id of a placement that a fold holds replaces that
    // placement, as a put replaces a stored placement with the same ids in kitty, so after
    // unfolding there is one placement, the new one.
    func testPutReplacingAHeldPlacementLeavesOnePlacement() {
        let screen = makeScreen()
        feed(screen, put(1409, row: 3, extraKeys: ",p=1"))
        let range = NSRange(location: 1, length: 3)
        fold(screen, range)
        feed(screen, "\u{1b}[10;1H" + kitty("a=p,i=1409,p=1,C=1,q=2"))
        unfold(screen, range)
        XCTAssertEqual(drawn(screen), [image(1409, rows: 13...14)])
    }

    // While the main screen is shown, folding and then unfolding lines of the scrollback above
    // an alternate screen image that is in the scrollback moves that image with its text, once
    // each time, so it ends where it started.
    func testFoldAndUnfoldMoveTheHiddenScreensScrollbackImageOnce() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = true
        }
        feed(screen, String(repeating: "x\r\n", count: 30))
        feed(screen, "\u{1b}[?1049h" + put(1403, row: 1) + "\u{1b}[20;1H\n\n\n" + "\u{1b}[?1049l")
        XCTAssertEqual(drawn(screen), [image(1403, rows: -2...(-1))])
        let range = NSRange(location: 1, length: 3)
        fold(screen, range)
        XCTAssertEqual(drawn(screen), [image(1403, rows: -2...(-1))], "folded")
        unfold(screen, range)
        XCTAssertEqual(drawn(screen), [image(1403, rows: -2...(-1))], "unfolded")
    }

    // An image put on the line that stands for folded lines stays on that line, which becomes
    // the first of the restored lines, when they are unfolded.
    func testImagePutOnAFoldLineSurvivesUnfolding() {
        let screen = makeScreen()
        let range = NSRange(location: 1, length: 3)
        fold(screen, range)
        // CUU reaches the fold's row without saving the screen above the fold, as CUP would.
        feed(screen, "\u{1b}[20;1H\u{1b}[18A" + kitty("a=T,f=32,s=56,v=68,i=1404,C=1,q=2", payload: Self.fourByTwo))
        XCTAssertEqual(drawn(screen), [image(1404, rows: 2...3)])
        unfold(screen, range)
        XCTAssertEqual(drawn(screen), [image(1404, rows: 2...3)])
    }

    // A fold inside the lines of another fold holds its own placements. When the outer fold is
    // removed for good, the inner fold's images are released with it, at once.
    func testImageHeldByANestedFoldIsReleasedWithTheOuterFold() {
        let screen = makeScreen { config in
            config.clearScrollbackAllowed = true
        }
        feed(screen, (1...8).map { "line \($0)" }.joined(separator: "\r\n") + putWithoutId(row: 4))
        fold(screen, NSRange(location: 3, length: 1))
        fold(screen, NSRange(location: 1, length: 4))
        feed(screen, kitty("a=t,i=61,f=32,s=1,v=1,q=2", payload: Self.onePixel))
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.storedImageCount, 2, "the inner fold holds the image")
        }
        feed(screen, "\u{1b}[20;1H" + String(repeating: "\n", count: 30) + "\u{1b}[3J")
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.storedImageCount, 1, "only image 61")
        }
    }

    // A placement held by a fold is let go when its image leaves the store, because it could
    // never be put back, so it no longer keeps the image's bitmap in memory: here after a new
    // transmission under the image's id, and after the store is cleared.
    func testHeldPlacementIsDroppedWhenItsImageLeavesTheStore() {
        for retransmit in [true, false] {
            let screen = makeScreen()
            feed(screen, put(1405, row: 3))
            fold(screen, NSRange(location: 1, length: 3))
            inspect(screen) { mutableState in
                XCTAssertEqual(mutableState.kittyImageController.heldPlacementCount, 1)
            }
            if retransmit {
                feed(screen, kitty("a=t,i=1405,f=32,s=1,v=1,q=2", payload: Self.onePixel))
            } else {
                inspect(screen) { mutableState in
                    mutableState.kittyImageController.clear()
                }
            }
            inspect(screen) { mutableState in
                XCTAssertEqual(mutableState.kittyImageController.heldPlacementCount, 0, "retransmit=\(retransmit)")
            }
        }
    }

    // A placement positioned relative to a placement that a fold holds is not drawn while its
    // parent is folded away, and is drawn beside its parent again after unfolding.
    func testPlacementRelativeToAHeldPlacementComesBackOnUnfolding() {
        let screen = makeScreen()
        feed(screen, kitty("a=t,f=32,s=56,v=68,i=1407,q=2", payload: Self.fourByTwo))
        feed(screen, put(1406, row: 3, extraKeys: ",p=1"))
        feed(screen, "\u{1b}[10;1H" + kitty("a=p,i=1407,p=2,P=1406,Q=1,H=10,V=0,C=1,q=2"))
        func sortedDrawn() -> [Drawn] {
            return drawn(screen).sorted { $0.imageID < $1.imageID }
        }
        let expected = [image(1406, rows: 3...4), image(1407, rows: 3...4, column: 11)]
        XCTAssertEqual(sortedDrawn(), expected)
        let range = NSRange(location: 1, length: 3)
        fold(screen, range)
        XCTAssertEqual(sortedDrawn(), [])
        unfold(screen, range)
        XCTAssertEqual(sortedDrawn(), expected)
    }

    // A 25-row image on the first row of a 20-row alternate screen that saves no lines extends
    // below the screen. Two line feeds at the bottom move it up two rows, as in kitty, and the
    // rows that leave the top are clipped, so rows 1-23 remain.
    func testTallImageOnTheFirstRowScrollsInAlternateScreenWithoutSaving() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = false
        }
        feed(screen, "\u{1b}[?1049h" + put(1240, row: 1, extraKeys: ",c=4,r=25") + "\u{1b}[20;1H\n\n")
        XCTAssertEqual(drawn(screen), [image(1240, rows: 1...23)])
    }

    // A 30-row image put on row 4 keeps moving up with each line feed after it reaches the top
    // row: five line feeds leave rows 1-28.
    func testTallImageKeepsScrollingAfterReachingTheTopOfTheAlternateScreen() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = false
        }
        feed(screen, "\u{1b}[?1049h" + put(1241, row: 4, extraKeys: ",c=4,r=30") + "\u{1b}[20;1H\n\n\n\n\n")
        XCTAssertEqual(drawn(screen), [image(1241, rows: 1...28)])
    }

    // While the alternate screen is shown, a main screen image that crosses the screen's top is
    // drawn in the scrollback by its rows above the top, beside their text: here the top half of
    // a ten-row image.
    func testMainScreenImageCrossingTheTopIsDrawnByItsRowsAboveIt() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = false
        }
        feed(screen, put(1242, row: 1, extraKeys: ",c=4,r=10") + "\u{1b}[20;1H\n\n\n\n\n")
        feed(screen, "\u{1b}[?1049h")
        XCTAssertEqual(drawn(screen), [image(1242, rows: -4...0)])
        inspect(screen) { mutableState in
            let draw = mutableState.kittyImageDraws.first
            XCTAssertEqual(draw?.destinationFrame, NSRect(x: 0, y: 0, width: 56, height: 170))
            // The source is measured from the bottom of the image, so its top half starts at 34.
            XCTAssertEqual(draw?.sourceFrame, NSRect(x: 0, y: 34, width: 56, height: 34))
        }
    }

    // When the cell size is momentarily empty while the alternate screen is shown, the main
    // screen's placements cannot be moved then, and are moved by the whole change later.
    func testHiddenScreenCatchesUpAfterAnEmptyCellSize() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = true
        }
        func setCellSize(_ cellSize: NSSize) {
            let config = makeConfig(cellSize: cellSize, maxScrollbackLines: 1000) { config in
                config.saveToScrollbackInAlternateScreen = true
            }
            inspect(screen) { mutableState in
                mutableState.setConfig(config)
            }
        }
        feed(screen, put(1243, row: 3, column: 3) + "\u{1b}[?1049h")
        setCellSize(.zero)
        feed(screen, "\u{1b}[20;1H\n\n\n\n\n")
        setCellSize(Self.cellSize)
        feed(screen, "\u{1b}[?1049l")
        XCTAssertEqual(drawn(screen), [image(1243, rows: 3...4, column: 3)])
    }

    // Guards that the main screen's image stays on its rows when ED 3 erases the scrollback while
    // the alternate screen is shown.
    // ED 3 in the alternate screen erases the shared scrollback; the main screen's text stays on
    // its rows, and so does its image when the main screen is shown again.
    func testClearScrollbackInAlternateScreenKeepsMainPlacementOnItsRows() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = true
            config.clearScrollbackAllowed = true
        }
        feed(screen, put(1244, row: 3, column: 3))
        feed(screen, "\u{1b}[?1049h\u{1b}[20;1H" + String(repeating: "\n", count: 30) + "\u{1b}[3J\u{1b}[?1049l")
        XCTAssertEqual(drawn(screen), [image(1244, rows: 3...4, column: 3)])
    }

    // Guards that the main screen's image stays on its rows when the scrollback is cleared from a
    // line to the end while the alternate screen is shown.
    // Clearing from a line in the scrollback to the end while the alternate screen is shown
    // removes scrollback lines; the main screen's image stays on its rows.
    func testClearFromLineToEndInAlternateScreenKeepsMainPlacementOnItsRows() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = true
        }
        feed(screen, put(1245, row: 3, column: 3))
        feed(screen, "\u{1b}[?1049h\u{1b}[20;1H" + String(repeating: "alt\r\n", count: 30))
        inspect(screen) { mutableState in
            let top = Int64(mutableState.numberOfScrollbackLines) + mutableState.cumulativeScrollbackOverflow
            mutableState.clearFromAbsoluteLine(toEnd: top - 10)
        }
        feed(screen, "\u{1b}[?1049l")
        XCTAssertEqual(drawn(screen), [image(1245, rows: 3...4, column: 3)])
    }

    // Guards that the hidden alternate screen's image stays on its rows when the composer brings
    // lines back from the scrollback while the main screen is shown.
    // When the composer brings lines back from the scrollback while the main screen is shown, the
    // hidden alternate screen (mode 47) keeps its text on its rows, and its image with it.
    func testComposerPoppingScrollbackKeepsHiddenAlternatePlacementOnItsRows() {
        let screen = makeScreen()
        feed(screen, "\u{1b}[?47h" + put(1246, row: 5) + "\u{1b}[?47l")
        feed(screen, String(repeating: "line\r\n", count: 30) + "\u{1b}[1;1H\u{1b}[J")
        let config = makeConfig(maxScrollbackLines: 1000) { config in
            config.useLineStyleMarks = true
            config.desiredComposerRows = 5
        }
        inspect(screen) { mutableState in
            mutableState.setConfig(config)
        }
        feed(screen, "\u{1b}[?47h")
        XCTAssertEqual(drawn(screen), [image(1246, rows: 5...6)])
    }

    // MARK: - Cost of scrolling

    // A guard that passes with or without this change: scrolling the whole screen into the
    // scrollback, and scrolling a region when no placement could move, do no work on the
    // placements, and a region scroll that moves no placement does not rebuild the draws.
    func testScrollingDoesNoPlacementWorkWhenNothingCanMove() {
        let screen = makeScreen()
        feed(screen, put(1230, row: 12))
        var buildsBefore = 0
        inspect(screen) { mutableState in
            _ = mutableState.kittyImageDraws
            buildsBefore = mutableState.kittyImageController.drawsBuildCount
        }
        feed(screen, "\u{1b}[20;1H" + String(repeating: "\n", count: 50))
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.scrollCallCount, 0)
        }
        feed(screen, "\u{1b}[3;8r\u{1b}[8;1H" + String(repeating: "\n", count: 50) + "\u{1b}[r")
        inspect(screen) { mutableState in
            _ = mutableState.kittyImageDraws
            XCTAssertEqual(mutableState.kittyImageController.drawsBuildCount, buildsBefore)
        }

        let empty = makeScreen()
        feed(empty, kitty("a=t,f=32,s=56,v=68,i=1231,q=2", payload: Self.fourByTwo))
        feed(empty, kitty("a=p,i=1231,U=1,q=2"))
        feed(empty, "\u{1b}[3;8r\u{1b}[8;1H" + String(repeating: "\n", count: 50) + "\u{1b}[2T\u{1b}[3;1H\u{1b}M")
        inspect(empty) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.scrollCallCount, 0)
        }
    }

    // MARK: - Cell size changes

    private func setCellSize(_ screen: VT100Screen, _ cellSize: NSSize, scale: CGFloat = 1) {
        let config = makeConfig(cellSize: cellSize, scale: scale, maxScrollbackLines: 1000) { _ in }
        inspect(screen) { mutableState in
            mutableState.setConfig(config)
        }
    }

    private func frames(_ screen: VT100Screen) -> [UInt32: NSRect] {
        var result = [UInt32: NSRect]()
        inspect(screen) { mutableState in
            for draw in mutableState.kittyImageDraws where !draw.virtual {
                result[draw.imageID] = draw.destinationFrame
            }
        }
        return result
    }

    // As kitty does, a cell size change redraws direct placements at once at the same cell: one
    // with c and r fills those cells, and one without keeps its size in pixels. A virtual
    // placement is drawn by its placeholders and keeps its size in cells.
    func testCellSizeChangeRedrawsPlacementsAtTheirCells() {
        let screen = makeScreen()
        feed(screen, put(1901, row: 3, column: 5, extraKeys: ",c=4,r=2"))
        feed(screen, put(1902, row: 10, column: 5))
        feed(screen, kitty("a=p,i=1902,U=1,c=3,r=1,q=2"))
        XCTAssertEqual(frames(screen), [1901: NSRect(x: 56, y: 68, width: 56, height: 68),
                                        1902: NSRect(x: 56, y: 306, width: 56, height: 68)])
        setCellSize(screen, NSSize(width: 21, height: 51))
        XCTAssertEqual(frames(screen), [1901: NSRect(x: 84, y: 102, width: 84, height: 102),
                                        1902: NSRect(x: 84, y: 459, width: 56, height: 68)])
        inspect(screen) { mutableState in
            let virtual = mutableState.kittyImageDraws.filter { $0.virtual }
            XCTAssertEqual(virtual.count, 1)
            XCTAssertEqual(virtual.first?.imageID, 1902)
            XCTAssertEqual(virtual.first?.placementSize.width, 3)
            XCTAssertEqual(virtual.first?.placementSize.height, 1)
        }
    }

    // A change of the display's scale changes the cell size in pixels in the same way.
    func testBackingScaleChangeRedrawsPlacementsAtTheirCells() {
        let screen = makeScreen()
        feed(screen, put(1903, row: 3, column: 5, extraKeys: ",c=4,r=2"))
        feed(screen, put(1904, row: 10, column: 5))
        _ = frames(screen)
        setCellSize(screen, Self.cellSize, scale: 2)
        XCTAssertEqual(frames(screen), [1903: NSRect(x: 112, y: 136, width: 112, height: 136),
                                        1904: NSRect(x: 112, y: 612, width: 56, height: 68)])
    }

    // MARK: - Saving the screen when a command moves the cursor above its output

    // With shell integration, a command whose first move puts the cursor above the start of its
    // output, before it has drawn anything, has the screen moved into the scrollback first so the
    // text there is kept. These tests cover how that interacts with kitty images.

    // The shell printed a prompt and the command typed at it, and the command is now running: its
    // output starts on row 2.
    private static let promptAndRunningCommand =
        "\u{1b}]133;A\u{07}user@vm ~ % \u{1b}]133;B\u{07}python3 case.py\r\n\u{1b}]133;C\u{07}"

    // The 1-based screen row of the line that contains `text`, counting rows above the screen as
    // zero or negative, or nil if no line contains it.
    private func row(of text: String, in screen: VT100Screen) -> Int64? {
        let scrollback = screen.numberOfScrollbackLines()
        for line in 0..<(scrollback + screen.height())
        where screen.screenCharArray(forLine: line).stringValueIncludingEmbeddedNulls.contains(text) {
            return Int64(line) - Int64(scrollback) + 1
        }
        return nil
    }

    // An image the command shows is output it has drawn, so when the command then moves the
    // cursor to the top of the screen the screen stays where it is and the image stays on the
    // rows where it was put, as in kitty.
    func testImageShownAsACommandsFirstOutputStaysOnItsRowsWhenTheCursorMovesUp() {
        let screen = makeScreen()
        feed(screen, Self.promptAndRunningCommand)
        feed(screen, put(1301, row: 10, column: 3))
        feed(screen, "\u{1b}7\u{1b}[1;30H\u{1b}8")
        XCTAssertEqual(drawn(screen), [image(1301, rows: 10...11, column: 3)])
        XCTAssertEqual(row(of: "user@vm", in: screen), 1)
    }

    // Transmitting an image draws nothing, so the screen is still saved when the command then
    // moves the cursor to the top of the screen, but saving it frees no image: a later put of the
    // image succeeds, as in kitty, where moving the cursor never frees an image.
    func testSavingTheScreenKeepsAnImageTransmittedButNotShown() {
        let screen = makeScreen()
        feed(screen, Self.promptAndRunningCommand)
        feed(screen, kitty("a=t,f=32,s=56,v=68,i=1302,q=2", payload: Self.fourByTwo))
        feed(screen, "\u{1b}[1;1Habc")
        XCTAssertEqual(row(of: "user@vm", in: screen), 0)
        XCTAssertEqual(row(of: "abc", in: screen), 1)
        XCTAssertEqual(putReply(screen, 1302), ok(1302))
    }

    // An image transmitted by an earlier command is still there when the next command's first
    // move takes the cursor above its output, so that command can put it.
    func testSavingTheScreenKeepsAnImageTransmittedByAnEarlierCommand() {
        let screen = makeScreen()
        feed(screen, Self.promptAndRunningCommand)
        feed(screen, kitty("a=t,f=32,s=56,v=68,i=1303,q=2", payload: Self.fourByTwo))
        feed(screen, "\u{1b}]133;D;0\u{07}" + Self.promptAndRunningCommand)
        feed(screen, "\u{1b}[1;1H")
        XCTAssertEqual(putReply(screen, 1303), ok(1303))
    }

    // An image shown as a command's first output stays on its rows when the command moves the
    // cursor to the top of the screen, and later line feeds carry it into the scrollback with its
    // rows, where it is still stored.
    func testImageShownAsACommandsFirstOutputScrollsIntoTheScrollbackWithLineFeeds() {
        let screen = makeScreen()
        feed(screen, Self.promptAndRunningCommand)
        feed(screen, put(1304, row: 10, column: 3))
        feed(screen, "\u{1b}7\u{1b}[1;30H\u{1b}8")
        XCTAssertEqual(drawn(screen), [image(1304, rows: 10...11, column: 3)])
        feed(screen, "\u{1b}[20;1H" + String(repeating: "\n", count: 50))
        XCTAssertEqual(drawn(screen), [image(1304, rows: -40...(-39), column: 3)])
        XCTAssertEqual(putReply(screen, 1304), ok(1304))
    }

    // An image shown by an earlier command that reaches below the screen's last row cannot move
    // into the scrollback whole when the next command's first move takes the cursor above its
    // output, because at most a screen's worth of rows moves. Rather than leave its lower rows on
    // the erased screen, its placement is deleted, as for an erase of the screen, but the image
    // stays stored and a later put of it succeeds. The placement put before it, which moves into
    // the scrollback whole, stays there.
    func testSavingTheScreenDeletesAPlacementReachingBelowTheScreenButKeepsItsImage() {
        let screen = makeScreen()
        feed(screen, Self.promptAndRunningCommand)
        feed(screen, put(1307, row: 3, column: 3))
        feed(screen, put(1305, row: 19, column: 3, extraKeys: ",r=8") + "\r\n")
        feed(screen, "\u{1b}]133;D;0\u{07}" + Self.promptAndRunningCommand)
        XCTAssertEqual(drawn(screen), [image(1307, rows: 2...3, column: 3),
                                       image(1305, rows: 18...25, column: 3)])
        feed(screen, "\u{1b}[1;1H")
        XCTAssertEqual(drawn(screen), [image(1307, rows: -18...(-17), column: 3)])
        XCTAssertEqual(putReply(screen, 1305), ok(1305))
    }

    // A virtual placement draws nothing until its placeholder characters are printed, so making
    // one is not output: the command's first move above its output still saves the screen. The
    // virtual placement and its image are kept.
    func testVirtualPlacementDoesNotCountAsOutputWhenSavingTheScreen() {
        let screen = makeScreen()
        feed(screen, Self.promptAndRunningCommand)
        feed(screen, kitty("a=T,f=32,s=56,v=68,i=1306,U=1,c=4,r=2,q=2", payload: Self.fourByTwo))
        feed(screen, "\u{1b}[1;1Habc")
        XCTAssertEqual(row(of: "python3 case.py", in: screen), 0)
        XCTAssertEqual(row(of: "abc", in: screen), 1)
        XCTAssertEqual(putReply(screen, 1306), ok(1306))
    }

    // Command 1 shows an image at row 19 of the 20-row screen with `keys`, and the next prompt and
    // command go on rows 18 and 19, so nothing scrolls. Command 2 then moves the cursor to the top
    // of the screen before printing, which saves the whole screen into the scrollback.
    private func saveScreenAfterImageAtRow19(_ screen: VT100Screen, keys: String) {
        feed(screen, Self.promptAndRunningCommand)
        feed(screen, "\u{1b}[19;3H" + kitty(keys, payload: Self.fourByTwo))
        feed(screen, "\u{1b}[18;1H\u{1b}]133;D;0\u{07}" + Self.promptAndRunningCommand)
        feed(screen, "\u{1b}[1;1H")
    }

    // A placement whose last row is the screen's last row moves into the scrollback whole and is
    // kept there.
    func testSavingTheScreenKeepsAPlacementEndingOnTheLastRow() {
        let screen = makeScreen()
        saveScreenAfterImageAtRow19(screen, keys: "a=T,f=32,s=56,v=68,i=1308,C=1,q=2")
        XCTAssertEqual(drawn(screen), [image(1308, rows: -1...0, column: 3)])
        XCTAssertEqual(putReply(screen, 1308), ok(1308))
    }

    // A placement that reaches one row below the screen cannot move into the scrollback whole, so
    // it is deleted, and its image, which has an id, stays stored.
    func testSavingTheScreenDeletesAPlacementReachingOneRowBelowTheScreen() {
        let screen = makeScreen()
        saveScreenAfterImageAtRow19(screen, keys: "a=T,f=32,s=56,v=68,i=1309,C=1,q=2,r=3")
        XCTAssertEqual(drawn(screen), [])
        XCTAssertEqual(putReply(screen, 1309), ok(1309))
    }

    // An image sent without an id cannot be named again, so when its only placement is deleted
    // because it reaches below the screen, the image is freed too, as kitty frees an image with no
    // id once nothing refers to it.
    func testSavingTheScreenFreesAnImageWithoutAnIdWhosePlacementIsDeleted() {
        let screen = makeScreen()
        feed(screen, Self.promptAndRunningCommand)
        feed(screen, "\u{1b}[19;3H" + kitty("a=T,f=32,s=56,v=68,C=1,q=2,r=3", payload: Self.fourByTwo))
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.storedImageCount, 1)
        }
        feed(screen, "\u{1b}[18;1H\u{1b}]133;D;0\u{07}" + Self.promptAndRunningCommand)
        feed(screen, "\u{1b}[1;1H")
        XCTAssertEqual(drawn(screen), [])
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.storedImageCount, 0)
        }
    }

    // Without shell integration, moving the cursor above a fold on the screen moves the fold and
    // the rows above it into the scrollback. Lines 3 to 5 are folded into row 3, then an image is
    // put on the fold's row with `keys` and another, 1322, on row 12, below the fold. The cursor
    // reaches the fold's row with CUU, which does not save the screen, unlike CUP.
    private func moveCursorAboveFoldWithImageOnIt(_ screen: VT100Screen, keys: String) {
        feed(screen, (1...16).map { "line \($0)" }.joined(separator: "\r\n"))
        fold(screen, NSRange(location: 2, length: 2))
        feed(screen, "\u{1b}[20;1H\u{1b}[17A" + kitty(keys, payload: Self.fourByTwo) + put(1322, row: 12))
        feed(screen, "\u{1b}[H")
    }

    // An image that starts on the fold's row and reaches below it goes into the scrollback whole
    // with the fold, so the rows below the image move up too. The image wholly below the fold
    // stays beside its text.
    func testSavingTheScreenAboveAFoldMovesAnImageStartingOnTheFoldIntoTheScrollbackWhole() {
        let screen = makeScreen()
        moveCursorAboveFoldWithImageOnIt(screen, keys: "a=T,f=32,s=56,v=68,i=1320,C=1,q=2,r=4")
        XCTAssertEqual(drawn(screen), [image(1320, rows: -3...0), image(1322, rows: 6...7)])
        XCTAssertEqual(row(of: "line 9", in: screen), 1)
    }

    // An image on the fold's row that is taller than the screen cannot go into the scrollback
    // whole, since at most a screen's worth of rows moves, so its placement is deleted, as when the
    // screen is saved above a command's output, and its image, which has an id, stays stored.
    func testSavingTheScreenAboveAFoldDeletesAnImageTallerThanTheScreenStartingOnTheFold() {
        let screen = makeScreen()
        moveCursorAboveFoldWithImageOnIt(screen, keys: "a=T,f=32,s=56,v=68,i=1321,C=1,q=2,r=25")
        XCTAssertEqual(drawn(screen), [image(1322, rows: -8...(-7))])
        XCTAssertEqual(putReply(screen, 1321), ok(1321))
    }

    // MARK: - Width changes

    // Transmits and displays a 4x2-cell image at the cursor without moving it and without a reply.
    private func putHere(_ id: Int) -> String {
        return kitty("a=T,f=32,s=56,v=68,i=\(id),C=1,q=2", payload: Self.fourByTwo)
    }

    // `count` lines of 30 characters, each ending in a newline, so that each takes two rows on a
    // screen 20 columns wide.
    private func longLines(_ count: Int, label: String) -> String {
        return (0..<count).map { i in
            let text = "\(label) \(i)"
            return text + String(repeating: ".", count: 30 - text.count) + "\r\n"
        }.joined()
    }

    // Making the window narrower rewraps the lines into more rows, which moves the screen's top
    // down the scrollback, and making it wider again moves it back. As kitty's grman_resize does
    // when the width changes, images keep their place relative to the screen: an image on the
    // screen keeps its rows and one in the scrollback its distance above the screen.
    func testImagesKeepTheirPlaceOnTheScreenWhenTheWidthChanges() {
        let screen = makeScreen()
        feed(screen, longLines(25, label: "history") + "before\r\n" + putHere(1401) + "\n\n\n" +
             longLines(3, label: "middle") + "second\r\n" + "\u{1b}[5C" + putHere(1402) + "\n\n\nend\r\n" +
             longLines(12, label: "after"))
        let before = drawn(screen)
        XCTAssertEqual(before.count, 2)
        XCTAssertLessThan(before[0].lastRow, 1, "the first image is in the scrollback")
        XCTAssertGreaterThan(before[1].firstRow, 0, "the second image is on the screen")
        XCTAssertEqual(before[1].firstColumn, 6)
        let top = screenTop(screen)
        screen.size = VT100GridSizeMake(20, 20)
        XCTAssertGreaterThan(screenTop(screen), top, "the screen's top moved")
        XCTAssertEqual(drawn(screen), before, "narrower")
        screen.size = VT100GridSizeMake(40, 20)
        XCTAssertEqual(drawn(screen), before, "wider again")
    }

    // While the alternate screen is shown, a width change rewraps the scrollback above it and
    // moves the screen's top. The alternate screen's image keeps its row of the screen, and the
    // main screen's image in the scrollback keeps its distance above the screen.
    func testAlternateScreenImagesKeepTheirPlaceOnTheScreenWhenTheWidthChanges() {
        let screen = makeScreen()
        feed(screen, longLines(5, label: "history") + "before\r\n" + putHere(1404) + "\n\n\n" +
             longLines(30, label: "more"))
        feed(screen, "\u{1b}[?1049h" + put(1405, row: 5))
        let before = drawn(screen)
        XCTAssertEqual(before.map(\.imageID), [1404, 1405])
        let top = screenTop(screen)
        screen.size = VT100GridSizeMake(20, 20)
        XCTAssertNotEqual(screenTop(screen), top, "the screen's top moved")
        XCTAssertEqual(drawn(screen), before)
    }

    // After leaving the alternate screen, its image in the scrollback keeps its distance above
    // the screen when the width changes, and its image on the hidden screen is on the same row
    // when that screen is shown again.
    func testHiddenAlternateScreenImagesKeepTheirPlaceWhenTheWidthChanges() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = true
        }
        feed(screen, longLines(30, label: "history"))
        feed(screen, "\u{1b}[?47h\u{1b}[20;1Halternate\r\n" + putHere(1406) + "\n\n\n" +
             longLines(25, label: "more"))
        feed(screen, put(1407, row: 5) + "\u{1b}[?47l")
        let before = drawn(screen)
        XCTAssertEqual(before.map(\.imageID), [1406])
        let top = screenTop(screen)
        screen.size = VT100GridSizeMake(20, 20)
        XCTAssertNotEqual(screenTop(screen), top, "the screen's top moved")
        XCTAssertEqual(drawn(screen), before)
        feed(screen, "\u{1b}[?47h")
        XCTAssertEqual(drawn(screen).filter { $0.imageID == 1407 }, [image(1407, rows: 5...6)])
    }
}
