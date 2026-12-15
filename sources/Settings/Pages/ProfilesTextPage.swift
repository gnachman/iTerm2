//
//  ProfilesTextPage.swift
//  iTerm2
//
//  Settings › Profiles › Text, in the new Settings window. (The classic window keeps its own pane,
//  ProfilesTextPreferencesViewController, which also has what's in Cursor.) Only terminal
//  profiles have it.
//

import AppKit

final class ProfilesTextPage: SettingsPage {
    static let identifier = "profiles.text"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.Text",
                                               defaultValue: "Text",
                                               comment: "Title of Profiles › Text in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        [rendering, unicode, font, nonASCIIFont]
    }

    // MARK: - Text rendering

    private var rendering: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Text.TextRendering",
                                         defaultValue: "Text Rendering",
                                         comment: "Header of settings about how text is drawn"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.AllowItalic",
                                              defaultValue: "Allow italic text",
                                              comment: "Checkbox: whether italic text is drawn in italics"),
                      .useItalicFont),
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.AllowBlinkingText",
                                              defaultValue: "Allow blinking text",
                                              comment: "Checkbox: whether text marked as blinking blinks"),
                      .blinkAllowed),
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.BoldFont",
                                              defaultValue: "Draw bold text in bold font",
                                              comment: "Checkbox: whether bold text uses the font's bold face"),
                      .useBoldFont),
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.Powerline",
                                              defaultValue: "Use built-in Powerline glyphs",
                                              comment: "Checkbox: whether iTerm2 draws the Powerline symbols itself rather than taking them from the font"),
                      .drawPowerlineGlyphs),
            .row(LocalizedStringResource("Settings.Profiles.Text.ThinStrokes",
                                         defaultValue: "Thin strokes:",
                                         comment: "Label for a choice of when text is drawn with thinner strokes"),
                 .popup(.thinStrokes, [
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Text.ThinStrokesNever",
                                                                                 defaultValue: "Never",
                                                                                 comment: "Thin strokes: never")),
                                       value: .tag(iTermThinStrokesSetting.never.rawValue))),
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Text.ThinStrokesAlways",
                                                                                 defaultValue: "Always",
                                                                                 comment: "Thin strokes: always")),
                                       value: .tag(iTermThinStrokesSetting.always.rawValue))),
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Text.ThinStrokesRetina",
                                                                                 defaultValue: "On Retina Displays",
                                                                                 comment: "Thin strokes: only on Retina displays")),
                                       value: .tag(iTermThinStrokesSetting.retinaOnly.rawValue))),
                    .init(kind: .separator),
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Text.ThinStrokesDark",
                                                                                 defaultValue: "With Dark Backgrounds",
                                                                                 comment: "Thin strokes: only over dark backgrounds")),
                                       value: .tag(iTermThinStrokesSetting.darkBackgroundsOnly.rawValue))),
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Text.ThinStrokesRetinaDark",
                                                                                 defaultValue: "On Retina Displays and Dark Backgrounds",
                                                                                 comment: "Thin strokes: only on Retina displays over dark backgrounds")),
                                       value: .tag(iTermThinStrokesSetting.retinaDarkBackgroundsOnly.rawValue))),
                 ])),
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.ReduceFlicker",
                                              defaultValue: "Avoid repainting while cursor is hidden to reduce flicker while scrolling",
                                              comment: "Checkbox: the session isn't redrawn while a program hides the cursor"),
                      .reduceFlicker)
                .toolTip(LocalizedStringResource("Settings.Profiles.Session.ReduceFlickerToolTip",
                                                 defaultValue: "This is not recommended.",
                                                 comment: "Tooltip of the reduce flicker checkbox")),
        ])
    }

    // MARK: - Unicode

    private var unicode: SettingsNode {
        let version = SettingReference(ProfileKey<Int>.unicodeVersion)
        return .section(LocalizedStringResource("Settings.Profiles.Text.Unicode",
                                                defaultValue: "Unicode",
                                                comment: "Header of settings about how Unicode text is measured and normalized"), [
            // Stored as the version: 9 (the default) or 8.
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.Unicode9",
                                              defaultValue: "Use Unicode version 9+ widths",
                                              comment: "Checkbox: whether character widths follow Unicode 9 and later (for example, most emoji are 2 cells wide)"),
                      synthetic: "text.unicode9",
                      get: { context in
                          (SettingsValueConversion.convert(context.value(of: version), to: Int.self) ?? 9) >= 9
                      },
                      set: { context, on in
                          context.set(on ? 9 : 8, for: version)
                      })
                .edits([version])
                .toolTip(LocalizedStringResource("Settings.Profiles.Text.Unicode9ToolTip",
                                                 defaultValue: "Apps (such as your shell or your editor) expect each character to have a particular “width,” between 0 and 2 cells. If the app and the terminal emulator have different width tables, rendering problems ensue. Notably, Unicode 8 defines most Emoji to be 1 cell wide. Most fonts render them as two cells wide. Unicode 9 fixes this. If your apps have been updated for Unicode 9, you should enable this.",
                                                 comment: "Tooltip of the Unicode 9 widths checkbox")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.AmbiguousDoubleWidth",
                                              defaultValue: "Ambiguous characters are double-width",
                                              comment: "Checkbox: whether characters whose width is ambiguous in Unicode take two cells"),
                      .ambiguousDoubleWidth)
                .toolTip(LocalizedStringResource("Settings.Profiles.Text.AmbiguousDoubleWidthToolTip",
                                                 defaultValue: "If you work mostly in East Asian languages this can be helpful. For most users, it causes misalignment.",
                                                 comment: "Tooltip of the ambiguous width checkbox"))
                .willChange { context, value in
                    // Turning it on is rarely right, so ask.
                    guard (value as? Bool) == true else {
                        return true
                    }
                    let selection = iTermWarning.show(
                        withTitle: String(localized: "Settings.Profiles.Text.AmbiguousWidthWarning",
                                          defaultValue: "You probably don’t want to turn this on. It will confuse interactive programs. You might want it if you work mostly with East Asian text combined with legacy or mathematical character sets. Are you sure you want this?",
                                          comment: "Confirmation when turning on double-width ambiguous characters"),
                        actions: [String(localized: "Settings.Profiles.Text.AmbiguousWidthEnable",
                                         defaultValue: "Enable",
                                         comment: "Button that turns on double-width ambiguous characters"),
                                  iTermLocalizedCancel()],
                        identifier: "NoSyncWarnAboutAmbiguousWidth",
                        silenceable: .kiTermWarningTypePermanentlySilenceable,
                        window: context.window)
                    return selection == .kiTermWarningSelection0
                },
            .row(LocalizedStringResource("Settings.Profiles.Text.Normalization",
                                         defaultValue: "Normalization:",
                                         comment: "Label for a choice of Unicode normalization form for text"),
                 .popup(.unicodeNormalization, [
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Text.NormalizationNone",
                                                                                 defaultValue: "None",
                                                                                 comment: "Unicode normalization: none")),
                                       value: .tag(Int(iTermUnicodeNormalization.none.rawValue)))),
                    // Localization unneeded: names of normalization forms.
                    .init(kind: .value(title: .verbatim("NFC"), value: .tag(Int(iTermUnicodeNormalization.NFC.rawValue)))),
                    .init(kind: .value(title: .verbatim("NFD"), value: .tag(Int(iTermUnicodeNormalization.NFD.rawValue)))),
                    .init(kind: .value(title: .verbatim("HFS+"), value: .tag(Int(iTermUnicodeNormalization.hfsPlus.rawValue)))),
                 ])),
        ])
    }

    // MARK: - Fonts

    private var font: SettingsNode {
        let fontSetting = SettingReference(ProfileKey<String>.normalFont)
        let ligatures = SettingReference(ProfileKey<Bool>.asciiLigatures)
        return .section(LocalizedStringResource("Settings.Profiles.Text.Font",
                                                defaultValue: "Font",
                                                comment: "Header of settings about the font"), [
            // The whole row, with room for the options button (stylistic sets and contextual
            // alternates) that some fonts add.
            .custom(id: "text.font", edits: [fontSetting]) { context in
                ProfileFontPicker(context: context, font: fontSetting, ligatures: ligatures)
            },
            .row(LocalizedStringResource("Settings.Profiles.Text.HorizontalSpacing",
                                         defaultValue: "Horizontal spacing:",
                                         comment: "Label for the width of a character cell, as a percentage of the font's"),
                 // A percentage of the font's, from 50% to 200%.
                 .slider(.horizontalSpacing, range: 0.5...2).showsPercentage()),
            .row(LocalizedStringResource("Settings.Profiles.Text.VerticalSpacing",
                                         defaultValue: "Vertical spacing:",
                                         comment: "Label for the height of a character cell, as a percentage of the font's"),
                 // A percentage of the font's, from 50% to 200%.
                 .slider(.verticalSpacing, range: 0.5...2).showsPercentage()),
            ligaturesCheckbox(.asciiLigatures, font: fontSetting),
            ligatureWarning(font: fontSetting, ligatures: ligatures, extra: nil),
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.AntiAliased",
                                              defaultValue: "Anti-aliased",
                                              comment: "Checkbox: whether text in this font is anti-aliased (smoothed)"),
                      .asciiAntiAliased),
            antialiasingRecommendation(font: fontSetting),
        ])
    }

    private var nonASCIIFont: SettingsNode {
        let fontSetting = SettingReference(ProfileKey<String>.nonAsciiFont)
        let ligatures = SettingReference(ProfileKey<Bool>.nonASCIILigatures)
        let using = SettingsCondition.setting(.useNonASCIIFont, .isOn)
        return .section(LocalizedStringResource("Settings.Profiles.Text.NonASCIIFont",
                                                defaultValue: "Non-ASCII Font",
                                                comment: "Header of settings about the font for characters other than ASCII"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.UseNonASCIIFont",
                                              defaultValue: "Use a different font for non-ASCII text",
                                              comment: "Checkbox: whether characters other than ASCII use a font of their own"),
                      .useNonASCIIFont)
                .toolTip(LocalizedStringResource("Settings.Profiles.Text.UseNonASCIIFontToolTip",
                                                 defaultValue: "The non-ASCII font affects all characters above code point 127.",
                                                 comment: "Tooltip of the checkbox for a separate non-ASCII font")),
            .group([
                // The whole row, with room for the options button (stylistic sets and contextual
                // alternates) that some fonts add.
                .custom(id: "text.nonASCIIFont", edits: [fontSetting]) { context in
                    ProfileFontPicker(context: context, font: fontSetting, ligatures: ligatures)
                },
                ligaturesCheckbox(.nonASCIILigatures, font: fontSetting),
                ligatureWarning(font: fontSetting, ligatures: ligatures, extra: using),
                .checkbox(LocalizedStringResource("Settings.Profiles.Text.AntiAliased",
                                                  defaultValue: "Anti-aliased",
                                                  comment: "Checkbox: whether text in this font is anti-aliased (smoothed)"),
                          .nonASCIIAntiAliased),
                antialiasingRecommendation(font: fontSetting),
                // Left-aligned, as checkboxes are.
                .buttons([
                    .button(LocalizedStringResource("Settings.Profiles.Text.SpecialExceptions",
                                                    defaultValue: "Manage Special Exceptions…",
                                                    comment: "Button that opens a list of fonts to use for particular ranges of characters"),
                            id: "text.specialExceptions") { context in
                        Self.manageSpecialExceptions(context)
                    }
                    .edits([SettingReference(ProfileKey<String>.specialFontConfig)]),
                ]),
            ]).visible(when: using),
        ])
    }

    /// Whether a font's optional ligatures are used. Off, and disabled, for a font whose ligatures
    /// can't be turned on.
    private func ligaturesCheckbox(_ key: ProfileKey<Bool>, font fontSetting: SettingReference) -> SettingsNode {
        .checkbox(LocalizedStringResource("Settings.Profiles.Text.Ligatures",
                                          defaultValue: "Use ligatures",
                                          comment: "Checkbox: whether a font's optional ligatures are used"),
                  key)
            .enabled(when: Self.allowsLigatures(fontSetting))
            .whenDisabled(showValue: false)
            .toolTip(LocalizedStringResource("Settings.Profiles.Text.LigaturesToolTip",
                                             defaultValue: "If you turn this on, optional ligatures in this font will be enabled. It forces iTerm2 to use a slower text rendering algorithm.",
                                             comment: "Tooltip of the ligatures checkbox"))
    }

    /// The font a font setting names, as the session would use it.
    static func font(_ setting: SettingReference, in context: SettingsConditionContext) -> NSFont? {
        (context.value(of: setting) as? String)?.fontValue(withLigaturesEnabled: true)
    }

    /// Whether ligatures can be turned on or off for a font: not one that always has them, nor
    /// one known not to work with them.
    static func ligaturesAreOptional(_ font: NSFont) -> Bool {
        !font.it_defaultLigatures && font.it_ligatureLevel > 0
    }

    /// Whether the font a setting names can have ligatures turned on.
    static func allowsLigatures(_ fontSetting: SettingReference, in context: SettingsConditionContext) -> Bool {
        font(fontSetting, in: context).map(ligaturesAreOptional) ?? false
    }

    private static func allowsLigatures(_ fontSetting: SettingReference) -> SettingsCondition {
        .custom(name: "\(fontSetting.name) allows ligatures", reads: [fontSetting]) { context in
            allowsLigatures(fontSetting, in: context)
        }
    }

    /// Ligatures slow drawing down (except where bidirectional text already takes the slow path).
    private func ligatureWarning(font fontSetting: SettingReference, ligatures: SettingReference,
                                 extra: SettingsCondition?) -> SettingsNode {
        let bidi = SettingReference(GlobalKey<Bool>.bidi)
        var condition = SettingsCondition.custom(name: "\(ligatures.name) slows drawing",
                                                 reads: [fontSetting, ligatures, bidi]) { context in
            (context.value(of: ligatures) as? Bool) == true &&
                (context.value(of: bidi) as? Bool) != true &&
                Self.allowsLigatures(fontSetting, in: context)
        }
        if let extra {
            condition = condition && extra
        }
        return .label(LocalizedStringResource("Settings.Profiles.Text.LigaturesWarning",
                                              defaultValue: "⚠️ This may reduce performance",
                                              comment: "Shown when ligatures are on, which makes drawing text slower"))
            .visible(when: condition)
            .attachedToPreviousRow()
    }

    private func antialiasingRecommendation(font fontSetting: SettingReference) -> SettingsNode {
        .label(LocalizedStringResource("Settings.Profiles.Text.AntialiasingRecommended",
                                       defaultValue: "Anti-aliasing is recommended for this font.",
                                       comment: "Shown under the anti-aliasing checkbox when the font is meant to be anti-aliased"))
            .visible(when: .custom(name: "\(fontSetting.name) wants anti-aliasing", reads: [fontSetting]) { context in
                Self.font(fontSetting, in: context)?.futureShouldAntialias() ?? false
            })
            .attachedToPreviousRow()
    }

    /// Opens the list of fonts for particular ranges of characters, and stores it if the user
    /// clicks OK.
    private static func manageSpecialExceptions(_ context: SettingsNodeContext) {
        let setting = SettingReference(ProfileKey<String>.specialFontConfig)
        guard let window = context.window else {
            DLog("No window for special exceptions")
            return
        }
        let controller = SpecialExceptionsWindowController.create(configString: context.value(of: setting) as? String)
        guard let sheet = controller.window else {
            return
        }
        window.beginSheet(sheet) { [weak context] response in
            guard response == .OK, let context else {
                return
            }
            DLog("Store special exceptions")
            context.set(controller.configString, for: setting)
        }
    }
}
