//
//  ProfilesColorsPage.swift
//  iTerm2
//
//  Settings › Profiles › Colors, in the new Settings window. (The classic window keeps its own
//  pane, ProfilesColorsPreferencesViewController.) With “Use separate colors for light and dark
//  mode” on, the colors and their switches have a light and a dark variant (appearanceVariants),
//  and Editing chooses which one the page shows; the page context stores the variant.
//

import AppKit

final class ProfilesColorsPage: SettingsPage {
    static let identifier = "profiles.colors"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.Colors",
                                               defaultValue: "Colors",
                                               comment: "Title of Profiles › Colors in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    /// The 16 ANSI colors: normal then bright.
    static let ansiKeys: [ProfileKey<[String: Any]>] = [
        .ansi0Color, .ansi1Color, .ansi2Color, .ansi3Color, .ansi4Color, .ansi5Color, .ansi6Color, .ansi7Color,
        .ansi8Color, .ansi9Color, .ansi10Color, .ansi11Color, .ansi12Color, .ansi13Color, .ansi14Color, .ansi15Color,
    ]

    func define() -> [SettingsNode] {
        let terminal = SettingsCondition.profileType(.terminal)
        return [
            modes,
            presets.visible(when: terminal),
            defaults.visible(when: terminal),
            cursor.visible(when: terminal),
            text.visible(when: terminal),
            selection.visible(when: terminal),
            ansi.visible(when: terminal),
            .section(LocalizedStringResource("Settings.Profiles.Colors.Interface",
                                             defaultValue: "Interface",
                                             comment: "Header of the colors of parts of the window around the terminal: a session's tab and the border of the focused pane"), [
                .checkbox(LocalizedStringResource("Settings.Profiles.Colors.UseTabColor",
                                                  defaultValue: "Use custom tab color",
                                                  comment: "Checkbox: whether a profile's sessions color their tabs"),
                          .useTabColor)
                    .appearanceVariants()
                    .inlineRefinement(well(.tabColor)),
                .checkbox(LocalizedStringResource("Settings.Profiles.Colors.UseActivePaneBorder",
                                                  defaultValue: "Border around active pane",
                                                  comment: "Checkbox: whether the focused split pane has a colored border"),
                          .useActivePaneBorder)
                    .appearanceVariants()
                    .inlineRefinement(well(.activePaneBorderColor)),
            ]),
        ]
    }

    /// A color well for a color with light and dark variants.
    private func well(_ key: ProfileKey<[String: Any]>) -> SettingsNode {
        .colorWell(key).appearanceVariants()
    }

    private var usesSeparateColors: SettingsCondition {
        .setting(.useSeparateColorsForLightAndDarkMode, .isOn)
    }

    /// Whether the app's theme picks light or dark mode itself, ignoring the system's.
    private static func themeForces(dark: Bool) -> SettingsCondition {
        let styles: [iTermPreferencesTabStyle] = dark ? [.TAB_STYLE_DARK, .TAB_STYLE_DARK_HIGH_CONTRAST]
                                                      : [.TAB_STYLE_LIGHT, .TAB_STYLE_LIGHT_HIGH_CONTRAST]
        return .setting(.tabStyleWithAutomaticOption, .oneOf(styles.map { Int($0.rawValue) }))
    }

