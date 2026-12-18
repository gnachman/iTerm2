//
//  ProfilesWindowViews.swift
//  iTerm2
//
//  The parts of Settings › Profiles › Window that aren't plain controls: a new window's style and
//  size, the background image, and the rich tab content editor.
//

import AppKit
import UniformTypeIdentifiers

// MARK: - Window style and size

/// A new window's style and size. Edge styles are stored as a cells or percentage variant,
/// depending on the size's units; a width or height is a percentage of the screen only when a
/// non-negative percentage is stored.
enum WindowSizeSettings {
    enum Dimension {
        case width
        case height

        var percentage: SettingReference {
            switch self {
            case .width: SettingReference(ProfileKey<Double>.widthPercentage)
            case .height: SettingReference(ProfileKey<Double>.heightPercentage)
            }
        }

        var cells: SettingReference {
            switch self {
            case .width: SettingReference(ProfileKey<Int>.columns)
            case .height: SettingReference(ProfileKey<Int>.rows)
            }
        }

        /// The percentage chosen when switching to percentage units with none stored.
        var defaultPercentage: Int {
            switch self {
            case .width: 25
            case .height: 50
            }
        }
    }

    static let windowType = SettingReference(ProfileKey<Int>.windowType)

    static let edited: [SettingReference] = [
        windowType,
        Dimension.width.percentage, Dimension.height.percentage,
        Dimension.width.cells, Dimension.height.cells,
    ]

    /// How a style's size is set.
    enum SizeKind: Equatable {
        /// Width and height, each in cells or as a percentage of the screen.
        case adjustable
        /// Columns and rows only, editable or not (a maximized window's size is the screen's).
        case cells(editable: Bool)
    }

    /// The style as the popup shows it: unthemed, with an edge's cells variant shown as its
    /// percentage one.
    static func shownStyle(in context: SettingsConditionContext) -> Int {
        let stored = SettingsValueConversion.convert(context.value(of: windowType), to: Int.self) ?? 0
        let unthemed = iTermUnthemedWindowType(iTermWindowType(rawValue: Int32(stored)) ?? .WINDOW_TYPE_NORMAL)
        switch unthemed {
        case .WINDOW_TYPE_BOTTOM_CELLS: return Int(iTermWindowType.WINDOW_TYPE_BOTTOM_PERCENTAGE.rawValue)
        case .WINDOW_TYPE_TOP_CELLS: return Int(iTermWindowType.WINDOW_TYPE_TOP_PERCENTAGE.rawValue)
        case .WINDOW_TYPE_LEFT_CELLS: return Int(iTermWindowType.WINDOW_TYPE_LEFT_PERCENTAGE.rawValue)
        case .WINDOW_TYPE_RIGHT_CELLS: return Int(iTermWindowType.WINDOW_TYPE_RIGHT_PERCENTAGE.rawValue)
        default: return Int(unthemed.rawValue)
        }
    }

    static func sizeKind(style: Int) -> SizeKind {
        switch iTermWindowType(rawValue: Int32(style)) {
        case .WINDOW_TYPE_ACCESSORY:
            return .cells(editable: true)
        case .WINDOW_TYPE_MAXIMIZED, .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN, .WINDOW_TYPE_LION_FULL_SCREEN:
            return .cells(editable: false)
        default:
            return .adjustable
        }
    }

    static func usesPercentage(_ dimension: Dimension, in context: SettingsConditionContext) -> Bool {
        guard let stored = SettingsValueConversion.convert(context.storedValue(of: dimension.percentage),
                                                           to: Double.self) else {
            return false
        }
        return stored >= 0
    }

