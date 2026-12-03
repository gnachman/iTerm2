//
//  ProfilesColorsViews.swift
//  iTerm2
//
//  Views of the new Settings window's Profiles › Colors page (ProfilesColorsPage): the Color
//  Presets menu, the header over the ANSI colors, and the hue and chroma visualization.
//

import AppKit
import UniformTypeIdentifiers

// MARK: - Color presets

/// A pull-down of color presets: choosing one applies it (hovering previews it), and the menu
/// can import, export, save and delete presets, or open the online gallery. A check mark is beside
/// the preset the colors match, or a dash beside a preset matching only one mode's colors.
final class ColorPresetsButton: NSPopUpButton, SettingsFormCustomView, NSMenuDelegate {
    private static let galleryURL = URL(string: "https://www.iterm2.com/colorgallery")!
    private weak var context: PageContext?
    /// The colors before the menu opened, which hovering previews replace, by key (NSNull for
    /// colors the profile didn't have).
    private var savedColors: [String: Any]?
    private var previewTimer: Timer?
    private var rebuildObserver: NSObjectProtocol?

    init(context: SettingsNodeContext) {
        self.context = context as? PageContext
        super.init(frame: .zero, pullsDown: true)
        translatesAutoresizingMaskIntoConstraints = false
        menu?.delegate = self
        rebuildMenu()
        rebuildObserver = NotificationCenter.default.addObserver(
            forName: .rebuildColorPresetsMenu, object: nil, queue: .main) { [weak self] _ in
                self?.rebuildMenu()
            }
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    deinit {
        previewTimer?.invalidate()
        if let rebuildObserver {
            NotificationCenter.default.removeObserver(rebuildObserver)
        }
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        isEnabled = enabled
    }

    /// Test hook: the presets offered, by name.
    var presetNames: [String] {
        itemArray.compactMap { $0.action == #selector(loadPreset(_:)) ? $0.identifier?.rawValue : nil }
    }

    // MARK: Building the menu

    private func rebuildMenu() {
        removeAllItems()
        // A pull-down's first item is its title.
        addItem(withTitle: String(localized: "Settings.Profiles.Colors.ColorPresetsTitle",
                                  defaultValue: "Color Presets…",
                                  comment: "Title of the menu of color presets"))
        guard let menu else {
            return
        }
        add(presets: iTermColorPresets.builtInColorPresets() ?? [:], to: menu)
        let custom = iTermColorPresets.customColorPresets() ?? [:]
        if !custom.isEmpty {
            menu.addItem(.separator())
            add(presets: custom, to: menu)
        }
        menu.addItem(.separator())
        addAction(String(localized: "ProfilesColors.ImportPreset", defaultValue: "Import…",
                         comment: "Menu item to import a color preset"), #selector(importPresets(_:)))
        addAction(String(localized: "ProfilesColors.ExportPreset", defaultValue: "Export…",
                         comment: "Menu item to export a color preset"), #selector(exportPreset(_:)))
        addAction(String(localized: "ProfilesColors.SavePresetAs", defaultValue: "Save As…",
                         comment: "Menu item to save the current colors as a preset"), #selector(savePreset(_:)))
        addAction(String(localized: "ProfilesColors.DeletePreset", defaultValue: "Delete Preset…",
                         comment: "Menu item to delete a color preset"), #selector(deletePreset(_:)))
        addAction(String(localized: "ProfilesColors.VisitGallery", defaultValue: "Visit Online Gallery",
                         comment: "Menu item to open the online color preset gallery"), #selector(visitGallery(_:)))
    }

    /// Presets with light and dark colors first (marked ☯), then the rest, each sorted.
    private func add(presets: [String: Any], to menu: NSMenu) {
        let model = context?.profileModel ?? ProfileModel.sharedInstance()!
        let names = presets.keys.sorted()
        let withModes = names.filter { model.presetHasMultipleModes($0) }
        let withoutModes = names.filter { !model.presetHasMultipleModes($0) }
        for name in withModes {
            // Localization unneeded
            addPreset(name, title: "☯ " + name, to: menu)
        }
        if !withModes.isEmpty, !withoutModes.isEmpty {
            menu.addItem(.separator())
        }
        for name in withoutModes {
            addPreset(name, title: name, to: menu)
        }
    }

    private func addPreset(_ name: String, title: String, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: #selector(loadPreset(_:)), keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier(name)
        item.target = self
        menu.addItem(item)
    }

    private func addAction(_ title: String, _ action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu?.addItem(item)
    }

    // MARK: The profile's colors

    private var profile: [AnyHashable: Any]? {
        guard let context, let guid = context.profileIdentifier else {
            return nil
        }
        return context.profileModel.bookmark(withGuid: guid)
    }

    private var usesSeparateColors: Bool {
        profile.map { iTermProfilePreferences.bool(forKey: KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE, inProfile: $0) } ?? false
    }

    private var editsDark: Bool { context?.editedAppearance == .dark }

    /// Every color a preset can change, with and without light and dark suffixes.
    private static var presetKeys: [String] {
        ProfileModel.colorKeys(withModes: false) + ProfileModel.colorKeys(withModes: true)
    }

    private func snapshotColors() -> [String: Any] {
        let profile = self.profile ?? [:]
        var result = [String: Any]()
        for key in Self.presetKeys {
            result[key] = profile[key] ?? NSNull()
        }
        return result
    }

    /// Puts back the colors from before the menu opened, after hovering previewed others.
    private func restoreColors() {
        guard let savedColors, let profile, let context else {
            return
        }
        var changed = [String: Any]()
        var removed = [String]()
        for (key, saved) in savedColors {
            let current = profile[key]
            if saved is NSNull {
                if current != nil {
                    removed.append(key)
                }
            } else if !NSObject.object(saved as? NSObject, isEqualTo: current as? NSObject) {
                changed[key] = saved
            }
        }
        guard !changed.isEmpty || !removed.isEmpty else {
            return
        }
        DLog("Restore \(changed.count) colors and remove \(removed.count)")
        iTermProfilePreferences.setObjectsFrom(changed, removingKeys: removed, inProfile: profile, model: context.profileModel)
    }

    /// The colors as a preset (an .itermcolors file): with separate colors, each mode's colors
    /// as well as the mode shown's under the plain names, for older versions.
    private func presetForCurrentColors() -> [String: Any] {
        guard let profile else {
            return [:]
        }
        let separate = usesSeparateColors
        var result = [String: Any]()
        for key in Self.wellKeys {
            let shown = separate ? ProfileColorModes.key(key, dark: editsDark) : key
            if let color = (iTermProfilePreferences.object(forKey: shown, inProfile: profile) as? NSDictionary)?.colorValue() {
                result[key] = color.dictionaryValue
            }
            if separate {
                for dark in [false, true] {
                    let modeKey = ProfileColorModes.key(key, dark: dark)
                    result[modeKey] = iTermProfilePreferences.object(forKey: modeKey, inProfile: profile)
                }
            }
        }
        return result
    }

    /// The colors with wells on the page.
    private static let wellKeys: [String] = ProfilesColorsPage.ansiKeys.map(\.name) + [
        KEY_FOREGROUND_COLOR, KEY_BACKGROUND_COLOR, KEY_BOLD_COLOR, KEY_LINK_COLOR, KEY_MATCH_COLOR,
        KEY_SELECTION_COLOR, KEY_SELECTED_TEXT_COLOR, KEY_CURSOR_COLOR, KEY_CURSOR_TEXT_COLOR,
        KEY_CURSOR_GUIDE_COLOR, KEY_BADGE_COLOR, KEY_TAB_COLOR, KEY_UNDERLINE_COLOR,
        KEY_IME_CURSOR_COLOR, KEY_ACTIVE_PANE_BORDER_COLOR,
    ]

    /// Whether the profile's colors are the preset's: both modes, or with `dark`, just one.
    private func colorsEqual(preset: [String: [String: Any]], dark: Bool?) -> Bool {
        guard let profile else {
            return false
        }
        let presetHasModes = iTermColorPresetHasModes(preset)
        let separate = usesSeparateColors
        func amended(_ key: String, _ modes: Bool, _ dark: Bool) -> String {
            modes ? ProfileColorModes.key(key, dark: dark) : key
        }
        let pairs: [(presetKey: String, profileKey: String)]
        if let dark {
            pairs = ProfileModel.colorKeys(withModes: false).map {
                (amended($0, presetHasModes, dark), amended($0, separate, dark))
            }
        } else {
            guard presetHasModes == separate else {
                return false
            }
            pairs = ProfileModel.colorKeys(withModes: presetHasModes).map { ($0, $0) }
        }
        for (presetKey, profileKey) in pairs {
            let presetColor = (preset as NSDictionary).iterm_presetColor(withName: presetKey) as NSDictionary?
            let profileColor = iTermProfilePreferences.object(forKey: profileKey, inProfile: profile) as? NSDictionary
            if presetColor != profileColor, !(presetColor?.isEqual(profileColor) ?? false) {
                return false
            }
        }
        return true
    }

    // MARK: NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        savedColors = snapshotColors()
        let all = iTermColorPresets.allColorPresets() ?? [:]
        var found = false
        let presetItems = menu.items.filter { $0.action == #selector(loadPreset(_:)) }
        for item in presetItems {
            guard let name = item.identifier?.rawValue, let preset = all[name] else {
                item.state = .off
                continue
            }
            if !found, colorsEqual(preset: preset, dark: nil) {
                item.state = .on
                found = true
            } else {
                item.state = .off
            }
        }
        if !found, usesSeparateColors {
            // Presets without modes that match the light or dark colors.
            for item in presetItems {
                if let name = item.identifier?.rawValue, let preset = all[name],
                   colorsEqual(preset: preset, dark: true) || colorsEqual(preset: preset, dark: false) {
                    item.state = .mixed
                }
            }
        }
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        previewTimer?.invalidate()
        previewTimer = nil
        guard let item, item.action == #selector(loadPreset(_:)), let name = item.identifier?.rawValue else {
            restoreColors()
            return
        }
        // After a moment on a preset, the profile shows it.
        let timer = Timer(timeInterval: 0.4, repeats: false) { [weak self] _ in
            self?.previewTimer = nil
            self?.load(presetNamed: name, prompt: false)
        }
        RunLoop.main.add(timer, forMode: .common)
        previewTimer = timer
    }

    func menuDidClose(_ menu: NSMenu) {
        previewTimer?.invalidate()
        previewTimer = nil
        restoreColors()
        savedColors = nil
    }

    // MARK: Loading a preset

    @objc private func loadPreset(_ sender: NSMenuItem) {
        guard let name = sender.identifier?.rawValue else {
            return
        }
        // Chosen, so closing the menu doesn't undo it.
        savedColors = nil
        load(presetNamed: name, prompt: true)
    }

    /// Applies a preset to the mode being edited, or with `prompt`, to both modes if the user
    /// says so (or with no question, when the profile doesn't have separate colors and the
    /// preset does).
    private func load(presetNamed name: String, prompt: Bool) {
        guard let context, let guid = context.profileIdentifier, let profile else {
            return
        }
        let model = context.profileModel
        let separate = usesSeparateColors
        let dark = editsDark
        DLog("Load color preset \(name), prompt=\(prompt)")
        if prompt, updatesBothModes(presetNamed: name, model: model) {
            if !separate {
                // As turning separate colors on does: each mode gets the shared values of the
                // settings the preset doesn't change (such as minimum contrast).
                context.set(true, for: SettingReference(ProfileKey<Bool>.useSeparateColorsForLightAndDarkMode))
            }
            if let updated = model.bookmark(withGuid: guid) {
                model.addColorPresetNamed(name, toProfile: updated, from: .light, to: .light)
            }
            if let updated = model.bookmark(withGuid: guid) {
                model.addColorPresetNamed(name, toProfile: updated, from: .dark, to: .dark)
            }
            return
        }
        if separate {
            let mode: iTermColorPresetMode = dark ? .dark : .light
            model.addColorPresetNamed(name, toProfile: profile, from: mode, to: mode)
        } else {
            let mode: iTermColorPresetMode = SettingsAppearanceVariant.current == .dark ? .dark : .light
            model.addColorPresetNamed(name, toProfile: profile, from: mode, to: [])
        }
    }

    /// Asks whether a preset should replace both modes' colors or just the mode being edited's,
    /// when that's a question.
    private func updatesBothModes(presetNamed name: String, model: ProfileModel) -> Bool {
        let presetHasModes = model.presetHasMultipleModes(name)
        guard usesSeparateColors else {
            return presetHasModes
        }
        let title = presetHasModes
            ? String(localized: "ProfilesColors.PresetHasBothModes",
                     defaultValue: "This preset has colors for both light mode and dark mode.",
                     comment: "Warning shown when a preset has separate light and dark colors")
            : String(localized: "ProfilesColors.PresetLacksModes",
                     defaultValue: "This preset does not have separate colors for light mode and dark mode.",
                     comment: "Warning shown when a preset lacks separate light and dark colors")
        let onlyThisMode = editsDark
            ? String(localized: "ProfilesColors.UpdateDarkOnly", defaultValue: "Update Dark Mode Only",
                     comment: "Button to update colors for dark mode only")
            : String(localized: "ProfilesColors.UpdateLightOnly", defaultValue: "Update Light Mode Only",
                     comment: "Button to update colors for light mode only")
        let selection = iTermWarning.show(
            withTitle: title,
            actions: [String(localized: "ProfilesColors.UpdateBothModes", defaultValue: "Update Both Modes",
                             comment: "Button to update colors for both light and dark modes"),
                      onlyThisMode],
            actionMapping: nil,
            accessory: nil,
            identifier: presetHasModes ? "NoSyncUpdateWhichModes_PresetHasModes" : "NoSyncUpdateWhichModes_PresetLacksModes",
            silenceable: .kiTermWarningTypePersistent,
            heading: String(localized: "ProfilesColors.UpdateWhichModes", defaultValue: "Update Which Modes?",
                            comment: "Heading of the warning asking which color modes to update"),
            window: window)
        return selection == .kiTermWarningSelection0
    }

    // MARK: Menu actions

    @objc private func importPresets(_ sender: Any?) {
        let panel = iTermOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "itermcolors")].compactMap { $0 }
        panel.preferredSSHIdentity = .localhost
        panel.beginWithFallback(window: window) { response, urls in
            guard response == .OK else {
                return
            }
            for url in urls ?? [] {
                DLog("Import color preset from \(url.path)")
                iTermColorPresets.importColorPreset(fromFile: url.path)
            }
        }
    }

    @objc private func exportPreset(_ sender: Any?) {
        let panel = iTermModernSavePanel()
        panel.preferredSSHIdentity = .localhost
        panel.allowedContentTypes = [UTType(filenameExtension: "itermcolors")].compactMap { $0 }
        let preset = presetForCurrentColors() as NSDictionary
        panel.beginWithFallback(window: window) { response, item in
            guard response == .OK, let item else {
                return
            }
            Task { @MainActor in
                do {
                    try await preset.writeTo(saveItem: item)
                    item.revealInFinderIfLocal()
                } catch {
                    DLog("Export failed: \(error)")
                    iTermWarning.show(withTitle: String(format: String(localized: "ProfilesColors.CouldNotSave",
                                                                       defaultValue: "Could not save to %@",
                                                                       comment: "Detail text when a color preset could not be saved to a destination"),
                                                        item.displayName),
                                      actions: [iTermLocalizedOK()],
                                      accessory: nil,
                                      identifier: nil,
                                      silenceable: .kiTermWarningTypePersistent,
                                      heading: String(localized: "ProfilesColors.SaveFailed", defaultValue: "Save Failed.",
                                                      comment: "Message text when saving a color preset fails"),
                                      window: nil)
                }
            }
        }
    }

    /// Asks for a name, suggesting the custom preset most like the colors, and saves the colors
    /// under it (replacing a custom preset of that name).
    @objc private func savePreset(_ sender: Any?) {
        let custom = iTermColorPresets.customColorPresets() ?? [:]
        let field = NSComboBox(frame: NSRect(x: 0, y: 0, width: 300, height: 25))
        field.addItems(withObjectValues: custom.keys.sorted())
        let current = presetForCurrentColors()
        let similar = custom.keys
            .map { name in
                let preset = custom[name] ?? [:]
                return (name, iTermColorPresets.differenceBetweenPreset(current, andPreset: preset, usingKeys: Array(preset.keys)))
            }
            .min { $0.1 < $1.1 }
        field.stringValue = similar.flatMap { $0.1 <= 5 ? $0.0 : nil } ?? ""

        let warning = iTermWarning()
        warning.heading = String(localized: "ProfilesColors.SavePresetTitle", defaultValue: "Save Color Preset",
                                 comment: "Message text of the save color preset dialog")
        warning.title = String(localized: "ProfilesColors.SelectPresetName", defaultValue: "Select preset name",
                               comment: "Prompt asking the user to choose a name for the color preset")
        warning.actionLabels = [iTermLocalizedOK(), iTermLocalizedCancel()]
        warning.cancelLabel = iTermLocalizedCancel()
        warning.warningType = .kiTermWarningTypePersistent
        warning.accessory = field
        warning.remoteInputs = [.textInput(withIdentifier: "name",  // Localization unneeded
                                           label: nil,
                                           textField: field)]
        warning.initialFirstResponder = field
        warning.window = window
        guard warning.runModal() == .kiTermWarningSelection0 else {
            return
        }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return
        }
        DLog("Save color preset \(name)")
        if custom[name] != nil {
            iTermColorPresets.deletePreset(withName: name)
        }
        iTermColorPresets.addColorPreset(name, withColors: current)
    }

    /// Asks which custom preset to delete. (The built-in ones can't be.)
    @objc private func deletePreset(_ sender: Any?) {
        let custom = iTermColorPresets.customColorPresets() ?? [:]
        guard !custom.isEmpty else {
            iTermWarning.show(withTitle: String(localized: "ProfilesColors.NoDeletablePresetsDetail",
                                                defaultValue: "You cannot erase the built-in presets and no custom presets have been imported.",
                                                comment: "Detail text when there are no color presets that can be deleted"),
                              actions: [iTermLocalizedOK()],
                              accessory: nil,
                              identifier: nil,
                              silenceable: .kiTermWarningTypePersistent,
                              heading: String(localized: "ProfilesColors.NoDeletablePresets",
                                              defaultValue: "No deletable color presets.",
                                              comment: "Message text when there are no color presets that can be deleted"),
                              window: window)
            return
        }
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for name in custom.keys.sorted() {
            popup.addItem(withTitle: name)
            popup.lastItem?.identifier = NSUserInterfaceItemIdentifier(name)
        }
        popup.sizeToFit()
        let ok = iTermLocalizedOK()
        let warning = iTermWarning()
        warning.heading = String(localized: "ProfilesColors.SelectPresetToDelete", defaultValue: "Select a preset to delete:",
                                 comment: "Message text prompting the user to select a preset to delete")
        warning.title = ""
        warning.actionLabels = [ok, iTermLocalizedCancel()]
        // The phone can't choose from the menu.
        warning.notOfferedRemotelyLabels = [ok]
        warning.cancelLabel = iTermLocalizedCancel()
        warning.warningType = .kiTermWarningTypePersistent
        warning.accessory = popup
        warning.window = window
        guard warning.runModal() == .kiTermWarningSelection0, let name = popup.selectedItem?.identifier?.rawValue else {
            return
        }
        DLog("Delete color preset \(name)")
        iTermColorPresets.deletePreset(withName: name)
    }

    @objc private func visitGallery(_ sender: Any?) {
        NSWorkspace.shared.it_open(Self.galleryURL, target: nil, style: .tab, window: window)
    }
}

// MARK: - ANSI colors

/// “Normal” and “Bright” over the two columns of ANSI color wells, which lead their rows (each
/// well 44 points wide, SettingsFormRenderer.colorWellSpacing apart).
final class AnsiColumnHeader: NSView, SettingsFormCustomView {
    init(titles: [String]) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        var leading = leadingAnchor
        var constraints = [NSLayoutConstraint]()
        for title in titles {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            let column = NSLayoutGuide()
            addLayoutGuide(column)
            constraints += [
                column.leadingAnchor.constraint(equalTo: leading),
                column.widthAnchor.constraint(equalToConstant: 44),
                label.centerXAnchor.constraint(equalTo: column.centerXAnchor),
                label.topAnchor.constraint(equalTo: topAnchor),
                label.bottomAnchor.constraint(equalTo: bottomAnchor),
            ]
            let gap = NSLayoutGuide()
            addLayoutGuide(gap)
            constraints += [
                gap.leadingAnchor.constraint(equalTo: column.trailingAnchor),
                gap.widthAnchor.constraint(equalToConstant: SettingsFormRenderer.colorWellSpacing),
            ]
            leading = gap.trailingAnchor
        }
        NSLayoutConstraint.activate(constraints)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {}
}

/// The hue and chroma of the ANSI colors (except black and white), which can be dragged to change
/// them, with a caption.
final class HueVisualizationRow: NSView, SettingsFormCustomView, HueVisualizationViewDelegate {
    private static let size: CGFloat = 203
    private let visualization = HueVisualizationView(frame: NSRect(x: 0, y: 0, width: size, height: size))
    private weak var context: SettingsNodeContext?
    private let keys: [SettingReference]

    /// The colors shown: ANSI 1–6 and 9–14.
    private static let shownIndexes = Array(1...6) + Array(9...14)

    init(context: SettingsNodeContext, keys: [SettingReference]) {
        self.context = context
        self.keys = keys
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        visualization.translatesAutoresizingMaskIntoConstraints = false
        visualization.toolTip = String(localized: "Settings.Profiles.Colors.HueVisualizationToolTip",
                                       defaultValue: "This visualization shows the hue and chroma of the ANSI colors, excluding black and white. Hue is given by the angle and Chroma by the distance from center.",
                                       comment: "Tooltip of a chart of the ANSI colors' hues and chromas")
        visualization.delegate = self
        addSubview(visualization)
        let caption = NSTextField(labelWithString: String(localized: "Settings.Profiles.Colors.HueAndChroma",
                                                          defaultValue: "Hue and Chroma",
                                                          comment: "Caption under a chart of the ANSI colors' hues (the angle) and chromas (the distance from the center); dragging a dot changes its color"))
        caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        caption.textColor = .secondaryLabelColor
        caption.alignment = .center
        caption.translatesAutoresizingMaskIntoConstraints = false
        addSubview(caption)
        NSLayoutConstraint.activate([
            visualization.widthAnchor.constraint(equalToConstant: Self.size),
            visualization.heightAnchor.constraint(equalToConstant: Self.size),
            visualization.leadingAnchor.constraint(equalTo: leadingAnchor),
            visualization.trailingAnchor.constraint(equalTo: trailingAnchor),
            visualization.topAnchor.constraint(equalTo: topAnchor),
            caption.topAnchor.constraint(equalTo: visualization.bottomAnchor, constant: 4),
            caption.centerXAnchor.constraint(equalTo: visualization.centerXAnchor),
            caption.widthAnchor.constraint(lessThanOrEqualTo: visualization.widthAnchor),
            caption.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        for index in Self.shownIndexes {
            if let color = (context.value(of: keys[index]) as? NSDictionary)?.colorValue() {
                visualization.set(color: color, forKey: keys[index].name)
            }
        }
    }

    func hueVisualizationDidModifyColor(key: String, to color: NSColor) {
        guard let context, let setting = keys.first(where: { $0.name == key }) else {
            return
        }
        context.set(color.dictionaryValuePreservingColorSpace, for: setting)
    }
}
