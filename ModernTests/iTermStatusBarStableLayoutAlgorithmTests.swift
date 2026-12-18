//
//  iTermStatusBarStableLayoutAlgorithmTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarStableLayoutAlgorithm, the
//  status bar layout used when the layout setting is “stable”. It keeps the
//  components, in their order, as long as each could be as wide as the
//  widest minimum width among them (fixed spacers keep their own width).
//  When they do not fit it removes one at a time: springs first, then fixed
//  spacers, then the component of lowest priority (on a tie, the one with
//  the larger minimum width, then the later one), never the mandatory view,
//  and with a removed component goes one of two spacers around it. Then it
//  gives components of infinite priority an equal share first, divides what
//  is left among the others in proportion to their spring constants, up to
//  their maximum widths, and rounds widths up.
//
//  The algorithm is made by iTermStatusBarLayoutAlgorithm's factory, as the
//  status bar view controller makes it, and asked for its visible container
//  views.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// What the tests choose about each kind of component.
private struct StableLayoutTestSizes {
    var spring: CGFloat = 1
    var minimum: CGFloat = 20
    var maximum: CGFloat = 1000
    var priority: Double = 5
    var hasMargins = false
    var isEmpty = false
}

// An ordinary component.
private final class StableLayoutTestComponent: iTermStatusBarBaseComponent {
    var sizes = StableLayoutTestSizes()
    private let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))

    override func statusBarComponentSpringConstant() -> CGFloat { sizes.spring }
    override func statusBarComponentMinimumWidth() -> CGFloat { sizes.minimum }
    override func statusBarComponentMaximumWidth() -> CGFloat { sizes.maximum }
    override func statusBarComponentPriority() -> Double { sizes.priority }
    override func statusBarComponentHasMargins() -> Bool { sizes.hasMargins }
    override func statusBarComponentIsEmpty() -> Bool { sizes.isEmpty }
    override func statusBarComponentIcon() -> NSImage? { nil }
    override func statusBarComponentView() -> NSView { view }
}

// A spring, which the algorithm recognizes by its class.
private final class StableLayoutTestSpring: iTermStatusBarSpringComponent {
    var sizes = StableLayoutTestSizes(minimum: 0)

    override func statusBarComponentSpringConstant() -> CGFloat { sizes.spring }
    override func statusBarComponentMinimumWidth() -> CGFloat { sizes.minimum }
    override func statusBarComponentMaximumWidth() -> CGFloat { sizes.maximum }
    override func statusBarComponentPriority() -> Double { sizes.priority }
    override func statusBarComponentHasMargins() -> Bool { sizes.hasMargins }
    override func statusBarComponentIsEmpty() -> Bool { sizes.isEmpty }
    override func statusBarComponentIcon() -> NSImage? { nil }
}

// A fixed spacer, which the algorithm recognizes by its class.
private final class StableLayoutTestFixedSpacer: iTermStatusBarFixedSpacerComponent {
    var sizes = StableLayoutTestSizes(minimum: 5)

    override func statusBarComponentSpringConstant() -> CGFloat { sizes.spring }
    override func statusBarComponentMinimumWidth() -> CGFloat { sizes.minimum }
    override func statusBarComponentMaximumWidth() -> CGFloat { sizes.maximum }
    override func statusBarComponentPriority() -> Double { sizes.priority }
    override func statusBarComponentHasMargins() -> Bool { sizes.hasMargins }
    override func statusBarComponentIsEmpty() -> Bool { sizes.isEmpty }
    override func statusBarComponentIcon() -> NSImage? { nil }
}

final class iTermStatusBarStableLayoutAlgorithmTests: XCTestCase {
    private let unitClassName = "iTermStatusBarStableLayoutAlgorithm"
    // A container's minimum width includes this margin.
    private let margin = iTermStatusBarViewControllerMargin

    private func container(_ component: iTermStatusBarBaseComponent) throws -> iTermStatusBarContainerView {
        return try XCTUnwrap(iTermStatusBarContainerView(component: component))
    }

