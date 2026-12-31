//
//  CPUUtilizationRouterTests.swift
//  ModernTests
//
//  Tests of iTermCPUUtilization, the per-session object that forwards CPU
//  utilization samples from a source publisher to the session's status bar
//  components. The tests feed values through a plain iTermPublisher, so they
//  do not depend on the machine.
//

import XCTest
@testable import iTerm2SharedARC

// Counts the times a publisher tells its delegate that it went from having
// no subscribers to having some, or back.
private final class SubscriberCountObserver: NSObject, iTermPublisherDelegate {
    var changes = 0

    func publisherDidChangeNumber(ofSubscribers publisher: iTermPublisher<AnyObject>) {
        changes += 1
    }
}

final class CPUUtilizationRouterTests: XCTestCase {
    private var sessionIDs = [String]()

    override func tearDown() {
        for sessionID in sessionIDs {
            iTermCPUUtilization.setInstance(nil, forSessionID: sessionID)
        }
        sessionIDs.removeAll()
        super.tearDown()
    }

    // A session ID no other test uses. The registry entry for it is removed
    // in tearDown.
    private func makeSessionID() -> String {
        let sessionID = "cpu-utilization-test-" + UUID().uuidString
        sessionIDs.append(sessionID)
        return sessionID
    }

    func testInitWithPublisherKeepsThePublisher() {
        let source = iTermPublisher<NSNumber>(capacity: 5)
        let utilization = iTermCPUUtilization(publisher: source)
        XCTAssertTrue(utilization.publisher === source)
    }

    func testInitUsesTheLocalPublisher() {
        let utilization = iTermCPUUtilization()
        XCTAssertTrue(utilization.publisher === iTermLocalCPUUtilizationPublisher.sharedInstance())
    }

    func testSamplesAreTheSourcesHistory() {
        let source = iTermPublisher<NSNumber>(capacity: 5)
        let utilization = iTermCPUUtilization(publisher: source)
        XCTAssertEqual(utilization.samples, [])
        source.publish(NSNumber(value: 0.25))
        source.publish(NSNumber(value: 0.5))
        XCTAssertEqual(utilization.samples, [NSNumber(value: 0.25), NSNumber(value: 0.5)])
    }

    func testSubscriberReceivesEachValueTheSourcePublishes() {
        let source = iTermPublisher<NSNumber>(capacity: 5)
        let utilization = iTermCPUUtilization(publisher: source)
        let subscriber = NSObject()
        var values = [Double]()
        utilization.addSubscriber(subscriber) { values.append($0) }
        XCTAssertEqual(values, [])
        source.publish(NSNumber(value: 0.25))
        source.publish(NSNumber(value: 0.75))
        XCTAssertEqual(values, [0.25, 0.75])
        withExtendedLifetime(subscriber) {}
    }

    func testNewSubscriberGetsTheSourcesLastValueAtOnce() {
        let source = iTermPublisher<NSNumber>(capacity: 5)
        source.publish(NSNumber(value: 0.125))
        source.publish(NSNumber(value: 0.375))
        let utilization = iTermCPUUtilization(publisher: source)
        let subscriber = NSObject()
        var values = [Double]()
        utilization.addSubscriber(subscriber) { values.append($0) }
        XCTAssertEqual(values, [0.375])
        withExtendedLifetime(subscriber) {}
    }

    func testReplacingThePublisherSwitchesTheSource() {
        let first = iTermPublisher<NSNumber>(capacity: 5)
        let second = iTermPublisher<NSNumber>(capacity: 5)
        let utilization = iTermCPUUtilization(publisher: first)
        let subscriber = NSObject()
        var values = [Double]()
        utilization.addSubscriber(subscriber) { values.append($0) }

        second.publish(NSNumber(value: 0.5))
        utilization.publisher = second
        XCTAssertTrue(utilization.publisher === second)
        XCTAssertEqual(utilization.samples, [NSNumber(value: 0.5)])

        first.publish(NSNumber(value: 0.25))
        second.publish(NSNumber(value: 0.75))
        XCTAssertEqual(values, [0.75])
        withExtendedLifetime(subscriber) {}
    }

