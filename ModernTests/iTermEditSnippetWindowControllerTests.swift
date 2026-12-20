//
//  iTermEditSnippetWindowControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermEditSnippetWindowController, the sheet
//  that adds or edits a snippet. It is the File's Owner of
//  iTermEditSnippetWindowController.xib. The Snippets settings and the
//  Snippets tool make one with a snippet to edit, or with none to add a new
//  one, and show its window as a sheet. OK hands the edited snippet to the
//  completion block and Cancel hands it nil; both end the sheet.
//
//  The sheet's actions and the outlets are reached by selector and by
//  key-value coding, as the xib reaches them. No sheet is shown and nothing
//  is put on screen: the window is loaded but never ordered in, and a window
//  that only reports a sheet parent stands in for a real sheet.
//

import AppKit
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

// A window that reports a given window as its sheet parent, so that ending
// the sheet can be observed without showing one.
private final class EditSnippetSheetWindow: NSWindow {
    var sheetParentForTesting: NSWindow?

    override var sheetParent: NSWindow? {
        return sheetParentForTesting
    }
}

// A window that records each sheet it is asked to end instead of ending it.
private final class EditSnippetSheetEndRecorder: NSWindow {
    var endedSheets: [NSWindow] = []

    override func endSheet(_ sheetWindow: NSWindow) {
        endedSheets.append(sheetWindow)
    }
}

// Records each alert iTermWarning would show, and answers with the first
// button, so that the help button's alert is never put on screen.
private final class EditSnippetWarningRecorder: NSObject, iTermWarningHandler {
    var alerts: [NSAlert] = []
    var identifiers: [String?] = []

    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        alerts.append(alert)
        identifiers.append(identifier)
        return .alertFirstButtonReturn
    }
}

final class iTermEditSnippetWindowControllerTests: XCTestCase {
    private let runtimeName = "iTermEditSnippetWindowController"

    // MARK: - Helpers

    private func makeSnippet(title: String = "Greeting",
                             value: String = "echo hello\n",
                             guid: String = "EDIT-SNIPPET-TEST-GUID",
                             tags: [String] = ["shell", "folder/sub"],
                             escaping: iTermSendTextEscaping = .none) -> iTermSnippet {
        return iTermSnippet(title: title,
                            value: value,
                            guid: guid,
                            tags: tags,
                            escaping: escaping,
                            version: 1)
    }

    private func allSubviews(of view: NSView) -> [NSView] {
        return view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }

    private func findButton(withAction name: String, in window: NSWindow) -> NSButton? {
        guard let contentView = window.contentView else {
            return nil
        }
        return allSubviews(of: contentView)
            .compactMap { $0 as? NSButton }
            .first { $0.action == NSSelectorFromString(name) }
    }

    private func outlet<T>(_ key: String, of controller: NSWindowController, as type: T.Type) throws -> T {
        return try XCTUnwrap(controller.value(forKey: key) as? T, key)
    }

    private func titleView(_ controller: NSWindowController) throws -> NSTextField {
        return try outlet("_titleView", of: controller, as: NSTextField.self)
    }

    private func valueView(_ controller: NSWindowController) throws -> NSTextView {
        return try outlet("_valueView", of: controller, as: NSTextView.self)
    }

    private func escapingButton(_ controller: NSWindowController) throws -> NSPopUpButton {
        return try outlet("_escapingButton", of: controller, as: NSPopUpButton.self)
    }

    private func tokenView(_ controller: NSWindowController) throws -> NSTokenField {
        return try outlet("_tokenView", of: controller, as: NSTokenField.self)
    }

    private func send(_ action: String, to controller: NSWindowController) {
        _ = controller.perform(NSSelectorFromString(action), with: nil)
    }

