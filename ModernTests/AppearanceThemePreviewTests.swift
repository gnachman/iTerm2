//
//  AppearanceThemePreviewTests.swift
//  ModernTests
//
//  The preview of a window under Settings › Appearance › General's theme, tab bar and status bar
//  settings.
//

import XCTest
@testable import iTerm2SharedARC

final class AppearanceThemePreviewTests: XCTestCase {
    private let theme = SettingReference(GlobalKey<Int>.tabStyleWithAutomaticOption)
    private let tabPosition = SettingReference(GlobalKey<Int>.tabViewType)
    private let statusBarPosition = SettingReference(GlobalKey<Int>.statusBarPosition)
    private let stretchesTabs = SettingReference(GlobalKey<Bool>.stretchTabsToFillBar)
    private let size = NSSize(width: 600, height: AppearanceThemePreview.height)

    private func context(theme: iTermPreferencesTabStyle = .TAB_STYLE_LIGHT,
                         tabs: PSMTabPosition = .topTab,
                         statusBarOnTop: Bool = true) -> FakeSettingsConditionContext {
        let context = FakeSettingsConditionContext()
        context.values[self.theme] = Int(theme.rawValue)
        context.values[tabPosition] = Int(tabs.rawValue)
        context.values[statusBarPosition] = statusBarOnTop ? 0 : 1
        return context
    }

    /// A preview laid out at a typical width.
    private func preview(_ context: FakeSettingsConditionContext) throws -> AppearanceThemePreview {
        let preview = AppearanceThemePreview()
        preview.frame = NSRect(origin: .zero, size: size)
        preview.refresh(in: context, enabled: true)
        preview.layout()
        XCTAssertNotNil(preview.tabBar)
        return preview
    }

    func testPageShowsThePreviewUnderThemeAndLocations() throws {
        let page = AppearanceGeneralPage()
        XCTAssertEqual(page.define().validate(), [])
        let context = context()
        let form = SettingsFormRenderer(context: context).render(page.define())
        form.refresh(in: context)
        XCTAssertTrue(form.control(for: theme) is NSPopUpButton)
        let tabs = try XCTUnwrap(form.control(for: tabPosition) as? NSSegmentedControl)
        XCTAssertEqual(tabs.segmentCount, 4)
        XCTAssertEqual(tabs.selectedSegment, 0, "Top")
        let status = try XCTUnwrap(form.control(for: statusBarPosition) as? NSSegmentedControl)
        XCTAssertEqual(status.segmentCount, 2)
        XCTAssertEqual(status.selectedSegment, 0, "Top")
        let preview = try XCTUnwrap(form.control(forNodeIdentifier: "appearance.themePreview") as? AppearanceThemePreview)
        XCTAssertEqual(preview.configuration?.theme, .TAB_STYLE_LIGHT)
    }

    /// The theme pop-up and the two location controls are all as wide as the widest of them, so
    /// their edges line up, and no wider.
    func testThemeAndLocationControlsShareTheWidestWidth() throws {
        let context = context()
        let form = SettingsFormRenderer(context: context).render(AppearanceGeneralPage().define())
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 700, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = form.view
        form.refresh(in: context)
        form.view.layoutSubtreeIfNeeded()
        let controls = try [theme, tabPosition, statusBarPosition].map { try XCTUnwrap(form.control(for: $0), $0.name) }
        let frames = controls.map { form.view.convert($0.frame, from: $0.superview) }
        let widest = controls.map(\.intrinsicContentSize.width).max() ?? 0
        for (control, frame) in zip(controls, frames) {
            XCTAssertEqual(frame.width, widest, accuracy: 1, "\(control)")
            XCTAssertEqual(frame.maxX, frames[0].maxX, accuracy: 0.5, "\(control)")
        }
        let tabs = try XCTUnwrap(controls[1] as? NSSegmentedControl)
        XCTAssertEqual(tabs.segmentDistribution, .fillEqually, "The segments share the extra width")
    }

    /// The page redraws the preview when a setting it shows changes, wherever it's changed.
    func testPageDependsOnWhatThePreviewShows() {
        let form = SettingsFormRenderer(context: FakeSettingsConditionContext()).render(AppearanceGeneralPage().define())
        for setting in AppearanceThemePreview.reads {
            XCTAssertTrue(form.dependencies.settings.contains(setting), setting.name)
        }
        XCTAssertTrue(form.dependencies.notifications.contains(NSNotification.Name(kReloadAllProfiles)))
    }

