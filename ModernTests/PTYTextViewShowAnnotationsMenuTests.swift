//
//  PTYTextViewShowAnnotationsMenuTests.swift
//  ModernTests
//
//  View > Show Annotations is a toggle whose check mark should say whether
//  the session's annotations are currently on screen. PTYTextView validates
//  the item from the note views among its subviews; a hidden note view must
//  leave the item unchecked.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYTextViewShowAnnotationsMenuTests: XCTestCase {
    private var textView: PTYTextView!

    override func setUp() {
        super.setUp()
        textView = PTYTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    }

    private func validatedState() -> NSControl.StateValue {
        let item = NSMenuItem(title: "Show Annotations",
                              action: NSSelectorFromString("showHideNotes:"),
                              keyEquivalent: "")
        XCTAssertTrue(textView.validateMenuItem(item))
        return item.state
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

    func testNoAnnotationsIsUnchecked() {
        XCTAssertEqual(validatedState(), .off)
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
