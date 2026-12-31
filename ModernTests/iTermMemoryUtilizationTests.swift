//
//  iTermMemoryUtilizationTests.swift
//  ModernTests
//
//  Tests of iTermMemoryUtilization, which samples the system's memory use
//  and publishes it as a fraction of physical memory. The tests use fresh
//  instances made with init(), so that the shared instance's timer and
//  history are left alone, and they check the published values only
//  against properties every real sample has, never against a particular
//  amount of memory.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermMemoryUtilizationTests: XCTestCase {
    // The private method the class's timer calls to take and publish one
    // sample. Calling it by its selector takes a sample without waiting for
    // the timer.
    private let updateSelector = NSSelectorFromString("update")

    // Runs the main queue until every block queued on it before this call
    // has run. A subscriber's deallocation reaches the publisher through a
    // block queued on the main queue.
    private func drainMainQueue() {
        let drained = expectation(description: "the main queue ran the blocks queued before this one")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        wait(for: [drained], timeout: 30)
    }

    // The host's page size, asked of the kernel in the same way the class
    // asks it.
    private func hostPageSize() -> Int64 {
        var size: vm_size_t = 0
        let host = mach_host_self()
        // SWIFT-MIGRATION-UNSAFE(system): host_page_size, a Mach call with no Swift equivalent, returns the size through a pointer.
        host_page_size(host, &size)
        mach_port_deallocate(mach_task_self_, host)
        return numericCast(size)
    }

    // The number of user references this task holds on its send right to
    // the host port. Each mach_host_self() call adds one, and
    // mach_port_deallocate() removes one.
    private func hostPortReferences(_ host: mach_port_t) -> Int {
        var references: mach_port_urefs_t = 0
        // SWIFT-MIGRATION-UNSAFE(system): mach_port_get_refs, a Mach call with no Swift equivalent, returns the count through a pointer.
        let status = mach_port_get_refs(mach_task_self_, host, MACH_PORT_RIGHT_SEND, &references)
        XCTAssertEqual(status, KERN_SUCCESS)
        return numericCast(references)
    }

    func testSharedInstanceIsOneObject() {
        let first = iTermMemoryUtilization.sharedInstance()
        let second = iTermMemoryUtilization.sharedInstance()
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second)
    }

    func testInitialCadenceIsOneSecond() {
        XCTAssertEqual(iTermMemoryUtilization().cadence, 1)
    }

    func testAvailableMemoryIsPhysicalMemory() {
        let physicalMemory: Int64 = numericCast(ProcessInfo.processInfo.physicalMemory)
        XCTAssertEqual(iTermMemoryUtilization().availableMemory, physicalMemory)
    }

    func testFirstSubscriberGetsAFreshSampleImmediately() {
        let utilization = iTermMemoryUtilization()
        XCTAssertEqual(utilization.samples?.count, 0)
        let subscriber = NSObject()
        var values = [Double]()
        utilization.addSubscriber(subscriber) { values.append($0) }
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(utilization.samples?.count, 1)
        XCTAssertEqual(utilization.samples?.last?.doubleValue, values.first)
        withExtendedLifetime(subscriber) {}
    }

    func testLaterSubscriberGetsTheLastSampleWithoutANewOne() {
        let utilization = iTermMemoryUtilization()
        let first = NSObject()
        utilization.addSubscriber(first) { _ in }
        XCTAssertEqual(utilization.samples?.count, 1)
        let second = NSObject()
        var values = [Double]()
        utilization.addSubscriber(second) { values.append($0) }
        XCTAssertEqual(utilization.samples?.count, 1)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.first, utilization.samples?.last?.doubleValue)
        withExtendedLifetime([first, second]) {}
    }

    func testSubscriberReceivesEachPublishedSample() {
        let utilization = iTermMemoryUtilization()
        let subscriber = NSObject()
        var values = [Double]()
        utilization.addSubscriber(subscriber) { values.append($0) }
        utilization.perform(updateSelector)
        utilization.perform(updateSelector)
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(utilization.samples?.map { $0.doubleValue }, values)
        withExtendedLifetime(subscriber) {}
    }

    func testSamplesKeepTheLast120() {
        let utilization = iTermMemoryUtilization()
        for _ in 0..<130 {
            utilization.perform(updateSelector)
        }
        XCTAssertEqual(utilization.samples?.count, 120)
    }

    // The memory in use (anonymous, wired and compressed pages) can never
    // exceed physical memory, so the published fraction is at most one.
    func testPublishedFractionIsAtMostOne() {
        let utilization = iTermMemoryUtilization()
        utilization.perform(updateSelector)
        guard let fraction = utilization.samples?.last?.doubleValue else {
            XCTFail("No sample was published")
            return
        }
        XCTAssertGreaterThan(fraction, 0)
        XCTAssertLessThanOrEqual(fraction, 1)
    }

    // A running system always has far more than a thousandth of its
    // physical memory wired or in use. A fraction below that means pages
    // were counted as if they were bytes.
    func testPublishedFractionCountsBytesNotPages() {
        let utilization = iTermMemoryUtilization()
        utilization.perform(updateSelector)
        guard let fraction = utilization.samples?.last?.doubleValue else {
            XCTFail("No sample was published")
            return
        }
        XCTAssertGreaterThanOrEqual(fraction, 0.001)
    }

    // The memory in use is a number of pages times the page size, so the
    // fraction times physical memory is a whole number of pages. A double
    // holds the product exactly enough to round back to the byte count.
    func testPublishedUsageIsAWholeNumberOfPages() {
        let utilization = iTermMemoryUtilization()
        utilization.perform(updateSelector)
        guard let fraction = utilization.samples?.last?.doubleValue else {
            XCTFail("No sample was published")
            return
        }
        let bytes = (fraction * Double(utilization.availableMemory)).rounded()
        let pageSize = Double(hostPageSize())
        XCTAssertGreaterThan(pageSize, 0)
        XCTAssertGreaterThan(bytes, 0)
        XCTAssertEqual(bytes.truncatingRemainder(dividingBy: pageSize), 0,
                       "\(bytes) bytes is not a whole number of \(pageSize)-byte pages")
    }

    // The first revision of vm_statistics64 ends just before swapped_count,
    // 38 integers on both architectures. The class asks host_statistics64 for
    // that many, because kernels that support fewer revisions than the SDK's
    // structure log a warning when given more.
    func testHostStatisticsAsksForRevision1Only() {
        XCTAssertEqual(iTermMemoryUtilization.vmStatisticsRevision1Count, 38)
    }

    // Each sample gets a send right to the host port and must give it back.
    // A leak would add one user reference per sample.
    func testSamplingReturnsTheHostPort() {
        let utilization = iTermMemoryUtilization()
        let host = mach_host_self()
        defer {
            mach_port_deallocate(mach_task_self_, host)
        }
        let before = hostPortReferences(host)
        for _ in 0..<100 {
            utilization.perform(updateSelector)
        }
        let after = hostPortReferences(host)
        XCTAssertLessThan(after - before, 50, "The host port gained \(after - before) references over 100 samples")
    }

    // The repeating timer retains its target, so while someone subscribes
    // the instance stays alive even when nothing else holds it.
    func testTimerHoldsTheInstanceWhileSomeoneSubscribes() {
        weak var weakUtilization: iTermMemoryUtilization?
        var subscriber: NSObject? = NSObject()
        autoreleasepool {
            let utilization = iTermMemoryUtilization()
            weakUtilization = utilization
            if let subscriber {
                utilization.addSubscriber(subscriber) { _ in }
            }
        }
        XCTAssertNotNil(weakUtilization)

        subscriber = nil
        drainMainQueue()
    }

    // When the last subscriber is deallocated the timer is invalidated,
    // which releases the instance it retained. The test holds the instance
    // itself until then, so the instance can only be gone afterward if no
    // timer is left holding it.
    func testTimerIsInvalidatedWhenTheLastSubscriberGoes() {
        weak var weakUtilization: iTermMemoryUtilization?
        var utilization: iTermMemoryUtilization? = iTermMemoryUtilization()
        autoreleasepool {
            let subscriber = NSObject()
            utilization?.addSubscriber(subscriber) { _ in }
        }
        drainMainQueue()
        autoreleasepool {
            weakUtilization = utilization
            utilization = nil
        }
        autoreleasepool {
            XCTAssertNil(weakUtilization)
        }
    }

    // While someone subscribes, the timer takes and publishes a sample every
    // `cadence` seconds.
    func testTimerPublishesSamplesWhileSomeoneSubscribes() {
        let utilization = iTermMemoryUtilization()
        utilization.cadence = 0.05
        var subscriber: NSObject? = NSObject()
        let published = expectation(description: "the timer published a second sample")
        var count = 0
        if let subscriber {
            utilization.addSubscriber(subscriber) { _ in
                count += 1
                if count == 2 {
                    published.fulfill()
                }
            }
        }
        wait(for: [published], timeout: 30)

        subscriber = nil
        drainMainQueue()
    }
}
