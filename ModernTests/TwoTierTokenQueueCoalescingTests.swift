//
//  TwoTierTokenQueueCoalescingTests.swift
//  iTerm2 ModernTests
//
//  The token queue coalesces consecutive token arrays made only of plain text (ASCII strings and
//  ASCII mixed with CR LF) into one group, which executes as a single gang token. The gang holds
//  every token left in every array of the group, so once it executes, every array of the group
//  must count as finished. Each test here drives the queue as TokenExecutorImpl.executeTokenGroups
//  does when nothing pauses it, with token arrays made by the real parser from real bytes, one
//  array per read, as VT100ScreenMutableState.threadedReadTask makes them.
//

import XCTest
@testable import iTerm2SharedARC

final class TwoTierTokenQueueCoalescingTests: XCTestCase {
    // A token array that counts how many times the queue reports that it finished.
    private final class CountingTokenArray: TokenArray {
        private(set) var finishCount = 0

        override func didFinish() {
            finishCount += 1
            super.didFinish()
        }
    }

    // The tokens one read produced, and the array that holds them.
    private struct ParsedRead {
        let array: CountingTokenArray
        let tokens: [VT100Token]
        let length: Int
    }

    // What the queue delivered while it was drained.
    private struct Execution {
        // Every token executed, in order, with each gang token replaced by its subtokens.
        var executed = [VT100Token]()
        var countedBytes = 0
        var emptyGangs = 0
        // Groups delivered holding an array already consumed past its last token. Building such
        // a group's gang token traps in TokenArray.peekRemaining, so draining stops at the first.
        var groupsWithAnArrayPastItsEnd = 0
    }

