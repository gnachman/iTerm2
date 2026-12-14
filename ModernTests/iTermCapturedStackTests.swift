//
//  iTermCapturedStackTests.swift
//  iTerm2
//

import XCTest
@testable import iTerm2SharedARC

final class iTermCapturedStackTests: XCTestCase {
    // Its description names the functions on the stack, as +[NSThread callStackSymbols] would.
    func testDescriptionNamesTheCaller() {
        let stack = iTermCapturedStack(label: nil, parent: nil, skip: 0)
        let description = stack.description
        XCTAssertTrue(description.contains("testDescriptionNamesTheCaller"), description)
        // The initializer's frames are left out. This is part of the mangled name of each of them.
        XCTAssertFalse(description.contains("18iTermCapturedStackC"), description)
        XCTAssertTrue(description.components(separatedBy: "\n").first?.contains("testDescriptionNamesTheCaller") == true,
                      description)
    }

    func testLabelComesFirst() {
        let stack = iTermCapturedStack(label: "com.example.queue", parent: nil, skip: 0)
        XCTAssertEqual(stack.description.components(separatedBy: "\n").first, "com.example.queue")
    }

    // Each stack that led here follows the newest one, after a blank line.
    func testParentsFollowTheNewestStack() {
        let grandparent = iTermCapturedStack(label: "grandparent", parent: nil, skip: 0)
        let parent = iTermCapturedStack(label: "parent", parent: grandparent, skip: 0)
        let child = iTermCapturedStack(label: "child", parent: parent, skip: 0)
        XCTAssertEqual(child.numberOfStacks, 3)
        let labels = child.description.components(separatedBy: "\n\n").map {
            $0.components(separatedBy: "\n").first
        }
        XCTAssertEqual(labels, ["child", "parent", "grandparent"])
    }

    // A chain of dispatches that never ends, like a read loop, keeps only the most recent stacks.
    func testChainIsBounded() {
        var stack = iTermCapturedStack(label: "0", parent: nil, skip: 0)
        for i in 1..<100 {
            stack = iTermCapturedStack(label: "\(i)", parent: stack, skip: 0)
        }
        XCTAssertEqual(stack.numberOfStacks, iTermCapturedStack.maxAncestors + 1)
        let labels = stack.description.components(separatedBy: "\n\n").map {
            $0.components(separatedBy: "\n").first
        }
        XCTAssertEqual(labels, (0...iTermCapturedStack.maxAncestors).map { "\(99 - $0)" })
    }

    // Leaving out the caller's own frames, as a helper that records its caller's stack would.
    func testSkipLeavesOutTheCallersFrames() {
        let stack = recordStackOfCaller()
        XCTAssertFalse(stack.description.contains("recordStackOfCaller"), stack.description)
        XCTAssertTrue(stack.description.contains("testSkipLeavesOutTheCallersFrames"), stack.description)
    }

    // Not inlined, and it does something after recording so that it can't be compiled as a tail call:
    // either would take away its frame, and then skipping it would skip the test's frame instead.
    @inline(never)
    private func recordStackOfCaller() -> iTermCapturedStack {
        let stack = iTermCapturedStack(label: nil, parent: nil, skip: 1)
        withExtendedLifetime(stack) {}
        return stack
    }
}
