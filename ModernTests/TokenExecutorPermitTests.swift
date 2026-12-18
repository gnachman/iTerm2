//
//  TokenExecutorPermitTests.swift
//  iTerm2
//
//  Sessions with mutation queues of their own take an execution permit before executing tokens,
//  which limits how many do so at once. Joins never wait for a permit.
//

import XCTest
@testable import iTerm2SharedARC

final class TokenExecutorPermitTests: XCTestCase {
    // Discards every token instead of executing it (unless told otherwise), and lets a test act on
    // each one.
    private final class FakeDelegate: TokenExecutorDelegate {
        private let mutex = Mutex()
        private var _tokensSeen = 0
        private var _highPriorityTokensSeen = 0
        private var _didExecuteCount = 0
        private var _queueTokens = false
        var onToken: ((Int) -> Void)?
        // Set before adding tokens. Executed tokens can switch to high-priority ones; discarded
        // tokens don't.
        var discardTokens = true

        // Like copy mode: tokens wait instead of executing.
        var queueTokens: Bool {
            get { mutex.sync { _queueTokens } }
            set { mutex.sync { _queueTokens = newValue } }
        }

        var tokensSeen: Int {
            return mutex.sync { _tokensSeen }
        }

        var highPriorityTokensSeen: Int {
            return mutex.sync { _highPriorityTokensSeen }
        }

        var didExecuteCount: Int {
            return mutex.sync { _didExecuteCount }
        }

        // Called each time the executor asks whether to queue tokens.
        var onShouldQueueTokens: (() -> Void)?

        func tokenExecutorShouldQueueTokens() -> Bool {
            onShouldQueueTokens?()
            return queueTokens
        }
        func tokenExecutorShouldDiscard(token: VT100Token, highPriority: Bool) -> Bool {
            let count = mutex.sync {
                _tokensSeen += 1
                if highPriority {
                    _highPriorityTokensSeen += 1
                }
                return _tokensSeen
            }
            onToken?(count)
            return discardTokens
        }
        func tokenExecutorDidExecute(lengthTotal: Int, lengthExcludingInBandSignaling: Int, throughput: Int) {
            mutex.sync { _didExecuteCount += 1 }
        }
        func tokenExecutorCursorCoordString() -> NSString { "" }
        func tokenExecutorSync() {}
        func tokenExecutorHandleSideEffectFlags(_ flags: Int64) {}
        func tokenExecutorWillExecuteTokens() {}
    }

    // A flag set from any thread. A check that something did not happen records it here when
    // it happens, so the check holds however late it happens, not only at the moment the test
    // looks.
    private final class Flag {
        private let mutex = Mutex()
        private var _value = false
        var value: Bool { mutex.sync { _value } }
        func set() { mutex.sync { _value = true } }
    }

    private struct Session {
        let executor: TokenExecutor
        let delegate: FakeDelegate
        let queue: DispatchQueue
    }

    private var sessions = [Session]()

    override func tearDown() {
        sessions.removeAll()
        super.tearDown()
    }

    private func makeSession(permits: ExecutionPermits) -> Session {
        let session = makeUnretainedSession(permits: permits)
        sessions.append(session)
        return session
    }

    // Like makeSession, but the test doesn't keep it alive.
    private func makeUnretainedSession(permits: ExecutionPermits) -> Session {
        let queue = iTermGCD.newMutationQueue()
        let executor = TokenExecutor(VT100Terminal(),
                                     slownessDetector: SlownessDetector(),
                                     queue: queue,
                                     ownsQueue: true,
                                     permits: permits)
        let delegate = FakeDelegate()
        executor.delegate = delegate
        return Session(executor: executor, delegate: delegate, queue: queue)
    }

    private func addTokens(_ count: Int, to session: Session, highPriority: Bool = false) {
        var vector = CVector()
        CVectorCreate(&vector, Int32(count))
        for _ in 0..<count {
            let token = VT100Token()
            token.type = VT100CSI_SET_MODIFIERS
            CVectorAppendVT100Token(&vector, token)
        }
        session.executor.addTokens(vector,
                                   lengthTotal: count,
                                   lengthExcludingInBandSignaling: count,
                                   highPriority: highPriority)
    }

