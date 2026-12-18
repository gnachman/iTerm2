//
//  ProfileListCellView.swift
//  iTerm2
//
//  A row of a profile list (ProfileListView): the profile's name, and its tags under the name,
//  each in a capsule after a tag symbol. The default profile's star is before the name, or at
//  the right in the new Settings window.
//

import AppKit

@objc(iTermProfileListCellView)
final class ProfileListCellView: NSTableCellView {
    private static let tagsIndent: CGFloat = 4
    private let tagsLine = ProfileListTagsLine()
    private let star = NSTextField(labelWithString: "★")

    /// `name` is the name as the list draws it (with its icons and filter highlighting, and the
    /// star when it's not at the right). `showsStar` puts the default profile's star at the right.
    @objc init(name: NSAttributedString, tags: [String], filter: String, tagFont: NSFont, showsStar: Bool) {
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 20))
        let nameField = NSTextField(labelWithAttributedString: name)
        nameField.lineBreakMode = .byTruncatingTail
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(nameField)
        textField = nameField

        star.translatesAutoresizingMaskIntoConstraints = false
        star.isHidden = !showsStar
        star.font = name.length > 0 ? (name.attribute(.font, at: 0, effectiveRange: nil) as? NSFont) : nil
        star.setContentCompressionResistancePriority(.required, for: .horizontal)
        star.setAccessibilityLabel(String(localized: "Settings.ProfileList.DefaultProfile",
                                          defaultValue: "Default profile",
                                          comment: "VoiceOver name of the star marking the default profile in the profile list in Settings"))
        addSubview(star)

        tagsLine.translatesAutoresizingMaskIntoConstraints = false
        tagsLine.set(tags: tags, filter: filter, font: tagFont)
        tagsLine.isHidden = tags.isEmpty
        addSubview(tagsLine)

        toolTip = ([name.string] + tags).joined(separator: "\n")

        var constraints = [
            nameField.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            nameField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
        ]
        if showsStar {
            constraints += [
                star.firstBaselineAnchor.constraint(equalTo: nameField.firstBaselineAnchor),
                star.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                nameField.trailingAnchor.constraint(lessThanOrEqualTo: star.leadingAnchor, constant: -4),
            ]
        } else {
            constraints.append(nameField.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4))
        }
        if tags.isEmpty {
            constraints.append(nameField.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3))
        } else {
            constraints += [
                tagsLine.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 2),
                tagsLine.leadingAnchor.constraint(equalTo: nameField.leadingAnchor, constant: Self.tagsIndent),
                tagsLine.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                tagsLine.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            ]
        }
        NSLayoutConstraint.activate(constraints)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hook: whether the star shows.
    var showsStar: Bool { !star.isHidden }
    /// Test hook: the tags drawn.
    var tagsShown: [String] { tagsLine.isHidden ? [] : tagsLine.tags }
    /// Test hook: where the star and the name are, in the cell.
    var starFrame: NSRect { star.alignmentRect(forFrame: star.frame) }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let emphasized = backgroundStyle == .emphasized
            star.textColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
            tagsLine.emphasized = emphasized
            textField?.it_retintDynamicSymbolAttachments(forEmphasized: emphasized,
                                                         alpha: 0.75,
                                                         symbolSize: NSSize(width: 16, height: 16))
        }
    }
}

