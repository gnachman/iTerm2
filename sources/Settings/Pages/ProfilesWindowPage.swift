//
//  ProfilesWindowPage.swift
//  iTerm2
//
//  Settings › Profiles › Window, in the new Settings window. (The classic window keeps its own
//  pane, ProfilesWindowPreferencesViewController.) Transparency and the background image are for
//  terminal profiles; Edit Session leaves out the settings for new windows and tabs, which a
//  session's own profile doesn't use.
//

import AppKit

final class ProfilesWindowPage: SettingsPage {
    static let identifier = "profiles.window"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.Window",
                                               defaultValue: "Window",
                                               comment: "Title of Profiles › Window in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        [transparency, backgroundImage, newWindows, newTabs]
    }

    // MARK: - Transparency

    private var transparency: SettingsNode {
        let transparent = SettingsCondition.setting(.transparency, .greaterThan(0.0))
        let blurRadius = SettingReference(ProfileKey<Double>.blurRadius)
        let blur = SettingReference(ProfileKey<Bool>.blur)
        return .section(LocalizedStringResource("Settings.Profiles.Window.Transparency",
                                                defaultValue: "Transparency",
                                                comment: "Header of settings about the window's transparency and blur"), [
            .row(LocalizedStringResource("Settings.Profiles.Window.TransparencyLabel",
                                         defaultValue: "Transparency:",
                                         comment: "Label for a slider from opaque to transparent"),
                 .slider(.transparency, range: 0...1)
                    .sliderLabels(LocalizedStringResource("Settings.Profiles.Window.SliderOpaque", defaultValue: "Opaque", comment: "Left end of the transparency slider"),
                                  LocalizedStringResource("Settings.Profiles.Window.SliderTransparent", defaultValue: "Transparent", comment: "Right end of the transparency slider"))),
            .label(LocalizedStringResource("Settings.Profiles.Window.TransparencyOverride",
                                           defaultValue: "View › Use Transparency can override this setting temporarily per window.",
                                           comment: "Note under the transparency slider about the menu item that turns transparency off and on in one window"))
                .visible(when: transparent)
                .attachedToPreviousRow(),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.KeepBackgroundColorsOpaque",
                                              defaultValue: "Keep background colors opaque",
                                              comment: "Checkbox: only the default background color is transparent; text with another background color stays opaque"),
                      .onlyTheDefaultBGColorUsesTransparency)
                .enabled(when: transparent),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.Blur",
                                              defaultValue: "Blur content behind the window",
                                              comment: "Checkbox: whether what's behind a transparent window is blurred"),
                      .blur)
                .enabled(when: transparent)
                .refinedBy([
                    .row(LocalizedStringResource("Settings.Profiles.Window.BlurRadius",
                                                 defaultValue: "Blur radius:",
                                                 comment: "Label for a slider from a small to a large blur radius"),
                         .slider(.blurRadius, range: 0...Double(iTermMaxBlurRadius()))
                            .sliderLabels(LocalizedStringResource("Settings.Profiles.Window.SliderSmallRadius", defaultValue: "Small Radius", comment: "Left end of the blur radius slider"),
                                          LocalizedStringResource("Settings.Profiles.Window.SliderLargeRadius", defaultValue: "Large Radius", comment: "Right end of the blur radius slider"))),
                    .label(LocalizedStringResource("Settings.Profiles.Window.LargeBlurWarning",
                                                   defaultValue: "⚠️ Large radius may reduce performance",
                                                   comment: "Shown when the blur radius is large enough to slow drawing"))
                        // It gets slow around this point on some machines (circa 2017).
                        .visible(when: .custom(name: "large blur radius", reads: [blur, blurRadius]) { context in
                            (context.value(of: blur) as? Bool) == true &&
                                (SettingsValueConversion.convert(context.value(of: blurRadius), to: Double.self) ?? 0) > 26
                        })
                        .attachedToPreviousRow(),
                ]),
        ]).visible(when: .profileType(.terminal))
    }

    // MARK: - Background image

    private var backgroundImage: SettingsNode {
        let folder = SettingsCondition.setting(.backgroundImageSourceMode,
                                               .equals(Int(iTermBackgroundImageSourceMode.folderRotation.rawValue)))
        let hasImage = SettingsCondition.custom(name: "has a background image",
                                                reads: Set(BackgroundImageSettings.edited)) { context in
            BackgroundImageSettings.path(in: context)?.isEmpty == false
        }
        let minimumInterval = Int(iTermBackgroundImageRotationManager.minimumInterval)
        return .section(LocalizedStringResource("Settings.Profiles.Window.BackgroundImage",
                                                defaultValue: "Background Image",
                                                comment: "Header of settings about the image behind the text"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.UseBackgroundImage",
                                              defaultValue: "Use background image",
                                              comment: "Checkbox: whether an image is drawn behind the text. Turning it on asks for an image or folder."),
                      synthetic: "window.useBackgroundImage",
                      get: { context in
                          BackgroundImageSettings.path(in: context)?.isEmpty == false
                      },
                      set: { context, on in
                          if on {
                              BackgroundImageSettings.choose(in: context)
                          } else {
                              BackgroundImageSettings.remove(in: context)
                          }
                      })
                .edits(BackgroundImageSettings.edited),
            .row(LocalizedStringResource("Settings.Profiles.Window.BackgroundImageSource",
                                         defaultValue: "Source:",
                                         comment: "Label for a choice between one background image and a folder of images to rotate through"),
                 .popup(.backgroundImageSourceMode, [
                    .item(LocalizedStringResource("Settings.Profiles.Window.SingleImage",
                                                  defaultValue: "Single Image",
                                                  comment: "Background image source: one image"),
                          tag: Int(iTermBackgroundImageSourceMode.singleImage.rawValue)),
                    .item(LocalizedStringResource("Settings.Profiles.Window.FolderRotation",
                                                  defaultValue: "Folder Rotation",
                                                  comment: "Background image source: the images in a folder, shown in turn"),
                          tag: Int(iTermBackgroundImageSourceMode.folderRotation.rawValue)),
                 ], style: .segmented))
                // Choosing an image or folder sets the source; it means nothing without one.
                .enabled(when: hasImage),
            .custom(id: "window.backgroundImagePreview", edits: BackgroundImageSettings.edited) { context in
                BackgroundImagePreview(context: context)
            },
            .row(LocalizedStringResource("Settings.Profiles.Window.ImagePath",
                                         defaultValue: "Image:",
                                         comment: "Label for the path of the background image"),
                 .textField(.backgroundImageLocation,
                            placeholder: LocalizedStringResource("Settings.Profiles.Window.ImagePathPlaceholder",
                                                                 defaultValue: "Path (Interpolated String)",
                                                                 comment: "Placeholder of the background image path, which can include variables")))
                .visible(when: !folder),
            .row(LocalizedStringResource("Settings.Profiles.Window.FolderPath",
                                         defaultValue: "Folder:",
                                         comment: "Label for the path of a folder of background images to rotate through"),
                 .textField(.backgroundImageFolderLocation,
                            placeholder: LocalizedStringResource("Settings.Profiles.Window.FolderPathPlaceholder",
                                                                 defaultValue: "Folder path",
                                                                 comment: "Placeholder of the path of a folder of background images")))
                .visible(when: folder),
            .row(LocalizedStringResource("Settings.Profiles.Window.RotationInterval",
                                         defaultValue: "Rotation interval (seconds):",
                                         comment: "Label for how many seconds each image in a folder of background images is shown"),
                 .textField(.backgroundImageFolderInterval, range: minimumInterval...Int(Int32.max)))
                .visible(when: folder),
            .row(LocalizedStringResource("Settings.Profiles.Window.ScalingMode",
                                         defaultValue: "Scaling mode:",
                                         comment: "Label for how the background image fits the window"),
                 .popup(.backgroundImageMode, [
                    .item(LocalizedStringResource("Settings.Profiles.Window.Stretch",
                                                  defaultValue: "Stretch",
                                                  comment: "Background image scaling: stretched to the window's shape"),
                          tag: Int(iTermBackgroundImageMode.stretch.rawValue)),
                    .item(LocalizedStringResource("Settings.Profiles.Window.Tile",
                                                  defaultValue: "Tile",
                                                  comment: "Background image scaling: repeated at its own size"),
                          tag: Int(iTermBackgroundImageMode.tile.rawValue)),
                    .item(LocalizedStringResource("Settings.Profiles.Window.ScaleToFill",
                                                  defaultValue: "Scale to Fill",
                                                  comment: "Background image scaling: covers the window, cropped to fit"),
                          tag: Int(iTermBackgroundImageMode.scaleAspectFill.rawValue)),
                    .item(LocalizedStringResource("Settings.Profiles.Window.ScaleToFit",
                                                  defaultValue: "Scale to Fit",
                                                  comment: "Background image scaling: fits inside the window, letterboxed"),
                          tag: Int(iTermBackgroundImageMode.scaleAspectFit.rawValue)),
                 ]))
                .enabled(when: hasImage),
            .row(LocalizedStringResource("Settings.Profiles.Window.Blending",
                                         defaultValue: "Blending:",
                                         comment: "Label for a slider from the background color to the background image"),
                 .slider(.blend, range: 0...1)
                    .sliderLabels(LocalizedStringResource("Settings.Profiles.Window.SliderBackgroundColor", defaultValue: "Background Color", comment: "Left end of the background image blending slider: only the background color shows"),
                                  LocalizedStringResource("Settings.Profiles.Window.SliderImage", defaultValue: "Image", comment: "Right end of the background image blending slider: only the image shows")))
                .enabled(when: hasImage)
                .toolTip(LocalizedStringResource("Settings.Profiles.Window.BlendingToolTip",
                                                 defaultValue: "At 0%, only the background color shows. At 100%, only the image shows.",
                                                 comment: "Tooltip of the background image blending slider")),
        ]).visible(when: .profileType(.terminal))
    }

    // MARK: - New windows

    private var newWindows: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Window.NewWindows",
                                         defaultValue: "New Windows",
                                         comment: "Header of settings for windows opened with this profile"), [
            .row(LocalizedStringResource("Settings.Profiles.Window.Style",
                                         defaultValue: "Style:",
                                         comment: "Label for the kind of window: normal, full screen, at an edge of the screen, and so on"),
                 .popup(synthetic: "window.style", .fixed(Self.styles),
                        get: { WindowSizeSettings.shownStyle(in: $0) },
                        set: { context, style in
                            WindowSizeSettings.store(style: style,
                                                     widthAsPercentage: WindowSizeSettings.usesPercentage(.width, in: context),
                                                     heightAsPercentage: WindowSizeSettings.usesPercentage(.height, in: context),
                                                     in: context)
                        })
                    .edits(WindowSizeSettings.edited)
                    .displayName(LocalizedStringResource("Settings.Profiles.Window.StyleName",
                                                         defaultValue: "Window style for new windows",
                                                         comment: "Name of the window style setting in Settings search results"))),
            .terminalOnly([
                .row(LocalizedStringResource("Settings.Profiles.Window.Size",
                                             defaultValue: "Size:",
                                             comment: "Label for a new window's size, in cells or as a percentage of the screen"),
                     .custom(id: "window.size", edits: WindowSizeSettings.edited) { context in
                         ProfileWindowSizeControl(context: context)
                     }),
            ]),
            .browserOnly([
                .row(LocalizedStringResource("Settings.Profiles.Window.BrowserWidth",
                                             defaultValue: "Width (points):",
                                             comment: "Label for a new browser window's width in points"),
                     .textField(.widthInPoints, range: 1...iTermMaxInitialSessionSize)),
                .row(LocalizedStringResource("Settings.Profiles.Window.BrowserHeight",
                                             defaultValue: "Height (points):",
                                             comment: "Label for a new browser window's height in points"),
                     .textField(.heightInPoints, range: 1...iTermMaxInitialSessionSize)),
            ]),
            .row(LocalizedStringResource("Settings.Profiles.Window.Screen",
                                         defaultValue: "Screen:",
                                         comment: "Label for the display new windows open on"),
                 // A display that isn't connected shows as No Preference, as it behaves.
                 .popup(synthetic: "window.screen",
                        .lazy(rebuildOn: [NSApplication.didChangeScreenParametersNotification]) { _ in
                            Self.screens
                        },
                        get: { context in
                            let screen = SettingsValueConversion.convert(context.value(of: Self.screen), to: Int.self) ?? -1
                            return (-2..<NSScreen.screens.count).contains(screen) ? screen : -1
                        },
                        set: { context, screen in
                            context.set(screen, for: Self.screen)
                        })
                 .edits([Self.screen])
                 .displayName(LocalizedStringResource("Settings.Profiles.Window.ScreenName",
                                                      defaultValue: "Initial screen for new windows",
                                                      comment: "Name of the screen setting in Settings search results"))),
            .row(LocalizedStringResource("Settings.Profiles.Window.Space",
                                         defaultValue: "Space:",
                                         comment: "Label for the desktop (Space) new windows open in"),
                 .popup(.space, Self.spaces)
                    .onChange { context in
                        guard (SettingsValueConversion.convert(context.value(of: SettingReference(ProfileKey<Int>.space)),
                                                               to: Int.self) ?? 0) > 0 else {
                            return
                        }
                        Self.warnAboutSpaces(context)
                    }
                    .displayName(LocalizedStringResource("Settings.Profiles.Window.SpaceName",
                                                         defaultValue: "Initial desktop/space for new windows",
                                                         comment: "Name of the Space setting in Settings search results"))),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.HideAfterOpening",
                                              defaultValue: "Hide after opening",
                                              comment: "Checkbox: a new window with this profile is hidden as soon as it opens"),
                      .hideAfterOpening),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.LockSize",
                                              defaultValue: "Lock window size automatically",
                                              comment: "Checkbox: a new window's size is locked so programs can't resize it"),
                      .lockWindowSizeAutomatically),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.PreventTab",
                                              defaultValue: "Always open in a new window, never in a tab",
                                              comment: "Checkbox: this profile never opens as a tab in an existing window"),
                      .preventOpeningInATab),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.OpenToolbelt",
                                              defaultValue: "Open toolbelt",
                                              comment: "Checkbox: new windows show the toolbelt"),
                      .openToolbelt),
            .terminalOnly([
                .checkbox(LocalizedStringResource("Settings.Profiles.Window.InitialUseTransparency",
                                                  defaultValue: "Use transparency",
                                                  comment: "Checkbox: new windows start with transparency on (View › Use Transparency)"),
                          .initialUseTransparency),
            ]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.UseCustomWindowTitle",
                                              defaultValue: "Use custom window title",
                                              comment: "Checkbox: new windows have the title given here"),
                      .useCustomWindowTitle)
                .refinedBy([
                    .textField(.customWindowTitle,
                               placeholder: LocalizedStringResource("Settings.Profiles.Window.WindowTitlePlaceholder",
                                                                    defaultValue: "Window Title (Interpolated String)",
                                                                    comment: "Placeholder of the custom window title, which can include variables")),
                ]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.ShowRichTabContent",
                                              defaultValue: "Show rich tab content",
                                              comment: "Checkbox: tabs in new windows show several lines of information, such as the directory and the running job"),
                      .showRichTabContent)
                // A Set Profile Setting trigger changes only a session's own profile, which no
                // window follows, so it would do nothing.
                .hiddenFromActions()
                .inlineRefinement(
                    .button(LocalizedStringResource("Settings.Profiles.Window.EditRichTabContent",
                                                    defaultValue: "Configure…",
                                                    comment: "Button that opens the editor for the lines of information tabs show"),
                            id: "window.richTabContent") { context in
                        RichTabContentEditing.begin(in: context)
                    }
                    .edits(RichTabContentEditing.edited)),
        ]).visible(when: !.editingCurrentSession)
    }

    // MARK: - New tabs

    private var newTabs: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Window.NewTabs",
                                         defaultValue: "New Tabs",
                                         comment: "Header of settings for tabs opened with this profile"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.UseCustomTabTitle",
                                              defaultValue: "Use custom tab title",
                                              comment: "Checkbox: new tabs have the title given here"),
                      .useCustomTabTitle)
                .refinedBy([
                    .textField(.customTabTitle,
                               placeholder: LocalizedStringResource("Settings.Profiles.Window.TabTitlePlaceholder",
                                                                    defaultValue: "Tab Title (Interpolated String)",
                                                                    comment: "Placeholder of the custom tab title, which can include variables")),
                ]),
        ]).visible(when: !.editingCurrentSession)
    }

    // MARK: - Choices

    static let screen = SettingReference(ProfileKey<Int>.screen)

    /// The window styles offered. Edge styles are listed once; whether they're sized in cells or
    /// as a percentage of the screen is up to the size's units.
    static let styles: [SettingsPopupItem] = [
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleNormal", defaultValue: "Normal",
                                      comment: "Window style: an ordinary window"),
              tag: Int(iTermWindowType.WINDOW_TYPE_NORMAL.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleFullScreen", defaultValue: "Full Screen",
                                      comment: "Window style: full screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_TRADITIONAL_FULL_SCREEN.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleMaximized", defaultValue: "Maximized",
                                      comment: "Window style: fills the screen but isn't full screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_MAXIMIZED.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleNoTitleBar", defaultValue: "No Title Bar",
                                      comment: "Window style: an ordinary window without a title bar"),
              tag: Int(iTermWindowType.WINDOW_TYPE_NO_TITLE_BAR.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleCentered", defaultValue: "Centered",
                                      comment: "Window style: an ordinary window centered on the screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_CENTERED.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleCenteredNoTitleBar", defaultValue: "Centered, No Title Bar",
                                      comment: "Window style: centered on the screen, without a title bar"),
              tag: Int(iTermWindowType.WINDOW_TYPE_CENTERED_NO_TITLE_BAR.rawValue)),
        .separator,
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleBottom", defaultValue: "Bottom of Screen",
                                      comment: "Window style: attached to the bottom edge of the screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_BOTTOM_PERCENTAGE.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleTop", defaultValue: "Top of Screen",
                                      comment: "Window style: attached to the top edge of the screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_TOP_PERCENTAGE.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleLeft", defaultValue: "Left of Screen",
                                      comment: "Window style: attached to the left edge of the screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_LEFT_PERCENTAGE.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleRight", defaultValue: "Right of Screen",
                                      comment: "Window style: attached to the right edge of the screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_RIGHT_PERCENTAGE.rawValue)),
    ]

    /// The displays, by their position in NSScreen.screens (the main one first).
    static var screens: [SettingsPopupItem] {
        var items: [SettingsPopupItem] = [
            .item(LocalizedStringResource("Settings.Profiles.Window.NoPreference", defaultValue: "No Preference",
                                          comment: "Screen for new windows: no preference"),
                  tag: -1),
            .item(LocalizedStringResource("Settings.Profiles.Window.ScreenWithCursor", defaultValue: "Screen with Cursor",
                                          comment: "Screen for new windows: whichever display has the mouse pointer"),
                  tag: -2),
            .separator,
        ]
        for (i, screen) in NSScreen.screens.enumerated() {
            if i == 0 {
                items.append(.item(LocalizedStringResource("Settings.Profiles.Window.MainScreen", defaultValue: "Main Screen",
                                                           comment: "Screen for new windows: the primary display"),
                                   tag: 0))
            } else {
                // Localization unneeded: the display's name.
                items.append(.item(verbatim: screen.it_uniqueName(), tag: i))
            }
        }
        return items
    }

    static let spaces: [SettingsPopupItem] = {
        var items: [SettingsPopupItem] = [
            .item(LocalizedStringResource("Settings.Profiles.Window.CurrentSpace", defaultValue: "Current Space",
                                          comment: "Space for new windows: whichever Space is showing"),
                  tag: iTermProfileSpaceSetting.openInCurrentSpace.rawValue),
            .item(LocalizedStringResource("Settings.Profiles.Window.AllSpaces", defaultValue: "All Spaces",
                                          comment: "Space for new windows: shown in every Space"),
                  tag: iTermProfileSpaceSetting.joinsAllSpaces.rawValue),
            .separator,
        ]
        for space in 1...9 {
            items.append(.init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Window.SpaceNumber",
                                                                                      defaultValue: "Space \(space)",
                                                                                      comment: "Space for new windows: a numbered Space (desktop)")),
                                            value: .tag(space))))
        }
        return items
    }()

    private static func warnAboutSpaces(_ context: SettingsNodeContext) {
        iTermWarning.show(withTitle: String(localized: "Settings.Profiles.Window.SpacesWarning",
                                            defaultValue: "To have a new window open in a specific space, make sure that Spaces is enabled in System Settings and that it is configured to switch directly to a space with ^ Number Keys.",
                                            comment: "Shown when choosing a numbered Space for new windows"),
                          actions: [iTermLocalizedOK()],
                          identifier: "NeverWarnAboutSpaces",
                          silenceable: .kiTermWarningTypePermanentlySilenceable,
                          window: context.window)
    }
}
