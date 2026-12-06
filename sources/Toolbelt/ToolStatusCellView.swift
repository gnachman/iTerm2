//
//  ToolStatusCellView.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/5/26.
//

import Foundation

// Indicator-only image view that never intercepts mouse clicks, so a
// click on the bell still selects/reveals the row like clicking the text.
// Internal (not private) because ToolStatusCellView exposes its bellView
// to tests.
final class ToolStatusPassthroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

class ToolStatusCellView: NSTableCellView {
    // Subviews are internal (not private) so ModernTests can assert on
    // the clear()/configure() blank-state contract directly.
    // Shown at the leading edge when this session has notify-on-change
    // armed, mirroring the Cockpit's row indicator.
    let bellView = ToolStatusPassthroughImageView()
    let dotView = NSImageView()
    // Optional peer-group label inserted between the dot and the
    // session name when the session belongs to a multi-peer workgroup.
    // Hidden for solo sessions.
    let peerLabel = NSTextField(labelWithString: "")
    var nameLabel = iTermSwiftyStringTextField(labelWithString: "")
    let shortcutLabel = NSTextField(labelWithString: "")
    let statusLabel = NSTextField(labelWithString: "")
    let detailLabel = NSTextField(wrappingLabelWithString: "")
    // A horizontal rule drawn along the top edge of the first snoozed
    // row, dividing the snoozed group from the active rows above it.
    let separatorView = NSBox()
    // Leading-edge glyph marking a snoozed row. Passthrough so clicking
    // it still selects/reveals the row like clicking the text.
    let snoozeIconView = ToolStatusPassthroughImageView()

    private let margin: CGFloat = 4
    private let snoozeSize: CGFloat = 12
    private let snoozeSpacing: CGFloat = 3
    private let bellSize: CGFloat = 12
    private let bellSpacing: CGFloat = 3
    private let dotSize: CGFloat = 10
    private let dotNameSpacing: CGFloat = 4
    // Gap between the peer label and the session name.
    private let peerNameSpacing: CGFloat = 6
    private let rowSpacing: CGFloat = 1
    // Detail text hangs one indent level in from the status row.
    private let detailIndent: CGFloat = 14
    private let maxDetailLines = 3

    // Set for a row listing one of a session's records under the session's
    // own row: it is indented to line up with the session's name, and its
    // status sits at the end of the label's line rather than on a line of
    // its own.
    private var isChild = false

    private var childIndent: CGFloat {
        return isChild ? dotSize + dotNameSpacing : 0
    }

    override init(frame: NSRect) {
        let font = NSFont.it_toolbelt()

        super.init(frame: frame)

        let bellConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        bellView.image = NSImage(systemSymbolName: SFSymbol.bellBadge.rawValue,
                                 accessibilityDescription: String(localized: "ToolStatusCell.NotifyArmedAccessibility", defaultValue: "Notify on status change armed", comment: "Accessibility description for the notify-armed bell icon"))?
            .withSymbolConfiguration(bellConfig)
        bellView.imageScaling = .scaleProportionallyDown
        bellView.contentTintColor = .controlAccentColor
        bellView.isHidden = true
        addSubview(bellView)

        dotView.imageScaling = .scaleProportionallyDown
        addSubview(dotView)

        peerLabel.font = font
        peerLabel.textColor = .secondaryLabelColor
        peerLabel.lineBreakMode = .byTruncatingTail
        peerLabel.isHidden = true
        addSubview(peerLabel)

        nameLabel.font = font
        nameLabel.lineBreakMode = .byTruncatingTail
        addSubview(nameLabel)

        shortcutLabel.font = font
        shortcutLabel.textColor = .tertiaryLabelColor
        shortcutLabel.alignment = .right
        shortcutLabel.lineBreakMode = .byClipping
        addSubview(shortcutLabel)

        statusLabel.font = font
        statusLabel.lineBreakMode = .byTruncatingTail
        addSubview(statusLabel)

        detailLabel.font = font
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.maximumNumberOfLines = maxDetailLines
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.cell?.wraps = true
        detailLabel.cell?.isScrollable = false
        detailLabel.cell?.truncatesLastVisibleLine = true
        detailLabel.usesSingleLineMode = false
        detailLabel.isHidden = true
        addSubview(detailLabel)

        separatorView.boxType = .separator
        separatorView.isHidden = true
        addSubview(separatorView)

        let snoozeConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        snoozeIconView.image = NSImage(systemSymbolName: SFSymbol.moonZzz.rawValue,
                                       accessibilityDescription: String(localized: "ToolStatusCell.SnoozedAccessibility", defaultValue: "Snoozed", comment: "Accessibility description for the snoozed indicator icon"))?
            .withSymbolConfiguration(snoozeConfig)
        snoozeIconView.imageScaling = .scaleProportionallyDown
        snoozeIconView.contentTintColor = .secondaryLabelColor
        snoozeIconView.isHidden = true
        addSubview(snoozeIconView)
    }

