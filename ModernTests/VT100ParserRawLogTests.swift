//
//  VT100ParserRawLogTests.swift
//  iTerm2
//
//  A raw log holds the bytes the parser consumed. Under SSH Integration that is what the remote
//  login shell printed, without the framer's protocol around it.
//

import XCTest
@testable import iTerm2SharedARC

final class VT100ParserRawLogTests: XCTestCase {
    private let parser: VT100Parser = {
        let p = VT100Parser()
        p.encoding = String.Encoding.utf8.rawValue
        return p
    }()

    /// Parses bytes and returns exactly what the raw log gets.
    private func rawLog(_ bytes: [UInt8]) -> [UInt8] {
        bytes.withUnsafeBufferPointer { buf in
            parser.putStreamData(buf.baseAddress, length: Int32(buf.count))
        }
        var vector = CVector()
        CVectorCreate(&vector, 100)
        let consumed = NSMutableData()
        _ = parser.addParsedTokens(to: &vector, consumedBytesForLog: consumed)
        for i in 0..<CVectorCount(&vector) {
            Unmanaged.passUnretained(CVectorGetObject(&vector, i) as! VT100Token).release()
        }
        CVectorDestroy(&vector)
        return Array(consumed as Data)
    }

    private func log(_ bytes: [UInt8]) -> String {
        return String(decoding: rawLog(bytes), as: UTF8.self)
    }

    private func log(_ string: String) -> String {
        return log(Array(string.utf8))
    }

    private let hook = "\u{1b}P2000p0 boolargs -\n"

    private func osc134(_ payload: String) -> String {
        return "\u{1b}]134;:\(payload)\u{1b}\\"
    }

    /// A frame of output from the process with this pid on this channel (-1 for the login shell).
    private func frame(_ id: String, pid: Int = 100, channel: Int = -1, depth: Int = 0, _ body: String) -> String {
        return osc134("%output \(id) \(pid) \(channel) \(depth)") + body + osc134("%end \(id)")
    }

    func testOutputIsLoggedOnceWhenConsumed() {
        // The parser holds an incomplete escape sequence until the rest arrives.
        XCTAssertEqual(log("hello\u{1b}[1"), "hello")
        XCTAssertEqual(log("mX\r\n"), "\u{1b}[1mX\r\n")
    }

    func testSSHIntegrationLogsTheLoginShellsOutput() {
        XCTAssertEqual(log("before" + hook), "before")
        XCTAssertEqual(log(frame("a", "hi\u{1b}[1m") + frame("b", channel: 1, "for iTerm2") + frame("c", " there")),
                       "hi\u{1b}[1m there")
    }

    /// A shell's report for Clone Session holds a token, a key and exported variables, so it
    /// never reaches a log, valid or not, locally or over SSH Integration, even when split.
    func testCloneStateReportsAreNotLogged() {
        let report = "\u{1b}]1337;CloneState=:\(String(repeating: "a", count: 32)):J3NlY3JldCc\u{07}"
        XCTAssertEqual(log("a" + report + "b"), "ab")
        let bytes = Array(report.utf8)
        for split in 1..<bytes.count {
            parser.reset()
            XCTAssertEqual(log(Array(bytes[..<split])) + log(Array(bytes[split...])), "", "split at \(split)")
        }
        parser.reset()
        XCTAssertEqual(log(hook + frame("a", "c" + report + "d")), "cd")
        // Other OSC 1337 reports are still logged.
        parser.reset()
        XCTAssertEqual(log("\u{1b}]1337;SetUserVar=a=Yg\u{07}"), "\u{1b}]1337;SetUserVar=a=Yg\u{07}")
    }

    func testTokenDescriptionLeavesOutACloneStateReport() {
        let token = VT100Token()
        token.type = XTERMCC_SET_KVP
        token.string = "CloneState=:key:secret"
        token.kvpKey = "CloneState"
        token.kvpValue = ":key:secret"
        XCTAssertFalse(token.description.contains("secret"), token.description)
        token.kvpKey = "SetUserVar"
        XCTAssertTrue(token.description.contains("secret"), token.description)
    }

    func testAHookSplitAcrossReadsIsNotLogged() {
        let bytes = Array(hook.utf8)
        for split in 1..<bytes.count {
            parser.reset()
            XCTAssertEqual(log(Array(bytes[..<split])) + log(Array(bytes[split...])), "", "split at \(split)")
            XCTAssertEqual(log(frame("a", "hi")), "hi", "split at \(split)")
        }
    }

    // An image is one long escape sequence, which waits in the parser until it ends. Logged once,
    // in order.
    func testALongEscapeSequenceIsLoggedOnceWhenItEnds() {
        let image = "\u{1b}]1337;File=inline=1:" + String(repeating: "QUJD", count: 3000) + "\u{07}"
        var logged = ""
        for chunk in Array(image.utf8).chunked(into: 4096) {
            logged += log(chunk)
        }
        XCTAssertEqual(logged + log("after"), image + "after")
    }

    func testNestedSSHIntegrationLogsTheInnerLoginShell() {
        _ = log(hook)
        XCTAssertEqual(log(frame("a", "host1$ it2ssh host2\r\n" + hook)), "host1$ it2ssh host2\r\n")
        XCTAssertEqual(log(frame("b", frame("in", depth: 1, "host2$ "))), "host2$ ")
    }

    // The parser puts a placeholder where it can't decode a byte; the log keeps the byte.
    func testUndecodableBytesAreLoggedAsRead() {
        // 0xc3 begins a two-byte character, so the parser holds it until the next read.
        XCTAssertEqual(rawLog([0x61, 0xff, 0x62, 0xc3]) + rawLog([0x28, 0x63]),
                       [0x61, 0xff, 0x62, 0xc3, 0x28, 0x63])
    }

    // In other encodings the parser rewrites a lead byte it can't decode.
    func testUndecodableBytesInALegacyEncodingAreLoggedAsRead() {
        parser.encoding = UInt(0x80000000 | CFStringEncodings.GB_18030_2000.rawValue)
        // A character, then a lead byte without a valid second byte.
        let bytes: [UInt8] = [0x61, 0xb0, 0xa1, 0xb1, 0x20, 0x62, 0x1b, 0x5b, 0x30, 0x6d]
        XCTAssertEqual(rawLog(bytes), bytes)
    }

    func testLoggingResumesAfterUnhook() {
        _ = log(hook)
        XCTAssertEqual(log(frame("a", "remote") + "\u{1b}]135;:unhook\u{1b}\\" + "local"), "remotelocal")
    }

    // Another session's output (a pane) and the conductor's polling aren't the login shell's.
    func testOnlyTheLoginShellIsLogged() {
        _ = log(hook)
        XCTAssertEqual(log(frame("a", channel: 3, "pane") + frame("b", pid: -1000, "poll") + frame("c", "shell")),
                       "shell")
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        return stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