    // Loads the controller's nib, then gives the controller a stand-in window
    // whose sheet parent is a recorder, so that OK and Cancel end a sheet the
    // test can see. The outlets keep pointing at the nib's controls.
    private func attachSheetRecorder(to controller: NSWindowController) throws -> (EditSnippetSheetWindow, EditSnippetSheetEndRecorder) {
        _ = try XCTUnwrap(controller.window)
        let recorder = EditSnippetSheetEndRecorder(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                                                   styleMask: [.borderless],
                                                   backing: .buffered,
                                                   defer: true)
        recorder.isReleasedWhenClosed = false
        let sheet = EditSnippetSheetWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                                           styleMask: [.borderless],
                                           backing: .buffered,
                                           defer: true)
        sheet.isReleasedWhenClosed = false
        sheet.sheetParentForTesting = recorder
        controller.window = sheet
        return (sheet, recorder)
    }

    // Runs the body with the general pasteboard holding only the given
    // string, or nothing when the string is nil, and puts the pasteboard's
    // earlier items back afterwards.
    private func withGeneralPasteboard(holding string: String?, _ body: () throws -> Void) rethrows {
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
        pasteboard.clearContents()
        if let string {
            pasteboard.setString(string, forType: .string)
        }
        try body()
    }

    // MARK: - Nib loading

    // Loads the xib as the initializer does and checks that the File's Owner
    // is of the class, that every outlet the xib lists is set, that the
    // window's delegate is the controller, that the token field's delegate is
    // the controller once the window has loaded, and that the OK, Cancel and
    // help buttons target the controller, which responds to their actions.
    func testNibLoadsWithEveryOutletAndAction() throws {
        let controller = iTermEditSnippetWindowController(snippet: makeSnippet()) { _ in }
        XCTAssertEqual(controller.windowNibName, runtimeName)
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window is NSPanel)
        let controllerClass: AnyClass = try XCTUnwrap(object_getClass(controller))
        XCTAssertEqual(NSStringFromClass(controllerClass), runtimeName)
        XCTAssertTrue(window.delegate === controller)

        XCTAssertTrue(try titleView(controller).window === window)
        XCTAssertTrue(try valueView(controller).window === window)
        XCTAssertTrue(try escapingButton(controller).window === window)
        let tokens = try tokenView(controller)
        XCTAssertTrue(tokens.window === window)
        XCTAssertTrue(tokens.delegate === controller)

        for action in ["ok:", "cancel:", "help:"] {
            let button = try XCTUnwrap(findButton(withAction: action, in: window), action)
            XCTAssertTrue(button.target === controller, action)
            XCTAssertTrue(controller.responds(to: NSSelectorFromString(action)), action)
        }
    }

    // The class is found by its runtime name, as the xib names it.
    func testClassIsFoundByItsRuntimeName() throws {
        let anyClass: AnyClass = try XCTUnwrap(NSClassFromString(runtimeName))
        XCTAssertTrue(anyClass is NSWindowController.Type)
    }

    // MARK: - Initializing with a snippet

    // Before the sheet is used, the controller's snippet is a new snippet
    // with the given snippet's title, value, GUID, tags and escaping, and the
    // current version, not the given snippet's version.
    func testSnippetBeforeEditingCopiesTheGivenSnippet() throws {
        let original = makeSnippet(escaping: .compatibility)
        let controller = iTermEditSnippetWindowController(snippet: original) { _ in }
        let snippet = try XCTUnwrap(controller.snippet)
        XCTAssertFalse(snippet === original)
        XCTAssertEqual(snippet.title, "Greeting")
        XCTAssertEqual(snippet.value, "echo hello\n")
        XCTAssertEqual(snippet.guid, "EDIT-SNIPPET-TEST-GUID")
        XCTAssertEqual(snippet.tags, ["shell", "folder/sub"])
        XCTAssertEqual(snippet.escaping, .compatibility)
        XCTAssertEqual(snippet.version, iTermSnippet.currentVersion())
        XCTAssertNotEqual(snippet.version, original.version)
    }

    // Loading the window fills the controls from the snippet and turns off
    // the text view's automatic substitutions, so that a snippet's quotes,
    // dashes and links are kept as typed.
    func testLoadingTheWindowFillsTheControls() throws {
        let controller = iTermEditSnippetWindowController(snippet: makeSnippet()) { _ in }
        _ = try XCTUnwrap(controller.window)
        XCTAssertEqual(try titleView(controller).stringValue, "Greeting")
        let value = try valueView(controller)
        XCTAssertEqual(value.string, "echo hello\n")
        XCTAssertFalse(value.isAutomaticQuoteSubstitutionEnabled)
        XCTAssertFalse(value.isAutomaticLinkDetectionEnabled)
        XCTAssertFalse(value.isAutomaticDataDetectionEnabled)
        XCTAssertFalse(value.isAutomaticDashSubstitutionEnabled)
        XCTAssertFalse(value.isAutomaticTextReplacementEnabled)
        XCTAssertFalse(value.isAutomaticSpellingCorrectionEnabled)
        XCTAssertEqual(try tokenView(controller).objectValue as? [String], ["shell", "folder/sub"])
        XCTAssertEqual(try escapingButton(controller).selectedTag(), 0)
    }

    // An escaping with no item in the pop-up menu (the Vim escapings) leaves
    // the menu's own selection, C-Style Backslash Escaping (tag 2), so OK
    // then saves that escaping.
    func testEscapingWithNoMenuItemKeepsTheDefaultSelection() throws {
        var received: iTermSnippet?
        let controller = iTermEditSnippetWindowController(snippet: makeSnippet(escaping: .vim)) { received = $0 }
        _ = try attachSheetRecorder(to: controller)
        XCTAssertEqual(try escapingButton(controller).selectedTag(), 2)
        send("ok:", to: controller)
        XCTAssertEqual(received?.escaping, .common)
    }

    // MARK: - A new snippet

    // With no snippet and a string on the pasteboard, the new snippet's
    // value is that string and its title is the string shortened to at most
    // 40 characters with an ellipsis. Its tags are empty, its escaping is
    // C-style backslash escaping, and its GUID is a new UUID.
    func testNewSnippetTakesThePasteboardString() throws {
        let text = String(repeating: "abcdefghij", count: 6)
        try withGeneralPasteboard(holding: text) {
            let controller = iTermEditSnippetWindowController(snippet: nil) { _ in }
            let snippet = try XCTUnwrap(controller.snippet)
            XCTAssertEqual(snippet.value, text)
            XCTAssertEqual(snippet.title, String(text.prefix(39)) + "…")
            XCTAssertEqual(snippet.tags, [])
            XCTAssertEqual(snippet.escaping, .common)
            XCTAssertNotNil(UUID(uuidString: snippet.guid))
            XCTAssertEqual(snippet.version, iTermSnippet.currentVersion())

            _ = try XCTUnwrap(controller.window)
            XCTAssertEqual(try titleView(controller).stringValue, String(text.prefix(39)) + "…")
            XCTAssertEqual(try valueView(controller).string, text)
            XCTAssertEqual(try tokenView(controller).objectValue as? [String], [])
            XCTAssertEqual(try escapingButton(controller).selectedTag(), 2)
        }
    }

    // A short pasteboard string is the title unchanged.
    func testNewSnippetWithAShortPasteboardStringUsesItAsTheTitle() throws {
        try withGeneralPasteboard(holding: "ls -l") {
            let controller = iTermEditSnippetWindowController(snippet: nil) { _ in }
            let snippet = try XCTUnwrap(controller.snippet)
            XCTAssertEqual(snippet.title, "ls -l")
            XCTAssertEqual(snippet.value, "ls -l")
        }
    }

    // With no string on the pasteboard, the new snippet is titled “Untitled”
    // (localized) and its value is empty.
    func testNewSnippetWithAnEmptyPasteboardIsUntitled() throws {
        let untitled = Bundle.main.localizedString(forKey: "EditSnippet.Untitled", value: "Untitled", table: nil)
        try withGeneralPasteboard(holding: nil) {
            let controller = iTermEditSnippetWindowController(snippet: nil) { _ in }
            let snippet = try XCTUnwrap(controller.snippet)
            XCTAssertEqual(snippet.title, untitled)
            XCTAssertEqual(snippet.value, "")
            XCTAssertEqual(snippet.tags, [])
            XCTAssertEqual(snippet.escaping, .common)
            XCTAssertNotNil(UUID(uuidString: snippet.guid))
        }
    }

    // Each new snippet gets its own GUID, and the controller keeps it.
    func testEachNewSnippetGetsItsOwnGUID() throws {
        try withGeneralPasteboard(holding: nil) {
            let first = iTermEditSnippetWindowController(snippet: nil) { _ in }
            let second = iTermEditSnippetWindowController(snippet: nil) { _ in }
            let firstGUID = try XCTUnwrap(first.snippet?.guid)
            XCTAssertNotEqual(firstGUID, second.snippet?.guid)
            XCTAssertEqual(first.snippet?.guid, firstGUID)
        }
    }

    // MARK: - OK and Cancel

    // OK reads the controls, hands the edited snippet to the completion
    // block, and then ends the sheet. The snippet keeps its GUID.
    func testOKSavesTheControlsAndEndsTheSheet() throws {
        var received: [iTermSnippet?] = []
        var sheetsEndedBeforeCompletion: Int?
        var recorder: EditSnippetSheetEndRecorder?
        let controller = iTermEditSnippetWindowController(snippet: makeSnippet()) { snippet in
            received.append(snippet)
            sheetsEndedBeforeCompletion = recorder?.endedSheets.count
        }
        let (sheet, sheetRecorder) = try attachSheetRecorder(to: controller)
        recorder = sheetRecorder

        try titleView(controller).stringValue = "New title"
        try valueView(controller).string = "new\nvalue"
        try tokenView(controller).objectValue = ["one", "two/three"]
        XCTAssertTrue(try escapingButton(controller).selectItem(withTag: 1))

        send("ok:", to: controller)

        XCTAssertEqual(received.count, 1)
        let snippet = try XCTUnwrap(received.first ?? nil)
        XCTAssertEqual(snippet.title, "New title")
        XCTAssertEqual(snippet.value, "new\nvalue")
        XCTAssertEqual(snippet.guid, "EDIT-SNIPPET-TEST-GUID")
        XCTAssertEqual(snippet.tags, ["one", "two/three"])
        XCTAssertEqual(snippet.escaping, .compatibility)
        XCTAssertEqual(snippet.version, iTermSnippet.currentVersion())
        XCTAssertEqual(sheetsEndedBeforeCompletion, 0)
        XCTAssertEqual(sheetRecorder.endedSheets.count, 1)
        XCTAssertTrue(sheetRecorder.endedSheets.first === sheet)

        let kept = try XCTUnwrap(controller.snippet)
        XCTAssertEqual(kept.title, "New title")
        XCTAssertEqual(kept.value, "new\nvalue")
        XCTAssertEqual(kept.tags, ["one", "two/three"])
        XCTAssertEqual(kept.escaping, .compatibility)
    }

    // OK with every token removed saves no tags.
    func testOKWithNoTokensSavesNoTags() throws {
        var received: iTermSnippet?
        let controller = iTermEditSnippetWindowController(snippet: makeSnippet()) { received = $0 }
        _ = try attachSheetRecorder(to: controller)
        try tokenView(controller).objectValue = [String]()
        send("ok:", to: controller)
        XCTAssertEqual(received?.tags, [])
    }

    // Cancel hands nil to the completion block, ends the sheet, and from then
    // on the controller's snippet is nil.
    func testCancelHandsNilAndEndsTheSheet() throws {
        var received: [iTermSnippet?] = []
        let controller = iTermEditSnippetWindowController(snippet: makeSnippet()) { received.append($0) }
        let (sheet, recorder) = try attachSheetRecorder(to: controller)
        try titleView(controller).stringValue = "Ignored"

        send("cancel:", to: controller)

        XCTAssertEqual(received.count, 1)
        XCTAssertNil(received.first ?? nil)
        XCTAssertNil(controller.snippet)
        XCTAssertEqual(recorder.endedSheets.count, 1)
        XCTAssertTrue(recorder.endedSheets.first === sheet)
    }

    // OK after Cancel clears the canceled state, so the snippet is back.
    func testOKAfterCancelSavesTheSnippet() throws {
        var received: [iTermSnippet?] = []
        let controller = iTermEditSnippetWindowController(snippet: makeSnippet()) { received.append($0) }
        _ = try attachSheetRecorder(to: controller)
        send("cancel:", to: controller)
        send("ok:", to: controller)
        XCTAssertEqual(received.count, 2)
        XCTAssertEqual((received.last ?? nil)?.title, "Greeting")
        XCTAssertEqual(controller.snippet?.title, "Greeting")
    }

    // The completion property is the block given to the initializer.
    func testCompletionPropertyCallsTheGivenBlock() {
        var received: [iTermSnippet?] = []
        let controller = iTermEditSnippetWindowController(snippet: nil) { received.append($0) }
        let snippet = makeSnippet()
        controller.completion(snippet)
        controller.completion(nil)
        XCTAssertEqual(received.count, 2)
        XCTAssertTrue((received.first ?? nil) === snippet)
        XCTAssertNil(received.last ?? nil)
    }

    // MARK: - Help

    // The help button shows a warning headed “Escaping” whose text explains
    // the three escaping modes, with one OK button and no identifier.
    func testHelpShowsTheEscapingExplanation() throws {
        let recorder = EditSnippetWarningRecorder()
        let saved = iTermWarning.warningHandler()
        iTermWarning.setWarningHandler(recorder)
        defer { iTermWarning.setWarningHandler(saved) }

        let controller = iTermEditSnippetWindowController(snippet: makeSnippet()) { _ in }
        send("help:", to: controller)

        XCTAssertEqual(recorder.alerts.count, 1)
        let alert = try XCTUnwrap(recorder.alerts.first)
        let heading = Bundle.main.localizedString(forKey: "EditSnippet.EscapingTitle", value: "Escaping", table: nil)
        XCTAssertEqual(alert.messageText, heading)
        let english = "C-Style Backslash Escaping supports: \\a (bell), \\b (backspace), \\e (escape), \\n (newline), \\r (carriage return), \\t (tab), \\\\ (backslash), and \\x followed by two hex digits giving a single byte of UTF-8.\n\n"
            + "Unescaped Literal Text does not have any special characters.\n\n"
            + "Backward Compatibility Escaping, which is not recommended for new snippets, supports: \\n (newline), \\e (escape), \\a (bell), and \\t (tab).\n\n"
        let explanation = Bundle.main.localizedString(forKey: "EditSnippet.EscapingHelp", value: english, table: nil)
        XCTAssertEqual(alert.informativeText, explanation)
        XCTAssertEqual(alert.buttons.map(\.title), [iTermLocalizedOK()])
        XCTAssertEqual(recorder.identifiers.count, 1)
        XCTAssertNil(recorder.identifiers.first ?? "not nil")
    }

    // MARK: - Token field delegate

    // The token field delegate accepts every token as typed.
    func testTokenFieldAcceptsTokensUnchanged() throws {
        let controller = iTermEditSnippetWindowController(snippet: makeSnippet()) { _ in }
        let delegate = try XCTUnwrap(controller as NSObject as? NSTokenFieldDelegate)
        let field = NSTokenField(frame: .zero)
        let tokens: [Any] = ["a", "b/c"]
        let result = delegate.tokenField?(field, shouldAdd: tokens, at: 1)
        XCTAssertEqual(result as? [String], ["a", "b/c"])
    }
}
