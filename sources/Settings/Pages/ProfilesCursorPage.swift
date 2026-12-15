//
//  ProfilesCursorPage.swift
//  iTerm2
//
//  Settings › Profiles › Cursor, in the new Settings window: the cursor's shape, blinking and
//  animation, with a link to its colors on Colors. (The classic window has these in its Text
//  pane.) Only terminal profiles have it.
//

import AppKit

final class ProfilesCursorPage: SettingsPage {
    static let identifier = "profiles.cursor"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.Cursor",
                                               defaultValue: "Cursor",
                                               comment: "Title of Profiles › Cursor (the cursor's shape, blinking and animation) in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        cursor
    }

    // MARK: - Cursor

    private var cursor: [SettingsNode] {
        let underline = ITermCursorType.CURSOR_UNDERLINE.rawValue
        let vertical = ITermCursorType.CURSOR_VERTICAL.rawValue
        let box = ITermCursorType.CURSOR_BOX.rawValue
        let thin = SettingsCondition.setting(.cursorType, .oneOf([underline, vertical]))
        return [.section(LocalizedStringResource("Settings.Profiles.Cursor.Shape",
                                                 defaultValue: "Shape",
                                                 comment: "Header of settings about the cursor's shape"), [
            // The shapes, under the header that names them.
            .popup(.cursorType, [
                    // Localization unneeded: the shapes themselves.
                    .init(kind: .value(title: .verbatim("_"), value: .tag(underline))),
                    .init(kind: .value(title: .verbatim("⏐"), value: .tag(vertical))),
                    .init(kind: .value(title: .verbatim("▋"), value: .tag(box))),
                 ], style: .segmented)
                .displayName(LocalizedStringResource("Settings.Profiles.Text.CursorStyleName",
                                                     defaultValue: "Cursor style",
                                                     comment: "Name of the cursor shape setting in Settings search results")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.CursorShadow",
                                              defaultValue: "Shadow",
                                              comment: "Checkbox: whether an underline or vertical bar cursor casts a shadow"),
                      .cursorShadow)
                .enabled(when: thin)
                .toolTip(LocalizedStringResource("Settings.Profiles.Text.CursorShadowToolTip",
                                                 defaultValue: "Underline and vertical bar cursors can cast a soft drop shadow onto the character beneath the cursor, giving it a sense of depth.",
                                                 comment: "Tooltip of the cursor shadow checkbox")),
        ]),
        .section(LocalizedStringResource("Settings.Profiles.Cursor.Animation",
                                         defaultValue: "Animation",
                                         comment: "Header of settings about the cursor blinking and moving smoothly"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.BlinkingCursor",
                                              defaultValue: "Blink",
                                              comment: "Checkbox: whether the cursor blinks"),
                      .blinkingCursor)
                .refinedBy([
                    .checkbox(LocalizedStringResource("Settings.Profiles.Text.SmoothBlink",
                                                      defaultValue: "Smooth blink",
                                                      comment: "Checkbox: whether a blinking cursor fades in and out rather than switching on and off"),
                              .cursorSmoothBlink)
                        .inlineRefinement(smoothBlinkConfiguration),
                ]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.AnimateMovement",
                                              defaultValue: "Animate large movements",
                                              comment: "Checkbox: whether large cursor movements are animated"),
                      .animateMovement)
                .toolTip(LocalizedStringResource("Settings.Profiles.Text.AnimateMovementToolTip",
                                                 defaultValue: "When enabled, large cursor movements get an animation to help your eye follow the cursor.",
                                                 comment: "Tooltip of the checkbox that animates large cursor movements"))
                .refinedBy([
                    .checkbox(LocalizedStringResource("Settings.Profiles.Text.AnimateOnlyInInteractiveApps",
                                                      defaultValue: "…but only in interactive apps",
                                                      comment: "Checkbox under “Animate large movements”: animate only in full-screen interactive apps (the alternate screen)"),
                              .animateMovementOnlyInInteractiveApps)
                        .toolTip(LocalizedStringResource("Settings.Profiles.Text.AnimateOnlyInInteractiveAppsToolTip",
                                                         defaultValue: "When enabled, cursor animation only occurs in alternate screen mode. When disabled, cursor movements are always animated.",
                                                         comment: "Tooltip of the checkbox limiting cursor animation to interactive apps")),
                ]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.SmoothTyping",
                                              defaultValue: "Smooth-typing animation",
                                              comment: "Checkbox: whether small horizontal cursor movements, as when typing, are animated"),
                      .cursorSmoothSlide)
                // A box cursor slides only when the GPU renders.
                .enabled(when: thin || (.setting(.cursorType, .equals(box)) && .setting(.useMetal, .isOn)))
                .toolTip(LocalizedStringResource("Settings.Profiles.Text.SmoothTypingToolTip",
                                                 defaultValue: "When enabled, small horizontal cursor movements are animated. The box cursor animates only when GPU rendering is in use.",
                                                 comment: "Tooltip of the smooth-typing animation checkbox")),
        ]),
        .section(LocalizedStringResource("Settings.Profiles.Cursor.Visibility",
                                         defaultValue: "Visibility",
                                         comment: "Header of the setting about when the cursor is hidden"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Text.HideCursorWithoutFocus",
                                              defaultValue: "Hide when keyboard focus lost",
                                              comment: "Checkbox: whether the cursor is hidden while the session doesn't have keyboard focus"),
                      .cursorHiddenWhenUnfocused),
        ]),
        // Its colors are with the others. On the page, not in a box.
        .custom(id: "cursor.colorLink") { context in
            SettingsLink(title: String(localized: "Settings.Profiles.Cursor.ColorLink",
                                       defaultValue: "Cursor Color",
                                       comment: "Link on Profiles › Cursor that shows the cursor's colors on Profiles › Colors")) { [weak context] in
                (context as? PageContext)?.reveal(SettingReference(ProfileKey<[String: Any]>.cursorColor))
            }
        }
        .unboxed()]
    }

    /// The fades and pauses of a smoothly blinking cursor, in a popover.
    private var smoothBlinkConfiguration: SettingsNode {
        let curves: [SettingsPopupItem] = [
            .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Text.CurveLinear",
                                                                         defaultValue: "Linear",
                                                                         comment: "Animation curve: constant speed")),
                               value: .tag(iTermCursorBlinkFadeCurve.linear.rawValue))),
            .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Text.CurveEaseIn",
                                                                         defaultValue: "Ease In",
                                                                         comment: "Animation curve: slow start, fast finish")),
                               value: .tag(iTermCursorBlinkFadeCurve.easeIn.rawValue))),
            .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Text.CurveEaseOut",
                                                                         defaultValue: "Ease Out",
                                                                         comment: "Animation curve: fast start, slow finish")),
                               value: .tag(iTermCursorBlinkFadeCurve.easeOut.rawValue))),
            .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Text.CurveEaseInOut",
                                                                         defaultValue: "Ease In-Out",
                                                                         comment: "Animation curve: slow start and finish")),
                               value: .tag(iTermCursorBlinkFadeCurve.easeInOut.rawValue))),
        ]
        func curvePopup(_ key: ProfileKey<Int>, fadeOut: Bool) -> SettingsNode {
            .popup(key, curves).onBuild { view, _ in
                // Each curve's shape beside its name.
                for item in (view as? NSPopUpButton)?.itemArray ?? [] {
                    item.image = iTermCursorBlinkFadeCurveIcon.image(forCurve: iTermCursorBlinkFadeCurve(rawValue: item.tag) ?? .linear,
                                                                     fadeOut: fadeOut)
                }
            }
        }
        let seconds = 0.0...60.0
        return .popover(LocalizedStringResource("Settings.Profiles.Text.ConfigureSmoothBlink",
                                                defaultValue: "Configure…",
                                                comment: "Button that shows settings for a smoothly blinking cursor's fades and pauses"),
                        id: "text.smoothBlink", [
            .section([
                .row(LocalizedStringResource("Settings.Profiles.Text.FadeInDuration",
                                             defaultValue: "Fade in duration (seconds):",
                                             comment: "Label for how long a blinking cursor takes to fade in, in seconds"),
                     .textField(.cursorBlinkFadeInDuration, range: seconds)),
                .row(LocalizedStringResource("Settings.Profiles.Text.FadeInCurve",
                                             defaultValue: "Fade in curve:",
                                             comment: "Label for the animation curve of a blinking cursor fading in"),
                     curvePopup(.cursorBlinkFadeInCurve, fadeOut: false)),
                .row(LocalizedStringResource("Settings.Profiles.Text.VisibleDwell",
                                             defaultValue: "Dwell visible (seconds):",
                                             comment: "Label for how long a blinking cursor stays fully visible, in seconds"),
                     .textField(.cursorBlinkVisibleDwell, range: seconds)),
            ]),
            .section([
                .row(LocalizedStringResource("Settings.Profiles.Text.FadeOutDuration",
                                             defaultValue: "Fade out duration (seconds):",
                                             comment: "Label for how long a blinking cursor takes to fade out, in seconds"),
                     .textField(.cursorBlinkFadeOutDuration, range: seconds)),
                .row(LocalizedStringResource("Settings.Profiles.Text.FadeOutCurve",
                                             defaultValue: "Fade out curve:",
                                             comment: "Label for the animation curve of a blinking cursor fading out"),
                     curvePopup(.cursorBlinkFadeOutCurve, fadeOut: true)),
                .row(LocalizedStringResource("Settings.Profiles.Text.HiddenDwell",
                                             defaultValue: "Dwell invisible (seconds):",
                                             comment: "Label for how long a blinking cursor stays hidden, in seconds"),
                     .textField(.cursorBlinkHiddenDwell, range: seconds)),
            ]),
            .section([
                .row(LocalizedStringResource("Settings.Profiles.Text.BlinkPresets",
                                             defaultValue: "Presets:",
                                             comment: "Label for a menu of named sets of cursor blink timings"),
                     .custom(id: "text.blinkPresets", edits: Self.blinkKeys) { context in
                         CursorBlinkPresetsButton(context: context)
                     }),
            ]),
        ])
    }

    /// What a cursor blink preset sets.
    static let blinkKeys: [SettingReference] = [
        SettingReference(ProfileKey<Double>.cursorBlinkFadeInDuration),
        SettingReference(ProfileKey<Int>.cursorBlinkFadeInCurve),
        SettingReference(ProfileKey<Double>.cursorBlinkVisibleDwell),
        SettingReference(ProfileKey<Double>.cursorBlinkFadeOutDuration),
        SettingReference(ProfileKey<Int>.cursorBlinkFadeOutCurve),
        SettingReference(ProfileKey<Double>.cursorBlinkHiddenDwell),
    ]
}
