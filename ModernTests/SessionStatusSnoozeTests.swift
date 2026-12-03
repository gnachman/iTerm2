//
//  SessionStatusSnoozeTests.swift
//  ModernTests
//
//  Snooze is shared: the session status tool and the tab bar both read and
//  set it through SessionStatusController.
//

import XCTest
@testable import iTerm2SharedARC

final class SessionStatusSnoozeTests: XCTestCase {
    private let controller = SessionStatusController.instance
    private var statuses = [iTermSessionTabStatus]()

    private var clock = Date(timeIntervalSinceReferenceDate: 1_000_000)

    override func setUp() {
        super.setUp()
        controller.now = { [unowned self] in self.clock }
    }

    override func tearDown() {
        controller.now = { Date() }
        for status in statuses {
            status.clear()
        }
        statuses.removeAll()
        super.tearDown()
    }

    private func set(_ text: String, on status: iTermSessionTabStatus) {
        let update = VT100TabStatusUpdate()
        update.statusPresence = .set
        update.status = text
        _ = status.apply(update)
    }

    // A session with a status, tracked by the controller.
    private func makeSession(_ text: String = "Working") -> iTermSessionTabStatus {
        let status = iTermSessionTabStatus(sessionID: UUID().uuidString)
        statuses.append(status)
        set(text, on: status)
        XCTAssertNotNil(controller.statuses[status.sessionID], "precondition")
        return status
    }

    private var wokenByStatusChange = [Bool]()

    private func snoozeNotifications(during body: () -> Void) -> [Set<String>] {
        var received = [Set<String>]()
        let token = NotificationCenter.default.addObserver(
            forName: SessionStatusController.snoozeDidChangeNotification,
            object: controller,
            queue: nil) { [weak self] notification in
                received.append(notification.userInfo?[SessionStatusController.sessionIDsKey] as? Set<String> ?? [])
                self?.wokenByStatusChange.append(notification.userInfo?[SessionStatusController.wokenByStatusChangeKey] as? Bool ?? false)
            }
        defer {
            NotificationCenter.default.removeObserver(token)
        }
        body()
        return received
    }

    func testSnoozeAndUnsnooze() {
        let status = makeSession()
        XCTAssertFalse(controller.isSnoozed(sessionID: status.sessionID))
        controller.setSnoozed(true, sessionIDs: [status.sessionID])
        XCTAssertTrue(controller.isSnoozed(sessionID: status.sessionID))
        controller.setSnoozed(false, sessionIDs: [status.sessionID])
        XCTAssertFalse(controller.isSnoozed(sessionID: status.sessionID))
    }

    func testChangesAreAnnounced() {
        let a = makeSession()
        let b = makeSession()
        let received = snoozeNotifications {
            controller.setSnoozed(true, sessionIDs: [a.sessionID, b.sessionID])
            // Already snoozed: nothing changes, so nothing is announced.
            controller.setSnoozed(true, sessionIDs: [a.sessionID])
        }
        XCTAssertEqual(received, [[a.sessionID, b.sessionID]])
    }

    // A session with no status has nothing to snooze, and nothing would ever
    // wake it.
    func testSessionWithoutStatusCannotBeSnoozed() {
        let id = UUID().uuidString
        let received = snoozeNotifications {
            controller.setSnoozed(true, sessionIDs: [id])
        }
        XCTAssertFalse(controller.isSnoozed(sessionID: id))
        XCTAssertEqual(received, [])
    }

    // The next status change wakes it. Observers of the statuses already see
    // it awake when they hear about the change.
    func testStatusChangeUnsnoozes() {
        let status = makeSession()
        controller.setSnoozed(true, sessionIDs: [status.sessionID])
        var snoozedWhenObserved: Bool?
        var token: NotifyingDictionaryObserverToken? = controller.addObserver { [controller] key, _, _ in
            if key == status.sessionID {
                snoozedWhenObserved = controller.isSnoozed(sessionID: key)
            }
        }
        let received = snoozeNotifications {
            set("Waiting", on: status)
        }
        // Releasing the token removes the observer.
        withExtendedLifetime(token) {}
        token = nil
        XCTAssertFalse(controller.isSnoozed(sessionID: status.sessionID))
        XCTAssertEqual(snoozedWhenObserved, false)
        XCTAssertEqual(received, [[status.sessionID]])
        // The status tool applies status changes after a short delay, and
        // leaves this wake to that update rather than redrawing twice.
        XCTAssertEqual(wokenByStatusChange, [true])
    }