    func testConfigurationReadsTheSettings() {
        let context = context(theme: .TAB_STYLE_MINIMAL, tabs: .rightTab, statusBarOnTop: false)
        context.values[stretchesTabs] = false
        let configuration = AppearanceThemePreview.configuration(context: context,
                                                                 systemAppearance: NSAppearance(named: .aqua)!)
        XCTAssertEqual(configuration.theme, .TAB_STYLE_MINIMAL)
        XCTAssertEqual(configuration.tabPosition, .rightTab)
        XCTAssertFalse(configuration.statusBarOnTop)
        XCTAssertFalse(configuration.stretchesTabs)
        XCTAssertTrue(configuration.isCompactWindow)
        XCTAssertTrue(configuration.tabBarIsVertical)
    }

    /// Light and Dark themes are light or dark whatever the system is. The others follow it.
    func testAppearanceFollowsTheThemeOrTheSystem() {
        let light = NSAppearance(named: .aqua)!
        let dark = NSAppearance(named: .darkAqua)!
        func isDark(_ theme: iTermPreferencesTabStyle, system: NSAppearance) -> Bool {
            AppearanceThemePreview.configuration(context: context(theme: theme), systemAppearance: system).dark
        }
        XCTAssertFalse(isDark(.TAB_STYLE_LIGHT, system: dark))
        XCTAssertFalse(isDark(.TAB_STYLE_LIGHT_HIGH_CONTRAST, system: dark))
        XCTAssertTrue(isDark(.TAB_STYLE_DARK, system: light))
        XCTAssertTrue(isDark(.TAB_STYLE_DARK_HIGH_CONTRAST, system: light))
        for theme in [iTermPreferencesTabStyle.TAB_STYLE_AUTOMATIC, .TAB_STYLE_COMPACT, .TAB_STYLE_MINIMAL] {
            XCTAssertFalse(isDark(theme, system: light), "\(theme.rawValue)")
            XCTAssertTrue(isDark(theme, system: dark), "\(theme.rawValue)")
        }
    }

    /// The tab bar is where the setting puts it, running the right way.
    func testTabBarFollowsItsLocation() throws {
        for themeValue in [iTermPreferencesTabStyle.TAB_STYLE_LIGHT, .TAB_STYLE_MINIMAL, .TAB_STYLE_COMPACT] {
            let top = try XCTUnwrap(try preview(context(theme: themeValue, tabs: .topTab)).tabBarFrame)
            let bottom = try XCTUnwrap(try preview(context(theme: themeValue, tabs: .bottomTab)).tabBarFrame)
            let left = try XCTUnwrap(try preview(context(theme: themeValue, tabs: .leftTab)).tabBarFrame)
            let right = try XCTUnwrap(try preview(context(theme: themeValue, tabs: .rightTab)).tabBarFrame)
            let name = "theme \(themeValue.rawValue)"
            XCTAssertEqual(top.width, size.width, name)
            XCTAssertEqual(bottom.width, size.width, name)
            XCTAssertEqual(bottom.maxY, size.height, "Flipped: the bottom is maxY. \(name)")
            XCTAssertLessThan(top.minY, bottom.minY, name)
            XCTAssertEqual(left.minX, 0, name)
            XCTAssertEqual(right.maxX, size.width, name)
            XCTAssertGreaterThan(left.height, left.width, name)
            XCTAssertGreaterThan(right.height, right.width, name)
        }
        XCTAssertEqual(try preview(context(tabs: .leftTab)).tabBar?.orientation, .verticalOrientation)
        XCTAssertEqual(try preview(context(tabs: .leftTab)).tabBar?.showAddTabButton, false,
                       "A vertical tab bar has no button to add a tab, as in a window")
        XCTAssertEqual(try preview(context(tabs: .topTab)).tabBar?.orientation, .horizontalOrientation)
    }

