//
//  KittyIndexedColorSessionTests.swift
//  ModernTests
//
//  Before each frame PTYSession's textViewWillRefresh lets kitty images in the indexed color
//  formats take on the colors that changed since the last frame, inside the synchronization
//  that copies the screen's state for the renderers. These tests drive a real PTYSession (with
//  no window or text view) through that method and read the main thread's copy of the draws,
//  which is what both renderers draw.
//

import XCTest
@testable import iTerm2SharedARC

final class KittyIndexedColorSessionTests: XCTestCase {
    private var sessions = [PTYSession]()

    // A session whose profile was changed on its own is divorced, which adds a profile to the
    // sessions' profile model; it is removed here. Each session is made inactive and ended, and
    // released, so that its display timer, which holds it only weakly, stops.
    override func tearDown() {
        for session in sessions {
            if session.isDivorced, let guid = session.profile?[KEY_GUID] as? String {
                ProfileModel.sessionsInstance().removeProfile(withGuid: guid)
            }
            session.active = false
            session.terminate()
        }
        sessions.removeAll()
        super.tearDown()
    }

    private func makeSession() -> PTYSession {
        let session = PTYSession(synthetic: false)!
        session.profile = ProfileModel.sharedInstance().defaultBookmark()
        sessions.append(session)
        let config = VT100MutableScreenConfiguration()
        config.cellSize = NSSize(width: 10, height: 20)
        config.backingScaleFactor = 1
        config.maxScrollbackLines = 100
        config.unicodeVersion = 9
        config.isDirty = true
        session.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.setConfig(config)
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
        })
        return session
    }

    // Sends `string` to the session's screen and waits, pumping the run loop, until `done` holds
    // in the mutable state. The wait is bounded by a number of iterations, not by time, so that
    // a hang fails instead of spinning forever.
    private func feed(_ session: PTYSession,
                      _ string: String,
                      file: StaticString = #filePath,
                      line: UInt = #line,
                      until done: (VT100ScreenMutableState) -> Bool) {
        session.screen.inject(Data(string.utf8))
        for _ in 0..<20000 {
            var finished = false
            session.screen.performBlock(joinedThreads: { _, mutableState, _ in
                finished = done(mutableState)
            })
            if finished {
                return
            }
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001))
        }
        XCTFail("the input was not handled", file: file, line: line)
    }

    // Shows an f=8 image of the given indices, one row, and waits until it is placed.
    private func show8(_ session: PTYSession, _ id: UInt32, _ indices: [UInt8]) {
        let apc = "\u{1b}_Ga=T,i=\(id),f=8,s=\(indices.count),v=1,q=2,C=1;" + Data(indices).base64EncodedString() + "\u{1b}\\"
        feed(session, apc) { mutableState in
            mutableState.kittyImageController.hasPlacement(imageID: id, placementID: 0)
        }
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

    // The main thread's copy of the draw of image `id`.
    private func mainThreadDraw(_ session: PTYSession, _ id: UInt32) -> iTermKittyImageDraw? {
        return session.screen.kittyImageDraws()?.first { $0.imageID == id }
    }

    // After a color changes, the next refresh shows the image in the new color, under a new
    // texture identifier, in the copy the renderers read.
    func testRefreshShowsTheNewColorsInTheMainThreadCopy() {
        let session = makeSession()
        show8(session, 40, [200])
        _ = session.textViewWillRefresh()
        let before = mainThreadDraw(session, 40)
        XCTAssertNotNil(Self.pixels(before?.image))
        XCTAssertNotEqual(Self.pixels(before?.image), [[0x12, 0x34, 0x56, 255]])
        // A session with no window does not run the side effect that applies OSC 4, so the
        // color is set as that side effect sets it.
        let components: [CGFloat] = [0x12 / 255.0, 0x34 / 255.0, 0x56 / 255.0, 1]
        session.screen.setColor(NSColor(colorSpace: NSColorSpace.it_default(), components: components, count: 4),
                                forKey: kColorMap8bitBase + 200)
        _ = session.textViewWillRefresh()
        let after = mainThreadDraw(session, 40)
        XCTAssertEqual(Self.pixels(after?.image), [[0x12, 0x34, 0x56, 255]])
        XCTAssertNotEqual(after?.textureIdentifier, before?.textureIdentifier)
    }

    // A change that reaches the screen in the refresh's own synchronization shows in that same
    // refresh. A switch between light and dark appearance is noticed there: with separate light
    // and dark colors, Smart Cursor Color is off in light mode and on in dark mode here, so after
    // the switch index 252, the cursor color, becomes the default foreground, index 249.
    func testAppearanceSwitchShowsOnTheFirstRefresh() {
        let savedAppearance = NSApp.appearance
        defer {
            NSApp.appearance = savedAppearance
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        let session = makeSession()
        let red = ITAddressBookMgr.encode(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)) as Any
        var values: [String: Any] = [KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true,
                                     KEY_SMART_CURSOR_COLOR + COLORS_LIGHT_MODE_SUFFIX: false,
                                     KEY_SMART_CURSOR_COLOR + COLORS_DARK_MODE_SUFFIX: true]
        for suffix in ["", COLORS_LIGHT_MODE_SUFFIX, COLORS_DARK_MODE_SUFFIX] {
            values[KEY_CURSOR_COLOR + suffix] = red
        }
        session.setSessionSpecificProfileValues(values)
        _ = session.textViewWillRefresh()
        show8(session, 41, [249, 252])
        _ = session.textViewWillRefresh()
        let before = Self.pixels(mainThreadDraw(session, 41)?.image)
        XCTAssertEqual(before?.count, 2)
        XCTAssertNotEqual(before?.last, before?.first, "the cursor color differs from the foreground")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        _ = session.textViewWillRefresh()
        let after = Self.pixels(mainThreadDraw(session, 41)?.image)
        XCTAssertEqual(after?.count, 2)
        XCTAssertEqual(after?.last, after?.first, "the cursor color is now the foreground")
    }
}
