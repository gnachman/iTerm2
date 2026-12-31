//
//  iTermTimerProxyTests.swift
//  ModernTests
//
//  Tests for the NSTimer factory methods that hold their target weakly
//  (it_weakTimerWithTimeInterval:..., it_scheduledWeakTimerWithTimeInterval:...),
//  the block-based factory (it_scheduledTimerWithTimeInterval:repeats:block:), and
//  iTermTimerProxy, the private object that each of those timers holds as its target.
//
//  A timer is made to fire with -fire, which calls its target at once whether or not the
//  timer is scheduled. Only the tests of scheduling wait for the run loop, and those use a
//  timer that is due at once with a generous timeout.
//

import XCTest
@testable import iTerm2SharedARC

// A target that records each call that a timer makes to it.
private final class TimerProxyTestTarget: NSObject {
    var timersReceived = [Timer]()
    var callsWithoutArgument = 0
    var onFire: (() -> Void)?

    @objc func timerProxyTestFired(_ timer: Timer) {
        timersReceived.append(timer)
        onFire?()
    }

    @objc func timerProxyTestFiredWithoutArgument() {
        callsWithoutArgument += 1
    }

    override var description: String {
        "the test target"
    }
}

private struct DescriptionMismatch: Error {}

// Declares the setter of iTermTimerProxy's selector property so that a test can send it to a
// proxy typed as AnyObject. Nothing adopts the protocol.
@objc private protocol TimerProxySelectorSetter {
    @objc(setSelector:) func setSelector(_ selector: Selector)
}

final class iTermTimerProxyTests: XCTestCase {
    // MARK: - it_weakTimerWithTimeInterval:target:selector:userInfo:repeats:

    func testWeakTimerCallsTargetWithTheTimer() {
        let target = TimerProxyTestTarget()
        let timer = Timer.it_weakTimer(withTimeInterval: 1000,
                                       target: target,
                                       selector: #selector(TimerProxyTestTarget.timerProxyTestFired(_:)),
                                       userInfo: nil,
                                       repeats: true)
        defer { timer.invalidate() }
        timer.fire()
        XCTAssertEqual(target.timersReceived.count, 1)
        XCTAssertTrue(target.timersReceived.first === timer)
    }

    func testWeakTimerCallsSelectorThatTakesNoArgument() {
        let target = TimerProxyTestTarget()
        let timer = Timer.it_weakTimer(withTimeInterval: 1000,
                                       target: target,
                                       selector: #selector(TimerProxyTestTarget.timerProxyTestFiredWithoutArgument),
                                       userInfo: nil,
                                       repeats: true)
        defer { timer.invalidate() }
        timer.fire()
        timer.fire()
        XCTAssertEqual(target.callsWithoutArgument, 2)
    }

    func testWeakTimerKeepsUserInfoIntervalAndRepeats() {
        let target = TimerProxyTestTarget()
        let userInfo = NSObject()
        let repeating = Timer.it_weakTimer(withTimeInterval: 1000,
                                           target: target,
                                           selector: #selector(TimerProxyTestTarget.timerProxyTestFired(_:)),
                                           userInfo: userInfo,
                                           repeats: true)
        defer { repeating.invalidate() }
        XCTAssertTrue(repeating.userInfo as AnyObject === userInfo)
        XCTAssertEqual(repeating.timeInterval, 1000)
        XCTAssertTrue(repeating.isValid)

        // A timer that does not repeat reports an interval of zero.
        let once = Timer.it_weakTimer(withTimeInterval: 1000,
                                      target: target,
                                      selector: #selector(TimerProxyTestTarget.timerProxyTestFired(_:)),
                                      userInfo: nil,
                                      repeats: false)
        defer { once.invalidate() }
        XCTAssertNil(once.userInfo)
        XCTAssertEqual(once.timeInterval, 0)
    }

    func testWeakTimerDoesNotKeepItsTargetAlive() {
        weak var weakTarget: TimerProxyTestTarget?
        var timer: Timer?
        autoreleasepool {
            let target = TimerProxyTestTarget()
            weakTarget = target
            timer = Timer.it_weakTimer(withTimeInterval: 1000,
                                       target: target,
                                       selector: #selector(TimerProxyTestTarget.timerProxyTestFired(_:)),
                                       userInfo: nil,
                                       repeats: true)
        }
        defer { timer?.invalidate() }
        XCTAssertNil(weakTarget)
        XCTAssertEqual(timer?.isValid, true)
    }

    // MARK: - it_scheduledWeakTimerWithTimeInterval:target:selector:userInfo:repeats:

