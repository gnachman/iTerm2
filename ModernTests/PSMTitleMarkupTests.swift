//
//  PSMTitleMarkupTests.swift
//  ModernTests
//
//  How titles are read under each HTML title mode, and how the mode is
//  migrated from the old checkbox.
//

import XCTest
@testable import iTerm2SharedARC

final class PSMTitleMarkupTests: XCTestCase {
    private typealias Segment = PSMTitleMarkup.Segment

    private func segments(_ string: String, _ mode: PSMHTMLTitleMode) -> [Segment] {
        return PSMTitleMarkup.segments(for: string, mode: mode)
    }

    // MARK: - Plain text

    func testPlainTextIsNeverHTML() {
        XCTAssertEqual(segments("<b>x</b>", .plainText), [.text("<b>x</b>")])
        XCTAssertEqual(segments("<html><b>x</b></html>", .plainText), [.text("<html><b>x</b></html>")])
    }

    // MARK: - HTML

    func testHTMLModeKeepsMarkup() {
        XCTAssertEqual(segments("a <b>x</b> &amp; y", .HTML), [.html("a <b>x</b> &amp; y")])
    }

    func testHTMLModeDropsWrappers() {
        XCTAssertEqual(segments("<html><b>x</b></html>", .HTML), [.html("<b>x</b>")])
        XCTAssertEqual(segments("<HTML>x</Html>", .HTML), [.html("x")])
    }

    // MARK: - Auto-detect

    func testAutoDetectWithoutSpanIsPlainText() {
        for title in ["a < b", "<?print x?>", "<b>x</b>", "a &lt; b"] {
            XCTAssertEqual(segments(title, .autoDetect), [.text(title)])
        }
    }

    func testAutoDetectWrappedTitle() {
        XCTAssertEqual(segments("<html><b>x</b> &lt; y</html>", .autoDetect), [.html("<b>x</b> &lt; y")])
    }

    func testAutoDetectKeepsTextOutsideSpansAsWritten() {
        XCTAssertEqual(segments("a < b <html><b>x</b></html> & \"c\"", .autoDetect),
                       [.text("a < b "), .html("<b>x</b>"), .text(" & \"c\"")])
    }

    func testAutoDetectMultipleSpans() {
        XCTAssertEqual(segments("<html><b>1</b></html> <i> <html><i>2</i></html>", .autoDetect),
                       [.html("<b>1</b>"), .text(" <i> "), .html("<i>2</i>")])
    }

    func testAutoDetectIgnoresCase() {
        XCTAssertEqual(segments("<HTML><b>x</b></HTML>", .autoDetect), [.html("<b>x</b>")])
    }

    // A title cut short loses its closing tag. It's shown as written rather
    // than misread.
    func testAutoDetectUnterminatedSpanIsPlainText() {
        XCTAssertEqual(segments("<html><b>x</b>", .autoDetect), [.text("<html><b>x</b>")])
    }

    func testAutoDetectUnterminatedSpanAfterCompleteOne() {
        XCTAssertEqual(segments("<html><b>x</b></html> <html>y", .autoDetect),
                       [.html("<b>x</b>"), .text(" <html>y")])
    }

    func testAutoDetectStrayCloseTagIsText() {
        XCTAssertEqual(segments("a </html> b", .autoDetect), [.text("a </html> b")])
    }

    // MARK: - Rendering

    func testVisibleText() {
        XCTAssertEqual(PSMTitleMarkup.visibleText(for: "a < b <html><b>x</b> &amp;</html>", mode: .autoDetect),
                       "a < b x &")
        XCTAssertEqual(PSMTitleMarkup.visibleText(for: "<b>x</b>", mode: .autoDetect), "<b>x</b>")
        XCTAssertEqual(PSMTitleMarkup.visibleText(for: "<b>x</b>", mode: .plainText), "<b>x</b>")
    }

    func testAttributedStringBoldsWrappedMarkup() {
        let font = NSFont.systemFont(ofSize: 12)
        let string = PSMTitleMarkup.attributedString(for: "a <html><b>b</b></html>",
                                                     mode: .autoDetect,
                                                     attributes: [.font: font])
        XCTAssertEqual(string.string, "a b")
        let lastFont = string.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
        XCTAssertTrue(lastFont?.fontDescriptor.symbolicTraits.contains(.bold) ?? false)
        let firstFont = string.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertFalse(firstFont?.fontDescriptor.symbolicTraits.contains(.bold) ?? true)
    }

