//
//  iTermEventTapHelpersTests.swift
//  ModernTests
//
//  Bookkeeping the keyboard event taps need now that they aren't always filtering on the main
//  thread (issue 12645): which events the modifier remapper handled, and whether a flags-changed
//  event the app received was already reported to observers by the tap.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermRecentEventLogTests: XCTestCase {
    // Ticks and nanoseconds are the same unit, as on Intel.
    private let identity = iTermEventTimestampNormalizer(numer: 1, denom: 1, now: { 0 })

    private func keyEvent(_ keyCode: CGKeyCode, down: Bool, timestamp: CGEventTimestamp) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down)!
        event.timestamp = timestamp
        return event
    }

    private func flagsChanged(_ keyCode: CGKeyCode, flags: CGEventFlags, timestamp: CGEventTimestamp) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true)!
        event.type = .flagsChanged
        event.flags = flags
        event.timestamp = timestamp
        return event
    }

    private func log(capacity: Int = 4,
                     tolerance: TimeInterval = 0.000_001,
                     normalizer: iTermEventTimestampNormalizer? = nil) -> iTermRecentEventLog {
        return iTermRecentEventLog(capacity: capacity,
                                   tolerance: tolerance,
                                   normalizer: normalizer ?? identity)
    }

    // The remapper identifies events it handled without writing to them, since other tools tag
    // their synthetic events in kCGEventSourceUserData.
    func testRecognizesRecordedEventWithoutModifyingIt() {
        let log = log()
        let event = keyEvent(0, down: true, timestamp: 1000)
        XCTAssertFalse(log.consume(event))
        log.record(event)
        XCTAssertTrue(log.consume(event))
        XCTAssertEqual(event.getIntegerValueField(.eventSourceUserData), 0)
    }

    func testMatchesOnTimestampAndType() {
        let log = log()
        log.record(keyEvent(0, down: true, timestamp: 1_000_000))
        XCTAssertFalse(log.consume(keyEvent(0, down: false, timestamp: 1_000_000)))
        XCTAssertFalse(log.consume(keyEvent(0, down: true, timestamp: 1_010_000)))
        XCTAssertTrue(log.consume(keyEvent(1, down: true, timestamp: 1_000_000)))
    }

    func testMatchesWithinTolerance() {
        let log = log(tolerance: 0.005)
        log.record(keyEvent(0, down: true, timestamp: 10_000_000))
        log.record(keyEvent(0, down: true, timestamp: 20_000_000))
        XCTAssertTrue(log.consume(keyEvent(0, down: true, timestamp: 14_000_000)))
        XCTAssertFalse(log.consume(keyEvent(0, down: true, timestamp: 26_000_000)))
    }

    // Each recorded event stands for one copy of one event, so it matches once.
    func testMatchIsUsedUp() {
        let log = log()
        let event = keyEvent(0, down: true, timestamp: 1_000_000)
        log.record(event)
        XCTAssertTrue(log.consume(event))
        XCTAssertFalse(log.consume(event))
    }

    func testConsumesClosestMatch() {
        let log = log(tolerance: 0.1)
        log.record(keyEvent(0, down: true, timestamp: 1_000_000_000))
        log.record(keyEvent(0, down: true, timestamp: 1_050_000_000))
        XCTAssertTrue(log.consume(keyEvent(0, down: true, timestamp: 1_049_000_000)))
        // Only the closer entry was used up, so the one at 1.000 s is still there to match.
        XCTAssertTrue(log.consume(keyEvent(0, down: true, timestamp: 940_000_000)))
    }

    // Remapping the app's copy of a modifier event changes its keycode and flags (here Left
    // Option remapped to Left Command), but it must still pair with the tap's unremapped copy.
    func testMatchesRemappedCopy() {
        let log = log(tolerance: 0.025)
        log.record(flagsChanged(58, flags: .maskAlternate, timestamp: 1_000_000_000))
        XCTAssertTrue(log.consume(flagsChanged(55, flags: .maskCommand, timestamp: 1_004_000_000)))
    }

    // Asking again about the same event, as the leader's re-send does, gives the same answer.
    func testContainsDoesNotUseUpMatch() {
        let log = log()
        let event = keyEvent(0, down: true, timestamp: 1_000_000)
        log.record(event)
        XCTAssertTrue(log.contains(event))
        XCTAssertTrue(log.contains(event))
    }

    func testForgetsOldestBeyondCapacity() {
        let log = log(capacity: 2)
        let a = keyEvent(0, down: true, timestamp: 1_000_000)
        let b = keyEvent(0, down: true, timestamp: 2_000_000)
        let c = keyEvent(0, down: true, timestamp: 3_000_000)
        log.record(a)
        log.record(b)
        log.record(c)
        XCTAssertFalse(log.consume(a))
        XCTAssertTrue(log.consume(b))
        XCTAssertTrue(log.consume(c))
    }

    // Issue 13330. On Apple silicon a kCGHIDEventTap tap sees a hardware event's timestamp in 24 MHz
    // ticks, and the app's copy has it in nanoseconds, stamped about 0.9 ms later. The first is the
    // value the reporter measured for a press of Option; the rest complete a double tap.
    func testMatchesHIDTicksAgainstAppNanosecondsOfADoubleTap() {
        let tapTicks: [CGEventTimestamp] = [4_588_790_179_390, 4_588_792_579_390, 4_588_796_179_390, 4_588_798_579_390]
        let flags: [CGEventFlags] = [.maskAlternate, [], .maskAlternate, []]
        let normalizer = iTermEventTimestampNormalizer(numer: 125, denom: 3, now: { tapTicks.last! + 24_000 })
        let log = log(capacity: 16, tolerance: 0.025, normalizer: normalizer)
        for (ticks, flags) in zip(tapTicks, flags) {
            log.record(flagsChanged(58, flags: flags, timestamp: ticks))
        }
        for (ticks, flags) in zip(tapTicks, flags) {
            let appNanoseconds = ticks * 125 / 3 + 895_417
            XCTAssertTrue(log.consume(flagsChanged(58, flags: flags, timestamp: appNanoseconds)))
        }
        XCTAssertFalse(log.consume(flagsChanged(58, flags: .maskAlternate, timestamp: tapTicks[2] * 125 / 3)))
    }
}

