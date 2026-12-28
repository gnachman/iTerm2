//
//  AppearanceThemePreview.swift
//  iTerm2
//
//  A preview of a terminal window under Settings › Appearance › General's theme, tab bar and
//  status bar settings, at actual size. It's built from the parts windows use: the real tab bar
//  in the theme's tab style, the system's window buttons and title bar material, and the default
//  profile's font and colors. It's a picture: it takes no clicks and VoiceOver skips it.
//

import AppKit

final class AppearanceThemePreview: NSView, SettingsFormCustomView, SettingsFormStretchingView {
    static let height: CGFloat = 220

    /// The settings the preview shows. List them with the node's reads(_:changes:).
    static let reads: Set<SettingReference> = [
        SettingReference(GlobalKey<Int>.tabStyleWithAutomaticOption),
        SettingReference(GlobalKey<Int>.tabViewType),
        SettingReference(GlobalKey<Int>.statusBarPosition),
        SettingReference(GlobalKey<Bool>.stretchTabsToFillBar),
        SettingReference(GlobalKey<Bool>.tabsHaveCloseButton),
        SettingReference(GlobalKey<Bool>.hideTabNumber),
        SettingReference(GlobalKey<Bool>.windowNumber),
        SettingReference(GlobalKey<Bool>.enableProxyIcon),
    ]

    /// Posted when the default profile, whose font and colors the preview uses, may have changed.
    static let changes = [NSNotification.Name(kReloadAllProfiles), .reloadAddressBook]

    /// What the preview shows. It's built again when this changes.
    struct Configuration: Equatable {
        var theme: iTermPreferencesTabStyle
        var tabPosition: PSMTabPosition
        var statusBarOnTop: Bool
        var stretchesTabs: Bool
        var tabsHaveCloseButtons: Bool
        var hidesTabNumbers: Bool
        var showsWindowNumber: Bool
        var showsProxyIcon: Bool
        /// The appearance of the window: the theme's, or the system's for themes that follow it.
        var dark: Bool
        var background: NSColor
        var foreground: NSColor
        var cursor: NSColor
        var font: NSFont

        /// Minimal and Compact windows have no title bar.
        var isCompactWindow: Bool {
            theme == .TAB_STYLE_MINIMAL || theme == .TAB_STYLE_COMPACT
        }

        var tabBarIsVertical: Bool {
            tabPosition == .leftTab || tabPosition == .rightTab
        }

        /// What's atop a compact window's vertical tab bar besides the window buttons: the
        /// window's number and name, or nil for nothing. As the root terminal view and
        /// PseudoTerminal decide it for a window with no name of its own.
        var windowIdentity: String? {
            guard isCompactWindow, tabBarIsVertical else {
                return nil
            }
            // Atop a right tab bar, the name takes no room only when something else holds the
            // strip open. A left one always has the window buttons there.
            let nameIsFree = tabPosition == .leftTab || showsWindowNumber || showsProxyIcon
            let modes = iTermWindowNameBesideTabsMode(rawValue: Int32(iTermAdvancedSettingsModel.showWindowNameBesideTabs()))
            let showsName = (nameIsFree && modes != .never) || modes == .always
            var parts = [String]()
            if showsWindowNumber {
                var deemphasized = ObjCBool(false)
                parts.append(iTermWindowShortcutLabelTitlebarAccessoryViewController.string(forOrdinal: 1,
                                                                                            deemphasized: &deemphasized))
            }
            if showsName {
                parts.append(AppearanceThemePreview.tabTitles[0])
            }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
    }

