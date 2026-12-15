//
//  iTermImageWellTests.swift
//  ModernTests
//
//  Dropping an image file or a folder on an image well tells its delegate the path.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermImageWellTests: XCTestCase {
    /// A drop of what a pasteboard holds.
    private final class FakeDrop: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        init(_ pasteboard: NSPasteboard) { draggingPasteboard = pasteboard }
        var draggingDestinationWindow: NSWindow? { nil }
        var draggingSourceOperationMask: NSDragOperation { .copy }
        var draggingLocation: NSPoint { .zero }
        var draggedImageLocation: NSPoint { .zero }
        var draggedImage: NSImage? { nil }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [],
                                    for view: NSView?,
                                    classes classArray: [AnyClass],
                                    searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func resetSpringLoading() {}
    }

    private final class Spy: NSObject, iTermImageWellDelegate {
        var dropped = [String]()
        /// What the delegate shows for a drop, as the Settings windows show the image fitted.
        var shows: NSImage?
        func imageWellDidClick(_ imageWell: iTermImageWell) {}
        func imageWellDidPerformDropOperation(_ imageWell: iTermImageWell, filename: String) {
            dropped.append(filename)
            if let shows {
                imageWell.image = shows
            }
        }
    }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Drops a file as AppKit does: performs the drop, then concludes it.
    private func drop(_ url: URL, on well: iTermImageWell) -> Bool {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("iTermImageWellTests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        let drop = FakeDrop(pasteboard)
        guard well.performDragOperation(drop) else {
            return false
        }
        well.concludeDragOperation(drop)
        return true
    }

    private func makeImage() throws -> URL {
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        image.unlockFocus()
        let data = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?
            .representation(using: .png, properties: [:]))
        let url = directory.appendingPathComponent("image.png")
        try data.write(to: url)
        return url
    }

    func testDroppingAnImageTellsTheDelegate() throws {
        let well = iTermImageWell()
        well.isEditable = true
        let spy = Spy()
        well.delegate = spy
        let url = try makeImage()
        XCTAssertTrue(drop(url, on: well))
        XCTAssertEqual(spy.dropped, [url.path])
    }

    /// The picture is what the delegate shows for the drop, not the dropped image as it is.
    func testTheDelegateDecidesWhatADropShows() throws {
        let well = iTermImageWell()
        well.isEditable = true
        let spy = Spy()
        let shown = NSImage(size: NSSize(width: 1, height: 1))
        spy.shows = shown
        well.delegate = spy
        XCTAssertTrue(drop(try makeImage(), on: well))
        XCTAssertTrue(well.image === shown)
    }

    func testDroppingAFolderTellsTheDelegate() {
        let well = iTermImageWell()
        well.isEditable = true
        well.acceptsFolders = true
        let spy = Spy()
        well.delegate = spy
        XCTAssertTrue(drop(directory, on: well))
        XCTAssertEqual(spy.dropped, [directory.path])
    }

    /// A drop of image data with no file (nothing the delegate could store) is refused, so the
    /// picture doesn't change unstored.
    func testRefusesADropWithOnlyImageData() throws {
        let well = iTermImageWell()
        well.isEditable = true
        let spy = Spy()
        well.delegate = spy
        let data = try XCTUnwrap(NSImage(contentsOf: try makeImage())?.tiffRepresentation)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("iTermImageWellTests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .tiff)
        let drop = FakeDrop(pasteboard)
        XCTAssertEqual(well.draggingEntered(drop), [])
        XCTAssertFalse(well.prepareForDragOperation(drop))
        XCTAssertNil(well.image)
        XCTAssertEqual(spy.dropped, [])
    }

    /// Delete, cut and paste don't change the picture, which shows what's stored.
    func testEditingDoesNotChangeThePicture() throws {
        let well = iTermImageWell()
        well.isEditable = true
        let image = try XCTUnwrap(NSImage(contentsOf: try makeImage()))
        well.image = image
        for action in ["delete:", "cut:", "paste:"] {
            let selector = NSSelectorFromString(action)
            well.perform(selector, with: nil)
            XCTAssertTrue(well.image === image, action)
            let item = NSMenuItem(title: action, action: selector, keyEquivalent: "")
            XCTAssertFalse(well.validateMenuItem(item), action)
        }
    }

    /// The new Settings window's custom icon well takes drops, as its help says.
    func testProfileIconChooserTakesDrops() {
        let chooser = ProfileIconChooser(context: FakeSettingsConditionContext())
        XCTAssertTrue(chooser.imageWell.isEditable)
        XCTAssertTrue(chooser.imageWell.registeredDraggedTypes.contains(.fileURL))
    }

    /// The new Settings window's background image preview takes drops, as the classic window's
    /// does, though it's made in code (never awoken from a nib).
    func testBackgroundImagePreviewTakesDrops() {
        let preview = BackgroundImagePreview(context: FakeSettingsConditionContext())
        XCTAssertTrue(preview.imageWell.isEditable)
        XCTAssertTrue(preview.imageWell.registeredDraggedTypes.contains(.fileURL))
    }
}
