//
//  TokenExecutorByteCountTests.swift
//  iTerm2 ModernTests
//
//  The token executor tells its delegate how many bytes of input it has executed. Flow control
//  for a framer pane counts those bytes as consumed, so each batch of tokens must be counted once
//  it has executed, however execution of the batch stopped.
//

import XCTest
@testable import iTerm2SharedARC

final class TokenExecutorByteCountTests: XCTestCase {
    // Executes every token and records the byte counts the executor reports.
    private final class Delegate: TokenExecutorDelegate {
        private let mutex = Mutex()
        private var _tokensSeen = 0
        private var _reportedLengths = [Int]()
        private var _onToken: ((Int) -> Void)?
        private var _onDidExecute: (() -> Void)?

        // Called on the executor's queue with the number of tokens seen so far, just before
        // each token executes. Tests set it on the main thread, sometimes while the executor
        // runs, so the mutex guards it.
        var onToken: ((Int) -> Void)? {
            get { mutex.sync { _onToken } }
            set { mutex.sync { _onToken = newValue } }
        }
        // Called on the executor's queue after each report of executed bytes. The executor also
        // reports while it is paused with tokens queued (it executed none of them, so the
        // length is zero), which can happen while a test sets this on the main thread, so the
        // mutex guards it.
        var onDidExecute: (() -> Void)? {
            get { mutex.sync { _onDidExecute } }
            set { mutex.sync { _onDidExecute = newValue } }
        }

        var reportedLengths: [Int] {
            return mutex.sync { _reportedLengths }
        }

        func tokenExecutorShouldQueueTokens() -> Bool {
            return false
        }
        func tokenExecutorShouldDiscard(token: VT100Token, highPriority: Bool) -> Bool {
            let count = mutex.sync {
                _tokensSeen += 1
                return _tokensSeen
            }
            onToken?(count)
            return false
        }
        func tokenExecutorDidExecute(lengthTotal: Int, lengthExcludingInBandSignaling: Int, throughput: Int) {
            mutex.sync { _reportedLengths.append(lengthTotal) }
            onDidExecute?()
        }
        func tokenExecutorCursorCoordString() -> NSString { "" }
        func tokenExecutorSync() {}
        func tokenExecutorHandleSideEffectFlags(_ flags: Int64) {}
        func tokenExecutorWillExecuteTokens() {}
    }

    // Makes an executor with a queue of its own and no execution permits, so that it executes
    // as soon as tokens are added.
    private func makeExecutor(delegate: Delegate) -> TokenExecutor {
        let executor = TokenExecutor(VT100Terminal(),
                                     slownessDetector: SlownessDetector(),
                                     queue: iTermGCD.newMutationQueue(),
                                     ownsQueue: true,
                                     permits: nil)
        executor.delegate = delegate
        return executor
    }

    // Makes an executor like makeExecutor(delegate:) and returns its queue too.
    private func makeExecutorAndQueue(delegate: Delegate) -> (TokenExecutor, DispatchQueue) {
        let queue = iTermGCD.newMutationQueue()
        let executor = TokenExecutor(VT100Terminal(),
                                     slownessDetector: SlownessDetector(),
                                     queue: queue,
                                     ownsQueue: true,
                                     permits: nil)
        executor.delegate = delegate
        return (executor, queue)
    }

