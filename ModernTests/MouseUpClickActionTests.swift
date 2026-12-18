//
//  MouseUpClickActionTests.swift
//  ModernTests
//
//  A plain click's actions, such as selecting the command under the mouse, run inside the text
//  view's -mouseHandler:clickPoint:allowOverflow:firstMouse: for a single-click mouse-up. Asking
//  it for a coordinate a second time during the same mouse-up repeats them; for example, it
//  selects the command and then deselects it.
//

import XCTest
@testable import iTerm2SharedARC

// Counts the mouse-ups for which the text view was asked for the click point, which is when it
// performs a click's actions. It returns a fixed cell instead of performing them. The mouse is over
// the right third of the last cell of the first row, so with right margin overflow allowed the
// click point is the row's right edge.
private class ClickPointCountingTextView: PTYTextView {
    var singleClickMouseUps = 0
    var findCursor: VT100GridCoord?
    var boundariesConverted = [VT100GridCoord]()
    static let lastCell = VT100GridCoord(x: 19, y: 0)
    static let rightEdge = VT100GridCoord(x: 20, y: 0)

    @objc(mouseHandler:clickPoint:allowOverflow:firstMouse:)
    func countingClickPoint(_ handler: AnyObject?,
                            clickPoint event: NSEvent?,
                            allowOverflow: Bool,
                            firstMouse: Bool) -> VT100GridCoord {
        if event?.type == .leftMouseUp && event?.clickCount == 1 {
            singleClickMouseUps += 1
        }
        return allowOverflow ? Self.rightEdge : Self.lastCell
    }

    @objc(mouseHandler:clickPointWithRightMarginOverflowForEvent:)
    func overflowClickPoint(_ handler: AnyObject?, event: NSEvent?) -> VT100GridCoord {
        return Self.rightEdge
    }

    @objc(mouseHandlerSetFindOnPageCursorCoord:)
    func recordFindCursor(_ coord: VT100GridCoord) {
        findCursor = coord
    }

    @objc(mouseHandler:getFindOnPageCursor:)
    func getFindCursor(_ handler: AnyObject?, coord: UnsafeMutablePointer<VT100GridCoord>) -> Bool {
        guard let findCursor else {
            return false
        }
        coord.pointee = findCursor
        return true
    }

    @objc(mouseHandlerResetFindOnPageCursor:)
    func resetFindCursor(_ handler: AnyObject?) {
        findCursor = nil
    }

    @objc(mouseHandler:logicalBoundaryForVisualBoundary:)
    func recordBoundary(_ handler: AnyObject?, visualBoundary: VT100GridCoord) -> VT100GridCoord {
        boundariesConverted.append(visualBoundary)
        return visualBoundary
    }
}

final class MouseUpClickActionTests: XCTestCase {
    private let session = FakeSession()

    private func makeTextView() -> ClickPointCountingTextView? {
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, m, _ in
            m.terminalEnabled = true
            m.terminal!.termType = "xterm"
            screen.destructivelySetScreenWidth(20, height: 3, mutableState: m)
            m.appendString(atCursor: "hello")
        })
        let textView = ClickPointCountingTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        textView?.dataSource = screen
        return textView
    }

    // Sends a single-click mouse-up, as if the mouse went down in the view first.
    private func click(_ textView: PTYTextView, modifiers: NSEvent.ModifierFlags = []) {
        guard let handler = textView.value(forKey: "mouseHandler") as? NSObject else {
            return XCTFail("probe: the text view has a mouse handler")
        }
        handler.setValue(true, forKey: "mouseDown")
        let event = NSEvent.mouseEvent(with: .leftMouseUp,
                                       location: NSPoint(x: 50, y: 50),
                                       modifierFlags: modifiers,
                                       timestamp: 0,
                                       windowNumber: 0,
                                       context: nil,
                                       eventNumber: 0,
                                       clickCount: 1,
                                       pressure: 0)!
        handler.perform(NSSelectorFromString("mouseUp:"), with: event)
    }

    func testPlainClickPerformsClickActionsOnce() {
        guard let textView = makeTextView() else {
            return XCTFail("no text view")
        }
        click(textView)
        XCTAssertEqual(textView.singleClickMouseUps, 1, "a plain click performs its actions once")
    }

    // Find Next searches from the find cursor, so a click at the right edge of a row sets it to the
    // row's last cell; the edge would make Find Next skip a match at the start of the next row. A
    // shift-click then selects from the edge, which on a right-justified line is its start.
    func testClickAtRightEdgeSetsFindCursorToTheCellButShiftClickSelectsFromTheEdge() {
        guard let textView = makeTextView() else {
            return XCTFail("no text view")
        }
        click(textView)
        XCTAssertEqual(textView.findCursor, ClickPointCountingTextView.lastCell,
                       "the find cursor is the cell clicked")

        click(textView, modifiers: .shift)
        XCTAssertEqual(textView.boundariesConverted.first, ClickPointCountingTextView.rightEdge,
                       "the shift-click's range starts at the first click's edge")
    }
}
