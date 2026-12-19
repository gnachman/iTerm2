//
//  ProfilesTextViews.swift
//  iTerm2
//
//  Views of the new Settings window's Profiles › Text page (ProfilesTextPage): a font chooser
//  and the cursor blink presets menu.
//

import AppKit
import BetterFontPicker

/// A font's family, style and size (BetterFontPicker), stored as the font's description as you
/// change it. With ligatures on, it also offers the font's alternates (its options button).
final class ProfileFontPicker: NSView, SettingsFormCustomView, FontPickerCompositeViewDelegate {
    private let picker = FontPickerCompositeView(frame: NSRect(x: 0, y: 0, width: 400, height: 27))
    private weak var context: SettingsNodeContext?
    private let fontSetting: SettingReference
    private let ligatures: SettingReference

    init(context: SettingsNodeContext, font: SettingReference, ligatures: SettingReference) {
        self.context = context
        fontSetting = font
        self.ligatures = ligatures
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 27))
        translatesAutoresizingMaskIntoConstraints = false
        picker.mode = .fixedPitch
        picker.delegate = self
        // The picker lays out its parts by frame.
        picker.autoresizingMask = [.width]
        addSubview(picker)
        // Room for family (at least 200 points), style, size and the options button.
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 27),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 400),
        ])
        setAccessibilityLabel(String(localized: "Settings.Profiles.Text.FontChooser",
                                     defaultValue: "Font",
                                     comment: "VoiceOver name of the font chooser (family, style and size) in Settings"))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hook: the font shown.
    var font: NSFont? { picker.font }

    /// Test hook: whether the options button (for alternates) is there.
    var hasOptionsButton: Bool { picker.hasOptionsButton }

    override func layout() {
        super.layout()
        picker.frame = bounds
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        // Only the slower drawing that ligatures use can draw alternates, so the button follows
        // the ligatures checkbox as shown (off for a font that can't have them). It comes first:
        // without it the picker's font has no options, and the button starts from that font.
        let wantsOptions = (context.value(of: ligatures) as? Bool) == true &&
            ProfilesTextPage.allowsLigatures(fontSetting, in: context)
        if wantsOptions, !picker.hasOptionsButton {
            picker.addOptionsButton()
        } else if !wantsOptions, picker.hasOptionsButton {
            picker.removeOptionsButton()
        }
        let font = ProfilesTextPage.font(fontSetting, in: context)
        if let font, font.stringValue != picker.font?.stringValue {
            picker.font = font
        }
    }

    func fontPickerCompositeView(_ view: FontPickerCompositeView, didSelectFont font: NSFont) {
        guard let context else {
            return
        }
        DLog("Choose font \(font.stringValue)")
        context.set(font.stringValue, for: fontSetting)
    }
}

/// Named sets of cursor blink timings. Choosing one sets all six; the one the timings match has
/// a check mark.
final class CursorBlinkPresetsButton: NSPopUpButton, SettingsFormCustomView, NSMenuDelegate {
    private weak var context: SettingsNodeContext?

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero, pullsDown: true)
        translatesAutoresizingMaskIntoConstraints = false
        addItem(withTitle: String(localized: "Settings.Profiles.Text.BlinkPresetsTitle",
                                  defaultValue: "Choose a Preset",
                                  comment: "Title of a menu of named sets of cursor blink timings"))
        for (index, _) in iTermCursorBlinkFadePreset.presets().enumerated() {
            let item = NSMenuItem(title: Self.name(ofPreset: index), action: #selector(choose(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            menu?.addItem(item)
        }
        menu?.delegate = self
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// A preset's name, by its tag (the presets' own names aren't localized).
    static func name(ofPreset tag: Int) -> String {
        switch tag {
        case 0:
            return String(localized: "Settings.Profiles.Text.BlinkPresetBreathing", defaultValue: "Breathing",
                          comment: "Cursor blink preset: slow, even fades, like breathing")
        case 1:
            return String(localized: "Settings.Profiles.Text.BlinkPresetLinear", defaultValue: "Linear",
                          comment: "Cursor blink preset: fades at a constant speed")
        case 2:
            return String(localized: "Settings.Profiles.Text.BlinkPresetFast", defaultValue: "Fast",
                          comment: "Cursor blink preset: quick fades")
        case 3:
            return String(localized: "Settings.Profiles.Text.BlinkPresetSlow", defaultValue: "Slow",
                          comment: "Cursor blink preset: slow fades")
        case 4:
            return String(localized: "Settings.Profiles.Text.BlinkPresetSubtle", defaultValue: "Subtle",
                          comment: "Cursor blink preset: short fades and a long visible time")
        default:
            return iTermCursorBlinkFadePreset.preset(withTag: tag)?.name ?? ""
        }
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        isEnabled = enabled
    }

    private func value(_ index: Int) -> Double {
        guard let context else {
            return 0
        }
        return SettingsValueConversion.convert(context.value(of: ProfilesCursorPage.blinkKeys[index]), to: Double.self) ?? 0
    }

    func menuWillOpen(_ menu: NSMenu) {
        let presets = iTermCursorBlinkFadePreset.presets()
        for item in menu.items where item.action == #selector(choose(_:)) {
            let preset = presets[item.tag]
            let matches = preset.matchesFade(inDuration: value(0),
                                               fadeOutDuration: value(3),
                                               fadeIn: iTermCursorBlinkFadeCurve(rawValue: Int(value(1))) ?? .linear,
                                               fadeOutCurve: iTermCursorBlinkFadeCurve(rawValue: Int(value(4))) ?? .linear,
                                               visibleDwell: value(2),
                                               hiddenDwell: value(5))
            item.state = matches ? .on : .off
        }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let context, let preset = iTermCursorBlinkFadePreset.preset(withTag: sender.tag) else {
            return
        }
        DLog("Choose cursor blink preset \(preset.name)")
        let keys = ProfilesCursorPage.blinkKeys
        context.set(preset.fadeInDuration, for: keys[0])
        context.set(preset.fadeInCurve.rawValue, for: keys[1])
        context.set(preset.visibleDwell, for: keys[2])
        context.set(preset.fadeOutDuration, for: keys[3])
        context.set(preset.fadeOutCurve.rawValue, for: keys[4])
        context.set(preset.hiddenDwell, for: keys[5])
    }
}