// Issue 13330: observers must hear each flags-changed event once, whichever of the listen-only tap
// and the app sees it first, and when only one of them sees it.
final class iTermListenOnlyFlagsChangedPairingTests: XCTestCase {
    // Apple silicon. The clock reads 1 s after the first event.
    private let baseTicks: UInt64 = 4_588_790_179_390
    private lazy var pairing = iTermListenOnlyFlagsChangedPairing(
        normalizer: iTermEventTimestampNormalizer(numer: 125, denom: 3, now: { [baseTicks] in baseTicks + 24_000_000 }))
    private var reports = 0

    // The tap's copy, stamped in 24 MHz ticks.
    private func tapCopy(atMilliseconds ms: UInt64, flags: CGEventFlags = .maskAlternate) -> CGEvent {
        return event(timestamp: baseTicks + ms * 24_000, flags: flags)
    }

    // The app's copy of the same event, stamped in nanoseconds a few milliseconds later.
    private func appCopy(atMilliseconds ms: UInt64, flags: CGEventFlags = .maskAlternate) -> CGEvent {
        return event(timestamp: (baseTicks + ms * 24_000) * 125 / 3 + 4_300_000, flags: flags)
    }

    private func event(timestamp: CGEventTimestamp, flags: CGEventFlags) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 58, keyDown: true)!
        event.type = .flagsChanged
        event.flags = flags
        event.timestamp = timestamp
        return event
    }

    private func tap(_ event: CGEvent) {
        if pairing.tapShouldReport(event) {
            reports += 1
        }
    }

    private func app(_ event: CGEvent) {
        if pairing.appShouldReport(event) {
            reports += 1
        }
    }

    func testTapFirst() {
        tap(tapCopy(atMilliseconds: 0))
        app(appCopy(atMilliseconds: 0))
        XCTAssertEqual(reports, 1)
    }

    func testAppFirst() {
        app(appCopy(atMilliseconds: 0))
        tap(tapCopy(atMilliseconds: 0))
        XCTAssertEqual(reports, 1)
    }

    // What the hotkey state machine sees when a key hotkey window hides on a double tap.
    func testDoubleTapIsReportedOncePerEvent() {
        let times: [UInt64] = [0, 80, 170, 250]
        for (i, ms) in times.enumerated() {
            let flags: CGEventFlags = i % 2 == 0 ? .maskAlternate : []
            if i % 2 == 0 {
                tap(tapCopy(atMilliseconds: ms, flags: flags))
                app(appCopy(atMilliseconds: ms, flags: flags))
            } else {
                app(appCopy(atMilliseconds: ms, flags: flags))
                tap(tapCopy(atMilliseconds: ms, flags: flags))
            }
        }
        XCTAssertEqual(reports, 4)
    }

    // The tap may have stopped silently, as it can once the app is replaced on disk.
    func testDeadTapReportsAppCopies() {
        app(appCopy(atMilliseconds: 0))
        app(appCopy(atMilliseconds: 100))
        XCTAssertEqual(reports, 2)
    }

    // The app doesn't receive events until one of its windows is key, so the tap's earlier
    // reports have no partner. They mustn't swallow a later event's copies.
    func testUnpairedTapReportsDoNotSwallowLaterEvents() {
        tap(tapCopy(atMilliseconds: 0))
        tap(tapCopy(atMilliseconds: 80))
        XCTAssertEqual(reports, 2)
        tap(tapCopy(atMilliseconds: 500))
        app(appCopy(atMilliseconds: 500))
        app(appCopy(atMilliseconds: 600))
        tap(tapCopy(atMilliseconds: 600))
        XCTAssertEqual(reports, 4)
    }

    // Two modifiers pressed 3 ms apart. The copies may pair up crosswise, but each event is still
    // reported once.
    func testNearlySimultaneousModifiersAreEachReportedOnce() {
        tap(tapCopy(atMilliseconds: 0, flags: .maskShift))
        tap(tapCopy(atMilliseconds: 3, flags: [.maskShift, .maskCommand]))
        app(appCopy(atMilliseconds: 0, flags: .maskShift))
        app(appCopy(atMilliseconds: 3, flags: [.maskShift, .maskCommand]))
        XCTAssertEqual(reports, 2)
    }

    // A copy pairs with one other copy only. Here the tap stops right after reporting the first
    // event, so the app must still report a second event stamped 3 ms later.
    func testPairedReportCannotPairAgain() {
        tap(tapCopy(atMilliseconds: 0))
        app(appCopy(atMilliseconds: 0))
        app(appCopy(atMilliseconds: 3))
        XCTAssertEqual(reports, 2)
    }

    // After a filtering tap replaces the listen-only one, the app checks whether the old tap
    // already reported what it receives.
    func testHandoverRecognizesListenOnlyReport() {
        tap(tapCopy(atMilliseconds: 0))
        XCTAssertTrue(pairing.listenOnlyTapReported(appCopy(atMilliseconds: 0)))
        XCTAssertFalse(pairing.listenOnlyTapReported(appCopy(atMilliseconds: 0)))
        XCTAssertFalse(pairing.listenOnlyTapReported(appCopy(atMilliseconds: 100)))
    }
}

