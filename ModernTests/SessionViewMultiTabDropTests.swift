//
//  SessionViewMultiTabDropTests.swift
//  ModernTests
//
//  A session pane can take one dragged tab, which it splits into itself. A
//  whole tab group or several selected tabs dragged together would split off
//  only one of them, so it refuses those, going by the marker on the drag's
//  pasteboard.
//

import XCTest
@testable import iTerm2SharedARC

final class SessionViewMultiTabDropTests: XCTestCase {
    private func dragInfo(types: [String]) -> NSDraggingInfo {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("SessionViewMultiTabDropTests"))
        pasteboard.clearContents()
        pasteboard.declareTypes(types.map { NSPasteboard.PasteboardType($0) }, owner: nil)
        for type in types {
            pasteboard.setString("0", forType: NSPasteboard.PasteboardType(type))
        }
        return PaneDragInfoStub(pasteboard: pasteboard)
    }

    private func sessionView() -> SessionView {
        return SessionView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    }

    func testASingleTabMayBeDropped() {
        XCTAssertTrue(sessionView().prepareForDragOperation(dragInfo(types: ["com.iterm2.psm.controlitem"])))
    }

    func testSelectedTabsAreRefused() {
        let info = dragInfo(types: ["com.iterm2.psm.controlitem", PSMTabDragIsSelectionPasteboardType])
        let view = sessionView()
        XCTAssertEqual(view.draggingEntered(info), [])
        XCTAssertEqual(view.draggingUpdated(info), [])
        XCTAssertFalse(view.prepareForDragOperation(info))
        XCTAssertFalse(view.performDragOperation(info))
    }

    func testAWholeGroupIsRefused() {
        let info = dragInfo(types: ["com.iterm2.psm.controlitem", PSMTabDragIsGroupPasteboardType])
        let view = sessionView()
        XCTAssertEqual(view.draggingEntered(info), [])
        XCTAssertFalse(view.prepareForDragOperation(info))
        XCTAssertFalse(view.performDragOperation(info))
    }
}

// Only the pasteboard matters to how a session pane screens a tab drag.
private final class PaneDragInfoStub: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard

    init(pasteboard: NSPasteboard) {
        draggingPasteboard = pasteboard
    }

    var draggingLocation: NSPoint { .zero }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .move }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 0 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [],
                                for view: NSView?,
                                classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}
