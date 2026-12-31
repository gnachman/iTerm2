//
//  DefaultAppLookupCoordinatorTests.swift
//  ModernTests
//
//  How pidinfo schedules default-app lookups so that a hung network mount can't burn its
//  threads quickly (issue 13327).
//

import XCTest
@testable import iTerm2SharedARC

final class DefaultAppLookupCoordinatorTests: XCTestCase {
    private var now: TimeInterval = 100
    private var timers = [(fireTime: TimeInterval, block: () -> Void)]()
    private var started = [(name: String, token: Int)]()
    private var answers = [String: [URL?]]()
    private var coordinator: DefaultAppLookupCoordinator!
    private let app = URL(fileURLWithPath: "/Applications/TextEdit.app")

    override func setUp() {
        super.setUp()
        now = 100
        timers = []
        started = []
        answers = [:]
        coordinator = DefaultAppLookupCoordinator(
            minimumInterval: 1,
            clock: { [unowned self] in self.now },
            schedule: { [unowned self] delay, block in
                self.timers.append((self.now + delay, block))
            },
            startLookup: { [unowned self] url, token in
                self.started.append((url.lastPathComponent, token))
            })
    }

    private func url(_ name: String) -> URL {
        URL(fileURLWithPath: "/Volumes/share/\(name)")
    }

    private func request(_ name: String, tag: String) {
        coordinator.requestLookup(for: url(name)) { [unowned self] appURL in
            self.answers[tag, default: []].append(appURL)
        }
    }

    private var startedNames: [String] {
        started.map(\.name)
    }

    private func token(of name: String) -> Int {
        started.last { $0.name == name }!.token
    }

    // The lookup returns normally.
    private func finish(_ name: String, with appURL: URL?) {
        coordinator.finishLookup(token: token(of: name))
        coordinator.answerReplies(for: url(name), with: appURL)
    }

    private func advance(by interval: TimeInterval) {
        now += interval
        let due = timers.filter { $0.fireTime <= now }
        timers.removeAll { $0.fireTime <= now }
        for timer in due {
            timer.block()
        }
    }

    func testFirstRequestStartsAtOnce() {
        request("a", tag: "1")
        XCTAssertEqual(startedNames, ["a"])
    }

    func testRequestForTheURLInProgressSharesItsAnswer() {
        request("a", tag: "1")
        request("a", tag: "2")
        XCTAssertEqual(startedNames, ["a"])
        finish("a", with: app)
        XCTAssertEqual(answers["1"], [app])
        XCTAssertEqual(answers["2"], [app])
    }

    // The case that motivated this design: ⌘-hover moves from a to b on a slow but working share.
    func testRequestWhileAnotherIsInProgressStartsWhenThatOneReturns() {
        request("a", tag: "1")
        advance(by: 0.1)
        request("b", tag: "2")
        XCTAssertEqual(startedNames, ["a"])
        XCTAssertNil(answers["2"], "b must wait, not be turned away")
        advance(by: 0.1)
        finish("a", with: app)
        XCTAssertEqual(startedNames, ["a", "b"])
        finish("b", with: app)
        XCTAssertEqual(answers["2"], [app])
    }

    func testLatestRequestReplacesTheWaitingOne() {
        request("a", tag: "1")
        request("b", tag: "2")
        request("c", tag: "3")
        XCTAssertEqual(answers["2"], [nil], "b was replaced by c")
        finish("a", with: app)
        XCTAssertEqual(startedNames, ["a", "c"])
        finish("c", with: app)
        XCTAssertEqual(answers["3"], [app])
    }

    func testRequestForTheWaitingURLSharesItsAnswer() {
        request("a", tag: "1")
        request("b", tag: "2")
        request("b", tag: "3")
        finish("a", with: app)
        XCTAssertEqual(startedNames, ["a", "b"])
        finish("b", with: app)
        XCTAssertEqual(answers["2"], [app])
        XCTAssertEqual(answers["3"], [app])
    }