    func testReplacingThePublisherUnsubscribesFromTheOldOne() {
        let first = iTermPublisher<NSNumber>(capacity: 5)
        let utilization = iTermCPUUtilization(publisher: first)
        XCTAssertTrue(first.hasAnySubscribers)
        utilization.publisher = iTermPublisher<NSNumber>(capacity: 5)
        XCTAssertFalse(first.hasAnySubscribers)
    }

    // Setting the publisher it already has neither unsubscribes nor
    // subscribes again, so the publisher's subscriber count never passes
    // through zero.
    func testSettingTheSamePublisherChangesNothing() {
        let source = iTermPublisher<NSNumber>(capacity: 5)
        let observer = SubscriberCountObserver()
        source.delegate = observer
        let utilization = iTermCPUUtilization(publisher: source)
        XCTAssertEqual(observer.changes, 1)
        utilization.publisher = source
        XCTAssertEqual(observer.changes, 1)
        XCTAssertTrue(source.hasAnySubscribers)
    }

    func testNilSessionIDHasNoInstanceAndCreatesNone() {
        XCTAssertNil(iTermCPUUtilization.instance(forSessionID: nil))
        XCTAssertNil(iTermCPUUtilization.instance(forSessionID: nil))
    }

    func testFirstRequestCreatesAnInstanceOnTheLocalPublisher() {
        let sessionID = makeSessionID()
        let instance = iTermCPUUtilization.instance(forSessionID: sessionID)
        XCTAssertNotNil(instance)
        XCTAssertTrue(instance?.publisher === iTermLocalCPUUtilizationPublisher.sharedInstance())
    }

    func testLaterRequestsReturnTheSameInstance() {
        let sessionID = makeSessionID()
        let first = iTermCPUUtilization.instance(forSessionID: sessionID)
        let second = iTermCPUUtilization.instance(forSessionID: sessionID)
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second)
    }

    func testEachSessionHasItsOwnInstance() {
        let first = iTermCPUUtilization.instance(forSessionID: makeSessionID())
        let second = iTermCPUUtilization.instance(forSessionID: makeSessionID())
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        XCTAssertFalse(first === second)
    }

    func testSetInstanceRegistersTheInstance() {
        let sessionID = makeSessionID()
        let instance = iTermCPUUtilization(publisher: iTermPublisher<NSNumber>(capacity: 5))
        iTermCPUUtilization.setInstance(instance, forSessionID: sessionID)
        XCTAssertTrue(iTermCPUUtilization.instance(forSessionID: sessionID) === instance)
    }

    func testSetInstanceReplacesTheRegisteredInstance() {
        let sessionID = makeSessionID()
        let original = iTermCPUUtilization.instance(forSessionID: sessionID)
        let replacement = iTermCPUUtilization(publisher: iTermPublisher<NSNumber>(capacity: 5))
        iTermCPUUtilization.setInstance(replacement, forSessionID: sessionID)
        let found = iTermCPUUtilization.instance(forSessionID: sessionID)
        XCTAssertTrue(found === replacement)
        XCTAssertFalse(found === original)
    }

    // Setting nil removes the session's instance, so the next request makes
    // a new one, and the registry no longer keeps the old one alive.
    func testSetNilRemovesTheInstance() {
        let sessionID = makeSessionID()
        weak var weakOriginal: iTermCPUUtilization?
        autoreleasepool {
            let original = iTermCPUUtilization(publisher: iTermPublisher<NSNumber>(capacity: 5))
            weakOriginal = original
            iTermCPUUtilization.setInstance(original, forSessionID: sessionID)
            iTermCPUUtilization.setInstance(nil, forSessionID: sessionID)
        }
        XCTAssertNil(weakOriginal)
        let fresh = iTermCPUUtilization.instance(forSessionID: sessionID)
        XCTAssertNotNil(fresh)
        XCTAssertTrue(fresh?.publisher === iTermLocalCPUUtilizationPublisher.sharedInstance())
    }
}
