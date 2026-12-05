//
//  AppearancePages.swift
//  iTerm2
//
//  Settings › Appearance › General, Windows, Tabs and Dimming, in the new Settings window.
//  (Appearance › Panes is AppearancePanesPage.)
//

import AppKit

/// What Appearance's settings tell the rest of the app when they change.
private enum AppearanceChange {
    /// Windows and tabs redraw with the new setting.
    static func refresh(_ context: SettingsNodeContext) {
        NotificationCenter.default.post(name: .refreshTerminal, object: nil)
    }

    /// Whether iTerm2 is in the Dock may have changed.
    static func processType(_ context: SettingsNodeContext) {
        NotificationCenter.default.post(name: .iTermProcessTypeDidChange, object: nil)
    }
}

final class AppearanceGeneralPage: SettingsPage {
    static let identifier = "appearance.general"
    static let title = LocalizedStringResource("Settings.Navigation.Appearance.General",
                                               defaultValue: "General",
                                               comment: "Title of Appearance › General in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    /// While iTerm2 is out of the Dock, its menu bar icon is the only way back to Settings, so
    /// it's shown whatever “Show menu bar icon” says.
    static let menuBarIconIsForced: SettingsStateID = {
        let id = SettingsStateID("appearance.menuBarIconIsForced")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: { () -> Bool in
            let excluded: Bool = iTermPreferences.bool(forKey: kPreferenceKeyUIElement)
            let onlyWithHotkeyWindows: Bool = iTermPreferences.bool(forKey: kPreferenceKeyUIElementRequiresHotkeys)
            let uiElement: Bool = iTermApplication.shared().isUIElement
            let statusBarIcon: Bool = iTermAdvancedSettingsModel.statusBarIcon()
            return AppearancePreferencesViewController.menuBarItemIsForcedWhenExcluded(fromDock: excluded,
                                                                          onlyIfAllWindowsAreHotkeyWindows: onlyWithHotkeyWindows,
                                                                          currentlyUIElement: uiElement,
                                                                          statusBarIcon: statusBarIcon)
        }, changes: [NSNotification.Name(iTermApplicationIsUIElementDidChange),
                     NSNotification.Name(iTermAdvancedSettingsDidChange)]))
        return id
    }()

    init() {}

    func define() -> [SettingsNode] {
        let excluded = SettingsCondition.setting(.hideFromDockAndAppSwitcher, .isOn)
        let onlyWithHotkeyWindows = SettingsCondition.setting(.uiElementRequiresHotkeys, .isOn)
        let forced = SettingsCondition.state(Self.menuBarIconIsForced)
        return [
            .section([
                .row(LocalizedStringResource("Settings.Appearance.General.Theme",
                                             defaultValue: "Theme:",
                                             comment: "Label of the menu of themes (the look of tabs and windows)"),
                     .popup(.tabStyleWithAutomaticOption, [
                        .item(LocalizedStringResource("Settings.Appearance.General.ThemeRegular", defaultValue: "Regular", comment: "Theme: follows the system's light or dark mode"), tag: 4),
                        .item(LocalizedStringResource("Settings.Appearance.General.ThemeMinimal", defaultValue: "Minimal", comment: "Theme: tabs blend into the window"), tag: 5),
                        .item(LocalizedStringResource("Settings.Appearance.General.ThemeCompact", defaultValue: "Compact", comment: "Theme: tabs in the title bar"), tag: 6),
                        .separator,
                        .item(LocalizedStringResource("Settings.Appearance.General.ThemeLight", defaultValue: "Light", comment: "Theme: always light"), tag: 0),
                        .item(LocalizedStringResource("Settings.Appearance.General.ThemeDark", defaultValue: "Dark", comment: "Theme: always dark"), tag: 1),
                        .separator,
                        .item(LocalizedStringResource("Settings.Appearance.General.ThemeLightHighContrast", defaultValue: "Light (High Contrast)", comment: "Theme: always light, with more contrast"), tag: 2),
                        .item(LocalizedStringResource("Settings.Appearance.General.ThemeDarkHighContrast", defaultValue: "Dark (High Contrast)", comment: "Theme: always dark, with more contrast"), tag: 3),
                     ])),
                .row(LocalizedStringResource("Settings.Appearance.General.TabBarLocation",
                                             defaultValue: "Tab bar location:",
                                             comment: "Label of the choices of where the tab bar goes"),
                     .popup(.tabViewType, [
                        .item(LocalizedStringResource("Settings.Appearance.General.TabBarTop", defaultValue: "Top", comment: "Tab bar location: top of the window"), tag: 0),
                        .item(LocalizedStringResource("Settings.Appearance.General.TabBarBottom", defaultValue: "Bottom", comment: "Tab bar location: bottom of the window"), tag: 1),
                        .item(LocalizedStringResource("Settings.Appearance.General.TabBarLeft", defaultValue: "Left", comment: "Tab bar location: left side of the window"), tag: 2),
                        .item(LocalizedStringResource("Settings.Appearance.General.TabBarRight", defaultValue: "Right", comment: "Tab bar location: right side of the window"), tag: 3),
                     ], style: .segmented)
                        .matchesPopupWidths()
                        .onChange(AppearanceChange.refresh)),
                .row(LocalizedStringResource("Settings.Appearance.General.StatusBarLocation",
                                             defaultValue: "Status bar location:",
                                             comment: "Label of the choices of where the status bar goes"),
                     .popup(.statusBarPosition, [
                        .item(LocalizedStringResource("Settings.Appearance.General.StatusBarTop", defaultValue: "Top", comment: "Status bar location: top of the session"), tag: 0),
                        .item(LocalizedStringResource("Settings.Appearance.General.StatusBarBottom", defaultValue: "Bottom", comment: "Status bar location: bottom of the session"), tag: 1),
                     ], style: .segmented)
                        .matchesPopupWidths()
                        .onChange(AppearanceChange.refresh)),
                // How a window looks with the settings above, in the default profile's colors.
                .custom(id: "appearance.themePreview") { _ in AppearanceThemePreview() }
                    .reads(AppearanceThemePreview.reads, changes: AppearanceThemePreview.changes)
                    .unsearchable(),
            ]),
            .section([
                .checkbox(LocalizedStringResource("Settings.Appearance.General.AutoHideMenuBar",
                                                  defaultValue: "Auto-hide menu bar in non-native fullscreen",
                                                  comment: "Checkbox: the menu bar hides in a fullscreen window that isn't macOS's own fullscreen"),
                          .hideMenuBarInFullscreen)
                    .toolTip(computed: {
                        String(localized: "Settings.Appearance.General.AutoHideMenuBarToolTipWithPath",
                               defaultValue: "For this setting to take effect you must disable “\(SettingsPathReference.nativeFullScreenWindows.pathInNewWindow)”. If this setting is enabled, the menu bar will remain visible. This is useful for multi-monitor systems.",
                               comment: "Tooltip of the checkbox that hides the menu bar in non-native fullscreen. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”).")
                    })
                    // Out of the Dock, there's no menu bar to hide.
                    .enabled(when: !excluded || onlyWithHotkeyWindows)
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.General.ExcludeFromDock",
                                                  defaultValue: "Exclude from Dock and ⌘-Tab application switcher",
                                                  comment: "Checkbox: iTerm2 has no Dock icon and isn't in the app switcher"),
                          .hideFromDockAndAppSwitcher)
                    .toolTip(LocalizedStringResource("Settings.Appearance.General.ExcludeFromDockToolTip",
                                                     defaultValue: "This is useful if you only use iTerm2 with a hotkey window. The preference is disabled if no dedicated hotkey window is defined since it would be impossible to get to iTerm2 when it has no windows and no hotkey is defined.",
                                                     comment: "Tooltip of the checkbox that excludes iTerm2 from the Dock"))
                    .willChange { context, value in
                        guard value as? Bool == true else {
                            return true
                        }
                        let selection = iTermWarning.show(
                            withTitle: NSLocalizedString("Appearance.ExcludeFromDockWarning",
                                                         value: "When iTerm2 is excluded from the dock, you can always get back to Preferences using the status bar item. Look for an iTerm2 icon on the right side of your menu bar.",
                                                         comment: "Warning shown when the user excludes iTerm2 from the Dock and app switcher"),
                            actions: [NSLocalizedString("Appearance.ExcludeFromDockAction",
                                                        value: "Exclude From Dock and App Switcher",
                                                        comment: "Button confirming exclusion of iTerm2 from the Dock and app switcher"),
                                      iTermLocalizedCancel()],
                            identifier: nil,
                            silenceable: .kiTermWarningTypePersistent,
                            window: context.window)
                        guard selection == .kiTermWarningSelection0 else {
                            return false
                        }
                        // Out of the Dock, the menu bar can't hide.
                        context.set(false, for: SettingReference(GlobalKey<Bool>.hideMenuBarInFullscreen))
                        return true
                    }
                    .onChange(AppearanceChange.processType)
                    .refinedBy([
                        .checkbox(LocalizedStringResource("Settings.Appearance.General.OnlyWithHotkeyWindows",
                                                          defaultValue: "…but only if all windows are hotkey windows",
                                                          comment: "Checkbox under “Exclude from Dock”: only while every window is a hotkey window"),
                                  .uiElementRequiresHotkeys)
                            .toolTip(LocalizedStringResource("Settings.Appearance.General.ExcludeFromDockToolTip",
                                                             defaultValue: "This is useful if you only use iTerm2 with a hotkey window. The preference is disabled if no dedicated hotkey window is defined since it would be impossible to get to iTerm2 when it has no windows and no hotkey is defined.",
                                                             comment: "Tooltip of the checkbox that excludes iTerm2 from the Dock"))
                            .onChange(AppearanceChange.processType),
                    ]),
                .checkbox(LocalizedStringResource("Settings.Appearance.General.HideMenuItemIcons",
                                                  defaultValue: "Hide menu item icons",
                                                  comment: "Checkbox: menus show no icons beside their items"),
                          .nsMenuEnableActionImages, inverted: true)
                    // Menus have icons from macOS 26.
                    .enabled(when: .state(Self.macOS26)),
            ]),
            .section(LocalizedStringResource("Settings.Appearance.General.MenuBarIcon",
                                             defaultValue: "Menu Bar Icon",
                                             comment: "Header of the settings for iTerm2's icon in the menu bar"), [
                    .checkbox(LocalizedStringResource("Settings.Appearance.General.ShowMenuBarIcon",
                                                      defaultValue: "Show menu bar icon",
                                                      comment: "Checkbox: iTerm2 has an icon in the menu bar"),
                              .showMenuBarItem)
                        .toolTip(LocalizedStringResource("Settings.Appearance.General.ShowMenuBarIconToolTip",
                                                         defaultValue: "Shows an iTerm2 icon in the menu bar, followed by the text below. It is always shown while iTerm2 is excluded from the Dock so you can get back to Settings.",
                                                         comment: "Tooltip of the checkbox that shows iTerm2's icon in the menu bar"))
                        .enabled(when: !forced)
                        .whenDisabled(showValue: true)
                        .refinedBy([
                            .textField(.menuBarItemString,
                                       placeholder: LocalizedStringResource("Settings.Appearance.General.MenuBarIconText",
                                                                            defaultValue: "Interpolated string to show in menu bar (global scope)",
                                                                            comment: "Placeholder of the text shown beside iTerm2's menu bar icon"))
                                .attachedToPreviousRow()
                                .enabled(when: forced || .setting(.showMenuBarItem, .isOn))
                                .independent()
                                .onBuild { [weak self] view, _ in
                                    // Completes variables and functions, as interpolated strings do.
                                    guard let field = view as? NSTextField else {
                                        return
                                    }
                                    let delegate = iTermFunctionCallTextFieldDelegate(
                                        pathSource: iTermVariableHistory.pathSource(for: .app),
                                        passthrough: field.delegate,
                                        functionsOnly: false)
                                    field.delegate = delegate
                                    // The field's delegate is weak; this page lives as long as it.
                                    self?.completionDelegate = delegate
                                },
                        ]),
            ]),
        ]
    }

    /// Completes the menu bar icon's text.
    private var completionDelegate: AnyObject?

    /// Whether menus can show icons (macOS 26 and later).
    static let macOS26: SettingsStateID = {
        let id = SettingsStateID("appearance.macOS26")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: {
            if #available(macOS 26, *) {
                return true
            }
            return false
        }, changes: []))
        return id
    }()
}

