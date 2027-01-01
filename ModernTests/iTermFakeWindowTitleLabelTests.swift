//
//  iTermFakeWindowTitleLabelTests.swift
//  ModernTests
//
//  Tests of iTermFakeWindowTitleLabel, the text field that shows the window
//  title (with an optional subtitle and icon) in the title bar area when the
//  Minimal or Compact theme hides the real title bar. The label renders its
//  title twice: first into a scratch text field that the caller measures to
//  choose an alignment, then into itself with that alignment.
//

import XCTest
@testable import iTerm2SharedARC

// Returns one font for every Private Use Area code point, as a terminal's
// Nerd Font provider does.
private final class FixedPUAFontProvider: NSObject, PSMPUAFontProvider {
    let font: NSFont

    init(font: NSFont) {
        self.font = font
    }

    func font(forPUACodePoint codePoint: UTF32Char) -> NSFont? {
        return font
    }
}

final class iTermFakeWindowTitleLabelTests: XCTestCase {
    private var savedHTMLMode: Any?
    private let titleFont = NSFont.titleBarFont(ofSize: 20)
    private let textColor = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.8)
    private let puaFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    private let pua = "\u{E0A0}"

    override func setUp() {
        super.setUp()
        savedHTMLMode = iTermUserDefaults.userDefaults().object(forKey: kPreferenceKeyTabTitleHTMLMode)
        iTermPreferences.setInteger(PSMHTMLTitleMode.plainText.rawValue, forKey: kPreferenceKeyTabTitleHTMLMode)
    }

    override func tearDown() {
        iTermPreferences.setObject(savedHTMLMode, forKey: kPreferenceKeyTabTitleHTMLMode)
        super.tearDown()
    }

    // A label set up the way iTermRootTerminalView sets up its title label.
    private func makeLabel() -> iTermFakeWindowTitleLabel {
        let label = iTermFakeWindowTitleLabel.newLabelStyled()
        label.font = titleFont
        label.textColor = textColor
        return label
    }

    private func makeIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 32, height: 32).fill()
        image.unlockFocus()
        return image
    }

    // Sets the title and returns the scratch field the alignment provider was
    // given, along with the state of the scratch field at that moment.
    private struct ScratchState {
        var field: NSTextField
        var string: String
        var alignment: NSTextAlignment
        var maximumNumberOfLines: Int
        var font: NSFont?
    }

    @discardableResult
    private func setTitle(_ label: iTermFakeWindowTitleLabel,
                          _ title: String,
                          subtitle: String?,
                          icon: NSImage?,
                          alignment: NSTextAlignment = .center) -> ScratchState? {
        var state: ScratchState?
        label.setTitle(title, subtitle: subtitle, icon: icon) { scratch in
            state = ScratchState(field: scratch,
                                 string: scratch.attributedStringValue.string,
                                 alignment: scratch.alignment,
                                 maximumNumberOfLines: scratch.maximumNumberOfLines,
                                 font: scratch.font)
            return alignment
        }
        return state
    }

    private func attribute<T>(_ key: NSAttributedString.Key,
                              of label: NSTextField,
                              at index: Int) -> T? {
        return label.attributedStringValue.attribute(key, at: index, effectiveRange: nil) as? T
    }

    // With no icon, no subtitle and no font provider the title is a plain
    // string on one line, truncated at the tail.
    func testPlainTitleIsOneTruncatedLine() {
        let label = makeLabel()
        setTitle(label, "Title", subtitle: nil, icon: nil)
        XCTAssertEqual(label.stringValue, "Title")
        XCTAssertEqual(label.maximumNumberOfLines, 1)
        XCTAssertTrue(label.usesSingleLineMode)
        XCTAssertEqual(label.lineBreakMode, .byTruncatingTail)
        XCTAssertTrue(label.allowsDefaultTighteningForTruncation)

        setTitle(label, "Other", subtitle: "", icon: nil)
        XCTAssertEqual(label.stringValue, "Other")
        XCTAssertEqual(label.maximumNumberOfLines, 1)
    }

    // The label's alignment is whatever the provider returns.
    func testAlignmentComesFromTheProvider() {
        let label = makeLabel()
        setTitle(label, "Title", subtitle: nil, icon: nil, alignment: .right)
        XCTAssertEqual(label.alignment, .right)

        setTitle(label, "Title", subtitle: "Sub", icon: nil, alignment: .right)
        XCTAssertEqual(label.alignment, .right)
        let style: NSParagraphStyle? = attribute(.paragraphStyle, of: label, at: 1)
        XCTAssertEqual(style?.alignment, .right)
    }

    // A subtitle goes on a second line in a font 70% of the title's size and
    // a color 70% as opaque, after a space that starts the attributed string.
    func testSubtitleIsASmallerFainterSecondLine() throws {
        let label = makeLabel()
        // The label holds its provider weakly, so the test keeps it alive.
        let provider = FixedPUAFontProvider(font: puaFont)
        label.puaFontProvider = provider
        setTitle(label, "Title", subtitle: "s" + pua, icon: nil)
        XCTAssertEqual(label.attributedStringValue.string, " Title\ns" + pua)
        XCTAssertEqual(label.maximumNumberOfLines, 2)
        XCTAssertFalse(label.usesSingleLineMode)

        let subtitleIndex = (" Title\n" as NSString).length
        let subtitleFont: NSFont = try XCTUnwrap(attribute(.font, of: label, at: subtitleIndex))
        XCTAssertEqual(subtitleFont.pointSize, 20 * 0.7, accuracy: 0.001)
        XCTAssertEqual(subtitleFont.fontName, titleFont.fontName)
        let subtitleColor: NSColor = try XCTUnwrap(attribute(.foregroundColor, of: label, at: subtitleIndex))
        XCTAssertEqual(subtitleColor.alphaComponent, 0.8 * 0.7, accuracy: 0.001)
        XCTAssertEqual(subtitleColor.redComponent, 0.2, accuracy: 0.001)

        // The subtitle's Private Use Area glyph gets the provider's font at
        // the subtitle's size.
        let puaInSubtitle: NSFont = try XCTUnwrap(attribute(.font, of: label, at: subtitleIndex + 1))
        XCTAssertEqual(puaInSubtitle.familyName, puaFont.familyName)
        XCTAssertEqual(puaInSubtitle.pointSize, 20 * 0.7, accuracy: 0.001)
        withExtendedLifetime(provider) {}
    }

    // The attributed title is drawn in the label's font and text color.
    func testAttributedTitleUsesTheLabelsFontAndColor() throws {
        let label = makeLabel()
        setTitle(label, "Title", subtitle: "Sub", icon: nil)
        let font: NSFont = try XCTUnwrap(attribute(.font, of: label, at: 1))
        XCTAssertEqual(font, titleFont)
        let color: NSColor = try XCTUnwrap(attribute(.foregroundColor, of: label, at: 1))
        XCTAssertEqual(color, textColor)
        let spaceColor: NSColor = try XCTUnwrap(attribute(.foregroundColor, of: label, at: 0))
        XCTAssertEqual(spaceColor, textColor)
    }

    // Every run of the attributed string truncates at the tail.
    func testAttributedTitleTruncatesAtTheTail() {
        let label = makeLabel()
        setTitle(label, "Title", subtitle: "Sub", icon: makeIcon(), alignment: .left)
        let string = label.attributedStringValue
        XCTAssertGreaterThan(string.length, 0)
        string.enumerateAttribute(.paragraphStyle,
                                  in: NSRange(location: 0, length: string.length)) { value, range, _ in
            guard let style = value as? NSParagraphStyle else {
                XCTFail("No paragraph style in \(range)")
                return
            }
            XCTAssertEqual(style.lineBreakMode, .byTruncatingTail, "in \(range)")
            XCTAssertEqual(style.alignment, .left, "in \(range)")
        }
    }

    // An icon is a 16 by 16 attachment before the title, centered on the
    // title font's cap height.
    func testIconIsAnAttachmentCenteredOnTheCapHeight() throws {
        let label = makeLabel()
        setTitle(label, "Title", subtitle: nil, icon: makeIcon())
        let string = label.attributedStringValue
        XCTAssertEqual(string.string, "\u{FFFC} Title")
        let attachment: NSTextAttachment = try XCTUnwrap(attribute(.attachment, of: label, at: 0))
        let lineHeight = CGFloat(Float(titleFont.capHeight).rounded(.up))
        XCTAssertEqual(attachment.bounds, NSRect(x: 0, y: -(16 - lineHeight) / 2, width: 16, height: 16))
        XCTAssertEqual(attachment.image?.size, NSSize(width: 16, height: 16))
        XCTAssertEqual(label.maximumNumberOfLines, 1)
    }

    // A font provider alone makes the title attributed, so that its Private
    // Use Area glyphs get the provider's font at the title's size.
    func testPUAFontProviderMakesTheTitleAttributed() throws {
        let label = makeLabel()
        let provider = FixedPUAFontProvider(font: puaFont)
        label.puaFontProvider = provider
        setTitle(label, "a" + pua, subtitle: nil, icon: nil)
        XCTAssertEqual(label.attributedStringValue.string, " a" + pua)
        let font: NSFont = try XCTUnwrap(attribute(.font, of: label, at: 2))
        XCTAssertEqual(font.familyName, puaFont.familyName)
        XCTAssertEqual(font.pointSize, 20, accuracy: 0.001)
        let plainFont: NSFont = try XCTUnwrap(attribute(.font, of: label, at: 1))
        XCTAssertEqual(plainFont, titleFont)
        XCTAssertEqual(label.maximumNumberOfLines, 1)
        XCTAssertTrue(label.usesSingleLineMode)
        withExtendedLifetime(provider) {}
    }

    // The tab title HTML mode preference decides whether markup in the
    // title is parsed or shown as written.
    func testHTMLModePreferenceIsRead() throws {
        let label = makeLabel()
        iTermPreferences.setInteger(PSMHTMLTitleMode.HTML.rawValue, forKey: kPreferenceKeyTabTitleHTMLMode)
        setTitle(label, "<b>x</b>", subtitle: "s", icon: nil)
        XCTAssertEqual(label.attributedStringValue.string, " x\ns")
        let bold: NSFont = try XCTUnwrap(attribute(.font, of: label, at: 1))
        XCTAssertTrue(bold.fontDescriptor.symbolicTraits.contains(.bold))

        iTermPreferences.setInteger(PSMHTMLTitleMode.plainText.rawValue, forKey: kPreferenceKeyTabTitleHTMLMode)
        setTitle(label, "<b>x</b>", subtitle: "s", icon: nil)
        XCTAssertEqual(label.attributedStringValue.string, " <b>x</b>\ns")
    }

    // The provider measures a scratch field holding the same title, subtitle
    // and icon, left-aligned; the label keeps the inputs it was given, which
    // key-value coding can read.
    func testWorkingTitleIsStoredAndMeasuredLeftAligned() throws {
        let label = makeLabel()
        let icon = makeIcon()
        let scratch = try XCTUnwrap(setTitle(label, "Title", subtitle: "Sub", icon: icon, alignment: .center))
        XCTAssertFalse(scratch.field === label)
        XCTAssertEqual(scratch.string, "\u{FFFC} Title\nSub")
        XCTAssertEqual(scratch.alignment, .left)
        XCTAssertEqual(scratch.maximumNumberOfLines, 2)

        XCTAssertEqual(label.windowTitle, "Title")
        XCTAssertEqual(label.subtitle, "Sub")
        XCTAssertEqual(label.value(forKey: "windowTitle") as? String, "Title")
        XCTAssertEqual(label.value(forKey: "subtitle") as? String, "Sub")
        XCTAssertTrue((label.value(forKey: "windowIcon") as? NSImage) === icon)

        setTitle(label, "Next", subtitle: nil, icon: nil)
        XCTAssertEqual(label.windowTitle, "Next")
        XCTAssertNil(label.subtitle)
        XCTAssertNil(label.value(forKey: "windowIcon"))
    }

    // The scratch field takes the label's font whenever the label's font is
    // set, so a plain title is measured in the font it is drawn in.
    func testScratchFollowsTheLabelsFont() throws {
        let label = makeLabel()
        let menlo = try XCTUnwrap(NSFont(name: "Menlo", size: 17))
        label.font = menlo
        let scratch = try XCTUnwrap(setTitle(label, "Title", subtitle: nil, icon: nil))
        XCTAssertEqual(scratch.font, menlo)
        XCTAssertEqual(scratch.string, "Title")
    }

    private func assertLabelStyled(_ scratch: ScratchState, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(scratch.field.isEditable, file: file, line: line)
        XCTAssertFalse(scratch.field.isBordered, file: file, line: line)
        XCTAssertFalse(scratch.field.isBezeled, file: file, line: line)
        XCTAssertFalse(scratch.field.drawsBackground, file: file, line: line)
    }

    // iTermRootTerminalView makes the label with +newLabelStyledTextField,
    // which sends -initWithFrame: to the class; the label is of the class by
    // its Objective-C name and has a label-styled scratch field.
    func testNewLabelStyledTextFieldMakesALabelWithAScratchField() throws {
        let label = iTermFakeWindowTitleLabel.newLabelStyled()
        XCTAssertEqual(NSStringFromClass(type(of: label)), "iTermFakeWindowTitleLabel")
        XCTAssertFalse(label.isEditable)
        let scratch = try XCTUnwrap(setTitle(label, "Title", subtitle: nil, icon: nil))
        XCTAssertFalse(scratch.field === label)
        assertLabelStyled(scratch)
        XCTAssertEqual(scratch.string, "Title")
        XCTAssertEqual(label.stringValue, "Title")
    }

    // -init also gives the label a label-styled scratch field.
    func testInitMakesALabelWithAScratchField() throws {
        let label = iTermFakeWindowTitleLabel()
        let scratch = try XCTUnwrap(setTitle(label, "Title", subtitle: nil, icon: nil))
        XCTAssertFalse(scratch.field === label)
        assertLabelStyled(scratch)
        XCTAssertEqual(label.stringValue, "Title")
    }
}
