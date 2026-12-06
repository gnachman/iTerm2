//
//  TokenQueueCoalescingEndToEndTests.swift
//  iTerm2 ModernTests
//
//  Feeds reads through a real screen, parser, and token executor, and checks what reaches the
//  screen and how many bytes the executor reports as executed. Flow control for a framer pane
//  counts the reported bytes as consumed, so they must equal the bytes read.
//
//  The executor coalesces consecutive token arrays of plain text into one gang token. The gang
//  holds every token left in every array of its group, so consuming it must finish all of those
//  arrays, including those that had two or more tokens left. TwoTierTokenQueueCoalescingTests
//  covers the queue's side of this.
//

import XCTest
@testable import iTerm2SharedARC

final class TokenQueueCoalescingEndToEndTests: XCTestCase {
    // Feeds each read to the screen as the pty reader would and returns once everything has
    // executed. When holdUntilAllReadsArrive is true, execution is paused until every read is
    // queued, so consecutive reads are in the queue together and can coalesce, as they are when
    // output arrives faster than it executes. Returns the number of bytes the executor reported.
    private func feed(_ reads: [String],
                      to harness: TerminalTestHarness,
                      holdUntilAllReadsArrive: Bool) -> Int {
        let ledger = FramerFlowLedger(clock: { 9 })
        var unpauser: Unpauser?
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.consumptionLedger = ledger
            if holdUntilAllReadsArrive {
                unpauser = mutableState.tokenExecutor.pause()
            }
        })
        ledger.activate {}
        for read in reads {
            harness.send(Array(read.utf8))
        }
        unpauser?.unpause()
        harness.sync()
        return ledger.takeEvents().reduce(0) { total, event in
            if case let .executed(_, bytes) = event {
                return total + bytes
            }
            return total
        }
    }

    // A read that ends in CR followed by a read that begins with CR LF coalesces into one group
    // (the TTY driver doubles a CR at a read boundary, and the queue allows for it). The gang
    // executes both reads, and the bytes reported must be the bytes sent.
    func testTwoCoalescedReadsReportTheBytesSent() {
        let harness = TerminalTestHarness(width: 10, height: 4)
        let reported = feed(["abc\r", "\r\ndef\r\n"], to: harness, holdUntilAllReadsArrive: true)
        XCTAssertEqual(reported, 11)
    }

    // The same two reads must show their text once each, on two lines.
    func testTwoCoalescedReadsShowTheirText() {
        let harness = TerminalTestHarness(width: 10, height: 4)
        _ = feed(["abc\r", "\r\ndef\r\n"], to: harness, holdUntilAllReadsArrive: true)
        XCTAssertEqual(harness.screen.compactLineDump(),
                       "abc.......\n" +
                       "def.......\n" +
                       "..........\n" +
                       "..........")
    }

    // Text followed by text wrapped in a tmux passthrough wrapper (DCS tmux; ... ST) parses to two
    // ASCII string tokens in one array. The array coalesces by itself and its gang executes both
    // strings, so each must appear exactly once on the screen.
    func testTextThenTmuxWrappedTextAppearsOnce() {
        let harness = TerminalTestHarness(width: 10, height: 4)
        _ = feed(["abc\u{1b}Ptmux;def\u{1b}\\"], to: harness, holdUntilAllReadsArrive: false)
        XCTAssertEqual(harness.screen.compactLineDump(),
                       "abcdef....\n" +
                       "..........\n" +
                       "..........\n" +
                       "..........")
    }

    // The same read must be reported as the bytes sent, once.
    func testTextThenTmuxWrappedTextReportsTheBytesSent() {
        let harness = TerminalTestHarness(width: 10, height: 4)
        let reported = feed(["abc\u{1b}Ptmux;def\u{1b}\\"], to: harness, holdUntilAllReadsArrive: false)
        XCTAssertEqual(reported, 15)
    }

    // Three reads that each coalesce: text then wrapped text (two tokens), text then wrapped text
    // then text (three tokens), and plain text. They coalesce into one group. The text must
    // appear once, in order, without the executor ever building a gang token from an array
    // consumed past its end (which traps).
    func testThreeCoalescedReadsWithWrappedTextShowTheirTextOnce() {
        let harness = TerminalTestHarness(width: 10, height: 4)
        let reads = ["a\u{1b}Ptmux;x\u{1b}\\", "a\u{1b}Ptmux;x\u{1b}\\a", "b"]
        _ = feed(reads, to: harness, holdUntilAllReadsArrive: true)
        XCTAssertEqual(harness.screen.compactLineDump(),
                       "axaxab....\n" +
                       "..........\n" +
                       "..........\n" +
                       "..........")
    }

    // The same three reads must be reported as the bytes sent.
    func testThreeCoalescedReadsWithWrappedTextReportTheBytesSent() {
        let harness = TerminalTestHarness(width: 10, height: 4)
        let reads = ["a\u{1b}Ptmux;x\u{1b}\\", "a\u{1b}Ptmux;x\u{1b}\\a", "b"]
        let reported = feed(reads, to: harness, holdUntilAllReadsArrive: true)
        XCTAssertEqual(reported, 24)
    }
}
