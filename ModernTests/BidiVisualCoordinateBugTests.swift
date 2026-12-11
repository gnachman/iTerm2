//
//  BidiVisualCoordinateBugTests.swift
//  ModernTests
//
//  On a bidi line the view works in VISUAL columns (x / cellWidth) and must
//  convert to LOGICAL cells through the line's BidiDisplayInfo before asking
//  the model anything (see -[PTYTextView logicalCoordForVisualCoord:]). Each
//  test here pins a site that used to skip that conversion. The "Bug:"
//  comments describe what each site did before it converted.
//
//  The fixture is «سلام دنیا» (nine cells) on a 20-column screen. With paragraph
//  direction detection on it is right-justified, so logical 0 is drawn at
//  visual 19 and logical 8 at visual 11. A visual column used as a logical one
//  lands on the wrong cell (often a trailing blank), which is easy to see.
//
//  Methods that take an NSEvent compute their grid coordinate from the mouse
//  location with -clickPoint:allowRightMarginOverflow: or -coordForEvent:.
//  Both map the mouse to the visual column under it and nothing else, so the
//  text view here overrides them to return a chosen visual column. Everything
//  after that is the real code path under test.
//

import XCTest
@testable import iTerm2SharedARC

private class VisualCoordFakeSession: FakeSession {
    private let syncConfig: VT100MutableScreenConfiguration = {
        let c = VT100MutableScreenConfiguration()
        c.sessionGuid = "BidiVisualCoordinateBugTests"
        return c
    }()
    override func screenRestore(_ state: VT100ScreenState?) {
        guard let state else {
            return
        }
        screen?.restore(state)
    }
    override func screenUpdateDisplay(_ redraw: Bool) {
        guard let screen else { return }
        _ = screen.synchronize(withConfig: syncConfig, expect: nil, checkTriggers: .none,
                               resetOverflow: false, mutableState: screen.mutableState)
    }
}

// A text view whose mouse is over a chosen VISUAL cell. Only the mouse to grid
// mapping is replaced; it returns the visual column, exactly as the real
// mapping does for a mouse over that column.
private class MouseAtVisualCellTextView: PTYTextView {
    var mouseVisualCoord = VT100GridCoord(x: 0, y: 0)

    override func clickPoint(_ event: NSEvent?, allowRightMarginOverflow: Bool) -> NSPoint {
        return NSPoint(x: CGFloat(mouseVisualCoord.x), y: CGFloat(mouseVisualCoord.y))
    }

    override func coord(for event: NSEvent?) -> VT100GridCoord {
        return mouseVisualCoord
    }

    override func coord(forMouseLocation screenPoint: NSPoint) -> VT100GridCoord {
        return mouseVisualCoord
    }
}

// Selectors that exist on PTYTextView / iTermTextDrawingHelper but are not in a
// header Swift can see. Declaring them here lets the tests call the real
// methods through AnyObject lookup.
@objc private protocol BidiVisualCoordinatePrivateMethods {
    @objc(extendSelectionWithEvent:)
    func extendSelection(withEvent event: NSEvent)

    @objc(copyLinkAddressWithEvent:)
    func copyLinkAddress(withEvent event: NSEvent)

    @objc(addViewForNote:focus:visible:)
    func addView(forNote annotation: AnyObject, focus: Bool, visible: Bool)

    @objc(mouseHandlerInUnderlinedRangeForEvent:)
    func mouseHandlerInUnderlinedRange(forEvent event: NSEvent?) -> Bool

    @objc(placeCursorOnCurrentLineWithEvent:verticalOk:)
    func placeCursorOnCurrentLine(withEvent event: NSEvent, verticalOk: Bool)

    @objc(mouseHandlerDidSingleClick:event:)
    func mouseHandlerDidSingleClick(_ handler: AnyObject?, event: NSEvent)

    @objc(drawNoteRangesOnLine:columnGeometry:virtualOffset:)
    func drawNoteRanges(onLine line: Int32, columnGeometry: ColumnGeometry?, virtualOffset: CGFloat)

    @objc(moveSelectionEndpointToX:Y:locationInTextView:)
    func moveSelectionEndpoint(toX x: Int32, y: Int32, locationInTextView: NSPoint) -> Bool
}

