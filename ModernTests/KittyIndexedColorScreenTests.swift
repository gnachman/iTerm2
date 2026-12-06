//
//  KittyIndexedColorScreenTests.swift
//  ModernTests
//
//  kitty draws an image in an indexed color format (f=8 or f=16) from the terminal's palette each
//  time it draws it (indexed_graphics.slang and indexed_image_color in background.slang read the
//  color table of the window at draw time), so a change of the palette recolors the image. Both
//  screens of a kitty window share one color table, so images on the alternate screen and in the
//  scrollback recolor too. These tests drive a real screen: the image is transmitted and shown
//  with kitty graphics commands, the colors are changed with escape sequences, the profile's
//  colors or the configuration, and the pixels of the drawn image are read back.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class KittyIndexedColorScreenTests: XCTestCase {
    // Applies the dynamic colors that OSC 10, 11 and 12 set to the screen's color map, as
    // PTYSession does by way of the profile.
    private final class ColorSession: FakeSession {
        var reports = [String]()
        var redrawSoonRequests = 0
        override func screenScheduleRedrawSoon() {
            redrawSoonRequests += 1
        }
        override func screenSendReport(_ data: Data) {
            reports.append(String(decoding: data, as: UTF8.self))
        }
        override func screenSetColor(_ color: NSColor?, profileKey: String?) -> Bool {
            guard let color, let profileKey, let screen = self.screen else {
                return true
            }
            let keys = [kColorMapForeground, kColorMapBackground, kColorMapCursor, kColorMapSelection,
                        kColorMapSelectedText, kColorMapCursorText]
            if let key = keys.first(where: { screen.colorMap.profileKey(forColorMapKey: $0) == profileKey }) {
                screen.setColor(color, forKey: key)
            }
            return true
        }
    }

    private var session = ColorSession()

    override func setUp() {
        super.setUp()
        session = ColorSession()
    }

    // A color with these 8-bit components in the app's default color space, in which the palette
    // of indexed images is expressed, so the pixels hold exactly these components.
    private static func color(_ r: Int, _ g: Int, _ b: Int) -> NSColor {
        let components = [CGFloat(r) / 255, CGFloat(g) / 255, CGFloat(b) / 255, 1]
        return NSColor(colorSpace: NSColorSpace.it_default(), components: components, count: 4)
    }

    private func makeConfig(_ configure: (VT100MutableScreenConfiguration) -> Void = { _ in }) -> VT100MutableScreenConfiguration {
        let config = VT100MutableScreenConfiguration()
        config.sessionGuid = "KittyIndexedColorScreenTests"
        config.cellSize = NSSize(width: 10, height: 20)
        config.backingScaleFactor = 1
        config.maxScrollbackLines = 100
        config.unicodeVersion = 9
        configure(config)
        config.isDirty = true
        return config
    }

    // A 40x10 screen whose profile colors are: ANSI color i is (100 + i, 0, 50), entry i of the
    // rest of the 256-color palette is (i, 7, 7), the foreground
    // (200, 201, 202), the background (1, 2, 3), the selection (4, 5, 6), the selected text
    // (7, 8, 9), the cursor (10, 11, 12), the cursor text (13, 14, 15) and the link (16, 17, 18).
    private func makeScreen(_ configure: (VT100MutableScreenConfiguration) -> Void = { _ in }) -> VT100Screen {
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        let config = makeConfig(configure)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.setConfig(config)
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(40, height: 10, mutableState: mutableState)
        })
        screen.setColorsFrom(Self.profileColors(), harmonize: false)
        return screen
    }

    private static func profileColors(foreground: NSColor = color(200, 201, 202)) -> [NSNumber: Any] {
        var colors: [NSNumber: Any] = [NSNumber(value: kColorMapForeground): foreground,
                                       NSNumber(value: kColorMapBackground): color(1, 2, 3),
                                       NSNumber(value: kColorMapSelection): color(4, 5, 6),
                                       NSNumber(value: kColorMapSelectedText): color(7, 8, 9),
                                       NSNumber(value: kColorMapCursor): color(10, 11, 12),
                                       NSNumber(value: kColorMapCursorText): color(13, 14, 15),
                                       NSNumber(value: kColorMapLink): color(16, 17, 18)]
        for i in Int32(0)..<16 {
            colors[NSNumber(value: kColorMapAnsiBlack + i)] = color(100 + Int(i), 0, 50)
        }
        for i in Int32(16)..<256 {
            colors[NSNumber(value: kColorMap8bitBase + i)] = color(Int(i), 7, 7)
        }
        return colors
    }

    // The reply to the feature query that feed(_:_:) sends after its input.
    private static let sentinelReply = "\u{1b}_Gi=4242;OK\u{1b}\\"

    // Sends `string` and waits until it has been handled completely. A color change is applied
    // on the main thread in a side effect that pauses parsing until it is done, so the input is
    // followed by a feature query whose reply arrives only after every earlier side effect has
    // run. The wait pumps the run loop until the reply arrives, bounded so that a hang fails
    // instead of spinning forever; it does not depend on how long anything takes.
    private func feed(_ screen: VT100Screen, _ string: String, file: StaticString = #filePath, line: UInt = #line) {
        screen.inject(Data((string + "\u{1b}_Ga=q,i=4242,e=z\u{1b}\\").utf8))
        for _ in 0..<20000 {
            if let index = session.reports.firstIndex(of: Self.sentinelReply) {
                session.reports.remove(at: index)
                screen.performBlock(joinedThreads: { _, _, _ in })
                return
            }
            screen.performBlock(joinedThreads: { _, _, _ in })
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001))
        }
        XCTFail("the input was not handled", file: file, line: line)
    }

    private func inspect(_ screen: VT100Screen, _ block: (VT100ScreenMutableState) -> Void) {
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            block(mutableState)
        })
    }

    // Transmits and shows an f=8 image of the given indices, one row, without a reply.
    private func show8(_ id: Int, _ indices: [UInt8], extraKeys: String = "") -> String {
        return "\u{1b}_Ga=T,i=\(id),f=8,s=\(indices.count),v=1,q=2,C=1\(extraKeys);" + Data(indices).base64EncodedString() + "\u{1b}\\"
    }

    // The RGBA bytes of every pixel of `image`, row by row from the top left.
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

    // Does what PTYSession does before a frame is drawn: lets indexed images take on the colors
    // that changed since the last frame. Returns whether the whole view must be repainted.
    @discardableResult
    private func frame(_ screen: VT100Screen) -> Bool {
        var result = false
        inspect(screen) { mutableState in
            result = mutableState.applyPendingKittyIndexedColorChanges()
        }
        return result
    }

    // The draws of the shown screen, by image id, as the next frame shows them.
    private func draws(_ screen: VT100Screen) -> [UInt32: iTermKittyImageDraw] {
        var result = [UInt32: iTermKittyImageDraw]()
        inspect(screen) { mutableState in
            _ = mutableState.applyPendingKittyIndexedColorChanges()
            for draw in mutableState.kittyImageDraws {
                result[draw.imageID] = draw
            }
        }
        return result
    }

    private func pixels(_ screen: VT100Screen, _ id: UInt32) -> [[Int]]? {
        return Self.pixels(draws(screen)[id]?.image)
    }

    private func recolorCount(_ screen: VT100Screen) -> Int {
        var count = 0
        inspect(screen) { mutableState in
            count = mutableState.kittyImageController.indexedImageRecolorCount
        }
        return count
    }

    // MARK: - Escape sequences

    // OSC 4 after the image is shown recolors it, and the drawn bitmap gets a new texture
    // identifier so that the GPU renderer makes a new texture.
    func testOSC4AfterDisplayRecolors() {
        let screen = makeScreen()
        feed(screen, show8(1, [1, 200]))
        let before = draws(screen)[1]
        XCTAssertEqual(Self.pixels(before?.image), [[101, 0, 50, 255], [200, 7, 7, 255]])
        feed(screen, "\u{1b}]4;1;rgb:12/34/56\u{07}\u{1b}]4;200;rgb:ab/cd/ef\u{07}")
        let after = draws(screen)[1]
        XCTAssertEqual(Self.pixels(after?.image), [[0x12, 0x34, 0x56, 255], [0xab, 0xcd, 0xef, 255]])
        XCTAssertNotEqual(after?.textureIdentifier, before?.textureIdentifier)
        XCTAssertEqual(after?.imageUniqueID, before?.imageUniqueID)
    }

    // OSC 10 and 11 change the default foreground and background, which are indices 249 and 248
    // and also 255.
    func testOSC10And11RecolorTheDefaultColors() {
        let screen = makeScreen()
        feed(screen, show8(2, [248, 249, 255]))
        XCTAssertEqual(pixels(screen, 2), [[1, 2, 3, 255], [200, 201, 202, 255], [200, 201, 202, 255]])
        feed(screen, "\u{1b}]10;rgb:21/22/23\u{07}\u{1b}]11;rgb:31/32/33\u{07}")
        XCTAssertEqual(pixels(screen, 2), [[0x31, 0x32, 0x33, 255], [0x21, 0x22, 0x23, 255], [0x21, 0x22, 0x23, 255]])
    }

    // OSC 104 resets an entry that OSC 4 changed, and the image follows. Entries above 15 reset
    // to the standard 256-color palette, where entry 200 is (255, 0, 215).
    func testOSC104ResetRecolors() {
        let screen = makeScreen()
        feed(screen, "\u{1b}]4;200;rgb:ab/cd/ef\u{07}" + show8(3, [200]))
        XCTAssertEqual(pixels(screen, 3), [[0xab, 0xcd, 0xef, 255]])
        feed(screen, "\u{1b}]104;200\u{07}")
        XCTAssertEqual(pixels(screen, 3), [[255, 0, 215, 255]])
    }

    // MARK: - Profile and settings

    // A change of the profile's colors, as a settings edit, a profile switch or a switch between
    // light and dark appearance makes, recolors the image.
    func testProfileColorChangeRecolors() {
        let screen = makeScreen()
        feed(screen, show8(4, [249, 1]))
        XCTAssertEqual(pixels(screen, 4), [[200, 201, 202, 255], [101, 0, 50, 255]])
        var colors = Self.profileColors(foreground: Self.color(90, 91, 92))
        colors[NSNumber(value: kColorMapAnsiRed)] = Self.color(60, 61, 62)
        screen.setColorsFrom(colors, harmonize: false)
        XCTAssertEqual(pixels(screen, 4), [[90, 91, 92, 255], [60, 61, 62, 255]])
    }

    // With Smart Cursor Color on, the cursor color (252) is the default foreground and the cursor
    // text color (253) the default background; with Use Selected Text Color off, the selected
    // text color (251) is the default background. Changing the settings recolors the image.
    func testCursorAndSelectionSettingsRecolor() {
        let screen = makeScreen()
        feed(screen, show8(5, [250, 251, 252, 253]))
        XCTAssertEqual(pixels(screen, 5), [[4, 5, 6, 255], [7, 8, 9, 255], [10, 11, 12, 255], [13, 14, 15, 255]])
        let config = makeConfig { config in
            config.smartCursorColor = true
            config.selectedTextKeepsItsColor = true
        }
        inspect(screen) { mutableState in
            mutableState.setConfig(config)
        }
        XCTAssertEqual(session.redrawSoonRequests, 1, "a frame is asked for")
        XCTAssertTrue(frame(screen), "no color of the color map changed, so the whole view is repainted")
        XCTAssertEqual(pixels(screen, 5), [[4, 5, 6, 255], [1, 2, 3, 255], [200, 201, 202, 255], [1, 2, 3, 255]])
    }

    // MARK: - Loads before a frame

    // An image that loads after a color change and before the next frame does not keep the
    // image already shown from being recolored at that frame, whether the load is a
    // transmission or a query.
    func testLoadAfterOSC4StillRecolorsTheShownImage() {
        for load in ["a=t,i=31,f=8,s=1,v=1,q=2", "a=q,i=32,f=8,s=1,v=1,q=2"] {
            let screen = makeScreen()
            feed(screen, show8(30, [1]))
            XCTAssertEqual(pixels(screen, 30), [[101, 0, 50, 255]], load)
            feed(screen, "\u{1b}]4;1;rgb:12/34/56\u{07}\u{1b}_G\(load);" + Data([2]).base64EncodedString() + "\u{1b}\\")
            XCTAssertEqual(pixels(screen, 30), [[0x12, 0x34, 0x56, 255]], load)
        }
    }

    // Guards that each screen's store keeps its own palette state: a load into the alternate
    // screen's store after a color change does not keep the main screen's image from being
    // recolored when the main screen is shown again.
    func testLoadIntoTheOtherScreenAfterOSC4StillRecolors() {
        let screen = makeScreen()
        feed(screen, show8(33, [1]))
        _ = draws(screen)
        feed(screen, "\u{1b}[?1049h\u{1b}]4;1;rgb:12/34/56\u{07}" + show8(34, [1]))
        XCTAssertEqual(pixels(screen, 34), [[0x12, 0x34, 0x56, 255]])
        feed(screen, "\u{1b}[?1049l")
        XCTAssertEqual(pixels(screen, 33), [[0x12, 0x34, 0x56, 255]])
    }

    // MARK: - Work
    // MARK: - Work

    // A theme switch sets every color in one batch, and a burst of OSC 4 sequences is applied in
    // a side effect per sequence, each with a synchronization of its own. Either way each drawn
    // image is made again once, at the next frame.
    func testManyChangesInOneBatchRecolorOnce() {
        let screen = makeScreen()
        feed(screen, show8(6, [1, 2]) + show8(7, [3]))
        _ = draws(screen)
        var colors = Self.profileColors()
        for i in Int32(0)..<256 {
            colors[NSNumber(value: kColorMap8bitBase + i)] = Self.color(Int(i), 9, 9)
        }
        screen.setColorsFrom(colors, harmonize: false)
        XCTAssertEqual(pixels(screen, 6), [[1, 9, 9, 255], [2, 9, 9, 255]])
        XCTAssertEqual(pixels(screen, 7), [[3, 9, 9, 255]])
        XCTAssertEqual(recolorCount(screen), 2)

        let osc4 = (0..<50).map { "\u{1b}]4;\($0);rgb:\(String(format: "%02x", $0))/44/44\u{07}" }.joined()
        feed(screen, osc4)
        XCTAssertEqual(pixels(screen, 6), [[1, 0x44, 0x44, 255], [2, 0x44, 0x44, 255]])
        XCTAssertEqual(recolorCount(screen), 4)
    }

    // A program animating the palette sends a burst of changes again and again. The screen is
    // synchronized after every one of them, but no image is made again, and the palette is not
    // read, until a frame is drawn; then each image is made again once.
    func testPaletteAnimationDoesNoWorkUntilAFrame() {
        let screen = makeScreen()
        feed(screen, show8(15, [1, 2]))
        _ = draws(screen)
        var readsBefore = 0
        inspect(screen) { mutableState in
            readsBefore = mutableState.kittyImageController.indexedColorPaletteReadCount
        }
        for burst in 0..<30 {
            let osc4 = (0..<16).map { "\u{1b}]4;\($0);rgb:\(String(format: "%02x", burst))/\(String(format: "%02x", $0))/00\u{07}" }.joined()
            feed(screen, osc4)
            inspect(screen) { mutableState in
                _ = mutableState.kittyImageDraws
                XCTAssertEqual(mutableState.kittyImageController.indexedImageRecolorCount, 0, "burst \(burst)")
                XCTAssertEqual(mutableState.kittyImageController.indexedColorPaletteReadCount, readsBefore, "burst \(burst)")
            }
        }
        XCTAssertEqual(pixels(screen, 15), [[29, 1, 0, 255], [29, 2, 0, 255]])
        XCTAssertEqual(recolorCount(screen), 1)
    }

    // A color change asks the session for a frame once, until that frame is drawn, and only when
    // an indexed image is drawn.
    func testColorChangeAsksForAFrame() {
        let screen = makeScreen()
        feed(screen, show8(16, [1]))
        _ = draws(screen)
        session.redrawSoonRequests = 0
        feed(screen, "\u{1b}]4;1;rgb:12/34/56\u{07}\u{1b}]4;2;rgb:12/34/56\u{07}\u{1b}]10;rgb:21/22/23\u{07}")
        XCTAssertEqual(session.redrawSoonRequests, 1)
        XCTAssertTrue(frame(screen))
        feed(screen, "\u{1b}]4;1;rgb:65/43/21\u{07}")
        XCTAssertEqual(session.redrawSoonRequests, 2)

        let plain = makeScreen()
        feed(plain, "\u{1b}_Ga=T,i=17,f=32,s=1,v=1,q=2,C=1;" + Data([1, 2, 3, 255]).base64EncodedString() + "\u{1b}\\")
        _ = draws(plain)
        session.redrawSoonRequests = 0
        feed(plain, "\u{1b}]4;1;rgb:12/34/56\u{07}")
        XCTAssertEqual(session.redrawSoonRequests, 0)
    }

    // The renderers read the main thread's copy of the screen's state. After a color change and
    // the frame's synchronization, that copy holds the recolored image under a new texture
    // identifier.
    func testMainThreadCopyShowsTheNewColors() {
        let screen = makeScreen()
        feed(screen, show8(18, [1]))
        synchronizeForFrame(screen)
        let before = screen.kittyImageDraws()?.first { $0.imageID == 18 }
        XCTAssertEqual(Self.pixels(before?.image), [[101, 0, 50, 255]])
        feed(screen, "\u{1b}]4;1;rgb:12/34/56\u{07}")
        XCTAssertTrue(synchronizeForFrame(screen), "the frame recolors")
        let after = screen.kittyImageDraws()?.first { $0.imageID == 18 }
        XCTAssertEqual(Self.pixels(after?.image), [[0x12, 0x34, 0x56, 255]])
        XCTAssertNotEqual(after?.textureIdentifier, before?.textureIdentifier)
    }

    // What PTYSession does before a frame: synchronize the main thread's copy of the state,
    // applying the pending color changes once the configuration is applied.
    @discardableResult
    private func synchronizeForFrame(_ screen: VT100Screen) -> Bool {
        let config = makeConfig()
        var applied = false
        screen.performLightweightBlock(joinedThreads: { mutableState in
            _ = screen.synchronize(withConfig: config,
                                   expect: nil,
                                   checkTriggers: .none,
                                   resetOverflow: false,
                                   mutableState: mutableState,
                                   afterApplyingConfig: { mutableState in
                applied = mutableState.applyPendingKittyIndexedColorChanges()
            })
        })
        return applied
    }

    // A deleted image is not made again.
    func testDeletedImageIsNotRecolored() {
        let screen = makeScreen()
        feed(screen, show8(8, [1]) + show8(9, [1]))
        _ = draws(screen)
        feed(screen, "\u{1b}_Ga=d,d=I,i=9,q=2\u{1b}\\\u{1b}]4;1;rgb:12/34/56\u{07}")
        XCTAssertEqual(pixels(screen, 8), [[0x12, 0x34, 0x56, 255]])
        XCTAssertNil(draws(screen)[9])
        XCTAssertEqual(recolorCount(screen), 1)
    }

    // A session with no indexed image does no work when colors change: the draws are not built
    // again and the palette is never read.
    func testNoWorkWithoutIndexedImages() {
        let screen = makeScreen()
        feed(screen, "\u{1b}_Ga=T,i=10,f=32,s=1,v=1,q=2,C=1;" + Data([1, 2, 3, 255]).base64EncodedString() + "\u{1b}\\")
        _ = draws(screen)
        var builds = 0
        inspect(screen) { mutableState in
            builds = mutableState.kittyImageController.drawsBuildCount
        }
        feed(screen, "\u{1b}]4;1;rgb:12/34/56\u{07}\u{1b}]10;rgb:21/22/23\u{07}")
        _ = draws(screen)
        inspect(screen) { mutableState in
            XCTAssertEqual(mutableState.kittyImageController.drawsBuildCount, builds)
            XCTAssertEqual(mutableState.kittyImageController.indexedColorPaletteReadCount, 0)
        }
    }

    // MARK: - What stays the same

    // f=16 alpha is kept when the image is made again, and the image keeps its id, number and
    // placements: a later put and a delete by id work on it.
    func testRecoloringKeepsAlphaIdsAndPlacements() {
        let screen = makeScreen()
        let data = Data([1, 0, 1, 128, 249, 255]).base64EncodedString()
        feed(screen, "\u{1b}_Ga=T,i=11,p=4,f=16,s=3,v=1,q=2,C=1;\(data)\u{1b}\\")
        feed(screen, "\u{1b}_Ga=T,I=12,f=16,s=3,v=1,q=2,C=1;\(data)\u{1b}\\")
        feed(screen, "\u{1b}]4;1;rgb:12/34/56\u{07}\u{1b}]10;rgb:21/22/23\u{07}")
        XCTAssertEqual(pixels(screen, 11), [[0x12, 0x34, 0x56, 0], [0x12, 0x34, 0x56, 128], [0x21, 0x22, 0x23, 255]])
        session.reports = []
        feed(screen, "\u{1b}_Ga=p,i=11,p=5,C=1\u{1b}\\\u{1b}_Ga=p,I=12,C=1\u{1b}\\")
        XCTAssertEqual(session.reports.count, 2)
        XCTAssertTrue(session.reports.allSatisfy { $0.hasSuffix(";OK\u{1b}\\") }, "\(session.reports)")
        inspect(screen) { mutableState in
            XCTAssertTrue(mutableState.kittyImageController.hasPlacement(imageID: 11, placementID: 4))
            XCTAssertTrue(mutableState.kittyImageController.hasPlacement(imageID: 11, placementID: 5))
        }
        feed(screen, "\u{1b}_Ga=d,d=i,i=11,p=4,q=2\u{1b}\\")
        inspect(screen) { mutableState in
            XCTAssertFalse(mutableState.kittyImageController.hasPlacement(imageID: 11, placementID: 4))
            XCTAssertTrue(mutableState.kittyImageController.hasPlacement(imageID: 11, placementID: 5))
        }
    }

    // MARK: - Screens

    // The main screen's image recolors while the alternate screen is shown, both when it is
    // drawn in the scrollback above the alternate screen and when the main screen is shown again,
    // and an image on the alternate screen recolors too.
    func testImagesOnBothScreensAndInTheScrollbackRecolor() {
        let screen = makeScreen { config in
            config.saveToScrollbackInAlternateScreen = false
        }
        feed(screen, show8(13, [1]) + String(repeating: "\r\n", count: 12))
        feed(screen, "\u{1b}[?1049h" + show8(14, [1]))
        XCTAssertEqual(pixels(screen, 13), [[101, 0, 50, 255]], "drawn in the scrollback")
        XCTAssertEqual(pixels(screen, 14), [[101, 0, 50, 255]])
        feed(screen, "\u{1b}]4;1;rgb:12/34/56\u{07}")
        XCTAssertEqual(pixels(screen, 13), [[0x12, 0x34, 0x56, 255]])
        XCTAssertEqual(pixels(screen, 14), [[0x12, 0x34, 0x56, 255]])
        feed(screen, "\u{1b}]4;1;rgb:65/43/21\u{07}\u{1b}[?1049l")
        XCTAssertEqual(pixels(screen, 13), [[0x65, 0x43, 0x21, 255]])
    }
}