    /// Stores a style (as the popup shows it) and the units of its size.
    static func store(style: Int, widthAsPercentage: Bool, heightAsPercentage: Bool,
                      in context: SettingsNodeContext) {
        DLog("Store window style \(style), width as percentage: \(widthAsPercentage), height as percentage: \(heightAsPercentage)")
        let percentage = widthAsPercentage || heightAsPercentage
        let type: iTermWindowType
        switch iTermWindowType(rawValue: Int32(style)) {
        case .WINDOW_TYPE_TOP_PERCENTAGE:
            type = percentage ? .WINDOW_TYPE_TOP_PERCENTAGE : .WINDOW_TYPE_TOP_CELLS
        case .WINDOW_TYPE_BOTTOM_PERCENTAGE:
            type = percentage ? .WINDOW_TYPE_BOTTOM_PERCENTAGE : .WINDOW_TYPE_BOTTOM_CELLS
        case .WINDOW_TYPE_LEFT_PERCENTAGE:
            type = percentage ? .WINDOW_TYPE_LEFT_PERCENTAGE : .WINDOW_TYPE_LEFT_CELLS
        case .WINDOW_TYPE_RIGHT_PERCENTAGE:
            type = percentage ? .WINDOW_TYPE_RIGHT_PERCENTAGE : .WINDOW_TYPE_RIGHT_CELLS
        case .some(let other):
            type = other
        case .none:
            it_fatalError("Unknown window style \(style)")
        }
        // All at once, as the classic pane does, so the profile is never half changed.
        var values: [SettingReference: Any?] = [windowType: Int(type.rawValue)]
        if sizeKind(style: style) == .adjustable {
            for (dimension, asPercentage) in [(Dimension.width, widthAsPercentage), (.height, heightAsPercentage)] {
                if asPercentage {
                    // What the field shows, as the classic pane stores: the profile's default
                    // (100) when it's unset. The style's own default is only for -1, which means
                    // cells.
                    let current = SettingsValueConversion.convert(context.value(of: dimension.percentage),
                                                                  to: Double.self) ?? -1
                    values[dimension.percentage] = current >= 0 ? current : Double(dimension.defaultPercentage)
                } else {
                    values[dimension.percentage] = -1.0
                }
            }
        }
        context.setProfileSettings(values)
    }
}

