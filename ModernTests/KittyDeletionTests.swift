//
//  KittyDeletionTests.swift
//  ModernTests
//
//  The kitty graphics delete command (a=d), as kitty 0.51.1 carries it out. A lowercase letter
//  removes placements and keeps the image data; an uppercase letter also frees an image that the
//  command left with no placements. Deleting by position, by z-index or everything on the screen
//  never touches virtual placements, and deleting everything touches only placements that reach
//  the screen. Deletes by position select a relative placement by the cell where it was put, not
//  where it is drawn. A placement id on an image without an id is ignored. Any delete kitty accepts abandons a chunked transmission
//  in progress. When a parent placement goes, its children stay until the draws are next built,
//  which is when kitty removes them (when it builds the next frame); then they go, and an image
//  they leave with no placements is freed.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class KittyDeletionTests: XCTestCase {
    private final class Delegate: NSObject, KittyImageControllerDelegate {
        var reports = [String]()
        var cursor = VT100GridAbsCoord(x: 0, y: 0)
        var cursorMoves = 0
        // The absolute line number of the first row of the screen. Lines above it are in the
        // scrollback.
        var screenAbsLine: Int64 = 0
        func kittyImageControllerReport(message: String) {
            reports.append(message)
        }
        func kittyImageControllerPlacementsDidChange() {}
        func kittyImageControllerCursorCoord() -> VT100GridAbsCoord {
            return cursor
        }
        func kittyImageControllerMoveCursor(dx: Int, dy: Int) {
            cursorMoves += 1
        }
        func kittyImageControllerCellSize() -> NSSize {
            return NSSize(width: 10, height: 20)
        }
        func kittyImageControllerScreenAbsLine() -> Int64 {
            return screenAbsLine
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

    // Transmits a 1x1 image under the given id without a reply.
    private func transmit(_ controller: KittyImageController, id: Int) {
        run(controller, "a=t,f=32,s=1,v=1,i=\(id),q=2;" + rgba(width: 1, height: 1))
    }

    private func okReply(_ id: Int) -> String {
        return reply("i=\(id);OK")
    }

    private func notFoundReply(_ id: Int) -> String {
        return reply("i=\(id);ENOENT:Put command refers to non-existent image with id: \(id) and number: 0")
    }

    // Asks whether image `id` is stored by putting it, and returns the reply. The put adds a
    // placement with placement id 99 that does not move the cursor.
    private func probe(_ controller: KittyImageController, _ delegate: Delegate, id: Int) -> String? {
        delegate.reports = []
        run(controller, "a=p,i=\(id),C=1")
        let result = delegate.reports.last
        delegate.reports = []
        return result
    }

    // MARK: - Lowercase keeps the image data, uppercase frees it

    // kitty: after `a=d,d=i,i=2001` a put of 2001 succeeds; after `d=I` it fails.
    func testDeleteByIdKeepsTheImageForLowercaseAndFreesItForUppercase() {
        let (controller, delegate) = makeController()
        transmit(controller, id: 2001)
        run(controller, "a=p,i=2001,q=2")
        run(controller, "a=d,d=i,i=2001")
        XCTAssertEqual(probe(controller, delegate, id: 2001), okReply(2001))
        run(controller, "a=d,d=I,i=2001")
        XCTAssertEqual(probe(controller, delegate, id: 2001), notFoundReply(2001))
        XCTAssertTrue(controller.placementCountsAreExact)
    }

    // kitty: after `a=d,d=n,I=77` a put by number 77 still finds image 1; after `d=N` it does not.
    func testDeleteByNumberKeepsTheImageForLowercaseAndFreesItForUppercase() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=32,s=1,v=1,I=77;" + rgba(width: 1, height: 1))
        XCTAssertEqual(delegate.reports, [reply("i=1,I=77;OK")])
        run(controller, "a=p,I=77,q=2")
        delegate.reports = []
        run(controller, "a=d,d=n,I=77")
        run(controller, "a=p,I=77,C=1")
        run(controller, "a=d,d=N,I=77")
        run(controller, "a=p,I=77,C=1")
        XCTAssertEqual(delegate.reports, [
            reply("i=1,I=77;OK"),
            reply(",I=77;ENOENT:Put command refers to non-existent image with id: 0 and number: 77")])
    }

    // kitty: `a=d,d=r,x=2011,y=2012` keeps all three images; `d=R` frees 2011 and 2012.
    func testDeleteByRangeKeepsTheImagesForLowercaseAndFreesThemForUppercase() {
        let (controller, delegate) = makeController()
        for id in 2011...2013 {
            transmit(controller, id: id)
            run(controller, "a=p,i=\(id),q=2")
        }
        run(controller, "a=d,d=r,x=2011,y=2012")
        for id in 2011...2013 {
            XCTAssertEqual(probe(controller, delegate, id: id), okReply(id))
        }
        run(controller, "a=d,d=R,x=2011,y=2012")
        XCTAssertEqual(probe(controller, delegate, id: 2011), notFoundReply(2011))
        XCTAssertEqual(probe(controller, delegate, id: 2012), notFoundReply(2012))
        XCTAssertEqual(probe(controller, delegate, id: 2013), okReply(2013))
    }

    // An image whose data was deleted by a retransmission that then failed has no placements. A
    // lowercase range delete leaves it, so a put still learns that it could not load its data; an
    // uppercase range delete frees it.
    func testLowercaseRangeDeleteKeepsAnImageLeftUnloaded() {
        let (controller, delegate) = makeController()
        transmit(controller, id: 5)
        run(controller, "a=t,f=100,i=5,q=2;" + Data("not an image".utf8).base64EncodedString())
        run(controller, "a=d,d=r,x=5,y=5")
        XCTAssertEqual(probe(controller, delegate, id: 5),
                       reply("i=5;ENOENT:Put command refers to image with id: 5 that could not load its data"))
        run(controller, "a=d,d=R,x=5,y=5")
        XCTAssertEqual(probe(controller, delegate, id: 5), notFoundReply(5))
    }

    // MARK: - Deleting everything touches only the screen

    // kitty removes, for `a=d`, only the non-virtual placements whose rows reach the screen. A
    // placement in the scrollback stays, as does a virtual placement, and every image stays
    // stored. Cells are 10x20 pixels and the screen starts at absolute line 10.
    func testDeleteAllRemovesOnlyPlacementsThatReachTheScreen() {
        let (controller, delegate) = makeController()
        delegate.screenAbsLine = 10
        for id in 2101...2104 {
            transmit(controller, id: id)
        }
        // Rows 1 and 2: in the scrollback.
        delegate.cursor = VT100GridAbsCoord(x: 1, y: 1)
        run(controller, "a=p,i=2101,c=4,r=2,C=1,q=2")
        // Rows 12 and 13: on the screen.
        delegate.cursor = VT100GridAbsCoord(x: 1, y: 12)
        run(controller, "a=p,i=2102,c=4,r=2,C=1,q=2")
        // Virtual.
        run(controller, "a=p,i=2103,U=1,c=4,r=2,q=2")
        // Rows 9 and 10: the last row is the first row of the screen.
        delegate.cursor = VT100GridAbsCoord(x: 1, y: 9)
        run(controller, "a=p,i=2104,c=4,r=2,C=1,q=2")

        run(controller, "a=d")
        XCTAssertTrue(controller.hasPlacement(imageID: 2101, placementID: 0))
        XCTAssertFalse(controller.hasPlacement(imageID: 2102, placementID: 0))
        XCTAssertTrue(controller.hasPlacement(imageID: 2103, placementID: 0))
        XCTAssertFalse(controller.hasPlacement(imageID: 2104, placementID: 0))
        XCTAssertNotNil(KittyPlaceholderDrawIndex(draws: controller.draws()).draw(imageID: 2103, placementID: 0))
        XCTAssertEqual(controller.storedImageCount, 4)
        for id in 2101...2104 {
            XCTAssertEqual(probe(controller, delegate, id: id), okReply(id))
        }
    }

    // MARK: - Virtual placements survive deletes by position, z-index and screen

    // kitty: a virtual placement made with the cursor at the top left survives `a=d` with d = c,
    // p, q, x, y, z, their capitals, a and A, and its image stays stored. Only i and I (and n, N,
    // r, R) remove it.
    func testDeletesByPositionZIndexAndScreenNeverTouchVirtualPlacements() {
        for keys in ["d=c", "d=p,x=1,y=1", "d=q,x=1,y=1,z=0", "d=x,x=1", "d=y,y=1", "d=z,z=0",
                     "d=C", "d=P,x=1,y=1", "d=Q,x=1,y=1,z=0", "d=X,x=1", "d=Y,y=1", "d=Z,z=0",
                     "d=a", "d=A"] {
            let (controller, _) = makeController()
            transmit(controller, id: 2201)
            run(controller, "a=p,i=2201,U=1,c=4,r=2,q=2")
            run(controller, "a=d," + keys)
            XCTAssertTrue(controller.hasPlacement(imageID: 2201, placementID: 0), keys)
            XCTAssertEqual(controller.storedImageCount, 1, keys)
        }
    }

    // d=i and d=I do remove a virtual placement; d=I frees its image and d=i keeps it.
    func testDeleteByIdRemovesVirtualPlacements() {
        for keys in ["d=i,i=2215", "d=I,i=2215"] {
            let (controller, _) = makeController()
            transmit(controller, id: 2215)
            run(controller, "a=p,i=2215,U=1,c=4,r=2,q=2")
            run(controller, "a=d," + keys)
            XCTAssertFalse(controller.hasPlacement(imageID: 2215, placementID: 0), keys)
            XCTAssertEqual(controller.storedImageCount, keys.hasPrefix("d=I") ? 0 : 1, keys)
        }
    }

    // MARK: - d=i and d=I need an image id

    // kitty: `a=d,d=i` and `a=d,d=I` with no id delete nothing, not even the placement of an
    // image sent without an id.
    func testDeleteByIdWithoutAnIdDeletesNothing() {
        let (controller, _) = makeController()
        run(controller, "a=T,f=32,s=1,v=1,C=1,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=d,d=i")
        XCTAssertTrue(controller.hasPlacement(imageID: 0, placementID: 0))
        run(controller, "a=d,d=I")
        XCTAssertTrue(controller.hasPlacement(imageID: 0, placementID: 0))
        XCTAssertEqual(controller.draws().count, 1)
    }

    // MARK: - A delete abandons a chunked transmission

    // kitty: after the first chunk of `a=t,i=2401,f=100,m=1`, a delete abandons the upload, so the
    // final chunk is a new transmission with no id: it gets no reply and moves nothing, and image
    // 2401 does not exist.
    func testDeleteAbandonsAChunkedTransmission() {
        let (controller, delegate) = makeController()
        let png = KittyDeletionTests.redPNGBase64
        let half = png.count / 2 / 4 * 4
        let first = String(png.prefix(half))
        let rest = String(png.dropFirst(half))
        run(controller, "a=t,i=2401,f=100,m=1;" + first)
        run(controller, "a=d,d=i,i=55")
        run(controller, "m=0;" + rest)
        XCTAssertEqual(delegate.reports, [])
        run(controller, "a=p,i=2401")
        XCTAssertEqual(delegate.reports, [notFoundReply(2401)])
        XCTAssertEqual(delegate.cursorMoves, 0)
    }

    // MARK: - Uppercase deletes free images left without placements

    // kitty: after `a=d` with d = A, C, P, X, Y, Z or Q matching an image's only placement, or
    // `d=I` with a placement id, the image is freed. The lowercase letters keep it.
    func testUppercaseDeletesFreeAnImageLeftWithoutPlacements() {
        let cases: [(keys: String, freed: Bool)] = [
            ("d=A", true), ("d=a", false), ("d=C", true), ("d=c", false),
            ("d=P,x=1,y=1", true), ("d=p,x=1,y=1", false), ("d=X,x=1", true), ("d=Y,y=1", true),
            ("d=Z,z=0", true), ("d=z,z=0", false), ("d=Q,x=1,y=1,z=0", true),
            ("d=I,i=4320,p=7", true), ("d=i,i=4320,p=7", false)]
        for (keys, freed) in cases {
            let (controller, delegate) = makeController()
            transmit(controller, id: 4320)
            run(controller, "a=p,i=4320,p=7,q=2")
            run(controller, "a=d," + keys)
            XCTAssertFalse(controller.hasPlacement(imageID: 4320, placementID: 7), keys)
            XCTAssertEqual(probe(controller, delegate, id: 4320), freed ? notFoundReply(4320) : okReply(4320), keys)
        }
    }

    // kitty: when a parent placement is deleted, its child goes too, and the child's image, left
    // with no placements, is freed when the next frame is built. A put of the child's image in
    // the same burst still succeeds. Here the draws stand for the frame. The parent's image is
    // kept by a lowercase delete and freed by an uppercase one.
    func testDeletingAParentFreesTheChildsImageAtTheNextRebuild() {
        for keys in ["d=i,i=4330,p=1", "d=I,i=4330,p=1", "d=i,i=4330", "d=I,i=4330"] {
            let (controller, delegate) = makeController()
            transmit(controller, id: 4330)
            transmit(controller, id: 4331)
            run(controller, "a=p,i=4330,p=1")
            run(controller, "a=p,i=4331,p=1,P=4330,Q=1,H=2")
            run(controller, "a=d," + keys)
            run(controller, "a=p,i=4331,C=1,p=9")
            run(controller, "a=d,d=i,i=4331,p=9,q=2")
            XCTAssertEqual(delegate.reports, [reply("i=4330,p=1;OK"), reply("i=4331,p=1;OK"), reply("i=4331,p=9;OK")], keys)
            XCTAssertEqual(controller.draws().count, 0, keys)
            XCTAssertEqual(probe(controller, delegate, id: 4331), notFoundReply(4331), keys)
            XCTAssertEqual(probe(controller, delegate, id: 4330),
                           keys.hasPrefix("d=I") ? notFoundReply(4330) : okReply(4330), keys)
        }
    }

    // kitty treats a parent removed by a retransmission of its image the same way: the child stays
    // until the next frame is built, which removes it and frees its image, left with no
    // placements.
    func testRetransmittingAParentFreesTheChildsImageAtTheNextRebuild() {
        let (controller, delegate) = makeController()
        transmit(controller, id: 1)
        transmit(controller, id: 2)
        run(controller, "a=p,i=1,p=1,q=2")
        run(controller, "a=p,i=2,p=1,P=1,Q=1,q=2")
        transmit(controller, id: 1)
        XCTAssertTrue(controller.hasPlacement(imageID: 2, placementID: 1))
        XCTAssertEqual(controller.storedImageCount, 2)
        _ = controller.draws()
        XCTAssertFalse(controller.hasPlacement(imageID: 2, placementID: 1))
        XCTAssertEqual(controller.storedImageCount, 1)
        XCTAssertEqual(probe(controller, delegate, id: 2), notFoundReply(2))
        XCTAssertEqual(probe(controller, delegate, id: 1), okReply(1))
    }

    // The same when the parent's image is evicted to make room for another image.
    func testEvictingAParentFreesTheChildsImageAtTheNextRebuild() {
        // 8x8 RGBA costs 256 bytes, so the budget holds one 8x8 image and one 1x1 image but not
        // two 8x8 images.
        let (controller, delegate) = makeController(budget: 400)
        run(controller, "a=T,f=32,s=8,v=8,i=1,p=1,C=1,q=2;" + rgba(width: 8, height: 8))
        run(controller, "a=t,f=32,s=1,v=1,i=2,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=p,i=2,p=1,P=1,Q=1,q=2")
        // Image 1 is the least recently used, so this evicts it with its placement.
        run(controller, "a=t,f=32,s=8,v=8,i=3,q=2;" + rgba(width: 8, height: 8))
        XCTAssertTrue(controller.hasPlacement(imageID: 2, placementID: 1))
        _ = controller.draws()
        XCTAssertFalse(controller.hasPlacement(imageID: 2, placementID: 1))
        XCTAssertEqual(probe(controller, delegate, id: 2), notFoundReply(2))
    }

    // A guard (passes before the fix): the child's image is not freed at the next rebuild when it
    // has gained a placement since its parent was deleted.
    func testChildsImageThatGainedAPlacementIsNotFreed() {
        let (controller, delegate) = makeController()
        transmit(controller, id: 1)
        transmit(controller, id: 2)
        run(controller, "a=p,i=1,p=1,q=2")
        run(controller, "a=p,i=2,p=1,P=1,Q=1,q=2")
        run(controller, "a=d,d=i,i=1,p=1,q=2")
        run(controller, "a=p,i=2,p=9,C=1,q=2")
        _ = controller.draws()
        XCTAssertTrue(controller.hasPlacement(imageID: 2, placementID: 9))
        XCTAssertEqual(probe(controller, delegate, id: 2), okReply(2))
    }

    // A guard (passes before the fix): when the child's image is sent again after its parent was
    // deleted, the new image is not freed at the next rebuild, even though it has no placements.
    func testChildsImageSentAgainIsNotFreed() {
        let (controller, delegate) = makeController()
        transmit(controller, id: 1)
        transmit(controller, id: 2)
        run(controller, "a=p,i=1,p=1,q=2")
        run(controller, "a=p,i=2,p=1,P=1,Q=1,q=2")
        run(controller, "a=d,d=i,i=1,p=1,q=2")
        transmit(controller, id: 2)
        _ = controller.draws()
        XCTAssertEqual(probe(controller, delegate, id: 2), okReply(2))
    }

    // MARK: - A child whose parent was removed stays until the next rebuild

    // Images 1 and 2, with placement 1 of image 2 relative to placement 1 of image 1, the
    // cursor at the top left.
    private func makeParentAndChild() -> (KittyImageController, Delegate) {
        let (controller, delegate) = makeController()
        transmit(controller, id: 1)
        transmit(controller, id: 2)
        run(controller, "a=p,i=1,p=1,q=2")
        run(controller, "a=p,i=2,p=1,P=1,Q=1,q=2")
        return (controller, delegate)
    }

    // kitty removes only the placements a delete matches. The child of a deleted parent stays
    // until the next frame, so a second delete in the same burst matches it, by id, by reaching
    // the screen (its own row is on the screen) or by z-index. A lowercase delete keeps image 2,
    // and at the next frame nothing is left to remove, so a put of image 2 succeeds.
    func testLaterDeleteOfAnOrphanedChildKeepsItsImage() {
        for (first, second) in [("d=i,i=1", "d=i,i=2"), ("d=i,i=1", "d=a"), ("d=i,i=1", "d=z,z=0"),
                                ("d=I,i=1", "d=i,i=2")] {
            let (controller, delegate) = makeParentAndChild()
            run(controller, "a=d," + first)
            run(controller, "a=d," + second)
            XCTAssertFalse(controller.hasPlacement(imageID: 2, placementID: 1), first + " " + second)
            XCTAssertEqual(controller.draws().count, 0, first + " " + second)
            XCTAssertEqual(probe(controller, delegate, id: 2), okReply(2), first + " " + second)
            XCTAssertEqual(probe(controller, delegate, id: 1),
                           first.hasPrefix("d=I") ? notFoundReply(1) : okReply(1), first + " " + second)
        }
    }

    // kitty keeps the child of a deleted parent until the next frame, and then removes it and
    // frees its image, which has no other placement.
    func testOrphanedChildIsRemovedAndItsImageFreedAtTheRebuild() {
        let (controller, delegate) = makeParentAndChild()
        run(controller, "a=d,d=i,i=1")
        XCTAssertTrue(controller.hasPlacement(imageID: 2, placementID: 1))
        XCTAssertEqual(controller.storedImageCount, 2)
        XCTAssertEqual(controller.draws().count, 0)
        XCTAssertFalse(controller.hasPlacement(imageID: 2, placementID: 1))
        XCTAssertEqual(controller.storedImageCount, 1)
        XCTAssertEqual(probe(controller, delegate, id: 2), notFoundReply(2))
        XCTAssertEqual(probe(controller, delegate, id: 1), okReply(1))
        XCTAssertTrue(controller.placementCountsAreExact)
    }

    // Until the next frame, kitty still finds the child of a deleted parent as a parent, and then
    // refuses the new placement because one of its ancestors no longer exists. kitty's message
    // goes on to name its own internal image and placement numbers, which have no counterpart
    // here, so only its start is compared.
    func testOrphanUsedAsAParentBeforeTheRebuildIsRefused() {
        let (controller, delegate) = makeParentAndChild()
        transmit(controller, id: 3)
        run(controller, "a=d,d=i,i=1")
        run(controller, "a=p,i=3,P=2,Q=1")
        XCTAssertEqual(delegate.reports.count, 1)
        XCTAssertTrue(delegate.reports.first?.hasPrefix("\u{1B}_Gi=3;ENOENT:One of the ancestors of this ref") ?? false,
                      String(describing: delegate.reports))
        XCTAssertFalse(controller.hasPlacement(imageID: 3, placementID: 0))
    }

    // kitty: while the child of a deleted parent remains, its image has a placement, so an
    // uppercase delete of another placement of that image does not free it, and a put in the
    // same burst succeeds.
    func testUppercaseDeleteDoesNotFreeAnImageThatStillHasAnOrphanedPlacement() {
        let (controller, delegate) = makeParentAndChild()
        run(controller, "a=d,d=i,i=1")
        run(controller, "a=p,i=2,p=9,C=1,q=2")
        run(controller, "a=d,d=I,i=2,p=9")
        XCTAssertEqual(probe(controller, delegate, id: 2), okReply(2))
    }

    // MARK: - Positional deletes use the cell where a placement was put

    // kitty selects a relative placement by the cell the cursor was in when it was put, not by
    // where it is drawn. The child is put with the cursor at row 11 and drawn five columns right
    // of its parent at the top left, so `d=x,x=6` (its drawn column) leaves it and `d=y,y=11`
    // (the row it was put on) removes it. x and y count from 1, as in kitty's filters.
    func testPositionalDeletesUseTheCellWhereARelativePlacementWasPut() {
        let (controller, delegate) = makeController()
        transmit(controller, id: 1)
        transmit(controller, id: 2)
        run(controller, "a=p,i=1,p=1,c=1,r=1,C=1,q=2")
        delegate.cursor = VT100GridAbsCoord(x: 0, y: 10)
        run(controller, "a=p,i=2,p=1,P=1,Q=1,H=5,c=1,r=1,q=2")
        XCTAssertEqual(controller.draws().filter { $0.imageID == 2 }.map(\.destinationFrame.origin),
                       [NSPoint(x: 50, y: 0)])
        run(controller, "a=d,d=x,x=6")
        XCTAssertTrue(controller.hasPlacement(imageID: 2, placementID: 1))
        run(controller, "a=d,d=y,y=11")
        XCTAssertFalse(controller.hasPlacement(imageID: 2, placementID: 1))
        XCTAssertTrue(controller.hasPlacement(imageID: 1, placementID: 1))
    }

    // MARK: - Only a delete kitty accepts abandons a chunked transmission

    // kitty's parser drops a delete command with a letter it does not know, so the command never
    // reaches the code that abandons a chunked transmission, and the upload completes.
    func testUnknownDeleteLetterDoesNotAbandonAChunkedTransmission() {
        let (controller, delegate) = makeController()
        let png = KittyDeletionTests.redPNGBase64
        let half = png.count / 2 / 4 * 4
        run(controller, "a=t,i=9,f=100,m=1,q=2;" + String(png.prefix(half)))
        XCTAssertNil(KittyImageCommand("a=d,d=b"), "the parser drops the command, so it never reaches the controller")
        run(controller, "m=0;" + String(png.dropFirst(half)))
        XCTAssertEqual(probe(controller, delegate, id: 9), okReply(9))
    }

    // MARK: - A placement id on an image without an id is ignored

    // kitty: two `a=T,f=100,p=1` with no image id, at different cells, both stay. Each image keeps
    // its own placement, and the per-image placement counts stay exact.
    func testPlacementIdOnImagesWithoutAnIdIsIgnored() {
        let (controller, delegate) = makeController()
        delegate.cursor = VT100GridAbsCoord(x: 1, y: 1)
        run(controller, "a=T,f=32,s=1,v=1,p=1,C=1,q=2;" + rgba(width: 1, height: 1, byte: 0x11))
        delegate.cursor = VT100GridAbsCoord(x: 9, y: 1)
        run(controller, "a=T,f=32,s=1,v=1,p=1,C=1,q=2;" + rgba(width: 1, height: 1, byte: 0x22))
        let draws = controller.draws()
        XCTAssertEqual(Set(draws.map { Int($0.destinationFrame.minX) }), [10, 90])
        XCTAssertEqual(Set(draws.map(\.imageUniqueID)).count, 2)
        XCTAssertTrue(controller.placementCountsAreExact)
    }

    // MARK: - Lookups by number see an image left unloaded

    // Images 1 and 2 are sent with number 7, then a retransmission of image 2 fails. kitty's put
    // by number names image 2, which could not load its data; a delete by number deletes image 2
    // and leaves image 1; and an animation command naming image 2 finds it.
    func testLookupsByNumberSeeAnImageLeftUnloaded() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=32,s=1,v=1,I=7,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=t,f=32,s=1,v=1,I=7,q=2;" + rgba(width: 1, height: 1))
        run(controller, "a=t,f=100,i=2,q=2;" + Data("not an image".utf8).base64EncodedString())
        run(controller, "a=a,i=2")
        run(controller, "a=a,I=7")
        XCTAssertEqual(delegate.reports, [])
        run(controller, "a=p,I=7")
        XCTAssertEqual(delegate.reports, [reply("i=2,I=7;ENOENT:Put command refers to image with id: 0 that could not load its data")])
        delegate.reports = []
        run(controller, "a=d,d=N,I=7")
        run(controller, "a=p,I=7,C=1")
        XCTAssertEqual(delegate.reports, [reply("i=1,I=7;OK")])
        XCTAssertEqual(probe(controller, delegate, id: 2), notFoundReply(2))
    }

    // A 64x64 red square encoded as PNG.
    static let redPNGBase64 = "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAeUlEQVR4nO3PQQkAMAzAwAqrfxUTMxF7HINABFzm7H7dcEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFj108cEE8uoIF1wAAAABJRU5ErkJggg=="
}