    func testUserSnoozeIsNotAStatusChange() {
        let status = makeSession()
        _ = snoozeNotifications {
            controller.setSnoozed(true, sessionIDs: [status.sessionID])
            controller.setSnoozed(false, sessionIDs: [status.sessionID])
        }
        XCTAssertEqual(wokenByStatusChange, [false, false])
    }

    func testRemovingTheStatusUnsnoozes() {
        let status = makeSession()
        controller.setSnoozed(true, sessionIDs: [status.sessionID])
        status.clear()
        XCTAssertFalse(controller.isSnoozed(sessionID: status.sessionID))
        // A status that comes back starts awake.
        set("Working", on: status)
        XCTAssertFalse(controller.isSnoozed(sessionID: status.sessionID))
    }

    // MARK: - Timed snooze

    func testTimedSnoozeWakesWhenTheTimeIsUp() {
        let status = makeSession()
        controller.snooze(sessionIDs: [status.sessionID], until: clock.addingTimeInterval(60 * 60))
        XCTAssertTrue(controller.isSnoozed(sessionID: status.sessionID))
        XCTAssertEqual(controller.snoozeDeadline(sessionIDs: [status.sessionID]),
                       clock.addingTimeInterval(60 * 60))

        // Not yet.
        clock = clock.addingTimeInterval(59 * 60)
        let early = snoozeNotifications {
            controller.wakeExpiredSnoozes()
        }
        XCTAssertEqual(early, [])
        XCTAssertTrue(controller.isSnoozed(sessionID: status.sessionID))

        clock = clock.addingTimeInterval(60)
        let received = snoozeNotifications {
            controller.wakeExpiredSnoozes()
        }
        XCTAssertFalse(controller.isSnoozed(sessionID: status.sessionID))
        XCTAssertNil(controller.snoozeDeadline(sessionIDs: [status.sessionID]))
        XCTAssertEqual(received, [[status.sessionID]])
        // Nothing else will update observers, so they must redraw.
        XCTAssertEqual(wokenByStatusChange, [false])
    }

    // Like an indefinite snooze, a status change is news and wakes it early.
    func testStatusChangeEndsTimedSnoozeEarly() {
        let status = makeSession()
        controller.snooze(sessionIDs: [status.sessionID], until: clock.addingTimeInterval(60 * 60))
        set("Waiting", on: status)
        XCTAssertFalse(controller.isSnoozed(sessionID: status.sessionID))
        XCTAssertNil(controller.snoozeDeadline(sessionIDs: [status.sessionID]))

        // A later indefinite snooze isn't cut short by the old deadline.
        controller.setSnoozed(true, sessionIDs: [status.sessionID])
        clock = clock.addingTimeInterval(2 * 60 * 60)
        controller.wakeExpiredSnoozes()
        XCTAssertTrue(controller.isSnoozed(sessionID: status.sessionID))
    }

    func testUnsnoozeClearsDeadline() {
        let status = makeSession()
        controller.snooze(sessionIDs: [status.sessionID], until: clock.addingTimeInterval(60))
        controller.setSnoozed(false, sessionIDs: [status.sessionID])
        XCTAssertFalse(controller.isSnoozed(sessionID: status.sessionID))
        XCTAssertNil(controller.snoozeDeadline(sessionIDs: [status.sessionID]))
    }

    // Choosing another duration for a snoozed session replaces its deadline,
    // and observers hear about it so they can show the new time.
    func testResnoozingChangesTheDeadline() {
        let status = makeSession()
        controller.snooze(sessionIDs: [status.sessionID], until: clock.addingTimeInterval(60))
        let received = snoozeNotifications {
            controller.snooze(sessionIDs: [status.sessionID], until: clock.addingTimeInterval(4 * 60 * 60))
        }
        XCTAssertEqual(received, [[status.sessionID]])
        XCTAssertEqual(controller.snoozeDeadline(sessionIDs: [status.sessionID]),
                       clock.addingTimeInterval(4 * 60 * 60))

        // Snoozing until the status changes drops the deadline.
        controller.setSnoozed(true, sessionIDs: [status.sessionID])
        XCTAssertTrue(controller.isSnoozed(sessionID: status.sessionID))
        XCTAssertNil(controller.snoozeDeadline(sessionIDs: [status.sessionID]))
    }