/// A new terminal window's width and height: in cells or as a percentage of the screen, each
/// with its units, or columns and rows only for styles that can't be a percentage.
final class ProfileWindowSizeControl: NSView, SettingsFormCustomView, SettingsFormWidthMatchingView, SettingsFormFirstLineView,
                                      NSTextFieldDelegate {
    private weak var context: SettingsNodeContext?
    private let widthField = NSTextField()
    private let heightField = NSTextField()
    private let widthUnits = NSPopUpButton(frame: .zero, pullsDown: false)
    private let heightUnits = NSPopUpButton(frame: .zero, pullsDown: false)

    private enum Units: Int {
        case cells = 0
        case percentage = 1
    }

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for field in [widthField, heightField] {
            field.delegate = self
            field.alignment = .right
            field.widthAnchor.constraint(equalToConstant: 56).isActive = true
        }
        widthField.setAccessibilityLabel(String(localized: "Settings.Profiles.Window.WidthField",
                                                defaultValue: "Width",
                                                comment: "VoiceOver name of a new window's width field"))
        heightField.setAccessibilityLabel(String(localized: "Settings.Profiles.Window.HeightField",
                                                 defaultValue: "Height",
                                                 comment: "VoiceOver name of a new window's height field"))
        widthUnits.addItems(withTitles: [
            String(localized: "Settings.Profiles.Window.UnitColumns", defaultValue: "Columns",
                   comment: "Window size unit: the width in character columns"),
            String(localized: "Settings.Profiles.Window.UnitPercentOfScreenWidth", defaultValue: "% of screen width",
                   comment: "Window size unit: the width as a percentage of the screen's"),
        ])
        heightUnits.addItems(withTitles: [
            String(localized: "Settings.Profiles.Window.UnitRows", defaultValue: "Rows",
                   comment: "Window size unit: the height in character rows"),
            String(localized: "Settings.Profiles.Window.UnitPercentOfScreenHeight", defaultValue: "% of screen height",
                   comment: "Window size unit: the height as a percentage of the screen's"),
        ])
        for (popup, units) in [(widthUnits, [Units.cells, .percentage]), (heightUnits, [Units.cells, .percentage])] {
            for (item, unit) in zip(popup.itemArray, units) {
                item.tag = unit.rawValue
            }
            popup.target = self
            popup.action = #selector(unitsDidChange(_:))
        }
        // Width over height, each a number and its units, at the trailing edge like the row's
        // other controls. Side by side they'd need more room than a row has.
        let lines = [(widthField, widthUnits), (heightField, heightUnits)].map { field, units in
            let line = NSStackView(views: [field, units])
            line.orientation = .horizontal
            line.spacing = 6
            return line
        }
        firstLine = lines[0]
        let stack = NSStackView(views: lines)
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            // The same width whichever units are chosen, so the fields line up.
            widthUnits.widthAnchor.constraint(equalTo: heightUnits.widthAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// The width's line, for the row's title.
    private var firstLine: NSView?
    var firstLineView: NSView { firstLine ?? self }

    /// The units line up with the pop-ups in the rows around it.
    var widthMatchedControls: [NSView] { [widthUnits, heightUnits] }

    /// Test hooks.
    var widthTextField: NSTextField { widthField }
    var widthText: String { widthField.stringValue }
    var heightText: String { heightField.stringValue }
    /// Whether the units can be chosen (not for styles sized only in cells).
    var showsUnits: Bool { widthUnits.isEnabled }
    var isEditable: Bool { widthField.isEditable }

    private var style: Int {
        context.map { WindowSizeSettings.shownStyle(in: $0) } ?? 0
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        let kind = WindowSizeSettings.sizeKind(style: WindowSizeSettings.shownStyle(in: context))
        let adjustable = kind == .adjustable
        let editable = enabled && kind != .cells(editable: false)
        for field in [widthField, heightField] {
            field.isEditable = editable
            field.isEnabled = editable
        }
        // A style sized only in cells shows Columns and Rows, fixed.
        widthUnits.isEnabled = enabled && adjustable
        heightUnits.isEnabled = enabled && adjustable
        for (dimension, field, popup) in [(WindowSizeSettings.Dimension.width, widthField, widthUnits),
                                          (.height, heightField, heightUnits)] {
            let asPercentage = adjustable && WindowSizeSettings.usesPercentage(dimension, in: context)
            popup.selectItem(withTag: (asPercentage ? Units.percentage : .cells).rawValue)
            // Leave what's being typed alone.
            guard field.currentEditor() == nil else {
                continue
            }
            field.stringValue = String(storedValue(dimension, asPercentage: asPercentage, in: context))
        }
    }

    private func storedValue(_ dimension: WindowSizeSettings.Dimension, asPercentage: Bool,
                             in context: SettingsNodeContext) -> Int {
        let setting = asPercentage ? dimension.percentage : dimension.cells
        return Int(SettingsValueConversion.convert(context.value(of: setting), to: Double.self) ?? 0)
    }

    private func dimension(of field: NSTextField) -> WindowSizeSettings.Dimension {
        field === widthField ? .width : .height
    }

    private func asPercentage(_ dimension: WindowSizeSettings.Dimension) -> Bool {
        guard let context, WindowSizeSettings.sizeKind(style: style) == .adjustable else {
            return false
        }
        return WindowSizeSettings.usesPercentage(dimension, in: context)
    }

    private func range(asPercentage: Bool) -> ClosedRange<Int> {
        asPercentage ? 1...100 : 1...iTermMaxInitialSessionSize
    }

    /// Stores what's typed if it's a number in range.
    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let context else {
            return
        }
        let dimension = dimension(of: field)
        let percentage = asPercentage(dimension)
        guard let value = Int(field.stringValue.trimmingCharacters(in: .whitespaces)),
              range(asPercentage: percentage).contains(value) else {
            return
        }
        if percentage {
            context.set(Double(value), for: dimension.percentage)
        } else {
            context.set(value, for: dimension.cells)
        }
    }

    /// Shows the stored value, which is what was typed if it was valid.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let context else {
            return
        }
        let dimension = dimension(of: field)
        let percentage = asPercentage(dimension)
        let shown = String(storedValue(dimension, asPercentage: percentage, in: context))
        let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        // Unchanged (or already stored as typed): storing what's shown would cut a fractional
        // percentage to a whole one.
        if text != shown, let typed = Int(text) {
            // Out of range is clamped, as other number fields do.
            let clamped = typed.clamped(to: range(asPercentage: percentage))
            if percentage {
                context.set(Double(clamped), for: dimension.percentage)
            } else {
                context.set(clamped, for: dimension.cells)
            }
        }
        field.stringValue = String(storedValue(dimension, asPercentage: percentage, in: context))
    }

    @objc private func unitsDidChange(_ sender: NSPopUpButton) {
        guard let context else {
            return
        }
        // Read before ending editing: storing what was typed refreshes the popups from the
        // stored units, which would undo this choice.
        let widthAsPercentage = widthUnits.selectedTag() == Units.percentage.rawValue
        let heightAsPercentage = heightUnits.selectedTag() == Units.percentage.rawValue
        window?.makeFirstResponder(nil)
        WindowSizeSettings.store(style: style,
                                 widthAsPercentage: widthAsPercentage,
                                 heightAsPercentage: heightAsPercentage,
                                 in: context)
    }
}

