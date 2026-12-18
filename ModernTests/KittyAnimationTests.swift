//
//  KittyAnimationTests.swift
//  ModernTests
//
//  Animation in the kitty graphics protocol: frames (a=f), animation control (a=a),
//  composition (a=c) and frame deletion (d=f and d=F), as kitty's graphics.c carries them out,
//  and the animation running before each frame is drawn. A clock the tests set stands in for
//  time, so nothing depends on how fast the tests run.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class KittyAnimationTests: XCTestCase {
    private final class Delegate: NSObject, KittyImageControllerDelegate {
        var reports = [String]()
        var placementChanges = 0
        func kittyImageControllerReport(message: String) {
            reports.append(message)
        }
        func kittyImageControllerPlacementsDidChange() {
            placementChanges += 1
        }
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

    // KittyImageController.delegate is weak, so the tests keep their delegates alive here.
    private var delegates = [Delegate]()
    private var now: TimeInterval = 0

    private func makeController(budget: Int? = nil) -> (KittyImageController, Delegate) {
        let delegate = Delegate()
        delegates.append(delegate)
        let controller = budget.map { KittyImageController(imageCacheBudget: $0) } ?? KittyImageController()
        controller.delegate = delegate
        controller.clock = { [unowned self] in self.now }
        return (controller, delegate)
    }

    // Sends the APC body `control`, followed by `payload` in base64 when it is given.
    private func send(_ controller: KittyImageController, _ control: String, _ payload: Data? = nil) {
        let apc = payload.map { control + ";" + $0.base64EncodedString() } ?? control
        guard let command = KittyImageCommand(apc) else {
            XCTFail("the parser refused \(apc)")
            return
        }
        controller.execute(command: command)
    }

    private func reply(_ body: String) -> String {
        return "\u{1B}_G" + body + "\u{1B}\\"
    }

    // `count` RGBA pixels of one color.
    private static func rgba(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8 = 255, count: Int) -> Data {
        return Data((0..<count).flatMap { _ in [r, g, b, a] })
    }

    private static let white = rgba(255, 255, 255, count: 16)
    private static let blue = rgba(0, 0, 255, count: 16)
    private static let green = rgba(0, 255, 0, count: 16)

    // Image 1, a 4x4 white square, placed at the top left, with blue as frame 2 and green as
    // frame 3, each with the default gap of 40 ms.
    private func animatedImage(budget: Int? = nil) -> (KittyImageController, Delegate) {
        let (controller, delegate) = makeController(budget: budget)
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=4,v=4,q=2", Self.blue)
        send(controller, "a=f,i=1,f=32,s=4,v=4,q=2", Self.green)
        XCTAssertEqual(controller.frameCount(imageID: 1), 3)
        delegate.reports = []
        return (controller, delegate)
    }

    // Moves the clock to `milliseconds` and runs the animations whose images are on lines
    // `lines`, returning the frame image 1 then shows, whether a frame is due later, and how many
    // seconds from now the next one is due.
    @discardableResult
    private func advance(_ controller: KittyImageController,
                         to milliseconds: Int,
                         lines: Range<Int64> = 0..<100) -> (frame: Int, animating: Bool, delay: Double) {
        now = TimeInterval(milliseconds) / 1000
        var delay = Double.infinity
        _ = controller.advanceAnimations(from: lines.lowerBound,
                                         to: lines.upperBound,
                                         drawsVirtualPlacements: true,
                                         secondsUntilNextFrame: &delay)
        return (controller.currentFrameNumber(imageID: 1), delay.isFinite, delay)
    }

    // The RGBA bytes of the pixel at `x`, `y` (from the top left) of a bitmap.
    private func color(_ bitmap: iTermImage?, x: Int = 0, y: Int = 0) -> [Int]? {
        guard let image = bitmap?.images.firstObject as? NSImage,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cgImage.bitsPerPixel == 32,
              let data = cgImage.dataProvider?.data as Data? else {
            return nil
        }
        let offset = y * cgImage.bytesPerRow + x * 4
        guard data.count >= offset + 4 else {
            return nil
        }
        return (0..<4).map { Int(data[offset + $0]) }
    }

    private func shownColor(_ controller: KittyImageController, x: Int = 0, y: Int = 0) -> [Int]? {
        return color(controller.draws().first { $0.imageID == 1 }?.image, x: x, y: y)
    }

    // MARK: - Running

    // A running animation shows each frame for its gap and then loops back to the root frame,
    // whose gap is 0 until a=a sets it, so the root is skipped as kitty skips gapless frames.
    func testAnimationRunsThroughItsFramesAndLoops() {
        let (controller, _) = animatedImage()
        send(controller, "a=a,i=1,s=3")
        XCTAssertEqual(advance(controller, to: 0).frame, 2, "the root frame is gapless, so frame 2 comes at once")
        XCTAssertEqual(shownColor(controller), [0, 0, 255, 255])
        XCTAssertEqual(advance(controller, to: 39).frame, 2)
        XCTAssertEqual(advance(controller, to: 40).frame, 3)
        XCTAssertEqual(shownColor(controller), [0, 255, 0, 255])
        XCTAssertEqual(advance(controller, to: 80).frame, 2, "the gapless root is skipped on the way round")
    }

    func testRootFrameIsShownForTheGapAnimationControlGivesIt() {
        let (controller, _) = animatedImage()
        send(controller, "a=a,i=1,r=1,z=100,s=3")
        XCTAssertEqual(advance(controller, to: 99).frame, 1)
        XCTAssertEqual(advance(controller, to: 100).frame, 2)
        XCTAssertEqual(advance(controller, to: 140).frame, 3)
        XCTAssertEqual(advance(controller, to: 181).frame, 1)
        XCTAssertEqual(shownColor(controller), [255, 255, 255, 255])
    }

    // A negative z makes a frame gapless: it is never shown, though it can be the base of other
    // frames.
    func testGaplessFrameIsSkipped() {
        let (controller, _) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=4,v=4,z=-1,q=2", Self.blue)
        send(controller, "a=f,i=1,f=32,s=4,v=4,q=2", Self.green)
        send(controller, "a=a,i=1,r=1,z=10,s=3")
        XCTAssertEqual(advance(controller, to: 10).frame, 3)
    }

    // A stopped animation stays on its frame, and stopping one that runs keeps the frame it
    // reached.
    func testStoppedAnimationDoesNotAdvance() {
        let (controller, _) = animatedImage()
        XCTAssertFalse(advance(controller, to: 1000).animating)
        XCTAssertEqual(controller.currentFrameNumber(imageID: 1), 1)
        send(controller, "a=a,i=1,s=3")
        XCTAssertEqual(advance(controller, to: 1000).frame, 2)
        send(controller, "a=a,i=1,s=1")
        let result = advance(controller, to: 2000)
        XCTAssertEqual(result.frame, 2)
        XCTAssertFalse(result.animating)
        XCTAssertFalse(controller.hasRunningAnimations)
    }

    // In the loading state (s=2) the animation waits at the last frame for more frames, and
    // continues once one arrives.
    func testLoadingStateWaitsAtTheLastFrame() {
        let (controller, _) = animatedImage()
        send(controller, "a=a,i=1,r=1,z=10,s=2")
        XCTAssertEqual(advance(controller, to: 10).frame, 2)
        XCTAssertEqual(advance(controller, to: 50).frame, 3)
        let waiting = advance(controller, to: 500)
        XCTAssertEqual(waiting.frame, 3)
        XCTAssertFalse(waiting.animating, "no frame is due until more arrive")
        send(controller, "a=f,i=1,f=32,s=4,v=4,q=2", Self.white)
        XCTAssertEqual(advance(controller, to: 501).frame, 4)
    }

    // v=3 plays the frames twice, counting each return to the start as a loop, and then the
    // animation stays on the last frame.
    func testLoopCountStopsTheAnimation() {
        let (controller, _) = animatedImage()
        send(controller, "a=a,i=1,r=1,z=10,s=3,v=3")
        XCTAssertEqual(advance(controller, to: 10).frame, 2)
        XCTAssertEqual(advance(controller, to: 50).frame, 3)
        XCTAssertEqual(advance(controller, to: 90).frame, 1)
        XCTAssertEqual(advance(controller, to: 100).frame, 2)
        XCTAssertEqual(advance(controller, to: 140).frame, 3)
        let done = advance(controller, to: 1000)
        XCTAssertEqual(done.frame, 3)
        XCTAssertFalse(done.animating)
    }

    // The time until the next frame is reported, so that a frame shown for a long time does not
    // keep the view refreshing at the full rate while it waits.
    func testTimeUntilTheNextFrameIsReported() {
        let (controller, _) = animatedImage()
        send(controller, "a=a,i=1,r=2,z=2000")
        send(controller, "a=a,i=1,s=3")
        let shown = advance(controller, to: 0)
        XCTAssertEqual(shown.frame, 2)
        XCTAssertEqual(shown.delay, 2, accuracy: 0.0001)
        let waiting = advance(controller, to: 500)
        XCTAssertEqual(waiting.frame, 2)
        XCTAssertEqual(waiting.delay, 1.5, accuracy: 0.0001)
        let next = advance(controller, to: 2000)
        XCTAssertEqual(next.frame, 3)
        XCTAssertEqual(next.delay, 0.04, accuracy: 0.0001, "frame 3 has the default gap")
    }

    // A refresh scheduled for the reported delay, on the same clock, comes when the next frame is
    // due and shows it.
    func testScheduledRefreshShowsTheNextFrameWhenItIsDue() throws {
        let (controller, _) = animatedImage()
        var wakeDue: TimeInterval?
        let scheduler = AnimationRefreshScheduler(clock: { [unowned self] in now },
                                                  setWake: { [unowned self] delay in wakeDue = now + delay })
        var refreshedFrame: Int?
        scheduler.refresh = { [unowned self] in
            refreshedFrame = advance(controller, to: Int((now * 1000).rounded())).frame
        }
        send(controller, "a=a,i=1,r=2,z=2000")
        send(controller, "a=a,i=1,s=3")
        let shown = advance(controller, to: 0)
        XCTAssertEqual(shown.frame, 2)
        XCTAssertFalse(scheduler.shouldStayActive(secondsUntilNextFrame: shown.delay,
                                                  activeWindow: 0.1,
                                                  canSchedule: true))
        // The wake-up comes when it is due, and the refresh it brings shows the next frame.
        now = try XCTUnwrap(wakeDue)
        scheduler.wakeDidFire()
        XCTAssertEqual(refreshedFrame, 3)
    }

    // As in kitty, an image moves on to its next frame only while it is drawn.
    func testAnimationPausesWhileTheImageIsNotVisible() {
        let (controller, _) = animatedImage()
        send(controller, "a=a,i=1,s=3")
        XCTAssertEqual(advance(controller, to: 0).frame, 2)
        let hidden = advance(controller, to: 500, lines: 10..<20)
        XCTAssertEqual(hidden.frame, 2, "the image is on line 0, not in view")
        XCTAssertFalse(hidden.animating)
        XCTAssertTrue(controller.hasRunningAnimations, "it goes on once it is in view again")
        XCTAssertEqual(advance(controller, to: 501).frame, 3)
    }

    // Each frame shown is a new bitmap with a new texture identifier, so renderers that keep a
    // texture draw the new frame.
    func testEachFrameShownHasItsOwnTextureIdentifier() {
        let (controller, _) = animatedImage()
        let first = controller.draws().first?.textureIdentifier
        send(controller, "a=a,i=1,c=2")
        let second = controller.draws().first?.textureIdentifier
        XCTAssertNotNil(first)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(shownColor(controller), [0, 0, 255, 255])
    }

    // Making another frame current is drawn at once, with no animation running.
    func testClientDrivenAnimation() {
        let (controller, delegate) = animatedImage()
        let changes = delegate.placementChanges
        send(controller, "a=a,i=1,c=3")
        XCTAssertEqual(controller.currentFrameNumber(imageID: 1), 3)
        XCTAssertEqual(shownColor(controller), [0, 255, 0, 255])
        XCTAssertGreaterThan(delegate.placementChanges, changes, "a frame is asked for")
        XCTAssertEqual(delegate.reports, [], "kitty does not reply to a=a")
        send(controller, "a=a,i=1,c=9")
        XCTAssertEqual(controller.currentFrameNumber(imageID: 1), 3, "a frame that does not exist is ignored")
    }

    // MARK: - Composing frames

    // A frame smaller than the image, with no base frame, is drawn over its background color, or
    // over transparent black when it has none.
    func testPartialFrameIsComposedOverItsBackgroundColor() {
        let (controller, _) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=1,v=1,x=1,y=1,q=2", Data([0, 0, 255, 255]))
        send(controller, "a=f,i=1,f=32,s=1,v=1,Y=16711935,q=2", Data([0, 0, 255, 255]))
        send(controller, "a=a,i=1,c=2")
        XCTAssertEqual(shownColor(controller, x: 1, y: 1), [0, 0, 255, 255])
        XCTAssertEqual(shownColor(controller, x: 0, y: 0), [0, 0, 0, 0])
        send(controller, "a=a,i=1,c=3")
        XCTAssertEqual(shownColor(controller, x: 3, y: 3), [0, 255, 0, 255], "Y=0x00ff00ff")
    }

    // An opaque frame (f=24) without a background color is composed over opaque black.
    func testOpaqueFrameIsComposedOverOpaqueBlack() {
        let (controller, _) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=24,s=1,v=1,q=2", Data([255, 0, 0]))
        send(controller, "a=a,i=1,c=2")
        XCTAssertEqual(shownColor(controller, x: 0, y: 0), [255, 0, 0, 255])
        XCTAssertEqual(shownColor(controller, x: 3, y: 3), [0, 0, 0, 255])
    }

    // c= composes a new frame over another frame, which may itself be composed over another.
    func testFrameComposedOverAChainOfFrames() {
        let (controller, _) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=1,v=1,c=1,q=2", Data([255, 0, 0, 255]))
        send(controller, "a=f,i=1,f=32,s=1,v=1,x=1,c=2,q=2", Data([0, 255, 0, 255]))
        send(controller, "a=a,i=1,c=3")
        XCTAssertEqual(shownColor(controller, x: 0, y: 0), [255, 0, 0, 255])
        XCTAssertEqual(shownColor(controller, x: 1, y: 0), [0, 255, 0, 255])
        XCTAssertEqual(shownColor(controller, x: 3, y: 3), [255, 255, 255, 255])
    }

    // kitty makes a frame whole when drawing it would follow a chain of five frames. The frame
    // then no longer depends on the frames beneath it, so deleting them leaves it as it was.
    func testLongChainIsMadeWhole() {
        let (controller, _) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        for i in 0..<5 {
            send(controller, "a=f,i=1,f=32,s=1,v=1,x=\(i % 4),c=\(i + 1),q=2", Data([0, 0, 255, 255]))
        }
        XCTAssertEqual(controller.frameCount(imageID: 1), 6)
        send(controller, "a=a,i=1,c=6")
        let before = (0..<4).map { shownColor(controller, x: $0, y: 0) }
        XCTAssertEqual(before, Array(repeating: [0, 0, 255, 255], count: 4))
    }

    // r= with an existing frame composes the data onto that frame, which becomes a whole frame.
    func testEditingAFrameComposesOntoIt() {
        let (controller, _) = animatedImage()
        send(controller, "a=a,i=1,c=2")
        send(controller, "a=f,i=1,r=2,f=32,s=1,v=1,x=3,y=3", Data([255, 0, 0, 255]))
        XCTAssertEqual(controller.frameCount(imageID: 1), 3)
        XCTAssertEqual(shownColor(controller, x: 3, y: 3), [255, 0, 0, 255], "the current frame is drawn again")
        XCTAssertEqual(shownColor(controller, x: 0, y: 0), [0, 0, 255, 255])
    }

    // Compressed data, or a PNG, makes a frame as it makes an image. Frames sent in chunks are
    // covered by KittyGraphicsReplyTests.
    func testFramesFromCompressedAndPNGData() throws {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,f=32,s=64,v=64,q=2,C=1", Self.rgba(255, 255, 255, count: 64 * 64))
        let compressed = try XCTUnwrap((Self.rgba(0, 0, 255, count: 64 * 64) as NSData).compressed(using: .zlib) as Data?)
        // NSData's zlib is raw deflate; the protocol wants a zlib stream, so add its header and
        // trailer.
        var stream = Data([0x78, 0x9c])
        stream.append(compressed)
        let adler = Self.adler32(Self.rgba(0, 0, 255, count: 64 * 64))
        stream.append(contentsOf: [UInt8(adler >> 24), UInt8((adler >> 16) & 0xff), UInt8((adler >> 8) & 0xff), UInt8(adler & 0xff)])
        send(controller, "a=f,i=1,f=32,s=64,v=64,o=z", stream)
        let redPNG = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAeUlEQVR4nO3PQQkAMAzAwAqrfxUTMxF7HINABFzm7H7dcEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFj108cEE8uoIF1wAAAABJRU5ErkJggg=="))
        send(controller, "a=f,i=1,f=100", redPNG)
        XCTAssertEqual(delegate.reports, [reply("i=1,r=2;OK"), reply("i=1,r=3;OK")])
        send(controller, "a=a,i=1,c=2")
        XCTAssertEqual(shownColor(controller), [0, 0, 255, 255])
        send(controller, "a=a,i=1,c=3")
        XCTAssertEqual(shownColor(controller), [220, 60, 60, 255], "the PNG's own pixels")
    }

    private static func adler32(_ data: Data) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        return (b << 16) | a
    }

    // kitty refuses a frame larger than its image.
    func testFrameLargerThanTheImageIsRefused() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=5,v=1", Self.rgba(0, 0, 255, count: 5))
        send(controller, "a=f,i=1,f=32,s=1,v=5", Self.rgba(0, 0, 255, count: 5))
        XCTAssertEqual(delegate.reports, [reply("i=1,r=2;EINVAL:Frame width 5 larger than image width: 4"),
                                          reply("i=1,r=2;EINVAL:Frame height 5 larger than image height: 4")])
        XCTAssertEqual(controller.frameCount(imageID: 1), 1)
    }

    func testFrameComposedOverAMissingFrameIsRefused() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=4,v=4,c=5", Self.blue)
        XCTAssertEqual(delegate.reports, [reply("i=1,r=2;EINVAL:No frame with number: 5 found")])
        XCTAssertEqual(controller.frameCount(imageID: 1), 1)
    }

    // The frames count against the budget the images share. An image whose frames alone would
    // take more than all of it gets no more frames.
    func testFramesBeyondTheBudgetAreRefused() {
        // The 4x4 bitmap takes 64 bytes, and each frame 64 more and its overhead.
        let (controller, delegate) = makeController(budget: 64 + 2 * (64 + KittyAnimation.frameOverhead))
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=4,v=4", Self.blue)
        send(controller, "a=f,i=1,f=32,s=4,v=4", Self.green)
        XCTAssertEqual(delegate.reports, [reply("i=1,r=2;OK"),
                                          reply("i=1,r=3;ENOSPC:Cache size exceeded cannot add new frames")])
        XCTAssertEqual(controller.frameCount(imageID: 1), 2)
    }

    // MARK: - Composition (a=c)

    func testCompositionRectanglesMustBeInBoundsAndNotOverlapInOneFrame() {
        let (controller, delegate) = animatedImage()
        send(controller, "a=c,i=1,r=2,c=1,x=3,w=2,h=1")
        send(controller, "a=c,i=1,r=2,c=1,X=3,w=2,h=1")
        send(controller, "a=c,i=1,r=2,c=2,x=1,w=2,h=2")
        send(controller, "a=c,i=1,r=2,c=2,x=2,w=2,h=2")
        XCTAssertEqual(delegate.reports, [
            reply("i=1;EINVAL:The destination rectangle is out of bounds"),
            reply("i=1;EINVAL:The source rectangle is out of bounds"),
            reply("i=1;EINVAL:The source and destination rectangles overlap and the src and destination frames are the same"),
            reply("i=1;OK")])
    }

    // Composing onto the frame shown draws it again.
    func testCompositionOntoTheCurrentFrameIsShown() {
        let (controller, _) = animatedImage()
        send(controller, "a=c,i=1,r=3,c=1,w=1,h=1,q=2")
        XCTAssertEqual(shownColor(controller, x: 0, y: 0), [0, 255, 0, 255])
        XCTAssertEqual(shownColor(controller, x: 1, y: 0), [255, 255, 255, 255])
    }

    // MARK: - Deleting frames (d=f and d=F)

    // As kitty does, deleting the root frame makes the next frame the root, and the current frame
    // moves back with the frames after it.
    func testDeletingFramesKeepsTheCurrentFrame() {
        let (controller, _) = animatedImage()
        send(controller, "a=a,i=1,c=3")
        send(controller, "a=d,d=f,i=1,r=1")
        XCTAssertEqual(controller.frameCount(imageID: 1), 2)
        XCTAssertEqual(controller.currentFrameNumber(imageID: 1), 2)
        XCTAssertEqual(shownColor(controller), [0, 255, 0, 255], "green is still shown")
        send(controller, "a=d,d=f,i=1,r=9")
        XCTAssertEqual(controller.frameCount(imageID: 1), 1, "r past the last frame deletes the last frame")
        XCTAssertEqual(controller.currentFrameNumber(imageID: 1), 1)
        XCTAssertEqual(shownColor(controller), [0, 0, 255, 255], "blue, once frame 2, is the root")
    }

    // d=F deletes a frame like d=f, and an image with only its root frame is freed with its
    // placements.
    func testUppercaseFrameDeletionFreesAnImageWithOnlyItsRootFrame() {
        let (controller, delegate) = animatedImage()
        send(controller, "a=d,d=F,i=1,r=2")
        send(controller, "a=d,d=F,i=1,r=2")
        XCTAssertEqual(controller.frameCount(imageID: 1), 1)
        XCTAssertEqual(controller.storedImageCount, 1)
        send(controller, "a=d,d=F,i=1")
        XCTAssertEqual(controller.storedImageCount, 0)
        XCTAssertFalse(controller.hasPlacement(imageID: 1, placementID: 0))
        XCTAssertEqual(delegate.reports, [], "deleting frames gets no reply")
    }

    // As in kitty 0.51.1, deleting the current frame leaves the current index where it is, so
    // the frame after the deleted one is shown.
    func testDeletingTheCurrentFrameShowsTheFrameThatTakesItsPlace() {
        let (controller, _) = animatedImage()
        send(controller, "a=a,i=1,c=2")
        send(controller, "a=d,d=f,i=1,r=2")
        XCTAssertEqual(controller.frameCount(imageID: 1), 2)
        XCTAssertEqual(controller.currentFrameNumber(imageID: 1), 2)
        XCTAssertEqual(shownColor(controller), [0, 255, 0, 255], "green, once frame 3")
    }

    func testDeletingAFrameAfterTheCurrentOneKeepsTheCurrentFrame() {
        let (controller, _) = animatedImage()
        send(controller, "a=a,i=1,c=2")
        send(controller, "a=d,d=f,i=1,r=3")
        XCTAssertEqual(controller.currentFrameNumber(imageID: 1), 2)
        XCTAssertEqual(shownColor(controller), [0, 0, 255, 255])
    }

    // kitty makes the frames composed over a deleted frame whole first, so they still draw, and
    // the image can still be saved when its root frame was one of them.
    func testDeletingTheRootKeepsTheFramesComposedOverIt() {
        let (controller, _) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=2,v=2,c=1,q=2", Self.rgba(0, 0, 255, count: 4))
        send(controller, "a=a,i=1,c=2")
        send(controller, "a=d,d=f,i=1,r=1")
        XCTAssertEqual(controller.frameCount(imageID: 1), 1)
        XCTAssertEqual(shownColor(controller, x: 0, y: 0), [0, 0, 255, 255])
        XCTAssertEqual(shownColor(controller, x: 3, y: 3), [255, 255, 255, 255])
        XCTAssertEqual(color(controller.rootBitmap(imageID: 1), x: 0, y: 0), [0, 0, 255, 255])
        XCTAssertEqual(color(controller.rootBitmap(imageID: 1), x: 3, y: 3), [255, 255, 255, 255])
        // The bitmap, and the frame left, now whole.
        XCTAssertEqual(controller.storedCost(imageID: 1), 64 + 64 + KittyAnimation.frameOverhead)
    }

    func testDeletingABaseFrameKeepsTheFramesComposedOverIt() {
        let (controller, _) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=1,v=1,c=1,q=2", Data([0, 0, 255, 255]))
        send(controller, "a=f,i=1,f=32,s=1,v=1,x=1,c=2,q=2", Data([0, 255, 0, 255]))
        send(controller, "a=d,d=f,i=1,r=2")
        send(controller, "a=a,i=1,c=2")
        XCTAssertEqual(controller.currentFrameNumber(imageID: 1), 2)
        XCTAssertEqual(shownColor(controller, x: 0, y: 0), [0, 0, 255, 255])
        XCTAssertEqual(shownColor(controller, x: 1, y: 0), [0, 255, 0, 255])
        XCTAssertEqual(shownColor(controller, x: 3, y: 3), [255, 255, 255, 255])
        // The bitmap, the root frame and the frame left, now whole.
        XCTAssertEqual(controller.storedCost(imageID: 1), 64 + 2 * (64 + KittyAnimation.frameOverhead))
    }

    // When making the frames composed over a deleted frame whole would take the image over the
    // budget, the frame is not deleted, as in kitty.
    func testDeletionThatWouldOutgrowTheBudgetIsRefused() {
        // The bitmap and the root frame's pixels take 64 bytes each and each 1x1 frame's 4, and each
        // frame its overhead too. Making the three 1x1 frames whole adds 180 bytes, less the
        // deleted root's 64 and overhead: one byte too many.
        let overhead = KittyAnimation.frameOverhead
        let (controller, _) = makeController(budget: (64 + 64 + 12 + 4 * overhead) + (180 - 64 - overhead) - 1)
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        for _ in 0..<3 {
            send(controller, "a=f,i=1,f=32,s=1,v=1,c=1,q=2", Data([0, 0, 255, 255]))
        }
        XCTAssertEqual(controller.frameCount(imageID: 1), 4)
        send(controller, "a=d,d=f,i=1,r=1")
        XCTAssertEqual(controller.frameCount(imageID: 1), 4)
        XCTAssertEqual(controller.storedImageCount, 1)
    }

    // Deleting a frame other than the current one leaves the current frame's time alone, as in
    // kitty, so an animation whose old frames are deleted as new ones arrive keeps playing, and
    // the frame is not drawn again.
    func testDeletingAnotherFrameKeepsTheCurrentFramesTime() {
        let (controller, _) = animatedImage()
        send(controller, "a=f,i=1,f=32,s=4,v=4,q=2", Self.rgba(255, 0, 0, count: 16))
        send(controller, "a=a,i=1,s=3")
        XCTAssertEqual(advance(controller, to: 0).frame, 2)
        XCTAssertEqual(advance(controller, to: 40).frame, 3)
        now = 0.06
        let texture = controller.draws().first?.textureIdentifier
        send(controller, "a=d,d=f,i=1,r=2")
        XCTAssertEqual(controller.currentFrameNumber(imageID: 1), 2, "green, now frame 2")
        XCTAssertEqual(controller.draws().first?.textureIdentifier, texture)
        XCTAssertEqual(advance(controller, to: 80).frame, 3, "red, on time")
        XCTAssertEqual(shownColor(controller), [255, 0, 0, 255])
    }

    func testFrameDeletionByImageNumber() {
        let (controller, _) = makeController()
        send(controller, "a=T,I=4,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,I=4,f=32,s=4,v=4,q=2", Self.blue)
        XCTAssertEqual(controller.draws().count, 1)
        send(controller, "a=d,d=F,I=4")
        send(controller, "a=d,d=F,I=4")
        XCTAssertEqual(controller.storedImageCount, 0)
    }

    // MARK: - Budget

    // Composing makes the destination frame whole, which takes more bytes. Growth that would
    // take the image over the budget is refused, so the image is never evicted by its own
    // change after being answered OK.
    func testCompositionThatWouldOutgrowTheBudgetIsRefused() {
        // The bitmap and the root frame's pixels take 64 bytes each, the 1x1 frame's 4, and each
        // frame its overhead. Making the 1x1 frame whole would add 60, one byte too many.
        let (controller, delegate) = makeController(budget: 191 + 2 * KittyAnimation.frameOverhead)
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=1,v=1,q=2", Data([0, 0, 255, 255]))
        send(controller, "a=c,i=1,r=1,c=2")
        XCTAssertEqual(delegate.reports, [reply("i=1;ENOSPC:Failed to store image data in cache")])
        XCTAssertEqual(controller.storedImageCount, 1)
        XCTAssertTrue(controller.hasPlacement(imageID: 1, placementID: 0))
        XCTAssertEqual(controller.frameCount(imageID: 1), 2)
    }

    func testEditingAFrameThatWouldOutgrowTheBudgetIsRefused() {
        let (controller, delegate) = makeController(budget: 191 + 2 * KittyAnimation.frameOverhead)
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=1,v=1,q=2", Data([0, 0, 255, 255]))
        send(controller, "a=f,i=1,r=2,f=32,s=1,v=1", Data([0, 255, 0, 255]))
        XCTAssertEqual(delegate.reports, [reply("i=1,r=2;ENOSPC:Failed to cache data for image frame")])
        XCTAssertEqual(controller.storedImageCount, 1)
        XCTAssertTrue(controller.hasPlacement(imageID: 1, placementID: 0))
    }

    // An animation control command for an image with only its root frame keeps no copy of its
    // pixels and runs nothing, but what it set applies once frames arrive.
    func testControllingAStillImageCostsNothing() {
        let (controller, _) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        let cost = controller.storedCost(imageID: 1)
        send(controller, "a=a,i=1,s=3,r=1,z=100,c=1")
        XCTAssertEqual(controller.storedCost(imageID: 1), cost)
        XCTAssertFalse(controller.hasRunningAnimations)

        send(controller, "a=f,i=1,f=32,s=4,v=4,q=2", Self.blue)
        XCTAssertTrue(controller.hasRunningAnimations, "s=3 was remembered")
        XCTAssertEqual(advance(controller, to: 99).frame, 1, "so was the root frame's gap")
        XCTAssertEqual(advance(controller, to: 100).frame, 2)
    }

    // A command that fails for an image with only its root frame makes no copy of the image's
    // pixels. The copy a frame needs counts against the budget from when it is made.
    func testTheRootFramesCopyCountsAgainstTheBudget() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        XCTAssertEqual(controller.storedCost(imageID: 1), 64)
        send(controller, "a=c,i=1,r=2,c=1")
        send(controller, "a=c,i=1,r=1,c=2")
        send(controller, "a=f,i=1,f=32,s=5,v=1", Self.rgba(0, 0, 255, count: 5))
        XCTAssertEqual(delegate.reports, [reply("i=1;ENOENT:No source frame number 2 exists in image id: 1 "),
                                          reply("i=1;ENOENT:No destination frame number 2 exists in image id: 1 "),
                                          reply("i=1,r=2;EINVAL:Frame width 5 larger than image width: 4")])
        XCTAssertEqual(controller.storedCost(imageID: 1), 64)
        send(controller, "a=f,i=1,r=1,f=32,s=1,v=1,q=2", Data([0, 0, 255, 255]))
        XCTAssertEqual(controller.storedCost(imageID: 1), 128 + KittyAnimation.frameOverhead)
    }

    // An image too large for a copy of its root frame to fit in the budget beside it gets no
    // animation, and so is never evicted by its own animation.
    func testAnImageWithNoRoomForItsRootFramesCopyIsRefused() {
        let (controller, delegate) = makeController(budget: 100)
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,r=1,f=32,s=1,v=1", Data([0, 0, 255, 255]))
        send(controller, "a=f,i=1,f=32,s=1,v=1", Data([0, 0, 255, 255]))
        send(controller, "a=c,i=1,r=1,c=1,x=1,w=1,h=1")
        XCTAssertEqual(delegate.reports, [reply("i=1,r=1;ENOSPC:Failed to cache data for image frame"),
                                          reply("i=1,r=2;ENOSPC:Cache size exceeded cannot add new frames"),
                                          reply("i=1;ENOSPC:Failed to store image data in cache")])
        XCTAssertEqual(controller.storedImageCount, 1)
        XCTAssertTrue(controller.hasPlacement(imageID: 1, placementID: 0))
        XCTAssertEqual(controller.storedCost(imageID: 1), 64)
    }

    // As in kitty, an animation control command during a chunked transmission applies to the
    // image being loaded.
    func testAnimationControlDuringAChunkedTransmissionApplies() {
        let (controller, _) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1,m=1", Self.white.prefix(32))
        send(controller, "a=a,s=3,r=1,z=100")
        send(controller, "m=0", Self.white.suffix(32))
        send(controller, "a=f,i=1,f=32,s=4,v=4,q=2", Self.blue)
        XCTAssertTrue(controller.hasRunningAnimations)
        XCTAssertEqual(advance(controller, to: 99).frame, 1)
        XCTAssertEqual(advance(controller, to: 100).frame, 2)
    }

    // Each frame counts what holding it takes besides its pixels, so tiny frames cannot hold far
    // more memory than the budget allows.
    func testEachFrameCountsItsOverheadAgainstTheBudget() {
        let perFrame = 4 + KittyAnimation.frameOverhead
        let (controller, delegate) = makeController(budget: 64 + 64 + KittyAnimation.frameOverhead + 10 * perFrame)
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        for _ in 0..<11 {
            send(controller, "a=f,i=1,f=32,s=1,v=1,q=1", Data([0, 0, 255, 255]))
        }
        XCTAssertEqual(controller.frameCount(imageID: 1), 11)
        XCTAssertEqual(delegate.reports, [reply("i=1,r=12;ENOSPC:Cache size exceeded cannot add new frames")])
    }

    // A command that fails leaves the image's cost as it was, even when it was the first to need
    // a copy of the image's pixels.
    func testAFailedCommandLeavesNoCopyOfThePixels() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        let cost = controller.storedCost(imageID: 1)
        send(controller, "a=c,i=1,r=1,c=1,x=3,w=2,h=1")
        send(controller, "a=c,i=1,r=1,c=1,w=2,h=2,x=1")
        send(controller, "a=f,i=1,f=32,s=1,v=1,c=9", Data([0, 0, 255, 255]))
        XCTAssertEqual(delegate.reports, [
            reply("i=1;EINVAL:The destination rectangle is out of bounds"),
            reply("i=1;EINVAL:The source and destination rectangles overlap and the src and destination frames are the same"),
            reply("i=1,r=2;EINVAL:No frame with number: 9 found")])
        XCTAssertEqual(controller.storedCost(imageID: 1), cost)
        XCTAssertEqual(controller.frameCount(imageID: 1), 1)
    }

    // Nor does a failed command evict other images to make room for a copy it then drops.
    func testAFailedCommandLeavesOtherImagesAlone() {
        // The two 4x4 bitmaps take 64 bytes each. A copy of image 1's pixels would take 64 more
        // and a frame's overhead, which leaves image 2 no room.
        let (controller, _) = makeController(budget: 3 * 64 + KittyAnimation.frameOverhead - 1)
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=T,i=2,f=32,s=4,v=4,q=2,C=1", Self.blue)
        for command in ["a=c,i=1,r=1,c=1,x=3,w=2,h=1,q=2", "a=f,i=1,f=32,s=1,v=1,c=9,q=2"] {
            send(controller, command, command.hasPrefix("a=f") ? Data([0, 0, 255, 255]) : nil)
            XCTAssertEqual(controller.storedImageCount, 2, command)
            XCTAssertTrue(controller.hasPlacement(imageID: 2, placementID: 0), command)
        }
    }

    // A composition naming a frame that an image sent with only a number lacks names the id the
    // image was given, as kitty's does.
    func testCompositionErrorForANumberedImageNamesItsId() throws {
        let (controller, delegate) = makeController()
        send(controller, "a=T,I=7,f=32,s=4,v=4,C=1", Self.white)
        let first = try XCTUnwrap(delegate.reports.first)
        let id = try XCTUnwrap(first.components(separatedBy: "i=").dropFirst().first?.components(separatedBy: ",").first)
        XCTAssertNotEqual(id, "0")
        send(controller, "a=c,I=7,r=2,c=1")
        XCTAssertEqual(delegate.reports.last, reply(",I=7;ENOENT:No source frame number 2 exists in image id: \(id) "))
    }

    // A chunked frame may send no more data than a chunked image, the budget at most.
    func testChunkedFrameDataIsLimitedByTheBudget() {
        let (controller, delegate) = makeController(budget: 1000)
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,f=32,s=100,v=100,m=1", Data(count: 600))
        XCTAssertEqual(delegate.reports, [])
        send(controller, "m=1", Data(count: 600))
        XCTAssertEqual(delegate.reports, [reply("i=1,r=2;EFBIG:Too much data")])
    }

    // MARK: - Files

    // A frame read from a file (t=f) gets the same reply for every failure, as an image does, so
    // a program learns nothing about a file beyond whether it could be used.
    func testFrameFromAFileThatCannotBeUsedGetsTheReadFailure() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tty-graphics-protocol-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let path = KittyImageController.resolvedFileTransmissionURL(directory.appendingPathComponent("frame").path).path
        try Self.rgba(0, 0, 255, count: 64).write(to: URL(fileURLWithPath: path))
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,t=f,f=32,s=8,v=8", Data(path.utf8))
        XCTAssertEqual(delegate.reports, [reply("i=1,r=2;EBADF:Failed to read image file")])
        XCTAssertEqual(controller.frameCount(imageID: 1), 1)
    }

    // As for an image, a frame from a temporary file or shared memory that holds too little data
    // gets the read failure, so a program does not learn how much it held.
    func testFrameFromATemporaryFileWithTooLittleDataGetsTheReadFailure() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tty-graphics-protocol-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let path = KittyImageController.resolvedFileTransmissionURL(directory.appendingPathComponent("tty-graphics-protocol-frame").path).path
        try Data(count: 10).write(to: URL(fileURLWithPath: path))
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,f=32,s=4,v=4,q=2,C=1", Self.white)
        send(controller, "a=f,i=1,t=t,f=32,s=4,v=4", Data(path.utf8))
        XCTAssertEqual(delegate.reports, [reply("i=1,r=2;EBADF:Failed to read image file")])
    }

    // MARK: - Indexed color images

    // kitty refuses frames for an image in an indexed color format, so an animation control
    // command can change nothing about it.
    func testAnimationControlLeavesAnIndexedImageAlone() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=1,f=8,s=2,v=1,q=2,C=1", Data([1, 2]))
        let texture = controller.draws().first?.textureIdentifier
        send(controller, "a=a,i=1,s=3,c=1,r=1,z=10")
        XCTAssertFalse(controller.hasRunningAnimations)
        XCTAssertEqual(controller.draws().first?.textureIdentifier, texture)
        XCTAssertEqual(delegate.reports, [])
    }

    // MARK: - Saving

    // Only the root frame is saved, so the saved pixels stay the root's while another frame is
    // shown, and change when the root frame does.
    func testTheRootFrameIsWhatIsSaved() {
        let (controller, _) = animatedImage()
        send(controller, "a=a,i=1,c=2")
        XCTAssertEqual(color(controller.bitmap(imageID: 1)), [0, 0, 255, 255])
        XCTAssertEqual(color(controller.rootBitmap(imageID: 1)), [255, 255, 255, 255])
        send(controller, "a=c,i=1,r=3,c=1,q=2")
        XCTAssertEqual(color(controller.rootBitmap(imageID: 1)), [0, 255, 0, 255])
    }

    // MARK: - The model

    // kitty's alpha blend, with the same truncation: a translucent pixel over an opaque one, and
    // over a translucent one.
    func testAlphaBlendMatchesKitty() {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let animation = KittyAnimation(rootPixels: Data([255, 0, 0, 255]), width: 1, height: 1, isOpaque: false, colorSpace: space)
        let keys = KittyAnimation.FrameKeys(x: 0, y: 0, gap: 0, blendMode: 0, backgroundColor: 0, baseFrameNumber: 0)
        let translucentBlue = KittyAnimation.TransmittedFrame(pixels: Data([0, 0, 255, 128]), width: 1, height: 1, isOpaque: false)
        guard case .loaded = animation.load(translucentBlue, frameNumber: 1, keys: keys, now: 0) else {
            XCTFail("the frame was refused")
            return
        }
        XCTAssertEqual(animation.rootFrameCanvas().map { Array($0.pixels) }, [126, 0, 128, 255])

        let translucent = KittyAnimation(rootPixels: Data([255, 0, 0, 128]), width: 1, height: 1, isOpaque: false, colorSpace: space)
        _ = translucent.load(translucentBlue, frameNumber: 1, keys: keys, now: 0)
        XCTAssertEqual(translucent.rootFrameCanvas().map { Array($0.pixels) }, [84, 0, 170, 191])
    }

    // An opaque canvas stays opaque: a replaced pixel keeps an alpha of 255, as kitty, which
    // keeps such a canvas without alpha, copies only the color.
    func testReplacingOnAnOpaqueCanvasKeepsItOpaque() {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let animation = KittyAnimation(rootPixels: Data([255, 0, 0, 255]), width: 1, height: 1, isOpaque: true, colorSpace: space)
        let keys = KittyAnimation.FrameKeys(x: 0, y: 0, gap: 0, blendMode: 1, backgroundColor: 0, baseFrameNumber: 0)
        let frame = KittyAnimation.TransmittedFrame(pixels: Data([0, 0, 255, 0]), width: 1, height: 1, isOpaque: false)
        _ = animation.load(frame, frameNumber: 1, keys: keys, now: 0)
        XCTAssertEqual(animation.rootFrameCanvas().map { Array($0.pixels) }, [0, 0, 255, 255])
    }
}