    func testScheduledWeakTimerCallsTargetWithTheTimer() {
        let target = TimerProxyTestTarget()
        let timer = Timer.it_scheduledWeakTimer(withTimeInterval: 1000,
                                                target: target,
                                                selector: #selector(TimerProxyTestTarget.timerProxyTestFired(_:)),
                                                userInfo: nil,
                                                repeats: true)
        defer { timer.invalidate() }
        timer.fire()
        XCTAssertEqual(target.timersReceived.count, 1)
        XCTAssertTrue(target.timersReceived.first === timer)
    }

    func testScheduledWeakTimerKeepsUserInfoIntervalAndRepeats() {
        let target = TimerProxyTestTarget()
        let userInfo = NSObject()
        let repeating = Timer.it_scheduledWeakTimer(withTimeInterval: 1000,
                                                    target: target,
                                                    selector: #selector(TimerProxyTestTarget.timerProxyTestFired(_:)),
                                                    userInfo: userInfo,
                                                    repeats: true)
        defer { repeating.invalidate() }
        XCTAssertTrue(repeating.userInfo as AnyObject === userInfo)
        XCTAssertEqual(repeating.timeInterval, 1000)

        let once = Timer.it_scheduledWeakTimer(withTimeInterval: 1000,
                                               target: target,
                                               selector: #selector(TimerProxyTestTarget.timerProxyTestFired(_:)),
                                               userInfo: nil,
                                               repeats: false)
        defer { once.invalidate() }
        XCTAssertNil(once.userInfo)
        XCTAssertEqual(once.timeInterval, 0)
    }

    func testScheduledWeakTimerDoesNotKeepItsTargetAlive() {
        weak var weakTarget: TimerProxyTestTarget?
        var timer: Timer?
        autoreleasepool {
            let target = TimerProxyTestTarget()
            weakTarget = target
            timer = Timer.it_scheduledWeakTimer(withTimeInterval: 1000,
                                                target: target,
                                                selector: #selector(TimerProxyTestTarget.timerProxyTestFired(_:)),
                                                userInfo: nil,
                                                repeats: true)
        }
        defer { timer?.invalidate() }
        XCTAssertNil(weakTarget)
    }

    func testScheduledWeakTimerIsScheduledOnTheCurrentRunLoop() {
        let target = TimerProxyTestTarget()
        let fired = expectation(description: "The timer fired from the run loop")
        target.onFire = { fired.fulfill() }
        let timer = Timer.it_scheduledWeakTimer(withTimeInterval: 0,
                                                target: target,
                                                selector: #selector(TimerProxyTestTarget.timerProxyTestFired(_:)),
                                                userInfo: nil,
                                                repeats: false)
        defer { timer.invalidate() }
        wait(for: [fired], timeout: 10)
    }

    // MARK: - Firing after the target is gone

    func testFiringAfterTargetIsGoneInvalidatesTheTimer() {
        var timer: Timer?
        autoreleasepool {
            let target = TimerProxyTestTarget()
            timer = Timer.it_weakTimer(withTimeInterval: 1000,
                                       target: target,
                                       selector: #selector(TimerProxyTestTarget.timerProxyTestFired(_:)),
                                       userInfo: nil,
                                       repeats: true)
        }
        defer { timer?.invalidate() }
        XCTAssertEqual(timer?.isValid, true)
        timer?.fire()
        XCTAssertEqual(timer?.isValid, false)
    }

    func testFiringAfterTargetIsGoneLogsTheSelector() {
        var timer: Timer?
        autoreleasepool {
            let target = TimerProxyTestTarget()
            timer = Timer.it_scheduledWeakTimer(withTimeInterval: 1000,
                                                target: target,
                                                selector: #selector(TimerProxyTestTarget.timerProxyTestFiredWithoutArgument),
                                                userInfo: nil,
                                                repeats: true)
        }
        defer { timer?.invalidate() }
        timer?.fire()
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertTrue(log.contains("Automatically invalidate timer for selector timerProxyTestFiredWithoutArgument"), log)
    }

    // MARK: - it_scheduledTimerWithTimeInterval:repeats:block:

    func testBlockTimerCallsBlockWithTheTimer() {
        var received = [Timer]()
        let timer = Timer.it_scheduledTimer(withTimeInterval: 1000, repeats: true) { received.append($0) }
        defer { timer.invalidate() }
        timer.fire()
        timer.fire()
        XCTAssertEqual(received.count, 2)
        XCTAssertTrue(received.allSatisfy { $0 === timer })
    }