    func testEscape() {
        XCTAssertEqual(PSMTitleMarkup.escape("<a & 'b' \"c\">"),
                       "&lt;a &amp; &#39;b&#39; &quot;c&quot;&gt;")
    }

    func testQuotesOutsideSpanShowAsWritten() {
        XCTAssertEqual(PSMTitleMarkup.visibleText(for: "\"c\" 'd' &amp; <html>x</html>", mode: .autoDetect),
                       "\"c\" 'd' &amp; x")
    }

    // MARK: - Spans are independent

    private func isBold(_ string: NSAttributedString, at index: Int) -> Bool {
        let font = string.attribute(.font, at: index, effectiveRange: nil) as? NSFont
        return font?.fontDescriptor.symbolicTraits.contains(.bold) ?? false
    }

    // A tag left open in one span doesn't style the text after it.
    func testUnclosedTagDoesNotLeakOutOfSpan() {
        let string = PSMTitleMarkup.attributedString(for: "<html><b>x</html> y <html>z</html>",
                                                     mode: .autoDetect,
                                                     attributes: [.font: NSFont.systemFont(ofSize: 12)])
        XCTAssertEqual(string.string, "x y z")
        XCTAssertTrue(isBold(string, at: 0))
        XCTAssertFalse(isBold(string, at: 2))
        XCTAssertFalse(isBold(string, at: 4))
    }

    func testUnclosedColorDoesNotLeakOutOfSpan() {
        let string = PSMTitleMarkup.attributedString(for: "<html><font color=#ff0000>x</html> y",
                                                     mode: .autoDetect,
                                                     attributes: [.font: NSFont.systemFont(ofSize: 12)])
        XCTAssertEqual(string.string, "x y")
        XCTAssertNotNil(string.attribute(.foregroundColor, at: 0, effectiveRange: nil))
        XCTAssertNil(string.attribute(.foregroundColor, at: 2, effectiveRange: nil))
    }

    // A stray <html> inside a span is dropped, as in Always mode, rather
    // than shown.
    func testNestedOpenTagInsideSpanIsDropped() {
        XCTAssertEqual(PSMTitleMarkup.visibleText(for: "p<html> <html><b>s</b></html>", mode: .autoDetect),
                       "p s")
    }

    // MARK: - A title and subtitle drawn on separate lines

    private func lines(_ title: String, _ subtitle: String, _ mode: PSMHTMLTitleMode) -> [String] {
        return PSMTitleMarkup.lines(title: title, subtitle: subtitle, mode: mode)
    }

    func testLinesWithoutSpan() {
        XCTAssertEqual(lines("a", "b", .autoDetect), ["a", "b"])
    }

    func testLinesKeepCompleteSpans() {
        XCTAssertEqual(lines("<html>a</html>", "<html>b</html>", .autoDetect),
                       ["<html>a</html>", "<html>b</html>"])
    }

    // A span that crosses the line break is closed before it and reopened
    // after it, so each line is still complete.
    func testLinesCloseSpanAtLineBreak() {
        XCTAssertEqual(lines("<html><b>a</b>", "b</html>", .autoDetect),
                       ["<html><b>a</b></html>", "<html>b</html>"])
    }

    // An unclosed <html> with no </html> after the line break isn't a span.
    func testLinesLeaveUnterminatedSpan() {
        XCTAssertEqual(lines("<html>a", "b", .autoDetect), ["<html>a", "b"])
    }

    // Never shows titles exactly as written.
    func testLinesInPlainTextModeAreUnchanged() {
        XCTAssertEqual(lines("<html>a", "b</html>", .plainText), ["<html>a", "b</html>"])
    }

    func testLinesInHTMLModeAreUnchanged() {
        XCTAssertEqual(lines("<b>a", "b</b>", .HTML), ["<b>a", "b</b>"])
    }

    func testLinesIgnoreStrayCloseTag() {
        XCTAssertEqual(lines("a", "b</html>", .autoDetect), ["a", "b</html>"])
    }

    func testLinesIgnoreCase() {
        XCTAssertEqual(lines("<HTML>a", "b</Html>", .autoDetect), ["<HTML>a</html>", "<html>b</Html>"])
    }

    func testLinesCloseOnlyTheOpenSpan() {
        XCTAssertEqual(lines("<html>a</html> <html>c", "d</html>", .autoDetect),
                       ["<html>a</html> <html>c</html>", "<html>d</html>"])
    }

    // MARK: - First character, for a compact pinned tab