    private(set) var configuration: Configuration?
    /// Set when the appearance changes, so the next refresh rebuilds even if the settings didn't.
    private var appearanceChanged = false
    private let frameView = PreviewFrameView()
    /// The real tab bar the preview shows.
    private(set) var tabBar: iTermTabBarControlView?
    private var tabView: NSTabView?
    private var tabBarDelegate: PreviewTabBarDelegate?
    /// The search field and buttons atop a vertical tab bar.
    private var tabBarSearch: TabBarSearchController?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: Self.height))
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: Self.height).isActive = true
        addSubview(frameView)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    // A picture: the window buttons in it mustn't close the Settings window.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func accessibilityChildren() -> [Any]? { [] }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        let configuration = Self.configuration(context: context, systemAppearance: effectiveAppearance)
        guard configuration != self.configuration || appearanceChanged else {
            return
        }
        DLog("Show \(configuration)")
        self.configuration = configuration
        appearanceChanged = false
        rebuild(configuration)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // A theme that follows the system changes with it. The next refresh rebuilds. Until
        // then, keep laying out what's shown: this happens when the preview joins a window,
        // after its first refresh.
        appearanceChanged = true
    }

    override func layout() {
        super.layout()
        frameView.frame = bounds
        if let configuration {
            layOut(configuration)
        }
    }

    /// Where the status bar is, in the preview's coordinates.
    var statusBarFrame: NSRect? {
        frameView.subviews.first { $0.identifier == Self.statusBarIdentifier }.map { convert($0.frame, from: frameView) }
    }

    /// What the strip atop a compact window's vertical tab bar says, if it's shown.
    var windowIdentityText: String? {
        (frameView.subviews.first { $0.identifier == Self.windowIdentityIdentifier } as? NSTextField)?.stringValue
    }

    /// Where the tab bar is, in the preview's coordinates.
    var tabBarFrame: NSRect? {
        tabBar.map { convert($0.frame, from: frameView) }
    }

    // MARK: - Settings

    static func configuration(context: SettingsConditionContext, systemAppearance: NSAppearance) -> Configuration {
        func int(_ key: GlobalKey<Int>) -> Int32? {
            SettingsValueConversion.convert(context.value(of: SettingReference(key)), to: Int.self).map { Int32($0) }
        }
        func bool(_ key: GlobalKey<Bool>, _ defaultValue: Bool) -> Bool {
            SettingsValueConversion.convert(context.value(of: SettingReference(key)), to: Bool.self) ?? defaultValue
        }
        let theme = int(.tabStyleWithAutomaticOption).flatMap(iTermPreferencesTabStyle.init(rawValue:)) ?? .TAB_STYLE_AUTOMATIC
        let dark: Bool
        switch theme {
        case .TAB_STYLE_LIGHT, .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            dark = false
        case .TAB_STYLE_DARK, .TAB_STYLE_DARK_HIGH_CONTRAST:
            dark = true
        default:
            dark = systemAppearance.it_isDark
        }
        let profile = ProfileModel.sharedInstance().defaultProfile()
        func color(_ key: String, _ fallback: NSColor) -> NSColor {
            profile.flatMap { iTermProfilePreferences.color(forKey: key, dark: dark, profile: $0) } ?? fallback
        }
        let font = profile.flatMap {
            iTermProfilePreferences.font(forKey: KEY_NORMAL_FONT, inProfile: $0, ligaturesEnabled: false)
        } ?? NSFont.userFixedPitchFont(ofSize: 12) ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        return Configuration(
            theme: theme,
            tabPosition: int(.tabViewType).flatMap(PSMTabPosition.init(rawValue:)) ?? .topTab,
            statusBarOnTop: int(.statusBarPosition) != Int32(iTermStatusBarPosition.bottom.rawValue),
            stretchesTabs: bool(.stretchTabsToFillBar, true),
            tabsHaveCloseButtons: bool(.tabsHaveCloseButton, true),
            hidesTabNumbers: bool(.hideTabNumber, false),
            showsWindowNumber: bool(.windowNumber, true),
            showsProxyIcon: bool(.enableProxyIcon, false),
            dark: dark,
            background: color(KEY_BACKGROUND_COLOR, dark ? .black : .white),
            foreground: color(KEY_FOREGROUND_COLOR, dark ? .white : .black),
            cursor: color(KEY_CURSOR_COLOR, dark ? .white : .black),
            font: font)
    }

    // MARK: - Building

    private func rebuild(_ configuration: Configuration) {
        frameView.subviews.forEach { $0.removeFromSuperview() }
        frameView.appearance = NSAppearance(named: configuration.dark ? .darkAqua : .aqua)
        frameView.configuration = configuration
        let delegate = PreviewTabBarDelegate(configuration: configuration)
        tabBarDelegate = delegate

        let tabView = NSTabView()
        tabView.tabViewType = .noTabsNoBorder
        let bar = iTermTabBarControlView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        bar.style = iTermTheme.sharedInstance().tabStyle(preferredStyle: configuration.theme,
                                                          delegate: delegate,
                                                          effectiveAppearance: frameView.effectiveAppearance)
        // Before the delegate, which the tab bar asks about its tab view when it's set.
        bar.tabView = tabView
        tabView.delegate = bar
        bar.delegate = delegate
        // This also decides whether there's a button to add a tab.
        bar.orientation = configuration.tabBarIsVertical ? .verticalOrientation : .horizontalOrientation
        // Which side the content is on, for styles that outline the tabs on that side.
        bar.tabLocation = Int32(configuration.tabPosition.rawValue)
        bar.hideForSingleTab = false
        // It shows a window being used, not the background window it is to Settings.
        bar.drawsAsIfInActiveWindow = true
        bar.setTabsHaveCloseButtons(configuration.tabsHaveCloseButtons)
        bar.disableTabClose = !iTermAdvancedSettingsModel.tabCloseButtonsAlwaysVisible()
        bar.cellMinWidth = configuration.hidesTabNumbers ? iTermAdvancedSettingsModel.minCompactTabWidth() : iTermAdvancedSettingsModel.minTabWidth()
        bar.sizeCellsToFit = iTermAdvancedSettingsModel.useUnevenTabs()
        bar.stretchCellsToFit = configuration.stretchesTabs
        bar.cellOptimumWidth = iTermAdvancedSettingsModel.optimumTabWidth()
        bar.updateHeight(withDefault: Self.tabBarHeight(configuration))
        for title in Self.tabTitles {
            let item = NSTabViewItem(identifier: PreviewTab())
            item.label = title
            item.view = NSView()
            tabView.addTabViewItem(item)
        }
        tabView.selectTabViewItem(at: 0)
        self.tabView = tabView
        tabBarSearch = nil
        if configuration.tabBarIsVertical {
            let search = TabBarSearchController()
            // Not even Tab reaches them.
            for control in [search.searchField, search.newTabButton, search.orderButton, search.sortButton] as [NSControl] {
                control.refusesFirstResponder = true
            }
            bar.topAccessoryBandHeight = TabBarSearchController.bandHeight
            bar.topAccessoryView = search.accessoryView
            search.accessoryView.appearance = bar.style.accessoryAppearance
            tabBarSearch = search
        }
        self.tabBar = bar

        frameView.addSubview(PreviewTerminalView(configuration: configuration))
        // One behind the title bar, one behind a tab bar that isn't at the top. Above the
        // terminal, like the status bar's: the material draws nothing with nothing beneath it.
        if !configuration.isCompactWindow {
            frameView.addSubview(Self.makeChrome(behindTitleBar: true))
            frameView.addSubview(Self.makeChrome(behindTitleBar: false))
        }
        frameView.addSubview(Self.makeStatusBar(configuration))
        frameView.addSubview(bar)
        if !configuration.isCompactWindow {
            frameView.addSubview(Self.makeTitle())
        }
        for button in Self.makeWindowButtons() {
            frameView.addSubview(button)
        }
        if let identity = configuration.windowIdentity {
            frameView.addSubview(Self.makeWindowIdentity(identity))
        }
        // Now, too: a rebuild during the window's layout pass wouldn't get another.
        frameView.frame = bounds
        layOut(configuration)
        needsLayout = true
    }

    /// Example tab titles: commands, the same in every language.
    fileprivate static let tabTitles = ["zsh", "vim", "htop"]

    fileprivate static func tabBarHeight(_ configuration: Configuration) -> CGFloat {
        // As PseudoTerminal's classicTabBarHeight.
        if configuration.theme == .TAB_STYLE_MINIMAL {
            return iTermAdvancedSettingsModel.compactMinimalTabBarHeight()
        }
        if configuration.isCompactWindow {
            return iTermAdvancedSettingsModel.defaultTabBarHeight()
        }
        if #available(macOS 26, *), usesTahoeTabs(configuration) {
            return PSMTahoeTabStyle.horizontalTabBarHeight
        }
        return iTermAdvancedSettingsModel.defaultTabBarHeight()
    }

    private static func usesTahoeTabs(_ configuration: Configuration) -> Bool {
        guard #available(macOS 26, *), !configuration.isCompactWindow else {
            return false
        }
        return !iTermAdvancedSettingsModel.useSequoiaStyleTabs()
    }

    /// The title bar's material, as behind a window's title bar, tab bar, and status bar.
    private static func makeTitleBarMaterial() -> NSVisualEffectView {
        let effect = NSVisualEffectView()
        effect.material = .titlebar
        effect.blendingMode = .withinWindow
        effect.state = .active
        return effect
    }

    /// Behind the title bar (and a top tab bar), or behind a tab bar elsewhere. Laid out with the
    /// rest; hidden where unused.
    private static func makeChrome(behindTitleBar: Bool) -> NSView {
        let view: NSView
        if #available(macOS 27, *), behindTitleBar {
            // macOS 27 fills a window's title bar with the window's background color, as a
            // vertical tab bar fills itself around its track (PSMTahoeTabStyle's
            // verticalBarBackgroundColor). The status bar keeps the material.
            view = PreviewSolidView(color: .windowBackgroundColor)
        } else {
            view = makeTitleBarMaterial()
        }
        view.identifier = chromeIdentifier
        return view
    }

    private static let chromeIdentifier = NSUserInterfaceItemIdentifier("chrome")
    private static let titleIdentifier = NSUserInterfaceItemIdentifier("title")
    private static let statusBarIdentifier = NSUserInterfaceItemIdentifier("statusBar")
    private static let windowIdentityIdentifier = NSUserInterfaceItemIdentifier("windowIdentity")

    private static func makeWindowIdentity(_ text: String) -> NSView {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.titleBarFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = NSColor.labelColor.withAlphaComponent(0.75)
        label.lineBreakMode = .byTruncatingTail
        label.identifier = windowIdentityIdentifier
        return label
    }

    private static func makeTitle() -> NSView {
        let label = NSTextField(labelWithString: tabTitles[0])
        label.font = NSFont.titleBarFont(ofSize: 0)
        label.alignment = .center
        label.textColor = .labelColor
        label.identifier = titleIdentifier
        return label
    }

    private static func makeWindowButtons() -> [NSButton] {
        let mask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        return [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap {
            NSWindow.standardWindowButton($0, for: mask)
        }
    }

    private static func makeStatusBar(_ configuration: Configuration) -> NSView {
        let container: NSView
        let textColor: NSColor
        if configuration.theme == .TAB_STYLE_MINIMAL {
            // Minimal draws no backing behind the status bar: it's the terminal's color.
            container = PreviewSolidView(color: configuration.background)
            textColor = configuration.foreground
        } else {
            container = makeTitleBarMaterial()
            textColor = .labelColor
        }
        container.identifier = statusBarIdentifier
        // Example components: a directory and a time, as the status bar shows them.
        let time = DateFormatter.localizedString(from: Date(timeIntervalSinceReferenceDate: 9 * 3600 + 41 * 60),
                                                 dateStyle: .none,
                                                 timeStyle: .short)
        let stack = NSStackView(views: ["~/src", time].map { text in
            let label = NSTextField(labelWithString: text)
            label.font = NSFont.systemFont(ofSize: 12)
            label.textColor = textColor
            return label
        })
        stack.orientation = .horizontal
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        return container
    }

    // MARK: - Layout

    private enum Metrics {
        static let titleBarHeight: CGFloat = 28
        /// From the window's edge to the first window button, and the room the buttons take.
        static let windowButtonsLeading: CGFloat = 7
        static let windowButtonsStride: CGFloat = 20
        static let windowButtonsWidth: CGFloat = 69 + 6
        /// Atop a compact window's left tab bar, room for the window buttons.
        static let compactVerticalTabBarTopInset: CGFloat = 24
        static let verticalTabBarMaximumFraction: CGFloat = 0.4
        /// From the tab bar's edge to the window's number atop a right tab bar.
        static let windowIdentityMargin: CGFloat = 6
    }

    /// Where a compact window draws its own window buttons, from its top-left corner, as
    /// iTermRootTerminalView's frameForStandardWindowButtons, leftInsetForWindowButtons and
    /// strideForWindowButtons: the first button's x, the distance between buttons, and the
    /// buttons' bottom edge.
    private static func compactWindowButtons(_ configuration: Configuration) -> (x: CGFloat, stride: CGFloat, bottom: CGFloat) {
        // A 25-point strip with the buttons 4 points above its bottom, moved down to center it
        // in Minimal's taller top or bottom tab bar.
        let stripHeight: CGFloat = 25
        let buttonsAboveStripBottom: CGFloat = 4
        let minimal = configuration.theme == .TAB_STYLE_MINIMAL
        let tall = minimal && !configuration.tabBarIsVertical
        let offset = tall ? (iTermAdvancedSettingsModel.compactMinimalTabBarHeight() - stripHeight) / 2 : 0
        let stripTop = offset - 1
        let bottom = stripTop + stripHeight - buttonsAboveStripBottom
        let stripInset: CGFloat
        let leading: CGFloat
        let stride: CGFloat
        if #available(macOS 26, *) {
            switch configuration.theme {
            case .TAB_STYLE_MINIMAL:
                (stripInset, leading, stride) = (6.5, 2.5, 23)
            case .TAB_STYLE_COMPACT:
                (stripInset, leading, stride) = (3, 9, 20)
            default:
                (stripInset, leading, stride) = (0, 6, 20)
            }
        } else {
            (stripInset, leading, stride) = (minimal ? max(0, offset) : 0, 6, 20)
        }
        return (x: stripInset + leading, stride: stride, bottom: bottom)
    }

    private func layOut(_ configuration: Configuration) {
        guard let tabBar else {
            return
        }
        let views = frameView.subviews
        let chromes = views.filter { $0.identifier == Self.chromeIdentifier }
        let title = views.first { $0.identifier == Self.titleIdentifier }
        let statusBar = views.first { $0.identifier == Self.statusBarIdentifier }
        let terminal = views.first { $0 is PreviewTerminalView }
        let buttons = views.compactMap { $0 as? NSButton }
        let identity = views.first { $0.identifier == Self.windowIdentityIdentifier }

        var content = frameView.bounds
        let tabBarHeight = Self.tabBarHeight(configuration)
        let verticalWidth = min(CGFloat(iTermPreferences.float(forKey: kPreferenceKeyLeftTabBarWidth)),
                                content.width * Metrics.verticalTabBarMaximumFraction)
        let tahoe = Self.usesTahoeTabs(configuration)
        // Where the window buttons go: a strip at the top of this rect, or none if they are hidden.
        var buttonsStrip = NSRect.zero

        if configuration.isCompactWindow {
            switch configuration.tabPosition {
            case .topTab:
                tabBar.frame = cut(&content, tabBarHeight, from: .minYEdge)
                tabBar.insets = NSEdgeInsets(top: 0, left: Metrics.windowButtonsWidth, bottom: 0, right: 0)
                buttonsStrip = tabBar.frame
            case .leftTab:
                tabBar.frame = cut(&content, verticalWidth, from: .minXEdge)
                tabBar.insets = NSEdgeInsets(top: Metrics.compactVerticalTabBarTopInset, left: 0, bottom: 0, right: 0)
                buttonsStrip = NSRect(x: tabBar.frame.minX, y: tabBar.frame.minY,
                                      width: tabBar.frame.width, height: Metrics.compactVerticalTabBarTopInset)
                identity?.frame = NSRect(x: tabBar.frame.minX + Metrics.windowButtonsWidth, y: tabBar.frame.minY,
                                         width: tabBar.frame.width - Metrics.windowButtonsWidth,
                                         height: Metrics.compactVerticalTabBarTopInset)
            case .rightTab:
                tabBar.frame = cut(&content, verticalWidth, from: .maxXEdge)
                // Room for the window's number and name, if there's any to show.
                let top: CGFloat = identity == nil ? 0 : Metrics.compactVerticalTabBarTopInset
                tabBar.insets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
                identity?.frame = NSRect(x: tabBar.frame.minX + Metrics.windowIdentityMargin, y: tabBar.frame.minY,
                                         width: tabBar.frame.width - 2 * Metrics.windowIdentityMargin,
                                         height: top)
            case .bottomTab:
                tabBar.frame = cut(&content, tabBarHeight, from: .maxYEdge)
                tabBar.insets = NSEdgeInsetsZero
            @unknown default:
                break
            }
        } else {
            let titleBar = cut(&content, Metrics.titleBarHeight, from: .minYEdge)
            title?.frame = titleBar.insetBy(dx: Metrics.windowButtonsWidth, dy: 0)
            if let title {
                let height = title.fittingSize.height
                title.frame = NSRect(x: title.frame.minX, y: titleBar.midY - height / 2,
                                     width: title.frame.width, height: height)
            }
            buttonsStrip = titleBar
            var chromeFrames = [titleBar]
            switch configuration.tabPosition {
            case .topTab:
                tabBar.frame = cut(&content, tabBarHeight, from: .minYEdge)
                tabBar.insets = tahoe ? NSEdgeInsets(top: 0, left: 8, bottom: 8, right: 8) : NSEdgeInsetsZero
                chromeFrames[0] = titleBar.union(tabBar.frame)
            case .bottomTab:
                tabBar.frame = cut(&content, tabBarHeight, from: .maxYEdge)
                tabBar.insets = tahoe ? NSEdgeInsets(top: 3.5, left: 8, bottom: 4.5, right: 8) : NSEdgeInsetsZero
                chromeFrames.append(tabBar.frame)
            case .leftTab:
                tabBar.frame = cut(&content, verticalWidth, from: .minXEdge)
                tabBar.insets = tahoe ? NSEdgeInsets(top: 0, left: 8, bottom: 8, right: 8) : NSEdgeInsetsZero
                chromeFrames.append(tabBar.frame)
            case .rightTab:
                tabBar.frame = cut(&content, verticalWidth, from: .maxXEdge)
                tabBar.insets = tahoe ? NSEdgeInsets(top: 0, left: 8, bottom: 8, right: 8) : NSEdgeInsetsZero
                chromeFrames.append(tabBar.frame)
            @unknown default:
                break
            }
            // The title bar's material, under the title bar and the tab bar: a top tab bar is an
            // accessory of the title bar, and a tab bar elsewhere has a backing of the same
            // material.
            for (i, chrome) in chromes.enumerated() {
                chrome.isHidden = i >= chromeFrames.count
                chrome.frame = chrome.isHidden ? .zero : chromeFrames[i]
            }
        }

        if let identity {
            // Centered in its strip.
            let height = identity.fittingSize.height
            identity.frame = NSRect(x: identity.frame.minX, y: identity.frame.midY - height / 2,
                                    width: identity.frame.width, height: height)
        }
        if configuration.tabBarIsVertical {
            // The search field's band, as PseudoTerminal's tabBarInsets.
            tabBar.insets.top += TabBarSearchController.bandHeight
        }

        let statusBarHeight = iTermGetStatusBarHeight()
        if configuration.statusBarOnTop {
            statusBar?.frame = cut(&content, statusBarHeight, from: .minYEdge)
        } else {
            statusBar?.frame = cut(&content, statusBarHeight, from: .maxYEdge)
        }
        terminal?.frame = content

        // With nowhere for them, a compact window's buttons stay hidden until the pointer
        // nears the corner, as with tabs at the bottom or right.
        for button in buttons {
            button.isHidden = (buttonsStrip == .zero)
        }
        let compactButtons = configuration.isCompactWindow ? Self.compactWindowButtons(configuration) : nil
        for (i, button) in buttons.enumerated() {
            let size = button.frame.size
            if let compactButtons {
                button.frame = NSRect(x: compactButtons.x + CGFloat(i) * compactButtons.stride,
                                      y: compactButtons.bottom - size.height,
                                      width: size.width,
                                      height: size.height)
            } else {
                button.frame = NSRect(x: buttonsStrip.minX + Metrics.windowButtonsLeading + CGFloat(i) * Metrics.windowButtonsStride,
                                      y: buttonsStrip.minY + (min(buttonsStrip.height, Metrics.titleBarHeight) - size.height) / 2,
                                      width: size.width,
                                      height: size.height)
            }
        }
        tabBar.updateWithoutAnimation()
    }
}

