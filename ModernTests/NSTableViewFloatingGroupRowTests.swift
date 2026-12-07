//
//  NSTableViewFloatingGroupRowTests.swift
//  ModernTests
//
//  NSTableView.scrollRowToVisibleBelowFloatingGroupRow(_:) leaves a revealed row clear of its
//  group's floating header.
//

import XCTest
@testable import iTerm2SharedARC

private final class GroupedRows: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    /// Every tenth row is a group header.
    func numberOfRows(in tableView: NSTableView) -> Int {
        100
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        row % 10 == 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        NSTextField(labelWithString: "\(row)")
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        20
    }
}

final class NSTableViewFloatingGroupRowTests: XCTestCase {
    private var rows: GroupedRows!
    private var window: NSWindow!
    private var table: NSTableView!

    override func setUp() {
        super.setUp()
        rows = GroupedRows()
        table = NSTableView()
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c")))
        table.headerView = nil
        table.dataSource = rows
        table.delegate = rows
        table.floatsGroupRows = true
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        scrollView.documentView = table
        window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 200, height: 200),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scrollView
        table.reloadData()
        table.sizeToFit()
        window.layoutIfNeeded()
    }

    override func tearDown() {
        window.close()
        super.tearDown()
    }

    private func revealUpward(_ row: Int) {
        // From the bottom, so the row is revealed at the top of the view.
        table.scrollRowToVisible(table.numberOfRows - 1)
        table.scrollRowToVisibleBelowFloatingGroupRow(row)
    }

    func testRowInTheMiddleOfAGroupClearsTheHeader() {
        revealUpward(55)
        XCTAssertGreaterThanOrEqual(table.rect(ofRow: 55).minY, table.visibleRect.minY + 20)
    }

    func testFirstRowOfAGroupShowsItsHeaderAboveIt() {
        revealUpward(51)
        XCTAssertEqual(table.visibleRect.minY, table.rect(ofRow: 50).minY)
    }

    func testAlreadyVisibleRowDoesNotScroll() {
        table.scrollRowToVisible(0)
        let before = table.visibleRect
        table.scrollRowToVisibleBelowFloatingGroupRow(3)
        XCTAssertEqual(table.visibleRect, before)
    }
}
