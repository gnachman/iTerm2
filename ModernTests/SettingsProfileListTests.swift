//
//  SettingsProfileListTests.swift
//  ModernTests
//
//  The new Settings window's profile list and the buttons above it.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsProfileListTests: XCTestCase {
    /// Opened by search or by press(.actions), the actions menu appears under the actions segment,
    /// not under +.
    func testActionsMenuOpensUnderTheActionsSegment() {
        let list = SettingsProfileListViewController(model: SettingsTestPanel.makeProfileModel())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: SettingsProfileListViewController.width, height: 400),
                              styleMask: [.titled],
                              backing: .buffered,
                              defer: true)
        window.contentView = list.view
        window.contentView?.layoutSubtreeIfNeeded()
        let buttons = list.buttons
        let width = buttons.bounds.width
        XCTAssertGreaterThan(width, 0)
        let x = list.actionsMenuLocation.x
        // Three segments: the actions segment is the last third, give or take borders.
        XCTAssertGreaterThan(x, width * 0.5, "x=\(x) in a control \(width) wide")
        XCTAssertLessThan(x, width - 10, "x=\(x) in a control \(width) wide")
    }
}