// MARK: - Background image

/// The background image's settings: one image, or a folder of images shown in turn.
enum BackgroundImageSettings {
    static let sourceMode = SettingReference(ProfileKey<Int>.backgroundImageSourceMode)
    static let imagePath = SettingReference(ProfileKey<String>.backgroundImageLocation)
    static let folderPath = SettingReference(ProfileKey<String>.backgroundImageFolderLocation)
    static let mode = SettingReference(ProfileKey<Int>.backgroundImageMode)

    static let edited: [SettingReference] = [sourceMode, imagePath, folderPath]

    static func usesFolder(in context: SettingsConditionContext) -> Bool {
        SettingsValueConversion.convert(context.value(of: sourceMode), to: Int.self) ==
            Int(iTermBackgroundImageSourceMode.folderRotation.rawValue)
    }

    /// Whether an image or a folder has been chosen, whichever the source is. (With a folder
    /// source and no folder, the image chosen before is still there to switch back to.)
    static func hasImageOrFolder(in context: SettingsConditionContext) -> Bool {
        [imagePath, folderPath].contains { (context.value(of: $0) as? String)?.isEmpty == false }
    }

    /// The image's or folder's path, for the source chosen.
    static func path(in context: SettingsConditionContext) -> String? {
        context.value(of: usesFolder(in: context) ? folderPath : imagePath) as? String
    }

    /// The image to show: the image, or the folder's first.
    static func imageFile(in context: SettingsConditionContext) -> String? {
        guard let path = path(in: context), !path.isEmpty else {
            return nil
        }
        if usesFolder(in: context) {
            return iTermBackgroundImageRotationManager.firstImagePath(inFolder: path)
        }
        return path
    }

    static func remove(in context: SettingsNodeContext) {
        DLog("Remove the background image")
        context.set(nil, for: usesFolder(in: context) ? folderPath : imagePath)
    }

