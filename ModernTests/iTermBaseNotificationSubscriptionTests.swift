//
//  iTermBaseNotificationSubscriptionTests.swift
//  ModernTests
//
//  Tests for how iTermBaseNotification keeps an owner's subscriptions. Each
//  subscription lasts as long as its owner, and one owner may hold any number
//  of them, to different notification classes or to the same one.
//

import XCTest
@testable import iTerm2SharedARC

// Posts are delivered by the posting instance's class, so these two
// subclasses are two different notifications.
private class FirstTestNotification: iTermSetFindStringNotification {}
private class SecondTestNotification: iTermSetFindStringNotification {}

final class iTermBaseNotificationSubscriptionTests: XCTestCase {
    func testOwnerSubscribedToTwoNotificationClassesHearsBoth() {
        let owner = NSObject()
        var heardFirst = [String]()
        var heardSecond = [String]()
        FirstTestNotification.subscribe(owner) { heardFirst.append($0.string) }
        SecondTestNotification.subscribe(owner) { heardSecond.append($0.string) }

        FirstTestNotification(string: "one").post()
        SecondTestNotification(string: "two").post()

        XCTAssertEqual(heardFirst, ["one"])
        XCTAssertEqual(heardSecond, ["two"])
        withExtendedLifetime(owner) {}
    }

    func testOwnerSubscribedTwiceToOneNotificationClassRunsBothBlocks() {
        let owner = NSObject()
        var heard = [String]()
        FirstTestNotification.subscribe(owner) { heard.append("a:" + $0.string) }
        FirstTestNotification.subscribe(owner) { heard.append("b:" + $0.string) }

        FirstTestNotification(string: "x").post()

        XCTAssertEqual(heard.sorted(), ["a:x", "b:x"])
        withExtendedLifetime(owner) {}
    }

    // When the owner is deallocated, none of its subscriptions deliver again.
    func testNoSubscriptionDeliversAfterItsOwnerIsDeallocated() {
        var calls = 0
        weak var weakOwner: NSObject?
        autoreleasepool {
            let owner = NSObject()
            weakOwner = owner
            FirstTestNotification.subscribe(owner) { _ in calls += 1 }
            FirstTestNotification.subscribe(owner) { _ in calls += 1 }
            SecondTestNotification.subscribe(owner) { _ in calls += 1 }
        }
        XCTAssertNil(weakOwner)

        FirstTestNotification(string: "nobody").post()
        SecondTestNotification(string: "nobody").post()

        XCTAssertEqual(calls, 0)
    }

    // When the owner is deallocated, every one of its observers is removed
    // from the notification center. Each block captures a sentinel object,
    // which is kept alive by the block and so by the center's observer; the
    // sentinel can be freed only once that observer has been removed.
    func testEveryObserverIsRemovedWhenItsOwnerIsDeallocated() {
        weak var weakOwner: NSObject?
        weak var weakSentinel1: NSObject?
        weak var weakSentinel2: NSObject?
        weak var weakSentinel3: NSObject?
        autoreleasepool {
            let owner = NSObject()
            let sentinel1 = NSObject()
            let sentinel2 = NSObject()
            let sentinel3 = NSObject()
            weakOwner = owner
            weakSentinel1 = sentinel1
            weakSentinel2 = sentinel2
            weakSentinel3 = sentinel3
            FirstTestNotification.subscribe(owner) { _ in withExtendedLifetime(sentinel1) {} }
            FirstTestNotification.subscribe(owner) { _ in withExtendedLifetime(sentinel2) {} }
            SecondTestNotification.subscribe(owner) { _ in withExtendedLifetime(sentinel3) {} }
        }
        XCTAssertNil(weakOwner)
        XCTAssertNil(weakSentinel1)
        XCTAssertNil(weakSentinel2)
        XCTAssertNil(weakSentinel3)
    }

    // A block may subscribe its owner to another notification while it is
    // being delivered. The subscription being delivered stays in place.
    func testSubscribingDuringDeliveryKeepsTheDeliveringSubscription() {
        let owner = NSObject()
        var heardFirst = [String]()
        var heardSecond = [String]()
        var subscribedSecond = false
        FirstTestNotification.subscribe(owner) { notification in
            heardFirst.append(notification.string)
            if !subscribedSecond {
                subscribedSecond = true
                SecondTestNotification.subscribe(owner) { heardSecond.append($0.string) }
            }
        }

        FirstTestNotification(string: "one").post()
        FirstTestNotification(string: "two").post()
        SecondTestNotification(string: "three").post()

        XCTAssertEqual(heardFirst, ["one", "two"])
        XCTAssertEqual(heardSecond, ["three"])
        withExtendedLifetime(owner) {}
    }
}