    // Runs the main run loop until `condition` holds, checking it after every pass. Gives up after
    // 30 seconds, so a regression fails the test instead of hanging it. (XCTNSPredicateExpectation
    // checks its predicate only about once a second, which made each wait cost up to a second
    // after the condition already held.)
    private func waitUntil(_ description: String,
                           file: StaticString = #filePath,
                           line: UInt = #line,
                           _ condition: @escaping () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 30)
        while !condition() {
            if Date() >= deadline {
                XCTFail("Gave up waiting: \(description)", file: file, line: line)
                return
            }
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
    }

    // Spins (for use inside a token, where waiting on the main queue would deadlock) until
    // `condition` holds. Gives up after 30 seconds, so a regression fails the test instead of
    // hanging it.
    private static func spin(_ description: String, until condition: () -> Bool) {
        let deadline = DispatchTime.now().uptimeNanoseconds + 30 * NSEC_PER_SEC
        while !condition() {
            if DispatchTime.now().uptimeNanoseconds > deadline {
                XCTFail("Gave up waiting: \(description)")
                return
            }
        }
    }

    private func spin(for seconds: TimeInterval) {
        let start = DispatchTime.now().uptimeNanoseconds
        while TimeInterval(DispatchTime.now().uptimeNanoseconds - start) / 1e9 < seconds {}
    }

    // Joins `session` the way the app does (-[VT100ScreenMutableState performSynchroDanceWithBlock:]):
    // the main queue is marked safe for the session's queue for the duration of the joined block,
    // so the block may call executor methods that require the mutation queue or a real join.
    private func join(_ session: Session, _ block: () -> ()) {
        iTermGCD.setMainQueueSafe(true, on: session.queue)
        session.executor.whilePaused {
            block()
            iTermGCD.setMainQueueSafe(false, on: session.queue)
        }
    }

    // Runs on the executor's queue, in a token, until a join pauses the executor.
    private static func spinUntilPaused(_ executor: TokenExecutor) {
        spin("the join pauses the executor") { executor.isPausedForTesting }
    }

    // A session closed while it waits for a permit leaves the line.
    func testSessionFreedWhileWaitingLeavesTheLine() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let release = DispatchSemaphore(value: 0)
        a.delegate.onToken = { count in
            if count == 1 {
                _ = release.wait(timeout: .now() + 30)
            }
        }
        addTokens(10, to: a)
        waitUntil("a holds the permit") { permits.inUseForTesting == 1 }

        weak var weakExecutor: TokenExecutor?
        autoreleasepool {
            let b = makeUnretainedSession(permits: permits)
            weakExecutor = b.executor
            addTokens(10, to: b)
            waitUntil("b waits") { permits.waitingCountForTesting == 1 }
        }
        waitUntil("b is freed") { weakExecutor == nil }
        // The weak reference reads nil as soon as b's executor starts to deinitialize, which may
        // happen on b's queue if that queue held the last reference. b leaves the line during
        // that deinitialization, so wait for it rather than checking at once.
        waitUntil("b leaves the line") { permits.waitingCountForTesting == 0 }

