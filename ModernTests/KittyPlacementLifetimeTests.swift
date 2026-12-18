//
//  KittyPlacementLifetimeTests.swift
//  ModernTests
//
//  How long kitty graphics images and placements live, as kitty 0.51.1 does it: a placement
//  belongs to its image and goes when the image goes; a relative placement's parent is the
//  placement it was created against; chains of parents are at most nine placements long; the
//  image store is bounded by its quota; placements that scroll out of the scrollback are removed;
//  and the draw objects are rebuilt once per frame, not once per command.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class KittyPlacementLifetimeTests: XCTestCase {
    private final class Delegate: NSObject, KittyImageControllerDelegate {
        var reports = [String]()
        var cursor = VT100GridAbsCoord(x: 0, y: 0)
        func kittyImageControllerReport(message: String) {
            reports.append(message)
        }
        func kittyImageControllerPlacementsDidChange() {}
        func kittyImageControllerCursorCoord() -> VT100GridAbsCoord {
            return cursor
        }
        func kittyImageControllerMoveCursor(dx: Int, dy: Int) {}
        func kittyImageControllerCellSize() -> NSSize {
            return NSSize(width: 10, height: 20)
        }
        func kittyImageControllerScreenAbsLine() -> Int64 {
            return 0
        }
    }

    // KittyImageController.delegate is weak, so the tests keep their delegates alive here.
    private var delegates = [Delegate]()

    private func makeController(budget: Int? = nil) -> (KittyImageController, Delegate) {
        let delegate = Delegate()
        delegates.append(delegate)
        let controller = budget.map { KittyImageController(imageCacheBudget: $0) } ?? KittyImageController()
        controller.delegate = delegate
        return (controller, delegate)
    }

    private func run(_ controller: KittyImageController, _ apc: String) {
        controller.execute(command: KittyImageCommand(apc)!)
    }

    private func reply(_ body: String) -> String {
        return "\u{1B}_G" + body + "\u{1B}\\"
    }

    // Raw RGBA pixels, width x height, all of one byte value, base64 encoded.
    private func rgba(width: Int, height: Int, byte: UInt8 = 0xff) -> String {
        return Data(repeating: byte, count: width * height * 4).base64EncodedString()
    }

    // MARK: - Depth limit of parent chains

    // kitty accepts a chain of nine placements. The tenth would have nine ancestors and is
    // refused with ETOODEEP and not created, so a placement relative to it has no parent.
    func testChainOfParentsIsLimitedToNinePlacements() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=32,s=1,v=1,i=101,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=p,i=101,p=1")
        for k in 2...11 {
            run(controller, "a=p,i=101,p=\(k),P=101,Q=\(k - 1)")
        }
        var expected = (1...9).map { reply("i=101,p=\($0);OK") }
        expected.append(reply("i=101,p=10;ETOODEEP:Too many levels of parent references"))
        expected.append(reply("i=101,p=11;ENOPARENT:Put command refers to a parent image placement with id: 101 and placement id: 10 that does not exist"))
        XCTAssertEqual(delegate.reports, expected)
        XCTAssertTrue(controller.hasPlacement(imageID: 101, placementID: 9))
        XCTAssertFalse(controller.hasPlacement(imageID: 101, placementID: 10))
        XCTAssertFalse(controller.hasPlacement(imageID: 101, placementID: 11))
    }

    // Resolving where relative placements go costs at most the depth limit per placement, and
    // does not grow with the number of other placements.
    func testResolvingRelativePlacementsIsLinear() {
        let (controller, _) = makeController()
        run(controller, "a=t,f=32,s=1,v=1,i=101,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=t,f=32,s=1,v=1,i=102,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=p,i=101,p=1,q=2")
        for k in 2...9 {
            run(controller, "a=p,i=101,p=\(k),P=101,Q=\(k - 1),q=2")
        }
        for _ in 0..<200 {
            run(controller, "a=p,i=102,q=2")
        }
        let before = controller.parentResolutionWork
        XCTAssertEqual(controller.draws().count, 209)
        let work = controller.parentResolutionWork - before
        // The nine chained placements have 0 + 1 + ... + 8 = 36 ancestors in all.
        XCTAssertLessThanOrEqual(work, 36)
    }

    // MARK: - Eviction cannot create a parent cycle

    // On a small budget, image 1 is retransmitted wider while a placement of it is relative to
    // image 2, a second placement of image 2 is made relative to image 1, and a third image
    // evicts image 1. As in kitty, the retransmit deletes the old placements of image 1 and the
    // eviction deletes the new one together with the placements relative to it, so no cycle of
    // parents can form.
    func testEvictionCannotCreateAParentCycle() {
        let (controller, delegate) = makeController(budget: 100)
        run(controller, "a=t,f=32,s=1,v=1,i=2,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=t,f=32,s=1,v=1,i=1,q=2;" + rgba(width: 1, height: 1))
        // Every placement has the default placement id 0.
        run(controller, "a=p,i=2,q=2")
        run(controller, "a=p,i=1,P=2,q=2")
        run(controller, "a=t,f=32,s=2,v=1,i=1,q=2;" + rgba(width: 2, height: 1))
        run(controller, "a=p,i=1,q=2")
        run(controller, "a=p,i=2,P=1")
        XCTAssertEqual(delegate.reports, [reply("i=2;OK")])
        // 23x1 RGBA is 92 bytes: with images 1 (8 bytes) and 2 (4 bytes) that exceeds 100 and
        // evicts image 1, the least recently used.
        run(controller, "a=t,f=32,s=23,v=1,i=3,q=2;" + rgba(width: 23, height: 1))
        // Only the first, absolute placement of image 2 remains: the retransmit deleted the old
        // placement of image 1, and the eviction deleted the new one and the placement of image 2
        // that was relative to it.
        let draws = controller.draws()
        XCTAssertEqual(draws.map { "\($0.imageID)/\($0.placementID)" }, ["2/0"])
        XCTAssertEqual(draws.first?.destinationFrame, NSRect(x: 0, y: 0, width: 1, height: 1))
    }

    // MARK: - A parent is the placement the child was created against

    // Parent at (2,2), child H=3 at (2,5). A second placement of the parent image at
    // (8,20) does not move the child. A third placement of the parent image relative to the
    // child's image is not a cycle and lands at (5,5). Rows and columns are 1-based as CSI 6 n
    // reports them; cells are 10x20 pixels here.
    func testChildStaysWithTheParentItWasCreatedAgainst() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=32,s=1,v=1,i=3501,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=t,f=32,s=1,v=1,i=3502,q=2;" + rgba(width: 1, height: 1))
        delegate.cursor = VT100GridAbsCoord(x: 1, y: 1)
        run(controller, "a=p,i=3501,q=2")
        run(controller, "a=p,i=3502,P=3501,H=3,q=2")
        delegate.cursor = VT100GridAbsCoord(x: 19, y: 7)
        run(controller, "a=p,i=3501,q=2")
        func childOrigins() -> [NSPoint] {
            return controller.draws().filter { $0.imageID == 3502 }.map { $0.destinationFrame.origin }
        }
        XCTAssertEqual(childOrigins(), [NSPoint(x: 40, y: 20)])

        run(controller, "a=p,i=3501,P=3502,V=3")
        XCTAssertEqual(delegate.reports, [reply("i=3501;OK")])
        // Draws with equal z are not in a defined order, so compare the set of origins.
        let parentImageOrigins = Set(controller.draws().filter { $0.imageID == 3501 }.map {
            "\(Int($0.destinationFrame.origin.x)),\(Int($0.destinationFrame.origin.y))"
        })
        XCTAssertEqual(parentImageOrigins, ["10,20", "190,140", "40,80"])
        XCTAssertEqual(childOrigins(), [NSPoint(x: 40, y: 20)])
    }

    // MARK: - Retransmitting an id deletes the old image and its placements

    // As in kitty, after `a=t,i=2601` again, the direct and the virtual placement are both gone; a
    // placeholder draws nothing until a new virtual placement is made, which shows the new bitmap.
    func testRetransmitDeletesDirectAndVirtualPlacements() {
        let (controller, _) = makeController()
        run(controller, "a=t,f=32,s=1,v=1,i=2601,q=2;" + rgba(width: 1, height: 1, byte: 0x11))
        run(controller, "a=p,i=2601,q=2")
        run(controller, "a=p,i=2601,U=1,c=2,r=1,q=2")
        let oldUniqueID = controller.draws()[0].imageUniqueID
        XCTAssertEqual(controller.draws().count, 2)

        run(controller, "a=t,f=32,s=1,v=1,i=2601,q=2;" + rgba(width: 1, height: 1, byte: 0x22))
        XCTAssertEqual(controller.draws().count, 0)
        XCTAssertNil(KittyPlaceholderDrawIndex(draws: controller.draws()).draw(imageID: 2601, placementID: 0))

        run(controller, "a=p,i=2601,U=1,c=2,r=1,q=2")
        run(controller, "a=p,i=2601,q=2")
        let draws = controller.draws()
        XCTAssertEqual(draws.count, 2)
        XCTAssertFalse(draws.contains { $0.imageUniqueID == oldUniqueID })
        XCTAssertNotNil(KittyPlaceholderDrawIndex(draws: draws).draw(imageID: 2601, placementID: 0))
    }

    // The same for a transmit-and-display: only the new placement remains.
    func testRetransmitAndDisplayLeavesOnlyTheNewPlacement() {
        let (controller, _) = makeController()
        run(controller, "a=T,f=32,s=1,v=1,i=2601,q=2;" + rgba(width: 1, height: 1, byte: 0x11))
        run(controller, "a=p,i=2601,U=1,c=2,r=1,q=2")
        let oldUniqueID = controller.draws()[0].imageUniqueID
        run(controller, "a=T,f=32,s=1,v=1,i=2601,q=2;" + rgba(width: 1, height: 1, byte: 0x22))
        let draws = controller.draws()
        XCTAssertEqual(draws.count, 1)
        XCTAssertFalse(draws[0].virtual)
        XCTAssertNotEqual(draws[0].imageUniqueID, oldUniqueID)
    }

    // MARK: - The quota bounds image memory

    // kitty keeps 83 of 200 images of 4 MB under its 320 MB quota. Here each 8x8 RGBA
    // image costs 256 bytes and the budget holds 83 of them. Images sent without an id are each
    // counted, so the oldest go with their placements.
    func testIdlessImagesAreCountedAgainstTheQuota() {
        let (controller, _) = makeController(budget: 83 * 256 + 100)
        for _ in 0..<200 {
            run(controller, "a=T,f=32,s=8,v=8,C=1,q=2;" + rgba(width: 8, height: 8))
        }
        XCTAssertEqual(controller.draws().count, 83)
        XCTAssertEqual(controller.storedImageCount, 83)
    }

    // An image with neither an id nor a number can never be displayed by a later command, so
    // kitty frees it at the next transmission once it has no placements.
    func testIdlessImageWithoutPlacementsIsFreed() {
        let (controller, _) = makeController()
        run(controller, "a=t,f=32,s=1,v=1,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=t,f=32,s=1,v=1,i=5,q=2;" + rgba(width: 1, height: 1))
        XCTAssertEqual(controller.storedImageCount, 1)
    }

    // Over the quota, kitty first removes images that have no placements, even ones with an id
    // and even when they were used more recently than an image that has placements.
    func testOverQuotaImagesWithoutPlacementsGoFirst() {
        let (controller, delegate) = makeController(budget: 600)
        run(controller, "a=T,f=32,s=8,v=8,i=1,q=2;" + rgba(width: 8, height: 8))
        run(controller, "a=t,f=32,s=8,v=8,i=2,q=2;" + rgba(width: 8, height: 8))
        run(controller, "a=t,f=32,s=8,v=8,i=3,q=2;" + rgba(width: 8, height: 8))
        XCTAssertTrue(controller.hasPlacement(imageID: 1, placementID: 0))
        XCTAssertEqual(controller.storedImageCount, 2)
        run(controller, "a=p,i=2")
        XCTAssertEqual(delegate.reports, [reply("i=2;ENOENT:Put command refers to non-existent image with id: 2 and number: 0")])
    }

    // MARK: - One placement per image and placement id

    // kitty keeps one placement per image and nonzero placement id, virtual or not, and a put
    // with that id updates it in place. So making placement 5 of image 1 virtual replaces the
    // direct placement 5 instead of adding a second one, the child stays attached to it, and
    // making placement 5 relative to that child is a cycle.
    func testVirtualPutReplacesDirectPlacementWithTheSameId() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=32,s=1,v=1,i=1,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=t,f=32,s=1,v=1,i=2,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=p,i=1,p=5,q=2")
        run(controller, "a=p,i=2,p=1,P=1,Q=5,q=2")
        run(controller, "a=p,i=1,p=5,U=1,q=2")
        XCTAssertEqual(controller.draws().filter { $0.imageID == 1 && $0.placementID == 5 }.map(\.virtual), [true])
        run(controller, "a=p,i=1,p=5,P=2,Q=1")
        XCTAssertEqual(delegate.reports, [reply("i=1,p=5;ECYCLE:This parent reference creates a cycle")])
        XCTAssertTrue(controller.hasPlacement(imageID: 2, placementID: 1))
    }

    // MARK: - A retransmission deletes the old image when it starts

    // kitty frees the existing image's placements and data when a transmission under its id
    // starts, even if the new data then fails to load. Until the next transmission starts, a put
    // names an image that could not load its data; after that, no image.
    func testFailedRetransmitStillDeletesTheOldImage() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=32,s=1,v=1,i=7,q=2;" + rgba(width: 1, height: 1))
        XCTAssertEqual(controller.draws().count, 1)
        run(controller, "a=t,f=100,i=7,q=2;" + Data("not an image".utf8).base64EncodedString())
        XCTAssertFalse(controller.hasPlacement(imageID: 7, placementID: 0))
        XCTAssertEqual(controller.draws().count, 0)
        run(controller, "a=p,i=7")
        run(controller, "a=t,f=32,s=1,v=1,i=8,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=p,i=7")
        XCTAssertEqual(delegate.reports, [
            reply("i=7;ENOENT:Put command refers to image with id: 7 that could not load its data"),
            reply("i=7;ENOENT:Put command refers to non-existent image with id: 7 and number: 0")])
    }

    // The first chunk of a chunked retransmission starts it, so the old placements are gone then.
    func testChunkedRetransmitDeletesOldPlacementsAtTheFirstChunk() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=32,s=2,v=2,i=7,q=2;" + rgba(width: 2, height: 2, byte: 0x11))
        XCTAssertEqual(controller.draws().count, 1)
        let half = Data(repeating: 0x22, count: 8).base64EncodedString()
        run(controller, "a=t,f=32,s=2,v=2,i=7,m=1,q=2;" + half)
        XCTAssertFalse(controller.hasPlacement(imageID: 7, placementID: 0))
        XCTAssertEqual(controller.draws().count, 0)
        run(controller, "m=0;" + half)
        run(controller, "a=p,i=7")
        XCTAssertEqual(delegate.reports, [reply("i=7;OK")])
    }

    // A guard for the invariant that a query never changes the stored images; not a test of a
    // finding. A query never touches a stored image, whether or not its data loads.
    func testQueryWithAnExistingIdDeletesNothing() {
        let (controller, _) = makeController()
        run(controller, "a=T,f=32,s=1,v=1,i=7,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=q,f=32,s=1,v=1,i=7,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=q,f=100,i=7,q=2;" + Data("not an image".utf8).base64EncodedString())
        XCTAssertTrue(controller.hasPlacement(imageID: 7, placementID: 0))
        XCTAssertEqual(controller.draws().count, 1)
    }

    // MARK: - Eviction, placement counts and re-parenting

    // A guard for the invariant that eviction removes only the evicted image's placements; not a
    // test of a finding. Evicting an image with no id removes its own placements and no others.
    func testEvictingIdlessImageRemovesOnlyItsOwnPlacements() {
        let (controller, _) = makeController(budget: 2 * 256 + 100)
        run(controller, "a=T,f=32,s=8,v=8,p=1,C=1,q=2;" + rgba(width: 8, height: 8))
        run(controller, "a=T,f=32,s=8,v=8,p=2,C=1,q=2;" + rgba(width: 8, height: 8))
        run(controller, "a=T,f=32,s=8,v=8,i=9,C=1,q=2;" + rgba(width: 8, height: 8))
        let names = Set(controller.draws().map { "\($0.imageID)/\($0.placementID)" })
        XCTAssertEqual(names, ["0/2", "9/0"])
    }

    // A guard for the invariant that the per-image placement count stays exact when a placement is
    // replaced; not a test of a finding. Replacing a placement leaves its image with one placement, so deleting that placement leaves
    // the image with none, and it is the first to go when the store is over its budget.
    func testReplacedPlacementIsCountedOnce() {
        let (controller, delegate) = makeController(budget: 2 * 256 + 100)
        run(controller, "a=T,f=32,s=8,v=8,i=2,C=1,q=2;" + rgba(width: 8, height: 8))
        run(controller, "a=T,f=32,s=8,v=8,i=1,p=5,C=1,q=2;" + rgba(width: 8, height: 8))
        run(controller, "a=p,i=1,p=5,C=1,q=2")
        run(controller, "a=d,d=i,i=1,p=5,q=2")
        run(controller, "a=t,f=32,s=8,v=8,i=3,q=2;" + rgba(width: 8, height: 8))
        XCTAssertTrue(controller.hasPlacement(imageID: 2, placementID: 0))
        XCTAssertEqual(controller.storedImageCount, 2)
        run(controller, "a=p,i=1")
        XCTAssertEqual(delegate.reports, [reply("i=1;ENOENT:Put command refers to non-existent image with id: 1 and number: 0")])
    }

    // A guard for the invariant that the per-image placement count stays exact when placements are
    // removed because their parent was deleted; not a test of a finding. As in kitty, such a
    // placement is removed when the draws are next built, it no longer counts for its image, and
    // its image, left with no placements, is freed.
    func testPlacementRemovedByCascadeIsNotCounted() {
        let (controller, _) = makeController(budget: 3 * 256 + 100)
        run(controller, "a=T,f=32,s=8,v=8,i=4,C=1,q=2;" + rgba(width: 8, height: 8))
        run(controller, "a=T,f=32,s=8,v=8,i=2,p=1,C=1,q=2;" + rgba(width: 8, height: 8))
        run(controller, "a=t,f=32,s=8,v=8,i=1,q=2;" + rgba(width: 8, height: 8))
        run(controller, "a=p,i=1,p=1,P=2,Q=1,q=2")
        run(controller, "a=d,d=i,i=2,p=1,q=2")
        _ = controller.draws()
        XCTAssertFalse(controller.hasPlacement(imageID: 1, placementID: 1))
        XCTAssertTrue(controller.placementCountsAreExact)
        // Images 4 and 2 remain; image 1 was freed with its last placement.
        XCTAssertEqual(controller.storedImageCount, 2)
        XCTAssertTrue(controller.hasPlacement(imageID: 4, placementID: 0))
    }

    // A guard for the invariant that placements never form a cycle of parents; not a test of a
    // finding. Making an existing placement relative to its own child is a cycle; the placement is
    // left as it was.
    func testReparentingIntoACycleIsRefused() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=32,s=1,v=1,i=1,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=t,f=32,s=1,v=1,i=2,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=p,i=1,p=1,q=2")
        run(controller, "a=p,i=2,p=1,P=1,Q=1,H=2,q=2")
        run(controller, "a=p,i=1,p=1,P=2,Q=1")
        XCTAssertEqual(delegate.reports, [reply("i=1,p=1;ECYCLE:This parent reference creates a cycle")])
        let origins = Set(controller.draws().map { "\($0.imageID):\(Int($0.destinationFrame.minX))" })
        XCTAssertEqual(origins, ["1:0", "2:20"])
    }

    // A guard for the invariant that no placement has more than eight ancestors; not a test of a
    // finding. Making an existing placement relative to the last of a chain of nine would give it
    // nine ancestors.
    func testReparentingTooDeepIsRefused() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=32,s=1,v=1,i=101,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=t,f=32,s=1,v=1,i=102,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=p,i=101,p=1,q=2")
        for k in 2...9 {
            run(controller, "a=p,i=101,p=\(k),P=101,Q=\(k - 1),q=2")
        }
        run(controller, "a=p,i=102,p=1,q=2")
        run(controller, "a=p,i=102,p=1,P=101,Q=9")
        XCTAssertEqual(delegate.reports, [reply("i=102,p=1;ETOODEEP:Too many levels of parent references")])
        XCTAssertTrue(controller.hasPlacement(imageID: 102, placementID: 1))
    }
}

