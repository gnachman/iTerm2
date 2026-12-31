//
//  SharedBackgroundImageGPUTests.swift
//  ModernTests
//
//  With Settings > Appearance > Panes > “Separate background images per pane” off, a window shows
//  one background image across all of its panes, drawn by an image view in the window's root view.
//  The GPU renderer draws each pane over it. If the GPU renderer also drew the shared image, a
//  transparent window showed it twice, and because the two sized it against different rectangles
//  the copies didn't line up (issue 13316). These tests build the GPU renderer's real per-frame
//  state for sessions in a real window.
//

import XCTest
@testable import iTerm2SharedARC

final class SharedBackgroundImageGPUTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture?
    private var savedPerPaneBackgroundImage = false
    private var imageDirectory: URL?

    override func setUp() {
        super.setUp()
        savedPerPaneBackgroundImage = iTermPreferences.bool(forKey: kPreferenceKeyPerPaneBackgroundImage)
        iTermPreferences.setBool(false, forKey: kPreferenceKeyPerPaneBackgroundImage)
    }

    override func tearDown() {
        fixture?.close()
        fixture = nil
        iTermPreferences.setBool(savedPerPaneBackgroundImage, forKey: kPreferenceKeyPerPaneBackgroundImage)
        if let imageDirectory {
            try? FileManager.default.removeItem(at: imageDirectory)
        }
        super.tearDown()
    }

    // MARK: - Setup

    /// Writes a 500x500 PNG that is transparent except for a square in the middle, like the
    /// reporter's image.
    private func writeImage() throws -> String {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SharedBackgroundImageGPUTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        imageDirectory = directory
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                 pixelsWide: 500,
                                                 pixelsHigh: 500,
                                                 bitsPerSample: 8,
                                                 samplesPerPixel: 4,
                                                 hasAlpha: true,
                                                 isPlanar: false,
                                                 colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0,
                                                 bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.clear.set()
        NSRect(x: 0, y: 0, width: 500, height: 500).fill()
        NSColor.systemOrange.set()
        NSRect(x: 150, y: 150, width: 200, height: 200).fill()
        NSGraphicsContext.restoreGraphicsState()
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let url = directory.appendingPathComponent("background.png")
        try data.write(to: url)
        return url.path
    }

    private func profile(transparency: Double, blend: Double) throws -> [AnyHashable: Any] {
        var profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
        profile[KEY_BACKGROUND_IMAGE_LOCATION] = try writeImage()
        profile[KEY_BACKGROUND_IMAGE_MODE] = iTermBackgroundImageMode.scaleAspectFit.rawValue
        profile[KEY_TRANSPARENCY] = transparency
        profile[KEY_BLEND] = blend
        return profile
    }

    /// Opens a window whose sessions use `profile` and brings its root view's image view up to
    /// date.
    private func openWindow(profile: [AnyHashable: Any]) throws -> TerminalWindowTestFixture {
        let fixture = TerminalWindowTestFixture(profile: profile)
        self.fixture = fixture
        let ptyWindow = try XCTUnwrap(fixture.window as? (NSWindow & PTYWindow))
        fixture.terminal.update(forTransparency: ptyWindow)
        return fixture
    }

    /// The window-wide image view that draws the shared image. iTermImageView.h isn't in the
    /// bridging header, so Swift doesn't see iTermRootTerminalView.backgroundImage; use KVC.
    private func windowImageView(of terminal: PseudoTerminal) throws -> NSView {
        return try XCTUnwrap(terminal.contentView.value(forKey: "backgroundImage") as? NSView,
                             "test setup: the window's root view has an image view")
    }

    private func assertWindowShowsSharedImage(_ terminal: PseudoTerminal,
                                              file: StaticString = #filePath,
                                              line: UInt = #line) throws {
        let view = try windowImageView(of: terminal)
        XCTAssertNotNil(view.value(forKey: "image"),
                        "test setup: the window was given the shared image", file: file, line: line)
        XCTAssertFalse(view.isHidden,
                       "test setup: the window's image view shows the shared image", file: file, line: line)
    }

    /// The GPU renderer's per-frame state for the next frame of `session`.
    private func gpuFrame(_ session: PTYSession) throws -> iTermMetalPerFrameStateTestHelper {
        let textView = try XCTUnwrap(session.textview)
        let screen = try XCTUnwrap(session.screen)
        return iTermMetalPerFrameStateTestHelper(textView: textView, screen: screen, glueDelegate: session)
    }

    /// The alpha a default background color drawn over a background image needs, as
    /// iTermAlphaValueForTopView computes it: (1 - t) / (1 / (1 - blend)), with t = 1 - alpha.
    private func alphaOverImage(transparencyAlpha: CGFloat, blend: CGFloat) -> Float {
        return Float(transparencyAlpha * (1 - blend))
    }

    // MARK: - Tests

    /// A tiled pane's GPU renderer doesn't draw the shared image, which the window already shows,
    /// and its background lets the right amount of that image through, as the legacy renderer's
    /// background color view does.
    func testTiledPaneLeavesSharedImageToWindow() throws {
        let blend = 0.5
        let fixture = try openWindow(profile: try profile(transparency: 0.13, blend: blend))
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        XCTAssertNotNil(session.backgroundImage, "test setup: the session loaded its background image")
        try assertWindowShowsSharedImage(fixture.terminal)
        let transparencyAlpha = try XCTUnwrap(session.textview).transparencyAlpha
        XCTAssertLessThan(transparencyAlpha, 1, "test setup: the session is transparent")

        let frame = try gpuFrame(session)
        XCTAssertFalse(frame.drawsBackgroundImage,
                       "The GPU renderer draws the shared image the window already shows")
        XCTAssertEqual(frame.processedDefaultBackgroundColor.w,
                       alphaOverImage(transparencyAlpha: transparencyAlpha, blend: blend),
                       accuracy: 0.001,
                       "The default background must blend over the window's image")
    }

    /// In an opaque window the default background must still let the shared image through.
    /// Without the blend it would be opaque and hide the image completely.
    func testOpaqueTiledPaneLetsSharedImageThrough() throws {
        let blend = 0.5
        let fixture = try openWindow(profile: try profile(transparency: 0, blend: blend))
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        try assertWindowShowsSharedImage(fixture.terminal)
        XCTAssertEqual(try XCTUnwrap(session.textview).transparencyAlpha, 1,
                       "test setup: the session is opaque")

        let frame = try gpuFrame(session)
        XCTAssertFalse(frame.drawsBackgroundImage)
        XCTAssertEqual(frame.processedDefaultBackgroundColor.w,
                       alphaOverImage(transparencyAlpha: 1, blend: blend),
                       accuracy: 0.001,
                       "An opaque default background would hide the window's image")
    }

    /// An opaque floating pane covers the window's image and the panes beneath it, so its GPU
    /// renderer draws its own slice of the shared image. Without it the float's background would
    /// let the panes beneath show through.
    func testOpaqueFloatDrawsSharedImage() throws {
        let fixture = try openWindow(profile: try profile(transparency: 0, blend: 0.5))
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let float = fixture.addFloat(frame: NSRect(x: 20, y: 20, width: 300, height: 200))
        let pane = try XCTUnwrap(tab.floatingPane(for: float))
        XCTAssertFalse(pane.hasBlurUnderlay, "test setup: an opaque float has no blur underlay")
        try assertWindowShowsSharedImage(fixture.terminal)

        XCTAssertTrue(try gpuFrame(float).drawsBackgroundImage,
                      "An opaque float must draw the shared image to hide what is beneath it")
    }

    /// An opaque float's slice of the shared image must line up with the window's copy around it.
    /// The GPU renderer measures the float's position as a fraction of the window's content view,
    /// and fits, fills or tiles the image into its container rect, so that rect must be the frame
    /// the window's image view draws the image in. It used to be the tab's container less the
    /// window's insets (here, 22 points at the top), which scaled and shifted the float's slice.
    func testOpaqueFloatSliceLinesUpWithWindowImage() throws {
        let fixture = try openWindow(profile: try profile(transparency: 0, blend: 0.5))
        let float = fixture.addFloat(frame: NSRect(x: 20, y: 20, width: 300, height: 200))
        try assertWindowShowsSharedImage(fixture.terminal)
        let imageView = try windowImageView(of: fixture.terminal)
        let contentView = try XCTUnwrap(fixture.window.contentView)

        var imageFrame = imageView.convert(imageView.bounds, to: contentView)
        if !contentView.isFlipped {
            imageFrame.origin.y = contentView.bounds.height - imageFrame.maxY
        }
        let frame = try gpuFrame(float)
        XCTAssertTrue(frame.drawsBackgroundImage, "test setup: the float draws the shared image")
        XCTAssertEqual(frame.backgroundImageContainerRect, imageFrame,
                       "The GPU renderer places the image in a different rect than the window does")
    }

    /// A translucent float has a blur underlay, which already shows a blurred copy of the shared
    /// image, so its GPU renderer draws no image of its own.
    func testTranslucentFloatDrawsNoImage() throws {
        let fixture = try openWindow(profile: try profile(transparency: 0.13, blend: 0.5))
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let float = fixture.addFloat(frame: NSRect(x: 20, y: 20, width: 300, height: 200))
        let pane = try XCTUnwrap(tab.floatingPane(for: float))
        XCTAssertTrue(pane.hasBlurUnderlay, "test setup: a translucent float has a blur underlay")

        XCTAssertFalse(try gpuFrame(float).drawsBackgroundImage,
                       "A sharp copy of the image would hide the float's blur underlay")
    }
}