        release.signal()
        waitUntil("a ran") { a.delegate.tokensSeen == 10 }
        waitUntil("nobody runs or waits") { permits.runningCountForTesting == 0 && permits.waitingCountForTesting == 0 }
    }

    // A session closed while it holds an idle permit gives it up, so another session can run.
    func testSessionFreedWhileHoldingAnIdlePermitGivesItUp() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        weak var weakExecutor: TokenExecutor?
        // The waits capture only what they read: holding the session would keep its executor
        // alive.
        autoreleasepool {
            let a = makeUnretainedSession(permits: permits)
            weakExecutor = a.executor
            addTokens(10, to: a)
            let delegate = a.delegate
            waitUntil("a ran") { delegate.tokensSeen == 10 }
            waitUntil("a's permit is idle") { permits.idleHolderCountForTesting == 1 }
        }
        waitUntil("a is freed") { weakExecutor == nil }
        // The weak reference reads nil as soon as a's executor starts to deinitialize, which may
        // happen on a's queue if that queue held the last reference. a gives up its permit during
        // that deinitialization, so wait for it rather than checking at once.
        waitUntil("a gives up its permit") { permits.inUseForTesting == 0 }

        let b = makeSession(permits: permits)
        addTokens(10, to: b)
        waitUntil("b ran") { b.delegate.tokensSeen == 10 }
    }

    // While the main thread has one session joined, other sessions keep executing their output.
    // Before sessions had queues of their own, a join paused every session (issue 13141).
    func testJoiningOneSessionLeavesAnotherExecuting() {
        let permits = ExecutionPermits(capacity: 2, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        var aTokensWhileJoined = -1
        a.executor.whilePaused {
            self.addTokens(10, to: a)
            self.addTokens(10, to: b)
            Self.spin("b executes while a is joined") { b.delegate.tokensSeen == 10 }
            aTokensWhileJoined = a.delegate.tokensSeen
        }
        XCTAssertEqual(b.delegate.tokensSeen, 10)
        XCTAssertEqual(aTokensWhileJoined, 0)
        waitUntil("a runs after the join") { a.delegate.tokensSeen == 10 }
    }

    // With one permit, a second session waits in line, holding no thread, until the first gives
    // the permit up. The first session can spend longer than a time slice in its first token, and
    // then it gives the permit to the waiting session before finishing its own tokens (see
    // testSessionYieldsAtTheEndOfItsSliceToAWaiter), so the two may finish in either order.
    func testSessionWaitsForAPermitAndRunsWhenOneFrees() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        let release = DispatchSemaphore(value: 0)
        a.delegate.onToken = { count in
            if count == 1 {
                release.wait()
            }
        }
        let released = Flag()
        let bRanBeforeRelease = Flag()
        b.delegate.onToken = { _ in
            if !released.value {
                bRanBeforeRelease.set()
            }
        }
        addTokens(10, to: a)
        waitUntil("a holds the permit") { permits.inUseForTesting == 1 }
        addTokens(10, to: b)
        waitUntil("b waits") { permits.waitingCountForTesting == 1 }
        XCTAssertEqual(b.delegate.tokensSeen, 0)

        released.set()
        release.signal()
        waitUntil("both ran") { a.delegate.tokensSeen == 10 && b.delegate.tokensSeen == 10 }
        XCTAssertFalse(bRanBeforeRelease.value, "b ran while a held the only permit")
        waitUntil("nobody runs") { permits.runningCountForTesting == 0 }
    }

    // Joining a session that is waiting for a permit doesn't wait for one: its queue is idle.
    func testJoiningASessionWaitingForAPermitDoesNotWait() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        let release = DispatchSemaphore(value: 0)
        a.delegate.onToken = { count in
            if count == 1 {
                release.wait()
            }
        }
        addTokens(10, to: a)
        waitUntil("a holds the permit") { permits.inUseForTesting == 1 }
        addTokens(10, to: b)
        waitUntil("b waits") { permits.waitingCountForTesting == 1 }

        var joined = false
        b.executor.whilePaused {
            joined = true
        }
        XCTAssertTrue(joined)
        XCTAssertEqual(b.delegate.tokensSeen, 0)

        release.signal()
        waitUntil("b ran") { b.delegate.tokensSeen == 10 }
    }

    // A session paused for a join keeps its permit, so the join doesn't hand it to a waiter, and
    // the session carries on after the join.
    func testSessionPausedForAJoinKeepsItsPermit() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        let started = DispatchSemaphore(value: 0)
        a.delegate.onToken = { [executor = a.executor] count in
            if count == 1 {
                started.signal()
                // Stay in the first token until the join has paused a, so the join lands mid-run.
                Self.spinUntilPaused(executor)
            }
        }
        addTokens(10, to: a)
        XCTAssertEqual(started.wait(timeout: .now() + 30), .success, "The first token never ran")

        // b gets in line only during the join, because a waiter already in line when a's first
        // token ends is owed the permit if that token outlasted a time slice (see
        // testSessionYieldsAtTheEndOfItsSliceEvenIfAJoinPausesIt). The case of a waiter already
        // in line when the join pauses a is covered with a controlled clock by
        // testHolderPausedForAJoinKeepsItsPermitWithAWaiterInLine.
        var inUseDuringJoin = -1
        var waitingDuringJoin = -1
        var aTokensDuringJoin = -1
        var bTokensDuringJoin = -1
        a.executor.whilePaused {
            self.addTokens(10, to: b)
            // If a had given up its permit, b would take it instead of waiting, and run.
            Self.spin("b waits or runs") {
                permits.waitingCountForTesting == 1 || b.delegate.tokensSeen > 0
            }
            inUseDuringJoin = permits.inUseForTesting
            waitingDuringJoin = permits.waitingCountForTesting
            aTokensDuringJoin = a.delegate.tokensSeen
            bTokensDuringJoin = b.delegate.tokensSeen
        }
        XCTAssertEqual(inUseDuringJoin, 1)
        XCTAssertEqual(waitingDuringJoin, 1)
        XCTAssertEqual(aTokensDuringJoin, 1)
        XCTAssertEqual(bTokensDuringJoin, 0)

        waitUntil("both ran") { a.delegate.tokensSeen == 10 && b.delegate.tokensSeen == 10 }
    }

    // A session that has run past its time slice gives its permit to a waiting session at the next
    // token, and finishes its own tokens afterwards.
    func testSessionYieldsAtTheEndOfItsSliceToAWaiter() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        a.delegate.onToken = { count in
            if count == 1 {
                Self.spin("b waits") { permits.waitingCountForTesting == 1 }
                self.spin(for: 2 * iTermAdvancedSettingsModel.tokenExecutionTimeSlice())
            }
        }
        var aTokensWhenBStarted = -1
        b.delegate.onToken = { count in
            if count == 1 {
                aTokensWhenBStarted = a.delegate.tokensSeen
            }
        }
        addTokens(100, to: a)
        waitUntil("a holds the permit") { permits.inUseForTesting == 1 }
        addTokens(10, to: b)

        waitUntil("both ran") { a.delegate.tokensSeen == 100 && b.delegate.tokensSeen == 10 }
        XCTAssertEqual(aTokensWhenBStarted, 1)
    }

    // Starts a holding a permit, stuck in its first token, with b waiting in line. Signal the
    // returned semaphore to let a finish.
    private func makeHolderAndWaiter(permits: ExecutionPermits) -> (Session, Session, DispatchSemaphore) {
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        let release = DispatchSemaphore(value: 0)
        a.delegate.onToken = { count in
            if count == 1 {
                release.wait()
            }
        }
        addTokens(10, to: a)
        waitUntil("a holds the permit") { permits.inUseForTesting == 1 }
        addTokens(10, to: b)
        waitUntil("b waits") { permits.waitingCountForTesting == 1 }
        return (a, b, release)
    }

    // A waiting session that enters copy mode can't use a permit handed to it, so it passes it on
    // instead of sitting on it.
    func testWaiterInCopyModePassesThePermitOn() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let (_, b, release) = makeHolderAndWaiter(permits: permits)
        let ranInCopyMode = Flag()
        b.delegate.onToken = { [unowned delegate = b.delegate] _ in
            if delegate.queueTokens {
                ranInCopyMode.set()
            }
        }
        let c = makeSession(permits: permits)
        addTokens(10, to: c)
        waitUntil("c waits") { permits.waitingCountForTesting == 2 }
        b.delegate.queueTokens = true

        release.signal()
        waitUntil("c ran") { c.delegate.tokensSeen == 10 }
        XCTAssertEqual(b.delegate.tokensSeen, 0)
        waitUntil("no permit is stranded") { permits.runningCountForTesting == 0 && permits.waitingCountForTesting == 0 }

        // Leaving copy mode reschedules execution, which takes a permit again.
        b.delegate.queueTokens = false
        b.executor.schedule()
        waitUntil("b ran") { b.delegate.tokensSeen == 10 }
        XCTAssertFalse(ranInCopyMode.value, "b executed a token while in copy mode")
    }

    // A waiting session whose tokens are discarded (as when it restarts) doesn't keep the permit
    // it is handed.
    func testWaiterWithDiscardedTokensDoesNotKeepThePermit() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let (_, b, release) = makeHolderAndWaiter(permits: permits)
        join(b) {
            b.executor.discardTokensFromPTY()
        }
        release.signal()
        waitUntil("no permit is stranded") { permits.runningCountForTesting == 0 && permits.waitingCountForTesting == 0 }
        // Anything b's queue was already asked to do has finished before this looks.
        b.queue.sync {}
        XCTAssertEqual(b.delegate.tokensSeen, 0)
    }

    // A waiting session whose delegate goes away (it is closing) gives up the permit it is handed.
    func testWaiterWithoutADelegateDoesNotKeepThePermit() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let (_, b, release) = makeHolderAndWaiter(permits: permits)
        b.executor.delegate = nil
        release.signal()
        waitUntil("no permit is stranded") { permits.runningCountForTesting == 0 && permits.waitingCountForTesting == 0 }
    }

    // A pause other than a join (a paused side effect, say) can last a long time, so the session
    // gives up its permit, and another session runs meanwhile.
    func testPauseOtherThanAJoinGivesUpThePermit() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        var unpauser: Unpauser?
        let unpaused = Flag()
        let aRanWhilePaused = Flag()
        a.delegate.onToken = { [executor = a.executor] count in
            if count == 1 {
                // Wait for b to get in line, then pause as a paused side effect would.
                Self.spin("b waits") { permits.waitingCountForTesting == 1 }
                unpauser = executor.pause()
            } else if !unpaused.value {
                aRanWhilePaused.set()
            }
        }
        addTokens(10, to: a)
        waitUntil("a holds the permit") { permits.inUseForTesting == 1 }
        addTokens(10, to: b)

        waitUntil("b ran while a was paused") { b.delegate.tokensSeen == 10 }
        XCTAssertEqual(a.delegate.tokensSeen, 1)
        unpaused.set()
        unpauser?.unpause()
        waitUntil("a finished") { a.delegate.tokensSeen == 10 }
        XCTAssertFalse(aRanWhilePaused.value, "a executed a token while paused")
    }

    // A pause other than a join that begins while a join holds the session (and its permit) makes
    // the session give up the permit once the join ends.
    func testPauseThatBeginsDuringAJoinGivesUpThePermitAfterIt() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        let started = DispatchSemaphore(value: 0)
        let unpaused = Flag()
        let aRanWhilePaused = Flag()
        a.delegate.onToken = { [executor = a.executor] count in
            if count == 1 {
                started.signal()
                Self.spinUntilPaused(executor)
            } else if !unpaused.value {
                aRanWhilePaused.set()
            }
        }
        addTokens(10, to: a)
        XCTAssertEqual(started.wait(timeout: .now() + 30), .success, "The first token never ran")
        addTokens(10, to: b)
        waitUntil("b waits") { permits.waitingCountForTesting == 1 }

        var unpauser: Unpauser?
        join(a) {
            unpauser = a.executor.pause()
        }
        waitUntil("b ran while a was paused") { b.delegate.tokensSeen == 10 }
        XCTAssertEqual(a.delegate.tokensSeen, 1)
        unpaused.set()
        unpauser?.unpause()
        waitUntil("a finished") { a.delegate.tokensSeen == 10 }
        XCTAssertFalse(aRanWhilePaused.value, "a executed a token while paused")
    }

    // A session keeps its permit through a join, and its time slice keeps running afterward: it
    // still yields to a waiter once the slice is over. A visible session is joined about once a
    // frame, so if a join stopped the clock for good, a flooding visible session would never yield.
    func testSessionStillYieldsAfterAJoin() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        let started = DispatchSemaphore(value: 0)
        a.delegate.onToken = { [executor = a.executor] count in
            switch count {
            case 1:
                started.signal()
                // Stay in the first token until the join has paused a, so the join lands mid-run.
                Self.spinUntilPaused(executor)
            case 2:
                // b got in line during the join. Run past the time slice.
                Self.spin("b waits") { permits.waitingCountForTesting == 1 }
                self.spin(for: 2 * iTermAdvancedSettingsModel.tokenExecutionTimeSlice())
            default:
                break
            }
        }
        var aTokensWhenBStarted = -1
        b.delegate.onToken = { count in
            if count == 1 {
                aTokensWhenBStarted = a.delegate.tokensSeen
            }
        }
        addTokens(100, to: a)
        XCTAssertEqual(started.wait(timeout: .now() + 30), .success, "The first token never ran")
        // Nobody is owed the permit until the join, so a doesn't yield at its first token.
        a.executor.whilePaused {
            self.addTokens(10, to: b)
        }

        waitUntil("both ran") { a.delegate.tokensSeen == 100 && b.delegate.tokensSeen == 10 }
        XCTAssertEqual(aTokensWhenBStarted, 2)
    }

    // Tokens injected with high priority (as by an Inject trigger) run next, even when the session
    // is past its time slice with a session waiting.
    func testInjectedTokensRunBeforeYielding() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        a.delegate.discardTokens = false
        a.delegate.onToken = { count in
            if count == 1 {
                Self.spin("b waits") { permits.waitingCountForTesting == 1 }
                self.spin(for: 2 * iTermAdvancedSettingsModel.tokenExecutionTimeSlice())
                self.addTokens(5, to: a, highPriority: true)
            }
        }
        var injectedWhenBStarted = -1
        b.delegate.onToken = { count in
            if count == 1 {
                injectedWhenBStarted = a.delegate.highPriorityTokensSeen
            }
        }
        addTokens(100, to: a)
        waitUntil("a holds the permit") { permits.inUseForTesting == 1 }
        addTokens(10, to: b)

        waitUntil("both ran") { a.delegate.tokensSeen == 105 && b.delegate.tokensSeen == 10 }
        XCTAssertEqual(injectedWhenBStarted, 5)
    }

    // Joining a session that is paused for another reason doesn't make it try to execute when the
    // join ends; it can't make progress until the other pause ends.
    func testJoinOfASessionPausedForAnotherReasonDoesNotExecuteAfterward() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        var unpauser: Unpauser?
        a.queue.sync {
            unpauser = a.executor.pause()
        }
        addTokens(10, to: a)
        a.queue.sync {}
        let didExecuteBefore = a.delegate.didExecuteCount

        a.executor.whilePaused {}
        a.queue.sync {}
        XCTAssertEqual(a.delegate.didExecuteCount, didExecuteBefore)
        XCTAssertEqual(a.delegate.tokensSeen, 0)

        unpauser?.unpause()
        waitUntil("a ran") { a.delegate.tokensSeen == 10 }
    }

    // Execution that runs on the main thread in the session's queue's context (a queue.sync from
    // main) still needs a permit.
    func testExecutionOnTheMainThreadStillNeedsAPermit() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let (_, b, release) = makeHolderAndWaiter(permits: permits)
        b.queue.sync {
            // Runs execute() synchronously, on the main thread.
            b.executor.scheduleHighPriorityTask {}
        }
        XCTAssertEqual(b.delegate.tokensSeen, 0)
        XCTAssertEqual(permits.inUseForTesting, 1)

        release.signal()
        waitUntil("b ran") { b.delegate.tokensSeen == 10 }
    }

    // A session with nothing left to do leaves its permit idle, where anyone can take it, even if
    // a join pauses it as it finishes.
    func testSessionWithNoWorkLeavesItsPermitIdleDuringAJoin() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let started = DispatchSemaphore(value: 0)
        a.delegate.onToken = { [executor = a.executor] count in
            if count == 1 {
                started.signal()
                Self.spinUntilPaused(executor)
            }
        }
        addTokens(1, to: a)
        XCTAssertEqual(started.wait(timeout: .now() + 30), .success, "The first token never ran")

        var runningDuringJoin = -1
        a.executor.whilePaused {
            runningDuringJoin = permits.runningCountForTesting
        }
        XCTAssertEqual(runningDuringJoin, 0)
    }

    // Tokens that arrive while execute() is deciding what to do with an empty queue wait for a
    // permit like any others, rather than running without one.
    func testTokensArrivingAfterTheQueueWasFoundEmptyStillNeedAPermit() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let (_, b, release) = makeHolderAndWaiter(permits: permits)
        let a = makeSession(permits: permits)
        var added = false
        a.delegate.onShouldQueueTokens = {
            // execute() has already found the queue empty. Tokens arrive from the reader now.
            if !added {
                added = true
                self.addTokens(10, to: a)
            }
        }
        a.executor.schedule()
        a.queue.sync {}
        a.queue.sync {}
        XCTAssertEqual(a.delegate.tokensSeen, 0)
        XCTAssertEqual(permits.inUseForTesting, 1)

        release.signal()
        waitUntil("everyone ran") { a.delegate.tokensSeen == 10 && b.delegate.tokensSeen == 10 }
    }

    // A session that runs out of tokens keeps its permit, idle, and runs its next tokens with it.
    func testSessionThatRunsOutOfTokensKeepsItsPermitIdle() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        addTokens(10, to: a)
        waitUntil("a ran") { a.delegate.tokensSeen == 10 }
        waitUntil("a's permit is idle") { permits.idleHolderCountForTesting == 1 }
        XCTAssertEqual(permits.inUseForTesting, 1)

        addTokens(10, to: a)
        waitUntil("a ran again") { a.delegate.tokensSeen == 20 }
        XCTAssertEqual(permits.waitingCountForTesting, 0)
        waitUntil("a's permit is idle again") { permits.idleHolderCountForTesting == 1 }
    }

    // An idle session's permit goes to a session that needs it, and comes back when the idle
    // session has work again.
    func testIdlePermitGoesWhereItIsNeeded() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        addTokens(10, to: a)
        waitUntil("a's permit is idle") { a.delegate.tokensSeen == 10 && permits.idleHolderCountForTesting == 1 }

        addTokens(10, to: b)
        waitUntil("b ran") { b.delegate.tokensSeen == 10 }
        addTokens(10, to: a)
        waitUntil("a ran again") { a.delegate.tokensSeen == 20 }
        waitUntil("nobody runs or waits") { permits.runningCountForTesting == 0 && permits.waitingCountForTesting == 0 }
    }

    // A session whose slice ends with a waiter owed the permit gives it up even if a join pauses it
    // just then, rather than keeping it through the join and running another slice.
    func testSessionYieldsAtTheEndOfItsSliceEvenIfAJoinPausesIt() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let a = makeSession(permits: permits)
        let b = makeSession(permits: permits)
        let joinNow = DispatchSemaphore(value: 0)
        a.delegate.onToken = { [executor = a.executor] count in
            if count == 1 {
                Self.spin("b waits") { permits.waitingCountForTesting == 1 }
                // Pause for a join as the slice ends, before execute() settles.
                joinNow.signal()
                Self.spinUntilPaused(executor)
                self.spin(for: 2 * iTermAdvancedSettingsModel.tokenExecutionTimeSlice())
            }
        }
        var aTokensWhenBStarted = -1
        b.delegate.onToken = { count in
            if count == 1 {
                aTokensWhenBStarted = a.delegate.tokensSeen
            }
        }
        addTokens(100, to: a)
        waitUntil("a holds the permit") { permits.inUseForTesting == 1 }
        addTokens(10, to: b)
        XCTAssertEqual(joinNow.wait(timeout: .now() + 30), .success, "a never asked for the join")
        a.executor.whilePaused {}

        waitUntil("both ran") { a.delegate.tokensSeen == 100 && b.delegate.tokensSeen == 10 }
        XCTAssertEqual(aTokensWhenBStarted, 1)
    }

    // Reading the clock costs a noticeable share of execution when done for every token, so a
    // holder checks whether its slice is over only every few tokens, starting with the first.
    func testSliceClockIsReadOnlyEveryFewTokens() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        var reads = 0
        let holder = ExecutionPermitHolder(permits: permits,
                                           queue: DispatchQueue(label: "test"),
                                           isPaused: { false },
                                           execute: {},
                                           now: {
            reads += 1
            return UInt64(reads)
        })
        XCTAssertEqual(holder.decide(hasTokens: true, willQueueTokens: false, isPaused: false, isPausedOnlyForJoins: false),
                       .execute)
        let before = reads
        for _ in 0..<80 {
            XCTAssertFalse(holder.sliceIsOverAndShouldYield())
        }
        XCTAssertEqual(reads - before, 10)
    }

    // Running alone owes nobody anything. A busy session that joins a long solo run takes turns
    // with the holder instead of waiting for it to run as long again.
    func testHolderThatRanAloneTakesTurnsWithANewcomer() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        var clock: UInt64 = 1
        let queue = DispatchQueue(label: "test")
        func makeHolder() -> ExecutionPermitHolder {
            return ExecutionPermitHolder(permits: permits,
                                         queue: queue,
                                         isPaused: { false },
                                         execute: {},
                                         now: { clock })
        }
        let a = makeHolder()
        let b = makeHolder()
        func decide(_ holder: ExecutionPermitHolder) -> ExecutionPermitHolder.Decision {
            return holder.decide(hasTokens: true, willQueueTokens: false, isPaused: false, isPausedOnlyForJoins: false)
        }
        // Executes a slice's worth of tokens over a second, much longer than a slice. Returns
        // whether the holder yielded.
        func runSlice(_ holder: ExecutionPermitHolder) -> Bool {
            clock += NSEC_PER_SEC
            for _ in 0..<8 where holder.sliceIsOverAndShouldYield() {
                return true
            }
            return false
        }
        // Gives up the permit after yielding and waits in line again with more to do.
        func settle(_ holder: ExecutionPermitHolder) {
            holder.settle(isPaused: false, isPausedOnlyForJoins: false, hasTokensToExecute: { true })
        }

        XCTAssertEqual(decide(a), .execute)
        for _ in 0..<60 {
            XCTAssertFalse(runSlice(a))
        }
        XCTAssertEqual(decide(b), .waitForPermit)

        for turn in 0..<3 {
            XCTAssertTrue(runSlice(a), "turn \(turn): a kept the permit")
            settle(a)
            XCTAssertEqual(decide(b), .execute, "turn \(turn)")
            XCTAssertTrue(runSlice(b), "turn \(turn): b kept the permit")
            settle(b)
            XCTAssertEqual(decide(a), .execute, "turn \(turn)")
        }
    }

    // A holder that a join pauses before its slice is over keeps its permit even with a waiter
    // already in line, so the join doesn't hand the permit to the waiter, and the holder carries
    // on with it after the join. The clock never moves, so the slice can't end.
    func testHolderPausedForAJoinKeepsItsPermitWithAWaiterInLine() {
        let permits = ExecutionPermits(capacity: 1, visibleWeight: 4)
        let queue = DispatchQueue(label: "test")
        func makeHolder() -> ExecutionPermitHolder {
            return ExecutionPermitHolder(permits: permits,
                                         queue: queue,
                                         isPaused: { false },
                                         execute: {},
                                         now: { 1 })
        }
        let a = makeHolder()
        let b = makeHolder()
        func decide(_ holder: ExecutionPermitHolder) -> ExecutionPermitHolder.Decision {
            return holder.decide(hasTokens: true, willQueueTokens: false, isPaused: false, isPausedOnlyForJoins: false)
        }

        XCTAssertEqual(decide(a), .execute)
        XCTAssertEqual(decide(b), .waitForPermit)
        // A precondition rather than the behavior under test: the clock is fixed, so a's slice
        // can't be over.
        XCTAssertFalse(a.sliceIsOverAndShouldYield())

        // a stops between tokens because a join paused it, with tokens left.
        a.settle(isPaused: true, isPausedOnlyForJoins: true, hasTokensToExecute: { true })
        XCTAssertTrue(a.isHolding)
        XCTAssertEqual(permits.inUseForTesting, 1)
        XCTAssertEqual(permits.waitingCountForTesting, 1)

        // After the join, a executes with the permit it kept, and b is still in line.
        XCTAssertEqual(decide(a), .execute)
        XCTAssertEqual(permits.waitingCountForTesting, 1)
    }
}
