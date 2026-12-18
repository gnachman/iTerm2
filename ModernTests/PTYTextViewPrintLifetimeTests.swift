//
//  PTYTextViewPrintLifetimeTests.swift
//  ModernTests
//
//  Printing attributed content from a terminal adds a controller for the
//  “Black and white” checkbox to the print panel. The controller keeps a block
//  that refers to the controller, the printed text and the view being printed,
//  so the block must be cleared when printing ends or all of them stay alive.
//  This test prepares the print operation as a real print does but does not
//  run it, so no print panel is shown. It does not check the view made for
//  printing, because AppKit keeps a new NSTextView alive for some time after
//  its last release, even one that was never printed.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYTextViewPrintLifetimeTests: XCTestCase {
    func testPrintingAttributedContentFreesTheAccessoryControllerAndTheText() {
        weak var weakAccessory: NSViewController?
        weak var weakText: NSAttributedString?
        var sawAccessory = false

        autoreleasepool {
            let textView = PTYTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))!
            let text = NSAttributedString(string: "Text printed by PTYTextViewPrintLifetimeTests",
                                          attributes: [.foregroundColor: NSColor.red])
            weakText = text
            textView.printContent(text) { operation in
                let accessory = operation?.printPanel.accessoryControllers.first
                sawAccessory = accessory != nil
                weakAccessory = accessory
            }
        }

        // The operation must have had the checkbox's controller, or the
        // assertions below would prove nothing.
        XCTAssertTrue(sawAccessory)
        XCTAssertNil(weakAccessory, "The print panel's accessory controller outlived the print")
        XCTAssertNil(weakText, "The printed text outlived the print")
    }
}