    private func view(_ configure: (inout StableLayoutTestSizes) -> Void = { _ in }) throws -> iTermStatusBarContainerView {
        let component = StableLayoutTestComponent(configuration: [:], scope: nil)
        configure(&component.sizes)
        return try container(component)
    }

    private func spring(_ configure: (inout StableLayoutTestSizes) -> Void = { _ in }) throws -> iTermStatusBarContainerView {
        // Configured as +springComponentWithCompressionResistance: configures one.
        let knobs: [String: Any] = ["iTermStatusBarSpringComponentSpringConstantKey": 1]
        let component = StableLayoutTestSpring(configuration: [.knobValues: knobs], scope: nil)
        configure(&component.sizes)
        return try container(component)
    }

    private func fixedSpacer(_ configure: (inout StableLayoutTestSizes) -> Void = { _ in }) throws -> iTermStatusBarContainerView {
        // The app always gives a fixed spacer knob values, with its width.
        let knobs: [String: Any] = ["iTermStatusBarFixedSpacerComponentWidthKnob": 5]
        let component = StableLayoutTestFixedSpacer(configuration: [.knobValues: knobs], scope: nil)
        configure(&component.sizes)
        return try container(component)
    }

    private func makeAlgorithm(_ views: [iTermStatusBarContainerView],
                               width: CGFloat,
                               mandatory: iTermStatusBarContainerView? = nil,
                               removeEmpty: Bool = false) throws -> iTermStatusBarLayoutAlgorithm {
        return try XCTUnwrap(iTermStatusBarLayoutAlgorithm.makeLayoutAlgorithm(containerViews: views,
                                                                               mandatoryView: mandatory,
                                                                               statusBarWidth: width,
                                                                               setting: .stable,
                                                                               removeEmptyComponents: removeEmpty))
    }

    private func layout(_ views: [iTermStatusBarContainerView],
                        width: CGFloat,
                        mandatory: iTermStatusBarContainerView? = nil,
                        removeEmpty: Bool = false) throws -> [iTermStatusBarContainerView] {
        return try makeAlgorithm(views, width: width, mandatory: mandatory, removeEmpty: removeEmpty).visibleContainerViews()
    }

