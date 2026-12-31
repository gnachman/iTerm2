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
        var clicks = 0
        /// What the delegate shows for a drop, as the Settings windows show the image fitted.
        var shows: NSImage?
        func imageWellDidClick(_ imageWell: iTermImageWell) {
            clicks += 1
        }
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
        return drop([url], on: well)
    }

    /// Drops several files at once, in the order given.
    private func drop(_ urls: [URL], on well: iTermImageWell) -> Bool {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("iTermImageWellTests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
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

    // MARK: - Characterization of the well itself

    /// The subview of exactly the given class, so that any subviews NSImageView adds itself are
    /// not mistaken for the well's own.
    private func subview<T: NSView>(of well: iTermImageWell, _ type: T.Type) -> T? {
        return well.subviews.first { Swift.type(of: $0) == type } as? T
    }

    private func pasteboardHolding(_ urls: [URL]) -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("iTermImageWellTests.\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
        return pasteboard
    }

    /// The overlay's text as the app localizes it, falling back to the English text the well
    /// gives when the app's strings have no entry for the key.
    private static let noImageText = Bundle.main.localizedString(forKey: "ImageWell.NoImageSelected",
                                                                 value: "No Image Selected\u{2009}\u{2014}\u{2009}Click to set",
                                                                 table: nil)
    private static let clickToChangeText = Bundle.main.localizedString(forKey: "ImageWell.ClickToChange",
                                                                       value: "Click to change",
                                                                       table: nil)

    /// Waking from a nib adds file URLs to the dragged types already registered, styles the
    /// well's layer, and adds the overlay label over a blurred background.
    func testAwakeFromNibRegistersForFileDropsAndStylesTheWell() throws {
        let well = iTermImageWell(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        let earlier = NSPasteboard.PasteboardType("com.iterm2.image-well-test")
        well.registerForDraggedTypes([earlier])
        well.awakeFromNib()
        XCTAssertTrue(well.registeredDraggedTypes.contains(.fileURL))
        XCTAssertTrue(well.registeredDraggedTypes.contains(earlier))
        XCTAssertTrue(well.wantsLayer)
        let layer = try XCTUnwrap(well.layer)
        XCTAssertEqual(layer.borderWidth, 2)
        XCTAssertEqual(layer.cornerRadius, 6)
        XCTAssertEqual(layer.borderColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) },
                       NSColor.white.usingColorSpace(.sRGB))

        let effect = try XCTUnwrap(subview(of: well, NSVisualEffectView.self))
        XCTAssertEqual(effect.material, .hudWindow)
        XCTAssertEqual(effect.blendingMode, .withinWindow)
        XCTAssertEqual(effect.layer?.cornerRadius, 4)

        let label = try XCTUnwrap(subview(of: well, NSTextField.self))
        let effectIndex = try XCTUnwrap(well.subviews.firstIndex(of: effect))
        let labelIndex = try XCTUnwrap(well.subviews.firstIndex(of: label))
        XCTAssertLessThan(effectIndex, labelIndex, "The label is above its background")
        XCTAssertEqual(label.alignment, .center)
        XCTAssertEqual(label.font?.pointSize, NSFont.systemFontSize)
        XCTAssertFalse(label.drawsBackground)
        XCTAssertFalse(label.isBordered)
        XCTAssertFalse(label.isEditable)
        XCTAssertFalse(label.isSelectable)
        XCTAssertEqual(label.stringValue, Self.noImageText)
    }

    /// Layout centers the label in the well and puts its background four points around it.
    func testLayoutCentersTheLabelInItsBackground() throws {
        let well = iTermImageWell(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        well.awakeFromNib()
        well.layout()
        let label = try XCTUnwrap(subview(of: well, NSTextField.self))
        let effect = try XCTUnwrap(subview(of: well, NSVisualEffectView.self))
        let size = label.fittingSize
        XCTAssertEqual(label.frame, NSRect(x: (300 - size.width) / 2,
                                           y: (100 - size.height) / 2,
                                           width: size.width,
                                           height: size.height))
        XCTAssertEqual(effect.frame, label.frame.insetBy(dx: -4, dy: -4))
        XCTAssertFalse(label.isHidden)
        XCTAssertFalse(effect.isHidden)
    }

    /// A well narrower than 250 points hides the label and its background.
    func testLayoutHidesTheLabelInANarrowWell() throws {
        let well = iTermImageWell(frame: NSRect(x: 0, y: 0, width: 249, height: 100))
        well.awakeFromNib()
        well.layout()
        let label = try XCTUnwrap(subview(of: well, NSTextField.self))
        let effect = try XCTUnwrap(subview(of: well, NSVisualEffectView.self))
        XCTAssertTrue(label.isHidden)
        XCTAssertTrue(effect.isHidden)

        well.setFrameSize(NSSize(width: 250, height: 100))
        well.layout()
        XCTAssertFalse(label.isHidden)
        XCTAssertFalse(effect.isHidden)
    }

    /// The overlay invites a click to set an image while there is none, and to change it once
    /// there is one.
    func testSettingAnImageChangesTheOverlayText() throws {
        let well = iTermImageWell(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        well.awakeFromNib()
        let label = try XCTUnwrap(subview(of: well, NSTextField.self))
        let none = Self.noImageText
        let change = Self.clickToChangeText
        XCTAssertNotEqual(none, change)
        XCTAssertEqual(label.stringValue, none)

        let image = NSImage(size: NSSize(width: 1, height: 1))
        well.image = image
        XCTAssertTrue(well.image === image)
        XCTAssertEqual(label.stringValue, change)
        XCTAssertTrue(well.needsLayout)

        well.image = nil
        XCTAssertNil(well.image)
        XCTAssertEqual(label.stringValue, none)
    }

    /// A folder is accepted, and the drop is prepared for, when the well accepts folders.
    func testAFolderIsAcceptedWhenTheWellAcceptsFolders() {
        let well = iTermImageWell()
        well.isEditable = true
        well.acceptsFolders = true
        let pasteboard = pasteboardHolding([directory])
        defer { pasteboard.releaseGlobally() }
        let drop = FakeDrop(pasteboard)
        XCTAssertEqual(well.draggingEntered(drop), .copy)
        XCTAssertTrue(well.prepareForDragOperation(drop))
    }

    /// Of several dropped files, the first folder is the one reported, not the first file.
    func testTheFolderAmongDroppedFilesIsTheOneReported() throws {
        let well = iTermImageWell()
        well.isEditable = true
        well.acceptsFolders = true
        let spy = Spy()
        well.delegate = spy
        let image = try makeImage()
        let first = directory.appendingPathComponent("first", isDirectory: true)
        let second = directory.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        XCTAssertTrue(drop([image, first, second], on: well))
        XCTAssertEqual(spy.dropped, [first.path])
    }

    /// The well enables a menu item whose action it responds to, other than delete, cut and
    /// paste, and disables one it does not respond to or that has no action.
    func testValidateMenuItemEnablesWhatTheWellRespondsTo() {
        let well = iTermImageWell()
        let mouseDown = NSMenuItem(title: "", action: #selector(NSResponder.mouseDown(with:)), keyEquivalent: "")
        XCTAssertTrue(well.validateMenuItem(mouseDown))
        let unknown = NSMenuItem(title: "", action: NSSelectorFromString("iTermImageWellTestsNoSuchAction:"), keyEquivalent: "")
        XCTAssertFalse(well.validateMenuItem(unknown))
        let none = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        XCTAssertFalse(well.validateMenuItem(none))
    }

    private func mouseUp(clickCount: Int) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp,
                                                location: .zero,
                                                modifierFlags: [],
                                                timestamp: 0,
                                                windowNumber: 0,
                                                context: nil,
                                                eventNumber: 0,
                                                clickCount: clickCount,
                                                pressure: 0))
    }

    /// A single click tells the delegate; the second click of a double click does not.
    func testASingleClickTellsTheDelegate() throws {
        let well = iTermImageWell()
        let spy = Spy()
        well.delegate = spy
        well.mouseUp(with: try mouseUp(clickCount: 1))
        XCTAssertEqual(spy.clicks, 1)
        well.mouseUp(with: try mouseUp(clickCount: 2))
        XCTAssertEqual(spy.clicks, 1)
        well.mouseUp(with: try mouseUp(clickCount: 0))
        XCTAssertEqual(spy.clicks, 1)
    }

    /// The well always clips its subviews to its bounds, whatever it is told.
    func testTheWellAlwaysClipsToBounds() {
        let well = iTermImageWell()
        XCTAssertTrue(well.clipsToBounds)
        well.clipsToBounds = false
        XCTAssertTrue(well.clipsToBounds)
    }

    /// The classic Settings window's nib makes both wells of this class, wakes them (so they
    /// take file drops and have their overlay), and connects each one's delegate to its pane.
    func testTheClassicSettingsWindowLoadsBothWells() {
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            guard let panes = SettingsPanes.panes(of: panel) else {
                XCTFail("The Settings window has no content")
                return
            }
            func pane(_ name: String) -> iTermPreferencesBaseViewController? {
                return panes.settings.first { String(describing: type(of: $0)) == name }
            }
            let expected = [("ProfilesGeneralPreferencesViewController", "imageWell", false),
                            ("ProfilesWindowPreferencesViewController", "backgroundImagePreview", true)]
            for (paneName, outletName, acceptsFolders) in expected {
                guard let owner = pane(paneName) else {
                    XCTFail("No \(paneName)")
                    continue
                }
                guard let well = SettingsPanes.outlet(named: outletName, of: owner) as? iTermImageWell else {
                    XCTFail("\(paneName).\(outletName) is not an iTermImageWell")
                    continue
                }
                XCTAssertEqual(NSStringFromClass(type(of: well)), "iTermImageWell")
                XCTAssertTrue(well.delegate === owner, outletName)
                XCTAssertEqual(well.acceptsFolders, acceptsFolders, outletName)
                XCTAssertTrue(well.registeredDraggedTypes.contains(.fileURL), outletName)
                XCTAssertNotNil(subview(of: well, NSTextField.self), outletName)
                XCTAssertNotNil(subview(of: well, NSVisualEffectView.self), outletName)
            }
        }
    }
}