    /// Asks for an image or a folder of images.
    static func choose(in context: SettingsNodeContext) {
        guard let window = context.window else {
            DLog("No window to choose a background image in")
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.message = String(localized: "Settings.Profiles.Window.ChooseBackgroundImage",
                               defaultValue: "Choose an image for the background, or a folder to rotate through its images.",
                               comment: "Message in the panel for choosing a background image or folder")
        // Folders too, or Open stays disabled with one selected.
        panel.allowedContentTypes = NSImage.imageTypes.compactMap { UTType($0) } + [.folder]
        panel.beginSheetModal(for: window) { [weak context] response in
            guard response == .OK, let context, let path = panel.urls.first?.path else {
                return
            }
            use(path, in: context)
        }
    }

    /// Uses a chosen or dropped image or folder, switching the source to match.
    static func use(_ path: String, in context: SettingsNodeContext) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            DLog("\(path) doesn't exist")
            return
        }
        if isDirectory.boolValue {
            guard checkFolder(path, window: context.window) else {
                return
            }
            if iTermBackgroundImageRotationManager.firstImagePath(inFolder: path) == nil {
                warn(heading: String(localized: "Settings.Profiles.Window.EmptyFolderHeading",
                                     defaultValue: "Empty Folder",
                                     comment: "Heading of the warning that a background image folder has no images"),
                     message: String(localized: "Settings.Profiles.Window.EmptyFolder",
                                     defaultValue: "The folder “\(path.lastPathComponent)” contains no images, so no background image will be shown.",
                                     comment: "Warning that a chosen background image folder has no images. The argument is the folder's name."),
                     identifier: "BackgroundFolderEmpty",
                     window: context.window)
                // As the warning says, and as the classic window does: no folder, so no image.
                context.set(nil, for: folderPath)
                return
            }
            context.setProfileSettings([folderPath: path,
                                        sourceMode: Int(iTermBackgroundImageSourceMode.folderRotation.rawValue)])
        } else {
            _ = checkImage(path, window: context.window)
            context.setProfileSettings([imagePath: path,
                                        sourceMode: Int(iTermBackgroundImageSourceMode.singleImage.rawValue)])
        }
    }

    private static func warn(heading: String, message: String, identifier: String, window: NSWindow?) {
        iTermWarning.show(withTitle: message,
                          actions: [iTermLocalizedOK()],
                          accessory: nil,
                          identifier: identifier,
                          silenceable: .kiTermWarningTypePersistent,
                          heading: heading,
                          window: window)
    }

    private static var imageProblemHeading: String {
        String(localized: "Settings.Profiles.Window.ImageProblemHeading",
               defaultValue: "Problem Loading Image",
               comment: "Heading of a warning that a background image can't be loaded")
    }

    /// Whether the image can be loaded; says why not if it can't.
    private static func checkImage(_ path: String, window: NSWindow?) -> Bool {
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            warn(heading: imageProblemHeading, message: error.localizedDescription,
                 identifier: "BackgroundImageUnreadable", window: window)
            return false
        }
        if data.isEmpty {
            warn(heading: imageProblemHeading,
                 message: String(localized: "Settings.Profiles.Window.ImageEmpty",
                                 defaultValue: "The image “\(path.lastPathComponent)” could not be loaded because the file is empty.",
                                 comment: "Warning that a background image file is empty. The argument is the file's name."),
                 identifier: "BackgroundImageUnreadable", window: window)
            return false
        }
        if NSImage(data: data) == nil {
            warn(heading: imageProblemHeading,
                 message: String(localized: "Settings.Profiles.Window.ImageCorrupt",
                                 defaultValue: "The image “\(path.lastPathComponent)” could not be loaded because it is corrupt or not a supported format.",
                                 comment: "Warning that a background image is corrupt or in an unsupported format. The argument is the file's name."),
                 identifier: "BackgroundImageUnreadable", window: window)
            return false
        }
        return true
    }

    /// Whether the folder can be read; says why not if it can't.
    private static func checkFolder(_ path: String, window: NSWindow?) -> Bool {
        let heading = String(localized: "Settings.Profiles.Window.FolderProblemHeading",
                             defaultValue: "Problem Loading Folder",
                             comment: "Heading of a warning that a background image folder can't be used")
        do {
            _ = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path, isDirectory: true),
                                                            includingPropertiesForKeys: nil,
                                                            options: .skipsHiddenFiles)
        } catch {
            warn(heading: heading,
                 message: String(localized: "Settings.Profiles.Window.FolderUnreadable",
                                 defaultValue: "The folder “\(path.lastPathComponent)” could not be read.",
                                 comment: "Warning that a chosen background image folder can't be read. The argument is the folder's name."),
                 identifier: "BackgroundFolderUnreadable", window: window)
            return false
        }
        return true
    }
}

