//
//  KittyPlaceholderTests.swift
//  ModernTests
//
//  Kitty graphics Unicode placeholders as kitty 0.51.1 handles them. A placeholder cell is
//  U+10EEEE followed by up to three diacritics giving the image row, the image column and the
//  most significant byte of the image id; its foreground color gives the rest of the image id and
//  its underline color the placement id. kitty scans each line from left to right
//  (screen_render_line_graphics in screen.c): a cell continues the previous cell's run when it
//  is in the next column, has the same image id and placement id, and its row, column and most
//  significant byte are each absent or the same as the previous cell's (the column one more).
//  A run starting with a cell whose row or column is absent starts at row or column 0.
//
//  A virtual placement (U=1) shows its whole image in its placeholders, sized from the image when
//  it has no c or r, and placeholders naming a placement id that does not exist show nothing
//  (grman_put_cell_image in graphics.c). A placement relative to a virtual placement is drawn
//  relative to the topmost row and the leftmost column of the placeholder cells that show the
//  virtual placement, and is kept but not drawn when there are none (resolve_cell_ref).
//
//  The screen is 196x44 cells of 14x34 pixels and positions are 1-based (row, column) unless a
//  test says otherwise.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class KittyPlaceholderTests: XCTestCase {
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

    private func makeScreen() -> VT100Screen {
        let config = VT100MutableScreenConfiguration()
        config.sessionGuid = "KittyPlaceholderTests"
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
            screen.destructivelySetScreenWidth(196, height: 44, mutableState: mutableState)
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

    private func cursor(_ screen: VT100Screen) -> [Int] {
        var result = [Int]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let cursor = mutableState.currentGrid.cursor
            result = [Int(cursor.y) + 1, Int(cursor.x) + 1]
        })
        return result
    }

    // Raw RGBA pixels, base64 encoded.
    private static func rgba(width: Int, height: Int) -> String {
        return Data(repeating: 0xff, count: width * height * 4).base64EncodedString()
    }

    // Transmits an RGBA image of columns x rows cells.
    private func transmit(_ screen: VT100Screen, _ id: UInt32, columns: Int = 4, rows: Int = 2) {
        let width = 14 * columns
        let height = 34 * rows
        feed(screen, kitty("a=t,i=\(id),f=32,s=\(width),v=\(height),q=2",
                           payload: Self.rgba(width: width, height: height)))
    }

    // The first diacritics of kitty's table, by index.
    private static let diacritics: [String] = [
        "\u{0305}", "\u{030D}", "\u{030E}", "\u{0310}", "\u{0312}", "\u{033D}", "\u{033E}",
        "\u{033F}", "\u{0346}", "\u{034A}"
    ]

    // A placeholder cell's diacritics. As in kitty's own tools, a diacritic can only be given
    // when the ones before it are.
    private struct Cell {
        var row: Int?
        var column: Int?
        var msb: Int?
    }

    private func cell(_ row: Int? = nil, _ column: Int? = nil, msb: Int? = nil) -> Cell {
        return Cell(row: row, column: column, msb: msb)
    }

    private func placeholderText(_ cells: [Cell]) -> String {
        var result = ""
        for cell in cells {
            result += "\u{10EEEE}"
            if let row = cell.row {
                result += Self.diacritics[row]
                if let column = cell.column {
                    result += Self.diacritics[column]
                    if let msb = cell.msb {
                        result += Self.diacritics[msb]
                    }
                }
            }
        }
        return result
    }

    // Placeholder cells at (row, column) with the image id's low 24 bits as a 24-bit foreground
    // color and the placement id, if any, as a 256-color underline color.
    private func placeholders(_ row: Int, _ column: Int, image: UInt32, _ cells: [Cell],
                              placement: Int? = nil) -> String {
        var result = goto(row, column)
        result += "\u{1b}[38;2;\((image >> 16) & 255);\((image >> 8) & 255);\(image & 255)m"
        if let placement {
            result += "\u{1b}[58;5;\(placement)m"
        }
        return result + placeholderText(cells) + "\u{1b}[m\u{1b}[59m"
    }

    // Every cell of a rows x columns placement, with all diacritics.
    private func block(_ row: Int, _ column: Int, image: UInt32, rows: Int = 2, columns: Int = 4) -> String {
        return (0..<rows).map { r in
            placeholders(row + r, column, image: image, (0..<columns).map { cell(r, $0) })
        }.joined()
    }

    private struct Run: Equatable, CustomStringConvertible {
        // 0-based screen column.
        var column: Int
        var length: Int
        var imageColumn: Int
        var imageRow: Int
        var imageID: UInt32
        var placementID: UInt32 = 0

        var description: String {
            return "screen column \(column) x\(length) image (\(imageColumn),\(imageRow)) id \(imageID) placement \(placementID)"
        }
    }

    // The placeholder runs on 1-based screen row `row`.
    private func runs(_ screen: VT100Screen, row: Int) -> [Run] {
        var result = [Run]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let grid: VT100Grid = mutableState.currentGrid
            let line = grid.immutableScreenChars(atLineNumber: Int32(row - 1))
            let ea = iTermImmutableMetadataGetExternalAttributesIndex(grid.immutableMetadata(atLineNumber: Int32(row - 1)))
            KittyPlaceholderAnchors.enumerateRuns(inLine: line!, width: grid.size.width, externalAttributes: ea) { run in
                result.append(Run(column: Int(run.screenColumn),
                                  length: Int(run.length),
                                  imageColumn: Int(run.imageColumn),
                                  imageRow: Int(run.imageRow),
                                  imageID: run.imageID,
                                  placementID: run.placementID))
            }
        })
        return result
    }

    private func runs(_ text: String) -> [Run] {
        let screen = makeScreen()
        feed(screen, text)
        return runs(screen, row: 2)
    }

    // MARK: - Runs: worked examples

    // The image's cells are, top row, red green blue yellow and, bottom row, yellow blue green
    // red. A first cell with only a row (row 0) and two bare cells draw red green blue.
    func testFirstCellWithOnlyARowStartsAtColumnZero() {
        XCTAssertEqual(runs(placeholders(2, 2, image: 3103, [cell(0), cell(), cell()])),
                       [Run(column: 1, length: 3, imageColumn: 0, imageRow: 0, imageID: 3103)])
    }

    // Three bare cells draw red green blue: everything omitted starts at row 0, column 0.
    func testFirstCellWithNothingStartsAtRowZeroColumnZero() {
        XCTAssertEqual(runs(placeholders(2, 2, image: 3104, [cell(), cell(), cell()])),
                       [Run(column: 1, length: 3, imageColumn: 0, imageRow: 0, imageID: 3104)])
    }

    // A first cell with only row 1 and two bare cells draw yellow blue green.
    func testFirstCellWithOnlyRowOneStartsAtColumnZeroOfRowOne() {
        XCTAssertEqual(runs(placeholders(2, 2, image: 3105, [cell(1), cell(), cell()])),
                       [Run(column: 1, length: 3, imageColumn: 0, imageRow: 1, imageID: 3105)])
    }

    // A guard for the invariant that bare cells continue a run whose first cell gives everything.
    func testBareCellsContinueAFullyGivenFirstCell() {
        XCTAssertEqual(runs(placeholders(2, 2, image: 3102, [cell(0, 0), cell(), cell(), cell()])),
                       [Run(column: 1, length: 4, imageColumn: 0, imageRow: 0, imageID: 3102)])
    }

    // Two cells of image A, then a row-only cell and a bare cell of image B, draw A's red green
    // and then B's red green: a new image starts a new run at column 0.
    func testANewImageIdStartsANewRun() {
        let text = placeholders(2, 2, image: 3106, [cell(0, 0), cell()]) +
            placeholders(2, 4, image: 3107, [cell(0), cell()])
        XCTAssertEqual(runs(text),
                       [Run(column: 1, length: 2, imageColumn: 0, imageRow: 0, imageID: 3106),
                        Run(column: 3, length: 2, imageColumn: 0, imageRow: 0, imageID: 3107)])
    }

    // Row 0 for two cells, then row 1 given alone for two cells, draws red green yellow blue: a
    // different row starts a new run at column 0.
    func testADifferentRowStartsANewRunAtColumnZero() {
        XCTAssertEqual(runs(placeholders(2, 2, image: 3108, [cell(0, 0), cell(), cell(1), cell()])),
                       [Run(column: 1, length: 2, imageColumn: 0, imageRow: 0, imageID: 3108),
                        Run(column: 3, length: 2, imageColumn: 0, imageRow: 1, imageID: 3108)])
    }

    // The same image with placement 7 for two cells and then bare cells with placement 8: the
    // placement 8 run restarts at column 0.
    func testANewPlacementIdStartsANewRun() {
        let text = placeholders(2, 2, image: 3109, [cell(0, 0), cell()], placement: 7) +
            placeholders(2, 4, image: 3109, [cell(), cell()], placement: 8)
        XCTAssertEqual(runs(text),
                       [Run(column: 1, length: 2, imageColumn: 0, imageRow: 0, imageID: 3109, placementID: 7),
                        Run(column: 3, length: 2, imageColumn: 0, imageRow: 0, imageID: 3109, placementID: 8)])
    }

    // MARK: - Runs: kitty's rule

    // A guard for the invariant that a given column continues the run only when it is the
    // previous cell's column plus one.
    func testAGivenColumnContinuesOnlyWhenItIsTheNextColumn() {
        XCTAssertEqual(runs(placeholders(2, 2, image: 5, [cell(0, 0), cell(0, 1), cell(0, 3), cell(0, 4), cell(0, 4)])),
                       [Run(column: 1, length: 2, imageColumn: 0, imageRow: 0, imageID: 5),
                        Run(column: 3, length: 2, imageColumn: 3, imageRow: 0, imageID: 5),
                        Run(column: 5, length: 1, imageColumn: 4, imageRow: 0, imageID: 5)])
    }

    // A guard for the invariant that a given row equal to the previous cell's continues the run.
    func testAnEqualRowContinuesTheRun() {
        XCTAssertEqual(runs(placeholders(2, 2, image: 5, [cell(1, 2), cell(1), cell(1, 4)])),
                       [Run(column: 1, length: 3, imageColumn: 2, imageRow: 1, imageID: 5)])
    }

    // A guard for the invariant that the most significant byte continues to bare cells and a
    // cell repeating it continues the run, while a different one starts a new run even in the
    // next column.
    func testTheMostSignificantByteMustBeAbsentOrEqual() {
        XCTAssertEqual(runs(placeholders(2, 2, image: 5, [cell(0, 0, msb: 1), cell(), cell(0, 2, msb: 1), cell(0, 3, msb: 2)])),
                       [Run(column: 1, length: 3, imageColumn: 0, imageRow: 0, imageID: 0x0100_0005),
                        Run(column: 4, length: 1, imageColumn: 3, imageRow: 0, imageID: 0x0200_0005)])
    }

    // A cell that is not a placeholder ends the run, so a bare cell after it starts again at
    // column 0.
    func testACellThatIsNotAPlaceholderEndsTheRun() {
        let text = placeholders(2, 2, image: 5, [cell(0, 0)]) + "x" + placeholders(2, 4, image: 5, [cell()])
        XCTAssertEqual(runs(text),
                       [Run(column: 1, length: 1, imageColumn: 0, imageRow: 0, imageID: 5),
                        Run(column: 3, length: 1, imageColumn: 0, imageRow: 0, imageID: 5)])
    }

    // A wide character and a character with a combining mark between placeholders each end the
    // run.
    func testWideAndCombiningCharactersEndTheRun() {
        let text = placeholders(2, 2, image: 5, [cell(0, 1)]) + "\u{FF21}" +
            placeholders(2, 5, image: 5, [cell()]) + "e\u{0301}" +
            placeholders(2, 7, image: 5, [cell(), cell()])
        XCTAssertEqual(runs(text),
                       [Run(column: 1, length: 1, imageColumn: 1, imageRow: 0, imageID: 5),
                        Run(column: 4, length: 1, imageColumn: 0, imageRow: 0, imageID: 5),
                        Run(column: 6, length: 2, imageColumn: 0, imageRow: 0, imageID: 5)])
    }

    // A run can reach the last column, and runs never continue onto the next line: a bare cell
    // at the start of the next line starts at row 0, column 0.
    func testRunsReachTheLastColumnAndNeverCrossLines() {
        let screen = makeScreen()
        feed(screen, placeholders(2, 195, image: 5, [cell(0, 0), cell()]) +
                     placeholders(3, 1, image: 5, [cell()]))
        XCTAssertEqual(runs(screen, row: 2), [Run(column: 194, length: 2, imageColumn: 0, imageRow: 0, imageID: 5)])
        XCTAssertEqual(runs(screen, row: 3), [Run(column: 0, length: 1, imageColumn: 0, imageRow: 0, imageID: 5)])
    }

    // MARK: - Virtual placements

    private func virtualDraws(_ screen: VT100Screen, imageID: UInt32) -> [iTermKittyImageDraw] {
        var result = [iTermKittyImageDraw]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = mutableState.kittyImageDraws.filter { $0.virtual && $0.imageID == imageID }
        })
        return result
    }

    // A virtual placement with no c or r, with only c, and one made by a=T without c or r all
    // show the 4x2-cell image in 4x2 cells: a missing dimension is the image's size in cells,
    // rounded up. a=T with U=1 does not move the cursor.
    func testVirtualPlacementWithoutColumnsOrRowsIsSizedFromTheImage() {
        let screen = makeScreen()
        transmit(screen, 3110)
        feed(screen, kitty("a=p,i=3110,U=1,q=2"))
        transmit(screen, 3111)
        feed(screen, kitty("a=p,i=3111,U=1,c=4,q=2"))
        feed(screen, goto(1, 1) + kitty("a=T,U=1,i=3112,f=32,s=56,v=68,q=2", payload: Self.rgba(width: 56, height: 68)))
        XCTAssertEqual(cursor(screen), [1, 1])
        // 57x69 pixels need 5x3 cells of 14x34.
        feed(screen, kitty("a=t,i=3113,f=32,s=57,v=69,q=2", payload: Self.rgba(width: 57, height: 69)))
        feed(screen, kitty("a=p,i=3113,U=1,q=2"))
        for id: UInt32 in [3110, 3111, 3112] {
            XCTAssertEqual(virtualDraws(screen, imageID: id).map(\.placementSize), [VT100GridSize(width: 4, height: 2)], "image \(id)")
        }
        XCTAssertEqual(virtualDraws(screen, imageID: 3113).map(\.placementSize), [VT100GridSize(width: 5, height: 3)])
    }

    // A virtual placement's x, y, w and h are ignored: its placeholders show the whole image.
    func testVirtualPlacementShowsTheWholeImageWhateverItsCrop() {
        let screen = makeScreen()
        transmit(screen, 3114)
        feed(screen, kitty("a=p,i=3114,U=1,c=4,r=2,x=0,y=0,w=28,h=34,q=2"))
        let draws = virtualDraws(screen, imageID: 3114)
        XCTAssertEqual(draws.count, 1)
        if let draw = draws.first {
            XCTAssertEqual(draw.sourceFrame, NSRect(origin: .zero, size: draw.image.scaledSize))
        }
    }

    // Placeholders naming placement 9 when the image has only placement 7 show nothing, and
    // placement id 0 picks a virtual placement of the image. A placement that is not virtual is
    // never shown by placeholders.
    func testPlaceholderNamingAMissingPlacementShowsNothing() {
        let screen = makeScreen()
        transmit(screen, 3113)
        feed(screen, kitty("a=p,i=3113,U=1,c=4,r=2,p=7,q=2"))
        feed(screen, kitty("a=p,i=3113,p=4,C=1,q=2"))
        var draws = [iTermKittyImageDraw]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            draws = mutableState.kittyImageDraws
        })
        let index = KittyPlaceholderDrawIndex(draws: draws)
        XCTAssertNil(index.draw(imageID: 3113, placementID: 9))
        XCTAssertNil(index.draw(imageID: 3113, placementID: 4))
        XCTAssertEqual(index.draw(imageID: 3113, placementID: 7)?.placementID, 7)
        XCTAssertEqual(index.draw(imageID: 3113, placementID: 0)?.placementID, 7)
    }

    // MARK: - Placements relative to a virtual placement

    // The draws as a renderer positions them for a frame showing the screen: placements relative
    // to a virtual placement are put relative to its placeholder cells on the screen.
    private func positionedDraws(_ screen: VT100Screen) -> [iTermKittyImageDraw] {
        var result = [iTermKittyImageDraw]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let draws = mutableState.kittyImageDraws
            let anchors = KittyPlaceholderAnchors(index: KittyPlaceholderDrawIndex(draws: draws),
                                                  cellSize: Self.cellSize)
            let grid: VT100Grid = mutableState.currentGrid
            let top = Int64(mutableState.numberOfScrollbackLines) + mutableState.cumulativeScrollbackOverflow
            for row in 0..<grid.size.height {
                let ea = iTermImmutableMetadataGetExternalAttributesIndex(grid.immutableMetadata(atLineNumber: row))
                anchors.addRuns(inLine: grid.immutableScreenChars(atLineNumber: row),
                                width: grid.size.width,
                                externalAttributes: ea,
                                absLine: top + Int64(row))
            }
            result = anchors.positionedDraws(draws)
        })
        return result
    }

    // The 1-based (row, column) of the top left cell of each positioned draw of an image.
    private func cells(_ screen: VT100Screen, imageID: UInt32) -> [[Int]] {
        var top = Int64(0)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            top = Int64(mutableState.numberOfScrollbackLines) + mutableState.cumulativeScrollbackOverflow
        })
        return positionedDraws(screen).filter { !$0.virtual && $0.imageID == imageID }.map { draw in
            [Int(floor(draw.destinationFrame.minY / Self.cellSize.height)) - Int(top) + 1,
             Int(floor(draw.destinationFrame.minX / Self.cellSize.width)) + 1]
        }
    }

    private func hasPlacement(_ screen: VT100Screen, imageID: UInt32) -> Bool {
        var result = false
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = mutableState.kittyImageController.hasPlacement(imageID: imageID, placementID: 0)
        })
        return result
    }

    // Makes virtual placement 3401 (4x2 cells) with the cursor at the top left and transmits
    // image 3402 (2x1 cells).
    private func makeVirtualParent(_ screen: VT100Screen) {
        transmit(screen, 3401)
        feed(screen, goto(1, 1) + kitty("a=p,i=3401,U=1,c=4,r=2,q=2"))
        transmit(screen, 3402, columns: 2, rows: 1)
    }

    // With the virtual placement's placeholders at (6,10), a child with H=1,V=1 is at (7,11).
    // kitty replies OK and the cursor does not move.
    func testChildOfAVirtualPlacementFollowsItsPlaceholders() {
        let screen = makeScreen()
        makeVirtualParent(screen)
        feed(screen, block(6, 10, image: 3401))
        session.reports = []
        feed(screen, goto(20, 50) + kitty("a=p,i=3402,P=3401,H=1,V=1"))
        XCTAssertEqual(session.reports, ["\u{1b}_Gi=3402;OK\u{1b}\\"])
        XCTAssertEqual(cursor(screen), [20, 50])
        XCTAssertEqual(cells(screen, imageID: 3402), [[7, 11]])
    }

    // With no placeholder cells on the screen the child is kept but not drawn, also after the
    // draws are built again. When placeholders appear it is drawn relative to them.
    func testChildOfAVirtualPlacementWithoutPlaceholdersIsKeptButNotDrawn() {
        let screen = makeScreen()
        makeVirtualParent(screen)
        feed(screen, goto(20, 50) + kitty("a=p,i=3402,P=3401,H=1,V=1,q=2"))
        XCTAssertEqual(cells(screen, imageID: 3402), [])
        // Another placement makes the draws be built again.
        transmit(screen, 3499, columns: 1, rows: 1)
        feed(screen, goto(30, 1) + kitty("a=p,i=3499,q=2"))
        XCTAssertEqual(cells(screen, imageID: 3402), [])
        XCTAssertTrue(hasPlacement(screen, imageID: 3402))
        feed(screen, block(12, 3, image: 3401))
        XCTAssertEqual(cells(screen, imageID: 3402), [[13, 4]])
    }

    // With placeholders in two blocks, at (10,20) and at (6,30), kitty takes the topmost row and
    // the leftmost column separately, so a child with no displacement is at (6,20).
    func testChildUsesTheTopmostRowAndLeftmostColumnOfAllPlaceholders() {
        let screen = makeScreen()
        makeVirtualParent(screen)
        feed(screen, block(10, 20, image: 3401) + block(6, 30, image: 3401))
        feed(screen, kitty("a=p,i=3402,P=3401,q=2"))
        XCTAssertEqual(cells(screen, imageID: 3402), [[6, 20]])
    }

    // A placement relative to the child adds its own displacement: H=2 from the child at
    // (7,11) puts it at (7,13).
    func testGrandchildOfAVirtualPlacementAddsItsDisplacement() {
        let screen = makeScreen()
        makeVirtualParent(screen)
        transmit(screen, 3403, columns: 1, rows: 1)
        feed(screen, block(6, 10, image: 3401))
        feed(screen, kitty("a=p,i=3402,P=3401,H=1,V=1,q=2"))
        feed(screen, kitty("a=p,i=3403,P=3402,H=2,q=2"))
        XCTAssertEqual(cells(screen, imageID: 3403), [[7, 13]])
    }

    // A guard for the invariant that deleting the child by its image id removes it.
    func testDeletingTheChildRemovesIt() {
        let screen = makeScreen()
        makeVirtualParent(screen)
        feed(screen, block(6, 10, image: 3401))
        feed(screen, kitty("a=p,i=3402,P=3401,H=1,V=1,q=2"))
        feed(screen, kitty("a=d,d=i,i=3402,q=2"))
        XCTAssertFalse(hasPlacement(screen, imageID: 3402))
        XCTAssertEqual(cells(screen, imageID: 3402), [])
    }

    // A guard for the invariant that a child whose virtual parent is deleted is an orphan: it
    // goes when the draws are next built, and its image, left with no placements, is freed.
    func testDeletingTheVirtualParentRemovesTheChildAtTheNextBuild() {
        let screen = makeScreen()
        makeVirtualParent(screen)
        feed(screen, block(6, 10, image: 3401))
        feed(screen, kitty("a=p,i=3402,P=3401,H=1,V=1,q=2"))
        feed(screen, kitty("a=d,d=i,i=3401,q=2"))
        XCTAssertEqual(cells(screen, imageID: 3402), [])
        XCTAssertFalse(hasPlacement(screen, imageID: 3402))
        session.reports = []
        feed(screen, kitty("a=p,i=3402"))
        XCTAssertEqual(session.reports,
                       ["\u{1b}_Gi=3402;ENOENT:Put command refers to non-existent image with id: 3402 and number: 0\u{1b}\\"])
    }

    // The main screen's draws shown in the scrollback while the alternate screen is shown do
    // not include a placement relative to a virtual placement, whose place only placeholders
    // on the screen give.
    func testDrawsAboveTheScreenLeaveOutChildrenOfVirtualPlacements() {
        let screen = makeScreen()
        makeVirtualParent(screen)
        feed(screen, block(6, 10, image: 3401))
        feed(screen, goto(20, 50) + kitty("a=p,i=3402,P=3401,H=1,V=1,q=2"))
        var ids = [UInt32]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let top = Int64(mutableState.numberOfScrollbackLines) + mutableState.cumulativeScrollbackOverflow
            ids = mutableState.kittyImageController.draws(above: top + 44).map(\.imageID)
        })
        XCTAssertFalse(ids.contains(3402))
    }

    // MARK: - Sizing and padding

    // A guard for the invariant that kitty computes each missing dimension of a virtual
    // placement from the image on its own: c=8 on a 4x2-cell image gives 8x2 cells, not the 8x4
    // that keeping the aspect ratio would give.
    func testVirtualPlacementWithOnlyColumnsTakesItsRowsFromTheImage() {
        let screen = makeScreen()
        transmit(screen, 3110)
        feed(screen, kitty("a=p,i=3110,U=1,c=8,q=2"))
        XCTAssertEqual(virtualDraws(screen, imageID: 3110).map(\.placementSize), [VT100GridSize(width: 8, height: 2)])
    }

    // Makes virtual placement 3501 of a 68x68-pixel image in an 8x2-cell box. The square image is
    // fit to the box's 68-pixel height and centered, leaving 22 pixels of empty space on each
    // side, so the box's first column is wholly empty.
    private func makePaddedVirtualParent(_ screen: VT100Screen) {
        feed(screen, kitty("a=t,i=3501,f=32,s=68,v=68,q=2", payload: Self.rgba(width: 68, height: 68)))
        feed(screen, goto(1, 1) + kitty("a=p,i=3501,U=1,c=8,r=2,q=2"))
        transmit(screen, 3402, columns: 2, rows: 1)
    }

    // A guard for the invariant that, as in kitty's grman_put_cell_image, a run whose first cells
    // show only the empty space beside the image starts at its first cell that shows the image:
    // with the box's placeholders at column 10, a child with no displacement is at column 11.
    func testEmptySpaceBesideTheImageMovesTheAnchorPastIt() {
        let screen = makeScreen()
        makePaddedVirtualParent(screen)
        feed(screen, block(6, 10, image: 3501, rows: 2, columns: 8))
        feed(screen, kitty("a=p,i=3402,P=3501,q=2"))
        XCTAssertEqual(cells(screen, imageID: 3402), [[6, 11]])
    }

    // A guard for the invariant that a run that shows only empty space beside the image gives no
    // anchor, so the child is not drawn.
    func testRunShowingOnlyEmptySpaceGivesNoAnchor() {
        let screen = makeScreen()
        makePaddedVirtualParent(screen)
        feed(screen, placeholders(6, 10, image: 3501, [cell(0, 0)]))
        feed(screen, kitty("a=p,i=3402,P=3501,q=2"))
        XCTAssertEqual(cells(screen, imageID: 3402), [])
        XCTAssertTrue(hasPlacement(screen, imageID: 3402))
    }

    // MARK: - Erasing the screen

    private func scrollbackLines(_ screen: VT100Screen) -> Int32 {
        var result = Int32(-1)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = mutableState.numberOfScrollbackLines
        })
        return result
    }

    // A guard for the invariant that ED 2, which moves the screen's lines up to the last one with
    // text or an image into the scrollback, ignores a placement relative to a virtual placement:
    // its place comes from the placeholders, which are text. With a child placed 30 rows below
    // the placeholders' first cell, as many lines are pushed as without it.
    func testEraseInDisplayIgnoresChildrenOfVirtualPlacements() {
        let control = makeScreen()
        makeVirtualParent(control)
        feed(control, block(2, 10, image: 3401) + "\u{1b}[2J")

        let screen = makeScreen()
        makeVirtualParent(screen)
        feed(screen, block(2, 10, image: 3401))
        feed(screen, kitty("a=p,i=3402,P=3401,V=30,q=2"))
        feed(screen, "\u{1b}[2J")
        XCTAssertEqual(scrollbackLines(screen), scrollbackLines(control))
    }

    // MARK: - Renderers

    // The decision whether a view that redraws only its changed lines must redraw everything: a
    // child of a virtual placement moves when its placeholders do, so the decision asks for a
    // full redraw when some line changed while a draw is placed by placeholders, and not when no
    // line changed or no draw is placed that way.
    func testFullRedrawIsNeededOnlyWhileADrawIsPlacedByPlaceholders() {
        let screen = makeScreen()
        makeVirtualParent(screen)
        feed(screen, block(6, 10, image: 3401))
        var withoutChild = [iTermKittyImageDraw]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            withoutChild = mutableState.kittyImageDraws
        })
        feed(screen, kitty("a=p,i=3402,P=3401,V=10,q=2"))
        var withChild = [iTermKittyImageDraw]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            withChild = mutableState.kittyImageDraws
        })
        XCTAssertTrue(KittyPlaceholderAnchors.refreshNeedsFullRedraw(draws: withChild, foundDirtyLine: true))
        XCTAssertFalse(KittyPlaceholderAnchors.refreshNeedsFullRedraw(draws: withChild, foundDirtyLine: false))
        XCTAssertFalse(KittyPlaceholderAnchors.refreshNeedsFullRedraw(draws: withoutChild, foundDirtyLine: true))
    }

    // Makes virtual placement 3601 of a 28x28-pixel image in a 2x4-cell box, fit to the box's
    // width and centered, so the box's first row is wholly empty and its second shows the top
    // of the image, and a child 3402 with H=1,V=1. Returns the draws.
    private func tallBoxDraws(_ screen: VT100Screen) -> [iTermKittyImageDraw] {
        feed(screen, kitty("a=t,i=3601,f=32,s=28,v=28,q=2", payload: Self.rgba(width: 28, height: 28)))
        feed(screen, goto(1, 1) + kitty("a=p,i=3601,U=1,c=2,r=4,q=2"))
        transmit(screen, 3402, columns: 2, rows: 1)
        feed(screen, kitty("a=p,i=3402,P=3601,H=1,V=1,q=2"))
        var draws = [iTermKittyImageDraw]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            draws = mutableState.kittyImageDraws
        })
        return draws
    }

    // The Metal renderer's runs count rows from the frame's first row, here absolute line 1000,
    // and a run may cover several rows. A run two cells wide covering the box's first two rows
    // at frame row 5, column 9: its first row is wholly empty, so the anchor is its second row,
    // line 1006, and the child is one cell right and down from there.
    func testMetalPositioningCountsEachRowOfARunFromTheFramesFirstLine() {
        let screen = makeScreen()
        let draws = tallBoxDraws(screen)
        guard let virtual = draws.first(where: { $0.virtual }) else {
            XCTFail("no virtual draw")
            return
        }
        let run = KittyImageRun(draw: virtual,
                                sourceCoord: VT100GridCoord(x: 0, y: 0),
                                destCoord: VT100GridCoord(x: 9, y: 5))
        XCTAssertTrue(run.extend(draw: virtual,
                                 sourceCoord: VT100GridCoord(x: 1, y: 0),
                                 destCoord: VT100GridCoord(x: 10, y: 5)))
        run.rowCount = 2
        let positioned = KittyPlaceholderAnchors.positionedDraws(draws,
                                                                 runs: [run],
                                                                 firstVisibleAbsLine: 1000,
                                                                 cellSize: Self.cellSize)
        XCTAssertEqual(positioned.filter { $0.imageID == 3402 }.map(\.destinationFrame.origin),
                       [NSPoint(x: 10 * 14, y: 1007 * 34)])
    }

    // The legacy renderer's lines count from the first line still in the scrollback, so with
    // 500 lines gone from it the placeholders on line 5 are on absolute line 505, and a child
    // with H=1,V=1 of placeholders at column 10 is drawn at absolute line 506, column 11.
    func testLegacyPositioningAddsTheLinesGoneFromTheScrollback() {
        let screen = makeScreen()
        makeVirtualParent(screen)
        feed(screen, block(6, 10, image: 3401))
        feed(screen, kitty("a=p,i=3402,P=3401,H=1,V=1,q=2"))
        var origins = [NSPoint]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let draws = mutableState.kittyImageDraws
            let grid: VT100Grid = mutableState.currentGrid
            let positioned = KittyPlaceholderAnchors.positionedDraws(
                draws,
                index: KittyPlaceholderDrawIndex(draws: draws),
                cellSize: Self.cellSize,
                lines: NSRange(location: 0, length: Int(grid.size.height)),
                totalScrollbackOverflow: 500,
                width: grid.size.width,
                line: { grid.immutableScreenChars(atLineNumber: $0) },
                externalAttributes: { iTermImmutableMetadataGetExternalAttributesIndex(grid.immutableMetadata(atLineNumber: $0)) })
            origins = positioned.filter { $0.imageID == 3402 }.map(\.destinationFrame.origin)
        })
        XCTAssertEqual(origins, [NSPoint(x: 10 * 14, y: 506 * 34)])
    }
}