    required init?(coder: NSCoder) {
        it_fatalError()
    }

    override var isFlipped: Bool { true }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            updateShortcutColor()
        }
    }

    private func updateShortcutColor() {
        if backgroundStyle == .emphasized {
            shortcutLabel.textColor = NSColor.white.withAlphaComponent(0.7)
            bellView.contentTintColor = .alternateSelectedControlTextColor
            snoozeIconView.contentTintColor = .alternateSelectedControlTextColor
        } else {
            shortcutLabel.textColor = .tertiaryLabelColor
            bellView.contentTintColor = .controlAccentColor
            snoozeIconView.contentTintColor = .secondaryLabelColor
        }
    }

    private var snoozeReserve: CGFloat {
        return snoozeIconView.isHidden ? 0 : (snoozeSize + snoozeSpacing)
    }

    private var bellReserve: CGFloat {
        return bellView.isHidden ? 0 : (bellSize + bellSpacing)
    }

    private var textLeft: CGFloat {
        let dotWidth = dotView.isHidden ? 0 : (dotSize + dotNameSpacing)
        return margin + childIndent + snoozeReserve + bellReserve + dotWidth
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutManually()
    }

    private func layoutManually() {
        let width = bounds.width

        // Separator hugs the top edge, spanning the full width. It sits in
        // the top margin above the content so it needs no extra row height.
        if !separatorView.isHidden {
            separatorView.frame = NSRect(x: 0, y: 0, width: width, height: 1)
        }
        let textX = textLeft
        let textWidth = max(0, width - textX - margin)
        var y: CGFloat = margin / 2

        // Shortcut label — measure first so we can reserve space. A child
        // row has no shortcut; its status takes that place.
        let trailingLabel = isChild ? statusLabel : shortcutLabel
        var shortcutWidth: CGFloat = 0
        if !trailingLabel.isHidden {
            trailingLabel.sizeToFit()
            // A long status may take at most half the row from the label.
            shortcutWidth = isChild ? min(trailingLabel.frame.width, textWidth / 2) : trailingLabel.frame.width
        }
        let shortcutReserve = shortcutWidth > 0 ? shortcutWidth + dotNameSpacing : 0

        // Peer label — capped at half of what's left *after* the
        // shortcut reservation so the name is guaranteed at least as
        // much room as the peer label, even on narrow toolbelts where
        // a wide shortcut would otherwise crowd both out.
        var peerWidth: CGFloat = 0
        if !peerLabel.isHidden {
            peerLabel.sizeToFit()
            let peerBudget = max(0, textWidth - shortcutReserve) / 2
            peerWidth = min(peerLabel.frame.width, peerBudget)
        }

        // Name label gets whatever's left after the shortcut and
        // optional peer label.
        let peerReserve = peerWidth > 0 ? peerWidth + peerNameSpacing : 0
        let nameWidth = max(0, textWidth - shortcutReserve - peerReserve)
        let nameX = textX + peerReserve
        nameLabel.frame = NSRect(x: nameX, y: y, width: nameWidth, height: 0)
        nameLabel.sizeToFit()
        nameLabel.frame = NSRect(x: nameX, y: y,
                                 width: nameWidth,
                                 height: nameLabel.frame.height)

        // Place peer label between dot and name
        if peerWidth > 0 {
            peerLabel.frame = NSRect(x: textX, y: y,
                                     width: peerWidth,
                                     height: nameLabel.frame.height)
        }

        // Place shortcut label right-aligned on the name row
        if !trailingLabel.isHidden {
            let shortcutX = width - margin - shortcutWidth
            trailingLabel.frame = NSRect(x: shortcutX, y: y,
                                         width: shortcutWidth,
                                         height: nameLabel.frame.height)
        }

        // Snooze icon — leading edge, vertically centered with the name row.
        if !snoozeIconView.isHidden {
            let snoozeY = y + (nameLabel.frame.height - snoozeSize) / 2
            snoozeIconView.frame = NSRect(x: margin, y: snoozeY, width: snoozeSize, height: snoozeSize)
        }

        // Bell — after the snooze icon, vertically centered with the name row.
        if !bellView.isHidden {
            let bellY = y + (nameLabel.frame.height - bellSize) / 2
            bellView.frame = NSRect(x: margin + snoozeReserve, y: bellY, width: bellSize, height: bellSize)
        }

        // Dot — vertically centered with name label, after the snooze icon and bell.
        if !dotView.isHidden {
            let dotY = y + (nameLabel.frame.height - dotSize) / 2
            dotView.frame = NSRect(x: margin + childIndent + snoozeReserve + bellReserve, y: dotY, width: dotSize, height: dotSize)
        }

        y += nameLabel.frame.height + rowSpacing

        // Status label
        if !statusLabel.isHidden && !isChild {
            statusLabel.frame = NSRect(x: textX, y: y, width: textWidth, height: 0)
            statusLabel.sizeToFit()
            statusLabel.frame = NSRect(x: textX, y: y,
                                       width: textWidth,
                                       height: statusLabel.frame.height)
            y += statusLabel.frame.height + rowSpacing
        }

        // Detail label — indented one additional level from the status row,
        // word-wrapped up to maxDetailLines, tail-truncated if it overflows.
        if !detailLabel.isHidden {
            let detailX = textX + detailIndent
            let detailWidth = max(0, width - detailX - margin)
            let font = detailLabel.font ?? NSFont.it_toolbelt()
            let textBounds = (detailLabel.stringValue as NSString).boundingRect(
                with: CGSize(width: detailWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font])
            let lineHeight = ceil(font.boundingRectForFont.height)
            let maxHeight = lineHeight * CGFloat(maxDetailLines)
            let measuredHeight = ceil(textBounds.height)
            let h = min(measuredHeight, maxHeight)
            detailLabel.preferredMaxLayoutWidth = detailWidth
            detailLabel.frame = NSRect(x: detailX, y: y, width: detailWidth, height: h)
        }
    }

    override var fittingSize: NSSize {
        layoutManually()
        var maxY: CGFloat = nameLabel.frame.maxY
        if !statusLabel.isHidden && !isChild {
            maxY = statusLabel.frame.maxY
        }
        if !detailLabel.isHidden {
            maxY = detailLabel.frame.maxY
        }
        return NSSize(width: bounds.width, height: maxY + margin / 2)
    }

    // Resets every field to its initial empty state. The single
    // authority on what blank looks like, used by
    // ToolStatus.configureCell when it bails on an unresolvable row
    // without configuring.
    func clear() {
        isChild = false
        toolTip = nil
        nameLabel.clear()
        bellView.isHidden = true
        separatorView.isHidden = true
        snoozeIconView.isHidden = true
        setTextAlpha(1.0)
        clearConditionalFields()
    }

    // Snoozed rows render their text at reduced opacity. Applies to every
    // text label so the whole entry reads as backgrounded; the dot and
    // bell keep full opacity.
    private func setTextAlpha(_ alpha: CGFloat) {
        nameLabel.alphaValue = alpha
        peerLabel.alphaValue = alpha
        shortcutLabel.alphaValue = alpha
        statusLabel.alphaValue = alpha
        detailLabel.alphaValue = alpha
    }

    // The subset of clear() covering the fields configure() assigns
    // only when content is present. configure() starts here instead of
    // with the full clear(): nameLabel and bellView are assigned
    // unconditionally there, and a full clear would pointlessly
    // invalidate and rebuild the name label's swifty string twice per
    // configure (which runs twice per row per reload under status
    // churn).
    private func clearConditionalFields() {
        dotView.image = nil
        dotView.isHidden = true
        peerLabel.stringValue = ""
        peerLabel.isHidden = true
        shortcutLabel.stringValue = ""
        shortcutLabel.isHidden = true
        statusLabel.stringValue = ""
        statusLabel.isHidden = true
        detailLabel.stringValue = ""
        detailLabel.isHidden = true
    }

    func configure(scope: iTermVariableScope,
                   dotImage: NSImage?,
                   peerLabel: String?,
                   shortcut: String?,
                   statusText: String?,
                   statusColor: NSColor?,
                   detail: String?,
                   armed: Bool,
                   dimmed: Bool = false,
                   showSeparator: Bool = false,
                   liveName: Bool = true) {
        // Self-clearing so a recycled cell can't keep a previous
        // occupant's content; see clearConditionalFields for why this
        // is not the full clear().
        clearConditionalFields()
        isChild = false
        toolTip = nil
        setTextAlpha(dimmed ? 0.5 : 1.0)
        // A snoozed row both dims its text and shows the snooze glyph.
        snoozeIconView.isHidden = !dimmed
        separatorView.isHidden = !showSeparator
        if liveName {
            // Localization unneeded
            nameLabel.set(interpolatedString: #"\(iterm2.private.session_name(session: id))"#, scope: scope)
        } else {
            // A cell used only to measure a row is never shown, so it
            // doesn't need to follow renames. Keeping it live would replace
            // its evaluator (and its observers) on every row it measures.
            nameLabel.clear()
            nameLabel.stringValue = SessionNameBuiltInFunction.sessionName(in: scope)
        }
        bellView.isHidden = !armed
        if let dotImage {
            dotView.image = dotImage
            dotView.isHidden = false
        }
        if let peerLabel, !peerLabel.isEmpty {
            self.peerLabel.stringValue = peerLabel
            self.peerLabel.isHidden = false
        }
        if let shortcut, !shortcut.isEmpty {
            shortcutLabel.stringValue = shortcut
            shortcutLabel.isHidden = false
        }
        if let statusText, !statusText.isEmpty {
            statusLabel.stringValue = statusText
            statusLabel.textColor = statusColor ?? .secondaryLabelColor
            statusLabel.isHidden = false
        }
        if let detail, !detail.isEmpty {
            detailLabel.stringValue = detail
            detailLabel.isHidden = false
        }

        layoutManually()
    }

    /// Configures a row listing one of a session's records under the
    /// session's own row. The session's row carries the bell, snooze glyph,
    /// shortcut and divider; this one only dims along with it.
    func configureChild(dotImage: NSImage?,
                        label: String,
                        statusText: String?,
                        statusColor: NSColor?,
                        detail: String?,
                        dimmed: Bool) {
        clearConditionalFields()
        isChild = true
        toolTip = nil
        setTextAlpha(dimmed ? 0.5 : 1.0)
        snoozeIconView.isHidden = true
        separatorView.isHidden = true
        bellView.isHidden = true
        nameLabel.clear()
        nameLabel.stringValue = label
        if let dotImage {
            dotView.image = dotImage
            dotView.isHidden = false
        }
        if let statusText, !statusText.isEmpty {
            statusLabel.stringValue = statusText
            statusLabel.textColor = statusColor ?? .secondaryLabelColor
            statusLabel.isHidden = false
        }
        if let detail, !detail.isEmpty {
            detailLabel.stringValue = detail
            detailLabel.isHidden = false
        }
        layoutManually()
    }
}
