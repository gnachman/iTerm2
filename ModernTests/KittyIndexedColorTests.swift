//
//  KittyIndexedColorTests.swift
//  ModernTests
//
//  The indexed color formats of the kitty graphics protocol: with f=8 every pixel is one byte, an
//  index into the terminal's color palette, and the image is opaque; with f=16 every pixel is two
//  bytes, the index and then the alpha. Indices 0 to 247 are the 256-color palette, and 248 to
//  255 are special colors: the default background, the default foreground, the selection
//  background, the selected text color, the cursor color, the cursor text color, the link color
//  and the default foreground again. Every expected reply below was observed from kitty 0.51.1
//  itself, driven headless (its own Screen and GraphicsManager, no window), and is quoted byte for
//  byte, except where a comment says otherwise.
//
//  As kitty does, a later change of the palette recolors the image; KittyIndexedColorScreenTests
//  covers that.
//

import XCTest
import AppKit
import zlib
@testable import iTerm2SharedARC

final class KittyIndexedColorTests: XCTestCase {
    // A palette in which index i is red i, green 255 - i, blue 7.
    private static let rampPalette = KittyIndexedColorPalette(rgb: (0..<256).flatMap { [UInt8($0), UInt8(255 - $0), 7] })

    private final class Delegate: NSObject, KittyImageControllerDelegate {
        var reports = [String]()
        var palette = KittyIndexedColorTests.rampPalette
        var paletteRequests = 0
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
        func kittyImageControllerIndexedColorPalette() -> KittyIndexedColorPalette {
            paletteRequests += 1
            return palette
        }
    }

    // KittyImageController.delegate is weak, so the tests keep their delegates alive here.
    private var delegates = [Delegate]()
    private var directory = ""
    private var sharedMemoryNames = [String]()

    override func setUpWithError() throws {
        try super.setUpWithError()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tty-graphics-protocol-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        directory = KittyImageController.resolvedFileTransmissionURL(url.path).path
    }

    override func tearDown() {
        for name in sharedMemoryNames {
            _ = shm_unlink(name)
        }
        if !directory.isEmpty {
            try? FileManager.default.removeItem(atPath: directory)
        }
        super.tearDown()
    }

    private func makeController() -> (KittyImageController, Delegate) {
        let delegate = Delegate()
        delegates.append(delegate)
        let controller = KittyImageController()
        controller.delegate = delegate
        return (controller, delegate)
    }

    // Sends the APC body `control`, followed by `payload` in base64 when it is given.
    private func send(_ controller: KittyImageController,
                      _ control: String,
                      _ payload: Data? = nil,
                      file: StaticString = #filePath,
                      line: UInt = #line) {
        let apc = payload.map { control + ";" + $0.base64EncodedString() } ?? control
        guard let command = KittyImageCommand(apc) else {
            XCTFail("the parser refused \(apc)", file: file, line: line)
            return
        }
        controller.execute(command: command)
    }

    private func reply(_ body: String) -> String {
        return "\u{1B}_G" + body + "\u{1B}\\"
    }

    // The replies to each command, each sent to a new controller.
    private func replies(_ commands: [(String, Data)]) -> [[String]] {
        return commands.map { control, payload in
            let (controller, delegate) = makeController()
            send(controller, control, payload)
            return delegate.reports
        }
    }