final class iTermEventTimestampNormalizerTests: XCTestCase {
    private let nowTicks: UInt64 = 4_588_790_179_390

    private func appleSilicon(nowTicks: UInt64) -> iTermEventTimestampNormalizer {
        return iTermEventTimestampNormalizer(numer: 125, denom: 3, now: { nowTicks })
    }

    func testConvertsTicks() {
        XCTAssertEqual(appleSilicon(nowTicks: nowTicks).nanoseconds(nowTicks - 24_000),
                       (nowTicks - 24_000) * 125 / 3)
    }

    func testLeavesNanosecondsAlone() {
        let nanoseconds = nowTicks * 125 / 3 - 1_000_000
        XCTAssertEqual(appleSilicon(nowTicks: nowTicks).nanoseconds(nanoseconds), nanoseconds)
    }

    // A timestamp too large to convert from ticks must be nanoseconds already.
    func testKeepsTimestampWhoseTickReadingOverflows() {
        let timestamp = UInt64.max / 100
        XCTAssertEqual(appleSilicon(nowTicks: nowTicks).nanoseconds(timestamp), timestamp)
    }

    func testIdentityTimebasePassesThrough() {
        let normalizer = iTermEventTimestampNormalizer(numer: 1, denom: 1, now: { 5 })
        XCTAssertEqual(normalizer.nanoseconds(123_456), 123_456)
    }
}