    // Parses text with the given parser, as one read from the pty, and adds its tokens as one
    // batch whose length is the read's.
    private func addRead(_ text: String, parser: VT100Parser, to executor: TokenExecutor) {
        let bytes = Array(text.utf8)
        bytes.withUnsafeBufferPointer { buffer in
            buffer.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) { pointer in
                parser.putStreamData(pointer, length: Int32(buffer.count))
            }
        }
        var vector = CVector()
        CVectorCreate(&vector, 100)
        let nonSignalingLength = parser.addParsedTokens(to: &vector)
        executor.addTokens(vector,
                           lengthTotal: bytes.count,
                           lengthExcludingInBandSignaling: Int(nonSignalingLength),
                           highPriority: false)
    }

    // Two reads that coalesce into one group: text then text wrapped in a tmux passthrough
    // wrapper (two ASCII string tokens in one array), then plain text. 15 and 3 bytes.
    private let coalescingReads = ["abc\u{1b}Ptmux;def\u{1b}\\", "ghi"]

    // Queues both reads while execution is held, so they form one group, then lets the group run
    // with onToken installed. Returns once at least `expected` bytes have been reported.
    private func runCoalescedGroup(delegate: Delegate,
                                   executor: TokenExecutor,
                                   expected: Int,
                                   onToken: @escaping (Int) -> Void) {
        let parser = VT100Parser()
        parser.encoding = String.Encoding.utf8.rawValue
        let hold = executor.pause()
        for read in coalescingReads {
            addRead(read, parser: parser, to: executor)
        }
        delegate.onToken = onToken
        let reported = expectation(description: "the group's bytes reported")
        reported.assertForOverFulfill = false
        delegate.onDidExecute = {
            if delegate.reportedLengths.reduce(0, +) >= expected {
                reported.fulfill()
            }
        }
        hold.unpause()
        wait(for: [reported], timeout: 30)
    }

    // A pause that begins while a coalesced group's gang token executes stops the executor after
    // the gang. The gang executed every token of both reads, so the group must be counted once
    // and leave the queue.
    func testACoalescedGroupPausedAfterItsGangIsCountedOnceAndRemoved() {
        let delegate = Delegate()
        let (executor, queue) = makeExecutorAndQueue(delegate: delegate)
        var unpauser: Unpauser?
        runCoalescedGroup(delegate: delegate, executor: executor, expected: 18) { count in
            if count == 1 {
                unpauser = executor.pause()
            }
        }
        let pending = queue.sync { executor.hasPendingWork }
        queue.sync { unpauser?.unpause() }
        XCTAssertEqual(delegate.reportedLengths.reduce(0, +), 18)
        XCTAssertFalse(pending, "The coalesced group stayed queued")
    }

    // Injected (high-priority) tokens that arrive while a coalesced group's gang token executes
    // stop the group after the gang. The group must be counted once and leave the queue, and the
    // injected tokens are counted too.
    func testACoalescedGroupStoppedByInjectedTokensIsCountedOnceAndRemoved() {
        let delegate = Delegate()
        let (executor, queue) = makeExecutorAndQueue(delegate: delegate)
        runCoalescedGroup(delegate: delegate, executor: executor, expected: 20) { count in
            if count == 1 {
                self.addTokens(2, to: executor, highPriority: true)
            }
        }
        let pending = queue.sync { executor.hasPendingWork }
        XCTAssertEqual(delegate.reportedLengths.reduce(0, +), 20)
        XCTAssertFalse(pending, "The coalesced group stayed queued")
    }

    // Adds `count` tokens of one byte each as one batch.
    private func addTokens(_ count: Int, to executor: TokenExecutor, highPriority: Bool = false) {
        var vector = CVector()
        CVectorCreate(&vector, Int32(count))
        for _ in 0..<count {
            let token = VT100Token()
            token.type = VT100CSI_SET_MODIFIERS
            CVectorAppendVT100Token(&vector, token)
        }
        executor.addTokens(vector,
                           lengthTotal: count,
                           lengthExcludingInBandSignaling: count,
                           highPriority: highPriority)
    }

    // A pause that begins while the last token of a batch executes (as a join from the main
    // thread can) leaves the batch fully executed. The executor removes it from its queue, so
    // this is the only chance to count its bytes.
    func testABatchFinishedJustAsExecutionPausesIsCounted() {
        let delegate = Delegate()
        let executor = makeExecutor(delegate: delegate)
        var unpauser: Unpauser?
        delegate.onToken = { count in
            if count == 3 {
                unpauser = executor.pause()
            }
        }
        let reported = expectation(description: "executed bytes reported")
        delegate.onDidExecute = { reported.fulfill() }
        addTokens(3, to: executor)
        wait(for: [reported], timeout: 30)
        XCTAssertEqual(delegate.reportedLengths, [3])
        unpauser?.unpause()
    }

    // A pause can end on another thread just after the executor stops partway through a batch
    // because of it. The batch is unfinished then, so it must be counted once, when it completes,
    // however soon the pause ends. Here the pause ends in the hook that runs between the stop and
    // the executor's decision whether to count the batch.
    func testABatchIsCountedOnceWhenAPauseEndsJustAfterExecutionStopsForIt() {
        let delegate = Delegate()
        let executor = makeExecutor(delegate: delegate)
        var unpauser: Unpauser?
        delegate.onToken = { count in
            if count == 1 {
                unpauser = executor.pause()
            }
        }
        executor.didStopExecutingGroupForTesting = {
            unpauser?.unpause()
            unpauser = nil
        }
        let reported = expectation(description: "every byte reported")
        reported.assertForOverFulfill = false
        delegate.onDidExecute = {
            if delegate.reportedLengths.reduce(0, +) >= 3 {
                reported.fulfill()
            }
        }
        addTokens(3, to: executor)
        wait(for: [reported], timeout: 30)
        XCTAssertEqual(delegate.reportedLengths.reduce(0, +), 3)
    }

    // When the last token of a batch is followed by injected (high-priority) tokens, the
    // executor switches to them. The batch it leaves is finished and must still be counted.
    func testABatchFinishedJustAsInjectedTokensArriveIsCounted() {
        let delegate = Delegate()
        let executor = makeExecutor(delegate: delegate)
        delegate.onToken = { count in
            if count == 3 {
                self.addTokens(2, to: executor, highPriority: true)
            }
        }
        let reported = expectation(description: "executed bytes reported")
        delegate.onDidExecute = { reported.fulfill() }
        addTokens(3, to: executor)
        wait(for: [reported], timeout: 30)
        XCTAssertEqual(delegate.reportedLengths, [5])
    }
}