// Deleting everything through the real parser and screen.
final class KittyDeletionScreenTests: XCTestCase {
    private var session = FakeSession()

    override func setUp() {
        super.setUp()
        session = FakeSession()
    }

    private func makeScreen(width: Int32, height: Int32, maxScrollbackLines: Int32) -> VT100Screen {
        let config = VT100MutableScreenConfiguration()
        config.sessionGuid = "KittyDeletionScreenTests"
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

    // kitty: an image scrolled into the scrollback survives `a=d`, as does a virtual placement;
    // the image on the screen is removed.
    func testDeleteAllKeepsThePlacementInTheScrollback() {
        let screen = makeScreen(width: 20, height: 5, maxScrollbackLines: 50)
        let png = KittyDeletionTests.redPNGBase64
        feed(screen, kitty("a=T,f=100,t=d,i=1,c=1,r=1,C=1,q=2", payload: png))
        feed(screen, String(repeating: "\r\n", count: 10))
        feed(screen, kitty("a=T,f=100,t=d,i=2,c=1,r=1,C=1,q=2", payload: png))
        feed(screen, kitty("a=T,f=100,t=d,i=3,U=1,c=1,r=1,q=2", payload: png))
        feed(screen, kitty("a=d,q=2"))
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let controller = mutableState.kittyImageController
            XCTAssertTrue(controller.hasPlacement(imageID: 1, placementID: 0))
            XCTAssertFalse(controller.hasPlacement(imageID: 2, placementID: 0))
            XCTAssertTrue(controller.hasPlacement(imageID: 3, placementID: 0))
            XCTAssertEqual(controller.storedImageCount, 3)
        })
    }
}
