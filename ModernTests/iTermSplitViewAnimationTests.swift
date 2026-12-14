//
//  iTermSplitViewAnimationTests.swift
//  ModernTests
//
//  Tests for iTermSplitViewAnimation, an NSAnimation that moves one divider
//  of a split view from a start position to an end position and runs a
//  completion block when the animation reaches its end. The profile list
//  uses it to open and close its tags pane.
//
//  The tests never start the animation, because that would depend on the
//  clock. They set the animation's progress directly, which is what
//  NSAnimation does on each frame, and record the positions the animation
//  asks the split view to move its divider to.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermSplitViewAnimationTests: XCTestCase {
    // A split view that records each request to move a divider instead of
    // laying out subviews, so that the position the animation asks for is
    // seen exactly, without the split view's own constraints.
    private final class RecordingSplitView: NSSplitView {
        struct Move: Equatable {
            var position: CGFloat
            var dividerIndex: Int
        }

        var moves = [Move]()

        override func setPosition(_ position: CGFloat, ofDividerAt dividerIndex: Int) {
            moves.append(Move(position: position, dividerIndex: dividerIndex))
        }
    }

    private var splitView: RecordingSplitView!
    private var completionCount = 0

    override func setUp() {
        super.setUp()
        splitView = RecordingSplitView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        completionCount = 0
    }

    override func tearDown() {
        splitView = nil
        super.tearDown()
    }

    // An animation of divider 2 from 10 to 110 over an eighth of a second,
    // whose completion block counts its calls.
    private func makeAnimation(from start: CGFloat = 10,
                               to end: CGFloat = 110,
                               countingCompletions: Bool = true) -> iTermSplitViewAnimation {
        let completion: (() -> Void)? = countingCompletions ? { [weak self] in
            self?.completionCount += 1
        } : nil
        return iTermSplitViewAnimation(splitView: splitView,
                                       dividerAt: 2,
                                       from: start,
                                       to: end,
                                       duration: 0.125,
                                       completion: completion)
    }

    // MARK: - The class as Objective-C sees it

    func testClassIsAnAnimationFoundByItsName() {
        let found: AnyClass? = NSClassFromString("iTermSplitViewAnimation")
        XCTAssertTrue(found === iTermSplitViewAnimation.self)
        XCTAssertTrue(iTermSplitViewAnimation.self.superclass() === NSAnimation.self)
        let initializer = NSSelectorFromString("initWithSplitView:dividerAtIndex:from:to:duration:completion:")
        XCTAssertTrue(iTermSplitViewAnimation.instancesRespond(to: initializer))
    }

    // MARK: - The initializer

    func testInitializerStoresTheSplitView() {
        XCTAssertTrue(makeAnimation().splitView === splitView)
    }

    func testInitializerStoresTheDividerIndex() {
        XCTAssertEqual(makeAnimation().dividerIndex, 2)
    }

    func testInitializerStoresTheStartAndEndPositions() {
        let animation = makeAnimation(from: 10, to: 110)
        XCTAssertEqual(animation.startPosition, 10)
        XCTAssertEqual(animation.endPosition, 110)
    }

    func testInitializerStoresTheDuration() {
        XCTAssertEqual(makeAnimation().duration, 0.125)
    }

    // The completion is read and cleared through key-value coding, because
    // that door sees nil the same way whatever optionality Swift gives the
    // property.
    func testInitializerStoresTheCompletion() {
        XCTAssertNotNil(makeAnimation().value(forKey: "completion"))
    }

    func testInitializerAcceptsANilCompletion() {
        XCTAssertNil(makeAnimation(countingCompletions: false).value(forKey: "completion"))
    }

    func testAnimationDoesNotBlockTheCaller() {
        // NSAnimation blocks by default, which would run the whole animation
        // inside -startAnimation.
        XCTAssertEqual(makeAnimation().animationBlockingMode, .nonblocking)
    }

    func testAnimationEasesInAndOut() {
        XCTAssertEqual(makeAnimation().animationCurve, .easeInOut)
    }

    func testAnimationRunsAtSixtyFramesPerSecond() {
        // NSAnimation's own default frame rate is 0.
        XCTAssertEqual(makeAnimation().frameRate, 60)
    }

    func testInitializerMovesNothing() {
        _ = makeAnimation()
        XCTAssertEqual(splitView.moves, [])
        XCTAssertEqual(completionCount, 0)
    }

    // MARK: - Setting the progress

    func testProgressIsRecordedByTheAnimation() {
        let animation = makeAnimation()
        animation.currentProgress = 0.25
        XCTAssertEqual(animation.currentProgress, 0.25)
    }

    func testProgressMovesTheDividerInProportion() {
        let animation = makeAnimation(from: 10, to: 110)
        animation.currentProgress = 0.25
        XCTAssertEqual(splitView.moves, [.init(position: 35, dividerIndex: 2)])
    }

    func testProgressZeroMovesTheDividerToTheStart() {
        let animation = makeAnimation(from: 10, to: 110)
        animation.currentProgress = 0
        XCTAssertEqual(splitView.moves, [.init(position: 10, dividerIndex: 2)])
    }

    func testFullProgressMovesTheDividerToTheEnd() {
        let animation = makeAnimation(from: 10, to: 110)
        animation.currentProgress = 1
        XCTAssertEqual(splitView.moves, [.init(position: 110, dividerIndex: 2)])
    }

    func testProgressMovesTheDividerBackwardWhenTheEndIsBeforeTheStart() {
        let animation = makeAnimation(from: 100, to: 0)
        animation.currentProgress = 0.25
        XCTAssertEqual(splitView.moves, [.init(position: 75, dividerIndex: 2)])
    }

    func testEachProgressMovesTheDividerAgain() {
        let animation = makeAnimation(from: 0, to: 100)
        animation.currentProgress = 0.5
        animation.currentProgress = 0.5
        animation.currentProgress = 0.75
        XCTAssertEqual(splitView.moves.map(\.position), [50, 50, 75])
    }

    func testProgressBeyondTheEndIsUsedUnclamped() {
        // NSAnimation clamps its own progress to 1, but the divider follows
        // the progress that was set.
        let animation = makeAnimation(from: 10, to: 110)
        animation.currentProgress = 1.5
        XCTAssertEqual(animation.currentProgress, 1)
        XCTAssertEqual(splitView.moves, [.init(position: 160, dividerIndex: 2)])
    }

    // MARK: - The completion block

    func testCompletionDoesNotRunBeforeFullProgress() {
        let animation = makeAnimation()
        for progress: NSAnimation.Progress in [0, 0.5, 0.999] {
            animation.currentProgress = progress
        }
        XCTAssertEqual(completionCount, 0)
    }

    func testCompletionRunsAtFullProgress() {
        let animation = makeAnimation()
        animation.currentProgress = 1
        XCTAssertEqual(completionCount, 1)
    }

    func testCompletionRunsAfterTheDividerReachesTheEnd() {
        var positionsSeenByCompletion = [CGFloat]()
        let recorder: RecordingSplitView = splitView
        let animation = iTermSplitViewAnimation(splitView: recorder,
                                                dividerAt: 0,
                                                from: 0,
                                                to: 40,
                                                duration: 0.125) {
            positionsSeenByCompletion = recorder.moves.map(\.position)
        }
        animation.currentProgress = 1
        XCTAssertEqual(positionsSeenByCompletion, [40])
    }

    func testCompletionRunsEachTimeProgressIsSetToFull() {
        let animation = makeAnimation()
        animation.currentProgress = 1
        animation.currentProgress = 1
        XCTAssertEqual(completionCount, 2)
    }

    func testCompletionDoesNotRunForProgressBeyondTheEnd() {
        let animation = makeAnimation()
        animation.currentProgress = 1.5
        XCTAssertEqual(completionCount, 0)
    }

    func testFullProgressWithoutACompletionStillMovesTheDivider() {
        let animation = makeAnimation(from: 10, to: 110, countingCompletions: false)
        animation.currentProgress = 1
        XCTAssertEqual(splitView.moves, [.init(position: 110, dividerIndex: 2)])
    }

    // MARK: - The properties after the initializer

    func testChangedPropertiesAreUsedByTheNextProgress() {
        let animation = makeAnimation(countingCompletions: false)
        let otherSplitView = RecordingSplitView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        animation.splitView = otherSplitView
        animation.dividerIndex = 5
        animation.startPosition = 200
        animation.endPosition = 100
        var otherCompletionCount = 0
        animation.completion = {
            otherCompletionCount += 1
        }
        animation.currentProgress = 1
        XCTAssertEqual(splitView.moves, [])
        XCTAssertEqual(otherSplitView.moves, [.init(position: 100, dividerIndex: 5)])
        XCTAssertEqual(otherCompletionCount, 1)
    }

    func testCompletionCanBeCleared() {
        let animation = makeAnimation()
        animation.setValue(nil, forKey: "completion")
        XCTAssertNil(animation.value(forKey: "completion"))
        animation.currentProgress = 1
        XCTAssertEqual(completionCount, 0)
    }
}
