//
//  iTermStatusBarBaseLayoutAlgorithmTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarBaseLayoutAlgorithm, the base of
//  the status bar's two layouts. It leaves out empty components when asked,
//  removes the component of lowest priority until the minimum widths and
//  margins of the rest fit, gives each its minimum width, and then grows
//  them in rounds by whatever its subclass answers (the base class answers
//  zero).
//
//  Most tests use the base class itself. The growth rounds are tested
//  through the tightly packed layout, whose only method is the growth of one
//  round, and the calls from the base class to overridden methods through
//  the stable layout, which overrides most of them.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The methods that the algorithm calls and its subclasses override, sent by
// selector.
@objc private protocol BaseLayoutSelectors {
    @objc(totalGrowthAfterUpdatingDesiredWidthsForAvailableWidth:sumOfSpringConstants:views:)
    func growthBySelector(availableWidth: CGFloat,
                          sumOfSpringConstants: Double,
                          views: [iTermStatusBarContainerView]) -> Double

    @objc(sumOfSpringConstantsInViews:)
    func sumOfSpringConstantsBySelector(_ views: [iTermStatusBarContainerView]) -> Double

    @objc(viewToRemoveAdjacentToViewBeingRemoved:fromViews:)
    func adjacentViewBySelector(_ view: iTermStatusBarContainerView,
                                fromViews views: [iTermStatusBarContainerView]) -> iTermStatusBarContainerView?

    @objc(updateDesiredWidthsForViews:)
    func updateDesiredWidthsBySelector(_ views: [iTermStatusBarContainerView])
}

// What the tests choose about a component.
private struct BaseLayoutTestSizes {
    var spring: CGFloat = 1
    var minimum: CGFloat = 20
    var maximum: CGFloat = 1000
    var preferred: CGFloat = 100
    var priority: Double = 5
    var canStretch = true
    var hasMargins = false
    var isEmpty = false
    var hasIcon = false
    var knobs: [String: Any] = [:]
}

private final class BaseLayoutTestComponent: iTermStatusBarBaseComponent {
    var sizes = BaseLayoutTestSizes()
    private let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
    private let icon = NSImage(size: NSSize(width: 12, height: 12))

    override func statusBarComponentSpringConstant() -> CGFloat { sizes.spring }
    override func statusBarComponentMinimumWidth() -> CGFloat { sizes.minimum }
    override func statusBarComponentMaximumWidth() -> CGFloat { sizes.maximum }
    override func statusBarComponentPreferredWidth() -> CGFloat { sizes.preferred }
    override func statusBarComponentPriority() -> Double { sizes.priority }
    override func statusBarComponentCanStretch() -> Bool { sizes.canStretch }
    override func statusBarComponentHasMargins() -> Bool { sizes.hasMargins }
    override func statusBarComponentIsEmpty() -> Bool { sizes.isEmpty }
    override func statusBarComponentIcon() -> NSImage? { sizes.hasIcon ? icon : nil }
    override func statusBarComponentView() -> NSView { view }
}

final class iTermStatusBarBaseLayoutAlgorithmTests: XCTestCase {
    private let iconWidth = iTermStatusBarViewControllerIconWidth

    private func view(_ configure: (inout BaseLayoutTestSizes) -> Void = { _ in }) throws -> iTermStatusBarContainerView {
        var sizes = BaseLayoutTestSizes()
        configure(&sizes)
        let component = BaseLayoutTestComponent(configuration: [.knobValues: sizes.knobs], scope: nil)
        component.sizes = sizes
        return try XCTUnwrap(iTermStatusBarContainerView(component: component))
    }

    private func base(_ views: [iTermStatusBarContainerView],
                      width: CGFloat = 500,
                      mandatory: iTermStatusBarContainerView? = nil,
                      removeEmpty: Bool = false) -> iTermStatusBarBaseLayoutAlgorithm {
        return iTermStatusBarBaseLayoutAlgorithm(containerViews: views,
                                                 mandatoryView: mandatory,
                                                 statusBarWidth: width,
                                                 removeEmptyComponents: removeEmpty)
    }

