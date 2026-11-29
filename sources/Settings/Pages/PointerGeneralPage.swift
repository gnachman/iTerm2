//
//  PointerGeneralPage.swift
//  iTerm2
//
//  Settings > Pointer > General.
//

import AppKit

final class PointerGeneralPage: SettingsPage {
    static let identifier = "pointer.general"
    static let title = LocalizedStringResource("Settings.Pointer.General",
                                               defaultValue: "General",
                                               comment: "Title of the General tab in Settings > Pointer")
    static let scope = SettingReference.Scope.global

    private var quickLookSettings: iTermQuickLookSettingsWindowController?

    init() {}

    func define() -> [SettingsNode] {
        [
            .row(LocalizedStringResource("Settings.Pointer.Clicks",
                                         defaultValue: "Clicks:",
                                         comment: "Label for settings about what mouse clicks do"), [
                .checkbox(LocalizedStringResource("Settings.Pointer.CommandSelection",
                                                  defaultValue: "⌘-Click opens filename/URL (semantic history)",
                                                  comment: "Checkbox: whether Command-click opens the filename or URL under the pointer"),
                          .commandSelection)
                    .xib("cmdSelection")
                    .onChange { _ in
                        NotificationCenter.default.post(name: .pointerPrefsSemanticHistoryEnabledChanged,
                                                        object: nil)
                    },
                .checkbox(LocalizedStringResource("Settings.Pointer.OptionClickMovesCursor",
                                                  defaultValue: "⌥-Click moves cursor",
                                                  comment: "Checkbox: whether Option-click moves the text cursor to the click"),
                          .optionClickMovesCursor)
                    .xib("optionClickMovesCursor")
                    .toolTip(LocalizedStringResource("Settings.Pointer.OptionClickMovesCursor.ToolTip",
                                                     defaultValue: "If enabled, option-click sends arrow keys to move the cursor’s position. If Shell Integration is installed then it does not take effect at the command line.",
                                                     comment: "Tooltip of the “⌥-Click moves cursor” checkbox")),
                .checkbox(LocalizedStringResource("Settings.Pointer.ThreeFingerEmulates",
                                                  defaultValue: "Three-finger tap emulates middle click",
                                                  comment: "Checkbox: whether a three-finger trackpad tap acts as a middle click"),
                          .threeFingerEmulates)
                    .xib("threeFingerEmulatesMiddle")
                    .onChange { _ in
                        NotificationCenter.default.post(name: .refreshTerminal, object: nil)
                        NotificationCenter.default.post(name: .pointerPrefsChanged, object: nil)
                    },
            ]),
            .row(LocalizedStringResource("Settings.Pointer.Focus",
                                         defaultValue: "Focus:",
                                         comment: "Label for settings about which pane or window gets keyboard focus"), [
                .checkbox(LocalizedStringResource("Settings.Pointer.FocusFollowsMouse",
                                                  defaultValue: "Focus follows mouse",
                                                  comment: "Checkbox: whether moving the pointer over a pane gives it keyboard focus"),
                          .focusFollowsMouse)
                    .xib("focusFollowsMouse")
                    .refinedBy([
                        .checkbox(LocalizedStringResource("Settings.Pointer.FFMIncludingSubviews",
                                                          defaultValue: "…even to views like Search or Composer",
                                                          comment: "Checkbox under “Focus follows mouse”: whether it also focuses views such as the search field or the composer"),
                                  .ffmIncludingSubviews)
                            .xib("focusFollowsMouseIncludingSubviews"),
                    ]),
                .checkbox(LocalizedStringResource("Settings.Pointer.FocusOnRightOrMiddleClick",
                                                  defaultValue: "Focus window after right or middle click",
                                                  comment: "Checkbox: whether a right or middle click also focuses the window"),
                          .focusOnRightOrMiddleClick)
                    .xib("focusOnRightOrMiddleClick"),
            ]),
            .row(LocalizedStringResource("Settings.Pointer.MouseReporting",
                                         defaultValue: "Mouse Reporting:",
                                         comment: "Label for settings about reporting mouse events to terminal apps"), [
                .checkbox(LocalizedStringResource("Settings.Pointer.ReportHorizontalScrollEvents",
                                                  defaultValue: "Mouse reporting supports horizontal scrolling",
                                                  comment: "Checkbox: whether horizontal scrolling is reported to apps that track the mouse"),
                          .reportHorizontalScrollEvents)
                    .xib("reportHorizontalScrollEvents")
                    .toolTip(LocalizedStringResource("Settings.Pointer.ReportHorizontalScrollEvents.ToolTip",
                                                     defaultValue: "When enabled, mouse reporting takes priority over swipe to switch tabs. Disable this if swiping to switch tabs sometimes doesn’t work.",
                                                     comment: "Tooltip of the checkbox for reporting horizontal scrolling to apps that track the mouse")),
                .checkbox(LocalizedStringResource("Settings.Pointer.PassOnControlClick",
                                                  defaultValue: "^-Click reported to apps, does not open menu",
                                                  comment: "Checkbox: whether Control-click goes to apps that track the mouse instead of opening the context menu"),
                          .passOnControlClick)
                    .xib("controlLeftClickActsLikeRightClick")
                    .toolTip(LocalizedStringResource("Settings.Pointer.PassOnControlClick.ToolTip",
                                                     defaultValue: "For terminal applications that use mouse reporting, turning this on allows control-click to be reported instead of opening the context menu.",
                                                     comment: "Tooltip of the checkbox for reporting Control-click to apps that track the mouse")),
                .checkbox(LocalizedStringResource("Settings.Pointer.ReportRightClick",
                                                  defaultValue: "Right click reported to apps, does not open menu",
                                                  comment: "Checkbox: whether a right click goes to apps that track the mouse instead of opening the context menu"),
                          .reportRightClick)
                    .xib("rightClickActsLikeRightClick")
                    .toolTip(LocalizedStringResource("Settings.Pointer.ReportRightClick.ToolTip",
                                                     defaultValue: "For terminal applications that use mouse reporting, turning this on allows right click (or two finger tap on a trackpad) to be reported instead of opening the context menu.",
                                                     comment: "Tooltip of the checkbox for reporting right clicks to apps that track the mouse")),
            ]),
            .row(LocalizedStringResource("Settings.Pointer.QuickLookHoverMode",
                                         defaultValue: "Preview links on hover:",
                                         comment: "Label for a menu choosing when hovering over a link previews it"), [
                .popup(.quickLookHoverMode, [
                    .item(LocalizedStringResource("Settings.Pointer.QuickLookHoverMode.Off",
                                                  defaultValue: "Off",
                                                  comment: "Menu item: hovering over a link doesn't preview it"), tag: 0),
                    .item(LocalizedStringResource("Settings.Pointer.QuickLookHoverMode.Hover",
                                                  defaultValue: "Hover",
                                                  comment: "Menu item: hovering over a link previews it"), tag: 1),
                    .item(LocalizedStringResource("Settings.Pointer.QuickLookHoverMode.CommandHover",
                                                  defaultValue: "⌘ + Hover",
                                                  comment: "Menu item: hovering over a link while holding Command previews it"), tag: 2),
                ])
                .xib("quickLookHoverMode"),
                .button(LocalizedStringResource("Settings.Pointer.ConfigureQuickLook",
                                                defaultValue: "Configure…",
                                                comment: "Button that opens more settings for previewing links"),
                        id: "configureQuickLook") { [weak self] context in
                    self?.configureQuickLook(context: context)
                }
                .toolTip(LocalizedStringResource("Settings.Pointer.ConfigureQuickLook.ToolTip",
                                                 defaultValue: "Web Quick Look, hover timing, and the domains that may be previewed on hover.",
                                                 comment: "Tooltip of the Configure… button for link previews, listing what it configures")),
            ]),
        ]
    }

    private func configureQuickLook(context: SettingsNodeContext) {
        guard let window = context.window, quickLookSettings == nil else {
            return
        }
        let controller = iTermQuickLookSettingsWindowController()
        guard let sheet = controller.window else {
            return
        }
        quickLookSettings = controller
        window.beginSheet(sheet) { [weak self] _ in
            self?.quickLookSettings = nil
        }
    }
}
