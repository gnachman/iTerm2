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
        func imageWellDidClick(_ imageWell: iTermImageWell) {}
        func imageWellDidPerformDropOperation(_ imageWell: iTermImageWell, filename: String) {
            dropped.append(filename)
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

    private func drop(_ url: URL, on well: iTermImageWell) -> Bool {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("iTermImageWellTests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        return well.performDragOperation(FakeDrop(pasteboard))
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

    /// The new Settings window's background image preview takes drops, as the classic window's
    /// does, though it's made in code (never awoken from a nib).
    func testBackgroundImagePreviewTakesDrops() {
        let preview = BackgroundImagePreview(context: FakeSettingsConditionContext())
        XCTAssertTrue(preview.imageWell.isEditable)
        XCTAssertTrue(preview.imageWell.registeredDraggedTypes.contains(.fileURL))
    }
}