final class AppearanceWindowsPage: SettingsPage {
    static let identifier = "appearance.windows"
    static let title = LocalizedStringResource("Settings.Navigation.Appearance.Windows",
                                               defaultValue: "Windows",
                                               comment: "Title of Appearance › Windows in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        WindowBehaviorSettings.nodes + [
            .section(LocalizedStringResource("Settings.Appearance.Windows.TitleBar",
                                             defaultValue: "Title Bar",
                                             comment: "Header of settings about windows' title bars"), [
                .checkbox(LocalizedStringResource("Settings.Appearance.Windows.WindowNumber",
                                                  defaultValue: "Show window number in title bar",
                                                  comment: "Checkbox: windows' titles show their numbers"),
                          .windowNumber)
                    .onChange { _ in
                        NotificationCenter.default.post(name: .updateLabels, object: nil)
                    },
                .checkbox(LocalizedStringResource("Settings.Appearance.Windows.DivisionView",
                                                  defaultValue: "Show line under title bar when the tab bar is not visible",
                                                  comment: "Checkbox: a line separates the title bar from the session when there's no tab bar"),
                          .enableDivisionView)
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.Windows.ProxyIcon",
                                                  defaultValue: "Show proxy icon in window title bar",
                                                  comment: "Checkbox: the title bar shows an icon of the session's directory"),
                          .enableProxyIcon)
                    .toolTip(LocalizedStringResource("Settings.Appearance.Windows.ProxyIconToolTip",
                                                     defaultValue: "Enables an icon in the window title bar that represents the current working directory.",
                                                     comment: "Tooltip of the checkbox that shows a proxy icon in the title bar"))
                    .onChange(AppearanceChange.refresh),
            ]),
            .section(LocalizedStringResource("Settings.Appearance.Windows.Aesthetics",
                                             defaultValue: "Aesthetics",
                                             comment: "Header of settings about how windows look"), [
                .checkbox(LocalizedStringResource("Settings.Appearance.Windows.Border",
                                                  defaultValue: "Heavy border around windows in light mode",
                                                  comment: "Checkbox: windows have a border"),
                          .useBorder)
                    .toolTip(LocalizedStringResource("Settings.Appearance.Windows.BorderToolTip",
                                                     defaultValue: "Draws a border around the window when the OS otherwise would not. This is effective in light mode or when the window contains a transparent pane.",
                                                     comment: "Tooltip of the checkbox that gives windows a border"))
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.Windows.HideTitleBar",
                                                  defaultValue: "Hide title bar and window buttons",
                                                  comment: "Checkbox: windows have no title bar and no close, minimize, and zoom buttons"),
                          .hideTitleBar)
                    .toolTip(LocalizedStringResource("Settings.Appearance.Windows.HideTitleBarToolTip",
                                                     defaultValue: "Removes the title bar and the close, minimize, and zoom buttons from windows. Drag the margin around the terminal to move a window.",
                                                     comment: "Tooltip of the checkbox that hides the title bar and window buttons")),
                .checkbox(LocalizedStringResource("Settings.Appearance.Windows.HideScrollbars",
                                                  defaultValue: "Hide scrollbars",
                                                  comment: "Checkbox: sessions have no scroll bars"),
                          .hideScrollbar)
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.Windows.DisableFullscreenTransparency",
                                                  defaultValue: "Disable transparency for non-native fullscreen windows by default",
                                                  comment: "Checkbox: fullscreen windows that aren't macOS's own fullscreen start opaque"),
                          .disableFullscreenTransparency)
                    .toolTip(computed: {
                        String(localized: "Settings.Appearance.Windows.DisableFullscreenTransparencyToolTipWithPath",
                               defaultValue: "If this is on then transparency can be toggled window-by-window under View › Use Transparency. Note that this doesn’t apply to native fullscreen windows (those that are managed by macOS and go in their own Desktop) because there is nothing to see behind them. Use “\(SettingsPathReference.nativeFullScreenWindows.pathInNewWindow)” to control which type of full screen windows you use. Hotkey windows, when full screen, can only be non-native fullscreen windows.",
                               comment: "Tooltip of the checkbox that disables transparency in non-native fullscreen. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”).")
                    })
                    // Native fullscreen windows have nothing behind them.
                    .enabled(when: .setting(.useLionStyleFullscreen, .isOff))
                    .onChange(AppearanceChange.refresh),
            ]),
        ]
    }
}

