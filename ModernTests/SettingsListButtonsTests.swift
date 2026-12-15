//
//  SettingsListButtonsTests.swift
//  ModernTests
//
//  The segmented + and − that stand in for a classic editor's square buttons in the new
//  Settings window.
//

import XCTest
@testable import iTerm2SharedARC

private final class Clicks: NSObject {
    var adds = 0
    var removes = 0
    var loads = 0

    @objc func add(_ sender: Any?) {
        adds += 1
    }

    @objc func remove(_ sender: Any?) {
        removes += 1
    }

    @objc func load(_ sender: Any?) {
        loads += 1
    }
}

final class SettingsListButtonsTests: XCTestCase {
    private let clicks = Clicks()
    private var container: NSView!
    private var add: NSButton!
    private var remove: NSButton!
    private var load: NSButton!

    override func setUp() {
        super.setUp()
        container = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        func square(_ frame: NSRect, image: NSImage.Name?, title: String, action: Selector) -> NSButton {
            let button = NSButton(frame: frame)
            button.bezelStyle = .smallSquare
            button.title = title
            if let image {
                button.image = NSImage(named: image)
            }
            button.target = clicks
            button.action = action
            container.addSubview(button)
            return button
        }
        add = square(NSRect(x: 20, y: 20, width: 23, height: 22), image: NSImage.addTemplateName, title: "", action: #selector(Clicks.add(_:)))
        remove = square(NSRect(x: 43, y: 20, width: 23, height: 22), image: NSImage.removeTemplateName, title: "", action: #selector(Clicks.remove(_:)))
        load = square(NSRect(x: 66, y: 20, width: 300, height: 22), image: nil, title: "Load Defaults", action: #selector(Clicks.load(_:)))
        load.autoresizingMask = [.width]
    }

    private func standIn() throws -> SettingsListButtons {
        let replaced = SettingsListButtons.replaceSquareButtons(in: container)
        XCTAssertEqual(replaced.count, 1)
        return try XCTUnwrap(replaced.first)
    }

    private func click(_ segment: SettingsListButtons.Segment, on control: SettingsListButtons) {
        control.perform(segment)
    }

    func testReplacesThePairAndClicksThroughToIt() throws {
        let control = try standIn()
        XCTAssertTrue(add.isHidden)
        XCTAssertTrue(remove.isHidden)
        XCTAssertTrue(control.superview === container)
        XCTAssertEqual(control.frame.minX, 20)
        click(.add, on: control)
        click(.remove, on: control)
        click(.remove, on: control)
        XCTAssertEqual(clicks.adds, 1)
        XCTAssertEqual(clicks.removes, 2)
    }

    func testFollowsTheButtonsEnabledState() throws {
        remove.isEnabled = false
        let control = try standIn()
        XCTAssertTrue(control.isEnabled(.add))
        XCTAssertFalse(control.isEnabled(.remove))
        remove.isEnabled = true
        add.isEnabled = false
        XCTAssertTrue(control.isEnabled(.remove))
        XCTAssertFalse(control.isEnabled(.add))
    }

    func testTitledButtonAfterThePairFitsItsTitle() throws {
        let control = try standIn()
        XCTAssertEqual(load.bezelStyle, .push)
        XCTAssertLessThan(load.frame.width, 200)
        XCTAssertFalse(load.autoresizingMask.contains(.width))
        XCTAssertEqual(load.frame.minX, control.frame.maxX + 8)
        XCTAssertEqual(load.frame.midY, control.frame.midY, accuracy: 1)
    }

    func testSquareButtonElsewhereBecomesAPushButtonInPlace() {
        let other = NSButton(frame: NSRect(x: 300, y: 200, width: 80, height: 22))
        other.bezelStyle = .smallSquare
        other.title = "Elsewhere"
        container.addSubview(other)
        _ = SettingsListButtons.replaceSquareButtons(in: container)
        XCTAssertEqual(other.bezelStyle, .push)
        XCTAssertEqual(other.frame.minX, 300)
        XCTAssertEqual(other.frame.midY, 211, accuracy: 1)
    }

    func testTouchingSquareButtonsStayApart() {
        // As in Arrangements: a lone “-” touching Set Default, with no + to pair with.
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 100))
        let minus = NSButton(frame: NSRect(x: 17, y: 11, width: 23, height: 23))
        minus.bezelStyle = .smallSquare
        minus.title = "-"
        let setDefault = NSButton(frame: NSRect(x: 39, y: 11, width: 218, height: 23))
        setDefault.bezelStyle = .smallSquare
        setDefault.title = "Set Default"
        container.addSubview(minus)
        container.addSubview(setDefault)
        XCTAssertEqual(SettingsListButtons.replaceSquareButtons(in: container).count, 0)
        XCTAssertEqual(minus.bezelStyle, .push)
        XCTAssertEqual(setDefault.bezelStyle, .push)
        XCTAssertEqual(minus.frame.minX, 17)
        XCTAssertGreaterThanOrEqual(setDefault.frame.minX, minus.frame.maxX + 8)
        XCTAssertLessThan(setDefault.frame.width, 200, "As wide as its title")
    }

    func testTouchingButtonsHeldToTheRightStayThere() {
        // As in Actions: import and export icons at the right edge.
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 100))
        var buttons = [NSButton]()
        for x in [796.0, 816.0] {
            let button = NSButton(frame: NSRect(x: x, y: 17, width: 20, height: 28))
            button.bezelStyle = .smallSquare
            button.title = ""
            button.image = NSImage(systemSymbolName: SFSymbol.plus.rawValue, accessibilityDescription: nil)
            button.autoresizingMask = [.minXMargin]
            container.addSubview(button)
            buttons.append(button)
        }
        _ = SettingsListButtons.replaceSquareButtons(in: container)
        XCTAssertEqual(buttons[1].frame.maxX, 836, accuracy: 0.5)
        XCTAssertLessThanOrEqual(buttons[0].frame.maxX + 8, buttons[1].frame.minX + 0.5)
    }

    func testImageButtonBesideThePairMovesOver() throws {
        // As in Actions: an icon button touching −. The titled one after it moves too.
        load.frame.origin.x = 87
        let edit = NSButton(frame: NSRect(x: 66, y: 20, width: 21, height: 22))
        edit.bezelStyle = .smallSquare
        edit.image = NSImage(systemSymbolName: SFSymbol.plus.rawValue, accessibilityDescription: nil)
        edit.title = ""
        container.addSubview(edit)
        let control = try standIn()
        XCTAssertEqual(edit.frame.minX, control.frame.maxX + 8)
        XCTAssertGreaterThanOrEqual(load.frame.minX, edit.frame.maxX + 8)
    }

    func testViewHeldToTheRightStaysUnlessItWouldOverlap() throws {
        // Far from the pair, as Actions' import and export buttons are.
        load.removeFromSuperview()
        let presets = NSPopUpButton(frame: NSRect(x: 420, y: 20, width: 70, height: 22))
        presets.autoresizingMask = [.minXMargin]
        container.addSubview(presets)
        _ = try standIn()
        XCTAssertEqual(presets.frame.minX, 420)
    }

    func testPairMustBeSideBySide() {
        remove.frame.origin.x = 200
        XCTAssertEqual(SettingsListButtons.replaceSquareButtons(in: container).count, 0)
        XCTAssertFalse(add.isHidden)
    }

    func testKeepsTheButtonsToolTips() throws {
        add.toolTip = "Add Rule"
        let control = try standIn()
        XCTAssertEqual(control.toolTip(forSegment: SettingsListButtons.Segment.add.rawValue), "Add Rule")
    }

    func testSquareSegmentedControlLosesTheSquareStyle() {
        let segmented = NSSegmentedControl(frame: NSRect(x: 10, y: 100, width: 50, height: 22))
        segmented.segmentStyle = .smallSquare
        container.addSubview(segmented)
        _ = SettingsListButtons.replaceSquareButtons(in: container)
        XCTAssertNotEqual(segmented.segmentStyle, .smallSquare)
    }

    func testNestedPairsAreFound() throws {
        let outer = NSView(frame: container.frame)
        outer.addSubview(container)
        XCTAssertEqual(SettingsListButtons.replaceSquareButtons(in: outer).count, 1)
    }
}
