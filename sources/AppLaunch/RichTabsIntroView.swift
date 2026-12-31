//
//  RichTabsIntroView.swift
//  iTerm2SharedARC
//
//  Introduces rich tabs in the style of the What's New window: a title, a
//  picture of the same tabs without and with rich content, and a short
//  description. It's a page of the What's New window and the body of the
//  window that turns rich tabs on (RichTabsIntroWindowController).
//

import AppKit

@objc(iTermRichTabsIntroView)
final class RichTabsIntroView: NSView {
    // The size of every page in the What's New window.
    static let size = NSSize(width: 625, height: 343)
    private static let sideMargin: CGFloat = 20

    static var featureName: String {
        return String(localized: "RichTabsIntro.Title",
                      defaultValue: "Rich Tabs",
                      comment: "Name of the feature that shows several lines of information in each tab, used as a title")
    }

    private let turnOnHandler: (() -> Void)?

    // With a handler, there's a button under the description that calls it.
    @objc(initWithTurnOnHandler:)
    init(turnOnHandler: (() -> Void)?) {
        self.turnOnHandler = turnOnHandler
        super.init(frame: NSRect(origin: .zero, size: Self.size))

        let width = Self.size.width - Self.sideMargin * 2
        let title = NSTextField(labelWithString: Self.featureName)
        title.font = NSFont.systemFont(ofSize: 28, weight: .ultraLight)
        title.alignment = .center
        title.frame = NSRect(x: Self.sideMargin, y: 289, width: width, height: 34)
        addSubview(title)

        let illustration = RichTabsIllustrationView(frame: NSRect(x: Self.sideMargin, y: 94, width: width, height: 190))
        addSubview(illustration)

        let detail = NSTextField(wrappingLabelWithString: String(
            localized: "RichTabsIntro.Detail",
            defaultValue: "Each tab can show its directory, its job, and whether Claude Code is working or waiting for you. Choose what to show in “\(SettingsPathReference.profileWindow.path)”.",
            comment: "Description of rich tabs. %@ is the path to a page in Settings, such as “Settings › Profiles › Window”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form. Claude Code is a product name."))
        detail.alignment = .center
        detail.isSelectable = false
        detail.frame = NSRect(x: Self.sideMargin, y: 36, width: width, height: 52)
        addSubview(detail)

        if turnOnHandler != nil {
            let button = NSButton(title: String(localized: "RichTabsIntro.TurnOnEllipsis",
                                                defaultValue: "Turn On…",
                                                comment: "Button that opens a window where the user turns on rich tabs"),
                                  target: self,
                                  action: #selector(turnOn(_:)))
            button.bezelStyle = .rounded
            button.sizeToFit()
            button.frame.origin = NSPoint(x: round((Self.size.width - button.frame.width) / 2), y: 4)
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    @objc private func turnOn(_ sender: Any?) {
        turnOnHandler?()
    }
}

// The same three tabs twice: as they look by default, and with rich content.
// Drawn rather than an image so it matches the appearance and real tabs.
private final class RichTabsIllustrationView: NSView {
    private struct Tab {
        var title: String
        var directory: String
        var job: String
        var status: String
        var color: String

        var plainLines: [PSMTabRichLine] {
            return [Self.line(title, scale: 1, bold: false, secondary: false)]
        }

        var richLines: [PSMTabRichLine] {
            let escape = EscapeHTMLBuiltInFunction.escape
            return [Self.line(title,
                              scale: 1,
                              bold: true,
                              secondary: false,
                              spacingAfter: TabContentSlot.titleSpacing),
                    Self.line(directory, scale: 0.85, bold: false, secondary: true),
                    Self.line("\(escape(job)) <font color=\"\(color)\">\(escape(status))</font>",
                              scale: 0.85,
                              bold: false,
                              secondary: true,
                              htmlMode: .HTML)]
        }

        private static func line(_ text: String,
                                 scale: CGFloat,
                                 bold: Bool,
                                 secondary: Bool,
                                 htmlMode: PSMHTMLTitleMode = .plainText,
                                 spacingAfter: CGFloat = 0) -> PSMTabRichLine {
            return PSMTabRichLine(text: text,
                                  scale: scale,
                                  bold: bold,
                                  italic: false,
                                  color: nil,
                                  secondary: secondary,
                                  lineBreakMode: .byTruncatingTail,
                                  collapsesWhenEmpty: false,
                                  htmlMode: htmlMode,
                                  spacingAfter: spacingAfter)
        }
    }

    // Localization unneeded: sample data, as a terminal would show it
    private let tabs = [
        Tab(title: "Fix login bug", directory: "~/src/website", job: "claude", status: "Working", color: "#34c759"),
        Tab(title: "Update docs", directory: "~/src/docs", job: "claude", status: "Waiting", color: "#ff9500"),
        Tab(title: "Server", directory: "~/src/api", job: "npm", status: "", color: "#34c759")]

    private let baseFont = NSFont.systemFont(ofSize: 11)
    private let barPadding: CGFloat = 7
    private let tabSpacing: CGFloat = 3
    private let tabPadding: CGFloat = 6

    override init(frame: NSRect) {
        super.init(frame: frame)
        let arrowSize = NSSize(width: 32, height: 32)
        let arrow = NSImageView(frame: NSRect(x: round((barFrames.plain.maxX + barFrames.rich.minX - arrowSize.width) / 2),
                                              y: round((frame.height - arrowSize.height) / 2),
                                              width: arrowSize.width,
                                              height: arrowSize.height))
        arrow.image = NSImage(systemSymbolName: SFSymbol.arrowRight.rawValue, accessibilityDescription: nil)
        arrow.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 20, weight: .light)
        arrow.contentTintColor = .tertiaryLabelColor
        arrow.setAccessibilityElement(false)
        addSubview(arrow)

        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "RichTabsIntro.IllustrationLabel",
                                     defaultValue: "Ordinary tabs next to rich tabs",
                                     comment: "Accessibility description of the picture that introduces rich tabs"))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    private func barHeight(_ lines: [[PSMTabRichLine]]) -> CGFloat {
        let tabHeights = lines.reduce(0) { $0 + tabHeight($1) }
        return tabHeights + tabSpacing * CGFloat(lines.count - 1) + barPadding * 2
    }

    private func tabHeight(_ lines: [PSMTabRichLine]) -> CGFloat {
        return PSMTabRichContentRenderer.contentHeight(lines: lines, baseFont: baseFont) + tabPadding * 2
    }

    private var barFrames: (plain: NSRect, rich: NSRect) {
        let plainHeight = barHeight(tabs.map(\.plainLines))
        let richHeight = barHeight(tabs.map(\.richLines))
        let width: CGFloat = 210
        let gap: CGFloat = 72
        let left = round((bounds.width - width * 2 - gap) / 2)
        return (plain: NSRect(x: left, y: round((bounds.height - plainHeight) / 2), width: width, height: plainHeight),
                rich: NSRect(x: left + width + gap, y: round((bounds.height - richHeight) / 2), width: width, height: richHeight))
    }

    override func draw(_ dirtyRect: NSRect) {
        let frames = barFrames
        drawBar(tabs.map(\.plainLines), in: frames.plain)
        drawBar(tabs.map(\.richLines), in: frames.rich)
    }

    private func drawBar(_ tabLines: [[PSMTabRichLine]], in frame: NSRect) {
        let path = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()

        var y = frame.minY + barPadding
        for (index, lines) in tabLines.enumerated() {
            let rect = NSRect(x: frame.minX + barPadding,
                              y: y,
                              width: frame.width - barPadding * 2,
                              height: tabHeight(lines))
            if index == 0 {
                // The selected tab.
                NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            }
            PSMTabRichContentRenderer.draw(lines: lines,
                                           in: rect.insetBy(dx: 8, dy: 0),
                                           baseFont: baseFont,
                                           textColor: .labelColor,
                                           secondaryColor: .secondaryLabelColor,
                                           alignment: .left)
            y = rect.maxY + tabSpacing
        }
    }
}