    func testFirstCharacterSkipsMarkup() {
        XCTAssertEqual(PSMTitleMarkup.firstCharacter(for: "<html><b>Vim</b></html>", mode: .autoDetect), "V")
        XCTAssertEqual(PSMTitleMarkup.firstCharacter(for: "<b>Vim</b>", mode: .HTML), "V")
    }

    func testFirstCharacterOfPlainText() {
        XCTAssertEqual(PSMTitleMarkup.firstCharacter(for: "<b>Vim</b>", mode: .plainText), "<")
        XCTAssertEqual(PSMTitleMarkup.firstCharacter(for: "👍🏽x", mode: .autoDetect), "👍🏽")
        XCTAssertEqual(PSMTitleMarkup.firstCharacter(for: "", mode: .autoDetect), "")
    }

    // MARK: - Stored values

    func testOutOfRangeModeIsPlainText() {
        XCTAssertEqual(PSMTitleMarkup.mode(rawValue: 7), .plainText)
        XCTAssertEqual(PSMTitleMarkup.mode(rawValue: -1), .plainText)
        XCTAssertEqual(PSMTitleMarkup.mode(rawValue: 2), .autoDetect)
    }
}

// The mode replaces the “Support basic HTML tags in tab titles” checkbox.
final class TabTitleHTMLModeMigrationTests: XCTestCase {
    private var savedMode: Any?
    private var savedLegacy: Any?

    override func setUp() {
        super.setUp()
        let defaults = iTermUserDefaults.userDefaults()
        savedMode = defaults.object(forKey: kPreferenceKeyTabTitleHTMLMode)
        savedLegacy = defaults.object(forKey: kPreferenceKeyHTMLTabTitles)
        iTermPreferences.setObject(nil, forKey: kPreferenceKeyTabTitleHTMLMode)
        iTermPreferences.setObject(nil, forKey: kPreferenceKeyHTMLTabTitles)
    }

    override func tearDown() {
        iTermPreferences.setObject(savedMode, forKey: kPreferenceKeyTabTitleHTMLMode)
        iTermPreferences.setObject(savedLegacy, forKey: kPreferenceKeyHTMLTabTitles)
        super.tearDown()
    }

    func testDefaultIsPlainText() {
        XCTAssertEqual(iTermPreferences.tabTitleHTMLMode, .plainText)
    }

    func testCheckedCheckboxBecomesHTML() {
        iTermPreferences.setBool(true, forKey: kPreferenceKeyHTMLTabTitles)
        XCTAssertEqual(iTermPreferences.tabTitleHTMLMode, .HTML)
    }

    func testUncheckedCheckboxBecomesPlainText() {
        iTermPreferences.setBool(false, forKey: kPreferenceKeyHTMLTabTitles)
        XCTAssertEqual(iTermPreferences.tabTitleHTMLMode, .plainText)
    }

    func testModeWinsOverCheckbox() {
        iTermPreferences.setBool(true, forKey: kPreferenceKeyHTMLTabTitles)
        iTermPreferences.setInteger(PSMHTMLTitleMode.autoDetect.rawValue, forKey: kPreferenceKeyTabTitleHTMLMode)
        XCTAssertEqual(iTermPreferences.tabTitleHTMLMode, .autoDetect)
    }

    func testOutOfRangeStoredModeIsPlainText() {
        iTermPreferences.setInteger(7, forKey: kPreferenceKeyTabTitleHTMLMode)
        XCTAssertEqual(iTermPreferences.tabTitleHTMLMode, .plainText)
    }

    func testAutoDetectRemovesOnlyWrappedMarkup() {
        iTermPreferences.setInteger(PSMHTMLTitleMode.autoDetect.rawValue, forKey: kPreferenceKeyTabTitleHTMLMode)
        XCTAssertEqual(("a < b <html><b>c</b></html>" as NSString).removingHTMLFromTabTitleIfNeeded(),
                       "a < b c")
        XCTAssertEqual(("<b>c</b>" as NSString).removingHTMLFromTabTitleIfNeeded(), "<b>c</b>")
    }
}

// A tab's label is split into a title and a subtitle at its first line break,
// as written: how they're read depends on the mode, which styles apply when
// drawing.
final class PSMTabBarCellLabelSplitTests: XCTestCase {
    func testSplitKeepsLabelAsWritten() {
        let control = PSMTabBarControl(frame: NSRect(x: 0, y: 0, width: 400, height: 24))
        let cell = PSMTabBarCell(controlView: control)!
        cell.stringValue = "<html><b>a</b>\nb</html>"
        XCTAssertEqual(cell.stringValue, "<html><b>a</b>")
        XCTAssertEqual(cell.subtitleString, "b</html>")
    }
}