// Records what the text view sends to the shell. Only the one selector the
// cursor-placement path uses is implemented.
private class KeystrokeRecorder: NSObject {
    var written = ""
    @objc(writeStringWithLatin1Encoding:)
    func writeString(withLatin1Encoding string: String) {
        written += string
    }
}

class BidiVisualCoordinateBugTests: XCTestCase {
    private var session = VisualCoordFakeSession()
    private var savedDetect: Any?
    private var savedBidi: Any?
    private var savedSelectionCopies: Any?
    private var savedSaveHistory: Any?
    private var imageCodes: [unichar] = []
    private let width: Int32 = 20
    private let persian = "سلام دنیا"

    override func setUp() {
        super.setUp()
        savedBidi = iTermUserDefaults.userDefaults().object(forKey: kPreferenceKeyBidi)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyBidi)
        XCTAssertTrue(iTermPreferences.bidiEnabled(), "probe: bidi is on")
        savedDetect = iTermUserDefaults.userDefaults().object(forKey: "DetectParagraphDirection")
        iTermUserDefaults.userDefaults().set(true, forKey: "DetectParagraphDirection")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        // Keep the shift-click test from copying to the real pasteboard.
        savedSelectionCopies = iTermUserDefaults.userDefaults().object(forKey: kPreferenceKeySelectionCopiesText)
        iTermPreferences.setBool(false, forKey: kPreferenceKeySelectionCopiesText)
        // Keep the copy-link test from writing paste history to disk.
        savedSaveHistory = iTermUserDefaults.userDefaults().object(forKey: kPreferenceKeySavePasteAndCommandHistory)
        iTermPreferences.setBool(false, forKey: kPreferenceKeySavePasteAndCommandHistory)
    }

    override func tearDown() {
        for code in imageCodes {
            ReleaseImage(code)
        }
        imageCodes = []
        iTermPreferences.setObject(savedSaveHistory, forKey: kPreferenceKeySavePasteAndCommandHistory)
        iTermPreferences.setObject(savedSelectionCopies, forKey: kPreferenceKeySelectionCopiesText)
        if let savedDetect {
            iTermUserDefaults.userDefaults().set(savedDetect, forKey: "DetectParagraphDirection")
        } else {
            iTermUserDefaults.userDefaults().removeObject(forKey: "DetectParagraphDirection")
        }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        iTermPreferences.setObject(savedBidi, forKey: kPreferenceKeyBidi)
        super.tearDown()
    }

    // MARK: - Fixtures

    private enum Step {
        // Fed through the terminal parser, for escape sequences such as OSC 8.
        case inject(String)
        // Run against the mutable state.
        case write((VT100ScreenMutableState) -> Void)
    }

    // A text view over a 20x3 screen built by running `steps` in order.
    private func makeTextView(_ steps: [Step]) -> MouseAtVisualCellTextView {
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, m, _ in
            m.terminalEnabled = true
            m.terminal!.termType = "xterm"
            screen.destructivelySetScreenWidth(self.width, height: 3, mutableState: m)
        })
        for step in steps {
            switch step {
            case .inject(let string):
                screen.inject(string.data(using: .utf8)!)
                screen.waitForQueuedTokensForTesting()
            case .write(let block):
                screen.performBlock(joinedThreads: { _, m, _ in block(m) })
            }
        }
        screen.performBlock(joinedThreads: { _, m, _ in
            m.populateRTLStateIfNeeded()
        })
        let textView = MouseAtVisualCellTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))!
        textView.dataSource = screen
        return textView
    }

    // «سلام دنیا» with «سلام» hyperlinked to https://example.com/. Only the OSC 8
    // open and close go through the parser; the text is appended directly.
    private func makeLinkedPersianTextView() -> MouseAtVisualCellTextView {
        return makeTextView([.inject("\u{1b}]8;;https://example.com/\u{1b}\\"),
                             .write({ m in m.appendString(atCursor: "سلام") }),
                             .inject("\u{1b}]8;;\u{1b}\\"),
                             .write({ m in m.appendString(atCursor: " دنیا") })])
    }

    // Left-to-right control: «hello» hyperlinked, then « world». No reordering,
    // so visual and logical columns agree. Tests use it to prove the harness
    // reaches the behavior at all, so a failure on the Persian line is the bug.
    private func makeLinkedLatinTextView() -> MouseAtVisualCellTextView {
        return makeTextView([.inject("\u{1b}]8;;https://example.com/\u{1b}\\"),
                             .write({ m in m.appendString(atCursor: "hello") }),
                             .inject("\u{1b}]8;;\u{1b}\\"),
                             .write({ m in m.appendString(atCursor: " world") })])
    }

    private func makePersianTextView() -> MouseAtVisualCellTextView {
        return makeTextView([.write({ m in m.appendString(atCursor: self.persian) })])
    }

    private func screen(_ textView: PTYTextView) -> VT100Screen {
        return textView.dataSource as! VT100Screen
    }

    // The real visual to logical conversion, used only by probes.
    private func logicalX(_ textView: PTYTextView, visualX: Int32) -> Int32 {
        return textView.mouseReportCoord(forVisualCoord: VT100GridCoord(x: visualX, y: 0)).x
    }

    // Proves the fixture line is reordered the way the tests assume.
    private func assertReordered(_ textView: PTYTextView,
                                 visualX: Int32,
                                 isLogical expected: Int32,
                                 file: StaticString = #filePath,
                                 line: UInt = #line) {
        XCTAssertNotNil(screen(textView).bidiInfo(forLine: 0), "probe: line 0 is bidi-reordered",
                        file: file, line: line)
        XCTAssertEqual(logicalX(textView, visualX: visualX), expected,
                       "probe: visual \(visualX) holds logical \(expected)", file: file, line: line)
    }

    private func mouseEvent(_ type: NSEvent.EventType = .leftMouseDown,
                            modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        // x is past the side margin so the context menu does not treat the
        // click as a click on a mark in the margin.
        return NSEvent.mouseEvent(with: type,
                                  location: NSPoint(x: 100, y: 50),
                                  modifierFlags: modifiers,
                                  timestamp: 0,
                                  windowNumber: 0,
                                  context: nil,
                                  eventNumber: 0,
                                  clickCount: 1,
                                  pressure: 1)!
    }

    private func selectLogical(_ textView: PTYTextView, from start: Int32, to end: Int32) {
        let range = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(start, 0, end, 0), 0, 0)
        textView.selection.setSelectedLogicalRange(range, mode: .kiTermSelectionModeCharacter)
    }

    private func menuHasAction(_ menu: NSMenu?, _ selectorName: String) -> Bool {
        let selector = NSSelectorFromString(selectorName)
        return menu?.items.contains { $0.action == selector } ?? false
    }

    // `text` then a two-cell inline image on the same row.
    private func makeTextThenImageTextView(_ text: String) -> MouseAtVisualCellTextView {
        var c = ImageCharForNewImage("bidi-test", 2, 1, false, NSEdgeInsetsZero)
        imageCodes.append(c.code)
        var cells: [screen_char_t] = []
        for x in 0..<2 {
            SetPositionInImageChar(&c, Int32(x), 0)
            cells.append(c)
        }
        return makeTextView([.write({ m in
            m.appendString(atCursor: text)
            cells.withUnsafeBufferPointer { buffer in
                m.appendScreenCharArray(atCursor: buffer.baseAddress!,
                                        length: 2,
                                        externalAttributeIndex: nil,
                                        rtlFound: false,
                                        dwcFree: true)
            }
        })])
    }

    private func makePersianThenImageTextView() -> MouseAtVisualCellTextView {
        return makeTextThenImageTextView("سلام")
    }

    // Left-to-right control: «abcd» then the image at logical (and visual) 4.
    private func makeLatinThenImageTextView() -> MouseAtVisualCellTextView {
        return makeTextThenImageTextView("abcd")
    }

    private func visualX(_ textView: PTYTextView, ofLogical logical: Int32) -> Int32 {
        guard let bidi = screen(textView).bidiInfo(forLine: 0) else {
            return logical
        }
        return bidi.visualForLogical(logical)
    }

    // MARK: - 1. Shift-click extend (extendSelectionWithEvent:)

    // Bug: -extendSelectionWithEvent: hands the VISUAL click column to
    // -beginExtendingSelectionAt:, which works in logical cells (the mouse
    // handler's own shift-click converts first). Shift-clicking the last letter
    // of «سلام» (visual 16, logical 3) after selecting its first letter should
    // select «سلام». Instead the endpoint becomes logical 16, past the text.
    func testShiftClickExtendUsesTheCellUnderTheMouse() {
        let textView = makePersianTextView()
        assertReordered(textView, visualX: 16, isLogical: 3)
        selectLogical(textView, from: 0, to: 1)
        XCTAssertEqual(textView.selectedText, "س", "probe: the first letter is selected")

        textView.mouseVisualCoord = VT100GridCoord(x: 16, y: 0)
        let responded: Void? = (textView as AnyObject).extendSelection?(withEvent: mouseEvent(modifiers: .shift))
        XCTAssertNotNil(responded, "probe: PTYTextView implements extendSelectionWithEvent:")

        XCTAssertEqual(textView.selectedText, "سلام",
                       "shift-click on the last letter of the first word extends to that letter")
    }

    // Dragging a shift-click extension to the right margin of a right-justified row: the right
    // edge (visual 20) is the start of the line, logical 0. Mouse-down converted it, but a drag
    // event at the same spot used to leave it unconverted, as logical 20, the other end of the row.
    func testDraggingAnExtensionToTheRightMarginReachesTheLineStart() {
        let textView = makePersianTextView()
        assertReordered(textView, visualX: 19, isLogical: 0)
        selectLogical(textView, from: 3, to: 5)
        let start = textView.logicalCoordForExtendingSelection(atVisualCoord: VT100GridCoord(x: width, y: 0))
        XCTAssertEqual(start.x, 0, "probe: the right edge is the start of the line")
        textView.selection.beginExtendingSelection(at: VT100GridAbsCoordMake(start.x, 0))

        // y is past the top margin and x past the side margin, so neither is treated specially.
        let moved = (textView as AnyObject).moveSelectionEndpoint?(toX: width, y: 0,
                                                                    locationInTextView: NSPoint(x: 100, y: 5))
        XCTAssertNotNil(moved, "probe: PTYTextView implements moveSelectionEndpointToX:Y:locationInTextView:")
        textView.selection.endLive()

        XCTAssertEqual(textView.selection.selectedIndexes(onAbsoluteLine: 0).map { $0 }, Array(0..<5),
                       "the selection runs from the start of the line to the original selection's end")
    }

    // Selects «دنیا» (logical 5..8) as a word.
    private func selectSecondWord(_ textView: PTYTextView) {
        let range = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(5, 0, 9, 0), 0, 0)
        textView.selection.setSelectedLogicalRange(range, mode: .kiTermSelectionModeWord)
        XCTAssertEqual(textView.selection.selectedIndexes(onAbsoluteLine: 0).map { $0 }, Array(5..<9),
                       "probe: the second word is selected")
    }

    // A word extends from the cell under the mouse. At the right edge of a right-justified row
    // (visual 20, past the last cell) that is the first letter, logical 0, so the extension takes in
    // the first word. It used to be converted as logical 20, the other end of the row, selecting
    // the blanks there instead.
    func testShiftClickExtendingAWordToTheRightMarginReachesTheLineStart() {
        let textView = makePersianTextView()
        assertReordered(textView, visualX: 19, isLogical: 0)
        selectSecondWord(textView)

        textView.mouseVisualCoord = VT100GridCoord(x: width, y: 0)
        _ = (textView as AnyObject).extendSelection?(withEvent: mouseEvent(modifiers: .shift))

        XCTAssertEqual(textView.selection.selectedIndexes(onAbsoluteLine: 0).map { $0 }, Array(0..<9),
                       "the extension takes in the first word")
    }

    func testDraggingAWordExtensionToTheRightMarginReachesTheLineStart() {
        let textView = makePersianTextView()
        assertReordered(textView, visualX: 19, isLogical: 0)
        selectSecondWord(textView)
        let start = textView.logicalCoordForExtendingSelection(atVisualCoord: VT100GridCoord(x: width, y: 0))
        XCTAssertEqual(start.x, 0, "probe: the cell beside the right edge is the first letter")
        textView.selection.beginExtendingSelection(at: VT100GridAbsCoordMake(start.x, 0))

        _ = (textView as AnyObject).moveSelectionEndpoint?(toX: width, y: 0,
                                                          locationInTextView: NSPoint(x: 100, y: 5))
        textView.selection.endLive()

        XCTAssertEqual(textView.selection.selectedIndexes(onAbsoluteLine: 0).map { $0 }, Array(0..<9),
                       "the extension takes in the first word")
    }

    // MARK: - 2. Copy Link Address (copyLinkAddressWithEvent:)

    // Bug: -copyLinkAddressWithEvent: looks up the hyperlink at the VISUAL
    // column. «سلام» is linked; the mouse is over its second letter (visual 18,
    // logical 1). The link address should be copied. Instead the lookup reads
    // logical 18, a blank with no link, and nothing is copied.
    func testCopyLinkAddressFindsTheLinkUnderTheMouse() {
        let textView = makeLinkedPersianTextView()
        assertReordered(textView, visualX: 18, isLogical: 1)
        let extractor = iTermTextExtractor(dataSource: screen(textView))
        XCTAssertEqual(extractor.urlOfHypertextLink(at: VT100GridCoord(x: 1, y: 0), urlId: nil, target: nil)?.absoluteString,
                       "https://example.com/", "probe: logical 1 carries the link")

        let pasteboard = NSPasteboard.general
        let savedItems = (pasteboard.pasteboardItems ?? []).map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
        defer {
            pasteboard.clearContents()
            pasteboard.writeObjects(savedItems)
        }
        let sentinel = "BidiVisualCoordinateBugTests sentinel"

        let control = makeLinkedLatinTextView()
        control.mouseVisualCoord = VT100GridCoord(x: 1, y: 0)
        pasteboard.clearContents()
        pasteboard.setString(sentinel, forType: .string)
        _ = (control as AnyObject).copyLinkAddress?(withEvent: mouseEvent())
        XCTAssertEqual(pasteboard.string(forType: .string), "https://example.com/",
                       "probe: on a left-to-right line the link under the mouse is copied")

        pasteboard.clearContents()
        pasteboard.setString(sentinel, forType: .string)
        textView.mouseVisualCoord = VT100GridCoord(x: 18, y: 0)
        let responded: Void? = (textView as AnyObject).copyLinkAddress?(withEvent: mouseEvent())
        XCTAssertNotNil(responded, "probe: PTYTextView implements copyLinkAddressWithEvent:")

        XCTAssertEqual(pasteboard.string(forType: .string), "https://example.com/",
                       "the link under the mouse is copied")
    }

    // MARK: - 3. Right-click inside an existing selection

    // Bug: -[iTermTextViewContextMenuHelper contextMenuWithEvent:] tests the
    // VISUAL click column against the logical selection. With all of
    // «سلام دنیا» selected, a right-click on «دنیا» (visual 13, logical 6) is
    // inside the selection, so the selection should be kept. Instead logical 13
    // is outside it, so the menu smart-selects the clicked word and replaces
    // the user's selection.
    func testRightClickInsideSelectionKeepsTheSelection() {
        let textView = makePersianTextView()
        textView.smartSelectionRules = SmartSelectionController.defaultRules()
        assertReordered(textView, visualX: 13, isLogical: 6)
        selectLogical(textView, from: 0, to: 9)
        XCTAssertEqual(textView.selectedText, persian, "probe: the whole text is selected")
        XCTAssertTrue(textView.selection.contains(VT100GridAbsCoordMake(6, 0)),
                      "probe: the clicked cell is selected")

        textView.mouseVisualCoord = VT100GridCoord(x: 13, y: 0)
        _ = textView.menu(for: mouseEvent(.rightMouseDown))

        XCTAssertEqual(textView.selectedText, persian,
                       "right-clicking inside the selection leaves it alone")
    }

    // MARK: - 4. Context menu image and hyperlink items (menuAtCoord:)

    // Bug: -menuAtCoord: passes the VISUAL coordinate to -urlOfHypertextLinkAt:.
    // A right-click on the linked word «سلام» (visual 18, logical 1) should offer
    // Copy Link Address. Instead the lookup reads logical 18, a blank.
    func testContextMenuOffersCopyLinkAddressForTheLinkUnderTheMouse() {
        let control = makeLinkedLatinTextView()
        control.mouseVisualCoord = VT100GridCoord(x: 1, y: 0)
        XCTAssertTrue(menuHasAction(control.menu(for: mouseEvent(.rightMouseDown)), "copyLinkAddress:"),
                      "probe: on a left-to-right line the menu offers Copy Link Address")

        let textView = makeLinkedPersianTextView()
        assertReordered(textView, visualX: 18, isLogical: 1)

        textView.mouseVisualCoord = VT100GridCoord(x: 18, y: 0)
        let menu = textView.menu(for: mouseEvent(.rightMouseDown))

        XCTAssertNotNil(menu, "probe: a context menu was built")
        XCTAssertTrue(menuHasAction(menu, "copyLinkAddress:"),
                      "the menu offers to copy the link under the mouse")
    }

    // Bug: -menuAtCoord: (and -contextMenuWithEvent:) ask for the image at the
    // VISUAL coordinate. A right-click on an inline image that follows RTL text
    // should show the image menu. Instead the lookup reads the logical cell
    // with the visual column's number, which is not the image.
    func testContextMenuShowsImageMenuForTheImageUnderTheMouse() {
        let control = makeLatinThenImageTextView()
        control.mouseVisualCoord = VT100GridCoord(x: 4, y: 0)
        XCTAssertTrue(menuHasAction(control.menu(for: mouseEvent(.rightMouseDown)), "saveImageAs:"),
                      "probe: on a left-to-right line the image menu is shown")

        let textView = makePersianThenImageTextView()
        let imageVisual = visualX(textView, ofLogical: 4)
        XCTAssertNotNil(screen(textView).bidiInfo(forLine: 0), "probe: line 0 is bidi-reordered")
        XCTAssertNotNil(textView.imageInfo(at: VT100GridCoord(x: 4, y: 0)), "probe: logical 4 is an image cell")
        XCTAssertNotEqual(imageVisual, 4, "probe: the image is not drawn at its logical column")
        XCTAssertEqual(logicalX(textView, visualX: imageVisual), 4, "probe: visual \(imageVisual) holds the image")

        textView.mouseVisualCoord = VT100GridCoord(x: imageVisual, y: 0)
        let menu = textView.menu(for: mouseEvent(.rightMouseDown))

        XCTAssertNotNil(menu, "probe: a context menu was built")
        XCTAssertTrue(menuHasAction(menu, "saveImageAs:"),
                      "the menu is the image menu for the image under the mouse")
    }

    // MARK: - 5. Cmd-hover underline hit test (isInUnderlinedRangeAtCoord:)

    // Bug: -isInUnderlinedRangeAtCoord: compares the VISUAL mouse coordinate
    // with underlinedRange, which is set from the URL action's LOGICAL range.
    // With «سلام» underlined, the mouse over its second letter (visual 18,
    // logical 1) is in the underlined range. Instead logical 18 is not.
    func testUnderlinedRangeHitTestUsesTheCellUnderTheMouse() {
        let textView = makePersianTextView()
        assertReordered(textView, visualX: 18, isLogical: 1)
        textView.drawingHelper.underlinedRange =
            VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, 0, 4, 0), 0, 0)

        textView.mouseVisualCoord = VT100GridCoord(x: 18, y: 0)
        let inRange = (textView as AnyObject).mouseHandlerInUnderlinedRange?(forEvent: mouseEvent())

        XCTAssertNotNil(inRange, "probe: PTYTextView implements mouseHandlerInUnderlinedRangeForEvent:")
        XCTAssertEqual(inRange, true, "the mouse over an underlined letter is in the underlined range")
    }

    // MARK: - 6. Annotations under the mouse

    private func addNoteOnFirstWord(_ textView: PTYTextView) -> PTYAnnotationReading? {
        var annotation: PTYAnnotationReading?
        screen(textView).performBlock(joinedThreads: { _, m, _ in
            annotation = m.addNote(withText: "note",
                                   inAbsoluteRange: VT100GridAbsCoordRangeMake(0, 0, 4, 0))
        })
        return annotation
    }

    // Bug: a click reveals annotations with -revealAnnotationsAt:toggle: using
    // the VISUAL coordinate from -coordForEvent: (mouseUp) or the context
    // menu's visual click point, but the lookup is logical. A click on «سلام»
    // (visual 17, logical 2), which carries a note, should find it. Instead the
    // lookup reads logical 17, a blank.
    func testRevealAnnotationsFindsTheNoteUnderTheMouse() {
        let textView = makePersianTextView()
        assertReordered(textView, visualX: 17, isLogical: 2)
        XCTAssertNotNil(addNoteOnFirstWord(textView), "probe: the note was added")
        XCTAssertEqual(screen(textView).annotations(in: VT100GridCoordRangeMake(2, 0, 3, 0)).count, 1,
                       "probe: logical 2 carries the note")

        XCTAssertTrue(textView.revealAnnotations(at: VT100GridCoord(x: 17, y: 0), toggle: false),
                      "a click on a noted letter finds its note")
    }

    // Bug: -mouseHandlerDidSingleClick:event: checks for an annotation at the
    // VISUAL coordinate before hiding all notes. A click on the noted word
    // (visual 17, logical 2) should leave its open note alone. Instead it finds
    // nothing at logical 17 and hides the note.
    func testSingleClickOnNotedTextKeepsItsNoteOpen() {
        let textView = makePersianTextView()
        assertReordered(textView, visualX: 17, isLogical: 2)
        guard let annotation = addNoteOnFirstWord(textView) else {
            return XCTFail("probe: the note was added")
        }
        let added: Void? = (textView as AnyObject).addView?(forNote: annotation as AnyObject, focus: false, visible: true)
        XCTAssertNotNil(added, "probe: PTYTextView implements addViewForNote:focus:visible:")
        guard let note = annotation.delegate as? PTYNoteViewController else {
            return XCTFail("probe: the note has a view controller")
        }
        XCTAssertFalse(note.isNoteHidden(), "probe: the note starts open")

        textView.mouseVisualCoord = VT100GridCoord(x: 17, y: 0)
        let responded: Void? = (textView as AnyObject).mouseHandlerDidSingleClick?(nil, event: mouseEvent())
        XCTAssertNotNil(responded, "probe: PTYTextView implements mouseHandlerDidSingleClick:event:")

        XCTAssertFalse(note.isNoteHidden(), "clicking the noted text does not hide its note")
    }

    // MARK: - 7. Option-click moves the cursor (placeCursorOnCurrentLineWithEvent:)

    // Bug: -placeCursorOnCurrentLineWithEvent:verticalOk: uses the VISUAL click
    // column as the target of a LOGICAL cursor walk (the cursor position and
    // successor/predecessor are logical). After typing «سلام دنیا» the cursor is
    // at logical 9. Option-clicking the first letter (visual 19, logical 0)
    // should send nine left arrows. Instead it walks right toward logical 19.
    func testOptionClickMovesCursorToTheCellUnderTheMouse() {
        let textView = makePersianTextView()
        assertReordered(textView, visualX: 19, isLogical: 0)
        XCTAssertEqual(screen(textView).cursorX(), 10, "probe: the cursor is just past the text, at logical 9")
        let output = screen(textView).terminalOutput()!
        let left = String(data: output.keyArrowLeft(0), encoding: .isoLatin1)!

        let recorder = KeystrokeRecorder()
        textView.delegate = unsafeBitCast(recorder as AnyObject, to: PTYTextViewDelegate.self)
        defer { textView.delegate = nil }

        textView.mouseVisualCoord = VT100GridCoord(x: 19, y: 0)
        let responded: Void? = (textView as AnyObject).placeCursorOnCurrentLine?(withEvent: mouseEvent(modifiers: .option),
                                                                                  verticalOk: false)
        XCTAssertNotNil(responded, "probe: PTYTextView implements placeCursorOnCurrentLineWithEvent:verticalOk:")

        XCTAssertEqual(recorder.written, String(repeating: left, count: 9),
                       "the cursor walks left from logical 9 to the first letter at logical 0")
    }

    // MARK: - 8. Pointer over an image (mouseIsOverImageInEvent:)

    // Bug: -mouseIsOverImageInEvent: (which picks the cursor shape) looks up
    // the image at the VISUAL coordinate. With the mouse over an inline image
    // that follows RTL text it should report YES. Instead it reads the logical
    // cell with the visual column's number.
    func testMouseIsOverImageUsesTheCellUnderTheMouse() {
        let control = makeLatinThenImageTextView()
        control.mouseVisualCoord = VT100GridCoord(x: 4, y: 0)
        XCTAssertTrue(control.mouseIsOverImage(in: mouseEvent()),
                      "probe: on a left-to-right line the mouse over the image is over it")

        let textView = makePersianThenImageTextView()
        let imageVisual = visualX(textView, ofLogical: 4)
        XCTAssertNotNil(screen(textView).bidiInfo(forLine: 0), "probe: line 0 is bidi-reordered")
        XCTAssertNotNil(textView.imageInfo(at: VT100GridCoord(x: 4, y: 0)), "probe: logical 4 is an image cell")
        XCTAssertNotEqual(imageVisual, 4, "probe: the image is not drawn at its logical column")
        XCTAssertEqual(logicalX(textView, visualX: imageVisual), 4, "probe: visual \(imageVisual) holds the image")

        textView.mouseVisualCoord = VT100GridCoord(x: imageVisual, y: 0)
        XCTAssertTrue(textView.mouseIsOverImage(in: mouseEvent()),
                      "the mouse over the image's cell is over the image")
    }

    // MARK: - 10. Legacy renderer note underline (drawNoteRangesOnLine:)

    // Bug: -[iTermTextDrawingHelper drawNoteRangesOnLine:columnGeometry:virtualOffset:] draws
    // the yellow note underline at range.location * cellWidth, a LOGICAL
    // column, while the text it marks is drawn at its visual columns. A note on
    // «سلام» (logical 0..3, drawn at visual 16..19) should be underlined at
    // visual 16..19. Instead the underline lands at columns 0..3, under blanks.
    func testLegacyNoteUnderlineIsDrawnUnderTheNotedText() {
        let textView = makePersianTextView()
        assertReordered(textView, visualX: 16, isLogical: 3)
        XCTAssertNotNil(addNoteOnFirstWord(textView), "probe: the note was added")

        let cellWidth: CGFloat = 10
        let cellHeight: CGFloat = 20
        let margin = CGFloat(iTermPreferences.sideMargins())
        let pixelWidth = Int(CGFloat(width) * cellWidth + 2 * margin)
        let pixelHeight = Int(cellHeight * 3)
        guard let helper = textView.drawingHelper else {
            return XCTFail("probe: the text view has a drawing helper")
        }
        helper.cellSize = NSSize(width: cellWidth, height: cellHeight)
        let frame = NSRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        helper.configureForOffscreenRendering(withFrame: frame, visibleRect: frame)

        let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                   pixelsWide: pixelWidth,
                                   pixelsHigh: pixelHeight,
                                   bitsPerSample: 8,
                                   samplesPerPixel: 4,
                                   hasAlpha: true,
                                   isPlanar: false,
                                   colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0,
                                   bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let responded: Void? = (helper as AnyObject).drawNoteRanges?(onLine: 0, columnGeometry: nil, virtualOffset: 0)
        NSGraphicsContext.restoreGraphicsState()
        XCTAssertNotNil(responded, "probe: iTermTextDrawingHelper implements drawNoteRangesOnLine:columnGeometry:virtualOffset:")

        // Collect the cells that hold any drawn (non-transparent) pixel.
        var drawnCells = Set<Int>()
        for py in 0..<pixelHeight {
            for px in 0..<pixelWidth {
                if let color = rep.colorAt(x: px, y: py), color.alphaComponent > 0.5 {
                    let cell = Int((CGFloat(px) - margin) / cellWidth)
                    drawnCells.insert(cell)
                }
            }
        }
        XCTAssertFalse(drawnCells.isEmpty, "probe: an underline was drawn")
        XCTAssertEqual(drawnCells, Set(16...19),
                       "the note underline is under the noted text at visual 16..19, got \(drawnCells.sorted())")
    }
}