/// Takes `amount` off `rect` at `edge` (the top is minY, in a flipped view), leaving the rest in
/// `rect`.
private func cut(_ rect: inout NSRect, _ amount: CGFloat, from edge: CGRectEdge) -> NSRect {
    let (slice, rest) = rect.divided(atDistance: amount, from: edge)
    rect = rest
    return slice
}

/// The preview's window: rounded corners, a border, and the terminal's color behind everything.
private final class PreviewFrameView: NSView {
    var configuration: AppearanceThemePreview.Configuration? {
        didSet {
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // As a terminal window's, before it's measured.
        layer?.cornerRadius = iTermWindowCornerRadiusDetector.fallbackCornerRadius
        layer?.masksToBounds = true
        layer?.borderWidth = 1
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = configuration?.background.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
    }
}

private final class PreviewSolidView: NSView {
    private let color: NSColor

    init(color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = color.cgColor
    }
}

/// A few lines of a shell session in the profile's font and colors.
private final class PreviewTerminalView: NSView {
    private let configuration: AppearanceThemePreview.Configuration
    init(configuration: AppearanceThemePreview.Configuration) {
        self.configuration = configuration
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    /// Example shell output: commands and file names, the same in every language.
    private static let lines = ["% ls", "Applications  Documents  Downloads  Music  Pictures", "% "]

    override func draw(_ dirtyRect: NSRect) {
        configuration.background.set()
        dirtyRect.fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: configuration.font,
                                                         .foregroundColor: configuration.foreground]
        let lineHeight = ceil(configuration.font.ascender - configuration.font.descender + configuration.font.leading)
        var y = bounds.minY + 4
        let x = bounds.minX + 5
        var lastWidth: CGFloat = 0
        for line in Self.lines {
            let string = NSAttributedString(string: line, attributes: attributes)
            string.draw(at: NSPoint(x: x, y: y))
            lastWidth = string.size().width
            y += lineHeight
        }
        // The cursor after the last prompt.
        let cellWidth = NSAttributedString(string: "M", attributes: attributes).size().width
        configuration.cursor.set()
        NSRect(x: x + lastWidth, y: y - lineHeight, width: cellWidth, height: lineHeight).fill()
    }
}

/// Answers the preview's tab bar as a window answers its own.
private final class PreviewTabBarDelegate: NSObject, PSMTabBarControlDelegate, PSMMinimalTabStyleDelegate {
    private let configuration: AppearanceThemePreview.Configuration

