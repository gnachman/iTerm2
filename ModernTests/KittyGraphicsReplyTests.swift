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
        func kittyImageControllerMoveCursor(dx: Int, dy: Int) {}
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
        XCTAssertEqual(delegate.reports, [reply("i=41;invalid payload")])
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
}
