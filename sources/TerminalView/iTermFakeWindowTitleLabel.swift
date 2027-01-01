//
//  iTermFakeWindowTitleLabel.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 11/11/19.
//

import AppKit

// The label that shows the window title, with an optional subtitle on a
// second line and an optional icon before it, in the title bar area of a
// window whose Minimal or Compact theme hides the real title bar.
//
// Setting a title renders it twice. It is first rendered, left-aligned, into
// a scratch text field that the caller measures (for example by its fitting
// size) to decide whether the title should be left-aligned or centered. It
// is then rendered into this label with the alignment the caller chose.
@objc(iTermFakeWindowTitleLabel)
class iTermFakeWindowTitleLabel: NSTextField {
    private var windowTitleStorage: String?
    private var subtitleStorage: String?
    private var windowIconStorage: NSImage?

    // The title last set, or nil before the first one.
    @objc var windowTitle: String? {
        return windowTitleStorage
    }

    // The icon last set, or nil when there is none.
    @objc var windowIcon: NSImage? {
        return windowIconStorage
    }

    // The subtitle last set, or nil when there is none.
    @objc var subtitle: String? {
        return subtitleStorage
    }

    // Supplies fonts for Private Use Area characters (such as Nerd Font
    // glyphs) in the title. When there is one, the title is always rendered
    // as an attributed string so that those fonts can be applied.
    @objc weak var puaFontProvider: PSMPUAFontProvider?

    // The field the caller measures. It receives this label's font and
    // alignment whenever they are set, and each new title, left-aligned.
    private let scratch: NSTextField = iTermFakeWindowTitleLabel.makeScratch()