    init(configuration: AppearanceThemePreview.Configuration) {
        self.configuration = configuration
    }

    func tabView(_ tabView: NSTabView, updateStateFor tabViewItem: NSTabViewItem) {}

    // The tab bar asks this whether or not it's implemented. Nothing is dragged in a picture.
    func tabViewShouldAllowDrag(onAddTabButton tabView: NSTabView) -> Bool { false }

    // The tab bar asks this whether or not it's implemented.
    func tabViewDesiredTabBarHeight(_ tabView: NSTabView?) -> CGFloat {
        AppearanceThemePreview.tabBarHeight(configuration)
    }

    func tabView(_ tabView: PSMTabBarControl, valueOfOption option: PSMTabBarControlOptionKey) -> Any? {
        switch option {
        case .minimalBackgroundAlphaValue:
            return 1.0
        case .dimmingAmount, .dragEdgeHeight:
            return 0.0
        case .textColor:
            return configuration.theme == .TAB_STYLE_MINIMAL ? configuration.foreground : nil
        default:
            return TabBarSettingsOptions.value(of: option,
                                               preferredStyle: configuration.theme,
                                               tabPosition: configuration.tabPosition)
        }
    }

    func minimalTabStyleBackgroundColor() -> NSColor? {
        configuration.background
    }
}

/// An example tab's identifier. The tab bar asks a tab's identifier these, implemented or not.
private final class PreviewTab: NSObject, PSMTabBarControlRepresentedObjectIdentifierProtocol {
    @objc func isProcessing() -> Bool { false }
    @objc func setIsProcessing(_ processing: Bool) {}
    @objc func icon() -> NSImage? { nil }
    @objc func setIcon(_ icon: NSImage?) {}
    @objc func objectCount() -> Int32 { 0 }
    @objc func setObjectCount(_ objectCount: Int32) {}
    @objc func psmTabGraphic() -> NSImage? { nil }
    @objc func psmTabStatusSubtitleColor() -> NSColor? { nil }
    @objc func psmTabRichLines() -> [PSMTabRichLine]? { nil }
}