    // Parses each read with one real parser, in order, and makes one token array per read that
    // produced tokens. A read whose bytes the parser holds produces no array, as in the app.
    private func parse(_ reads: [String]) -> [ParsedRead] {
        let parser = VT100Parser()
        parser.encoding = String.Encoding.utf8.rawValue
        var result = [ParsedRead]()
        for read in reads {
            let bytes = Array(read.utf8)
            bytes.withUnsafeBufferPointer { buffer in
                buffer.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) { pointer in
                    parser.putStreamData(pointer, length: Int32(buffer.count))
                }
            }
            var vector = CVector()
            CVectorCreate(&vector, 100)
            let nonSignalingLength = parser.addParsedTokens(to: &vector)
            let count = CVectorCount(&vector)
            if count == 0 {
                CVectorDestroy(&vector)
                continue
            }
            let tokens = (0..<count).map { CVectorGetObject(&vector, $0) as! VT100Token }
            let array = CountingTokenArray(vector,
                                           lengthTotal: bytes.count,
                                           lengthExcludingInBandSignaling: Int(nonSignalingLength),
                                           budget: nil)
            result.append(ParsedRead(array: array, tokens: tokens, length: bytes.count))
        }
        return result
    }

    private func makeQueue(_ reads: [ParsedRead]) -> TwoTierTokenQueue {
        let queue = TwoTierTokenQueue()
        for read in reads {
            queue.addTokens(read.array, highPriority: false)
        }
        return queue
    }

    // Drains the queue the way TokenExecutorImpl.executeTokenGroups does when nothing pauses
    // execution: it executes the group's next token and consumes it until consume() says the
    // group has no more, then counts the group's bytes. It stops instead of trapping when a group
    // holds an array consumed past its end.
    private func drain(_ queue: TwoTierTokenQueue) -> Execution {
        var result = Execution()
        queue.enumerateTokenArrayGroups { group, _ in
            if group.arrays.contains(where: { $0.numberRemaining < 0 }) {
                result.groupsWithAnArrayPastItsEnd += 1
                return false
            }
            var hasNext = true
            while hasNext, let token = group.peek {
                if token.type == VT100_GANG {
                    let subtokens = token.subtokens ?? []
                    if subtokens.isEmpty {
                        result.emptyGangs += 1
                    }
                    result.executed += subtokens
                } else {
                    result.executed.append(token)
                }
                hasNext = group.consume()
            }
            result.countedBytes += group.lengthTotal
            return true
        }
        return result
    }

    // Describes a token by its type and, for plain text, its text, so a failure shows which
    // token ran twice or went missing.
    private func describe(_ token: VT100Token) -> String {
        if token.type == VT100_ASCIISTRING || token.type == VT100_MIXED_ASCII_CR_LF {
            return "text \(token.stringForAsciiData().debugDescription)"
        }
        return "type \(token.type.rawValue)"
    }

    private func describe(_ tokens: [VT100Token]) -> [String] {
        return tokens.map { describe($0) }
    }

    // MARK: - A read that ends in CR followed by a read that begins with CR LF

    // A read that ends in CR parses to an ASCII string token and a CR token. When the next read
    // begins with CR LF, TokenArray.canCoalesce accepts the array anyway (the TTY driver doubles
    // the CR at a read boundary), so both arrays join one group. The gang executes both tokens of
    // the first array and the whole second array, so afterwards both arrays must be finished,
    // finished once each, and removed from the queue, and the two reads counted once.
    private let readEndingInCR = ["abc\r", "\r\ndef\r\n"]

    func testTwoCoalescedReadsCountTheBytesReadOnce() {
        let reads = parse(readEndingInCR)
        XCTAssertEqual(reads.count, 2, "precondition: one token array per read")
        let execution = drain(makeQueue(reads))
        XCTAssertEqual(execution.countedBytes, 11)
    }

    func testTwoCoalescedReadsFinishEachArrayExactlyOnce() {
        let reads = parse(readEndingInCR)
        _ = drain(makeQueue(reads))
        XCTAssertEqual(reads.map { $0.array.finishCount }, [1, 1])
    }

    func testTwoCoalescedReadsDeliverNoEmptyGang() {
        let reads = parse(readEndingInCR)
        let execution = drain(makeQueue(reads))
        XCTAssertEqual(execution.emptyGangs, 0)
    }

    func testTwoCoalescedReadsExecuteEachTokenExactlyOnce() {
        let reads = parse(readEndingInCR)
        let execution = drain(makeQueue(reads))
        XCTAssertEqual(describe(execution.executed), describe(reads.flatMap { $0.tokens }))
    }

    func testTwoCoalescedReadsLeaveTheQueueEmpty() {
        let reads = parse(readEndingInCR)
        let queue = makeQueue(reads)
        _ = drain(queue)
        XCTAssertTrue(queue.isEmpty)
    }

    // MARK: - A read that ends in CR followed by a read that cannot be coalesced

    // The same read ending in CR, but the next read begins with CR LF and then has an escape
    // sequence, so it cannot join a group. The first array forms a group by itself, and its gang
    // executes the text and the CR. The CR must not execute again, and each read must be counted
    // once.
    private let readEndingInCRBeforeEscapeSequence = ["abc\r", "\r\ndef\u{1b}[m"]

    func testAReadEndingInCRBeforeAnUncoalescableReadCountsTheBytesReadOnce() {
        let reads = parse(readEndingInCRBeforeEscapeSequence)
        XCTAssertEqual(reads.count, 2, "precondition: one token array per read")
        let execution = drain(makeQueue(reads))
        XCTAssertEqual(execution.countedBytes, 12)
    }

    func testAReadEndingInCRBeforeAnUncoalescableReadExecutesEachTokenExactlyOnce() {
        let reads = parse(readEndingInCRBeforeEscapeSequence)
        let execution = drain(makeQueue(reads))
        XCTAssertEqual(describe(execution.executed), describe(reads.flatMap { $0.tokens }))
    }

    // MARK: - Text after text wrapped for tmux, in one read

    // A tmux passthrough wrapper (DCS tmux; ... ST) is replaced by the tokens of what it wraps,
    // so text followed by wrapped text parses to two ASCII string tokens in one array with nothing
    // after them. Such an array coalesces by itself, and its gang executes both strings. Neither
    // string may execute again, and the read must be counted once.
    private let textThenTmuxWrappedText = ["abc\u{1b}Ptmux;def\u{1b}\\"]

    func testTextThenTmuxWrappedTextExecutesEachTokenExactlyOnce() {
        let reads = parse(textThenTmuxWrappedText)
        XCTAssertEqual(describe(reads.flatMap { $0.tokens }), ["text \"abc\"", "text \"def\""],
                       "precondition: two ASCII string tokens in one array")
        let execution = drain(makeQueue(reads))
        XCTAssertEqual(describe(execution.executed), describe(reads.flatMap { $0.tokens }))
    }

    func testTextThenTmuxWrappedTextCountsTheBytesReadOnce() {
        let reads = parse(textThenTmuxWrappedText)
        let execution = drain(makeQueue(reads))
        XCTAssertEqual(execution.countedBytes, 15)
    }

    // MARK: - Three reads that push an array past its end

    // Three reads that each coalesce: text then wrapped text (two tokens), text then wrapped text
    // then text (three tokens), and plain text (one token). They form one group whose gang
    // executes all six tokens. Every array must then be finished and removed, so that no group
    // is ever delivered holding an array whose position is past its last token (building that
    // group's gang token would trap in TokenArray.peekRemaining), and no token executes twice.
    private let readsThatPushAnArrayPastItsEnd = ["a\u{1b}Ptmux;x\u{1b}\\",
                                                  "a\u{1b}Ptmux;x\u{1b}\\a",
                                                  "b"]

    func testThreeCoalescedReadsNeverDeliverAnArrayPastItsEnd() {
        let reads = parse(readsThatPushAnArrayPastItsEnd)
        XCTAssertEqual(reads.map { $0.tokens.count }, [2, 3, 1], "precondition: token counts per read")
        let execution = drain(makeQueue(reads))
        XCTAssertEqual(execution.groupsWithAnArrayPastItsEnd, 0)
    }

    func testThreeCoalescedReadsExecuteEachTokenExactlyOnce() {
        let reads = parse(readsThatPushAnArrayPastItsEnd)
        let execution = drain(makeQueue(reads))
        XCTAssertEqual(describe(execution.executed), describe(reads.flatMap { $0.tokens }))
    }

    // MARK: - A coalesced group that stops after its gang

    // Text then text wrapped for tmux (two tokens in one array), then plain text: one group.
    private let readsForOneGroup = ["abc\u{1b}Ptmux;def\u{1b}\\", "ghi"]

    // Executes the first group's gang token and then stops enumerating, as the executor does
    // when a pause or injected tokens stop it after that token. Then drains whatever is left, as
    // the executor's next pass does.
    private func executeGangThenStop(_ queue: TwoTierTokenQueue) -> Execution {
        var gangs = 0
        queue.enumerateTokenArrayGroups { group, _ in
            if let token = group.peek {
                XCTAssertEqual(token.type, VT100_GANG, "precondition: the group is coalesced")
                gangs += 1
                _ = group.consume()
            }
            return false
        }
        XCTAssertEqual(gangs, 1, "precondition: one gang executed before the stop")
        return drain(queue)
    }

    // The gang executed every token of every array in its group, so each array must be finished
    // exactly once even though execution stopped right after the gang.
    func testACoalescedGroupStoppedAfterItsGangFinishesEachArrayOnce() {
        let reads = parse(readsForOneGroup)
        _ = executeGangThenStop(makeQueue(reads))
        XCTAssertEqual(reads.map { $0.array.finishCount }, [1, 1])
    }

    // The same group must leave the queue when execution stops right after its gang, so nothing
    // of it executes again on the next pass.
    func testACoalescedGroupStoppedAfterItsGangExecutesNothingAgain() {
        let reads = parse(readsForOneGroup)
        let execution = executeGangThenStop(makeQueue(reads))
        XCTAssertEqual(describe(execution.executed), [])
    }

    // MARK: - The queue emptied while a group executes

    // A high-priority task run between tokens can empty the queue (invalidate() or
    // discardTokensFromPTY()), and the pty reader can then add a newly read array, which is at
    // the head of the queue when the group finishes. Removing the finished group must not remove
    // that array: it must stay queued and execute.
    func testAnArrayReadAfterTheQueueIsEmptiedDuringAGroupStillExecutes() {
        let first = parse(["abc\u{1b}Ptmux;def\u{1b}\\"])
        let later = parse(["ghi"])
        let queue = makeQueue(first)
        var executed = [VT100Token]()
        var emptied = false
        queue.enumerateTokenArrayGroups { group, _ in
            var hasNext = true
            while hasNext, let token = group.peek {
                executed += token.type == VT100_GANG ? (token.subtokens ?? []) : [token]
                hasNext = group.consume()
            }
            if !emptied {
                emptied = true
                queue.removeAllNormalPriority()
                queue.addTokens(later[0].array, highPriority: false)
            }
            return true
        }
        XCTAssertEqual(describe(executed), ["text \"abc\"", "text \"def\"", "text \"ghi\""])
    }

    // MARK: - Short sequences of reads

    // Pieces of terminal output that make tokens of different kinds: plain text, lone and paired
    // CR and LF, other controls, UTF-8, an escape sequence, NUL (which ends parsing of a read),
    // DEL, text wrapped for tmux, and text with a CR LF inside.
    private let fragments = ["a", "abc", "\r", "\n", "\r\n", "\t", "\u{8}", "é", "\u{1b}[m",
                             "\u{0}", "\u{1b}Ptmux;x\u{1b}\\", "\u{7f}", "x\r\ny"]

    // Whether draining the queue built from these reads executes exactly what executing each
    // array one token at a time would, counts each read once, finishes each array once, and
    // never delivers an empty gang or an array past its end. Returns a description of the first
    // difference, or nil.
    private func differenceFromOneTokenAtATime(_ readStrings: [String]) -> String? {
        let reads = parse(readStrings)
        let execution = drain(makeQueue(reads))
        let expected = describe(reads.flatMap { $0.tokens })
        let actual = describe(execution.executed)
        if actual != expected {
            return "\(readStrings.debugDescription): executed \(actual), expected \(expected)"
        }
        let length = reads.reduce(0) { $0 + $1.length }
        if execution.countedBytes != length {
            return "\(readStrings.debugDescription): counted \(execution.countedBytes) bytes for \(length)"
        }
        let finishCounts = reads.map { $0.array.finishCount }
        if finishCounts.contains(where: { $0 != 1 }) {
            return "\(readStrings.debugDescription): arrays finished \(finishCounts) times"
        }
        if execution.emptyGangs > 0 || execution.groupsWithAnArrayPastItsEnd > 0 {
            return "\(readStrings.debugDescription): \(execution.emptyGangs) empty gangs, \(execution.groupsWithAnArrayPastItsEnd) groups past an array's end"
        }
        return nil
    }

    // Every single read of one or two fragments, and every sequence of two or three reads of one
    // fragment each, executes as if each array ran one token at a time.
    func testShortSequencesOfReadsExecuteAsIfOneTokenAtATime() {
        var cases = [[String]]()
        for first in fragments {
            cases.append([first])
            for second in fragments {
                cases.append([first + second])
                cases.append([first, second])
                for third in fragments {
                    cases.append([first, second, third])
                }
            }
        }
        let differences = cases.compactMap { differenceFromOneTokenAtATime($0) }
        XCTAssertEqual(differences.count, 0, "\(differences.count) of \(cases.count) cases differ; first: \(differences.first ?? "")")
    }
}
