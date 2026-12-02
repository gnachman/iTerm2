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
        // Called on the executor's queue with the number of tokens seen so far, just before
        // each token executes.
        var onToken: ((Int) -> Void)?
        // Called on the executor's queue after each report of executed bytes.
        var onDidExecute: (() -> Void)?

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