    // A group of sessions stops reading as snoozed when its first member
    // wakes, so its deadline is the earliest one.
    func testGroupDeadlineIsTheEarliest() {
        let a = makeSession()
        let b = makeSession()
        let c = makeSession()
        controller.snooze(sessionIDs: [a.sessionID], until: clock.addingTimeInterval(60 * 60))
        controller.snooze(sessionIDs: [b.sessionID], until: clock.addingTimeInterval(15 * 60))
        controller.setSnoozed(true, sessionIDs: [c.sessionID])
        XCTAssertEqual(controller.snoozeDeadline(sessionIDs: [a.sessionID, b.sessionID, c.sessionID]),
                       clock.addingTimeInterval(15 * 60))
        // Only indefinite snoozes: no deadline.
        XCTAssertNil(controller.snoozeDeadline(sessionIDs: [c.sessionID]))
        // Not all snoozed: no deadline.
        let d = makeSession()
        XCTAssertNil(controller.snoozeDeadline(sessionIDs: [a.sessionID, d.sessionID]))
    }

    // MARK: - Snooze menu

    private func perform(_ item: NSMenuItem) {
        _ = (item.target as? NSObject)?.perform(item.action, with: item)
    }

    func testSnoozeMenu() {
        let status = makeSession()
        let item = SnoozeMenu.item(title: "Snooze", sessionIDs: [status.sessionID])
        XCTAssertEqual(item.state, .off)
        let awake = try! XCTUnwrap(item.submenu)
        // Until Status Changes, five durations, and Custom. Nothing to
        // un-snooze.
        XCTAssertEqual(awake.items.count, 7)
        XCTAssertTrue(awake.items.allSatisfy { $0.isEnabled && $0.state == .off })

        // For 1 Hour
        perform(awake.items[3])
        XCTAssertEqual(controller.snoozeDeadline(sessionIDs: [status.sessionID]),
                       clock.addingTimeInterval(60 * 60))

        let timed = SnoozeMenu.item(title: "Snooze", sessionIDs: [status.sessionID])
        XCTAssertEqual(timed.state, .on)
        let timedMenu = try! XCTUnwrap(timed.submenu)
        // Plus a separator, the end time, and Un-snooze.
        XCTAssertEqual(timedMenu.items.count, 10)
        XCTAssertEqual(timedMenu.items[0].state, .off)
        XCTAssertFalse(timedMenu.items[8].isEnabled)

        // Until Status Changes
        perform(timedMenu.items[0])
        XCTAssertTrue(controller.isSnoozed(sessionID: status.sessionID))
        XCTAssertNil(controller.snoozeDeadline(sessionIDs: [status.sessionID]))
        let indefinite = try! XCTUnwrap(SnoozeMenu.item(title: "Snooze", sessionIDs: [status.sessionID]).submenu)
        XCTAssertEqual(indefinite.items[0].state, .on)
        // No end time to show.
        XCTAssertEqual(indefinite.items.count, 9)

        // Un-snooze
        perform(indefinite.items[8])
        XCTAssertFalse(controller.isSnoozed(sessionID: status.sessionID))
    }

    // MARK: - Custom duration

    func testCustomDurationInterval() {
        XCTAssertEqual(SnoozeDurationPrompt.interval(hours: 1, minutes: 30), 90 * 60)
        XCTAssertEqual(SnoozeDurationPrompt.interval(hours: 0, minutes: 5), 5 * 60)
        XCTAssertEqual(SnoozeDurationPrompt.interval(hours: 168, minutes: 59), (168 * 60 + 59) * 60)
        // No time at all, or out of range.
        XCTAssertNil(SnoozeDurationPrompt.interval(hours: 0, minutes: 0))
        XCTAssertNil(SnoozeDurationPrompt.interval(hours: -1, minutes: 30))
        XCTAssertNil(SnoozeDurationPrompt.interval(hours: 1, minutes: 60))
        XCTAssertNil(SnoozeDurationPrompt.interval(hours: 169, minutes: 0))
    }