    /// A compact window with tabs at the bottom or right hides its buttons until the pointer nears
    /// the corner (PseudoTerminal's enableStoplightHotbox), so the preview shows none. Everywhere
    /// else they show.
    func testWindowButtonsShowWhereAWindowShowsThem() throws {
        let themes: [iTermPreferencesTabStyle] = [.TAB_STYLE_LIGHT, .TAB_STYLE_DARK, .TAB_STYLE_LIGHT_HIGH_CONTRAST,
                                                  .TAB_STYLE_DARK_HIGH_CONTRAST, .TAB_STYLE_AUTOMATIC,
                                                  .TAB_STYLE_MINIMAL, .TAB_STYLE_COMPACT]
        for theme in themes {
            for tabs in [PSMTabPosition.topTab, .bottomTab, .leftTab, .rightTab] {
                let preview = try preview(context(theme: theme, tabs: tabs))
                let buttons = preview.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSButton }
                XCTAssertEqual(buttons.count, 3)
                let compact = (theme == .TAB_STYLE_MINIMAL || theme == .TAB_STYLE_COMPACT)
                let hidden = compact && (tabs == .bottomTab || tabs == .rightTab)
                XCTAssertEqual(buttons.map(\.isHidden), Array(repeating: hidden, count: 3),
                               "theme \(theme.rawValue), tabs \(tabs.rawValue)")
            }
        }
    }

    /// Minimal's buttons sit centered in its taller tab bar, spaced wider, as iTermRootTerminalView
    /// puts them, not at the top of a title bar's height.
    func testMinimalWindowButtonsSitWhereAWindowPutsThem() throws {
        let preview = try preview(context(theme: .TAB_STYLE_MINIMAL, tabs: .topTab))
        let buttons = preview.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSButton }
        let tabBar = try XCTUnwrap(preview.tabBarFrame)
        XCTAssertEqual(buttons.count, 3)
        for button in buttons {
            XCTAssertEqual(button.frame.midY, tabBar.midY, accuracy: 1.5, "Centered in the tab bar")
        }
        if #available(macOS 26, *) {
            XCTAssertEqual(buttons[0].frame.minX, 9)
            XCTAssertEqual(buttons[1].frame.minX - buttons[0].frame.minX, 23)
        }
    }

    /// Every vertical tab bar has the search field and its buttons in a band at the top, as in a
    /// window. Horizontal ones don't.
    func testVerticalTabBarsHaveTheSearchBand() throws {
        for theme in [iTermPreferencesTabStyle.TAB_STYLE_AUTOMATIC, .TAB_STYLE_COMPACT, .TAB_STYLE_MINIMAL] {
            for tabs in [PSMTabPosition.topTab, .bottomTab, .leftTab, .rightTab] {
                let bar = try XCTUnwrap(preview(context(theme: theme, tabs: tabs)).tabBar)
                let vertical = (tabs == .leftTab || tabs == .rightTab)
                let field = bar.topAccessoryView?.subviews.first { $0 is NSSearchField }
                XCTAssertEqual(field != nil, vertical, "theme \(theme.rawValue), tabs \(tabs.rawValue)")
                if vertical {
                    XCTAssertGreaterThanOrEqual(bar.insets.top, TabBarSearchController.bandHeight)
                    XCTAssertTrue(try XCTUnwrap(field as? NSControl).refusesFirstResponder,
                                  "Tabbing mustn't reach a control in a picture")
                }
            }
        }
    }

    /// A compact window shows its number, and the name when it takes no room from the tabs,
    /// atop a vertical tab bar. Atop a right one, nothing holds the strip open without the
    /// number or the proxy icon.
    func testWindowIdentityAtopCompactVerticalTabBars() throws {
        guard iTermAdvancedSettingsModel.showWindowNameBesideTabs() == Int32(iTermWindowNameBesideTabsMode.whenCustom.rawValue) else {
            throw XCTSkip("Expects the default for showing the window name beside tabs")
        }
        var deemphasized = ObjCBool(false)
        let number = try XCTUnwrap(iTermWindowShortcutLabelTitlebarAccessoryViewController.string(forOrdinal: 1, deemphasized: &deemphasized))
        func identity(_ theme: iTermPreferencesTabStyle, _ tabs: PSMTabPosition, number: Bool, proxy: Bool = false) throws -> String? {
            let context = context(theme: theme, tabs: tabs)
            context.values[SettingReference(GlobalKey<Bool>.windowNumber)] = number
            context.values[SettingReference(GlobalKey<Bool>.enableProxyIcon)] = proxy
            let preview = try preview(context)
            XCTAssertEqual(preview.windowIdentityText, preview.configuration?.windowIdentity,
                           "The strip shows what the configuration says. Shown: \(preview.subviews.flatMap(\.subviews))")
            return preview.configuration?.windowIdentity
        }
        XCTAssertEqual(try identity(.TAB_STYLE_COMPACT, .rightTab, number: true), "\(number) zsh")
        XCTAssertNil(try identity(.TAB_STYLE_COMPACT, .rightTab, number: false))
        XCTAssertEqual(try identity(.TAB_STYLE_MINIMAL, .rightTab, number: false, proxy: true), "zsh")
        XCTAssertEqual(try identity(.TAB_STYLE_MINIMAL, .leftTab, number: false), "zsh")
        XCTAssertNil(try identity(.TAB_STYLE_COMPACT, .topTab, number: true), "Beside top tabs it would take room from them")
        XCTAssertNil(try identity(.TAB_STYLE_AUTOMATIC, .rightTab, number: true), "A window with a title bar shows it there")

        let bar = try XCTUnwrap(preview(context(theme: .TAB_STYLE_COMPACT, tabs: .rightTab)).tabBar)
        XCTAssertEqual(bar.insets.top, 24 + TabBarSearchController.bandHeight, "The strip, then the search band")
    }

    /// Light, Dark and Regular windows have a title bar above a top tab bar. Compact and Minimal
    /// windows put the tabs at the top.
    func testOnlyCompactWindowsPutTabsAtTheTop() throws {
        XCTAssertGreaterThan(try XCTUnwrap(try preview(context(theme: .TAB_STYLE_LIGHT)).tabBarFrame).minY, 0)
        XCTAssertGreaterThan(try XCTUnwrap(try preview(context(theme: .TAB_STYLE_AUTOMATIC)).tabBarFrame).minY, 0)
        XCTAssertEqual(try XCTUnwrap(try preview(context(theme: .TAB_STYLE_COMPACT)).tabBarFrame).minY, 0)
        XCTAssertEqual(try XCTUnwrap(try preview(context(theme: .TAB_STYLE_MINIMAL)).tabBarFrame).minY, 0)
    }

    func testStatusBarFollowsItsLocation() throws {
        for tabs in [PSMTabPosition.topTab, .bottomTab, .leftTab, .rightTab] {
            let topPreview = try preview(context(tabs: tabs, statusBarOnTop: true))
            let bottomPreview = try preview(context(tabs: tabs, statusBarOnTop: false))
            let top = try XCTUnwrap(topPreview.statusBarFrame)
            let bottom = try XCTUnwrap(bottomPreview.statusBarFrame)
            let topTabs = try XCTUnwrap(topPreview.tabBarFrame)
            XCTAssertLessThan(top.minY, bottom.minY, "tabs \(tabs.rawValue)")
            XCTAssertFalse(top.intersects(topTabs), "The status bar is beside the tab bar, not under it")
            XCTAssertFalse(bottom.intersects(try XCTUnwrap(bottomPreview.tabBarFrame)))
        }
    }

    /// The tab bar draws with the style a window with the theme uses.
    func testTabBarUsesTheThemesStyle() throws {
        XCTAssertTrue(try preview(context(theme: .TAB_STYLE_MINIMAL)).tabBar?.style is PSMMinimalTabStyle)
        let compact = try XCTUnwrap(try preview(context(theme: .TAB_STYLE_COMPACT)).tabBar?.style)
        XCTAssertTrue(compact is PSMYosemiteTabStyle || compact is PSMDarkTabStyle, "\(compact)")
        for themeValue in [iTermPreferencesTabStyle.TAB_STYLE_LIGHT, .TAB_STYLE_DARK, .TAB_STYLE_LIGHT_HIGH_CONTRAST,
                           .TAB_STYLE_DARK_HIGH_CONTRAST, .TAB_STYLE_AUTOMATIC, .TAB_STYLE_COMPACT, .TAB_STYLE_MINIMAL] {
            let style = try XCTUnwrap(try preview(context(theme: themeValue)).tabBar?.style)
            let expected = iTermTheme.sharedInstance().tabStyle(preferredStyle: themeValue,
                                                                 delegate: nil,
                                                                 effectiveAppearance: NSAppearance(named: .aqua)!)
            if themeValue != .TAB_STYLE_AUTOMATIC, themeValue != .TAB_STYLE_COMPACT, themeValue != .TAB_STYLE_MINIMAL {
                XCTAssertTrue(type(of: style) == type(of: expected), "theme \(themeValue.rawValue): \(style)")
            }
        }
    }

    func testTabBarDrawsAsInTheActiveWindow() throws {
        let bar = try XCTUnwrap(preview(context()).tabBar)
        XCTAssertNil(bar.window, "Not in a window, so nothing but the flag makes it active")
        XCTAssertTrue(bar.windowIsMainAndAppIsActive)
        XCTAssertTrue(bar.windowIsKeyForDrawing)
        for theme in [iTermPreferencesTabStyle.TAB_STYLE_LIGHT, .TAB_STYLE_AUTOMATIC, .TAB_STYLE_MINIMAL] {
            let style = try XCTUnwrap(preview(context(theme: theme)).tabBar?.style as? NSObject)
            XCTAssertEqual(style.value(forKey: "windowIsMainAndAppIsActive") as? Bool, true,
                           "\(type(of: style)) asks the bar")
        }

        let plain = PSMTabBarControl(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        XCTAssertFalse(plain.windowIsMainAndAppIsActive, "Without the flag, a bar in no window is inactive")
        XCTAssertFalse(plain.windowIsKeyForDrawing)
    }

    func testTabBarShowsExampleTabs() throws {
        let bar = try XCTUnwrap(try preview(context()).tabBar)
        XCTAssertEqual(bar.tabView?.numberOfTabViewItems, 3)
        XCTAssertEqual(bar.tabView?.selectedTabViewItem?.label, "zsh")
    }

    /// It's a picture: clicks don't reach the window buttons in it, nor does VoiceOver.
    func testPreviewTakesNoClicks() throws {
        let preview = try preview(context())
        XCTAssertNil(preview.hitTest(NSPoint(x: 10, y: 10)))
        XCTAssertNil(preview.hitTest(NSPoint(x: 300, y: 100)))
        XCTAssertEqual(preview.accessibilityChildren()?.count, 0)
        XCTAssertFalse(preview.isAccessibilityElement())
    }

    /// Nothing is rebuilt when nothing it shows changed, and it's rebuilt when something did.
    func testRebuildsOnlyWhenSomethingChanged() throws {
        let context = context()
        let preview = try preview(context)
        let bar = try XCTUnwrap(preview.tabBar)
        preview.refresh(in: context, enabled: true)
        XCTAssertTrue(preview.tabBar === bar)
        context.values[tabPosition] = Int(PSMTabPosition.leftTab.rawValue)
        preview.refresh(in: context, enabled: true)
        XCTAssertFalse(preview.tabBar === bar)
        XCTAssertEqual(preview.tabBar?.orientation, .verticalOrientation)
    }

    /// The appearance changes when the preview joins a window, after its first refresh. It must
    /// go on laying out what it shows, and lays it out as soon as it's built.
    func testLaysOutAfterTheAppearanceChanges() throws {
        let context = context(theme: .TAB_STYLE_LIGHT_HIGH_CONTRAST, tabs: .rightTab)
        let preview = AppearanceThemePreview()
        preview.frame = NSRect(origin: .zero, size: size)
        preview.refresh(in: context, enabled: true)
        XCTAssertEqual(try XCTUnwrap(preview.tabBarFrame).maxX, size.width, "Laid out when built")
        preview.viewDidChangeEffectiveAppearance()
        preview.frame = NSRect(origin: .zero, size: NSSize(width: size.width + 100, height: size.height))
        preview.layout()
        XCTAssertEqual(try XCTUnwrap(preview.tabBarFrame).maxX, size.width + 100)
        let bar = try XCTUnwrap(preview.tabBar)
        preview.refresh(in: context, enabled: true)
        XCTAssertFalse(preview.tabBar === bar, "The next refresh rebuilds for the new appearance")
    }
}