final class iTermFlagsChangedLedgerTests: XCTestCase {
    // The tap told observers synchronously, so the app must not tell them again.
    func testSynchronousDeliverySuppressesInjection() {
        let ledger = iTermFlagsChangedLedger()
        ledger.eventTapDidDeliverEvent()
        XCTAssertFalse(ledger.appReceivedEventShouldInject())
    }

    // The tap never saw the event, so the app must tell observers.
    func testInjectsWhenTapMissedEvent() {
        XCTAssertTrue(iTermFlagsChangedLedger().appReceivedEventShouldInject())
    }

    // Each received event consumes the tap's deliveries so a later missed event is injected.
    func testResetsAfterEachReceivedEvent() {
        let ledger = iTermFlagsChangedLedger()
        ledger.eventTapDidDeliverEvent()
        XCTAssertFalse(ledger.appReceivedEventShouldInject())
        XCTAssertTrue(ledger.appReceivedEventShouldInject())
    }

    func testResetClearsDeliveries() {
        let ledger = iTermFlagsChangedLedger()
        ledger.eventTapDidDeliverEvent()
        ledger.reset()
        XCTAssertTrue(ledger.appReceivedEventShouldInject())
    }

    // Around activation the tap defers delivery from the filter thread. If the app receives the
    // event before the deferred delivery runs, it must not inject a second copy, and the deferred
    // delivery, already accounted for, must not suppress the next event.
    func testPendingDeferredDeliverySuppressesInjection() {
        let ledger = iTermFlagsChangedLedger()
        ledger.eventTapWillDeliverEventLater()
        XCTAssertFalse(ledger.appReceivedEventShouldInject())
        ledger.eventTapDidDeliverDeferredEvent()
        XCTAssertTrue(ledger.appReceivedEventShouldInject())
    }

    // If the deferred delivery runs first, it counts like a synchronous one.
    func testCompletedDeferredDeliverySuppressesInjection() {
        let ledger = iTermFlagsChangedLedger()
        ledger.eventTapWillDeliverEventLater()
        ledger.eventTapDidDeliverDeferredEvent()
        XCTAssertFalse(ledger.appReceivedEventShouldInject())
        XCTAssertTrue(ledger.appReceivedEventShouldInject())
    }

    // Deliveries deferred while iTerm2 was inactive, for events the app never receives, must not
    // be mistaken for pending ones forever.
    func testDeferredDeliveriesForEventsNeverReceivedAreSettledByReset() {
        let ledger = iTermFlagsChangedLedger()
        ledger.eventTapWillDeliverEventLater()
        ledger.eventTapDidDeliverDeferredEvent()
        ledger.reset()
        XCTAssertTrue(ledger.appReceivedEventShouldInject())
    }
}