    // a hangs for good. The waiting request starts once a has run for the interval.
    func testWaitingRequestStartsOnceTheLookupInProgressHasRunForTheInterval() {
        request("dead", tag: "1")
        advance(by: 0.25)
        request("b", tag: "2")
        advance(by: 0.5)
        XCTAssertEqual(startedNames, ["dead"])
        advance(by: 0.25)
        XCTAssertEqual(startedNames, ["dead", "b"])
        finish("b", with: app)
        XCTAssertEqual(answers["2"], [app])
    }

    // While lookups hang, at most one starts per interval, however fast requests come.
    func testHungLookupsStartAtMostOncePerInterval() {
        let count = 250
        for i in 0..<count {
            request("file\(i)", tag: "\(i)")
            advance(by: 0.01)
        }
        XCTAssertEqual(started.count, 3, "\(startedNames)")
        // Every request that never started was replaced, and was answered nil exactly once.
        let startedTags = Set(startedNames.map { String($0.dropFirst("file".count)) })
        for i in 0..<(count - 1) where !startedTags.contains("\(i)") {
            XCTAssertEqual(answers["\(i)"], [nil], "request \(i)")
        }
        XCTAssertNil(answers["\(count - 1)"], "The latest request is still waiting")
    }

    // A timer set while one lookup was in progress must still start the waiting request on time
    // after a newer lookup has taken over.
    func testWaitingRequestStartsOnTimeAfterTheLookupInProgressChanges() {
        request("a", tag: "1")
        request("b", tag: "2")
        advance(by: 0.125)
        finish("a", with: app)
        XCTAssertEqual(startedNames, ["a", "b"])
        advance(by: 0.125)
        request("c", tag: "3")
        advance(by: 0.75)
        XCTAssertEqual(startedNames, ["a", "b"], "b has run for 0.875 s")
        advance(by: 0.125)
        XCTAssertEqual(startedNames, ["a", "b", "c"])
    }

    // After a hung lookup, healthy ones aren't slowed once one of them is the latest.
    func testHealthyLookupsRunFreelyAfterAHungOne() {
        request("dead", tag: "hung")
        advance(by: 1)
        request("a", tag: "1")
        XCTAssertEqual(startedNames, ["dead", "a"])
        finish("a", with: app)
        advance(by: 0.016)
        request("b", tag: "2")
        XCTAssertEqual(startedNames, ["dead", "a", "b"])
    }

    func testGivingUpAnswersEveryoneWithNilAndTheNextRequestStartsAgain() {
        request("a", tag: "1")
        request("a", tag: "2")
        coordinator.answerReplies(for: url("a"), with: nil)
        XCTAssertEqual(answers["1"], [nil])
        XCTAssertEqual(answers["2"], [nil])
        advance(by: 1)
        request("a", tag: "3")
        XCTAssertEqual(startedNames, ["a", "a"])
    }

    func testRequestRightAfterGivingUpWaitsForTheInterval() {
        request("a", tag: "1")
        coordinator.answerReplies(for: url("a"), with: nil)
        advance(by: 0.5)
        request("a", tag: "2")
        XCTAssertEqual(startedNames, ["a"])
        XCTAssertNil(answers["2"])
        advance(by: 0.5)
        XCTAssertEqual(startedNames, ["a", "a"])
    }

    // The given-up lookup returns late. That must not end the newer lookup's interval.
    func testLateReturnOfAnOlderLookupDoesNotEndTheNewerOnesInterval() {
        request("a", tag: "1")
        let oldToken = token(of: "a")
        coordinator.answerReplies(for: url("a"), with: nil)
        advance(by: 1)
        request("b", tag: "2")
        coordinator.finishLookup(token: oldToken)
        advance(by: 0.5)
        request("c", tag: "3")
        XCTAssertEqual(startedNames, ["a", "b"])
    }
}
