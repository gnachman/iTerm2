//
//  PTYSessionSurrogatePairInputTests.swift
//  iTerm2
//

import XCTest
@testable import iTerm2SharedARC

// Issue 13272: programs such as Hammerspoon type an emoji as two key events, each with half of a
// surrogate pair. A lone half encodes to nil, and queueing that nil while input was deferred raised
// an exception.
@MainActor
final class PTYSessionSurrogatePairInputTests: XCTestCase {
    private final class RecordingTask: PTYTask {
        var writes = [Data]()

        override func write(_ data: Data!) {
            writes.append(data ?? Data())
        }
    }

    private let emoji = Data([0xf0, 0x9f, 0x98, 0x84])
    private let report = Data("\u{1b}[0n".utf8)
    private var session: PTYSession!
    private var task: RecordingTask!

    override func setUp() async throws {
        session = PTYSession(synthetic: false)!
        task = RecordingTask()
        session.shell = task
    }

    override func tearDown() async throws {
        session = nil
        task = nil
    }

    private func type(_ codeUnit: unichar) {
        let string = NSString(characters: [codeUnit], length: 1) as String
        session.writeTaskNoBroadcast(string,
                                     encoding: String.Encoding.utf8.rawValue,
                                     forceEncoding: true,
                                     reporting: false)
    }

    private func typeHighSurrogate() {
        type(0xd83d)
    }

    private func typeLowSurrogate() {
        type(0xde04)
    }

    private func sendReport() {
        session.writeLatin1EncodedData(report, broadcastAllowed: false, reporting: true)
    }

    func testPairIsJoinedWhenWrittenImmediately() {
        typeHighSurrogate()
        XCTAssertEqual(task.writes, [])
        typeLowSurrogate()
        XCTAssertEqual(task.writes, [emoji])
    }

    func testPairIsJoinedWhenDeferred() {
        session.triggerSessionSetBufferInput(true)
        typeHighSurrogate()
        typeLowSurrogate()
        XCTAssertEqual(task.writes, [])

        session.triggerSessionSetBufferInput(false)
        XCTAssertEqual(task.writes, [emoji])
    }

    func testReportBetweenHalvesDoesNotBreakDeferredPair() {
        session.triggerSessionSetBufferInput(true)
        typeHighSurrogate()
        sendReport()
        typeLowSurrogate()
        XCTAssertEqual(task.writes, [report])

        session.triggerSessionSetBufferInput(false)
        XCTAssertEqual(task.writes, [report, emoji])
    }

    func testOrphanLowSurrogateIsDroppedWhenDeferred() {
        session.triggerSessionSetBufferInput(true)
        typeLowSurrogate()
        type(0x61)

        session.triggerSessionSetBufferInput(false)
        XCTAssertEqual(task.writes, [Data("a".utf8)])
    }
}