    private func made(_ setting: iTermStatusBarLayoutAlgorithmSetting,
                      _ views: [iTermStatusBarContainerView],
                      width: CGFloat) throws -> iTermStatusBarBaseLayoutAlgorithm {
        let algorithm = iTermStatusBarLayoutAlgorithm.makeLayoutAlgorithm(containerViews: views,
                                                                          mandatoryView: nil,
                                                                          statusBarWidth: width,
                                                                          setting: setting,
                                                                          removeEmptyComponents: false)
        return try XCTUnwrap(algorithm as? iTermStatusBarBaseLayoutAlgorithm)
    }

    // Lays out views with the tightly packed algorithm and returns the width
    // it gives each.
    private func packedWidths(_ views: [iTermStatusBarContainerView], width: CGFloat) throws -> [CGFloat] {
        _ = try made(.tightlyPacked, views, width: width).visibleContainerViews()
        return views.map(\.desiredWidth)
    }

    private func assertSame(_ actual: [iTermStatusBarContainerView],
                            _ expected: [iTermStatusBarContainerView],
                            file: StaticString = #filePath,
                            line: UInt = #line) {
        let indexes = actual.map { view in expected.firstIndex { $0 === view } }
        XCTAssertEqual(indexes, Array(expected.indices), "places in the expected list", file: file, line: line)
    }