    // A caller may read the timer's userInfo, which holds the block.
    func testBlockTimerKeepsTheBlockInUserInfo() throws {
        let timer = Timer.it_scheduledTimer(withTimeInterval: 1000, repeats: true) { _ in }
        defer { timer.invalidate() }
        let blockClass: AnyClass = try XCTUnwrap(NSClassFromString("NSBlock"))
        let userInfo = try XCTUnwrap(timer.userInfo as? NSObject)
        XCTAssertTrue(userInfo.isKind(of: blockClass), "\(type(of: userInfo))")
    }

    func testBlockTimerRepeatsAsAsked() {
        let repeating = Timer.it_scheduledTimer(withTimeInterval: 1000, repeats: true) { _ in }
        defer { repeating.invalidate() }
        XCTAssertEqual(repeating.timeInterval, 1000)

        let once = Timer.it_scheduledTimer(withTimeInterval: 1000, repeats: false) { _ in }
        defer { once.invalidate() }
        XCTAssertEqual(once.timeInterval, 0)
    }

    func testBlockTimerIsScheduledOnTheCurrentRunLoop() {
        let fired = expectation(description: "The block ran from the run loop")
        let timer = Timer.it_scheduledTimer(withTimeInterval: 0, repeats: false) { _ in fired.fulfill() }
        defer { timer.invalidate() }
        wait(for: [fired], timeout: 10)
    }

    // MARK: - iTermTimerProxy's description, which debug logs show

    // Makes a proxy, which is private to the file that defines it, by its class name, and
    // gives it a selector. A proxy made by a factory method always has a selector or a block.
    private func makeProxy() throws -> NSObject {
        let proxyClass = try XCTUnwrap(NSClassFromString("iTermTimerProxy") as? NSObject.Type)
        let proxy = proxyClass.init()
        (proxy as AnyObject).setSelector?(#selector(TimerProxyTestTarget.timerProxyTestFired(_:)))
        return proxy
    }

    func testProxyDescriptionWithNoTargetOrTimer() throws {
        let proxy = try makeProxy()
        XCTAssertEqual(proxy.description,
                       "<iTermTimerProxy: \(proxy.it_addressString) target=(null) selector=timerProxyTestFired: timer=nil>")
    }

    func testProxyDescriptionWithTargetAndRepeatingTimer() throws {
        let proxy = try makeProxy()
        let target = TimerProxyTestTarget()
        let timer = Timer(timeInterval: 1000, repeats: true) { _ in }
        defer { timer.invalidate() }
        proxy.perform(NSSelectorFromString("setTarget:"), with: target)
        proxy.perform(NSSelectorFromString("setTimer:"), with: timer)

        let secondsFromNow = try assertDescription(
            of: proxy,
            prefix: "<iTermTimerProxy: \(proxy.it_addressString) target=the test target selector=timerProxyTestFired: " +
                "timer=<\(NSStringFromClass(type(of: timer))): \(timer.it_addressString) interval=1000 repeats=yes nextFireDate=",
            suffix: " seconds from now valid=yes>>")
        XCTAssertGreaterThan(secondsFromNow, 0)
        XCTAssertLessThanOrEqual(secondsFromNow, 1000)
    }

    func testProxyDescriptionWithInvalidTimerThatDoesNotRepeat() throws {
        let proxy = try makeProxy()
        let timer = Timer(timeInterval: 1000, repeats: false) { _ in }
        timer.invalidate()
        proxy.perform(NSSelectorFromString("setTimer:"), with: timer)

        _ = try assertDescription(
            of: proxy,
            prefix: "<iTermTimerProxy: \(proxy.it_addressString) target=(null) selector=timerProxyTestFired: " +
                "timer=<\(NSStringFromClass(type(of: timer))): \(timer.it_addressString) interval=0 repeats=no nextFireDate=",
            suffix: " seconds from now valid=no>>")
    }

    // Checks that the description is the prefix, a number, and the suffix, and returns the
    // number, which is the time until the timer's next fire date and so changes as time passes.
    private func assertDescription(of proxy: NSObject, prefix: String, suffix: String) throws -> Double {
        let description = proxy.description
        XCTAssertTrue(description.hasPrefix(prefix), "\(description) does not start with \(prefix)")
        XCTAssertTrue(description.hasSuffix(suffix), "\(description) does not end with \(suffix)")
        guard description.hasPrefix(prefix), description.hasSuffix(suffix) else {
            throw DescriptionMismatch()
        }
        let number = description.dropFirst(prefix.count).dropLast(suffix.count)
        return try XCTUnwrap(Double(String(number)), "Not a number: \(number)")
    }
}