    private func assertSame(_ actual: [iTermStatusBarContainerView],
                            _ expected: [iTermStatusBarContainerView],
                            file: StaticString = #filePath,
                            line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, "count", file: file, line: line)
        for (a, e) in zip(actual, expected) {
            XCTAssertTrue(a === e, "\(actual.map(\.desiredWidth)) is not the expected list", file: file, line: line)
        }
    }

    // MARK: - The runtime interface

    func testFactoryMakesThisClassForTheStableSetting() throws {
        let algorithm = try makeAlgorithm([], width: 100)
        XCTAssertEqual(NSStringFromClass(type(of: algorithm)), unitClassName)
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let superclass: AnyClass = try XCTUnwrap(class_getSuperclass(cls))
        XCTAssertEqual(NSStringFromClass(superclass), "iTermStatusBarBaseLayoutAlgorithm")
    }

    // The methods the base classes send by selector, with this class's own
    // implementations.
    func testOverridesAndTheirEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let superclass: AnyClass = try XCTUnwrap(class_getSuperclass(cls))
        let expected = [
            "visibleContainerViews": "@16@0:8",
            "minimumWidthOfContainerViews:": "d24@0:8@16",
            "updateDesiredWidthsForViews:": "v24@0:8@16",
            "sumOfSpringConstantsInViews:": "d24@0:8@16",
            "viewToRemoveAdjacentToViewBeingRemoved:fromViews:": "@32@0:8@16@24",
        ]
        for (name, encoding) in expected {
            let selector = NSSelectorFromString(name)
            let method = try XCTUnwrap(class_getInstanceMethod(cls, selector), name)
            XCTAssertEqual(String(cString: try XCTUnwrap(method_getTypeEncoding(method))), encoding, name)
            XCTAssertNotEqual(method_getImplementation(method),
                              class_getMethodImplementation(superclass, selector),
                              name)
        }
    }

    // MARK: - Which components are visible

    // With no width nothing is shown, not even a mandatory view, which would
    // otherwise be kept although it does not fit.
    func testNoWidthShowsNothing() throws {
        XCTAssertEqual(try layout([try view()], width: 0), [])
        XCTAssertEqual(try layout([try view()], width: -5), [])
        let a = try view()
        XCTAssertEqual(try layout([a], width: 0, mandatory: a), [])
        XCTAssertEqual(try layout([a], width: -5, mandatory: a), [])
    }

    func testNoComponentsShowNothing() throws {
        XCTAssertEqual(try layout([], width: 100), [])
    }

    // Three components of minimum width 20 need 30 each with the margin, so
    // 90 holds them all.
    func testComponentsThatFitAreAllShownInOrder() throws {
        let views = try (0..<3).map { _ in try view() }
        assertSame(try layout(views, width: 90), views)
    }

    // Every component is counted at the widest minimum width: 50 for the
    // second, so three need 150 and 149 is not enough.
    func testEachComponentIsCountedAtTheWidestMinimumWidth() throws {
        let a = try view { $0.priority = 3 }
        let b = try view { $0.minimum = 40; $0.priority = 2 }
        let c = try view { $0.priority = 1 }
        assertSame(try layout([a, b, c], width: 150), [a, b, c])
        assertSame(try layout([a, b, c], width: 149), [a, b])
    }

    // The base algorithm's minimum width method is replaced: the widest
    // minimum width (50) for each component that is not a fixed spacer, plus
    // the fixed spacers' own widths (5 + margin).
    func testMinimumWidthOfContainerViews() throws {
        let a = try view()
        let f = try fixedSpacer()
        let b = try view { $0.minimum = 40 }
        let algorithm = try makeAlgorithm([a, f, b], width: 100)
        let base = try XCTUnwrap(algorithm as? iTermStatusBarBaseLayoutAlgorithm)
        XCTAssertEqual(base.minimumWidth(of: [a, f, b]), 115)
        XCTAssertEqual(base.minimumWidth(of: [a, f, b]), (40 + margin) * 2 + 5 + margin)
    }

    func testTheLowestPriorityComponentIsRemovedFirst() throws {
        let a = try view { $0.priority = 1 }
        let b = try view { $0.priority = 2 }
        let c = try view { $0.priority = 3 }
        assertSame(try layout([b, a, c], width: 70), [b, c])
        assertSame(try layout([b, a, c], width: 59), [c])
    }

    func testOnEqualPriorityTheWiderMinimumIsRemoved() throws {
        let a = try view()
        let b = try view { $0.minimum = 30 }
        let c = try view()
        assertSame(try layout([a, b, c], width: 100), [a, c])
    }

    func testOnEqualPriorityAndMinimumTheLaterComponentIsRemoved() throws {
        let views = try (0..<3).map { _ in try view() }
        assertSame(try layout(views, width: 80), [views[0], views[1]])
    }

    // A minimum width is compared in whole points: 20.4 and 20.9 tie, so the
    // later component goes although its minimum is smaller.
    func testMinimumWidthsAreComparedInWholePoints() throws {
        let a = try view { $0.minimum = 20.9 }
        let b = try view { $0.minimum = 20.4 }
        assertSame(try layout([a, b], width: 40), [a])
    }

    func testSpringsAreRemovedBeforeAnythingElse() throws {
        let a = try view { $0.priority = 1 }
        let s = try spring { $0.priority = 100 }
        let f = try fixedSpacer { $0.priority = 100 }
        let b = try view { $0.priority = 2 }
        // All four: 30 * 3 + 15 = 105.
        assertSame(try layout([a, s, f, b], width: 105), [a, s, f, b])
        assertSame(try layout([a, s, f, b], width: 104), [a, f, b])
    }

    func testFixedSpacersAreRemovedBeforeComponents() throws {
        let a = try view { $0.priority = 1 }
        let f = try fixedSpacer { $0.priority = 100 }
        let b = try view { $0.priority = 2 }
        assertSame(try layout([a, f, b], width: 74), [a, b])
    }

    // The first of two springs in priority order goes first.
    func testOfTwoSpringsTheFirstInPriorityOrderIsRemoved() throws {
        let a = try view()
        let s1 = try spring { $0.priority = 9 }
        let s2 = try spring { $0.priority = 8 }
        let b = try view()
        assertSame(try layout([a, s1, s2, b], width: 119), [a, s1, b])
    }

    func testTheMandatoryViewIsNeverRemoved() throws {
        let a = try view { $0.priority = 1 }
        let b = try view { $0.priority = 2 }
        let c = try view { $0.priority = 3 }
        assertSame(try layout([a, b, c], width: 70, mandatory: a), [a, c])
    }

    // When only the mandatory view is left it is shown even though it does
    // not fit, at its minimum width.
    func testALoneMandatoryViewIsShownEvenIfTooWide() throws {
        let a = try view { $0.minimum = 100 }
        let shown = try layout([a], width: 50, mandatory: a)
        assertSame(shown, [a])
        XCTAssertEqual(a.desiredWidth, 100)
    }

    func testEmptyComponentsAreLeftOutOnlyWhenAsked() throws {
        let a = try view()
        let b = try view { $0.isEmpty = true }
        assertSame(try layout([a, b], width: 200, removeEmpty: true), [a])
        assertSame(try layout([a, b], width: 200, removeEmpty: false), [a, b])
    }

    // MARK: - Spacers around a removed component

    // The spring between two fixed spacers is removed, and with it the
    // spacer with the larger spring constant.
    func testTheSpacerWithTheLargerSpringConstantGoesWithARemovedComponent() throws {
        let a = try view()
        let f1 = try fixedSpacer { $0.spring = 1 }
        let s = try spring()
        let f2 = try fixedSpacer { $0.spring = 3 }
        let b = try view()
        assertSame(try layout([a, f1, s, f2, b], width: 80), [a, f1, b])

        let g1 = try fixedSpacer { $0.spring = 3 }
        let t = try spring()
        let g2 = try fixedSpacer { $0.spring = 1 }
        assertSame(try layout([a, g1, t, g2, b], width: 80), [a, g2, b])
    }

    // With equal spring constants the spacer on the side nearer the middle of
    // the list goes: the left one in the second half, the right one in the
    // first half.
    func testOnEqualSpringConstantsTheSpacerTowardTheMiddleGoes() throws {
        let a = try view()
        let b = try view()
        let f1 = try fixedSpacer()
        let s = try spring()
        let f2 = try fixedSpacer()
        // s is at index 2 of 5: not below 5 / 2, so the left spacer goes.
        assertSame(try layout([a, f1, s, f2, b], width: 80), [a, f2, b])

        let g1 = try fixedSpacer()
        let t = try spring()
        let g2 = try fixedSpacer()
        // t is at index 1 of 5: below 5 / 2, so the right spacer goes.
        assertSame(try layout([g1, t, g2, a, b], width: 80), [g1, a, b])
    }

    func testNoSpacerGoesWhenOnlyOneSideIsASpacer() throws {
        let a = try view()
        let f = try fixedSpacer()
        let s = try spring()
        let b = try view()
        // 30 * 3 + 15 = 105 for all; without the spring 75.
        assertSame(try layout([a, f, s, b], width: 80), [a, f, b])
    }

    // MARK: - Widths

    func testWidthIsDividedInProportionToSpringConstants() throws {
        let a = try view { $0.spring = 1 }
        let b = try view { $0.spring = 2 }
        let c = try view { $0.spring = 1 }
        _ = try layout([a, b, c], width: 400)
        XCTAssertEqual([a, b, c].map(\.desiredWidth), [100, 200, 100])
    }

    // The first view stops at its maximum of 50, and the rest goes to the
    // other in a second round.
    func testAViewStopsAtItsMaximumAndTheRestGoesToTheOthers() throws {
        let a = try view { $0.maximum = 50 }
        let b = try view()
        _ = try layout([a, b], width: 300)
        XCTAssertEqual([a, b].map(\.desiredWidth), [50, 250])
    }

    func testWidthsAreRoundedUp() throws {
        let views = try (0..<3).map { _ in try view() }
        _ = try layout(views, width: 100)
        XCTAssertEqual(views.map(\.desiredWidth), [34, 34, 34])
    }

    // A fixed spacer gets its own width (5 plus the margin) and is not
    // stretched; the others share what is left.
    func testAFixedSpacerKeepsItsWidth() throws {
        let a = try view()
        let f = try fixedSpacer { $0.spring = 5 }
        let b = try view()
        _ = try layout([a, f, b], width: 215)
        XCTAssertEqual([a, f, b].map(\.desiredWidth), [100, 5 + margin, 100])
    }

    // Margins: a component with margins gets half a margin plus one on its
    // left, a whole margin on its right if it is the last with margins and
    // half a margin otherwise. They come out of the width shared out.
    func testMarginsAreSetAndComeOutOfTheWidth() throws {
        let a = try view { $0.hasMargins = true }
        let b = try view { $0.hasMargins = true }
        let c = try view()
        _ = try layout([a, b, c], width: 300)
        XCTAssertEqual([a, b, c].map(\.leftMargin), [6, 6, 0])
        XCTAssertEqual([a, b, c].map(\.rightMargin), [5, 10, 0])
        XCTAssertEqual([a, b, c].map(\.leftMargin), [margin / 2 + 1, margin / 2 + 1, 0])
        // (300 - 27) / 3 = 91 each.
        XCTAssertEqual([a, b, c].map(\.desiredWidth), [91, 91, 91])
    }

    // A component of infinite priority gets an equal share of the width
    // first (a third of 300), whatever its spring constant; the others share
    // the rest by their spring constants.
    func testAnInfinitePriorityComponentGetsAnEqualShareFirst() throws {
        let p = try view { $0.priority = .infinity; $0.spring = 3 }
        let a = try view()
        let b = try view { $0.spring = 3 }
        _ = try layout([p, a, b], width: 300)
        XCTAssertEqual([p, a, b].map(\.desiredWidth), [100, 50, 150])
    }

    // When the equal shares, each at least the component's minimum (10.6
    // with the margin), add up to more than the width (round(31.8) = 32 is
    // more than 31.8), the infinite priority components share the width in
    // whole points instead: 31 here, leaving 0.8 for the others, which then
    // get their minimum widths.
    func testInfinitePriorityComponentsShareTheWidthWhenEqualSharesDoNotFit() throws {
        let p = try view { $0.priority = .infinity; $0.minimum = 0.6 }
        let a = try view { $0.minimum = 0.6 }
        let b = try view { $0.minimum = 0.6 }
        assertSame(try layout([p, a, b], width: 31.8), [p, a, b])
        XCTAssertEqual([p, a, b].map(\.desiredWidth), [31, 1, 1])
    }

    // A spring constant of infinity makes the share of the other views zero
    // and the share of that view zero times infinity, which is NaN. Its width
    // becomes NaN and the other view gets its minimum width.
    func testAnInfiniteSpringConstantGivesThatViewANaNWidth() throws {
        let a = try view { $0.spring = .infinity }
        let b = try view()
        assertSame(try layout([a, b], width: 300), [a, b])
        XCTAssertTrue(a.desiredWidth.isNaN, "\(a.desiredWidth)")
        XCTAssertEqual(b.desiredWidth, 20)
    }

    // The algorithm sets every visible view's width; views that are not
    // visible keep theirs.
    func testHiddenViewsKeepTheirWidth() throws {
        let a = try view { $0.priority = 1 }
        let b = try view { $0.priority = 2 }
        a.desiredWidth = 7
        _ = try layout([a, b], width: 50)
        XCTAssertEqual(a.desiredWidth, 7)
        XCTAssertEqual(b.desiredWidth, 50)
    }
}