    private static func makeScratch() -> NSTextField {
        let scratch = NSTextField.newLabelStyled()
        if #available(macOS 26, *), iTermAdvancedSettingsModel.leftAlignTitleBarMinimalTahoe() {
            scratch.alignment = .left
        } else {
            scratch.alignment = .center
        }
        return scratch
    }

    // MARK: - NSTextField

    override var alignment: NSTextAlignment {
        get {
            return super.alignment
        }
        set {
            scratch.alignment = newValue
            super.alignment = newValue
        }
    }

    override var font: NSFont? {
        get {
            return super.font
        }
        set {
            scratch.font = newValue
            super.font = newValue
        }
    }

    // MARK: - API

    // Stores the title, subtitle and icon and renders them into the scratch
    // field with this label's font and text color. Then calls
    // alignmentProvider with the scratch field, and renders the title into
    // this label with the alignment it returns.
    //
    // A nil title is shown as an empty string. A subtitle that is nil or
    // empty leaves the label on one line; any other subtitle gives it two.
    @objc(setTitle:subtitle:icon:alignmentProvider:)
    func setTitle(_ title: String?,
                  subtitle: String?,
                  icon: NSImage?,
                  alignmentProvider: (NSTextField) -> NSTextAlignment) {
        it_betaAssert(Thread.isMainThread, "The window title label is changed on the main thread only")
        setWorkingTitle(title, subtitle: subtitle, icon: icon)
        showTitle(alignment: alignmentProvider(scratch))
    }

    // MARK: - Private

    private func setWorkingTitle(_ title: String?, subtitle: String?, icon: NSImage?) {
        windowTitleStorage = title
        subtitleStorage = subtitle
        windowIconStorage = icon
        iTermFakeWindowTitleLabel.render(title: title,
                                         subtitle: subtitle,
                                         icon: icon,
                                         into: scratch,
                                         font: font,
                                         textColor: textColor,
                                         alignment: .left,
                                         puaFontProvider: puaFontProvider)
    }

    private func showTitle(alignment: NSTextAlignment) {
        DLog("Set title to \(windowTitle ?? "(null)") with alignment=\(alignment.rawValue)")
        iTermFakeWindowTitleLabel.render(title: windowTitle,
                                         subtitle: subtitle,
                                         icon: windowIcon,
                                         into: self,
                                         font: font,
                                         textColor: textColor,
                                         alignment: alignment,
                                         puaFontProvider: puaFontProvider)
    }

    // Shows the title in label. A title with an icon, a font provider or a
    // subtitle becomes an attributed string; any other title is set as plain
    // text, which keeps the label's own font and color.
    private static func render(title: String?,
                               subtitle: String?,
                               icon: NSImage?,
                               into label: NSTextField,
                               font: NSFont?,
                               textColor: NSColor?,
                               alignment: NSTextAlignment,
                               puaFontProvider: PSMPUAFontProvider?) {
        let hasSubtitle = !(subtitle ?? "").isEmpty
        if icon != nil || puaFontProvider != nil {
            label.attributedStringValue = attributedTitle(title,
                                                          subtitle: subtitle,
                                                          icon: icon,
                                                          font: font,
                                                          textColor: textColor,
                                                          alignment: alignment,
                                                          puaFontProvider: puaFontProvider)
        } else if !hasSubtitle {
            label.stringValue = title ?? ""
            label.lineBreakMode = .byTruncatingTail
        } else {
            label.attributedStringValue = attributedTitle(title,
                                                          subtitle: subtitle,
                                                          icon: nil,
                                                          font: font,
                                                          textColor: textColor,
                                                          alignment: alignment,
                                                          puaFontProvider: puaFontProvider)
        }
        if hasSubtitle {
            label.maximumNumberOfLines = 2
            label.usesSingleLineMode = false
        } else {
            label.maximumNumberOfLines = 1
            label.usesSingleLineMode = true
        }
        label.alignment = alignment
        label.allowsDefaultTighteningForTruncation = true
    }

    // The icon (if any) as a 16 by 16 attachment, a space, the title, and on
    // a second line the subtitle (if any) at 70% of the title's size and 70%
    // of its color's opacity. Every run truncates at the tail.
    private static func attributedTitle(_ title: String?,
                                        subtitle: String?,
                                        icon: NSImage?,
                                        font: NSFont?,
                                        textColor: NSColor?,
                                        alignment: NSTextAlignment,
                                        puaFontProvider: PSMPUAFontProvider?) -> NSAttributedString {
        guard let font, let textColor else {
            it_fatalError("An attributed window title needs a font and a text color")
        }
        let paragraphStyle = paragraphStyle(alignment: alignment)
        let titleAttributes = attributes(paragraphStyle: paragraphStyle, font: font, textColor: textColor)
        let amendedTitle = (subtitle ?? "").isEmpty ? title : title.map { $0 + "\n" }
        let titleString = applyingPUAFonts(to: markedUp(amendedTitle, attributes: titleAttributes),
                                           provider: puaFontProvider,
                                           fontSize: font.pointSize)

        let result: NSMutableAttributedString
        if let icon {
            let attachment = iconAttachment(image: icon.it_image(of: NSSize(width: 16, height: 16)),
                                            font: font)
            result = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
        } else {
            result = NSMutableAttributedString()
        }
        result.addAttribute(.paragraphStyle,
                            value: paragraphStyle,
                            range: NSRange(location: 0, length: result.length))
        result.append(NSAttributedString(string: " ", attributes: titleAttributes))
        result.append(titleString)

        if let subtitle {
            let subtitleFontSize = font.pointSize * 0.7
            guard let subtitleFont = NSFont(name: font.fontName, size: subtitleFontSize) else {
                it_fatalError("No font named \(font.fontName) for the window subtitle")
            }
            let subtitleAttributes = attributes(
                paragraphStyle: paragraphStyle,
                font: subtitleFont,
                textColor: textColor.withAlphaComponent(textColor.alphaComponent * 0.7))
            result.append(applyingPUAFonts(to: markedUp(subtitle, attributes: subtitleAttributes),
                                           provider: puaFontProvider,
                                           fontSize: subtitleFontSize))
        }
        return result
    }

    private static func paragraphStyle(alignment: NSTextAlignment) -> NSParagraphStyle {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = alignment
        paragraphStyle.lineBreakMode = .byTruncatingTail
        return paragraphStyle
    }

    private static func attributes(paragraphStyle: NSParagraphStyle,
                                   font: NSFont,
                                   textColor: NSColor) -> [NSAttributedString.Key: Any] {
        return [.font: font,
                .foregroundColor: textColor,
                .paragraphStyle: paragraphStyle]
    }

    // The string with its HTML parsed or not, as the tab title HTML mode
    // setting says.
    private static func markedUp(_ string: String?,
                                 attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        return PSMTitleMarkup.attributedString(for: string ?? "",
                                               mode: iTermPreferences.tabTitleHTMLMode,
                                               attributes: attributes)
    }

    // PSMApplyPUAFonts declares its provider nonnull. Without a provider it
    // would return the string unchanged, so the call is skipped and the
    // string is returned as it is.
    private static func applyingPUAFonts(to string: NSAttributedString,
                                         provider: PSMPUAFontProvider?,
                                         fontSize: CGFloat) -> NSAttributedString {
        guard let provider else {
            return string
        }
        return PSMApplyPUAFonts(string, provider, fontSize)
    }

    // The attachment is as large as the image and vertically centered on the
    // font's cap height. The cap height is rounded up in single precision,
    // which differs from rounding the double only when the double is a hair
    // above a whole number.
    private static func iconAttachment(image: NSImage?, font: NSFont) -> NSTextAttachment {
        let attachment = NSTextAttachment()
        attachment.image = image
        let lineHeight = CGFloat(Float(font.capHeight).rounded(.up))
        let size = image?.size ?? .zero
        attachment.bounds = NSRect(x: 0,
                                   y: -(size.height - lineHeight) / 2.0,
                                   width: size.width,
                                   height: size.height)
        return attachment
    }
}
