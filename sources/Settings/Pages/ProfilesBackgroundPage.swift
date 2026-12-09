//
//  ProfilesBackgroundPage.swift
//  iTerm2
//
//  Settings › Profiles › Background, in the new Settings window: transparency and the background
//  image, for terminal profiles. (The classic window has these in its Window pane.)
//

import AppKit

final class ProfilesBackgroundPage: SettingsPage {
    static let identifier = "profiles.background"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.Background",
                                               defaultValue: "Background",
                                               comment: "Title of Profiles › Background (transparency and the background image) in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        [transparency, backgroundImage]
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
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.KeepNonDefaultBackgroundColorsOpaque",
                                              defaultValue: "Keep non-default background colors opaque",
                                              comment: "Checkbox: only the default background color is transparent; text with another background color stays opaque"),
                      .onlyTheDefaultBGColorUsesTransparency)
                .searchKeywords([
                    LocalizedStringResource("Settings.Search.Background.KeepOpaque", defaultValue: "Keep background colors opaque", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                    LocalizedStringResource("Settings.Search.Background.KeepOpaqueToolTip", defaultValue: "Enable this to make non-default background colors always opaque. This is useful when using Powerline in a translucent window.", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                ])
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
        ])
    }

    // MARK: - Background image

    private var backgroundImage: SettingsNode {
        let folder = SettingsCondition.setting(.backgroundImageSourceMode,
                                               .equals(Int(iTermBackgroundImageSourceMode.folderRotation.rawValue)))
        // Either: choosing Folder Rotation with no folder yet mustn't leave Source disabled,
        // with no way back to the image (as the classic window lets you).
        let hasImage = SettingsCondition.custom(name: "has a background image or folder",
                                                reads: Set(BackgroundImageSettings.edited)) { context in
            BackgroundImageSettings.hasImageOrFolder(in: context)
        }
        let minimumInterval = Int(iTermBackgroundImageRotationManager.minimumInterval)
        return .section(LocalizedStringResource("Settings.Profiles.Window.BackgroundImage",
                                                defaultValue: "Background Image",
                                                comment: "Header of settings about the image behind the text"), [
            // First: whether there's an image (and so what the checkbox shows) depends on it.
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
                 ], style: .segmented)
                 .searchKeywords([
                     LocalizedStringResource("Settings.Search.Background.SourceMode", defaultValue: "Background image source mode", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                 ])),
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
                .edits(BackgroundImageSettings.edited)
                .searchKeywords([
                    LocalizedStringResource("Settings.Search.Background.ImageEnabled", defaultValue: "Background image enabled", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                ]),
            .custom(id: "window.backgroundImagePreview", edits: BackgroundImageSettings.edited) { context in
                BackgroundImagePreview(context: context)
            },
            .row(LocalizedStringResource("Settings.Profiles.Window.ImagePath",
                                         defaultValue: "Image:",
                                         comment: "Label for the path of the background image"),
                 .textField(.backgroundImageLocation,
                            placeholder: LocalizedStringResource("Settings.Profiles.Window.ImagePathPlaceholder",
                                                                 defaultValue: "Path (Interpolated String)",
                                                                 comment: "Placeholder of the background image path, which can include variables"))
                     .searchKeywords([
                         LocalizedStringResource("Settings.Search.Background.Path", defaultValue: "Path to background image", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                     ]))
                .visible(when: !folder),
            .row(LocalizedStringResource("Settings.Profiles.Window.FolderPath",
                                         defaultValue: "Folder:",
                                         comment: "Label for the path of a folder of background images to rotate through"),
                 .textField(.backgroundImageFolderLocation,
                            placeholder: LocalizedStringResource("Settings.Profiles.Window.FolderPathPlaceholder",
                                                                 defaultValue: "Folder path",
                                                                 comment: "Placeholder of the path of a folder of background images"))
                     .searchKeywords([
                         LocalizedStringResource("Settings.Search.Background.FolderPath", defaultValue: "Path to background image folder", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                     ]))
                .visible(when: folder),
            .row(LocalizedStringResource("Settings.Profiles.Window.RotationInterval",
                                         defaultValue: "Rotation interval (seconds):",
                                         comment: "Label for how many seconds each image in a folder of background images is shown"),
                 .textField(.backgroundImageFolderInterval, range: minimumInterval...Int(Int32.max))
                     .searchKeywords([
                         LocalizedStringResource("Settings.Search.Background.FolderInterval", defaultValue: "Background image folder interval", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                     ]))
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
                 ])
                 .searchKeywords([
                     LocalizedStringResource("Settings.Search.Background.ScalingMode", defaultValue: "Background image scaling mode", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                 ]))
                .enabled(when: hasImage),
            .row(LocalizedStringResource("Settings.Profiles.Window.Blending",
                                         defaultValue: "Blending:",
                                         comment: "Label for a slider from the background color to the background image"),
                 .slider(.blend, range: 0...1)
                     .searchKeywords([
                         LocalizedStringResource("Settings.Search.Background.Blending", defaultValue: "Background image blending", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                         LocalizedStringResource("Settings.Search.Background.BlendingToolTip", defaultValue: "How much of the background image is visible through the background color.", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                     ])
                    .sliderLabels(LocalizedStringResource("Settings.Profiles.Window.SliderBackgroundColor", defaultValue: "Background Color", comment: "Left end of the background image blending slider: only the background color shows"),
                                  LocalizedStringResource("Settings.Profiles.Window.SliderImage", defaultValue: "Image", comment: "Right end of the background image blending slider: only the image shows")))
                .enabled(when: hasImage)
                .toolTip(LocalizedStringResource("Settings.Profiles.Window.BlendingToolTip",
                                                 defaultValue: "At 0%, only the background color shows. At 100%, only the image shows.",
                                                 comment: "Tooltip of the background image blending slider")),
        ])
    }
}
