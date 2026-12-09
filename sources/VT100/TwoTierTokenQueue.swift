//
//  TwoTierTokenQueue.swift
//  iTerm2
//
//  Created by George Nachman on 5/11/25.
//

// This contains either a non-empty list of TokenArrays which are coalescable or exactly one
// TokenArray which is not coalescable.
class TokenArrayGroup {
    let arrays: [TokenArray]
    let lengthTotal: Int
    let lengthExcludingInBandSignaling: Int
    var isEmpty: Bool {
        return arrays.isEmpty
    }
    // Whether every token of every array in the group has been consumed. This is the queue's
    // removal rule applied to the whole group: after the group is enumerated,
    // TwoTierTokenQueue.enumerateTokenArrayGroups removes the leading run of its arrays that have
    // no tokens left, so a fully consumed group leaves the queue then.
    var isFullyConsumed: Bool {
        return arrays.allSatisfy { !$0.hasNext }
    }
    let coalescable: Bool
    init(_ arrays: [TokenArray], coalescable: Bool, lengthTotal: Int, lengthExcludingInBandSignaling: Int) {
        self.arrays = arrays
        self.coalescable = coalescable
        self.lengthTotal = lengthTotal
        self.lengthExcludingInBandSignaling = lengthExcludingInBandSignaling
    }
    private var gang: VT100Token {
        it_assert(coalescable)
        let gang = VT100Token()
        gang.type = VT100_GANG
        gang.subtokens = arrays.flatMap { tokenArray in
            tokenArray.peekRemaining
        }
        return gang
    }
    var peek: VT100Token? {
        if isEmpty {
            return nil
        }
        if coalescable {
            return gang
        }
        it_assert(arrays.count == 1)
        return arrays[0].peek
    }
    // Consumes the token peek returned. Returns whether the group has another token. A
    // coalescable group's gang token holds every remaining token of every array, so consuming it
    // consumes all of them.
    func consume() -> Bool {
        if coalescable {
            for array in arrays {
                array.consumeAll()
            }
            return false
        }
        return arrays[0].consume()
    }
}

class TwoTierTokenQueue {
    static let numberOfPriorities = 2

    // Not lazy: this is read and appended to from several threads (the reader
    // thread adds tokens while the mutation queue executes them), and Swift lazy
    // initialization is not thread safe. Two threads racing the first access each
    // built their own queues, and tokens appended to the losing set were silently
    // lost, so a new session could drop its first output.
    private let queues: [Queue] = (0..<TwoTierTokenQueue.numberOfPriorities).map { _ in Queue() }

    private var nextQueueAndTokenArray: (Queue, TokenArray, Int)? {
        for (i, queue) in queues.enumerated() {
            if let tokenArray = queue.first {
                return (queue, tokenArray, i)
            }
        }
        return nil
    }

    private var nextQueueAndTokenArrayGroup: (Queue, TokenArrayGroup, Int)? {
        for (i, queue) in queues.enumerated() {
            if let group = queue.firstGroup {
                return (queue, group, i)
            }
        }
        return nil
    }

    var isEmpty: Bool {
        return queues.allSatisfy {
            $0.isEmpty
        }
    }

    // Used to hold on to unused arrays so they can be cleaned up in another queue to reduce latency.
    private var garbage: [TokenArray] = []

    // Closure returns false to stop, true to keep going
    func enumerateTokenArrayGroups(_ closure: (TokenArrayGroup, Int) -> Bool) {
        if gDebugLogging.boolValue {
            DLog("Begin number remaining=\(queues.map { $0.totalNumberRemaining })")
        }
        while let tuple = nextQueueAndTokenArrayGroup {
            let (queue, tokenArrayGroup, priority) = tuple
            let shouldContinue = closure(tokenArrayGroup, priority)
            // The group's arrays are at the head of the queue, in order, and execution consumes
            // them in order. Remove the leading run of finished ones. An array behind an
            // unfinished one stays queued even if it has no tokens left, and leaves when it
            // reaches the head, so each array is finished exactly once.
            for tokenArray in tokenArrayGroup.arrays {
                if tokenArray.hasNext {
                    break
                }
                if gDebugLogging.boolValue {
                    DLog("Token array fully consumed")
                }
                queue.removeFirst(ifIdenticalTo: tokenArray)
                tokenArray.didFinish()
                garbage.append(tokenArray)
            }
            if !shouldContinue {
                if gDebugLogging.boolValue {
                    DLog("Stopping early with number remaining=\(queues.map { $0.totalNumberRemaining })")
                }
                break
            }
        }
        // Batch the cleanup while output is flowing, but don't let a session that goes quiet hold
        // on to its last batch of tokens until it has more output.
        if garbage.count >= 16 || (!garbage.isEmpty && isEmpty) {
            let arrays = garbage
            garbage = []
            TokenArray.destroyQueue.async {
                for array in arrays {
                    array.cleanup(asyncFree: false)
                }
            }
        }
    }