    // MARK: - The runtime interface

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermStatusBarBaseLayoutAlgorithm"))
        XCTAssertTrue(class_getSuperclass(cls) === iTermStatusBarLayoutAlgorithm.self)
        let expected = [
            "initWithContainerViews:mandatoryView:statusBarWidth:removeEmptyComponents:": "@44@0:8@16@24d32B40",
            "statusBarWidth": "d16@0:8",
            "unhiddenContainerViews": "@16@0:8",
            "fittingSubsetOfContainerViewsFrom:": "@24@0:8@16",
            "updateMargins:": "v24@0:8@16",
            "totalMarginWidthForViews:": "d24@0:8@16",
            "minimumWidthOfContainerViews:": "d24@0:8@16",
            "containerViewsSortedByPriority:": "@24@0:8@16",
            "makeWidthsAndOriginsIntegers:": "v24@0:8@16",
            "minimumWidthForComponent:": "d24@0:8@16",
            "maximumWidthForComponent:": "d24@0:8@16",
            "visibleContainerViews": "@16@0:8",
            "updateDesiredWidthsForViews:": "v24@0:8@16",
            "sumOfSpringConstantsInViews:": "d24@0:8@16",
            "totalGrowthAfterUpdatingDesiredWidthsForAvailableWidth:sumOfSpringConstants:views:": "d40@0:8d16d24@32",
            "viewToRemoveAdjacentToViewBeingRemoved:fromViews:": "@32@0:8@16@24",
        ]
        for (name, encoding) in expected {
            let method = try XCTUnwrap(class_getInstanceMethod(cls, NSSelectorFromString(name)), name)
            XCTAssertEqual(String(cString: try XCTUnwrap(method_getTypeEncoding(method))), encoding, name)
        }
    }

    // MARK: - The views

    func testEmptyComponentsAreHiddenOnlyWhenAsked() throws {
        let a = try view()
        let b = try view { $0.isEmpty = true }
        let c = try view()
        assertSame(base([a, b, c], removeEmpty: false).unhiddenContainerViews(), [a, b, c])
        assertSame(base([a, b, c], removeEmpty: true).unhiddenContainerViews(), [a, c])
    }

    // MARK: - Margins

    // A component with margins gets 6 points on its left, and on its right
    // 10 if it is the last with margins and 5 otherwise.
    func testUpdateMargins() throws {
        let a = try view { $0.hasMargins = true }
        let b = try view()
        let c = try view { $0.hasMargins = true }
        let d = try view()
        let views = [a, b, c, d]
        for view in views {
            view.leftMargin = 99
            view.rightMargin = 99
        }
        base(views).updateMargins(views)
        XCTAssertEqual(views.map(\.leftMargin), [6, 0, 6, 0])
        XCTAssertEqual(views.map(\.rightMargin), [5, 0, 10, 0])
    }

    // The sum reads the margins the views have and does not update them.
    func testTotalMarginWidth() throws {
        let a = try view { $0.hasMargins = true }
        let b = try view()
        a.leftMargin = 1
        a.rightMargin = 2
        b.leftMargin = 4
        b.rightMargin = 8.5
        XCTAssertEqual(base([a, b]).totalMarginWidth(for: [a, b]), 15.5)
        XCTAssertEqual(base([a, b]).totalMarginWidth(for: []), 0)
    }

    // MARK: - Widths of one component and of several

    // Each component counts its minimum width, its icon and its margins,
    // which are updated first: 6 + 20 + 5, 30 + 17, and 6 + 1.5 + 10.
    func testMinimumWidthOfContainerViews() throws {
        let a = try view { $0.hasMargins = true }
        let b = try view { $0.minimum = 30; $0.hasIcon = true }
        let c = try view { $0.minimum = 1.5; $0.hasMargins = true }
        let algorithm = base([a, b, c])
        XCTAssertEqual(algorithm.minimumWidth(of: [a, b, c]), 31 + 30 + iconWidth + 17.5)
        XCTAssertEqual(a.rightMargin, 5)
        // Alone, its right margin is a whole one.
        XCTAssertEqual(algorithm.minimumWidth(of: [a]), 36)
        XCTAssertEqual(a.rightMargin, 10)
        XCTAssertEqual(algorithm.minimumWidth(of: []), 0)
    }

    private func minimumWidth(knob: Any?, minimum: CGFloat) throws -> CGFloat {
        let view = try view {
            $0.minimum = minimum
            $0.knobs = knob.map { [iTermStatusBarMinimumWidthKey: $0] } ?? [:]
        }
        return base([view]).minimumWidth(for: view.component)
    }

    // The larger of the component's own minimum and the user's setting.
    func testMinimumWidthForComponent() throws {
        XCTAssertEqual(try minimumWidth(knob: nil, minimum: 20), 20)
        XCTAssertEqual(try minimumWidth(knob: 30.5, minimum: 20), 30.5)
        XCTAssertEqual(try minimumWidth(knob: 10, minimum: 20), 20)
        XCTAssertEqual(try minimumWidth(knob: Double.infinity, minimum: 20), .infinity)
    }

    private func maximumWidth(knobs: [String: Any], minimum: CGFloat, maximum: CGFloat) throws -> CGFloat {
        let view = try view {
            $0.minimum = minimum
            $0.maximum = maximum
            $0.knobs = knobs
        }
        return base([view]).maximumWidth(for: view.component)
    }

    // The smaller of the component's own maximum and the user's setting, but
    // never less than the minimum width.
    func testMaximumWidthForComponent() throws {
        let maxKey = iTermStatusBarMaximumWidthKey
        let minKey = iTermStatusBarMinimumWidthKey
        XCTAssertEqual(try maximumWidth(knobs: [:], minimum: 20, maximum: 100), 100)
        XCTAssertEqual(try maximumWidth(knobs: [maxKey: 60.5], minimum: 20, maximum: 100), 60.5)
        XCTAssertEqual(try maximumWidth(knobs: [maxKey: 150], minimum: 20, maximum: 100), 100)
        XCTAssertEqual(try maximumWidth(knobs: [maxKey: Double.infinity], minimum: 20, maximum: 100), 100)
        XCTAssertEqual(try maximumWidth(knobs: [:], minimum: 20, maximum: 10), 20)
        XCTAssertEqual(try maximumWidth(knobs: [maxKey: 5], minimum: 20, maximum: 100), 20)
        XCTAssertEqual(try maximumWidth(knobs: [maxKey: 50, minKey: 70], minimum: 20, maximum: 100), 70)
        // A setting of NaN, which only an edited file can hold, sets no limit.
        XCTAssertEqual(try maximumWidth(knobs: [maxKey: Double.nan], minimum: 20, maximum: 100), 100)
    }

    // A width stored as a string is read as a number.
    func testWidthSettingsCanBeStrings() throws {
        XCTAssertEqual(try minimumWidth(knob: "30.5", minimum: 20), 30.5)
        XCTAssertEqual(try maximumWidth(knobs: [iTermStatusBarMaximumWidthKey: "60.5"], minimum: 20, maximum: 100), 60.5)
    }

    // MARK: - Priority order

    // Ascending priority, with the mandatory view after even those of
    // infinite priority.
    func testContainerViewsSortedByPriority() throws {
        let a = try view { $0.priority = 5 }
        let b = try view { $0.priority = .infinity }
        let mandatory = try view { $0.priority = 0 }
        let c = try view { $0.priority = 4.5 }
        let views = [a, b, mandatory, c]
        assertSame(base(views, mandatory: mandatory).containerViewsSorted(byPriority: views), [c, a, b, mandatory])
        assertSame(base(views).containerViewsSorted(byPriority: views), [mandatory, c, a, b])
        assertSame(base(views).containerViewsSorted(byPriority: []), [])
    }

    // Views of equal priority are in the order of the algorithm's own
    // container views, not of the list being sorted, and one that is not
    // among them comes last.
    func testEqualPrioritiesAreInContainerViewOrder() throws {
        let stranger = try view()
        let views = try (0..<5).map { _ in try view() }
        let shuffled = [views[3], stranger, views[0], views[4], views[2], views[1]]
        assertSame(base(views).containerViewsSorted(byPriority: shuffled), views + [stranger])
    }

    // MARK: - Which views fit

    // Below two margins (20 points) nothing is shown, even if it would fit.
    func testAVeryNarrowStatusBarShowsNothing() throws {
        let a = try view { $0.minimum = 5 }
        assertSame(base([a], width: 19.9).fittingSubsetOfContainerViews(from: [a]), [])
        assertSame(base([a], width: 20).fittingSubsetOfContainerViews(from: [a]), [a])
    }

    // Three views of 20 points fit in exactly 60. In less, the lowest
    // priority goes first, and the rest stay in their original order.
    func testTheLowestPriorityIsRemovedUntilTheRestFit() throws {
        let a = try view { $0.priority = 3 }
        let b = try view { $0.priority = 1 }
        let c = try view { $0.priority = 2 }
        let views = [a, b, c]
        assertSame(base(views, width: 60).fittingSubsetOfContainerViews(from: views), [a, b, c])
        assertSame(base(views, width: 59.9).fittingSubsetOfContainerViews(from: views), [a, c])
        assertSame(base(views, width: 39.9).fittingSubsetOfContainerViews(from: views), [a])
        // The argument's order does not matter.
        assertSame(base(views, width: 59.9).fittingSubsetOfContainerViews(from: [c, b, a]), [a, c])
    }

    // The mandatory view is the last to go, but it does go if it is too wide
    // on its own.
    func testTheMandatoryViewIsRemovedLast() throws {
        let a = try view { $0.priority = 9 }
        let mandatory = try view { $0.priority = 1; $0.minimum = 50 }
        let views = [a, mandatory]
        assertSame(base(views, width: 60, mandatory: mandatory).fittingSubsetOfContainerViews(from: views), [mandatory])
        assertSame(base(views, width: 60).fittingSubsetOfContainerViews(from: views), [a])
        assertSame(base(views, width: 40, mandatory: mandatory).fittingSubsetOfContainerViews(from: views), [])
    }

    // A view of no minimum width is kept although its priority is lowest,
    // because removing it would gain nothing. With an icon it takes room and
    // is removed.
    func testAViewOfNoWidthIsNotRemoved() throws {
        let zero = try view { $0.minimum = 0; $0.priority = 1 }
        let a = try view { $0.minimum = 30; $0.priority = 2 }
        let b = try view { $0.minimum = 30; $0.priority = 3 }
        assertSame(base([zero, a, b], width: 40).fittingSubsetOfContainerViews(from: [zero, a, b]), [zero, b])
        let icon = try view { $0.minimum = 0; $0.priority = 1; $0.hasIcon = true }
        assertSame(base([icon, a, b], width: 65).fittingSubsetOfContainerViews(from: [icon, a, b]), [a, b])
    }

    // Once a view is removed, only views with a width are measured: the
    // margins of the others no longer count. With zero's margins, b would not
    // fit in 40 (11 + 36).
    func testMarginsOfViewsOfNoWidthStopCountingAfterARemoval() throws {
        let zero = try view { $0.minimum = 0; $0.hasMargins = true }
        let a = try view { $0.priority = 1 }
        let b = try view { $0.hasMargins = true }
        let views = [zero, a, b]
        assertSame(base(views, width: 40).fittingSubsetOfContainerViews(from: views), [zero, b])
    }

    // Three views of no width have 38 points of margins. There is nothing to
    // remove, so all are kept although they do not fit in 25.
    func testViewsOfNoWidthAreKeptEvenIfTheirMarginsDoNotFit() throws {
        let views = try (0..<3).map { _ in
            try view { $0.minimum = 0; $0.hasMargins = true }
        }
        assertSame(base(views, width: 25).fittingSubsetOfContainerViews(from: views), views)
    }

    // MARK: - Overridden methods are reached from the base class

    // The stable layout overrides the minimum width of a list of views (the
    // widest one, with 10 points added, for each) and which neighbor goes
    // with a removed view. The base class's loop uses both.
    func testTheFittingLoopUsesOverriddenMethods() throws {
        let a = try view { $0.minimum = 10 }
        let b = try view { $0.minimum = 40 }
        // 10 + 40 fit in 60 for the base class, and 2 * (40 + 10) do not for
        // the stable layout.
        assertSame(base([a, b], width: 60).fittingSubsetOfContainerViews(from: [a, b]), [a, b])
        assertSame(try made(.stable, [a, b], width: 60).fittingSubsetOfContainerViews(from: [a, b]), [b])

        // The view between the two springs goes, and with it the spring
        // pushing harder. The other spring is not adjacent to a removal.
        func spring(_ constant: Double) throws -> iTermStatusBarContainerView {
            let knobs: [String: Any] = ["iTermStatusBarSpringComponentSpringConstantKey": constant]
            let component = iTermStatusBarSpringComponent(configuration: [.knobValues: knobs], scope: nil)
            return try XCTUnwrap(iTermStatusBarContainerView(component: component))
        }
        let s1 = try spring(1)
        let middle = try view { $0.priority = 1 }
        let s2 = try spring(3)
        let c = try view { $0.priority = 2 }
        let views = [s1, middle, s2, c]
        assertSame(try made(.stable, views, width: 70).fittingSubsetOfContainerViews(from: views), [s1, c])
    }

    // The base class's own versions of the methods that subclasses override.
    func testTheBaseClassGrowsNothingAndRemovesNoNeighbor() throws {
        let a = try view { $0.spring = 2 }
        let b = try view { $0.spring = 4; $0.canStretch = false }
        let c = try view { $0.spring = 0.5 }
        let typedAlgorithm = base([a, b, c])
        let algorithm = typedAlgorithm as AnyObject
        XCTAssertEqual(algorithm.growthBySelector?(availableWidth: 100, sumOfSpringConstants: 1, views: [a]), 0)
        XCTAssertTrue(typedAlgorithm.responds(to: NSSelectorFromString("viewToRemoveAdjacentToViewBeingRemoved:fromViews:")))
        XCTAssertNil(algorithm.adjacentViewBySelector?(b, fromViews: [a, b, c]) ?? nil)
        // Only components that can stretch count.
        XCTAssertEqual(algorithm.sumOfSpringConstantsBySelector?([a, b, c]), 2.5)
        XCTAssertEqual(algorithm.sumOfSpringConstantsBySelector?([]), 0)
    }

    // MARK: - Final widths

    func testOriginsAreRoundedDownAndWidthsUp() throws {
        let a = try view()
        a.desiredOrigin = 10.9
        a.desiredWidth = 20.1
        let b = try view()
        b.desiredOrigin = -0.5
        b.desiredWidth = 30
        base([a, b]).makeWidthsAndOriginsIntegers([a, b])
        XCTAssertEqual([a, b].map(\.desiredOrigin), [10, -1])
        XCTAssertEqual([a, b].map(\.desiredWidth), [21, 30])
    }

    // With no growth each visible view has its minimum width and its icon's
    // width, rounded up, and its margins. Hidden and removed views are left
    // alone.
    func testVisibleContainerViewsOfTheBaseClass() throws {
        let a = try view { $0.minimum = 20.5; $0.hasMargins = true }
        let hidden = try view { $0.isEmpty = true }
        let b = try view { $0.hasIcon = true }
        let removed = try view { $0.minimum = 80; $0.priority = 1 }
        hidden.desiredWidth = 7
        removed.desiredWidth = 8
        let algorithm = base([a, hidden, b, removed], width: 100, removeEmpty: true)
        assertSame(algorithm.visibleContainerViews(), [a, b])
        XCTAssertEqual([a, hidden, b, removed].map(\.desiredWidth), [21, 7, 20 + iconWidth, 8])
        XCTAssertEqual(a.leftMargin, 6)
        XCTAssertEqual(a.rightMargin, 10)
    }

    // Sent on its own, the width update sets margins and minimum widths but
    // does not round.
    func testUpdateDesiredWidthsDoesNotRound() throws {
        let a = try view { $0.minimum = 20.5; $0.hasMargins = true }
        (base([a]) as AnyObject).updateDesiredWidthsBySelector?([a])
        XCTAssertEqual(a.desiredWidth, 20.5)
        XCTAssertEqual(a.leftMargin, 6)
    }

    // MARK: - Growing in rounds

    // 300 points: both start at 20, and 260 are left. The first round offers
    // 130 to each; a takes the 30 it prefers and b 130. The 100 left then go
    // to b alone.
    func testWidthOneViewDoesNotWantGoesToTheOthers() throws {
        let a = try view { $0.preferred = 50 }
        let b = try view { $0.preferred = 1000 }
        XCTAssertEqual(try packedWidths([a, b], width: 300), [50, 250])
    }

    // Margins and icons are taken from the width before it is divided:
    // 300 - 16 - 2 * 20 - 17 leaves 227, of which each gets 113.
    func testMarginsAndIconsAreNotDivided() throws {
        let a = try view { $0.preferred = 1000; $0.hasMargins = true }
        let b = try view { $0.preferred = 1000; $0.hasIcon = true }
        XCTAssertEqual(try packedWidths([a, b], width: 300), [133, 133 + iconWidth])
    }

    // A view that cannot stretch, one at its maximum width and one at its
    // preferred width keep their minimum widths, and their springs do not
    // reduce the share of the view that grows.
    func testViewsThatCannotGrowKeepTheirMinimumWidth() throws {
        let rigid = try view { $0.canStretch = false }
        let full = try view { $0.maximum = 20 }
        let content = try view { $0.preferred = 20.9 }
        let growing = try view { $0.preferred = 1000 }
        XCTAssertEqual(try packedWidths([rigid, full, content, growing], width: 200), [20, 20, 20, 140])
    }

    // The icon's width counts toward the preferred width: a view preferring
    // 20 points plus a 17 point icon starts there and does not grow, and one
    // preferring 30 grows by 10.
    func testPreferredWidthIncludesTheIcon() throws {
        let a = try view { $0.preferred = 20; $0.hasIcon = true }
        let b = try view { $0.preferred = 30; $0.hasIcon = true }
        XCTAssertEqual(try packedWidths([a, b], width: 300), [20 + iconWidth, 30 + iconWidth])
    }

    // A view stopped by its maximum short of its preferred width still counts
    // in every round, and the share it cannot use is offered again in the
    // next: b gets 130, then half of 90, and so on. Half of the last point
    // rounds down to nothing, so that point goes to nobody.
    func testAViewStoppedByItsMaximumWidth() throws {
        let a = try view { $0.maximum = 60; $0.preferred = 500 }
        let b = try view { $0.preferred = 1000 }
        XCTAssertEqual(try packedWidths([a, b], width: 300), [60, 239])
    }

    // With less than a point to give, nothing grows. With two points for
    // three views each share rounds down to nothing, and the rounds end
    // instead of repeating forever.
    func testTooLittleWidthToShare() throws {
        let views = try (0..<3).map { _ in try view { $0.preferred = 1000 } }
        XCTAssertEqual(try packedWidths(views, width: 60.9), [20, 20, 20])
        XCTAssertEqual(try packedWidths(views, width: 62), [20, 20, 20])
        XCTAssertEqual(try packedWidths(views, width: 63), [21, 21, 21])
    }
}