final class AppearanceTabsPage: SettingsPage {
    static let identifier = "appearance.tabs"
    static let title = LocalizedStringResource("Settings.Navigation.Appearance.Tabs",
                                               defaultValue: "Tabs",
                                               comment: "Title of Appearance › Tabs in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        let hidesWithOneTab = SettingsCondition.setting(.hideTab, .isOn)
        return [
            .section(LocalizedStringResource("Settings.Appearance.Tabs.Visibility",
                                             defaultValue: "Visibility",
                                             comment: "Header of settings about when the tab bar shows"), [
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.ShowWithOneTab",
                                                  defaultValue: "Show tab bar even when there is only one tab",
                                                  comment: "Checkbox: the tab bar shows with a single tab"),
                          .hideTab, inverted: true)
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.FlashInFullscreen",
                                                  defaultValue: "Flash tab bar when switching tabs in fullscreen",
                                                  comment: "Checkbox: in fullscreen, the tab bar shows briefly on switching tabs"),
                          .flashTabBarInFullscreen)
                    // Only when the tab bar can be hidden in fullscreen.
                    .enabled(when: .setting(.showFullScreenTabBar, .isOff) || hidesWithOneTab)
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.ShowInFullscreen",
                                                  defaultValue: "Show tab bar in fullscreen",
                                                  comment: "Checkbox: fullscreen windows show the tab bar"),
                          .showFullScreenTabBar)
                    .onChange { _ in
                        NotificationCenter.default.post(name: NSNotification.Name(kShowFullscreenTabsSettingDidChange), object: nil)
                    },
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.Scrollable",
                                                  defaultValue: "Tab bar scrolls when tabs don’t fit",
                                                  comment: "Checkbox: a tab bar on the side scrolls when its tabs don't fit"),
                          .scrollableSideTabBar)
                    .onChange(AppearanceChange.refresh),
            ]),
            .section(LocalizedStringResource("Settings.Appearance.Tabs.Resizing",
                                             defaultValue: "Resizing",
                                             comment: "Header of settings about windows resizing as the tab bar shows and hides"), [
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.PreserveSize",
                                                  defaultValue: "Preserve window size when tab bar shows or hides",
                                                  comment: "Checkbox: the window keeps its size as the tab bar shows or hides"),
                          .preserveWindowSizeWhenTabBarVisibilityChanges)
                    // Only when the tab bar can hide.
                    .enabled(when: hidesWithOneTab)
                    .refinedBy([
                        .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.PreserveSizeOffScreen",
                                                          defaultValue: "…but only if it would cause the window to go off-screen",
                                                          comment: "Checkbox under “Preserve window size”: only when growing would put the window partly off-screen"),
                                  .preserveWindowSizeToKeepOnScreenWhenTabBarVisibilityChanges)
                            .toolTip(LocalizedStringResource("Settings.Appearance.Tabs.PreserveSizeOffScreenToolTip",
                                                             defaultValue: "When the appearance of the tab bar causes a window to grow, part of it may move outside the main area of the screen (for example, under the Dock). When this setting is enabled, the window’s size will remain the same if growing it to accommodate a tab bar would cause that to occur.",
                                                             comment: "Tooltip of the checkbox that preserves window size only to keep it on screen")),
                    ]),
            ]),
            .section(LocalizedStringResource("Settings.Appearance.Tabs.Features",
                                             defaultValue: "Features",
                                             comment: "Header of settings about what tabs show"), [
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.Numbers",
                                                  defaultValue: "Show tab numbers",
                                                  comment: "Checkbox: tabs show their numbers"),
                          .hideTabNumber, inverted: true)
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.CloseButtons",
                                                  defaultValue: "Tabs have close buttons",
                                                  comment: "Checkbox: tabs have a button that closes them"),
                          .tabsHaveCloseButton)
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.ActivityIndicator",
                                                  defaultValue: "Show activity indicator",
                                                  comment: "Checkbox: tabs show a spinner while their session is busy"),
                          .hideActivityIndicator, inverted: true)
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.NewOutputIndicator",
                                                  defaultValue: "Show new-output indicator",
                                                  comment: "Checkbox: tabs show a mark when their session has new output"),
                          .showNewOutputIndicator)
                    .onChange(AppearanceChange.refresh),
            ]),
            .section(LocalizedStringResource("Settings.Appearance.Tabs.Appearance",
                                             defaultValue: "Appearance",
                                             comment: "Header of settings about how tabs look"), [
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.Stretch",
                                                  defaultValue: "Stretch tabs to fill bar",
                                                  comment: "Checkbox: tabs widen to fill the tab bar"),
                          .stretchTabsToFillBar)
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.HTMLTitles",
                                                  defaultValue: "Support basic HTML tags in tab titles",
                                                  comment: "Checkbox: tab titles can use simple HTML tags such as bold"),
                          .htmlTabTitles)
                    .toolTip(LocalizedStringResource("Settings.Appearance.Tabs.HTMLTitlesToolTip",
                                                     defaultValue: "The following tags are recognized: <u>, <i>, and <b>. You can also use &lt; and &amp;.",
                                                     comment: "Tooltip of the checkbox that allows HTML in tab titles. Keep the tags and entities as they are."))
                    .onChange(AppearanceChange.refresh),
            ]),
            .section(LocalizedStringResource("Settings.Appearance.Tabs.Behavior",
                                             defaultValue: "Behavior",
                                             comment: "Header of settings about where new tabs go and what cycling through tabs shows"), [
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.NewTabsAtEnd",
                                                  defaultValue: "New tabs open at end of tab bar",
                                                  comment: "Checkbox: a new tab goes at the end, not after the current tab"),
                          .addNewTabAtEndOfTabs),
                .checkbox(LocalizedStringResource("Settings.Appearance.Tabs.ShowSwitcherWhileCycling",
                                                  defaultValue: "Show tab list with preview while cycling",
                                                  comment: "Checkbox: cycling through tabs (as with Control-Tab) shows them in a list with a preview"),
                          .showTabSwitcherWhenCyclingTabs)
                    .toolTip(LocalizedStringResource("Settings.Appearance.Tabs.ShowSwitcherToolTip",
                                                     defaultValue: "When Cycle Tabs Forward or Cycle Tabs Backward is bound to a key with a modifier, such as Control-Tab, holding the modifier shows the window’s tabs, most recently used first, with a preview of the highlighted tab. Release the modifier to switch to it.",
                                                     comment: "Tooltip of the checkbox that shows a list of tabs while cycling")),
            ]),
        ]
    }
}