/// A tag symbol, then each tag in a capsule of the accent color. Tags that don't fit are left
/// out, with an ellipsis.
final class ProfileListTagsLine: NSView {
    private var font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize - 1)
    private static let capsulePadding = NSSize(width: 5, height: 1)
    private static let gap: CGFloat = 4

    private(set) var tags = [String]()
    private var attributedTags = [NSAttributedString]()
    private var filter = ""

    var emphasized = false {
        didSet {
            if emphasized != oldValue {
                rebuild()
            }
        }
    }

    func set(tags: [String], filter: String, font: NSFont) {
        self.tags = tags
        self.filter = filter
        self.font = font
        invalidateIntrinsicContentSize()
        setAccessibilityElement(!tags.isEmpty)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(tags.joined(separator: ", "))
        rebuild()
    }

    private var textColor: NSColor {
        emphasized ? .alternateSelectedControlTextColor : .labelColor
    }

    private func rebuild() {
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        var highlighted = plain
        // Matches of the filter in bold. (The yellow the list highlights names with would turn
        // green on the capsule.)
        highlighted[.font] = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        attributedTags = (ProfileModel.attributedTags(forTags: tags,
                                                      highlightingMatchesForFilter: filter,
                                                      defaultAttributes: plain,
                                                      highlightedAttributes: highlighted) as? [NSAttributedString]) ?? []
        needsDisplay = true
    }

    private var capsuleHeight: CGFloat {
        ceil(font.ascender - font.descender + font.leading) + 2 * Self.capsulePadding.height
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: capsuleHeight)
    }

    private var symbol: NSImage? {
        let description = String(localized: "Settings.ProfileList.TagsSymbol",
                                 defaultValue: "Tags",
                                 comment: "VoiceOver name of the tag symbol before a profile's tags in the profile list in Settings")
        return NSImage(systemSymbolName: SFSymbol.tag.rawValue, accessibilityDescription: description)?
            .withSymbolConfiguration(.init(pointSize: font.pointSize, weight: .regular)
                .applying(.init(paletteColors: [textColor])))
    }

    /// The capsules' color: the accent color at half strength, or a lighter shade on a selected
    /// row, where the accent color is the background.
    private var capsuleColor: NSColor {
        emphasized ? NSColor.white.withAlphaComponent(0.25) : NSColor.controlAccentColor.withAlphaComponent(0.5)
    }

    override func draw(_ dirtyRect: NSRect) {
        let height = capsuleHeight
        let y = ((bounds.height - height) / 2).rounded()
        var x: CGFloat = 0
        if let symbol {
            let size = symbol.size
            symbol.draw(in: NSRect(x: x, y: y + (height - size.height) / 2, width: size.width, height: size.height),
                        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += size.width + Self.gap
        }
        let ellipsis = NSAttributedString(string: "…", attributes: [.font: font, .foregroundColor: textColor])
        let ellipsisWidth = ceil(ellipsis.size().width)
        for (index, tag) in attributedTags.enumerated() {
            let textSize = tag.size()
            let width = ceil(textSize.width) + 2 * Self.capsulePadding.width
            let isLast = index == attributedTags.count - 1
            // Room for this capsule, and for an ellipsis after it unless it's the last.
            let needed = width + (isLast ? 0 : Self.gap + ellipsisWidth)
            if x + needed <= bounds.width {
                drawCapsule(tag, x: x, y: y, width: width)
                x += width + Self.gap
                continue
            }
            // Doesn't fit: cut short if there's room to show some of it (a long tag would
            // otherwise never show), then an ellipsis if more tags follow.
            let room = bounds.width - x - (isLast ? 0 : Self.gap + ellipsisWidth)
            if room >= Self.minimumTruncatedCapsuleWidth {
                drawCapsule(tag, x: x, y: y, width: room)
                x += room + Self.gap
            }
            if !isLast || room < Self.minimumTruncatedCapsuleWidth {
                ellipsis.draw(at: NSPoint(x: x, y: y + Self.capsulePadding.height))
            }
            break
        }
    }

    /// A tag cut short narrower than this isn't worth showing.
    private static let minimumTruncatedCapsuleWidth: CGFloat = 40

    /// A capsule `width` wide holding the tag, truncated with an ellipsis if it doesn't fit.
    private func drawCapsule(_ tag: NSAttributedString, x: CGFloat, y: CGFloat, width: CGFloat) {
        let height = capsuleHeight
        let capsule = NSRect(x: x, y: y, width: width, height: height)
        capsuleColor.setFill()
        NSBezierPath(roundedRect: capsule, xRadius: height / 2, yRadius: height / 2).fill()
        let truncating = NSMutableAttributedString(attributedString: tag)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        truncating.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: truncating.length))
        let textHeight = tag.size().height
        truncating.draw(with: NSRect(x: x + Self.capsulePadding.width,
                                     y: y + (height - textHeight) / 2,
                                     width: width - 2 * Self.capsulePadding.width,
                                     height: textHeight),
                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    override var isFlipped: Bool { true }
}
