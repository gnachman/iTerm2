//
//  PTYTextViewShowAnnotationsMenuTests.swift
//  ModernTests
//
//  View > Show Annotations is a toggle whose check mark should say whether
//  the session's annotations are currently on screen. PTYTextView validates
//  the item from the note views among its subviews; a hidden note view must
//  leave the item unchecked. With no note views at all there is nothing to
//  show or hide, so the item is disabled and unchecked.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYTextViewShowAnnotationsMenuTests: XCTestCase {
    private var textView: PTYTextView!

    override func setUp() {
        super.setUp()
        textView = PTYTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    }

    // Validates a fresh Show Annotations item and returns whether the text
    // view enabled it and the state it gave the item.
    private func validate() -> (enabled: Bool, state: NSControl.StateValue) {
        let item = NSMenuItem(title: "Show Annotations",
                              action: NSSelectorFromString("showHideNotes:"),
                              keyEquivalent: "")
        let enabled = textView.validateMenuItem(item)
        return (enabled, item.state)
    }

    private func validatedState(file: StaticString = #filePath,
                                line: UInt = #line) -> NSControl.StateValue {
        let result = validate()
        XCTAssertTrue(result.enabled, "Show Annotations should be enabled", file: file, line: line)
        return result.state
    }

    // PTYNoteView is not exposed to Swift, so the note view is made through
    // the Objective-C runtime. +new returns an owned reference.
    private func addNote(hidden: Bool) {
        guard let cls = NSClassFromString("PTYNoteView"),
              let unmanaged = (cls as AnyObject).perform(NSSelectorFromString("new")),
              let note = unmanaged.takeRetainedValue() as? NSView else {
            XCTFail("Could not make a PTYNoteView")
            return
        }
        note.isHidden = hidden
        textView.addSubview(note)
    }

    func testNoAnnotationsIsDisabledAndUnchecked() {
        let result = validate()
        XCTAssertFalse(result.enabled)
        XCTAssertEqual(result.state, .off)
    }

    func testVisibleAnnotationIsEnabled() {
        addNote(hidden: false)
        XCTAssertTrue(validate().enabled)
    }

    func testOnlyHiddenAnnotationIsEnabled() {
        addNote(hidden: true)
        XCTAssertTrue(validate().enabled)
    }

    func testVisibleAnnotationIsChecked() {
        addNote(hidden: false)
        XCTAssertEqual(validatedState(), .on)
    }

    func testOnlyHiddenAnnotationIsUnchecked() {
        addNote(hidden: true)
        XCTAssertEqual(validatedState(), .off)
    }

    func testOneVisibleAmongHiddenIsChecked() {
        addNote(hidden: true)
        addNote(hidden: false)
        XCTAssertEqual(validatedState(), .on)
    }
}