    var hasHighPriorityToken: Bool {
        return !queues[0].isEmpty
    }

    func removeAll() {
        DLog("remove all")
        for i in 0..<queues.count {
            queues[i].removeAll()
        }
    }

    // Removes the tokens that weren't added with high priority. Releasing them frees their budget
    // slots.
    func removeAllNormalPriority() {
        DLog("remove all normal priority")
        queues[1].removeAll()
    }

    // Calls body with each token that came from the pty and hasn't been executed, in the order it
    // will execute, until body returns false or `limit` tokens have been seen. High-priority tokens
    // are injected rather than read, so they're left out. Call it only where the executor can't
    // run concurrently: on its queue, or while joined.
    func enumerateQueuedTokens(limit: Int, _ body: (VT100Token) -> Bool) {
        var remaining = limit
        for tokenArray in queues[1].allArrays {
            let finished = tokenArray.enumerateRemaining { token in
                guard remaining > 0 else {
                    return false
                }
                remaining -= 1
                return body(token)
            }
            if !finished {
                return
            }
        }
    }

    // Temporary, for issue 13275. Describes how far execution got through each queued pty array,
    // as consumed/count. Call only where the executor can't run concurrently.
    var progressDescriptionForTrace: String {
        let arrays = queues[1].allArrays
        if arrays.isEmpty {
            return "empty"
        }
        return arrays.prefix(4).map { "\($0.count - $0.numberRemaining)/\($0.count)" }.joined(separator: ",") +
            (arrays.count > 4 ? ",+\(arrays.count - 4)" : "")
    }

    func addTokens(_ tokenArray: TokenArray, highPriority: Bool) {
        if gDebugLogging.boolValue {
            DLog("add \(tokenArray.count) tokens, highpri=\(highPriority)")
        }
        queues[highPriority ? 0 : 1].append(tokenArray)
    }
}

fileprivate class Queue: CustomDebugStringConvertible {
    var debugDescription: String {
        return arrays.map {
            "--BEGIN ARRAY--\n" + $0.debugDescription + "\n--END ARRAY--"
        }.joined(separator: "\n\n")
    }
    private let mutex = Mutex()
    private var arrays = [TokenArray]()

    var first: TokenArray? {
        mutex.sync {
            return arrays.first
        }
    }

    var allArrays: [TokenArray] {
        mutex.sync {
            return arrays
        }
    }

    var firstGroup: TokenArrayGroup? {
        return mutex.sync { () -> TokenArrayGroup? in
            guard let firstArray = arrays.first else {
                return nil
            }
            var result = [TokenArray]()
            var lengthTotal = 0
            var lengthExcludingInBandSignaling = 0
            for i in 0..<arrays.count {
                if !arrays[i].canCoalesce(withNext: arrays[safe: i + 1]?.peek) {
                    break
                }
                result.append(arrays[i])
                lengthTotal += arrays[i].lengthTotal
                lengthExcludingInBandSignaling += arrays[i].lengthExcludingInBandSignaling
            }
            return if result.isEmpty {
                TokenArrayGroup([firstArray],
                                coalescable: false,
                                lengthTotal: firstArray.lengthTotal,
                                lengthExcludingInBandSignaling: firstArray.lengthExcludingInBandSignaling)
            } else {
                TokenArrayGroup(result,
                                coalescable: true,
                                lengthTotal: lengthTotal,
                                lengthExcludingInBandSignaling: lengthExcludingInBandSignaling)
            }
        }
    }

    func removeFirst() {
        mutex.sync {
            guard !arrays.isEmpty else {
                return
            }
            arrays.removeFirst()
        }
    }

    // Removes the first array if it is tokenArray. It may not be, because the queue can be emptied
    // while the group's tokens execute (a high-priority task run between tokens can call
    // invalidate() or discardTokensFromPTY()), and arrays read afterwards are then at its head.
    func removeFirst(ifIdenticalTo tokenArray: TokenArray) {
        mutex.sync {
            guard arrays.first === tokenArray else {
                return
            }
            arrays.removeFirst()
        }
    }

    func removeFirst(_ n: Int) {
        mutex.sync {
            guard !arrays.isEmpty else {
                return
            }
            arrays.removeFirst(n)
        }
    }

    func removeAll() {
        mutex.sync {
            arrays.removeAll()
        }
    }

    func append(_ tokenArray: TokenArray) {
        mutex.sync {
            arrays.append(tokenArray)
        }
    }

    var isEmpty: Bool {
        mutex.sync {
            return arrays.isEmpty
        }
    }

    var totalNumberRemaining: Int {
        mutex.sync {
            return arrays.map { Int($0.numberRemaining) }.reduce(0, +)
        }
    }
}