    private static func zlibCompressed(_ data: Data) -> Data {
        var destinationLength = compressBound(uLong(data.count))
        var destination = Data(count: Int(destinationLength))
        let status = destination.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) -> Int32 in
            data.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Int32 in
                compress2(out.bindMemory(to: Bytef.self).baseAddress,
                          &destinationLength,
                          input.bindMemory(to: Bytef.self).baseAddress,
                          uLong(data.count),
                          Z_BEST_COMPRESSION)
            }
        }
        XCTAssertEqual(status, Z_OK)
        destination.count = Int(destinationLength)
        return destination
    }

    // The RGBA bytes of every pixel of `image`, row by row from the top left, read from the
    // image's own pixel data so that no color conversion changes them.
    private static func pixels(_ image: iTermImage?) -> [[Int]]? {
        guard let nsImage = image?.images.firstObject as? NSImage,
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cgImage.bitsPerPixel == 32,
              let data = cgImage.dataProvider?.data as Data? else {
            return nil
        }
        var result = [[Int]]()
        for y in 0..<cgImage.height {
            for x in 0..<cgImage.width {
                let offset = y * cgImage.bytesPerRow + x * 4
                result.append((0..<4).map { Int(data[offset + $0]) })
            }
        }
        return result
    }

    // The pixels of the one image drawn.
    private func drawnPixels(_ controller: KittyImageController,
                             file: StaticString = #filePath,
                             line: UInt = #line) -> [[Int]]? {
        let draws = controller.draws()
        XCTAssertEqual(draws.count, 1, "one image is drawn", file: file, line: line)
        return Self.pixels(draws.first?.image)
    }

    // The color of index `i` in the ramp palette with alpha `alpha`.
    private static func ramp(_ i: Int, alpha: Int = 255) -> [Int] {
        return [i, 255 - i, 7, alpha]
    }

    // MARK: - Pixels

    // f=8: each byte is an index, and the image is opaque. kitty answers “ESC_Gi=61;OKESC\”.
    func testOneBytePerPixelIndexesThePalette() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=61,f=8,s=2,v=2,C=1", Data([0, 1, 254, 255]))
        XCTAssertEqual(delegate.reports, [reply("i=61;OK")])
        XCTAssertEqual(drawnPixels(controller), [Self.ramp(0), Self.ramp(1), Self.ramp(254), Self.ramp(255)])
        XCTAssertEqual(controller.draws().first?.image.size, NSSize(width: 2, height: 2))
    }

    // f=16: each pixel is an index and then its alpha. kitty answers “ESC_Gi=62;OKESC\” to this
    // image sent in two chunks.
    func testTwoBytesPerPixelAddAlpha() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=62,f=16,s=2,v=2,C=1,m=1", Data([5, 0, 6, 128]))
        send(controller, "m=0", Data([255, 255, 248, 1]))
        XCTAssertEqual(delegate.reports, [reply("i=62;OK")])
        XCTAssertEqual(drawnPixels(controller), [Self.ramp(5, alpha: 0), Self.ramp(6, alpha: 128),
                                                 Self.ramp(255, alpha: 255), Self.ramp(248, alpha: 1)])
    }

    // An indexed image that loads between a color change and the next frame reads the new
    // palette for itself, but the images already drawn must still be made again at that frame,
    // whatever kind of load it is: a transmission, a query, a transmission that is displayed, or
    // a chunked one.
    func testImageLoadedBeforeTheFrameDoesNotHideAPendingRecolor() {
        let loads: [[(String, Data)]] = [[("a=t,i=64,f=8,s=1,v=1,q=2", Data([1]))],
                                         [("a=q,i=65,f=8,s=1,v=1,q=2", Data([1]))],
                                         [("a=T,i=66,f=8,s=1,v=1,q=2,C=1", Data([1]))],
                                         [("a=t,i=67,f=16,s=1,v=1,q=2,m=1", Data([1])),
                                          ("m=0", Data([255]))]]
        for (index, load) in loads.enumerated() {
            let (controller, delegate) = makeController()
            send(controller, "a=T,i=63,f=8,s=1,v=1,q=2", Data([9]))
            let before = controller.draws().first { $0.imageID == 63 }
            XCTAssertEqual(Self.pixels(before?.image), [Self.ramp(9)], "load \(index)")
            delegate.palette = KittyIndexedColorPalette(rgb: (0..<256).flatMap { [UInt8(255 - $0), 3, UInt8($0)] })
            XCTAssertTrue(controller.indexedColorsMayHaveChanged(), "load \(index)")
            for (control, payload) in load {
                send(controller, control, payload)
            }
            XCTAssertTrue(controller.applyPendingIndexedColorChange(), "load \(index)")
            let after = controller.draws().first { $0.imageID == 63 }
            XCTAssertEqual(Self.pixels(after?.image), [[246, 3, 9, 255]], "load \(index)")
            XCTAssertNotEqual(after?.textureIdentifier, before?.textureIdentifier, "load \(index)")
            XCTAssertTrue(controller.indexedImageCountIsExact, "load \(index)")
        }
    }

    // The count of stored indexed images, which lets a refresh skip the palette for a session
    // that has none, stays exact as images are stored, replaced, evicted, deleted and cleared.
    func testIndexedImageCountStaysExact() {
        let delegate = Delegate()
        delegates.append(delegate)
        let controller = KittyImageController(imageCacheBudget: 64)
        controller.delegate = delegate
        func check(_ step: String, _ expected: Int) {
            XCTAssertEqual(controller.storedIndexedImageCount, expected, step)
            XCTAssertTrue(controller.indexedImageCountIsExact, step)
        }
        send(controller, "a=t,i=1,f=8,s=2,v=2,q=2", Data(count: 4))
        check("one indexed image", 1)
        send(controller, "a=t,i=2,f=32,s=1,v=1,q=2", Data(count: 4))
        check("and an RGBA image", 1)
        send(controller, "a=t,i=1,f=8,s=2,v=2,q=2", Data(count: 4))
        check("the indexed image sent again under its id", 1)
        send(controller, "a=t,i=1,f=32,s=1,v=1,q=2", Data(count: 4))
        check("replaced by an RGBA image", 0)
        send(controller, "a=t,i=3,f=8,s=2,v=2,q=2", Data(count: 4))
        send(controller, "a=t,f=16,s=1,v=1,q=2", Data(count: 2))
        check("an indexed image with no id too", 2)
        send(controller, "a=t,i=4,f=32,s=4,v=4,q=2", Data(count: 64))
        check("a large image evicts the others", 0)
        send(controller, "a=t,i=5,f=8,s=2,v=2,q=2", Data(count: 4))
        send(controller, "a=d,d=I,i=5,q=2")
        check("deleted", 0)
        send(controller, "a=t,i=6,f=8,s=2,v=2,q=2", Data(count: 4))
        controller.clear()
        check("cleared", 0)
    }

    // When the store's budget makes it evict a placed indexed image, the count stays exact, and
    // the images left are still recolored at the next frame.
    func testEvictingAPlacedIndexedImageKeepsTheCountExact() {
        let delegate = Delegate()
        delegates.append(delegate)
        // Each 2x2 f=8 image costs 16 bytes of RGBA and 4 of indices, so two fit and a third
        // makes the store evict the least recently used one, which is placed.
        let controller = KittyImageController(imageCacheBudget: 50)
        controller.delegate = delegate
        send(controller, "a=T,i=1,f=8,s=2,v=2,q=2,C=1", Data([1, 1, 1, 1]))
        send(controller, "a=T,i=2,f=8,s=2,v=2,q=2,C=1", Data([2, 2, 2, 2]))
        XCTAssertEqual(controller.storedIndexedImageCount, 2)
        send(controller, "a=T,i=3,f=8,s=2,v=2,q=2,C=1", Data([3, 3, 3, 3]))
        XCTAssertEqual(controller.storedImageCount, 2)
        XCTAssertEqual(controller.storedIndexedImageCount, 2)
        XCTAssertTrue(controller.indexedImageCountIsExact)
        let survivors = controller.draws().map(\.imageID).sorted()
        XCTAssertEqual(survivors.count, 2)
        XCTAssertTrue(survivors.contains(3))

        delegate.palette = KittyIndexedColorPalette(rgb: (0..<256).flatMap { [UInt8(255 - $0), 3, UInt8($0)] })
        XCTAssertTrue(controller.indexedColorsMayHaveChanged())
        XCTAssertTrue(controller.applyPendingIndexedColorChange())
        for draw in controller.draws() {
            let index = Int(draw.imageID)
            XCTAssertEqual(Self.pixels(draw.image)?.first, [255 - index, 3, index, 255], "image \(index)")
        }
    }

    // A refresh in a session that holds only RGB images examines no image, however many there
    // are, before or after a color change.
    func testRefreshWithoutIndexedImagesDoesNoWork() {
        let (controller, delegate) = makeController()
        for id in 1...100 {
            send(controller, "a=T,i=\(id),f=32,s=1,v=1,q=2,C=1", Data([1, 2, 3, 255]))
        }
        _ = controller.draws()
        for _ in 0..<10 {
            XCTAssertFalse(controller.applyPendingIndexedColorChange())
        }
        XCTAssertFalse(controller.indexedColorsMayHaveChanged())
        XCTAssertFalse(controller.applyPendingIndexedColorChange())
        XCTAssertEqual(controller.indexedColorApplyWork, 0)
        XCTAssertEqual(delegate.paletteRequests, 0)
    }

    // When a color may have changed, the image keeps its colors until a frame is about to be
    // drawn; then it is made again from its index bytes in the new palette, with a new texture
    // identifier, and the image's id, unique id and placement stay. Until a change is reported
    // the palette is not read again.
    func testImageIsRecoloredWhenTheColorsChange() {
        let (controller, delegate) = makeController()
        send(controller, "a=T,i=63,f=16,s=1,v=1,q=2", Data([9, 77]))
        XCTAssertEqual(drawnPixels(controller), [Self.ramp(9, alpha: 77)])
        let before = controller.draws().first
        delegate.palette = KittyIndexedColorPalette(rgb: (0..<256).flatMap { [UInt8(255 - $0), 3, UInt8($0)] })
        XCTAssertEqual(drawnPixels(controller), [Self.ramp(9, alpha: 77)], "nothing reported a change yet")
        XCTAssertEqual(delegate.paletteRequests, 1)
        XCTAssertTrue(controller.indexedColorsMayHaveChanged())
        XCTAssertEqual(drawnPixels(controller), [Self.ramp(9, alpha: 77)], "no frame yet")
        XCTAssertEqual(delegate.paletteRequests, 1)
        XCTAssertTrue(controller.applyPendingIndexedColorChange())
        XCTAssertEqual(drawnPixels(controller), [[246, 3, 9, 77]])
        let after = controller.draws().first
        XCTAssertEqual(delegate.paletteRequests, 2)
        XCTAssertEqual(controller.indexedImageRecolorCount, 1)
        XCTAssertEqual(after?.imageID, 63)
        XCTAssertEqual(after?.imageUniqueID, before?.imageUniqueID)
        XCTAssertNotEqual(after?.textureIdentifier, before?.textureIdentifier)
        XCTAssertTrue(controller.hasPlacement(imageID: 63, placementID: 0))
    }

    // A delegate that has no palette gets black for every index.
    func testWithoutAPaletteEveryIndexIsBlack() {
        final class NoPaletteDelegate: NSObject, KittyImageControllerDelegate {
            func kittyImageControllerReport(message: String) {}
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
        let delegate = NoPaletteDelegate()
        let controller = KittyImageController()
        controller.delegate = delegate
        send(controller, "a=T,i=64,f=16,s=2,v=1,q=2", Data([3, 200, 250, 255]))
        XCTAssertEqual(drawnPixels(controller), [[0, 0, 0, 200], [0, 0, 0, 255]])
    }

    // MARK: - Replies

    // A query loads the data and replies, and stores nothing. kitty: “ESC_Gi=1;OKESC\” for both.
    func testQueryOfEachFormat() {
        let (controller, delegate) = makeController()
        send(controller, "a=q,i=1,f=8,s=2,v=2", Data([0, 1, 2, 3]))
        send(controller, "a=q,i=1,f=16,s=2,v=2", Data([0, 0, 1, 128, 2, 255, 255, 0]))
        XCTAssertEqual(delegate.reports, [reply("i=1;OK"), reply("i=1;OK")])
        XCTAssertEqual(controller.storedImageCount, 0)
    }

    // a=t stores the image for a later put. kitty: “ESC_Gi=60;OKESC\”.
    func testTransmitThenPut() {
        let (controller, delegate) = makeController()
        send(controller, "a=t,i=60,f=8,s=2,v=2", Data([0, 1, 2, 3]))
        XCTAssertEqual(delegate.reports, [reply("i=60;OK")])
        send(controller, "a=p,i=60,q=2")
        XCTAssertEqual(drawnPixels(controller), [Self.ramp(0), Self.ramp(1), Self.ramp(2), Self.ramp(3)])
    }

    // kitty needs width times height times the bytes per pixel. With less it answers
    // “ESC_Gi=1;ENODATA:Insufficient image data: 3 < 4ESC\” and “... 7 < 8ESC\”; with more it
    // ignores the rest (“ESC_Gi=1;OKESC\” for four bytes too many).
    func testDataSize() {
        XCTAssertEqual(replies([("a=q,i=1,f=8,s=2,v=2", Data([0, 1, 2])),
                                ("a=q,i=1,f=16,s=2,v=2", Data(0..<7)),
                                ("a=q,i=1,f=8,s=2,v=2", Data(count: 8))]),
                       [[reply("i=1;ENODATA:Insufficient image data: 3 < 4")],
                        [reply("i=1;ENODATA:Insufficient image data: 7 < 8")],
                        [reply("i=1;OK")]])
    }

    // kitty: “ESC_Gi=1;EINVAL:Zero width/height not allowedESC\” with no s or no v, and
    // “ESC_Gi=1;EINVAL:Image too large, width or height greater than 10000ESC\”.
    func testDimensions() {
        XCTAssertEqual(replies([("a=q,i=1,f=8,v=2", Data(count: 4)),
                                ("a=q,i=1,f=16,s=2", Data(count: 4)),
                                ("a=q,i=1,f=8,s=10001,v=1", Data(count: 4))]),
                       [[reply("i=1;EINVAL:Zero width/height not allowed")],
                        [reply("i=1;EINVAL:Zero width/height not allowed")],
                        [reply("i=1;EINVAL:Image too large, width or height greater than 10000")]])
    }

    // Compressed data must inflate to exactly the size the image needs. kitty:
    // “ESC_Gi=1;OKESC\” for both formats, “ESC_Gi=1;EINVAL:Image data size post inflation does
    // not match expected sizeESC\” for a byte too few and “ESC_Gi=1;EINVAL:Failed to inflate
    // image data with error: Z_BUF_ERRORESC\” for a byte too many.
    func testCompressedData() {
        XCTAssertEqual(replies([("a=q,i=1,f=8,o=z,s=2,v=2", Self.zlibCompressed(Data([0, 1, 2, 3]))),
                                ("a=q,i=1,f=16,o=z,s=2,v=1", Self.zlibCompressed(Data([0, 1, 2, 3]))),
                                ("a=q,i=1,f=8,o=z,s=2,v=2", Self.zlibCompressed(Data([0, 1, 2]))),
                                ("a=q,i=1,f=8,o=z,s=2,v=2", Self.zlibCompressed(Data([0, 1, 2, 3, 4])))]),
                       [[reply("i=1;OK")],
                        [reply("i=1;OK")],
                        [reply("i=1;EINVAL:Image data size post inflation does not match expected size")],
                        [reply("i=1;EINVAL:Failed to inflate image data with error: Z_BUF_ERROR")]])
        let (controller, _) = makeController()
        send(controller, "a=T,i=2,f=16,o=z,s=2,v=1,q=2", Self.zlibCompressed(Data([10, 255, 20, 0])))
        XCTAssertEqual(drawnPixels(controller), [Self.ramp(10), Self.ramp(20, alpha: 0)])
    }

    // The data may come from a temporary file or a shared memory object, but not a file.
    func testEveryMedium() {
        let data = Data([7, 255, 8, 64])
        var names = [(String, String)]()
        for medium in ["f", "t"] {
            let path = (directory as NSString).appendingPathComponent("tty-graphics-protocol-\(medium)")
            XCTAssertNoThrow(try data.write(to: URL(fileURLWithPath: path)))
            names.append((medium, path))
        }
        let shm = "/kic\(getpid())"
        sharedMemoryNames.append(shm)
        _ = shm_unlink(shm)
        let fd = FileManager.default.it_shmOpen(shm, oflag: O_CREAT | O_EXCL | O_RDWR, mode: 0o600)
        XCTAssertGreaterThanOrEqual(fd, 0)
        if fd >= 0 {
            // A shared memory object cannot be written with write(2), only through a mapping.
            XCTAssertEqual(ftruncate(fd, off_t(data.count)), 0)
            let pointer = mmap(nil, data.count, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0)
            XCTAssertNotEqual(pointer, MAP_FAILED)
            if let pointer, pointer != MAP_FAILED {
                data.withUnsafeBytes { bytes in
                    pointer.copyMemory(from: bytes.baseAddress!, byteCount: data.count)
                }
                munmap(pointer, data.count)
            }
            close(fd)
        }
        names.append(("s", shm))
        for (medium, name) in names {
            let (controller, delegate) = makeController()
            send(controller, "a=T,i=3,f=16,s=2,v=1,t=\(medium)", Data(name.utf8))
            if medium == "f" {
                // A file (t=f) is read only for a whole PNG.
                XCTAssertEqual(delegate.reports, [reply("i=3;EBADF:Failed to read image file")])
                continue
            }
            XCTAssertEqual(delegate.reports, [reply("i=3;OK")], medium)
            XCTAssertEqual(drawnPixels(controller), [Self.ramp(7), Self.ramp(8, alpha: 64)], medium)
        }
    }

    // The replies to each command, each sent to a new controller that holds image 63 (f=8), image
    // 71 (f=24) and an f=8 image with number 9. The setup sends no q, because kitty answers a
    // frame with no q key with the q of the last transmission it started.
    private func animationReplies(_ commands: [[(String, Data?)]]) -> [[String]] {
        return commands.map { sequence in
            let (controller, delegate) = makeController()
            send(controller, "a=t,i=63,f=8,s=2,v=1", Data([1, 2]))
            send(controller, "a=t,i=71,f=24,s=1,v=1", Data([1, 2, 3]))
            send(controller, "a=t,I=9,f=8,s=2,v=1", Data([1, 2]))
            delegate.reports = []
            for (control, payload) in sequence {
                send(controller, control, payload)
            }
            return delegate.reports
        }
    }

    // kitty refuses a frame for an indexed image, or a frame in an indexed format for any image,
    // before it works out the frame number, so r= appears only when the command gave it, and a
    // chunked frame is answered at its first chunk; its later chunks get no reply and the image
    // is unharmed. A composition for an indexed image gets its own text. Every reply below is
    // kitty's, byte for byte; a frame for an RGB image keeps iTerm2's usual refusal.
    func testAnimationIsRefused() {
        let rgb = Data([1, 2, 3])
        let animation = "EINVAL:Animation is not supported for indexed color images"
        let composition = "EINVAL:Composition is not supported for indexed color images"
        XCTAssertEqual(animationReplies([[("a=f,i=63,f=24,s=1,v=1", rgb)],
                                         [("a=f,i=63,r=3,f=24,s=1,v=1", rgb)],
                                         [("a=f,i=63,p=4,f=24,s=1,v=1", rgb)],
                                         [("a=f,I=9,f=24,s=1,v=1", rgb)],
                                         [("a=f,i=71,f=8,s=1,v=1", Data([1]))],
                                         [("a=f,i=71,f=16,r=1,s=1,v=1", Data([1, 2]))],
                                         [("a=f,i=63,q=1,f=24,s=1,v=1", rgb)],
                                         [("a=f,i=63,q=2,f=24,s=1,v=1", rgb)],
                                         [("a=f,i=63,f=24,s=1,v=1,m=1", Data([1])),
                                          ("m=1", Data([2])),
                                          ("m=0", Data([3])),
                                          ("a=p,i=63", nil)],
                                         [("a=c,i=63,r=1,c=1", nil)],
                                         [("a=c,i=63,p=4,r=1,c=1", nil)],
                                         [("a=c,I=9,r=1,c=1", nil)],
                                         [("a=c,i=63,r=1,c=1,q=1", nil)],
                                         [("a=c,i=63,r=1,c=1,q=2", nil)],
                                         [("a=f,i=71,f=24,s=1,v=1", rgb)]]),
                       [[reply("i=63;" + animation)],
                        [reply("i=63,r=3;" + animation)],
                        [reply("i=63,p=4;" + animation)],
                        [reply(",I=9;" + animation)],
                        [reply("i=71;" + animation)],
                        [reply("i=71,r=1;" + animation)],
                        [reply("i=63;" + animation)],
                        [],
                        [reply("i=63;" + animation), reply("i=63;OK")],
                        [reply("i=63;" + composition)],
                        [reply("i=63,p=4;" + composition)],
                        [reply(",I=9;" + composition)],
                        [reply("i=63;" + composition)],
                        [],
                        [reply("i=71,r=2;EINVAL:Animation is not supported")]])
    }

    // MARK: - The session's palette

    // A color with these 8-bit components in the app's default color space, in which a palette
    // read from a color map is expressed.
    private static func defaultSpaceColor(_ r: Int, _ g: Int, _ b: Int) -> NSColor {
        let components = [CGFloat(r) / 255, CGFloat(g) / 255, CGFloat(b) / 255, 1]
        return NSColor(colorSpace: NSColorSpace.it_default(), components: components, count: 4)
    }

    // KittyIndexedColorPalette reads a color map's 256-color entries for indices 0 to 247, and
    // the special colors for 248 to 255, in the app's default color space.
    func testPaletteFromAColorMap() {
        let colorMap = iTermColorMap()
        func set(_ key: Int32, _ r: Int, _ g: Int, _ b: Int) {
            colorMap.setColor(Self.defaultSpaceColor(r, g, b), forKey: key)
        }
        for i in Int32(0)..<256 {
            set(kColorMap8bitBase + i, Int(i), 1, 2)
        }
        set(kColorMapBackground, 10, 0, 0)
        set(kColorMapForeground, 20, 0, 0)
        set(kColorMapSelection, 30, 0, 0)
        set(kColorMapSelectedText, 40, 0, 0)
        set(kColorMapCursor, 50, 0, 0)
        set(kColorMapCursorText, 60, 0, 0)
        set(kColorMapLink, 70, 0, 0)
        let palette = KittyIndexedColorPalette(colorMap: colorMap, smartCursorColor: false, selectedTextKeepsItsColor: false)
        XCTAssertEqual(palette.colorSpace, NSColorSpace.it_default())
        func entry(_ palette: KittyIndexedColorPalette, _ i: Int) -> [UInt8] {
            return Array(palette.rgb[(i * 3)..<(i * 3 + 3)])
        }
        XCTAssertEqual(entry(palette, 0), [0, 1, 2])
        XCTAssertEqual(entry(palette, 16), [16, 1, 2])
        XCTAssertEqual(entry(palette, 247), [247, 1, 2])
        XCTAssertEqual((248...255).map { entry(palette, $0) },
                       [[10, 0, 0], [20, 0, 0], [30, 0, 0], [40, 0, 0], [50, 0, 0], [60, 0, 0], [70, 0, 0], [20, 0, 0]])

        // As in kitty, a special color that a setting takes from the cell is the default
        // foreground (cursor) or background (cursor text, selected text).
        let smart = KittyIndexedColorPalette(colorMap: colorMap, smartCursorColor: true, selectedTextKeepsItsColor: false)
        XCTAssertEqual((248...255).map { entry(smart, $0) },
                       [[10, 0, 0], [20, 0, 0], [30, 0, 0], [40, 0, 0], [20, 0, 0], [10, 0, 0], [70, 0, 0], [20, 0, 0]])
        let keeps = KittyIndexedColorPalette(colorMap: colorMap, smartCursorColor: false, selectedTextKeepsItsColor: true)
        XCTAssertEqual((248...255).map { entry(keeps, $0) },
                       [[10, 0, 0], [20, 0, 0], [30, 0, 0], [10, 0, 0], [50, 0, 0], [60, 0, 0], [70, 0, 0], [20, 0, 0]])
    }

    // In a session, the palette is the session's colors: the profile's colors as loaded into the
    // screen, with entries changed by OSC 4. OSC 4 for index 255 changes the 256-color palette's
    // entry, which an image does not use: index 255 of an image is the default foreground.
    func testSessionPaletteIncludesProfileColorsAndOSC4() {
        final class ReportingSession: FakeSession {
            var reports = [String]()
            override func screenSendReport(_ data: Data) {
                reports.append(String(decoding: data, as: UTF8.self))
            }
        }
        let session = ReportingSession()
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        let config = VT100MutableScreenConfiguration()
        config.sessionGuid = "KittyIndexedColorTests"
        config.cellSize = NSSize(width: 10, height: 20)
        config.backingScaleFactor = 1
        config.maxScrollbackLines = 100
        config.unicodeVersion = 9
        config.isDirty = true
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.setConfig(config)
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(40, height: 10, mutableState: mutableState)
        })
        let color = Self.defaultSpaceColor
        var profileColors: [NSNumber: Any] = [NSNumber(value: kColorMapForeground): color(200, 201, 202),
                                              NSNumber(value: kColorMapBackground): color(1, 2, 3),
                                              NSNumber(value: kColorMapSelection): color(4, 5, 6),
                                              NSNumber(value: kColorMapSelectedText): color(7, 8, 9),
                                              NSNumber(value: kColorMapCursor): color(10, 11, 12),
                                              NSNumber(value: kColorMapCursorText): color(13, 14, 15),
                                              NSNumber(value: kColorMapLink): color(16, 17, 18)]
        for i in Int32(0)..<16 {
            profileColors[NSNumber(value: kColorMapAnsiBlack + i)] = color(100 + Int(i), 0, 50)
        }
        screen.setColorsFrom(profileColors, harmonize: false)
        let indices: [UInt8] = [1, 2, 200, 248, 249, 250, 251, 252, 253, 254, 255]
        // OSC 4 colors are in the app's default color space, as the profile's colors here are.
        let osc4 = "\u{1b}]4;2;rgb:12/34/56\u{07}\u{1b}]4;200;rgb:ab/cd/ef\u{07}\u{1b}]4;255;rgb:ff/00/ff\u{07}"
        let kitty = "\u{1b}_Ga=T,i=9,f=8,s=\(indices.count),v=1,q=2,C=1;" + Data(indices).base64EncodedString() + "\u{1b}\\"
        screen.inject(Data((osc4 + kitty).utf8))
        screen.waitForQueuedTokensForTesting()
        screen.performBlock(joinedThreads: { _, _, _ in })
        screen.waitForQueuedTokensForTesting()
        var image: iTermImage?
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            image = mutableState.kittyImageDraws.first?.image
        })
        XCTAssertEqual(Self.pixels(image), [[101, 0, 50, 255],   // ANSI red from the profile
                                            [0x12, 0x34, 0x56, 255],  // index 2 changed by OSC 4
                                            [0xab, 0xcd, 0xef, 255],  // index 200 changed by OSC 4
                                            [1, 2, 3, 255],  // background
                                            [200, 201, 202, 255],  // foreground
                                            [4, 5, 6, 255],  // selection
                                            [7, 8, 9, 255],  // selected text
                                            [10, 11, 12, 255],  // cursor
                                            [13, 14, 15, 255],  // cursor text
                                            [16, 17, 18, 255],  // link
                                            [200, 201, 202, 255]])  // foreground again
    }
}