/// The background image, as it fits a window: click to choose another, or drop an image or
/// folder on it.
final class BackgroundImagePreview: NSView, SettingsFormCustomView, SettingsFormStretchingView, iTermImageWellDelegate {
    private let well = iTermImageWell()
    /// Says what to do while there's no image. Clicks go through it to the well.
    private let hint = PassThroughLabel(wrappingLabelWithString: String(localized: "Settings.Profiles.Window.PreviewToolTip",
                                                                         defaultValue: "Click to choose an image or folder, or drop one here.",
                                                                         comment: "Tooltip of the background image preview"))
    private weak var context: SettingsNodeContext?
    /// What the image was last loaded for (the image's or folder's path), and how it was fitted.
    private var loaded: (path: String?, folder: Bool, mode: Int)?
    /// The image as loaded, before it's fitted to the well.
    private var loadedImage: NSImage?
    /// The loaded image prepared for tiling, made the first time Tile needs it. It's kept with the
    /// image, as preparing a large image scales it down, which is too slow to repeat at every step
    /// of a live resize, and it keeps a tile for each screen scale.
    private(set) var tilingWrapper: iTermImageWrapper?
    /// The well's size the shown image was made for, in Tile and Scale to Fill.
    private var filledSize: NSSize?
    /// The screen's scale the tiles were made for, in Tile.
    private var tiledScale: CGFloat?

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        well.translatesAutoresizingMaskIntoConstraints = false
        well.delegate = self
        // Takes drops, as the classic window's does (made in code, it's never awoken from a nib,
        // where it registers for them).
        well.isEditable = true
        well.registerForDraggedTypes(well.registeredDraggedTypes + [.fileURL])
        well.acceptsFolders = true
        well.imageFrameStyle = .grayBezel
        well.wantsLayer = true
        well.layer?.masksToBounds = true
        well.toolTip = String(localized: "Settings.Profiles.Window.PreviewToolTip",
                              defaultValue: "Click to choose an image or folder, or drop one here.",
                              comment: "Tooltip of the background image preview")
        well.setAccessibilityLabel(String(localized: "Settings.Profiles.Window.Preview",
                                          defaultValue: "Background image",
                                          comment: "VoiceOver name of the background image preview"))
        addSubview(well)
        hint.translatesAutoresizingMaskIntoConstraints = false
        hint.alignment = .center
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.maximumNumberOfLines = 3
        hint.lineBreakMode = .byWordWrapping
        addSubview(hint)
        NSLayoutConstraint.activate([
            hint.centerXAnchor.constraint(equalTo: well.centerXAnchor),
            hint.centerYAnchor.constraint(equalTo: well.centerYAnchor),
            hint.widthAnchor.constraint(equalTo: well.widthAnchor, constant: -24),
            // As wide as the page allows, but as tall however wide the window is.
            well.widthAnchor.constraint(greaterThanOrEqualToConstant: 192),
            well.heightAnchor.constraint(equalToConstant: Self.height),
            well.leadingAnchor.constraint(equalTo: leadingAnchor),
            well.trailingAnchor.constraint(equalTo: trailingAnchor),
            well.topAnchor.constraint(equalTo: topAnchor),
            well.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    static let height: CGFloat = 200

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hook: the image shown.
    var image: NSImage? { well.image }
    /// Test hook: the well itself.
    var imageWell: iTermImageWell { well }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        well.isEnabled = enabled
        defer {
            hint.isHidden = well.image != nil
        }
        let path = BackgroundImageSettings.path(in: context)
        let folder = BackgroundImageSettings.usesFolder(in: context)
        let mode = SettingsValueConversion.convert(context.value(of: BackgroundImageSettings.mode), to: Int.self) ?? 0
        // Refreshes come with every change to the profile; scan a folder only when it changes.
        guard loaded?.path != path || loaded?.folder != folder || loaded?.mode != mode else {
            return
        }
        loaded = (path, folder, mode)
        let file = BackgroundImageSettings.imageFile(in: context)
        loadedImage = file.flatMap { NSImage(contentsOfFile: ($0 as NSString).expandingTildeInPath) }
        tilingWrapper = nil
        fit()
    }

    /// Shows the loaded image as the scaling mode draws it in the terminal. Tile and Scale to
    /// Fill draw a copy the well's size (Scale to Fill cropping it, the classic window's way), so
    /// that's done again when the well's size changes.
    private func fit() {
        let mode = loaded.flatMap { iTermBackgroundImageMode(rawValue: UInt($0.mode)) }
        filledSize = nil
        tiledScale = nil
        switch mode {
        case .tile:
            well.imageScaling = .scaleNone
            let size = Self.fillSize(of: well)
            filledSize = size
            let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
            tiledScale = scale
            if size.width > 0 && size.height > 0, let loadedImage {
                let wrapper = tilingWrapper ?? iTermImageWrapper(image: loadedImage)
                tilingWrapper = wrapper
                well.image = Self.tiled(Self.tile(of: wrapper, backingScaleFactor: scale), size: size)
            } else {
                // Before layout there's no size to fill; layout fills it.
                well.image = loadedImage
            }
        case .scaleAspectFit:
            well.imageScaling = .scaleProportionallyUpOrDown
            well.image = loadedImage
        case .scaleAspectFill:
            well.imageScaling = .scaleNone
            let size = Self.fillSize(of: well)
            filledSize = size
            // Before layout there's no size to fill; layout fills it.
            well.image = size.width > 0 && size.height > 0 ? loadedImage?.it_imageFillingSize(size) : loadedImage
        case .stretch, .none:
            well.imageScaling = .scaleAxesIndependently
            well.image = loadedImage
        @unknown default:
            well.image = loadedImage
        }
        hint.isHidden = well.image != nil
    }

    override func layout() {
        super.layout()
        if let filledSize, filledSize != Self.fillSize(of: well) {
            DLog("Background preview resized from \(filledSize) to \(Self.fillSize(of: well)); filling again")
            fit()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let tiledScale, let window, tiledScale != window.backingScaleFactor {
            DLog("Background preview moved to a screen with scale \(window.backingScaleFactor); tiling again")
            fit()
        }
    }

    /// One tile: the image at its size in pixels on a screen with this scale, as the terminal
    /// tiles it.
    static func tile(of wrapper: iTermImageWrapper, backingScaleFactor: CGFloat) -> NSImage {
        return wrapper.tilingBackgroundImage(forBackingScaleFactor: backingScaleFactor)
    }

    /// The image repeated to cover `size`, as the terminal tiles it.
    private static func tiled(_ image: NSImage, size: NSSize) -> NSImage {
        let result = NSImage(size: size)
        result.lockFocus()
        NSColor(patternImage: image).drawSwatch(in: NSRect(origin: .zero, size: size))
        result.unlockFocus()
        return result
    }

    /// The area inside the well's bezel, which Tile and Scale to Fill fill.
    static func fillSize(of well: NSImageView) -> NSSize {
        well.cell?.drawingRect(forBounds: well.bounds).size ?? well.bounds.size
    }

    func imageWellDidClick(_ imageWell: iTermImageWell) {
        guard let context else {
            return
        }
        BackgroundImageSettings.choose(in: context)
    }

    func imageWellDidPerformDropOperation(_ imageWell: iTermImageWell, filename: String) {
        guard let context else {
            return
        }
        BackgroundImageSettings.use(filename, in: context)
    }
}

/// A label that clicks and drops go through, to the view under it.
private final class PassThroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Rich tab content

/// Edits the lines of information tabs show, in a sheet. Changes show in open windows as
/// they're made; Cancel puts them back.
final class RichTabContentEditing: NSObject {
    static let edited: [SettingReference] = [KEY_TAB_CONTENT_LINES, KEY_TAB_CONTENT_LAYOUT,
                                             KEY_TAB_CONTENT_MAXIMUM_LINES, KEY_SUBTITLE].map {
        SettingReference(scope: .profile, name: $0)
    }

    /// The sheet being shown, if any.
    private static var current: RichTabContentEditing?

    private let editor: TabContentEditorWindowController
    private var session: TabContentEditSession?
    private weak var window: NSWindow?

    static func begin(in context: SettingsNodeContext) {
        guard current == nil,
              let window = context.window,
              let page = context as? PageContext,
              let guid = page.profileIdentifier,
              let profile = page.profileModel.bookmark(withGuid: guid) else {
            DLog("Can't edit rich tab content now")
            return
        }
        // Edits are written as they're made, so say now if they'll be lost. The sheet opens after
        // the warning is answered, as in the classic pane.
        ProfileDynamicWarning.showIfNeeded(for: profile, model: page.profileModel, window: window)
        let editing = RichTabContentEditing(profile: profile, guid: guid, model: page.profileModel, window: window)
        current = editing
        DispatchQueue.main.async {
            editing.show()
        }
    }

    private init(profile: [AnyHashable: Any], guid: String, model: ProfileModel, window: NSWindow) {
        editor = TabContentEditorWindowController(profile: profile)
        self.window = window
        super.init()
        // By guid, not the profile selected, which can change while the sheet is up. Cancel must
        // still undo the edits, and one profile's settings mustn't be saved into another.
        session = TabContentEditSession(editor: editor,
                                        read: { key in model.bookmark(withGuid: guid)?[key] },
                                        write: { changes, removals in
            guard let current = model.bookmark(withGuid: guid) else {
                DLog("Profile \(guid) is gone. Not storing tab content changes.")
                return
            }
            iTermProfilePreferences.setObjectsFrom(changes, removingKeys: removals, inProfile: current, model: model)
            if changes[KEY_SUBTITLE] != nil || removals.contains(KEY_SUBTITLE) {
                // The subtitle field in General shows this too.
                NotificationCenter.default.post(name: NSNotification.Name(kSessionProfileDidChange), object: guid)
            }
        })
        editor.changeHandler = { [weak self] in
            self?.session?.apply()
        }
    }

    private func show() {
        guard let window, let sheet = editor.window else {
            Self.current = nil
            return
        }
        // A sheet's completion handler doesn't run when its window closes with the sheet up, or
        // when the app quits. Either is a Cancel.
        NotificationCenter.default.addObserver(self, selector: #selector(abandoned(_:)),
                                               name: NSWindow.willCloseNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(abandoned(_:)),
                                               name: NSApplication.willTerminateNotification, object: nil)
        window.beginSheet(sheet) { [weak self] response in
            self?.end(response)
        }
    }

    @objc private func abandoned(_ notification: Notification) {
        let sheet = editor.window
        end(.cancel)
        if let sheet, let parent = sheet.sheetParent {
            parent.endSheet(sheet, returnCode: .cancel)
        }
    }

    private func end(_ response: NSApplication.ModalResponse) {
        guard let session else {
            return
        }
        if response == .OK {
            session.apply()
        } else {
            session.revert()
        }
        self.session = nil
        editor.changeHandler = nil
        NotificationCenter.default.removeObserver(self)
        Self.current = nil
    }
}