final class TabBarSettingsOptionsTests: XCTestCase {
    func testAttachedToTitleBar() {
        func attached(_ style: iTermPreferencesTabStyle, _ position: PSMTabPosition) -> Bool? {
            TabBarSettingsOptions.value(of: .attachedToTitleBar, preferredStyle: style, tabPosition: position) as? Bool
        }
        XCTAssertEqual(attached(.TAB_STYLE_COMPACT, .topTab), false)
        XCTAssertEqual(attached(.TAB_STYLE_COMPACT, .leftTab), true)
        XCTAssertEqual(attached(.TAB_STYLE_COMPACT, .bottomTab), true)
        XCTAssertEqual(attached(.TAB_STYLE_MINIMAL, .topTab), true)
        XCTAssertEqual(attached(.TAB_STYLE_LIGHT, .topTab), true)
    }

    func testCompactFoldsNoSubtitle() {
        XCTAssertEqual(TabBarSettingsOptions.value(of: .foldsSubtitleIntoTitle, preferredStyle: .TAB_STYLE_COMPACT,
                                                   tabPosition: .topTab) as? Bool, false)
        XCTAssertEqual(TabBarSettingsOptions.value(of: .foldsSubtitleIntoTitle, preferredStyle: .TAB_STYLE_DARK,
                                                   tabPosition: .topTab) as? Bool, true)
    }

    /// A window decides these itself.
    func testWindowStateOptionsAreLeftToTheWindow() {
        for option in [PSMTabBarControlOptionKey.minimalBackgroundAlphaValue, .dimmingAmount, .dragEdgeHeight,
                       .textColor, .puaFontProvider] {
            XCTAssertNil(TabBarSettingsOptions.value(of: option, preferredStyle: .TAB_STYLE_LIGHT, tabPosition: .topTab),
                         option.rawValue)
        }
    }
}