    func testCustomDurationFieldValues() {
        XCTAssertTrue(SnoozeDurationPrompt.fieldValues(totalMinutes: 90) == (1, 30))
        XCTAssertTrue(SnoozeDurationPrompt.fieldValues(totalMinutes: 0) == (0, 1))
        XCTAssertTrue(SnoozeDurationPrompt.fieldValues(totalMinutes: 100_000) == (168, 59))
    }

    // MARK: - Saving in arrangements

    // Simulates what a restore does: the status comes back first, which is
    // announced like any change, and then the snooze is restored.
    private func restore(_ saved: NSDictionary?, statusText: String = "Working") -> iTermSessionTabStatus {
        let restored = makeSession(statusText)
        if let saved {
            controller.restoreSnooze(fromArrangement: saved, sessionID: restored.sessionID)
        }
        return restored
    }

    func testAwakeSessionSavesNoSnooze() {
        let status = makeSession()
        XCTAssertNil(controller.snoozeArrangement(sessionID: status.sessionID))
    }

    func testTimedSnoozeSurvivesRestore() {
        let status = makeSession()
        let deadline = clock.addingTimeInterval(60 * 60)
        controller.snooze(sessionIDs: [status.sessionID], until: deadline)
        let saved = controller.snoozeArrangement(sessionID: status.sessionID)
        XCTAssertNotNil(saved)

        // Relaunch ten minutes later.
        clock = clock.addingTimeInterval(10 * 60)
        let restored = restore(saved)
        XCTAssertTrue(controller.isSnoozed(sessionID: restored.sessionID))
        XCTAssertEqual(controller.snoozeDeadline(sessionIDs: [restored.sessionID]), deadline)

        // It still wakes on time.
        clock = deadline
        controller.wakeExpiredSnoozes()
        XCTAssertFalse(controller.isSnoozed(sessionID: restored.sessionID))
    }

    func testIndefiniteSnoozeSurvivesRestore() {
        let status = makeSession()
        controller.setSnoozed(true, sessionIDs: [status.sessionID])
        let restored = restore(controller.snoozeArrangement(sessionID: status.sessionID))
        XCTAssertTrue(controller.isSnoozed(sessionID: restored.sessionID))
        XCTAssertNil(controller.snoozeDeadline(sessionIDs: [restored.sessionID]))
        // And still wakes on the next status change.
        set("Waiting", on: restored)
        XCTAssertFalse(controller.isSnoozed(sessionID: restored.sessionID))
    }

    // The time ran out while the app wasn't running.
    func testExpiredSnoozeRestoresAwake() {
        let status = makeSession()
        controller.snooze(sessionIDs: [status.sessionID], until: clock.addingTimeInterval(60))
        let saved = controller.snoozeArrangement(sessionID: status.sessionID)
        clock = clock.addingTimeInterval(60)
        let restored = restore(saved)
        XCTAssertFalse(controller.isSnoozed(sessionID: restored.sessionID))
    }

    // A restored snooze needs a status to sleep through.
    func testSnoozeWithoutStatusIsNotRestored() {
        let status = makeSession()
        controller.setSnoozed(true, sessionIDs: [status.sessionID])
        let saved = try! XCTUnwrap(controller.snoozeArrangement(sessionID: status.sessionID))
        let id = UUID().uuidString
        controller.restoreSnooze(fromArrangement: saved, sessionID: id)
        XCTAssertFalse(controller.isSnoozed(sessionID: id))
    }

    // Arrangements are property lists, possibly from another version.
    func testSavedSnoozeIsAPropertyList() throws {
        let status = makeSession()
        controller.snooze(sessionIDs: [status.sessionID], until: clock.addingTimeInterval(60))
        let saved = try XCTUnwrap(controller.snoozeArrangement(sessionID: status.sessionID))
        XCTAssertTrue(PropertyListSerialization.propertyList(saved, isValidFor: .binary))
        // Unrecognized values restore nothing rather than crashing.
        let restored = restore(["Deadline": "tomorrow"])
        XCTAssertFalse(controller.isSnoozed(sessionID: restored.sessionID))
    }
}
