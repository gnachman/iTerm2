//
//  iTermTmuxLayoutBuilderTests.swift
//  ModernTests
//
//  Characterization tests for iTermTmuxLayoutBuilder and its node classes,
//  which turn a tree of pane sizes into the layout string and client size
//  sent to tmux. TmuxLayoutBuilderLayoutStringTests checks a few complete
//  layout strings and iTermTmuxLayoutBuilderTest.m the pane-border-status
//  adjustment against what tmux reports; these tests add the runtime
//  interface, the checksum, offsets inside nested splits, empty splits, a
//  node added more than once, and the edges each pane inherits when the
//  border status grows them.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermTmuxLayoutBuilderTests: XCTestCase {
    private func leaf(_ width: Int32, _ height: Int32, pane: Int32) -> iTermTmuxLayoutBuilderLeafNode {
        return iTermTmuxLayoutBuilderLeafNode(sessionOf: VT100GridSize(width: width, height: height),
                                              windowPane: pane)
    }

    private func split(vertical: Bool, _ children: [iTermTmuxLayoutBuilderNode]) -> iTermTmuxLayoutBuilderInteriorNode {
        let node = iTermTmuxLayoutBuilderInteriorNode(verticalDividers: vertical)
        for child in children {
            node.add(child)
        }
        return node
    }

    // tmux's layout checksum (layout_checksum in tmux's layout-custom.c):
    // rotate the 16-bit sum right by one, then add the next byte as a signed
    // char.
    private func checksum(_ body: String) -> String {
        var sum: UInt16 = 0
        for byte in body.utf8 {
            sum = (sum >> 1) &+ ((sum & 1) << 15)
            sum = sum &+ UInt16(truncatingIfNeeded: Int8(bitPattern: byte))
        }
        return String(format: "%04hx", sum)
    }

    // Splits a layout string into its checksum and the body it covers.
    private func parts(_ layout: String) throws -> (checksum: String, body: String) {
        let comma = try XCTUnwrap(layout.firstIndex(of: ","))
        return (String(layout[..<comma]), String(layout[layout.index(after: comma)...]))
    }

    private func body(_ builder: iTermTmuxLayoutBuilder) throws -> String {
        return try parts(builder.layoutString).body
    }

    // MARK: - Runtime interface

    func testClassesAndSelectors() throws {
        let node: AnyClass = try XCTUnwrap(NSClassFromString("iTermTmuxLayoutBuilderNode"))
        let leaf: AnyClass = try XCTUnwrap(NSClassFromString("iTermTmuxLayoutBuilderLeafNode"))
        let interior: AnyClass = try XCTUnwrap(NSClassFromString("iTermTmuxLayoutBuilderInteriorNode"))
        let builder: AnyClass = try XCTUnwrap(NSClassFromString("iTermTmuxLayoutBuilder"))
        XCTAssertTrue(class_getSuperclass(node) == NSObject.self)
        XCTAssertTrue(class_getSuperclass(leaf) == node)
        XCTAssertTrue(class_getSuperclass(interior) == node)
        XCTAssertTrue(class_getSuperclass(builder) == NSObject.self)

        for name in ["update", "info", "size", "setSize:", "offset", "setOffset:",
                     "adjustForPaneBorderStatus:onTopEdge:onBottomEdge:"] {
            XCTAssertTrue(node.instancesRespond(to: NSSelectorFromString(name)), name)
        }
        XCTAssertTrue(leaf.instancesRespond(to: NSSelectorFromString("initWithSessionOfSize:windowPane:")))
        for name in ["initWithVerticalDividers:", "addNode:", "childrenInfo", "siblings",
                     "updateChildren", "updateOffsets", "updateSize"] {
            XCTAssertTrue(interior.instancesRespond(to: NSSelectorFromString(name)), name)
        }
        for name in ["initWithRootNode:", "layoutString", "clientSize", "adjustForPaneBorderStatus:",
                     "info", "checksumForLayout:"] {
            XCTAssertTrue(builder.instancesRespond(to: NSSelectorFromString(name)), name)
        }
        XCTAssertFalse(builder.instancesRespond(to: NSSelectorFromString("setLayoutString:")))
        XCTAssertFalse(builder.instancesRespond(to: NSSelectorFromString("setClientSize:")))
    }

    // MARK: - Initializers

    // -init gives a leaf of size zero for pane zero.
    func testInitMakesAnEmptyLeaf() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermTmuxLayoutBuilderLeafNode"))
        let type = try XCTUnwrap(cls as? NSObject.Type)
        let node = try XCTUnwrap(type.init() as? iTermTmuxLayoutBuilderNode)
        XCTAssertEqual(try body(iTermTmuxLayoutBuilder(rootNode: node)), "0x0,0,0,0")
    }

    // -init gives a builder with no root, whose client size is zero.
    func testInitMakesABuilderWithNoRoot() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermTmuxLayoutBuilder"))
        let type = try XCTUnwrap(cls as? NSObject.Type)
        let builder = try XCTUnwrap(type.init() as? iTermTmuxLayoutBuilder)
        builder.adjust(for: .top)
        XCTAssertEqual(builder.clientSize.width, 0)
        XCTAssertEqual(builder.clientSize.height, 0)
    }

    // MARK: - Layout strings and sizes

    func testALeafReportsItsSizeOffsetAndPane() throws {
        let builder = iTermTmuxLayoutBuilder(rootNode: leaf(80, 24, pane: 7))
        let (sum, layoutBody) = try parts(builder.layoutString)
        XCTAssertEqual(layoutBody, "80x24,0,0,7")
        XCTAssertEqual(sum, checksum(layoutBody))
        XCTAssertEqual(builder.clientSize.width, 80)
        XCTAssertEqual(builder.clientSize.height, 24)
    }

    // Complete layout strings, checksum included, as tmux computes them.
    func testCompleteLayoutStringsWithTheirChecksums() {
        XCTAssertEqual(iTermTmuxLayoutBuilder(rootNode: leaf(80, 25, pane: 0)).layoutString,
                       "b65d,80x25,0,0,0")
        let root = split(vertical: false, [leaf(80, 12, pane: 0), leaf(80, 12, pane: 1)])
        XCTAssertEqual(iTermTmuxLayoutBuilder(rootNode: root).layoutString,
                       "c299,80x25,0,0[80x12,0,0,0,80x12,0,13,1]")
    }

    func testTheChecksumIsTmuxsForANestedLayout() throws {
        let root = split(vertical: true, [leaf(40, 24, pane: 3),
                                          split(vertical: false, [leaf(39, 11, pane: 4),
                                                                  leaf(39, 12, pane: 5)])])
        let (sum, layoutBody) = try parts(iTermTmuxLayoutBuilder(rootNode: root).layoutString)
        XCTAssertEqual(sum, checksum(layoutBody))
        XCTAssertEqual(sum.count, 4)
    }

    func testStackedPanesAddTheirHeightsAndOneRowPerDivider() throws {
        let builder = iTermTmuxLayoutBuilder(rootNode: split(vertical: false, [leaf(80, 11, pane: 0),
                                                                               leaf(70, 12, pane: 1)]))
        XCTAssertEqual(try body(builder), "80x24,0,0[80x11,0,0,0,70x12,0,12,1]")
        XCTAssertEqual(builder.clientSize.width, 80)
        XCTAssertEqual(builder.clientSize.height, 24)
    }

    func testSideBySidePanesAddTheirWidthsAndTakeTheTallestHeight() throws {
        let builder = iTermTmuxLayoutBuilder(rootNode: split(vertical: true, [leaf(40, 20, pane: 0),
                                                                              leaf(39, 23, pane: 1),
                                                                              leaf(10, 5, pane: 2)]))
        XCTAssertEqual(try body(builder), "91x23,0,0{40x20,0,0,0,39x23,41,0,1,10x5,81,0,2}")
        XCTAssertEqual(builder.clientSize.width, 91)
        XCTAssertEqual(builder.clientSize.height, 23)
    }

    func testANestedSplitPlacesItsChildrenAtItsOwnOffset() throws {
        let root = split(vertical: true, [leaf(40, 24, pane: 0),
                                          split(vertical: false, [leaf(39, 11, pane: 1),
                                                                  leaf(39, 12, pane: 2)])])
        XCTAssertEqual(try body(iTermTmuxLayoutBuilder(rootNode: root)),
                       "80x24,0,0{40x24,0,0,0,39x24,41,0[39x11,41,0,1,39x12,41,12,2]}")
    }

    func testThreeLevelsOfNestingAccumulateOffsets() throws {
        let inner = split(vertical: true, [leaf(10, 5, pane: 2), leaf(9, 5, pane: 3)])
        let middle = split(vertical: false, [leaf(20, 4, pane: 1), inner])
        let root = split(vertical: true, [leaf(30, 10, pane: 0), middle])
        XCTAssertEqual(try body(iTermTmuxLayoutBuilder(rootNode: root)),
                       "51x10,0,0{30x10,0,0,0,20x10,31,0[20x4,31,0,1,20x5,31,5{10x5,31,5,2,9x5,42,5,3}]}")
    }

    func testAnEmptySplitHasNoSizeAndNoChildren() throws {
        let stacked = iTermTmuxLayoutBuilder(rootNode: split(vertical: false, []))
        XCTAssertEqual(try body(stacked), "0x0,0,0[]")
        XCTAssertEqual(stacked.clientSize.width, 0)
        XCTAssertEqual(stacked.clientSize.height, 0)
        XCTAssertEqual(try body(iTermTmuxLayoutBuilder(rootNode: split(vertical: true, []))), "0x0,0,0{}")
    }

    // The divider is counted for every child that is not the same object as
    // the first child, so a node added again after the first adds no divider.
    // The node has one offset, the last one it was given.
    func testANodeAddedAgainCountsNoDividerWhenItIsTheFirstChild() throws {
        let first = leaf(80, 10, pane: 0)
        let builder = iTermTmuxLayoutBuilder(rootNode: split(vertical: false, [first,
                                                                               leaf(80, 6, pane: 1),
                                                                               first]))
        XCTAssertEqual(builder.clientSize.height, 27)
        XCTAssertEqual(try body(builder), "80x27,0,0[80x10,0,18,0,80x6,0,11,1,80x10,0,18,0]")
    }

    func testClientSizeIsComputedWithoutAskingForTheLayoutString() {
        let builder = iTermTmuxLayoutBuilder(rootNode: split(vertical: false, [leaf(50, 3, pane: 0),
                                                                               leaf(60, 4, pane: 1)]))
        XCTAssertEqual(builder.clientSize.width, 60)
        XCTAssertEqual(builder.clientSize.height, 8)
    }

    func testAskingTwiceGivesTheSameLayout() throws {
        let builder = iTermTmuxLayoutBuilder(rootNode: split(vertical: false, [leaf(80, 11, pane: 0),
                                                                               leaf(80, 12, pane: 1)]))
        let once = builder.layoutString
        _ = builder.clientSize
        XCTAssertEqual(builder.layoutString, once)
    }

    // MARK: - Pane border status

    private func borderTree() -> iTermTmuxLayoutBuilderNode {
        // Side by side: a stack of two panes on the left, one pane on the right.
        return split(vertical: true, [split(vertical: false, [leaf(40, 11, pane: 0),
                                                              leaf(40, 11, pane: 1)]),
                                      leaf(39, 23, pane: 2)])
    }

    func testTopStatusGrowsOnlyThePanesOnTheTopEdge() throws {
        let builder = iTermTmuxLayoutBuilder(rootNode: borderTree())
        builder.adjust(for: .top)
        XCTAssertEqual(try body(builder), "80x24,0,0{40x24,0,0[40x12,0,0,0,40x11,0,13,1],39x24,41,0,2}")
    }

    func testBottomStatusGrowsOnlyThePanesOnTheBottomEdge() throws {
        let builder = iTermTmuxLayoutBuilder(rootNode: borderTree())
        builder.adjust(for: .bottom)
        XCTAssertEqual(try body(builder), "80x24,0,0{40x24,0,0[40x11,0,0,0,40x12,0,12,1],39x24,41,0,2}")
    }

    func testOffStatusChangesNothing() throws {
        let builder = iTermTmuxLayoutBuilder(rootNode: borderTree())
        builder.adjust(for: .off)
        XCTAssertEqual(try body(builder), "80x23,0,0{40x23,0,0[40x11,0,0,0,40x11,0,12,1],39x23,41,0,2}")
    }

    func testAMiddlePaneOfAStackIsNotOnEitherEdge() throws {
        for status in [iTermTmuxPaneBorderStatus.top, .bottom] {
            let builder = iTermTmuxLayoutBuilder(rootNode: split(vertical: false, [leaf(80, 5, pane: 0),
                                                                                   leaf(80, 5, pane: 1),
                                                                                   leaf(80, 5, pane: 2)]))
            builder.adjust(for: status)
            let expected = status == .top ? "80x18,0,0[80x6,0,0,0,80x5,0,7,1,80x5,0,13,2]"
                                          : "80x18,0,0[80x5,0,0,0,80x5,0,6,1,80x6,0,12,2]"
            XCTAssertEqual(try body(builder), expected)
        }
    }

    func testEachAdjustmentGrowsTheEdgePanesAgain() {
        let builder = iTermTmuxLayoutBuilder(rootNode: leaf(80, 24, pane: 0))
        builder.adjust(for: .top)
        builder.adjust(for: .bottom)
        XCTAssertEqual(builder.clientSize.height, 26)
    }

    // A status the enum does not name grows nothing.
    func testAnUnknownStatusGrowsNothing() throws {
        let status = try XCTUnwrap(iTermTmuxPaneBorderStatus(rawValue: 7))
        let builder = iTermTmuxLayoutBuilder(rootNode: borderTree())
        builder.adjust(for: status)
        XCTAssertEqual(builder.clientSize.height, 23)
    }
}