final class AppearanceDimmingPage: SettingsPage {
    static let identifier = "appearance.dimming"
    static let title = LocalizedStringResource("Settings.Navigation.Appearance.Dimming",
                                               defaultValue: "Dimming",
                                               comment: "Title of Appearance › Dimming in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .row(LocalizedStringResource("Settings.Appearance.Dimming.Amount",
                                             defaultValue: "Dimming amount:",
                                             comment: "Label of the slider for how much inactive sessions are dimmed"),
                     .slider(.splitPaneDimmingAmount, range: 0.01...0.6)
                        // The amount of dimming: little at the left, a lot at the right.
                        .sliderLabels(LocalizedStringResource("Settings.Appearance.Dimming.RegularBrightness",
                                                              defaultValue: "Regular Brightness",
                                                              comment: "Left end of the dimming amount slider: inactive sessions are barely dimmed"),
                                      LocalizedStringResource("Settings.Appearance.Dimming.VeryDim",
                                                              defaultValue: "Very Dim",
                                                              comment: "Right end of the dimming amount slider: inactive sessions are dimmed a lot"))
                        .toolTip(LocalizedStringResource("Settings.Appearance.Dimming.AmountToolTip",
                                                         defaultValue: "Inactive sessions get dimmed to help find the active session.",
                                                         comment: "Tooltip of the dimming amount slider"))
                        .onChange(AppearanceChange.refresh)),
                .checkbox(LocalizedStringResource("Settings.Appearance.Dimming.InactivePanes",
                                                  defaultValue: "Dim inactive split panes",
                                                  comment: "Checkbox: split panes other than the active one are dimmed"),
                          .dimInactiveSplitPanes)
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.Dimming.BackgroundWindows",
                                                  defaultValue: "Dim background windows",
                                                  comment: "Checkbox: windows other than the active one are dimmed"),
                          .dimBackgroundWindows)
                    .onChange(AppearanceChange.refresh),
                .checkbox(LocalizedStringResource("Settings.Appearance.Dimming.OnlyText",
                                                  defaultValue: "Dimming affects only text, not background",
                                                  comment: "Checkbox: dimming changes text color only"),
                          .dimOnlyText)
                    .onChange(AppearanceChange.refresh),
            ]),
        ]
    }
}