// Pruning and rebuilding of the draws through the real parser and screen.
final class KittyPlacementLifetimeScreenTests: XCTestCase {
    private var session = FakeSession()

    // A 64x64 red square encoded as PNG.
    private let redPNGBase64 = "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAeUlEQVR4nO3PQQkAMAzAwAqrfxUTMxF7HINABFzm7H7dcEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFj108cEE8uoIF1wAAAABJRU5ErkJggg=="

    override func setUp() {
        super.setUp()
        session = FakeSession()
    }

    private func makeScreen(width: Int32, height: Int32, maxScrollbackLines: Int32) -> VT100Screen {
        let config = VT100MutableScreenConfiguration()
        config.sessionGuid = "KittyPlacementLifetimeScreenTests"
        config.cellSize = NSSize(width: 7, height: 14)
        config.backingScaleFactor = 1
        config.maxScrollbackLines = maxScrollbackLines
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

    // A placement whose rows have all left the scrollback is removed, as kitty
    // removes it when the lines scroll off.
    func testPlacementScrolledOutOfTheScrollbackIsRemoved() {
        let screen = makeScreen(width: 20, height: 5, maxScrollbackLines: 10)
        feed(screen, kitty("a=T,f=100,t=d,i=1,c=1,r=1,q=2", payload: redPNGBase64))
        var drawsBefore = -1
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            drawsBefore = mutableState.kittyImageDraws.count
        })
        XCTAssertEqual(drawsBefore, 1)

