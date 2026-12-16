//
//  KittyGraphicsReplyTests.swift
//  iTerm2
//
//  The replies the terminal writes back to a program that sends kitty graphics commands, and the
//  commands kitty refuses. kitty's reply is built by finish_command_response_with_keys in its
//  graphics.c: "i=<id>" when the image id is nonzero, then ",I=<number>" when the image number is
//  nonzero, then ",p=<placement>" when the placement id is nonzero, then ";" and the message. A
//  command that names neither an image id nor an image number gets no reply at all, because the
//  reply arrives on the program's input and a program that did not name its image cannot match it.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class KittyGraphicsReplyTests: XCTestCase {
    // A 64x64 red square encoded as PNG.
    private let redPNGBase64 = "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAeUlEQVR4nO3PQQkAMAzAwAqrfxUTMxF7HINABFzm7H7dcEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFj108cEE8uoIF1wAAAABJRU5ErkJggg=="

    // Base64 that decodes to bytes that are not an image.
    private let notAnImageBase64 = Data("not an image".utf8).base64EncodedString()

    private static let bothError = "EINVAL:Must not specify both image id and image number"

    private final class RecordingDelegate: NSObject, KittyImageControllerDelegate {
        var reports = [String]()
        func kittyImageControllerReport(message: String) {
            reports.append(message)
        }
        func kittyImageControllerPlacementsDidChange() {}
        func kittyImageControllerCursorCoord() -> VT100GridAbsCoord {
            return VT100GridAbsCoord(x: 0, y: 0)
        }
        var cursorMoves = 0
        func kittyImageControllerMoveCursor(dx: Int, dy: Int) {
            cursorMoves += 1
        }
        func kittyImageControllerCellSize() -> NSSize {
            return NSSize(width: 10, height: 20)
        }
        func kittyImageControllerScreenAbsLine() -> Int64 {
            return 0
        }
    }

    private var delegates = [RecordingDelegate]()

    private func makeController() -> (KittyImageController, RecordingDelegate) {
        let delegate = RecordingDelegate()
        delegates.append(delegate)
        let controller = KittyImageController()
        controller.delegate = delegate
        return (controller, delegate)
    }

    private func run(_ controller: KittyImageController, _ apc: String) {
        controller.execute(command: KittyImageCommand(apc)!)
    }

    private var redPNGChunks: (String, String) {
        let data = Data(base64Encoded: redPNGBase64)!
        let middle = data.count / 2
        return (data.prefix(middle).base64EncodedString(), data.suffix(from: middle).base64EncodedString())
    }

    private func reply(_ body: String) -> String {
        return "\u{1B}_G" + body + "\u{1B}\\"
    }

    private func makeController(budget: Int) -> (KittyImageController, RecordingDelegate) {
        let delegate = RecordingDelegate()
        delegates.append(delegate)
        let controller = KittyImageController(imageCacheBudget: budget)
        controller.delegate = delegate
        return (controller, delegate)
    }

    // MARK: - No image id and no image number: no reply

    func testTransmitWithNeitherIdNorNumberGetsNoReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [])
    }

    func testFailedTransmitWithNeitherIdNorNumberGetsNoReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d;" + notAnImageBase64)
        XCTAssertEqual(delegate.reports, [])
    }

    func testChunkedTransmitWithNeitherIdNorNumberGetsNoReply() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=t,f=100,t=d,m=1;" + first)
        run(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [])
    }

    func testTransmitAndDisplayWithNeitherIdNorNumberIsDisplayedWithoutAReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,c=1,r=1;" + redPNGBase64)
        XCTAssertEqual(controller.draws().count, 1, "kitty displays the image")
        XCTAssertEqual(delegate.reports, [])
    }

    func testChunkedTransmitAndDisplayWithNeitherIdNorNumberIsDisplayedWithoutAReply() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=T,f=100,t=d,c=1,r=1,m=1;" + first)
        run(controller, "m=0;" + second)
        XCTAssertEqual(controller.draws().count, 1, "kitty displays the image")
        XCTAssertEqual(delegate.reports, [])
    }

    func testFailedTransmitAndDisplayWithNeitherIdNorNumberGetsNoReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,c=1,r=1;" + notAnImageBase64)
        XCTAssertEqual(delegate.reports, [])
    }

    func testPutWithNeitherIdNorNumberGetsNoReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,q=2;" + redPNGBase64)
        run(controller, "a=p,c=1,r=1")
        XCTAssertEqual(delegate.reports, [])
    }

    // MARK: - A placement id of 0 is left out; a nonzero one is named

    func testChunkedTransmitAndDisplayReplyLeavesOutAZeroPlacementId() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=T,f=100,t=d,i=5,m=1;" + first)
        run(controller, "a=T,i=5,m=0;" + second)
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
    }

    func testFailedTransmitAndDisplayReplyLeavesOutAZeroPlacementId() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=41;" + notAnImageBase64)
        XCTAssertEqual(delegate.reports, [reply("i=41;EBADPNG:Not a PNG file")])
    }

    func testChunkedTransmitAndDisplayReplyNamesANonzeroPlacementId() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=T,f=100,t=d,i=5,p=3,m=1;" + first)
        run(controller, "m=0;" + second)
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 3))
        XCTAssertEqual(delegate.reports, [reply("i=5,p=3;OK")])
    }

    // kitty writes the transmission's own p= in the reply to a transmission that does not display.
    func testTransmitReplyNamesANonzeroPlacementId() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,p=3;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [reply("i=5,p=3;OK")])
    }

    // kitty's reply to a query names only the image id.
    func testQueryReplyNamesOnlyTheImageId() {
        let (controller, delegate) = makeController()
        run(controller, "a=q,f=100,t=d,i=31,p=3;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [reply("i=31;OK")])
    }

    // MARK: - Both an image id and an image number

    func testPutWithBothIdAndNumberIsRejected() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,I=7,c=1,r=1")
        XCTAssertFalse(controller.hasPlacement(imageID: 5, placementID: 0), "kitty displays nothing")
        XCTAssertEqual(controller.draws().count, 0)
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7;" + Self.bothError)])
    }

    func testPutWithBothIdAndNumberAndAPlacementIdNamesAllThree() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,I=7,p=3,c=1,r=1")
        XCTAssertEqual(controller.draws().count, 0)
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7,p=3;" + Self.bothError)])
    }

    func testQuietPutWithBothIdAndNumberIsRejectedWithoutAReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,I=7,c=1,r=1,q=2")
        XCTAssertEqual(controller.draws().count, 0)
        XCTAssertEqual(delegate.reports, [])
    }

    func testTransmitWithBothIdAndNumberIsRejectedWithKittysMessage() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,I=7;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7;" + Self.bothError)])
        run(controller, "a=p,i=5,c=1,r=1,q=2")
        XCTAssertEqual(controller.draws().count, 0, "nothing was stored")
    }

    func testTransmitAndDisplayWithBothIdAndNumberIsRejectedWithKittysMessage() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=5,I=7,p=3,c=1,r=1;" + redPNGBase64)
        XCTAssertEqual(controller.draws().count, 0)
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7,p=3;" + Self.bothError)])
    }

    // kitty checks for both keys before it looks at m=, so the first chunk of a chunked
    // transmission is refused with a reply too.
    func testFirstChunkWithBothIdAndNumberIsRejectedWithAReply() {
        let (controller, delegate) = makeController()
        let (first, _) = redPNGChunks
        run(controller, "a=t,f=100,t=d,i=5,I=7,m=1;" + first)
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7;" + Self.bothError)])
    }

    // MARK: - A put naming an image that does not exist

    func testPutWithAnUnknownIdRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=p,i=5,c=1,r=1")
        XCTAssertEqual(delegate.reports,
                       [reply("i=5;ENOENT:Put command refers to non-existent image with id: 5 and number: 0")])
    }

    func testPutWithAnUnknownIdAndAPlacementIdRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=p,i=5,p=3,c=1,r=1")
        XCTAssertEqual(delegate.reports,
                       [reply("i=5,p=3;ENOENT:Put command refers to non-existent image with id: 5 and number: 0")])
    }

    // With no image id, kitty's reply begins with the comma that would follow it.
    func testPutWithAnUnknownNumberRepliesWithKittysTextAndLeadingComma() {
        let (controller, delegate) = makeController()
        run(controller, "a=p,I=9,c=1,r=1")
        XCTAssertEqual(delegate.reports,
                       [reply(",I=9;ENOENT:Put command refers to non-existent image with id: 0 and number: 9")])
    }

    func testPutWithAnUnknownNumberAndAPlacementIdRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=p,I=9,p=3,c=1,r=1")
        XCTAssertEqual(delegate.reports,
                       [reply(",I=9,p=3;ENOENT:Put command refers to non-existent image with id: 0 and number: 9")])
    }

    // MARK: - Retransmission by id keeps the image's number

    func testRetransmissionByIdKeepsTheImageNumber() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,I=7,q=2;" + redPNGBase64)
        run(controller, "a=t,f=100,t=d,i=1,q=2;" + redPNGBase64)
        run(controller, "a=p,I=7,c=1,r=1")
        XCTAssertTrue(controller.hasPlacement(imageID: 1, placementID: 0))
        XCTAssertEqual(delegate.reports, [reply("i=1,I=7;OK")])
    }

    // kitty keeps the retransmitted image itself, so the image keeps its place among images with
    // the same number: a put by number still means the image first transmitted last.
    func testRetransmissionByIdKeepsTheImagesPlaceAmongImagesWithTheSameNumber() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,I=7,q=2;" + redPNGBase64)
        run(controller, "a=t,f=100,t=d,I=7,q=2;" + redPNGBase64)
        run(controller, "a=t,f=100,t=d,i=1,q=2;" + redPNGBase64)
        run(controller, "a=p,I=7,c=1,r=1")
        XCTAssertTrue(controller.hasPlacement(imageID: 2, placementID: 0))
        XCTAssertFalse(controller.hasPlacement(imageID: 1, placementID: 0))
        XCTAssertEqual(delegate.reports, [reply("i=2,I=7;OK")])
    }

    // MARK: - Queries

    func testQueryWithANumberAndNoIdIsRejectedAndStoresNothing() {
        let (controller, delegate) = makeController()
        run(controller, "a=q,f=100,t=d,I=7;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [], "kitty ignores a query without an image id")
        run(controller, "a=p,I=7,c=1,r=1")
        XCTAssertEqual(controller.draws().count, 0)
        XCTAssertEqual(delegate.reports,
                       [reply(",I=7;ENOENT:Put command refers to non-existent image with id: 0 and number: 7")])
    }

    func testQueryWithNeitherIdNorNumberIsRejectedAndStoresNothing() {
        let (controller, delegate) = makeController()
        run(controller, "a=q,f=100,t=d;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [])
        run(controller, "a=p,c=1,r=1")
        XCTAssertEqual(controller.draws().count, 0)
    }

    func testQueryWithAnIdStoresNothingAPutCanDisplay() {
        let (controller, delegate) = makeController()
        run(controller, "a=q,f=100,t=d,i=31;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [reply("i=31;OK")])
        run(controller, "a=p,c=1,r=1,q=2")
        run(controller, "a=p,i=31,c=1,r=1,q=2")
        XCTAssertEqual(controller.draws().count, 0)
    }

    // MARK: - A transmit-and-display whose placement fails

    // kitty builds the reply to a=T from the transmission before it places the image, so the reply
    // is OK even when the placement then fails, and the image is kept.
    func testTransmitAndDisplayWhosePlacementFailsRepliesWithTheTransmissionsResult() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=5,P=9,Q=1,c=1,r=1;" + redPNGBase64)
        XCTAssertFalse(controller.hasPlacement(imageID: 5, placementID: 0), "the parent image does not exist")
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
        run(controller, "a=p,i=5,c=1,r=1,q=2")
        XCTAssertEqual(controller.draws().count, 1, "the transmitted image was stored")
    }

    func testTransmitAndDisplayWhosePlacementFailsWithQuietOneGetsNoReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=5,P=9,Q=1,c=1,r=1,q=1;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [], "the transmission succeeded and q=1 suppresses OK")
    }

    func testTransmitAndDisplayOfAVirtualPlacementWithAParentRepliesOK() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=5,U=1,P=9;" + redPNGBase64)
        XCTAssertFalse(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
    }

    // MARK: - Put errors carry kitty's texts

    func testPutWithAMissingParentImageRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,P=9,Q=1")
        XCTAssertFalse(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(delegate.reports,
                       [reply("i=5;ENOPARENT:Put command refers to a parent image with id: 9 that does not exist")])
    }

    func testPutWithAParentImageThatHasNoPlacementsRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=t,f=100,t=d,i=9,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,P=9,Q=1")
        XCTAssertEqual(delegate.reports,
                       [reply("i=5;ENOPARENT:Put command refers to a parent image with id: 9 that has no placements")])
    }

    func testPutWithAMissingParentPlacementRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=9,p=2,c=1,r=1,q=2;" + redPNGBase64)
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,P=9,Q=1")
        XCTAssertEqual(delegate.reports,
                       [reply("i=5;ENOPARENT:Put command refers to a parent image placement with id: 9 and placement id: 1 that does not exist")])
    }

    func testVirtualPutWithAParentRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,U=1,P=9")
        XCTAssertFalse(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(delegate.reports,
                       [reply("i=5;EINVAL:Put command creating a virtual placement cannot refer to a parent")])
    }

    // kitty checks for a parent before it looks for the image.
    func testVirtualPutWithAParentIsRefusedBeforeTheImageIsLookedUp() {
        let (controller, delegate) = makeController()
        run(controller, "a=p,i=5,U=1,P=9")
        XCTAssertEqual(delegate.reports,
                       [reply("i=5;EINVAL:Put command creating a virtual placement cannot refer to a parent")])
    }

    func testPutThatIsItsOwnParentRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,p=3,c=1,r=1,q=2")
        run(controller, "a=p,i=5,p=3,P=5,Q=3")
        XCTAssertEqual(delegate.reports,
                       [reply("i=5,p=3;EINVAL:Put command refers to itself as its own parent")])
    }

    func testPutThatFormsACycleRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=t,f=100,t=d,i=6,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,p=1,c=1,r=1,q=2")
        run(controller, "a=p,i=6,p=1,P=5,Q=1,q=2")
        XCTAssertTrue(controller.hasPlacement(imageID: 6, placementID: 1))
        run(controller, "a=p,i=5,p=1,P=6,Q=1")
        XCTAssertEqual(delegate.reports,
                       [reply("i=5,p=1;ECYCLE:This parent reference creates a cycle")])
    }

    // kitty's reply to a put that fails names the id the command gave, which for a put by number
    // is none, even though the image was found and has an id.
    func testFailedPutByNumberLeavesTheImageIdOutOfTheReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,I=7,q=2;" + redPNGBase64)
        run(controller, "a=p,I=7,P=9,Q=1")
        XCTAssertFalse(controller.hasPlacement(imageID: 1, placementID: 0))
        XCTAssertEqual(delegate.reports,
                       [reply(",I=7;ENOPARENT:Put command refers to a parent image with id: 9 that does not exist")])
    }

    // MARK: - How deep a chain of relative placements may be

    // kitty allows a placement at most 8 levels of parent references (PARENT_DEPTH_LIMIT in its
    // graphics.c). This transmits image 5, puts placement 1 at the cursor, and then puts
    // placements 2 through `last`, each relative to the one before, so placement k has k - 1
    // ancestors. Every put is quiet.
    private func putChainOfPlacements(_ controller: KittyImageController, through last: Int) {
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,p=1,c=1,r=1,q=2")
        if last < 2 {
            return
        }
        for k in 2...last {
            run(controller, "a=p,i=5,p=\(k),P=5,Q=\(k - 1),c=1,r=1,q=2")
        }
    }

    // kitty checks for a cycle before it checks the depth at each level, so a cycle of 8 parent
    // references is a cycle.
    func testCycleOfEightParentReferencesRepliesWithTheCycleText() {
        let (controller, delegate) = makeController()
        putChainOfPlacements(controller, through: 8)
        run(controller, "a=p,i=5,p=1,P=5,Q=8,c=1,r=1")
        XCTAssertEqual(delegate.reports,
                       [reply("i=5,p=1;ECYCLE:This parent reference creates a cycle")])
    }

    // A cycle of 9 parent references reaches the depth limit before it comes back to the new
    // placement, so kitty reports it as too deep rather than as a cycle.
    func testCycleOfNineParentReferencesRepliesWithTheTooDeepText() {
        let (controller, delegate) = makeController()
        putChainOfPlacements(controller, through: 9)
        run(controller, "a=p,i=5,p=1,P=5,Q=9,c=1,r=1")
        XCTAssertEqual(delegate.reports,
                       [reply("i=5,p=1;ETOODEEP:Too many levels of parent references")])
    }

    // Making the root of a chain relative to another placement lengthens the chain of every
    // placement below it, which the check on the new placement's own ancestors does not see.
    // Placement 9 of image 5 then has 9 levels of parents, and kitty stops following parents at
    // the limit when it positions placements, so that placement is not drawn. Placement 8, with
    // 8 levels, is still drawn.
    func testPlacementDeeperThanTheLimitIsNotDrawn() {
        let (controller, delegate) = makeController()
        putChainOfPlacements(controller, through: 9)
        run(controller, "a=T,f=100,t=d,i=6,p=1,c=1,r=1,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,p=1,P=6,Q=1,c=1,r=1")
        XCTAssertEqual(delegate.reports, [reply("i=5,p=1;OK")])
        let drawn = controller.draws().map { "\($0.imageID)/\($0.placementID)" }.sorted()
        XCTAssertEqual(drawn, ["5/1", "5/2", "5/3", "5/4", "5/5", "5/6", "5/7", "5/8", "6/1"])
    }

    // MARK: - Which keys make a placement relative

    // P= alone makes a placement relative to a placement of the parent image: the cursor does not
    // move, and deleting the parent's placement deletes this one too when the draws are next
    // built, as kitty deletes it when it builds the next frame.
    func testPutWithOnlyAParentImageIsRelativeToThatImagesPlacement() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=9,p=4,c=1,r=1,q=2;" + redPNGBase64)
        XCTAssertEqual(delegate.cursorMoves, 1)
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,P=9,H=1,V=1,c=1,r=1")
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(delegate.cursorMoves, 1, "a relative placement does not move the cursor")
        run(controller, "a=d,d=i,i=9,p=4,q=2")
        _ = controller.draws()
        XCTAssertFalse(controller.hasPlacement(imageID: 5, placementID: 0),
                       "deleting the parent placement deletes its relative child")
    }

    // kitty ignores Q= without P=: the placement is at the cursor, and the cursor moves.
    func testPutWithOnlyAParentPlacementIsPlacedAtTheCursor() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,Q=3,c=1,r=1")
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(delegate.cursorMoves, 1)
    }

    // P=0 names no parent image.
    func testPutWithAZeroParentImageIsPlacedAtTheCursor() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,P=0,Q=0,c=1,r=1")
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
        XCTAssertEqual(delegate.cursorMoves, 1)
    }

    // A virtual placement may carry Q=, because kitty ignores Q= without P=.
    func testVirtualPutWithOnlyAParentPlacementIsPlaced() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,U=1,Q=3")
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0))
    }

    // MARK: - A put naming no image displays nothing

    func testPutWithNeitherIdNorNumberDisplaysNothing() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,q=2;" + redPNGBase64)
        run(controller, "a=p,c=1,r=1")
        XCTAssertEqual(controller.draws().count, 0, "kitty displays nothing")
        XCTAssertEqual(delegate.reports, [])
    }

    // MARK: - Payloads that are not valid base64

    // kitty decodes a payload up to the first character that is not part of base64 and carries
    // the command out with the bytes decoded before it.

    // The red PNG split into three chunks, each base64-encoded on its own.
    private var redPNGThirds: (String, String, String) {
        let data = Data(base64Encoded: redPNGBase64)!
        let third = data.count / 3
        return (data.prefix(third).base64EncodedString(),
                data.subdata(in: third..<(2 * third)).base64EncodedString(),
                data.suffix(from: 2 * third).base64EncodedString())
    }

    // A chunk contributes the bytes before its first character outside base64, and a chunk with
    // no such bytes contributes nothing; the transmission continues with its next chunk.
    func testChunksContributeTheBytesBeforeTheirFirstCharacterOutsideBase64() {
        let (controller, delegate) = makeController()
        let (first, second, third) = redPNGThirds
        run(controller, "a=t,f=100,t=d,i=5,m=1;" + first)
        run(controller, "m=1;" + second + "!!!!")
        run(controller, "m=1;!!!!")
        run(controller, "m=0;" + third)
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
        run(controller, "a=p,i=5,c=1,r=1,q=2")
        XCTAssertEqual(controller.draws().count, 1)
    }

    func testTransmitAndDisplayUsesTheBase64BeforeTheFirstOtherCharacter() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=5,c=1,r=1;" + redPNGBase64 + "!!!!")
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
    }

    // A line break ends the data too.
    func testTransmitAndDisplayStopsAtALineBreak() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=5,c=1,r=1;" + redPNGBase64 + "\nQUJD")
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
    }

    // A payload with no base64 before its first other character is loaded as no data at all,
    // which kitty's PNG reader reports as truncated.
    func testTransmissionWithNoBase64IsAnInvalidImage() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5;!!!!")
        XCTAssertEqual(delegate.reports, [reply("i=5;EBADPNG:PNG data is truncated: not enough bytes to satisfy read request")])
    }

    func testTransmitAndDisplayWithNoBase64IsAnInvalidImage() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=5,c=1,r=1;!!!!")
        XCTAssertEqual(controller.draws().count, 0)
        XCTAssertEqual(delegate.reports, [reply("i=5;EBADPNG:PNG data is truncated: not enough bytes to satisfy read request")])
    }

    // Guards: a put or a delete ignores its payload, so one that is not base64 changes nothing.
    func testPutWithAPayloadThatIsNotBase64IsCarriedOut() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,c=1,r=1;!!!!")
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
    }

    func testDeleteWithAPayloadThatIsNotBase64IsCarriedOut() {
        let (controller, _) = makeController()
        run(controller, "a=T,f=100,t=d,i=5,c=1,r=1,q=2;" + redPNGBase64)
        run(controller, "a=d,d=a;@@@@")
        XCTAssertFalse(controller.hasPlacement(imageID: 5, placementID: 0))
    }

    // A guard: a first chunk with no base64 starts the transmission with no data, and the chunks
    // after it complete the image.
    func testFirstChunkWithNoBase64StartsTheTransmissionWithNoData() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=t,f=100,t=d,i=5,m=1;!!!!")
        run(controller, "a=t,f=100,t=d,i=5,m=1;" + first)
        run(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
    }

    // MARK: - A chunk that takes the data past the limit

    private static let budget = 64 * 1024

    // kitty refuses the chunk that takes the data past its limit at once, naming the first chunk's
    // image.
    func testChunkThatTakesTheDataPastTheLimitIsRefusedAtOnce() {
        let (controller, delegate) = makeController(budget: Self.budget)
        let half = Data(count: Self.budget / 2).base64EncodedString()
        run(controller, "a=t,f=100,t=d,i=5,m=1;" + half)
        run(controller, "m=1;" + half)
        XCTAssertEqual(delegate.reports, [])
        run(controller, "m=1;" + half)
        XCTAssertEqual(delegate.reports, [reply("i=5;EFBIG:Too much data")])
    }

    // After the refusal kitty has forgotten the transmission, so later chunks begin a new one,
    // which names no image and so gets no reply.
    func testChunksAfterARefusedChunkBeginANewTransmission() {
        let (controller, delegate) = makeController(budget: Self.budget)
        let half = Data(count: Self.budget / 2).base64EncodedString()
        let small = Data(count: 16).base64EncodedString()
        run(controller, "a=t,f=100,t=d,i=5,m=1;" + half)
        run(controller, "m=1;" + half)
        run(controller, "m=1;" + half)
        run(controller, "m=1;" + small)
        run(controller, "m=0;" + small)
        run(controller, "a=t,f=100,t=d,i=6;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [reply("i=5;EFBIG:Too much data"), reply("i=6;OK")])
    }

    func testRefusedChunkHonorsItsOwnQuietFlag() {
        let (controller, delegate) = makeController(budget: Self.budget)
        let half = Data(count: Self.budget / 2).base64EncodedString()
        run(controller, "a=t,f=100,t=d,i=5,m=1;" + half)
        run(controller, "m=1;" + half)
        run(controller, "m=1,q=2;" + half)
        XCTAssertEqual(delegate.reports, [])
    }

    // MARK: - A query sent in chunks

    // kitty answers nothing to a query sent in chunks and stores nothing.
    func testChunkedQueryGetsNoReply() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=q,f=100,t=d,i=31,m=1;" + first)
        run(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [])
        run(controller, "a=p,i=31,c=1,r=1,q=2")
        XCTAssertEqual(controller.draws().count, 0)
    }

    // kitty drops the chunk after a chunked query's first chunk, and the chunks after that begin a
    // new transmission.
    func testChunksAfterTheSecondChunkOfAChunkedQueryBeginANewTransmission() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=q,f=100,t=d,i=31,m=1;" + first)
        run(controller, "m=1;" + second)
        run(controller, "a=t,f=100,t=d,i=5,m=1;" + first)
        run(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
    }

    // MARK: - q= above 2

    // Parses a command that the test expects to be valid, failing the test instead of crashing
    // when it is not.
    private func runExpectingValid(_ controller: KittyImageController,
                                   _ apc: String,
                                   file: StaticString = #filePath,
                                   line: UInt = #line) {
        guard let command = KittyImageCommand(apc) else {
            XCTFail("the command did not parse: \(apc)", file: file, line: line)
            return
        }
        controller.execute(command: command)
    }

    // kitty treats every q= above 1 as q=2: the command is carried out and gets no reply.
    func testTransmitWithQuietAboveTwoIsCarriedOutWithoutAReply() {
        let (controller, delegate) = makeController()
        runExpectingValid(controller, "a=t,f=100,t=d,i=5,q=3;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [])
        run(controller, "a=p,i=5,c=1,r=1,q=2")
        XCTAssertEqual(controller.draws().count, 1)
    }

    func testTransmitAndDisplayWithQuietAboveTwoIsDisplayedWithoutAReply() {
        let (controller, delegate) = makeController()
        runExpectingValid(controller, "a=T,f=100,t=d,i=5,c=1,r=1,q=7;" + redPNGBase64)
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(delegate.reports, [])
    }

    func testFailedQueryWithQuietAboveTwoGetsNoReply() {
        let (controller, delegate) = makeController()
        runExpectingValid(controller, "a=q,f=100,t=d,i=31,q=3;" + notAnImageBase64)
        XCTAssertEqual(delegate.reports, [])
    }

    func testPutWithQuietAboveTwoGetsNoReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=p,i=5,c=1,r=1,q=3")
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0))
        run(controller, "a=p,i=99,c=1,r=1,q=3")
        XCTAssertEqual(delegate.reports, [])
    }

    // A guard: as in kitty, a q= that is not a number makes a transmission invalid.
    func testQuietValueThatIsNotANumberMakesATransmissionInvalid() {
        XCTAssertNil(KittyImageCommand("a=t,f=100,t=d,i=5,q=x;" + redPNGBase64))
    }

    // MARK: - Delete and animation commands naming both an id and a number

    func testDeleteWithBothIdAndNumberIsRefused() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=5,c=1,r=1,q=2;" + redPNGBase64)
        run(controller, "a=d,d=i,i=5,I=7")
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0), "nothing is deleted")
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7;" + Self.bothError)])
    }

    func testDeleteWithBothIdAndNumberAndAPlacementIdNamesAllThree() {
        let (controller, delegate) = makeController()
        run(controller, "a=d,d=i,i=5,I=7,p=3")
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7,p=3;" + Self.bothError)])
    }

    func testQuietDeleteWithBothIdAndNumberIsRefusedWithoutAReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=5,c=1,r=1,q=2;" + redPNGBase64)
        run(controller, "a=d,d=i,i=5,I=7,q=2")
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0), "nothing is deleted")
        XCTAssertEqual(delegate.reports, [])
    }

    // kitty writes the frame number (r=) in replies to a=f and a=a.
    func testAnimationFrameWithBothIdAndNumberIsRefused() {
        let (controller, delegate) = makeController()
        run(controller, "a=f,i=5,I=7,r=2")
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7,r=2;" + Self.bothError)])
    }

    func testAnimationControlWithBothIdAndNumberIsRefused() {
        let (controller, delegate) = makeController()
        run(controller, "a=a,i=5,I=7")
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7;" + Self.bothError)])
    }

    func testCompositionWithBothIdAndNumberIsRefused() {
        let (controller, delegate) = makeController()
        run(controller, "a=c,i=5,I=7,r=2")
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7;" + Self.bothError)])
    }

    // MARK: - Animation commands naming an image that does not exist

    func testAnimationFrameForAnUnknownImageRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=f,i=5,r=2")
        XCTAssertEqual(delegate.reports,
                       [reply("i=5,r=2;ENOENT:Animation command refers to non-existent image with id: 5 and number: 0")])
    }

    func testAnimationControlForAnUnknownNumberRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=a,I=7,r=3,s=3")
        XCTAssertEqual(delegate.reports,
                       [reply(",I=7,r=3;ENOENT:Animation command refers to non-existent image with id: 0 and number: 7")])
    }

    func testCompositionForAnUnknownImageRepliesWithKittysText() {
        let (controller, delegate) = makeController()
        run(controller, "a=c,i=5,r=2,c=1,q=1")
        XCTAssertEqual(delegate.reports,
                       [reply("i=5;ENOENT:Animation command refers to non-existent image with id: 5 and number: 0")])
    }

    func testQuietAnimationCommandForAnUnknownImageGetsNoReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=f,i=5,q=2")
        run(controller, "a=c,i=5,q=4")
        XCTAssertEqual(delegate.reports, [])
    }

    // Guards: kitty ignores an animation command that names no image, and sends no reply to an
    // animation control command for an image that exists.
    func testAnimationCommandsNamingNoImageGetNoReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=f,r=2")
        run(controller, "a=a,s=3")
        run(controller, "a=c,r=2,c=1")
        XCTAssertEqual(delegate.reports, [])
    }

    func testAnimationControlForAnExistingImageGetsNoReply() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,i=5,q=2;" + redPNGBase64)
        run(controller, "a=a,i=5,s=3")
        XCTAssertEqual(delegate.reports, [])
    }

    // MARK: - Animation frames and composition for an image that exists

    // kitty loads the frame or composes and replies OK. kitty's rules for whether to reply apply:
    // q=1 sends only errors, q=2 or more sends nothing, and the reply names the keys kitty's
    // would.

    // Four opaque blue pixels in RGBA, 2 by 2, and the same bytes in three chunks.
    private let bluePixelsBase64 = "AAD//wAA//8AAP//AAD//w=="
    private let bluePixelChunks = ["AAD//wAA", "//8AAP//", "AAD//w=="]

    // Transmits image 5, a 64x64 red square, and places it, quietly.
    private func makeControllerWithPlacedImage() -> (KittyImageController, RecordingDelegate) {
        let (controller, delegate) = makeController()
        run(controller, "a=T,f=100,t=d,i=5,c=1,r=1,q=2;" + redPNGBase64)
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0))
        XCTAssertEqual(delegate.reports, [])
        return (controller, delegate)
    }

    // The image keeps its placement and has `frames` frames, its root frame included.
    private func assertImage(_ controller: KittyImageController,
                             hasFrames frames: Int,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        XCTAssertEqual(controller.storedImageCount, 1, "no image is added or removed", file: file, line: line)
        XCTAssertTrue(controller.hasPlacement(imageID: 5, placementID: 0), "the placement stays", file: file, line: line)
        XCTAssertEqual(controller.draws().count, 1, file: file, line: line)
        XCTAssertEqual(controller.frameCount(imageID: 5), frames, file: file, line: line)
    }

    // kitty replies with the frame number it chose: with no r=, the number of a new frame, which
    // is 2 for an image with only its root frame (kitty answered a=f,i=4501,f=32,s=2,v=2 with
    // i=4501,r=2;OK).
    func testAnimationFrameForAnExistingImageIsLoaded() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2;" + bluePixelsBase64)
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;OK")])
        assertImage(controller, hasFrames: 2)
        XCTAssertEqual(controller.currentFrameNumber(imageID: 5), 1, "a new frame is not shown until the animation reaches it")
    }

    // kitty writes the frame number (r=) in replies to a=f, and the placement id when given.
    func testAnimationFrameReplyNamesTheFrameAndPlacement() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,p=3,r=2,f=32,s=2,v=2;" + bluePixelsBase64)
        XCTAssertEqual(delegate.reports, [reply("i=5,p=3,r=2;OK")])
    }

    func testAnimationFrameForAnExistingImageNumberIsLoaded() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,f=100,t=d,I=7,q=2;" + redPNGBase64)
        run(controller, "a=f,I=7,f=32,s=2,v=2;" + bluePixelsBase64)
        XCTAssertEqual(delegate.reports, [reply(",I=7,r=2;OK")])
    }

    // kitty does not name the frame number in a reply to a=c. A composition naming a frame the
    // image lacks is refused with kitty's text, whose newline a reply carries as a space.
    func testCompositionForAnExistingImage() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=c,i=5,r=1,c=2")
        XCTAssertEqual(delegate.reports, [reply("i=5;ENOENT:No destination frame number 2 exists in image id: 5 ")])
        run(controller, "a=f,i=5,f=32,s=2,v=2,q=2;" + bluePixelsBase64)
        run(controller, "a=c,i=5,r=1,c=2")
        XCTAssertEqual(delegate.reports.last, reply("i=5;OK"))
        assertImage(controller, hasFrames: 2)
    }

    func testErrorsButNotOKAreSentAtQuietLevelOne() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,q=1;" + bluePixelsBase64)
        run(controller, "a=c,i=5,r=1,c=2,q=1")
        run(controller, "a=c,i=5,r=1,c=3,q=1")
        XCTAssertEqual(delegate.reports, [reply("i=5;ENOENT:No destination frame number 3 exists in image id: 5 ")])
    }

    func testRepliesAreNotSentAtQuietLevelTwoOrMore() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,q=2;" + bluePixelsBase64)
        run(controller, "a=c,i=5,r=1,c=3,q=2")
        run(controller, "a=c,i=5,r=1,c=3,q=9")
        XCTAssertEqual(delegate.reports, [])
        assertImage(controller, hasFrames: 2)
    }

    // A frame sent in chunks: kitty replies once, to the last chunk (m=0), with the first
    // chunk's image id. The chunks after the first carry no a key, or a=f, and no image id, and
    // they add no image.
    func testChunkedAnimationFrameIsLoadedAfterItsLastChunk() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,r=2,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        XCTAssertEqual(delegate.reports, [], "no reply before the last chunk")
        run(controller, "m=1;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [], "no reply before the last chunk")
        run(controller, "m=0;" + bluePixelChunks[2])
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;OK")])
        assertImage(controller, hasFrames: 2)

        // The frame is finished, so a transmission that follows is an image of its own.
        run(controller, "a=t,f=100,t=d,i=6;" + redPNGBase64)
        XCTAssertEqual(delegate.reports.last, reply("i=6;OK"))
        XCTAssertEqual(controller.storedImageCount, 2)
    }

    func testChunkedAnimationFrameWithAFContinuationsIsLoadedAfterItsLastChunk() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "a=f,m=1;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [], "no reply before the last chunk")
        run(controller, "a=f,m=0;" + bluePixelChunks[2])
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;OK")], "the first chunk's resolved frame number")
        assertImage(controller, hasFrames: 2)
    }

    // A chunked frame whose chunks send less data than its size is refused at its last chunk.
    func testChunkedAnimationFrameWithTooLittleDataIsRefused() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "a=f,m=0;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;ENODATA:Insufficient image data 12 < 16")])
        assertImage(controller, hasFrames: 1)
    }

    // kitty takes the quiet level from the first chunk unless a later chunk gives a nonzero one.
    func testChunkedAnimationFrameKeepsTheFirstChunksQuietLevel() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1,q=2;" + bluePixelChunks[0])
        run(controller, "m=0;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [])
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "m=0,q=2;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [])
        assertImage(controller, hasFrames: 1)
    }

    // kitty abandons a chunked frame when a delete command arrives, so the frame gets no reply.
    // A put leaves the frame in progress.
    func testChunkedAnimationFrameIsAbandonedByADeleteButNotByAPut() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "a=p,i=5,p=4,q=2")
        run(controller, "m=1;" + bluePixelChunks[1])
        run(controller, "m=0;" + bluePixelChunks[2])
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;OK")])

        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "a=d,d=i,i=5,p=4")
        run(controller, "m=0;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;OK")], "no second reply")
        XCTAssertEqual(controller.frameCount(imageID: 5), 2)
    }

    // kitty keeps r=1, the root frame, and replaces any r= past the number a new frame would get
    // with that number.
    func testAnimationFrameGoesToTheFrameKittyWouldChoose() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,r=1,f=32,s=2,v=2;" + bluePixelsBase64)
        XCTAssertEqual(controller.frameCount(imageID: 5), 1, "r=1 edits the root frame")
        run(controller, "a=f,i=5,r=7,f=32,s=2,v=2;" + bluePixelsBase64)
        XCTAssertEqual(delegate.reports, [reply("i=5,r=1;OK"),
                                          reply("i=5,r=2;OK")])
        XCTAssertEqual(controller.frameCount(imageID: 5), 2)
    }

    // As in kitty, a chunked frame goes to the frame its first chunk's r= names. The last
    // chunk's own r=, when it has one, is what the reply names, as kitty writes it.
    func testChunkedAnimationFrameGoesToTheFrameItsFirstChunkNames() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,q=2;" + bluePixelsBase64)
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "a=f,m=1;" + bluePixelChunks[1])
        run(controller, "a=f,m=0,r=1;" + bluePixelChunks[2])
        XCTAssertEqual(controller.frameCount(imageID: 5), 3, "a new frame, as the first chunk had no r=")
        run(controller, "a=f,i=5,r=1,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "m=1;" + bluePixelChunks[1])
        run(controller, "m=0,r=2;" + bluePixelChunks[2])
        XCTAssertEqual(delegate.reports, [reply("i=5,r=1;OK"),
                                          reply("i=5,r=2;OK")])
        XCTAssertEqual(controller.frameCount(imageID: 5), 3, "r=1 on the first chunk edited the root frame")
    }

    // q=1 on the first chunk lets an error through.
    func testChunkedAnimationFrameErrorIsSentAtQuietLevelOne() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1,q=1;" + bluePixelChunks[0])
        run(controller, "m=0;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;ENODATA:Insufficient image data 12 < 16")])
    }

    // kitty refuses a chunk that names both an image id and an image number at once, and the
    // frame goes on to be loaded after its last chunk.
    func testAChunkNamingBothIdAndNumberIsRefusedAndTheFrameGoesOn() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "a=f,i=5,I=7,m=1;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7;" + Self.bothError)])
        run(controller, "m=1;" + bluePixelChunks[1])
        run(controller, "m=0;" + bluePixelChunks[2])
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7;" + Self.bothError),
                                          reply("i=5,r=2;OK")])
        assertImage(controller, hasFrames: 2)
    }

    // A transmit-and-display (a=T) in the middle of a chunked frame abandons the frame without a
    // reply and is carried out as usual; kitty would add the a=T to the frame instead. The
    // frame's last chunk then arrives on its own and is handled as a transmission, which names no
    // image and so gets no reply.
    func testATransmitAndDisplayAbandonsAChunkedFrameAndWorks() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "a=T,f=100,t=d,i=6,c=1,r=1;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [reply("i=6;OK")])
        XCTAssertTrue(controller.hasPlacement(imageID: 6, placementID: 0))
        run(controller, "m=0;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [reply("i=6;OK")])
    }

    // kitty ignores m= when the frame's data is in a file, so the frame is read at once and the
    // next command is not one of its chunks.
    func testAnAnimationFrameFromAFileIsReadAtOnceDespiteM() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        let path = Data("/nonexistent/frame.rgba".utf8).base64EncodedString()
        run(controller, "a=f,i=5,t=f,f=32,s=2,v=2,m=1;" + path)
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;EBADF:Failed to read image file")])
        run(controller, "m=0;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;EBADF:Failed to read image file")])
        assertImage(controller, hasFrames: 1)
    }

    // Clearing the images (as a terminal reset does) forgets a chunked frame in progress. A later
    // a=f that names no image is then ignored, as kitty ignores it, instead of being taken as the
    // frame's last chunk.
    func testClearingForgetsAChunkedFrame() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        controller.clear()
        run(controller, "a=f,m=0;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [])
    }

    // A frame for an image that does not exist is refused with kitty's reply at once, even when
    // more chunks are announced.
    func testChunkedAnimationFrameForAMissingImageGetsKittysReplyAtOnce() {
        let (controller, delegate) = makeController()
        run(controller, "a=f,i=9,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        XCTAssertEqual(delegate.reports,
                       [reply("i=9;ENOENT:Animation command refers to non-existent image with id: 9 and number: 0")])
    }

    // kitty refuses a chunk that names both an image id and an image number before it treats the
    // chunk as part of the frame, so a chunk with no a key gets that reply without r=, which kitty
    // writes only for a=f and a=a. The frame's last chunk then names its own r= as given, as
    // kitty's reply does, while the frame goes where the first chunk's r= pointed.
    func testABothIdsChunkWithNoAKeyIsRefusedWithoutAFrameNumber() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "i=5,I=7,r=3,m=1;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7;" + Self.bothError)])
        run(controller, "a=t,i=5,I=7,r=3,m=1;" + bluePixelChunks[1])
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7;" + Self.bothError),
                                          reply("i=5,I=7;" + Self.bothError)])
        run(controller, "m=1;" + bluePixelChunks[1])
        run(controller, "m=0,r=3;" + bluePixelChunks[2])
        XCTAssertEqual(delegate.reports.last, reply("i=5,r=3;OK"))
        XCTAssertEqual(delegate.reports.count, 3)
        XCTAssertEqual(controller.frameCount(imageID: 5), 2)
    }

    // kitty answers a command that names both an image id and an image number before anything
    // else and leaves a chunked frame in progress, even when the command would otherwise
    // interrupt the frame. The frame is then loaded after its last chunk as usual.
    func testABothIdsTransmissionLeavesAChunkedFrameInProgress() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        let path = Data("/nonexistent/frame.rgba".utf8).base64EncodedString()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "a=T,f=100,t=d,i=5,I=7;" + redPNGBase64)
        run(controller, "a=f,t=f,i=5,I=7,r=3;" + path)
        run(controller, "m=1;" + bluePixelChunks[1])
        run(controller, "m=0;" + bluePixelChunks[2])
        XCTAssertEqual(delegate.reports, [reply("i=5,I=7;" + Self.bothError),
                                          reply("i=5,I=7,r=3;" + Self.bothError),
                                          reply("i=5,r=2;OK")])
        assertImage(controller, hasFrames: 2)
    }

    // kitty reads X= on a frame (its blend mode) and C= on a composition (its compose mode) as
    // any unsigned number, so a value other than 0 or 1 does not stop the command or its reply.
    func testAnimationCommandsWithAnyBlendOrComposeModeAreAnswered() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,X=2,f=32,s=2,v=2;" + bluePixelsBase64)
        run(controller, "a=c,i=5,r=1,c=2,C=7")
        run(controller, "a=f,i=9,X=4000000000,f=32,s=2,v=2;" + bluePixelsBase64)
        run(controller, "a=c,i=9,C=2")
        XCTAssertEqual(delegate.reports, [
            reply("i=5,r=2;OK"),
            reply("i=5;OK"),
            reply("i=9;ENOENT:Animation command refers to non-existent image with id: 9 and number: 0"),
            reply("i=9;ENOENT:Animation command refers to non-existent image with id: 9 and number: 0")])
        assertImage(controller, hasFrames: 2)
    }

    // kitty reads s= on an animation control command as any unsigned number and ignores a value
    // above 3, so the command is answered as any other: ENOENT for a missing image, and nothing
    // for an image that exists.
    func testAnimationControlWithAnUnknownStateIsAnsweredAsKittyDoes() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=a,i=9,r=3,s=4")
        run(controller, "a=a,i=5,s=4")
        XCTAssertEqual(delegate.reports, [
            reply("i=9,r=3;ENOENT:Animation command refers to non-existent image with id: 9 and number: 0")])
        XCTAssertFalse(controller.hasRunningAnimations)
        assertImage(controller, hasFrames: 1)
    }

    // MARK: - Chunked uploads, as kitty 0.51.1's handle_add_command and its dispatch answer them

    private static let freedImageError = "EILSEQ:More payload loading refers to non-existent image"

    // kitty copies a nonzero q from any chunk into the first chunk's keys, so a middle chunk
    // with q=2 silences the final reply.
    func testMiddleChunkQuietLevelLastsForTheRestOfTheUpload() {
        let (controller, delegate) = makeController()
        let parts = [redPNGThirds.0, redPNGThirds.1, redPNGThirds.2]
        run(controller, "a=t,i=1,f=100,m=1;" + parts[0])
        run(controller, "m=1,q=2;" + parts[1])
        run(controller, "m=0;" + parts[2])
        XCTAssertEqual(delegate.reports, [])
        run(controller, "a=p,i=1,c=1,r=1")
        XCTAssertEqual(controller.draws().count, 1, "the image was loaded")
    }

    // With q=1 on a middle chunk the OK is not sent, but an error still is.
    func testMiddleChunkQuietLevelOneKeepsErrors() {
        let (controller, delegate) = makeController()
        let parts = [redPNGThirds.0, redPNGThirds.1, redPNGThirds.2]
        run(controller, "a=t,i=1,f=100,m=1;" + parts[0])
        run(controller, "m=1,q=1;" + parts[1])
        run(controller, "m=0;" + parts[2])
        run(controller, "a=t,i=2,f=100,m=1;" + notAnImageBase64)
        run(controller, "m=1,q=1;" + notAnImageBase64)
        run(controller, "m=0;" + notAnImageBase64)
        XCTAssertEqual(delegate.reports.count, 1)
        XCTAssertTrue(delegate.reports.first?.hasPrefix("\u{1B}_Gi=2;EBADPNG:") ?? false, "\(delegate.reports)")
    }

    // When an ordinary query supplies the last bytes of an upload that a transmission began,
    // kitty loads the image, keeps it, places it for an a=T first chunk, and sends only the
    // query's reply. kitty keeps no pixels for an image a query loaded, so it draws nothing
    // there; iTerm2 keeps the pixels the program sent and draws them.
    func testQueryThatFinishesAnUploadLoadsAndDisplaysTheImage() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=T,i=5,f=100,c=1,r=1,m=1;" + first)
        run(controller, "a=q,i=7;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=7;OK")])
        XCTAssertEqual(controller.draws().count, 1, "the first chunk's put was carried out")
        run(controller, "a=p,i=5,p=2,c=1,r=1")
        XCTAssertEqual(delegate.reports.last, reply("i=5,p=2;OK"), "image 5 was kept")
    }

    // The same with an a=t first chunk: the image is kept and not placed.
    func testQueryThatFinishesATransmitKeepsTheImage() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=t,i=5,f=100,m=1;" + first)
        run(controller, "a=q,i=7;" + second)
        XCTAssertEqual(controller.draws().count, 0)
        run(controller, "a=p,i=5,c=1,r=1")
        XCTAssertEqual(delegate.reports, [reply("i=7;OK"), reply("i=5;OK")])
        XCTAssertEqual(controller.draws().count, 1)
    }

    // A query with m=1 adds its data to the upload, and kitty then frees the image being loaded.
    // The next chunk is refused with the first chunk's keys.
    func testChunkAfterAQueryFreedTheUploadIsRefusedWithTheFirstChunksKeys() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=t,i=5,f=100,m=1;" + first)
        run(controller, "a=q,i=7,m=1;" + second)
        run(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=5;" + Self.freedImageError)])
    }

    // A q from the interrupting query lasts too, so the refusal is not sent.
    func testChunkAfterAQuietQueryFreedTheUploadGetsNoReply() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=t,i=5,f=100,m=1;" + first)
        run(controller, "a=q,i=7,m=1,q=2;" + second)
        run(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [])
    }

    // When the refused chunk is itself a query, kitty's reply names the query's id.
    func testQueryAfterAQueryFreedTheUploadIsRefusedWithItsOwnId() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=q,i=6,f=100,m=1;" + first)
        run(controller, "a=q,i=8;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=8;" + Self.freedImageError)])
    }

    // Guard: kitty's parser drops a command whose o key is not z (parse-graphics-command.h), so
    // the "Unknown image compression" reply in its graphics.c is never sent, and iTerm2's parser
    // drops such a command too.
    func testUnknownCompressionIsDroppedByTheParser() {
        XCTAssertNil(KittyImageCommand("a=t,i=1,f=24,s=1,v=1,o=x;AQID"))
        XCTAssertNotNil(KittyImageCommand("a=t,i=1,f=24,s=1,v=1,o=z;AQID"))
    }

    // kitty sets aside the image's size plus 10 bytes for raw pixels sent directly and refuses
    // the chunk that would overflow that buffer with EFBIG, which ends the load.
    func testDirectRawPixelsWithMoreDataThanTheImageNeedsAreRefused() {
        let (controller, delegate) = makeController()
        let pixel = [UInt8](repeating: 0xff, count: 3)
        run(controller, "a=t,i=1,f=24,s=1,v=1;" + Data(pixel + [UInt8](repeating: 0, count: 10)).base64EncodedString())
        run(controller, "a=t,i=2,f=24,s=1,v=1;" + Data(pixel + [UInt8](repeating: 0, count: 11)).base64EncodedString())
        run(controller, "a=t,i=3,f=32,s=1,v=1,m=1;" + Data([UInt8](repeating: 1, count: 4)).base64EncodedString())
        run(controller, "m=1;" + Data([UInt8](repeating: 0, count: 10)).base64EncodedString())
        run(controller, "m=0;" + Data([UInt8](repeating: 0, count: 1)).base64EncodedString())
        run(controller, "a=t,i=4,f=8,s=1,v=1,m=1;" + Data([UInt8](repeating: 1, count: 12)).base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=1;OK"),
                                          reply("i=2;EFBIG:Too much data"),
                                          reply("i=3;EFBIG:Too much data"),
                                          reply("i=4;EFBIG:Too much data")])
    }

    // With o=z the allowance for the compressed data is the image's size plus 1024 bytes, and
    // it is checked before the data is inflated.
    func testCompressedRawPixelsWithMoreDataThanKittyAllowsAreRefused() {
        let (controller, delegate) = makeController()
        let junk = Data((0..<1028).map { UInt8(truncatingIfNeeded: $0 &* 37) })
        run(controller, "a=t,i=1,f=24,s=1,v=1,o=z;" + junk.base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=1;EFBIG:Too much data")])
    }

    private func png(width: Int, height: Int) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    // kitty's PNG reader refuses an image wider or taller than 10000 pixels.
    func testPNGLargerThanKittysLimitIsRefused() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,i=1,f=100;" + png(width: 10001, height: 1).base64EncodedString())
        run(controller, "a=t,i=2,f=100;" + png(width: 1, height: 10001).base64EncodedString())
        run(controller, "a=t,i=3,f=100;" + png(width: 10000, height: 1).base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=1;ENOMEM:PNG image is too large"),
                                          reply("i=2;ENOMEM:PNG image is too large"),
                                          reply("i=3;OK")])
    }

    // kitty refuses a PNG whose S is more than 400000000 when the load starts.
    func testPNGWithAnSLargerThanKittysLimitIsRefused() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,i=1,f=100,S=400000001;" + redPNGBase64)
        run(controller, "a=t,i=2,f=100,S=400000000;" + redPNGBase64)
        XCTAssertEqual(delegate.reports, [reply("i=1;EINVAL:PNG data size too large"), reply("i=2;OK")])
    }

    // kitty applies an animation control command that arrives during an upload to the image
    // being loaded, without a reply, whatever image it names; the upload goes on.
    func testAnimationControlDuringAnUploadGetsNoReply() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=t,i=5,f=100,m=1;" + first)
        run(controller, "a=a,i=9,r=3,s=1")
        run(controller, "m=0;" + second)
        XCTAssertEqual(delegate.reports, [reply("i=5;OK")])
    }

    // After a query freed the image being loaded, kitty refuses it with the command's keys.
    func testAnimationControlAfterAQueryFreedTheUploadIsRefused() {
        let (controller, delegate) = makeController()
        let (first, second) = redPNGChunks
        run(controller, "a=t,i=5,f=100,m=1;" + first)
        run(controller, "a=q,i=7,m=1;" + second)
        run(controller, "a=a,i=9,r=3,s=1")
        XCTAssertEqual(delegate.reports, [
            reply("i=9,r=3;ENOENT:Animation command refers to non-existent image with id: 9 and number: 0")])
    }

    // MARK: - Chunked animation frames, as kitty 0.51.1's handle_animation_frame_load_command answers them

    // kitty checks a frame's size and format when its load starts, so these errors come at the
    // first chunk, with the resolved frame number, and end the load. The next chunk, which has
    // no a key and no image id, is then a transmission of its own with no size, refused with no
    // reply.
    func testChunkedFrameWithAnUnusableSizeOrFormatIsRefusedAtItsFirstChunk() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,s=0,v=2,m=1;" + bluePixelChunks[0])
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;EINVAL:Zero width/height not allowed")])
        run(controller, "m=0;" + bluePixelChunks[1])
        run(controller, "a=f,i=5,f=32,s=10001,v=1,m=1;" + bluePixelChunks[0])
        run(controller, "a=f,i=5,f=7,s=1,v=1,m=1,r=1;" + bluePixelChunks[0])
        run(controller, "a=f,i=5,f=100,S=400000001,m=1;" + bluePixelChunks[0])
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;EINVAL:Zero width/height not allowed"),
                                          reply("i=5,r=2;EINVAL:Image too large, width or height greater than 10000"),
                                          reply("i=5,r=1;EINVAL:Unknown image format: 7"),
                                          reply("i=5,r=2;EINVAL:PNG data size too large")])
        assertImage(controller, hasFrames: 1)
    }

    // The same checks apply to a frame sent in one command.
    func testFrameInOneCommandWithAZeroSizeGetsKittysError() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,s=2,v=0;" + bluePixelsBase64)
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;EINVAL:Zero width/height not allowed")])
    }

    // kitty sets aside the frame's size plus 10 bytes for raw pixels sent directly, and refuses
    // the chunk that would overflow that buffer at once, which ends the load.
    func testChunkedFrameIsRefusedAtTheChunkThatSendsTooMuchData() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        // 2x2 RGBA needs 16 bytes; 26 fit.
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + Data(count: 6).base64EncodedString())
        run(controller, "m=1;" + Data(count: 20).base64EncodedString())
        XCTAssertEqual(delegate.reports, [])
        run(controller, "m=1;" + Data(count: 1).base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;EFBIG:Too much data")])
        run(controller, "m=0;" + bluePixelChunks[2])
        run(controller, "a=f,i=5,f=24,s=1,v=1,m=1;" + Data(count: 14).base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;EFBIG:Too much data"),
                                          reply("i=5,r=2;EFBIG:Too much data")])
        assertImage(controller, hasFrames: 1)
    }

    // kitty looks up the image a chunked frame is for at each chunk. Once the image is freed
    // between chunks other than by a delete command (here by clearing the placements, which frees
    // the images left with none), each later chunk is refused as naming an image that does not
    // exist, with its own keys, so a chunk that names no image gets no reply, and the frame stays
    // in progress: even its last chunk is not answered with the frame's keys.
    func testChunksOfAFrameWhoseImageWasFreedAreRefusedAsNamingNoImage() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        controller.clearPlacements(onScreenOnly: false, screenTop: 0)
        XCTAssertEqual(controller.storedImageCount, 0)
        run(controller, "m=1;" + bluePixelChunks[1])
        run(controller, "m=0;" + bluePixelChunks[2])
        XCTAssertEqual(delegate.reports, [])
        run(controller, "a=f,i=5,m=0;" + bluePixelChunks[2])
        XCTAssertEqual(delegate.reports,
                       [reply("i=5;ENOENT:Animation command refers to non-existent image with id: 5 and number: 0")])
    }

    // An explicit a=t chunk sending data directly goes, in kitty, to the image loader, which
    // finds the image of the frame in progress gone, ends the frame and replies with the
    // frame's first chunk's keys. The next chunk is then a transmission of its own with no
    // size, refused without a reply.
    func testExplicitTransmitChunkOfAFrameWhoseImageWasFreedEndsTheFrame() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        controller.clearPlacements(onScreenOnly: false, screenTop: 0)
        run(controller, "a=t,m=1;" + bluePixelChunks[1])
        run(controller, "m=0;" + bluePixelChunks[2])
        XCTAssertEqual(delegate.reports,
                       [reply("i=5,r=2;EILSEQ:More payload loading refers to non-existent image")])
    }

    // An animation control command during a chunked frame acts, in kitty, on the image being
    // loaded, whatever image it names, without a reply; the frame goes on.
    func testAnimationControlDuringAChunkedFrameActsOnItsImageWithoutAReply() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        run(controller, "a=f,i=5,f=32,s=2,v=2,m=1;" + bluePixelChunks[0])
        run(controller, "a=a,i=9,r=3,s=3")
        run(controller, "m=1;" + bluePixelChunks[1])
        run(controller, "m=0;" + bluePixelChunks[2])
        XCTAssertEqual(delegate.reports, [reply("i=5,r=2;OK")])
        XCTAssertTrue(controller.hasRunningAnimations, "image 5's animation runs")
        assertImage(controller, hasFrames: 2)
    }

    // An a=f chunk with m=1 during an ordinary chunked upload is, in kitty, a chunk of that
    // upload: its data is added, it gets no reply, and the upload's later chunks complete it.
    func testFrameChunkDuringAnUploadIsAddedToTheUpload() {
        let (controller, delegate) = makeControllerWithPlacedImage()
        let parts = [redPNGThirds.0, redPNGThirds.1, redPNGThirds.2]
        run(controller, "a=t,i=6,f=100,m=1;" + parts[0])
        run(controller, "a=f,i=5,m=1;" + parts[1])
        run(controller, "m=0;" + parts[2])
        XCTAssertEqual(delegate.reports, [reply("i=6;OK")])
        run(controller, "a=p,i=6,c=1,r=1")
        XCTAssertEqual(delegate.reports.last, reply("i=6;OK"))
    }

    // When the upload is in an indexed color format, kitty refuses the a=f chunk with the
    // indexed color error, naming the chunk's image, and the upload ends.
    func testFrameChunkDuringAnIndexedUploadIsRefusedAndEndsIt() {
        let (controller, delegate) = makeController()
        run(controller, "a=t,i=6,f=8,s=2,v=1,m=1;" + Data(count: 1).base64EncodedString())
        run(controller, "a=f,i=9,m=1;" + Data(count: 1).base64EncodedString())
        XCTAssertEqual(delegate.reports, [reply("i=9;EINVAL:Animation is not supported for indexed color images")])
        run(controller, "m=0;" + Data(count: 1).base64EncodedString())
        XCTAssertEqual(delegate.reports.count, 1, "the upload ended, so the last chunk is a transmission with no id")
    }
}
