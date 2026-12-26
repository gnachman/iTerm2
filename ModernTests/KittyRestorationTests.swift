//
//  KittyRestorationTests.swift
//  ModernTests
//
//  Kitty graphics images and placements are saved with a session's contents and restored with
//  them, so they survive a relaunch: the placements are drawn where they were, images keep their
//  ids, pixels and drawing order, and each screen keeps its own images.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class KittyRestorationTests: XCTestCase {
    private final class ReportingSession: FakeSession {
        var reports = [String]()
        override func screenSendReport(_ data: Data) {
            reports.append(String(decoding: data, as: UTF8.self))
        }
    }

    // One session per screen, kept alive until tearDown because a screen holds its delegate
    // weakly. A fake session restores the state of a join into the screen in its `screen`
    // property. If two screens shared a session, a join on the first screen would restore into
    // the second, reading the second screen's grids on the main thread while the second
    // screen's mutation queue writes them.
    private var sessions = [ReportingSession]()
    private var nextRowID = 0

    override func tearDown() {
        sessions.removeAll()
        super.tearDown()
    }

    // The session that is the delegate of `screen`.
    private func session(of screen: VT100Screen) -> ReportingSession {
        return screen.delegate as! ReportingSession
    }

    private static let cellSize = NSSize(width: 14, height: 34)

    // Raw RGBA pixels of a 4x2-cell image (56x68 pixels), base64 encoded.
    private static let fourByTwo = Data(repeating: 0xff, count: 56 * 68 * 4).base64EncodedString()

    private func makeScreen(width: Int32 = 40,
                            height: Int32 = 20,
                            maxScrollbackLines: Int32 = 1000) -> VT100Screen {
        let config = VT100MutableScreenConfiguration()
        config.sessionGuid = "KittyRestorationTests"
        config.cellSize = Self.cellSize
        config.backingScaleFactor = 1
        config.maxScrollbackLines = maxScrollbackLines
        config.unicodeVersion = 9
        config.isDirty = true
        let screen = VT100Screen()
        let session = ReportingSession()
        sessions.append(session)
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

    // Sends a put of image `id` and returns the reply, which says whether the image exists.
    private func putReply(_ screen: VT100Screen, _ id: Int) -> String? {
        let session = self.session(of: screen)
        session.reports = []
        feed(screen, kitty("a=p,i=\(id),C=1"))
        return session.reports.last
    }

    private func ok(_ id: Int) -> String {
        return "\u{1B}_Gi=\(id);OK\u{1B}\\"
    }

    // A draw with its frame relative to the top of the screen, so that draws of screens whose
    // scrollback has dropped different numbers of lines compare equal.
    private struct DrawSummary: Equatable {
        var imageID: UInt32
        var placementID: UInt32
        var frame: NSRect
        var source: NSRect
        var zIndex: Int32
        var virtual: Bool
    }

    private func draws(_ screen: VT100Screen) -> [DrawSummary] {
        var result = [DrawSummary]()
        inspect(screen) { mutableState in
            let top = CGFloat(Int64(mutableState.numberOfScrollbackLines) + mutableState.cumulativeScrollbackOverflow)
            for draw in mutableState.kittyImageDraws {
                var frame = draw.destinationFrame
                if !draw.virtual {
                    frame.origin.y -= top * Self.cellSize.height
                }
                result.append(DrawSummary(imageID: draw.imageID,
                                          placementID: draw.placementID,
                                          frame: frame,
                                          source: draw.sourceFrame,
                                          zIndex: draw.zIndex,
                                          virtual: draw.virtual))
            }
        }
        return result
    }

    private func save(_ screen: VT100Screen) -> NSDictionary {
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        screen.encodeContents(encoder, linesDropped: &linesDropped, unlimited: false)
        return encoder.mutableDictionary
    }

    private func restoredScreen(from contents: NSDictionary,
                                width: Int32 = 40,
                                height: Int32 = 20,
                                maxScrollbackLines: Int32 = 1000) -> VT100Screen {
        let screen = makeScreen(width: width, height: height, maxScrollbackLines: maxScrollbackLines)
        screen.restore(from: contents as! [AnyHashable: Any],
                       includeRestorationBanner: false,
                       reattached: true,
                       isArchive: false,
                       largeContentProvider: nil)
        return screen
    }

    // Tells saving whether images with ids and no placement are kept, as it is told when jobs
    // run in servers. Unit tests run without job servers.
    private func keepUnplacedImages(_ screen: VT100Screen, _ keep: Bool) {
        inspect(screen) { mutableState in
            mutableState.kittyImageController.keepsUnplacedImagesWithIdsForTesting = keep
        }
    }

    private func roundTrip(_ screen: VT100Screen) -> VT100Screen {
        return restoredScreen(from: save(screen))
    }

    // MARK: - Tests

    func testNothingIsSavedWithoutImages() {
        let screen = makeScreen()
        feed(screen, "hello")
        XCTAssertNil(save(screen)["Kitty Graphics"])
    }

    func testPlacementsAreDrawnWhereTheyWere() {
        let screen = makeScreen()
        feed(screen, put(1, row: 3) + put(2, row: 6, column: 5))
        let before = draws(screen)
        XCTAssertEqual(before.count, 2)

        let restored = roundTrip(screen)
        XCTAssertEqual(draws(restored), before)
    }

    func testImagesKeepTheirIds() {
        let screen = makeScreen()
        feed(screen, put(1, row: 3))
        // An image that was transmitted but never placed can still be placed after a relaunch.
        feed(screen, kitty("a=t,f=32,s=56,v=68,i=7,q=2", payload: Self.fourByTwo))
        keepUnplacedImages(screen, true)

        let restored = roundTrip(screen)
        XCTAssertEqual(putReply(restored, 1), ok(1))
        XCTAssertEqual(putReply(restored, 7), ok(7))
    }

    // Without job servers no restored session reattaches to the program that knows the ids, so
    // an image with an id and no placement is not saved.
    func testUnplacedImageWithIdIsNotSavedWhenNothingCanReattach() {
        let screen = makeScreen()
        feed(screen, put(1, row: 3))
        feed(screen, kitty("a=t,f=32,s=56,v=68,i=7,q=2", payload: Self.fourByTwo))
        keepUnplacedImages(screen, false)

        let restored = roundTrip(screen)
        XCTAssertEqual(putReply(restored, 1), ok(1))
        XCTAssertEqual(putReply(restored, 7), "\u{1B}_Gi=7;ENOENT:Put command refers to non-existent image with id: 7 and number: 0\u{1B}\\")
    }

    // A relative placement whose parent is in the history left out of the saved contents could
    // not be drawn after a restore, so neither it nor its image is saved. The same goes for
    // placements relative to it.
    func testPlacementWhoseParentIsNotSavedIsLeftOut() throws {
        let screen = makeScreen(height: 10)
        // Image 1 covers absolute lines 0 and 1, which scroll into history.
        feed(screen, put(1, row: 1, extraKeys: ",p=1") + "\u{1b}[10;1H" + String(repeating: "\r\n", count: 30))
        // Image 2 is relative to image 1 and image 4 to image 2; both are put on the screen.
        // Image 3 is an absolute placement on the screen.
        feed(screen,
             "\u{1b}[5;1H" + kitty("a=T,f=32,s=56,v=68,i=2,p=1,P=1,Q=1,V=2,C=1,q=2", payload: Self.fourByTwo) +
             "\u{1b}[6;1H" + kitty("a=T,f=32,s=56,v=68,i=4,p=1,P=2,Q=1,V=2,C=1,q=2", payload: Self.fourByTwo) +
             put(3, row: 8))
        XCTAssertEqual(Set(draws(screen).map(\.imageID)), [1, 2, 3, 4])

        for keep in [false, true] {
            // Save as though the first 10 lines of history were dropped for brevity.
            let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
            inspect(screen) { mutableState in
                let store = mutableState.kittyImageController
                store.keepsUnplacedImagesWithIdsForTesting = keep
                let countBefore = store.imageRecordSerializationCount
                KittyImageController.encodeGraphics(encoder: encoder,
                                                    primary: store,
                                                    alternate: nil,
                                                    lineOffset: mutableState.cumulativeScrollbackOverflow + 10,
                                                    keepsUnplacedImagesWithIds: false)
                if !keep {
                    XCTAssertEqual(store.imageRecordSerializationCount - countBefore, 1,
                                   "Only image 3's pixels should be serialized")
                }
            }
            let graphics = try XCTUnwrap(encoder.mutableDictionary["Kitty Graphics"] as? NSDictionary)
            let primary = try XCTUnwrap(graphics["Primary"] as? NSDictionary)
            let placements = try XCTUnwrap(primary["Placements"] as? NSArray)
            XCTAssertEqual(placements.count, 1, "keep=\(keep)")
            let imageOrder = try XCTUnwrap(primary["Image Order"] as? NSArray)
            XCTAssertEqual(imageOrder.count, keep ? 4 : 1, "keep=\(keep)")
        }
    }

    func testDrawingOrderAndRelativePlacementsSurvive() {
        let screen = makeScreen()
        // Image 2 is transmitted after image 1, so with the same z-index it is drawn on top.
        // Image 3 is placed relative to image 1's placement and drawn beneath both.
        feed(screen,
             put(1, row: 3, extraKeys: ",p=1") +
             put(2, row: 4, column: 3) +
             kitty("a=t,f=32,s=56,v=68,i=3,q=2", payload: Self.fourByTwo) +
             kitty("a=p,i=3,p=1,P=1,Q=1,H=2,V=1,z=-1,q=2"))
        let before = draws(screen)
        XCTAssertEqual(before.map(\.imageID), [3, 1, 2])

        let restored = roundTrip(screen)
        XCTAssertEqual(draws(restored), before)

        // The relative placement still follows its parent.
        feed(restored, "\u{1b}[3;10H" + kitty("a=p,i=1,p=1,C=1,q=2"))
        let moved = draws(restored)
        let parent = try! XCTUnwrap(moved.first { $0.imageID == 1 })
        let child = try! XCTUnwrap(moved.first { $0.imageID == 3 })
        XCTAssertEqual(child.frame.minX - parent.frame.minX, 2 * Self.cellSize.width)
        XCTAssertEqual(child.frame.minY - parent.frame.minY, Self.cellSize.height)
    }

    func testImageWithNoIdIsRestoredWithItsPlacement() {
        let screen = makeScreen()
        feed(screen, "\u{1b}[2;1H" + kitty("a=T,f=32,s=56,v=68,C=1,q=2", payload: Self.fourByTwo))
        let before = draws(screen)
        XCTAssertEqual(before.map(\.imageID), [0])

        let restored = roundTrip(screen)
        XCTAssertEqual(draws(restored), before)
    }

    func testPixelsSurvive() throws {
        let width = 8
        let height = 3
        var pixels = Data()
        for i in 0..<(width * height) {
            pixels.append(contentsOf: [UInt8(i * 10), UInt8(255 - i * 7), UInt8(i * 3), 0xff])
        }
        let screen = makeScreen()
        feed(screen, "\u{1b}[1;1H" + kitty("a=T,f=32,s=\(width),v=\(height),i=5,C=1,q=2",
                                           payload: pixels.base64EncodedString()))

        let restored = roundTrip(screen)
        var image: iTermImage?
        inspect(restored) { mutableState in
            image = mutableState.kittyImageDraws.first?.image
        }
        XCTAssertEqual(try rgba(XCTUnwrap(image)), pixels)
    }

    func testIndexedImageIsRestoredFromItsIndices() {
        let screen = makeScreen()
        // A 2x2 image whose pixels are palette indices.
        let indices = Data([1, 2, 3, 4]).base64EncodedString()
        feed(screen, "\u{1b}[1;1H" + kitty("a=T,f=8,s=2,v=2,i=9,C=1,q=2", payload: indices))
        let before = draws(screen)
        XCTAssertEqual(before.count, 1)

        let restored = roundTrip(screen)
        XCTAssertEqual(draws(restored), before)
        inspect(restored) { mutableState in
            let store = mutableState.kittyImageController
            XCTAssertEqual(store.storedIndexedImageCount, 1)
            XCTAssertTrue(store.indexedImageCountIsExact)
        }
    }

    func testEachScreenKeepsItsOwnImages() {
        let screen = makeScreen()
        feed(screen, put(1, row: 2))
        feed(screen, "\u{1b}[?1049h" + put(2, row: 5))
        XCTAssertEqual(draws(screen).map(\.imageID), [2])

        let restored = roundTrip(screen)
        XCTAssertEqual(draws(restored), draws(screen))
        XCTAssertEqual(putReply(restored, 2), ok(2))

        // The main screen's image comes back with the main screen.
        feed(restored, "\u{1b}[?1049l")
        feed(screen, "\u{1b}[?1049l")
        XCTAssertEqual(draws(restored).map(\.imageID), [1])
        XCTAssertEqual(draws(restored), draws(screen))
    }

    func testPositionsAreRelativeToTheSavedContents() {
        // A small scrollback that has dropped lines, so absolute line numbers differ from the
        // restored screen's.
        let screen = makeScreen(height: 10, maxScrollbackLines: 5)
        feed(screen, String(repeating: "line\r\n", count: 40))
        feed(screen, put(1, row: 4, column: 2))
        inspect(screen) { mutableState in
            XCTAssertGreaterThan(mutableState.cumulativeScrollbackOverflow, 0)
        }
        let before = draws(screen)
        XCTAssertEqual(before.count, 1)

        let restored = restoredScreen(from: save(screen), height: 10, maxScrollbackLines: 5)
        XCTAssertEqual(draws(restored), before)
    }

    // Restoring under a lower scrollback limit drops lines from the top of the saved history.
    // Placements and marks stay on their text, and placements on dropped lines are gone.
    func testLowerScrollbackLimitKeepsPositionsOnTheirText() throws {
        let screen = makeScreen(height: 10, maxScrollbackLines: 1000)
        // Image 3 ends up deep in the history, image 1 near the screen, image 2 on it.
        feed(screen, put(3, row: 1) + "\u{1b}[10;1H")
        feed(screen, String(repeating: "old\r\n", count: 100))
        feed(screen, put(1, row: 5) + "\u{1b}[10;1H" + "\u{1b}]1337;SetMark\u{07}")
        feed(screen, String(repeating: "new\r\n", count: 20))
        feed(screen, put(2, row: 3, column: 4))
        let before = draws(screen)
        XCTAssertEqual(Set(before.map(\.imageID)), [1, 2, 3])
        let markLineBefore = markLineRelativeToScreenTop(screen)

        keepUnplacedImages(screen, true)
        let restored = restoredScreen(from: save(screen), height: 10, maxScrollbackLines: 50)
        inspect(restored) { mutableState in
            // Restore keeps the limit plus a screen's height of history.
            XCTAssertEqual(mutableState.numberOfScrollbackLines, 60)
        }
        XCTAssertEqual(draws(restored), before.filter { $0.imageID != 3 })
        XCTAssertEqual(markLineRelativeToScreenTop(restored), markLineBefore)
        // Image 3 still has an id, so it stays stored though its placement is gone.
        XCTAssertEqual(putReply(restored, 3), ok(3))
    }

    func testImageThatCannotBeSerializedIsNotTriedAgain() throws {
        let screen = makeScreen()
        feed(screen, put(1, row: 3) + put(2, row: 8))
        inspect(screen) { mutableState in
            mutableState.kittyImageController.imageSerializationFailsForTesting = { _ in true }
        }
        let first = iTermGraphDeltaEncoder(previousRevision: nil)
        encodeContents(of: screen, with: first)
        let record = try committedRecord(first)
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.imageRecordSerializationCount, 2)
        }

        let second = iTermGraphDeltaEncoder(previousRevision: record)
        encodeContents(of: screen, with: second)
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.imageRecordSerializationCount, 2)
        }
        let contents = try XCTUnwrap(second.record?.childRecord(withKey: "contents", identifier: "")?.propertyListValue as? NSDictionary)
        let graphics = contents["Kitty Graphics"] as? NSDictionary
        let primary = graphics?["Primary"] as? NSDictionary
        XCTAssertEqual((primary?["Image Order"] as? NSArray)?.count ?? 0, 0)
        XCTAssertEqual((primary?["Placements"] as? NSArray)?.count ?? 0, 0)
        XCTAssertEqual(draws(restoredScreen(from: contents)), [])
    }

    // Image 1's placement is the parent of a placement of image 2. When image 1 cannot be
    // serialized, the child could not be drawn after a restore, so it is not saved either, on
    // the save where serializing fails and on later ones.
    func testPlacementRelativeToOneOfAnUnserializableImageIsLeftOut() throws {
        for keep in [false, true] {
            let screen = makeScreen()
            feed(screen,
                 put(1, row: 3, extraKeys: ",p=1") +
                 kitty("a=t,f=32,s=56,v=68,i=2,q=2", payload: Self.fourByTwo) +
                 kitty("a=p,i=2,p=1,P=1,Q=1,H=2,V=1,q=2"))
            XCTAssertEqual(draws(screen).map(\.imageID), [1, 2])
            keepUnplacedImages(screen, keep)
            inspect(screen) { mutableState in
                mutableState.kittyImageController.imageSerializationFailsForTesting = { $0 == 1 }
            }
            for _ in 0..<2 {
                let contents = save(screen)
                let primary = try XCTUnwrap((contents["Kitty Graphics"] as? NSDictionary)?["Primary"] as? NSDictionary)
                XCTAssertEqual((primary["Placements"] as? NSArray)?.count, 0, "keep=\(keep)")
                // Image 2 has an id, so it is saved without placements only when it is kept.
                XCTAssertEqual((primary["Image Order"] as? NSArray)?.count, keep ? 1 : 0, "keep=\(keep)")
                let restored = restoredScreen(from: contents)
                XCTAssertEqual(draws(restored), [])
                XCTAssertEqual(putReply(restored, 2)?.hasSuffix(";OK\u{1B}\\"), keep, "keep=\(keep)")
            }
        }
    }

    // A placement relative to one whose image cannot be loaded is not restored, and its image
    // is freed if that leaves it with no placements, as drawing would.
    func testPlacementRelativeToOneThatCannotBeRestoredIsDropped() throws {
        let screen = makeScreen()
        feed(screen,
             put(1, row: 3, extraKeys: ",p=1") +
             kitty("a=t,f=32,s=56,v=68,i=2,q=2", payload: Self.fourByTwo) +
             kitty("a=p,i=2,p=1,P=1,Q=1,H=2,V=1,q=2") +
             put(3, row: 10))
        keepUnplacedImages(screen, true)
        var contents = try XCTUnwrap(save(screen) as? [String: Any])
        var graphics = try XCTUnwrap(contents["Kitty Graphics"] as? [String: Any])
        var primary = try XCTUnwrap(graphics["Primary"] as? [String: Any])
        // Image 1's record is lost, as when its data is corrupt.
        let images = try XCTUnwrap(primary["Images"] as? [[String: Any]])
        primary["Images"] = images.filter { wrapper in
            ((wrapper["Image"] as? [String: Any])?["Identifier"] as? NSNumber)?.intValue != 1
        }
        XCTAssertEqual((primary["Images"] as? [Any])?.count, 2)
        graphics["Primary"] = primary
        contents["Kitty Graphics"] = graphics

        // Restored into stores that nothing draws from, because drawing would remove the
        // placement too.
        let primaryStore = KittyImageController()
        KittyImageController.restoreGraphics(contents: contents as NSDictionary,
                                             primary: primaryStore,
                                             alternate: KittyImageController(),
                                             lineOffset: 0)
        XCTAssertEqual(primaryStore.storedImageCount, 1)

        let restored = restoredScreen(from: contents as NSDictionary)
        XCTAssertEqual(draws(restored).map(\.imageID), [3])
    }

    func testPlacementInScrollbackSurvives() {
        let screen = makeScreen(height: 10)
        feed(screen, put(1, row: 2) + "\u{1b}[10;1H" + String(repeating: "\r\n", count: 4))
        let before = draws(screen)
        XCTAssertEqual(before.count, 1)
        XCTAssertLessThan(before[0].frame.minY, 0, "The placement should have scrolled partly into history")

        let restored = restoredScreen(from: save(screen), height: 10)
        XCTAssertEqual(draws(restored), before)
    }

    func testRestoredImagesReuseTheirSavedRecords() throws {
        let screen = makeScreen()
        feed(screen, put(1, row: 3) + put(2, row: 8))

        let first = iTermGraphDeltaEncoder(previousRevision: nil)
        encodeContents(of: screen, with: first)
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.imageRecordSerializationCount, 2)
        }
        let record = try committedRecord(first)
        let contentsRecord = try XCTUnwrap(record.childRecord(withKey: "contents", identifier: ""))
        let contents = try XCTUnwrap(contentsRecord.propertyListValue as? NSDictionary)

        let restored = restoredScreen(from: contents)
        XCTAssertEqual(draws(restored), draws(screen))

        // Saving the restored screen over the record it came from reuses the images' records.
        let second = iTermGraphDeltaEncoder(previousRevision: record)
        encodeContents(of: restored, with: second)
        inspect(restored) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.imageRecordSerializationCount, 0)
        }
        let secondContents = try XCTUnwrap(second.record?.childRecord(withKey: "contents", identifier: "")?.propertyListValue as? NSDictionary)
        XCTAssertEqual(draws(restoredScreen(from: secondContents)), draws(screen))

        // A later save of the original screen doesn't serialize its images again either.
        let third = iTermGraphDeltaEncoder(previousRevision: record)
        encodeContents(of: screen, with: third)
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.imageRecordSerializationCount, 2)
        }
    }

    // A PNG placed at its natural size (no c or r) is restored at that size, whatever the
    // resolution the PNG declares. The size of the image in points can differ from its size in
    // pixels, and the placement is measured in pixels.
    func testNaturalSizePNGIsRestoredAtItsSize() throws {
        for dpi in [72.0, 144.0, 1200.0] {
            let screen = makeScreen()
            feed(screen, "\u{1b}[3;1H" + kitty("a=T,f=100,i=11,C=1,q=2",
                                               payload: try png(width: 40, height: 30, dpi: dpi)))
            let before = draws(screen)
            XCTAssertEqual(before.count, 1)
            XCTAssertEqual(before.first?.frame.size, NSSize(width: 40, height: 30), "dpi=\(dpi)")
            // The image's size in points follows its declared resolution, so the cases other
            // than 72 dpi really have a size in points that differs from the size in pixels.
            var original: iTermImage?
            inspect(screen) { mutableState in
                original = mutableState.kittyImageDraws.first?.image
            }
            let originalScaledSize = try XCTUnwrap(original).scaledSize
            XCTAssertEqual(originalScaledSize.width, 40 * 72 / dpi, accuracy: 0.001, "dpi=\(dpi)")
            XCTAssertEqual(originalScaledSize.height, 30 * 72 / dpi, accuracy: 0.001, "dpi=\(dpi)")

            let restored = roundTrip(screen)
            XCTAssertEqual(draws(restored), before, "dpi=\(dpi)")
            var image: iTermImage?
            inspect(restored) { mutableState in
                image = mutableState.kittyImageDraws.first?.image
            }
            let restoredImage = try XCTUnwrap(image)
            XCTAssertEqual(restoredImage.size, NSSize(width: 40, height: 30), "dpi=\(dpi)")
            XCTAssertEqual(restoredImage.scaledSize, originalScaledSize, "dpi=\(dpi)")
            XCTAssertEqual(try rgba(restoredImage).count, 40 * 30 * 4, "dpi=\(dpi)")
        }
    }

    // MARK: - Helpers

    // An opaque PNG of the given size in pixels that declares the given resolution, base64
    // encoded.
    private func png(width: Int, height: Int, dpi: Double) throws -> String {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                 pixelsWide: width,
                                                 pixelsHigh: height,
                                                 bitsPerSample: 8,
                                                 samplesPerPixel: 4,
                                                 hasAlpha: true,
                                                 isPlanar: false,
                                                 colorSpaceName: .deviceRGB,
                                                 bytesPerRow: width * 4,
                                                 bitsPerPixel: 32))
        let bytes = try XCTUnwrap(rep.bitmapData)
        for i in 0..<(width * height) {
            bytes[i * 4] = UInt8(i % 256)
            bytes[i * 4 + 1] = 0x80
            bytes[i * 4 + 2] = UInt8((i / 7) % 256)
            bytes[i * 4 + 3] = 0xff
        }
        rep.size = NSSize(width: Double(width) * 72 / dpi, height: Double(height) * 72 / dpi)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:])).base64EncodedString()
    }

    private func markLineRelativeToScreenTop(_ screen: VT100Screen) -> Int32? {
        guard let mark = screen.lastMarks()?.last else {
            return nil
        }
        return screen.lineNumberRange(of: mark.entry?.interval).location - screen.numberOfScrollbackLines()
    }

    private func encodeContents(of screen: VT100Screen, with encoder: iTermGraphDeltaEncoder) {
        _ = encoder.encodeChild(withKey: "contents",
                                identifier: "",
                                generation: iTermGenerationAlwaysEncode) { subencoder in
            screen.encodeContents(iTermGraphEncoderAdapter(graphEncoder: subencoder),
                                  linesDropped: nil,
                                  unlimited: false)
        }
    }

    // A previous revision must carry rowids, as one loaded from the database does.
    private func assignRowIDs(_ record: iTermEncoderGraphRecord) {
        if record.rowid == nil {
            nextRowID += 1
            record.rowid = NSNumber(value: nextRowID)
        }
        for child in record.graphRecords {
            assignRowIDs(child)
        }
    }

    private func committedRecord(_ encoder: iTermGraphEncoder) throws -> iTermEncoderGraphRecord {
        let record = try XCTUnwrap(encoder.record)
        assignRowIDs(record)
        return record
    }

    // The first frame's pixels as RGBA. The test images are opaque, so premultiplied and straight
    // alpha agree.
    private func rgba(_ image: iTermImage) throws -> Data {
        let nsimage = try XCTUnwrap(image.images.firstObject as? NSImage)
        let cgImage = try XCTUnwrap(nsimage.cgImage(forProposedRect: nil, context: nil, hints: nil))
        var data = Data(count: cgImage.width * cgImage.height * 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress,
                                    width: cgImage.width,
                                    height: cgImage.height,
                                    bitsPerComponent: 8,
                                    bytesPerRow: cgImage.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        }
        return data
    }
}