    private var modes: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Colors.Modes",
                                         defaultValue: "Modes",
                                         comment: "Header of the settings about separate colors for light and dark mode"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Colors.UseSeparateColors",
                                              defaultValue: "Use separate colors for light and dark mode",
                                              comment: "Checkbox: whether a profile has one set of colors for light mode and another for dark mode"),
                      .useSeparateColorsForLightAndDarkMode),
            .row(LocalizedStringResource("Settings.Profiles.Colors.Editing",
                                         defaultValue: "Editing:",
                                         comment: "Label for a menu choosing whether the page shows a profile's light mode or dark mode colors"),
                 .popup(synthetic: "colors.editedMode", .fixed([
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Colors.LightMode",
                                                                                 defaultValue: "Light Mode",
                                                                                 comment: "Menu item: show and edit a profile's light mode colors")),
                                       value: .tag(0))),
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Colors.DarkMode",
                                                                                 defaultValue: "Dark Mode",
                                                                                 comment: "Menu item: show and edit a profile's dark mode colors")),
                                       value: .tag(1))),
                 ]), style: .segmented, get: { context in
                     (context as? PageContext)?.editedAppearance == .dark ? 1 : 0
                 }, set: { context, tag in
                     (context as? PageContext)?.editedAppearance = tag == 1 ? .dark : .light
                 }))
                .enabled(when: usesSeparateColors),
            .label(computed: {
                String(localized: "Settings.Profiles.Colors.ThemeForcesLightModeIn",
                       defaultValue: "Your theme always uses light mode, so the dark mode colors won’t be used unless you change the theme. You can change it in “\(SettingsPathReference.theme.pathInNewWindow)”.",
                       comment: "Warning shown in profile color settings when the app theme is set to a light theme, which overrides the system appearance. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”).")
            })
                .visible(when: usesSeparateColors && Self.themeForces(dark: false)),
            .label(computed: {
                String(localized: "Settings.Profiles.Colors.ThemeForcesDarkModeIn",
                       defaultValue: "Your theme always uses dark mode, so the light mode colors won’t be used unless you change the theme. You can change it in “\(SettingsPathReference.theme.pathInNewWindow)”.",
                       comment: "Warning shown in profile color settings when the app theme is set to a dark theme, which overrides the system appearance. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”).")
            })
                .visible(when: usesSeparateColors && Self.themeForces(dark: true)),
        ])
    }

    private var defaults: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Colors.Defaults",
                                         defaultValue: "Defaults",
                                         comment: "Header of a profile's default text colors (foreground and background)"), [
            .row(LocalizedStringResource("Settings.Profiles.Colors.Foreground",
                                         defaultValue: "Foreground",
                                         comment: "Label for a foreground (text) color"),
                 well(.foregroundColor)
                .searchKeywords([
                    LocalizedStringResource("Settings.Search.Colors.Defaults", defaultValue: "Defaults", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                ])),
            .row(LocalizedStringResource("Settings.Profiles.Colors.Background",
                                         defaultValue: "Background",
                                         comment: "Label for a background color"),
                 well(.backgroundColor)),
            .checkbox(LocalizedStringResource("Settings.Profiles.Colors.HDRText",
                                              defaultValue: "HDR text in focused pane",
                                              comment: "Checkbox: whether text in the focused pane is drawn brighter than normal white on an HDR display"),
                      .hdrText)
                .appearanceVariants()
                .toolTip(LocalizedStringResource("Settings.Profiles.Colors.HDRTextToolTip",
                                                 defaultValue: "When enabled, and when the current display can use HDR (High Dynamic Range), text in the focused pane is drawn brighter than any white that normally appears in an application. Only applies over a dark background.",
                                                 comment: "Tooltip of the HDR text checkbox"))
                .refinedBy([
                    .row(LocalizedStringResource("Settings.Profiles.Colors.Brightness",
                                                 defaultValue: "Brightness:",
                                                 comment: "Label for a slider choosing how bright HDR text or the HDR cursor is"),
                         .slider(.hdrTextBrightness, range: 1.5...16)
                            .sliderLabels(LocalizedStringResource("Settings.Profiles.Colors.SliderDimmer", defaultValue: "Dimmer", comment: "Left end of an HDR brightness slider"),
                                          LocalizedStringResource("Settings.Profiles.Colors.SliderBrighter", defaultValue: "Brighter", comment: "Right end of an HDR brightness slider"))
                            .appearanceVariants()
                            .displayName(LocalizedStringResource("Settings.Profiles.Colors.HDRTextBrightness",
                                                                 defaultValue: "HDR text brightness",
                                                                 comment: "Name of the HDR text brightness setting in Settings search results"))
                            .toolTip(LocalizedStringResource("Settings.Profiles.Colors.HDRTextBrightnessToolTip",
                                                             defaultValue: "Brightness of HDR text, as a multiple of normal white. Dim colors get brighter by the same factor. The display shows at most what its HDR headroom allows.",
                                                             comment: "Tooltip of the HDR text brightness slider"))),
                ]),
        ])
    }

    private var cursor: SettingsNode {
        // Context-aware cursor color decides a box cursor's colors itself.
        let colorsChosen = SettingsCondition.not(.setting(.smartCursorColor, .isOn) &&
                                                 .setting(.cursorType, .equals(ITermCursorType.CURSOR_BOX.rawValue)))
        return .section(LocalizedStringResource("Settings.Profiles.Colors.Cursor",
                                                defaultValue: "Cursor",
                                                comment: "Header of a profile's cursor colors"), [
            // Foreground first, as in Defaults.
            .row(LocalizedStringResource("Settings.Profiles.Colors.Foreground",
                                         defaultValue: "Foreground",
                                         comment: "Label for a foreground (text) color"),
                 well(.cursorTextColor))
                .enabled(when: colorsChosen),
            .row(LocalizedStringResource("Settings.Profiles.Colors.Background",
                                         defaultValue: "Background",
                                         comment: "Label for a background color"),
                 well(.cursorColor)
                .searchKeywords([
                    LocalizedStringResource("Settings.Search.Colors.Cursor", defaultValue: "Cursor", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                ]))
                .enabled(when: colorsChosen),
            .checkbox(LocalizedStringResource("Settings.Profiles.Colors.SmartCursorColor",
                                              defaultValue: "Context-aware cursor color (affects box cursor only)",
                                              comment: "Checkbox: whether a box cursor's colors are chosen to stand out from the text around it"),
                      .smartCursorColor)
                .appearanceVariants(),
            .row(LocalizedStringResource("Settings.Profiles.Colors.CursorBoost",
                                         defaultValue: "Cursor Boost:",
                                         comment: "Label for a slider that dims every color except the cursor's"),
                 .slider(.cursorBoost, range: 0...0.8)
                    .sliderLabels(LocalizedStringResource("Settings.Profiles.Colors.SliderNone", defaultValue: "None", comment: "Left end of a slider whose least value has no effect (cursor boost, minimum contrast)"),
                                  LocalizedStringResource("Settings.Profiles.Colors.SliderMaximum", defaultValue: "Maximum", comment: "Right end of a slider at its strongest effect (cursor boost, minimum contrast)"))
                    .appearanceVariants()
                    .toolTip(LocalizedStringResource("Settings.Profiles.Colors.CursorBoostToolTip",
                                                     defaultValue: "This dims all colors except that of the cursor. A pure white cursor with Smart Cursor Color off is recommended when using cursor boost.",
                                                     comment: "Tooltip of the cursor boost slider"))),
            .checkbox(LocalizedStringResource("Settings.Profiles.Colors.HDRCursor",
                                              defaultValue: "Use HDR cursor when available",
                                              comment: "Checkbox: whether the cursor is drawn brighter than normal white on an HDR display"),
                      .hdrCursor)
                .appearanceVariants()
                .toolTip(LocalizedStringResource("Settings.Profiles.Colors.HDRCursorToolTip",
                                                 defaultValue: "When enabled, and when the current display can use HDR (High Dynamic Range), the cursor is drawn at maximum brightness white, brighter than any white that normally appears in an application.",
                                                 comment: "Tooltip of the HDR cursor checkbox"))
                .refinedBy([
                    .row(LocalizedStringResource("Settings.Profiles.Colors.Brightness",
                                                 defaultValue: "Brightness:",
                                                 comment: "Label for a slider choosing how bright HDR text or the HDR cursor is"),
                         .slider(.hdrCursorBrightness, range: 2...16)
                            .sliderLabels(LocalizedStringResource("Settings.Profiles.Colors.SliderDimmer", defaultValue: "Dimmer", comment: "Left end of an HDR brightness slider"),
                                          LocalizedStringResource("Settings.Profiles.Colors.SliderBrighter", defaultValue: "Brighter", comment: "Right end of an HDR brightness slider"))
                            .appearanceVariants()
                            .displayName(LocalizedStringResource("Settings.Profiles.Colors.HDRCursorBrightness",
                                                                 defaultValue: "HDR cursor brightness",
                                                                 comment: "Name of the HDR cursor brightness setting in Settings search results"))
                            .toolTip(LocalizedStringResource("Settings.Profiles.Colors.HDRCursorBrightnessToolTip",
                                                             defaultValue: "Peak brightness of the HDR cursor, as a multiple of normal white. The display shows at most what its current HDR headroom allows, so higher values may look the same.",
                                                             comment: "Tooltip of the HDR cursor brightness slider"))),
                ]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Colors.UseCursorGuide",
                                              defaultValue: "Use cursor guide",
                                              comment: "Checkbox: whether a translucent bar highlights the cursor's line"),
                      .useCursorGuide)
                .appearanceVariants()
                .inlineRefinement(well(.cursorGuideColor).alphaAllowed()),
            .row(LocalizedStringResource("Settings.Profiles.Colors.IMECursor",
                                         defaultValue: "Input Method Editor:",
                                         comment: "Label for the cursor color while typing with an input method (such as for Chinese or Japanese)"),
                 well(.imeCursorColor).alphaAllowed()),
        ])
    }

    private var text: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Colors.Text",
                                         defaultValue: "Text",
                                         comment: "Header of settings about how text is colored"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Colors.BrightenBoldText",
                                              defaultValue: "Use bright version of ANSI colors for bold text",
                                              comment: "Checkbox: whether bold text in one of the 8 normal ANSI colors is drawn in its bright version"),
                      .brightenBoldText)
                .appearanceVariants()
                .displayName(LocalizedStringResource("Settings.Profiles.Colors.BrightenBoldTextName",
                                                     defaultValue: "Brighten bold text",
                                                     comment: "Name of the setting that brightens bold text, in Settings search results"))
                .toolTip(LocalizedStringResource("Settings.Profiles.Colors.BrightenBoldTextToolTip",
                                                 defaultValue: "Brightens text for “normal” ANSI colors. Does not affect “bright” ANSI colors, 8-bit colors, 24-bit colors, or the default foreground color.",
                                                 comment: "Tooltip of the checkbox that brightens bold text")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Colors.UseBoldColor",
                                              defaultValue: "Use custom color for bold text",
                                              comment: "Checkbox: whether bold text has a color of its own"),
                      .useBrightBold)
                .appearanceVariants()
                .toolTip(LocalizedStringResource("Settings.Profiles.Colors.UseBoldColorToolTip",
                                                 defaultValue: "Enables the specified color for bold text. Also has the side-effect of using the bright version of ANSI colors for bold text in a “normal” ANSI color.",
                                                 comment: "Tooltip of the checkbox for a custom bold text color"))
                .inlineRefinement(well(.boldColor)),
            .checkbox(LocalizedStringResource("Settings.Profiles.Colors.UseUnderlineColor",
                                              defaultValue: "Use custom underline color",
                                              comment: "Checkbox: whether underlines have a color of their own"),
                      .useUnderlineColor)
                .appearanceVariants()
                .inlineRefinement(well(.underlineColor)),
            .row(LocalizedStringResource("Settings.Profiles.Colors.Links",
                                         defaultValue: "Links:",
                                         comment: "Label for the color of links (URLs)"),
                 well(.linkColor)),
            .checkbox(LocalizedStringResource("Settings.Profiles.Colors.UseThemeMarkColors",
                                              defaultValue: "Use ANSI colors for mark indicators",
                                              comment: "Checkbox: whether the indicators beside marked lines use the profile's ANSI red, yellow and blue"),
                      .useThemeMarkColors)
                .toolTip(LocalizedStringResource("Settings.Profiles.Colors.UseThemeMarkColorsToolTip",
                                                 defaultValue: "When enabled, ANSI red, yellow, and blue colors are used by mark indicators. Otherwise, the hardcoded default colors are used.",
                                                 comment: "Tooltip of the checkbox for mark indicator colors")),
            .row(LocalizedStringResource("Settings.Profiles.Colors.FaintText",
                                         defaultValue: "Faint text:",
                                         comment: "Label for a slider choosing how faint (dim) text is"),
                 .slider(.faintTextAlpha, range: 0.1...1)
                    .sliderLabels(LocalizedStringResource("Settings.Profiles.Colors.SliderTransparent", defaultValue: "Transparent", comment: "Left end of the faint text slider: faint text is nearly invisible"),
                                  LocalizedStringResource("Settings.Profiles.Colors.SliderOpaque", defaultValue: "Opaque", comment: "Right end of the faint text slider: faint text is as opaque as normal text"))
                    .appearanceVariants()
                    .toolTip(LocalizedStringResource("Settings.Profiles.Colors.FaintTextToolTip",
                                                     defaultValue: "Controls the opacity of faint (dim) text produced by SGR 2. Lower values make faint text fade further toward the background; at 1, it has no effect.",
                                                     comment: "Tooltip of the faint text slider. SGR 2 is the escape sequence for faint text."))),
            .row(LocalizedStringResource("Settings.Profiles.Colors.MinimumContrast",
                                         defaultValue: "Minimum Contrast:",
                                         comment: "Label for a slider that moves text colors toward black or white when they're too close to the background"),
                 .slider(.minimumContrast, range: 0...1)
                    .sliderLabels(LocalizedStringResource("Settings.Profiles.Colors.SliderNone", defaultValue: "None", comment: "Left end of a slider whose least value has no effect (cursor boost, minimum contrast)"),
                                  LocalizedStringResource("Settings.Profiles.Colors.SliderMaximum", defaultValue: "Maximum", comment: "Right end of a slider at its strongest effect (cursor boost, minimum contrast)"))
                    .appearanceVariants()
                    .toolTip(LocalizedStringResource("Settings.Profiles.Colors.MinimumContrastToolTip",
                                                     defaultValue: "This boosts the contrast of text when its color is close to that of the background color by moving the text color towards black or white.",
                                                     comment: "Tooltip of the minimum contrast slider"))),
            .label(LocalizedStringResource("Settings.Profiles.Colors.BlackAndWhiteOnly",
                                           defaultValue: "⚠️ Black & White Text Only",
                                           comment: "Shown when the minimum contrast slider is near its maximum, where text can only be black or white"))
                .visible(when: .setting(.minimumContrast, .greaterThan(0.97 - 0.000_1))),
            .row(LocalizedStringResource("Settings.Profiles.Colors.Badge",
                                         defaultValue: "Badge:",
                                         comment: "Label for the color of the badge, text drawn large in the corner of a session"),
                 well(.badgeColor).alphaAllowed()),
        ])
    }

    private var selection: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Colors.Selection",
                                         defaultValue: "Selection",
                                         comment: "Header of the colors of selected text"), [
            .row(LocalizedStringResource("Settings.Profiles.Colors.Background",
                                         defaultValue: "Background",
                                         comment: "Label for a background color"),
                 well(.selectionColor)
                .searchKeywords([
                    LocalizedStringResource("Settings.Search.Colors.Selection", defaultValue: "Selection", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                ])),
            .checkbox(LocalizedStringResource("Settings.Profiles.Colors.UseSelectedTextColor",
                                              defaultValue: "Use custom color for selected text",
                                              comment: "Checkbox: whether selected text has a color of its own"),
                      .useSelectedTextColor)
                .appearanceVariants()
                .inlineRefinement(well(.selectedTextColor)),
            .row(LocalizedStringResource("Settings.Profiles.Colors.SearchResults",
                                         defaultValue: "Search results:",
                                         comment: "Label for the background color of text found by Find"),
                 well(.matchBackgroundColor)),
        ])
    }

    private var ansi: SettingsNode {
        let names = [
            LocalizedStringResource("Settings.Profiles.Colors.Black", defaultValue: "Black", comment: "Name of the ANSI color black"),
            LocalizedStringResource("Settings.Profiles.Colors.Red", defaultValue: "Red", comment: "Name of the ANSI color red"),
            LocalizedStringResource("Settings.Profiles.Colors.Green", defaultValue: "Green", comment: "Name of the ANSI color green"),
            LocalizedStringResource("Settings.Profiles.Colors.Yellow", defaultValue: "Yellow", comment: "Name of the ANSI color yellow"),
            LocalizedStringResource("Settings.Profiles.Colors.Blue", defaultValue: "Blue", comment: "Name of the ANSI color blue"),
            LocalizedStringResource("Settings.Profiles.Colors.Magenta", defaultValue: "Magenta", comment: "Name of the ANSI color magenta"),
            LocalizedStringResource("Settings.Profiles.Colors.Cyan", defaultValue: "Cyan", comment: "Name of the ANSI color cyan"),
            LocalizedStringResource("Settings.Profiles.Colors.White", defaultValue: "White", comment: "Name of the ANSI color white"),
        ]
        let normal = LocalizedStringResource("Settings.Profiles.Colors.Normal",
                                             defaultValue: "Normal",
                                             comment: "Header of the column of the 8 normal ANSI colors")
        let bright = LocalizedStringResource("Settings.Profiles.Colors.Bright",
                                             defaultValue: "Bright",
                                             comment: "Header of the column of the 8 bright ANSI colors")
        let rows: [SettingsNode] = names.enumerated().map { index, name in
            .row(name, [
                well(Self.ansiKeys[index]).toolTip(normal),
                well(Self.ansiKeys[index + 8]).toolTip(bright),
            ])
        }
        let ansiSettings = Self.ansiKeys.map { SettingReference($0) }
        return .section(LocalizedStringResource("Settings.Profiles.Colors.ANSIColors",
                                                defaultValue: "ANSI Colors",
                                                comment: "Header of the 16 ANSI colors"),
            [.custom(id: "colors.ansiHeader") { _ in
                AnsiColumnHeader(titles: [String(localized: normal), String(localized: bright)])
            }] + rows)
            // The hue and chroma chart, at the right of the grid.
            .beside(.custom(id: "colors.hueVisualization", edits: ansiSettings) { context in
                HueVisualizationRow(context: context, keys: ansiSettings)
            }
            .appearanceVariants())
            // As wide as the box, under the chart too.
            .belowBeside([harmonize])
            // A grid of colors, not a list.
            .hidesRowSeparators()
    }

    /// Loading a preset into the profile, and the other things to do with presets.
    private var presets: SettingsNode {
        func command(_ title: LocalizedStringResource, id: String,
                     _ perform: @escaping @MainActor (ColorPresetCommands, NSWindow?) -> Void) -> SettingsNode {
            .button(title, id: id) { context in
                // Buttons act on the main thread.
                MainActor.assumeIsolated {
                    perform(ColorPresetCommands(context: context), context.window)
                }
            }
        }
        return .section(LocalizedStringResource("Settings.Profiles.Colors.ColorPresets",
                                                defaultValue: "Color Presets",
                                                comment: "Header of settings about color presets (named sets of colors)"), [
            .row(LocalizedStringResource("Settings.Profiles.Colors.LoadPreset",
                                         defaultValue: "Load Preset:",
                                         comment: "Label for a menu of color presets to apply to a profile"),
                 .custom(id: "colors.presets") { context in
                     ColorPresetsButton(context: context)
                 }
                 .searchDocument(LocalizedStringResource("Settings.Search.Colors.ColorPresets", defaultValue: "Color presets", comment: "Name of a setting or control in Settings search results, from what the classic Settings window called it."))),
            .buttons([
                command(LocalizedStringResource("Settings.Profiles.Colors.ImportPresets",
                                                defaultValue: "Import…",
                                                comment: "Button that adds color presets from .itermcolors files"),
                        id: "colors.importPresets") { $0.importPresets(window: $1) },
                command(LocalizedStringResource("Settings.Profiles.Colors.ExportPreset",
                                                defaultValue: "Export…",
                                                comment: "Button that saves the profile's colors to an .itermcolors file"),
                        id: "colors.exportPreset") { $0.exportPreset(window: $1) },
                command(LocalizedStringResource("Settings.Profiles.Colors.SavePresetAs",
                                                defaultValue: "Save As…",
                                                comment: "Button that saves the profile's colors as a named color preset"),
                        id: "colors.savePreset") { $0.savePreset(window: $1) },
                command(LocalizedStringResource("Settings.Profiles.Colors.DeletePreset",
                                                defaultValue: "Delete…",
                                                comment: "Button that deletes a color preset the user imported or saved"),
                        id: "colors.deletePreset") { $0.deletePreset(window: $1) },
            ]),
            .buttons([
                command(LocalizedStringResource("Settings.Profiles.Colors.VisitGallery",
                                                defaultValue: "Visit Online Gallery",
                                                comment: "Button that opens the web page of color presets to download"),
                        id: "colors.visitGallery") { $0.visitGallery(window: $1) },
            ]),
        ])
    }

    /// Under the ANSI colors' grid.
    private var harmonize: SettingsNode {
        .checkbox(LocalizedStringResource("Settings.Profiles.Colors.Harmonize256",
                                                  defaultValue: "Select 8-bit colors to match ANSI colors",
                                                  comment: "Checkbox: whether the 256-color palette is chosen to go with the profile's ANSI colors"),
                          .harmonize256Colors)
                    .appearanceVariants()
                    .toolTip(LocalizedStringResource("Settings.Profiles.Colors.Harmonize256ToolTip",
                                                     defaultValue: "When enabled the 256-color mode colors (aside from the 16 ANSI colors) will be selected to visually match well with the 8 “normal” ANSI colors. Otherwise, the standard RGB cube is used. Changes to this setting take effect when new sessions are created or existing sessions are reset.",
                                                     comment: "Tooltip of the checkbox that harmonizes the 256-color palette"))
    }

    // MARK: - Lifecycle

    /// Sessions stop dimming inactive panes while the colors are being edited, so they can be
    /// seen as they are.
    func pageWillAppear(context: PageContext) {
        NotificationCenter.default.post(name: NSNotification.Name(iTermColorPreferencesDidAppear), object: nil)
    }

    func pageWillDisappear(context: PageContext) {
        NotificationCenter.default.post(name: NSNotification.Name(iTermColorPreferencesDidDisappear), object: nil)
    }
}
