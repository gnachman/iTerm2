//
//  ProfilesWindowPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Window page.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesWindowPageTests: XCTestCase {
    private let guid = "ProfilesWindowPageTests"

    private func makeModel(_ values: [String: Any] = [:]) -> ProfileModel {
        let model = ProfileModel(name: "ProfilesWindowPageTests")!
        var profile: [String: Any] = [KEY_GUID: guid, KEY_NAME: "Window"]
        profile.merge(values) { _, new in new }
        model.addBookmark(profile)
        model.setDefaultByGuid(guid)
        return model
    }

    private func show(_ model: ProfileModel, page: SettingsPage = ProfilesWindowPage()) -> SettingsPageViewController {
        XCTAssertEqual(page.define().validate(), [])
        let controller = SettingsPageViewController(page: page, profileModel: model)
        controller.select(profileGuid: guid)
        _ = controller.view
        return controller
    }

    private func profile(_ model: ProfileModel) throws -> [AnyHashable: Any] {
        try XCTUnwrap(model.bookmark(withGuid: guid))
    }

    private func set(_ value: Any, _ key: String, in model: ProfileModel, controller: SettingsPageViewController) throws {
        iTermProfilePreferences.setObject(value, forKey: key, inProfile: try profile(model), model: model)
        controller.form?.refresh(in: controller)
    }

    private func control<T>(_ controller: SettingsPageViewController, _ key: ProfileKey<T>) throws -> NSView {
        try XCTUnwrap(controller.form?.control(for: SettingReference(key)))
    }

    private func node(_ controller: SettingsPageViewController, _ id: String) throws -> NSView {
        try XCTUnwrap(controller.form?.control(forNodeIdentifier: id))
    }

    private func choose(tag: Int, in popup: NSPopUpButton) {
        popup.selectItem(withTag: tag)
        _ = popup.target?.perform(popup.action, with: popup)
    }

    private func style(_ controller: SettingsPageViewController) throws -> NSPopUpButton {
        try XCTUnwrap(try node(controller, "window.style") as? NSPopUpButton)
    }

    private func sizeControl(_ controller: SettingsPageViewController) throws -> ProfileWindowSizeControl {
        try XCTUnwrap(try node(controller, "window.size") as? ProfileWindowSizeControl)
    }

    private func popups(in view: NSView) -> [NSPopUpButton] {
        view.subviews.flatMap { subview -> [NSPopUpButton] in
            (subview as? NSPopUpButton).map { [$0] } ?? popups(in: subview)
        }
    }

    // MARK: - Style and size

    /// An edge style is stored as its cells variant until a size is a percentage.
    func testEdgeStyleFollowsUnits() throws {
        let model = makeModel()
        let controller = show(model)
        choose(tag: Int(iTermWindowType.WINDOW_TYPE_TOP_PERCENTAGE.rawValue), in: try style(controller))
        XCTAssertEqual(try profile(model)[KEY_WINDOW_TYPE] as? Int, Int(iTermWindowType.WINDOW_TYPE_TOP_CELLS.rawValue))
        XCTAssertEqual(try style(controller).selectedTag(), Int(iTermWindowType.WINDOW_TYPE_TOP_PERCENTAGE.rawValue),
                       "The cells variant shows as the style")

        let size = try sizeControl(controller)
        XCTAssertTrue(size.showsUnits)
        let widthUnits = try XCTUnwrap(popups(in: size).first)
        // Outside a window, the page refreshes for changes made by its controls' own actions;
        // the custom view's are stored like any other change.
        choose(tag: 1, in: widthUnits)
        controller.form?.refresh(in: controller)
        let stored = try profile(model)
        XCTAssertEqual(stored[KEY_WINDOW_TYPE] as? Int, Int(iTermWindowType.WINDOW_TYPE_TOP_PERCENTAGE.rawValue))
        // Choosing the style stored -1 (cells), so the style's default.
        XCTAssertEqual((stored[KEY_WIDTH_PERCENTAGE] as? NSNumber)?.doubleValue, 25)
        XCTAssertEqual((stored[KEY_HEIGHT_PERCENTAGE] as? NSNumber)?.doubleValue, -1)
        XCTAssertEqual(size.widthText, "25")

        choose(tag: 0, in: widthUnits)
        controller.form?.refresh(in: controller)
        XCTAssertEqual(try profile(model)[KEY_WINDOW_TYPE] as? Int, Int(iTermWindowType.WINDOW_TYPE_TOP_CELLS.rawValue))
        XCTAssertEqual(size.widthText, "80")
    }

    /// Choosing units while a size is being typed keeps both: what was typed, then the units.
    func testChangingUnitsWhileTyping() throws {
        let model = makeModel()
        let controller = show(model)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 700, height: 1200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
        }
        let size = try sizeControl(controller)
        let field = size.widthTextField
        XCTAssertTrue(window.makeFirstResponder(field))
        field.currentEditor()?.string = "90"
        size.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        choose(tag: 1, in: try XCTUnwrap(popups(in: size).first))
        let stored = try profile(model)
        XCTAssertEqual(stored[KEY_COLUMNS] as? Int, 90)
        // Never stored, so what the field showed, as the classic pane stores: the profile's
        // default.
        XCTAssertEqual((stored[KEY_WIDTH_PERCENTAGE] as? NSNumber)?.doubleValue, 100)
        XCTAssertEqual(try XCTUnwrap(popups(in: size).first).selectedTag(), 1)
    }

    /// Switching to a percentage after it was stored as -1 (cells) uses the style's default.
    func testPercentageAfterCellsUsesTheStylesDefault() throws {
        let model = makeModel([KEY_WIDTH_PERCENTAGE: -1, KEY_HEIGHT_PERCENTAGE: -1])
        let controller = show(model)
        choose(tag: Int(iTermWindowType.WINDOW_TYPE_TOP_PERCENTAGE.rawValue), in: try style(controller))
        choose(tag: 1, in: try XCTUnwrap(popups(in: try sizeControl(controller)).first))
        XCTAssertEqual((try profile(model)[KEY_WIDTH_PERCENTAGE] as? NSNumber)?.doubleValue, 25)
    }

    /// A width percentage that was never stored (its default is 100) means columns.
    func testUnstoredPercentageMeansCells() throws {
        let controller = show(makeModel([KEY_COLUMNS: 100, KEY_ROWS: 30]))
        let size = try sizeControl(controller)
        XCTAssertEqual(size.widthText, "100")
        XCTAssertEqual(size.heightText, "30")
    }

    /// A maximized window's size is the screen's: columns and rows, not editable.
    func testMaximizedSizeIsFixed() throws {
        let controller = show(makeModel([KEY_WINDOW_TYPE: Int(iTermWindowType.WINDOW_TYPE_MAXIMIZED.rawValue)]))
        let size = try sizeControl(controller)
        XCTAssertFalse(size.showsUnits)
        XCTAssertFalse(size.isEditable)
    }

    /// Typing a size stores it when it's in range, and ending editing clamps it.
    func testTypingASize() throws {
        let model = makeModel()
        let controller = show(model)
        let size = try sizeControl(controller)
        let field = size.widthTextField
        field.stringValue = "120"
        size.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(try profile(model)[KEY_COLUMNS] as? Int, 120)
        field.stringValue = "0"
        size.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(try profile(model)[KEY_COLUMNS] as? Int, 120, "Out of range isn't stored while typing")
        size.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        XCTAssertEqual(try profile(model)[KEY_COLUMNS] as? Int, 1)
        XCTAssertEqual(field.stringValue, "1")
    }

    /// Leaving a size field without typing in it leaves the setting alone, so a fractional
    /// percentage (from JSON or a dynamic profile) isn't cut to the whole number shown.
    func testLeavingASizeFieldUnchangedStoresNothing() throws {
        let model = makeModel([KEY_WINDOW_TYPE: Int(iTermWindowType.WINDOW_TYPE_TOP_PERCENTAGE.rawValue),
                               KEY_WIDTH_PERCENTAGE: 33.3])
        let controller = show(model)
        let size = try sizeControl(controller)
        let field = size.widthTextField
        XCTAssertEqual(field.stringValue, "33")
        size.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        XCTAssertEqual((try profile(model)[KEY_WIDTH_PERCENTAGE] as? NSNumber)?.doubleValue ?? 0, 33.3, accuracy: 0.0001)
    }

    func testStyleRules() {
        let context = FakeSettingsConditionContext()
        context.values[WindowSizeSettings.windowType] = Int(iTermWindowType.WINDOW_TYPE_RIGHT_CELLS.rawValue)
        XCTAssertEqual(WindowSizeSettings.shownStyle(in: context), Int(iTermWindowType.WINDOW_TYPE_RIGHT_PERCENTAGE.rawValue))
        context.values[WindowSizeSettings.windowType] = Int(iTermWindowType.WINDOW_TYPE_COMPACT.rawValue)
        XCTAssertEqual(WindowSizeSettings.shownStyle(in: context), Int(iTermWindowType.WINDOW_TYPE_NORMAL.rawValue),
                       "Unthemed")
        XCTAssertEqual(WindowSizeSettings.sizeKind(style: Int(iTermWindowType.WINDOW_TYPE_ACCESSORY.rawValue)),
                       .cells(editable: true))
        // A percentage that's stored as negative means cells.
        context.values[WindowSizeSettings.Dimension.width.percentage] = -1.0
        XCTAssertFalse(WindowSizeSettings.usesPercentage(.width, in: context))
        context.values[WindowSizeSettings.Dimension.width.percentage] = 40.0
        XCTAssertTrue(WindowSizeSettings.usesPercentage(.width, in: context))
    }

    /// Browser profiles are sized in points; terminal profiles in cells.
    func testBrowserSize() throws {
        let controller = show(makeModel([KEY_CUSTOM_COMMAND: "Browser"]))
        XCTAssertFalse(try control(controller, ProfileKey<Int>.widthInPoints).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try node(controller, "window.size").isHiddenOrHasHiddenAncestor)
    }

    /// Transparency and the background image are on a page only terminal profiles have.
    func testBackgroundIsForTerminals() throws {
        let context = FakeSettingsConditionContext()
        context.profileType = .browser
        let location = try XCTUnwrap(SettingsNavigation.tree.flatMap(\.pages).first { $0.page == ProfilesBackgroundPage.self })
        XCTAssertFalse(location.visibleCondition?.evaluate(in: context) ?? true)
        context.profileType = .terminal
        XCTAssertTrue(location.visibleCondition?.evaluate(in: context) ?? false)
    }

    /// Every display is offered, after the two choices that aren't one.
    func testScreens() throws {
        let controller = show(makeModel())
        let popup = try XCTUnwrap(try node(controller, "window.screen") as? NSPopUpButton)
        let tags = popup.itemArray.filter { !$0.isSeparatorItem }.map(\.tag)
        XCTAssertEqual(Array(tags.prefix(2)), [-1, -2])
        XCTAssertEqual(Array(tags.dropFirst(2)), Array(0..<NSScreen.screens.count))
    }

    /// A display that isn't connected shows as No Preference, and is kept until another is chosen.
    func testMissingScreenShowsNoPreference() throws {
        let model = makeModel([KEY_SCREEN: NSScreen.screens.count + 3])
        let controller = show(model)
        let popup = try XCTUnwrap(try node(controller, "window.screen") as? NSPopUpButton)
        XCTAssertEqual(popup.selectedTag(), -1)
        XCTAssertEqual(try profile(model)[KEY_SCREEN] as? Int, NSScreen.screens.count + 3)
        choose(tag: -2, in: popup)
        XCTAssertEqual(try profile(model)[KEY_SCREEN] as? Int, -2)
    }

    // MARK: - Transparency

    func testTransparencyRefinements() throws {
        let model = makeModel([KEY_BLUR: true, KEY_BLUR_RADIUS: 10.0])
        let controller = show(model, page: ProfilesBackgroundPage())
        let opaque = try XCTUnwrap(try control(controller, ProfileKey<Bool>.onlyTheDefaultBGColorUsesTransparency) as? NSButton)
        let blur = try XCTUnwrap(try control(controller, ProfileKey<Bool>.blur) as? NSButton)
        XCTAssertFalse(opaque.isEnabled)
        XCTAssertFalse(blur.isEnabled)
        try set(0.3, KEY_TRANSPARENCY, in: model, controller: controller)
        XCTAssertTrue(opaque.isEnabled)
        XCTAssertTrue(blur.isEnabled)
        let warning = try XCTUnwrap(controller.view.firstDescendant { ($0 as? NSTextField)?.stringValue.contains("Large radius") == true })
        XCTAssertTrue(warning.isHiddenOrHasHiddenAncestor)
        try set(40.0, KEY_BLUR_RADIUS, in: model, controller: controller)
        XCTAssertFalse(warning.isHiddenOrHasHiddenAncestor)
    }

    // MARK: - Background image

    private func makeImage() throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let rep = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let url = directory.appendingPathComponent("image.png")
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        return url.path
    }

    /// Choosing an image or a folder of images sets the source to match, and the preview shows it.
    func testUsingAnImageOrFolder() throws {
        let model = makeModel()
        let controller = show(model, page: ProfilesBackgroundPage())
        let useImage = try XCTUnwrap(try node(controller, "window.useBackgroundImage") as? NSButton)
        let preview = try XCTUnwrap(try node(controller, "window.backgroundImagePreview") as? BackgroundImagePreview)
        let scaling = try control(controller, ProfileKey<Int>.backgroundImageMode) as? NSPopUpButton
        let source = try XCTUnwrap(try control(controller, ProfileKey<Int>.backgroundImageSourceMode) as? NSControl)
        XCTAssertEqual(useImage.state, .off)
        XCTAssertNil(preview.image)
        XCTAssertFalse(scaling?.isEnabled ?? true)
        // What “Use background image” shows depends on it, so it's never disabled.
        XCTAssertTrue(source.isEnabled)
        // Source comes before the preview.
        let window = inWindow(controller)
        defer {
            window.close()
        }
        XCTAssertGreaterThan(frameInWindow(source).minY, frameInWindow(preview).maxY)

        let path = try makeImage()
        BackgroundImageSettings.use(path, in: controller)
        controller.form?.refresh(in: controller)
        XCTAssertEqual(try profile(model)[KEY_BACKGROUND_IMAGE_LOCATION] as? String, path)
        XCTAssertEqual(useImage.state, .on)
        XCTAssertNotNil(preview.image)
        XCTAssertTrue(scaling?.isEnabled ?? false)
        XCTAssertTrue(source.isEnabled)

        let folder = (path as NSString).deletingLastPathComponent
        BackgroundImageSettings.use(folder, in: controller)
        controller.form?.refresh(in: controller)
        let stored = try profile(model)
        XCTAssertEqual(stored[KEY_BACKGROUND_IMAGE_FOLDER_LOCATION] as? String, folder)
        XCTAssertEqual(stored[KEY_BACKGROUND_IMAGE_SOURCE_MODE] as? Int,
                       Int(iTermBackgroundImageSourceMode.folderRotation.rawValue))
        XCTAssertFalse(try control(controller, ProfileKey<String>.backgroundImageFolderLocation).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try control(controller, ProfileKey<String>.backgroundImageLocation).isHiddenOrHasHiddenAncestor)

        // Unchecking removes the folder, leaving the image for when the source is switched back.
        useImage.performClick(nil)
        XCTAssertNil(try profile(model)[KEY_BACKGROUND_IMAGE_FOLDER_LOCATION])
        XCTAssertEqual(try profile(model)[KEY_BACKGROUND_IMAGE_LOCATION] as? String, path)
        XCTAssertEqual(useImage.state, .off)
    }

    /// Choosing a folder with no images warns and removes the folder, as the warning says no
    /// image will be shown and as the classic window does.
    func testChoosingAnEmptyFolderRemovesTheFolder() throws {
        let model = makeModel()
        let controller = show(model, page: ProfilesBackgroundPage())
        let warnings = WarningRecorder()
        let saved = iTermWarning.warningHandler()
        iTermWarning.setWarningHandler(warnings)
        defer { iTermWarning.setWarningHandler(saved) }
        let folder = (try makeImage() as NSString).deletingLastPathComponent
        BackgroundImageSettings.use(folder, in: controller)
        XCTAssertEqual(try profile(model)[KEY_BACKGROUND_IMAGE_FOLDER_LOCATION] as? String, folder)

        let empty = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: empty)
        }
        BackgroundImageSettings.use(empty.path, in: controller)
        XCTAssertEqual(warnings.identifiers.last, "BackgroundFolderEmpty")
        XCTAssertNil(try profile(model)[KEY_BACKGROUND_IMAGE_FOLDER_LOCATION])
    }

    private final class WarningRecorder: NSObject, iTermWarningHandler {
        var identifiers = [String?]()

        func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
            identifiers.append(identifier)
            return .alertFirstButtonReturn
        }
    }

    // MARK: - Layout

    /// The background image preview fills the width, but doesn't get taller as the window widens.
    func testBackgroundPreviewKeepsItsHeight() throws {
        let controller = show(makeModel(), page: ProfilesBackgroundPage())
        let preview = try XCTUnwrap(try node(controller, "window.backgroundImagePreview") as? BackgroundImagePreview)
        let window = inWindow(controller)
        defer {
            window.close()
        }
        let narrow = frameInWindow(preview)
        window.setContentSize(NSSize(width: 1200, height: window.contentLayoutRect.height))
        window.layoutIfNeeded()
        let wide = frameInWindow(preview)
        XCTAssertGreaterThan(wide.width, narrow.width + 400)
        XCTAssertEqual(wide.height, narrow.height, accuracy: 0.5)
        XCTAssertEqual(wide.height, BackgroundImagePreview.height, accuracy: 0.5)
    }

    /// In Scale to Fill, the preview's image fills the well, as wide as the window makes it.
    func testScaleToFillPreviewFillsTheWell() throws {
        let model = makeModel()
        let controller = show(model, page: ProfilesBackgroundPage())
        let preview = try XCTUnwrap(try node(controller, "window.backgroundImagePreview") as? BackgroundImagePreview)
        let window = inWindow(controller)
        defer {
            window.close()
        }
        BackgroundImageSettings.use(try makeImage(), in: controller)
        controller.set(Int(iTermBackgroundImageMode.scaleAspectFill.rawValue),
                       for: SettingReference(ProfileKey<Int>.backgroundImageMode))
        controller.form?.refresh(in: controller)
        window.layoutIfNeeded()
        // Inside the bezel, which it mustn't cover.
        let narrow = BackgroundImagePreview.fillSize(of: preview.imageWell)
        XCTAssertLessThan(narrow.width, preview.imageWell.bounds.width)
        XCTAssertLessThan(narrow.height, preview.imageWell.bounds.height)
        XCTAssertGreaterThan(narrow.width, 192)
        XCTAssertEqual(preview.image?.size, narrow)

        window.setContentSize(NSSize(width: 1200, height: window.contentLayoutRect.height))
        window.layoutIfNeeded()
        let wide = BackgroundImagePreview.fillSize(of: preview.imageWell)
        XCTAssertGreaterThan(wide.width, narrow.width + 400)
        XCTAssertEqual(preview.image?.size, wide)
    }

    /// In Tile, the preview repeats the image across the well, as the terminal does, rather than
    /// showing one copy.
    func testTilePreviewRepeatsTheImageAcrossTheWell() throws {
        let model = makeModel()
        let controller = show(model, page: ProfilesBackgroundPage())
        let preview = try XCTUnwrap(try node(controller, "window.backgroundImagePreview") as? BackgroundImagePreview)
        let window = inWindow(controller)
        defer {
            window.close()
        }
        BackgroundImageSettings.use(try makeImage(), in: controller)
        controller.set(Int(iTermBackgroundImageMode.tile.rawValue),
                       for: SettingReference(ProfileKey<Int>.backgroundImageMode))
        controller.form?.refresh(in: controller)
        window.layoutIfNeeded()
        let narrow = BackgroundImagePreview.fillSize(of: preview.imageWell)
        XCTAssertEqual(preview.image?.size, narrow)
        XCTAssertEqual(preview.imageWell.imageScaling, .scaleNone)
        // The tiles are the image's own color all the way to the far corner.
        let image = try XCTUnwrap(preview.image)
        var rect = NSRect(origin: .zero, size: image.size)
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let corner = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide - 1, y: rep.pixelsHigh - 1)?.usingColorSpace(.sRGB))
        // Red, give or take converting color spaces, and not the empty well.
        XCTAssertGreaterThan(corner.redComponent, 0.8)
        XCTAssertGreaterThan(corner.redComponent - corner.greenComponent, 0.5)
        XCTAssertEqual(corner.alphaComponent, 1, accuracy: 0.05)

        // Resizing tiles again without loading the image again: preparing a large one to tile
        // (scaling it down) is slow, and a live resize lays out at every step.
        let wrapper = try XCTUnwrap(preview.tilingWrapper)
        window.setContentSize(NSSize(width: 1200, height: window.contentLayoutRect.height))
        window.layoutIfNeeded()
        XCTAssertEqual(preview.image?.size, BackgroundImagePreview.fillSize(of: preview.imageWell))
        XCTAssertTrue(preview.tilingWrapper === wrapper)
    }

    /// A tile is the image's size in pixels on the screen, as the terminal draws it, so on a 2x
    /// screen it's half the image's size in pixels when given in points.
    func testTileIsTheImagesPixelSizeOnTheScreen() throws {
        let image = try XCTUnwrap(NSImage(contentsOfFile: try makeImage()))
        let pixels = try XCTUnwrap(image.representations.first)
        XCTAssertEqual(pixels.pixelsWide, 4)
        let wrapper = iTermImageWrapper(image: image)
        XCTAssertEqual(BackgroundImagePreview.tile(of: wrapper, backingScaleFactor: 2).size, NSSize(width: 2, height: 2))
        XCTAssertEqual(BackgroundImagePreview.tile(of: wrapper, backingScaleFactor: 1).size, NSSize(width: 4, height: 4))
    }

    /// In Scale to Fit, the preview enlarges a small image to fit the well, as the terminal does.
    func testScaleToFitPreviewEnlargesASmallImage() throws {
        let model = makeModel()
        let controller = show(model, page: ProfilesBackgroundPage())
        let preview = try XCTUnwrap(try node(controller, "window.backgroundImagePreview") as? BackgroundImagePreview)
        let window = inWindow(controller)
        defer {
            window.close()
        }
        BackgroundImageSettings.use(try makeImage(), in: controller)
        controller.set(Int(iTermBackgroundImageMode.scaleAspectFit.rawValue),
                       for: SettingReference(ProfileKey<Int>.backgroundImageMode))
        controller.form?.refresh(in: controller)
        window.layoutIfNeeded()
        XCTAssertEqual(preview.imageWell.imageScaling, .scaleProportionallyUpOrDown)
        // Only Tile prepares the image for tiling, which is slow for a large one.
        XCTAssertNil(preview.tilingWrapper)
    }

    private func inWindow(_ controller: SettingsPageViewController) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 700, height: 1600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        return window
    }

    private func frameInWindow(_ view: NSView) -> NSRect {
        view.convert(view.bounds, to: nil)
    }

    /// The pop-ups at the ends of the New Windows rows, the size's units among them, are the same
    /// width, so they line up.
    func testPopupsLineUp() throws {
        let controller = show(makeModel())
        let window = inWindow(controller)
        defer {
            window.close()
        }
        let popups = [try style(controller),
                      try XCTUnwrap(try node(controller, "window.screen") as? NSPopUpButton),
                      try XCTUnwrap(try control(controller, ProfileKey<Int>.space) as? NSPopUpButton)]
            + self.popups(in: try sizeControl(controller))
        let frames = popups.map(frameInWindow)
        for frame in frames.dropFirst() {
            XCTAssertEqual(frame.minX, frames[0].minX, accuracy: 0.5)
            XCTAssertEqual(frame.width, frames[0].width, accuracy: 0.5)
        }
    }

    /// A tall row's title is beside its first line, not centered in the row.
    func testSizeTitleIsBesideTheFirstLine() throws {
        let controller = show(makeModel())
        let window = inWindow(controller)
        defer {
            window.close()
        }
        let title = try XCTUnwrap(controller.view.firstDescendant { ($0 as? NSTextField)?.stringValue == "Size" })
        let width = frameInWindow(try sizeControl(controller).widthTextField)
        XCTAssertEqual(frameInWindow(title).midY, width.midY, accuracy: 1.5)
        // And the row is only as tall as its control, not grown to center the title too.
        let size = try sizeControl(controller)
        XCTAssertLessThanOrEqual(try row(of: size).frame.height, size.frame.height + 16)
    }

    private func row(of view: NSView) throws -> NSView {
        var candidate: NSView? = view
        while let current = candidate, !(current is SettingsFormRowView) {
            candidate = current.superview
        }
        return try XCTUnwrap(candidate)
    }

    /// End labels add little to a slider's row.
    func testLabeledSliderRowIsCompact() throws {
        let controller = show(makeModel(), page: ProfilesBackgroundPage())
        let window = inWindow(controller)
        defer {
            window.close()
        }
        let slider = try control(controller, ProfileKey<Double>.transparency)
        XCTAssertLessThanOrEqual(try row(of: slider).frame.height, 42)
        // The title stays centered on the slider.
        let title = try XCTUnwrap(try row(of: slider).firstDescendant { ($0 as? NSTextField)?.stringValue == "Transparency" })
        XCTAssertEqual(frameInWindow(title).midY, frameInWindow(slider).midY, accuracy: 1)
    }

    /// A title field is enabled only while its checkbox is on.
    func testTitleFieldsFollowTheirCheckboxes() throws {
        let model = makeModel()
        let controller = show(model)
        let field = try XCTUnwrap(try control(controller, ProfileKey<String>.customWindowTitle) as? NSTextField)
        XCTAssertFalse(field.isEnabled)
        try set(true, KEY_USE_CUSTOM_WINDOW_TITLE, in: model, controller: controller)
        XCTAssertTrue(field.isEnabled)
    }

    /// The note about View › Use Transparency belongs to the slider: no divider between them.
    func testTransparencyNoteHasNoDivider() throws {
        let model = makeModel([KEY_TRANSPARENCY: 0.5])
        let controller = show(model, page: ProfilesBackgroundPage())
        let note = try XCTUnwrap(controller.view.firstDescendant {
            ($0 as? NSTextField)?.stringValue.hasPrefix("View › Use Transparency") == true
        })
        let noteRow = try row(of: note)
        let rows = try XCTUnwrap(noteRow.superview as? NSStackView)
        let index = try XCTUnwrap(rows.arrangedSubviews.firstIndex(of: noteRow))
        let separator = try XCTUnwrap(rows.arrangedSubviews[index - 1] as? NSBox)
        XCTAssertTrue(separator.isHidden)
        // Other rows keep theirs.
        let checkboxRow = try row(of: try control(controller, ProfileKey<Bool>.onlyTheDefaultBGColorUsesTransparency))
        let checkboxIndex = try XCTUnwrap(rows.arrangedSubviews.firstIndex(of: checkboxRow))
        XCTAssertFalse(try XCTUnwrap(rows.arrangedSubviews[checkboxIndex - 1] as? NSBox).isHidden)
    }

    /// Sliders say what their ends mean.
    func testSliderLabels() throws {
        let controller = show(makeModel(), page: ProfilesBackgroundPage())
        for text in ["Opaque", "Transparent", "Small Radius", "Large Radius", "Background Color", "Image"] {
            XCTAssertNotNil(controller.view.firstDescendant { ($0 as? NSTextField)?.stringValue == text }, text)
        }
    }

    /// A title field a checkbox turns on starts at the indent of a dependent control.
    func testDependentFieldIsIndented() throws {
        let controller = show(makeModel())
        let window = inWindow(controller)
        defer {
            window.close()
        }
        let checkbox = frameInWindow(try control(controller, ProfileKey<Bool>.useCustomWindowTitle))
        let field = frameInWindow(try control(controller, ProfileKey<String>.customWindowTitle))
        XCTAssertGreaterThan(field.minX, checkbox.minX + 10)
        XCTAssertLessThan(field.minX, checkbox.minX + 40, "Indented, not after a missing title")
    }

    // MARK: - Edit Session

    /// A session's own profile doesn't open windows or tabs, so their settings are left out.
    func testEditSessionLeavesOutNewWindowsAndTabs() throws {
        let context = FakeSettingsConditionContext()
        context.isEditingCurrentSession = true
        let form = SettingsFormRenderer(context: context).render(ProfilesWindowPage().define())
        form.refresh(in: context)
        XCTAssertTrue(try XCTUnwrap(form.control(forNodeIdentifier: "window.style")).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try XCTUnwrap(form.control(for: SettingReference(ProfileKey<Bool>.useCustomTabTitle))).isHiddenOrHasHiddenAncestor)
        let background = SettingsFormRenderer(context: context).render(ProfilesBackgroundPage().define())
        background.refresh(in: context)
        XCTAssertFalse(try XCTUnwrap(background.control(for: SettingReference(ProfileKey<Double>.transparency))).isHiddenOrHasHiddenAncestor)
    }
}

private extension NSView {
    func firstDescendant(where predicate: (NSView) -> Bool) -> NSView? {
        for subview in subviews {
            if predicate(subview) {
                return subview
            }
            if let found = subview.firstDescendant(where: predicate) {
                return found
            }
        }
        return nil
    }
}