        feed(screen, String(repeating: "\r\n", count: 30))
        var drawsAfter = -1
        var placementExists = true
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            drawsAfter = mutableState.kittyImageDraws.count
            placementExists = mutableState.kittyImageController.hasPlacement(imageID: 1, placementID: 0)
        })
        XCTAssertEqual(drawsAfter, 0)
        XCTAssertFalse(placementExists)
    }

    // Puts do not each rebuild the draw objects; they are rebuilt when the
    // screen reads them, which happens about once per frame.
    func testPutsDoNotEachRebuildTheDraws() {
        let screen = makeScreen(width: 20, height: 5, maxScrollbackLines: 10)
        feed(screen, kitty("a=t,f=100,t=d,i=1,q=2", payload: redPNGBase64))
        var buildsBefore = 0
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            buildsBefore = mutableState.kittyImageController.drawsBuildCount
        })
        let puts = 2000
        feed(screen, String(repeating: kitty("a=p,i=1,q=2,C=1"), count: puts))
        var builds = 0
        var drawCount = 0
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            drawCount = mutableState.kittyImageDraws.count
            builds = mutableState.kittyImageController.drawsBuildCount - buildsBefore
        })
        XCTAssertEqual(drawCount, puts)
        // Each sync may rebuild once; there are far fewer syncs than puts.
        XCTAssertLessThan(builds, puts / 10)
    }

    private func inspect(_ screen: VT100Screen, _ block: (VT100ScreenMutableState) -> Void) {
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            block(mutableState)
        })
    }

    // Lines leaving a full scrollback cost no rebuild of the draws while no placement
    // has scrolled out.
    func testScrollingThatRemovesNoPlacementDoesNotRebuildTheDraws() {
        let screen = makeScreen(width: 20, height: 5, maxScrollbackLines: 10)
        feed(screen, String(repeating: "\r\n", count: 20))
        feed(screen, kitty("a=T,f=100,t=d,i=1,c=1,r=1,C=1,q=2", payload: redPNGBase64))
        var buildsBefore = 0
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageDraws.count, 1)
            buildsBefore = mutableState.kittyImageController.drawsBuildCount
        }
        for _ in 0..<8 {
            feed(screen, "\r\n")
            inspect(screen) { mutableState in
                XCTAssertEqual(mutableState.kittyImageDraws.count, 1)
            }
        }
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.drawsBuildCount, buildsBefore)
        }
        feed(screen, String(repeating: "\r\n", count: 20))
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageDraws.count, 0)
        }
    }

    // As in kitty, a placement is removed when the row it was put on leaves the
    // scrollback, wherever its parent places it. Here the child was put on row 1 and drawn at
    // row 21, ten rows below its parent on row 11. Seven lines leave a scrollback of 5.
    func testRelativePlacementIsPrunedByTheRowItWasPutOn() {
        let screen = makeScreen(width: 20, height: 30, maxScrollbackLines: 5)
        feed(screen, kitty("a=t,f=100,t=d,i=1,q=2", payload: redPNGBase64))
        feed(screen, kitty("a=t,f=100,t=d,i=2,q=2", payload: redPNGBase64))
        feed(screen, "\u{1b}[11;1H" + kitty("a=p,i=1,p=1,c=1,r=1,C=1,q=2"))
        feed(screen, "\u{1b}[1;1H" + kitty("a=p,i=2,p=2,P=1,Q=1,V=10,c=1,r=1,q=2"))
        feed(screen, "\u{1b}[30;1H" + String(repeating: "\r\n", count: 12))
        inspect(screen) { mutableState in
            _ = mutableState.kittyImageDraws
            XCTAssertTrue(mutableState.kittyImageController.hasPlacement(imageID: 1, placementID: 1))
            XCTAssertFalse(mutableState.kittyImageController.hasPlacement(imageID: 2, placementID: 2))
        }
    }

    // A child of a virtual placement is kept while the row it was put on is in the
    // scrollback, even though the virtual parent was made on a row that has left it.
    func testChildOfVirtualPlacementIsKeptWhileItsRowIsRetained() {
        let screen = makeScreen(width: 20, height: 30, maxScrollbackLines: 5)
        feed(screen, kitty("a=t,f=100,t=d,i=1,q=2", payload: redPNGBase64))
        feed(screen, kitty("a=t,f=100,t=d,i=2,q=2", payload: redPNGBase64))
        feed(screen, "\u{1b}[1;1H" + kitty("a=p,i=1,p=1,U=1,c=1,r=1,q=2"))
        feed(screen, "\u{1b}[11;1H" + kitty("a=p,i=2,p=2,P=1,Q=1,c=1,r=1,q=2"))
        feed(screen, "\u{1b}[30;1H" + String(repeating: "\r\n", count: 12))
        inspect(screen) { mutableState in
            _ = mutableState.kittyImageDraws
            XCTAssertTrue(mutableState.kittyImageController.hasPlacement(imageID: 1, placementID: 1))
            XCTAssertTrue(mutableState.kittyImageController.hasPlacement(imageID: 2, placementID: 2))
        }
    }

    // A guard for the invariant that removing a placement removes the placements relative to it;
    // not a test of a finding. When a parent's row leaves the scrollback the parent is removed, and
    // its child with it, even though the child's own row is still there.
    func testChildIsRemovedWithItsScrolledOutParent() {
        let screen = makeScreen(width: 20, height: 30, maxScrollbackLines: 5)
        feed(screen, kitty("a=t,f=100,t=d,i=1,q=2", payload: redPNGBase64))
        feed(screen, kitty("a=t,f=100,t=d,i=2,q=2", payload: redPNGBase64))
        feed(screen, "\u{1b}[1;1H" + kitty("a=p,i=1,p=1,c=1,r=1,C=1,q=2"))
        feed(screen, "\u{1b}[11;1H" + kitty("a=p,i=2,p=2,P=1,Q=1,V=10,c=1,r=1,q=2"))
        feed(screen, "\u{1b}[30;1H" + String(repeating: "\r\n", count: 12))
        inspect(screen) { mutableState in
            _ = mutableState.kittyImageDraws
            XCTAssertFalse(mutableState.kittyImageController.hasPlacement(imageID: 1, placementID: 1))
            XCTAssertFalse(mutableState.kittyImageController.hasPlacement(imageID: 2, placementID: 2))
        }
    }
}
