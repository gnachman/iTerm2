//
//  iTermWebSocketFrameBuilderTests.swift
//  iTerm2
//
//  The WebSocket frame builder collects the bytes a client sends, which arrive in reads of any
//  size, cuts them into frames, joins the fragments of a fragmented message, and reports each
//  frame, each completed message and each protocol error through a block that can ask it to stop.
//  These tests feed it frames encoded by hand, as bytes in memory, including frames whose length
//  sits at each boundary of the three length encodings, frames split across reads, malformed
//  frames, and a length too large to ever arrive.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermWebSocketFrameBuilderTests: XCTestCase {
    // How a frame's header gives the payload length: in the second byte (up to 125), in the 16
    // bits that follow the value 126, or in the 64 bits that follow the value 127.
    private enum LengthEncoding {
        case sevenBit
        case sixteenBit
        case sixtyFourBit
    }

    // Encodes a frame header that declares `length` bytes of payload in the given encoding, with
    // the masking key appended when one is given. The length is written in network byte order.
    private func header(fin: Bool = true,
                        opcode: UInt8,
                        length: UInt64,
                        encoding: LengthEncoding,
                        mask: [UInt8]? = nil) -> [UInt8] {
        var bytes: [UInt8] = [(fin ? 0x80 : 0x00) | (opcode & 0x0f)]
        let maskBit: UInt8 = mask == nil ? 0x00 : 0x80
        switch encoding {
        case .sevenBit:
            bytes.append(maskBit | numericCast(length))
        case .sixteenBit:
            bytes.append(maskBit | 126)
            bytes.append(UInt8(truncatingIfNeeded: length >> 8))
            bytes.append(UInt8(truncatingIfNeeded: length))
        case .sixtyFourBit:
            bytes.append(maskBit | 127)
            for shift in stride(from: 56, through: 0, by: -8) {
                bytes.append(UInt8(truncatingIfNeeded: length >> shift))
            }
        }
        if let mask {
            bytes.append(contentsOf: mask)
        }
        return bytes
    }

    // Encodes a whole frame. The length uses the shortest encoding unless one is given. When a
    // masking key is given, the payload is masked with it as a client must do.
    private func frame(fin: Bool = true,
                       opcode: UInt8,
                       payload: [UInt8],
                       encoding: LengthEncoding? = nil,
                       mask: [UInt8]? = nil) -> [UInt8] {
        let shortest: LengthEncoding
        switch payload.count {
        case ...125:
            shortest = .sevenBit
        case ...65535:
            shortest = .sixteenBit
        default:
            shortest = .sixtyFourBit
        }
        var bytes = header(fin: fin,
                           opcode: opcode,
                           length: numericCast(payload.count),
                           encoding: encoding ?? shortest,
                           mask: mask)
        if let mask {
            bytes.append(contentsOf: payload.enumerated().map { $0.element ^ mask[$0.offset & 3] })
        } else {
            bytes.append(contentsOf: payload)
        }
        return bytes
    }

    private func text(_ string: String,
                      fin: Bool = true,
                      opcode: UInt8 = 1,
                      mask: [UInt8]? = [0x11, 0x22, 0x33, 0x44]) -> [UInt8] {
        frame(fin: fin, opcode: opcode, payload: Array(string.utf8), mask: mask)
    }

    // A payload whose bytes differ from position to position, so that a payload read from the
    // wrong offset or cut short does not compare equal.
    private func pattern(_ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ $0 / 256) }
    }

    // Sets the value that the builder reads after the block returns.
    // SWIFT-MIGRATION-SHIM: -[iTermWebSocketConnection didReceiveData:], which is in Objective-C, passes the builder a block that takes its stop flag as a BOOL pointer.
    private func setStop(_ stop: UnsafeMutablePointer<ObjCBool>, _ value: Bool) {
        // SWIFT-MIGRATION-SHIM: -[iTermWebSocketConnection didReceiveData:], which is in Objective-C, passes the builder a block that takes its stop flag as a BOOL pointer.
        stop.pointee = ObjCBool(value)
    }

    // Describes a reported frame as "opcode/fin/payload", or "error" for the nil frame that
    // reports a protocol error. A payload that is valid UTF-8 and short is shown as text, any
    // other payload as its length.
    private func describe(_ frame: iTermWebSocketFrame?) -> String {
        guard let frame else {
            return "error"
        }
        let payload = frame.payload ?? Data()
        let shown: String
        if payload.count <= 32, let string = String(data: payload, encoding: .utf8) {
            shown = string
        } else {
            shown = "\(payload.count) bytes"
        }
        return "\(frame.opcode.rawValue)/\(frame.fin ? "fin" : "more")/\(shown)"
    }

    // The frames a builder reported, in order, across any number of reads. A nil entry is a
    // protocol error.
    private final class Reported {
        var frames = [iTermWebSocketFrame?]()
    }

    // Feeds `bytes` to the builder in one call and returns the descriptions of what it reported,
    // in order. The block asks the builder to stop after the reports whose positions in this call
    // are in `stopAfter`, counting from 0. The reported frames are also added to `reported` when
    // it is given.
    private func feed(_ builder: iTermWebSocketFrameBuilder,
                      _ bytes: [UInt8],
                      stopAfter: Set<Int> = [],
                      reported: Reported? = nil) -> [String] {
        var events = [String]()
        builder.add(Data(bytes)) { frame, stop in
            let index = events.count
            events.append(self.describe(frame))
            reported?.frames.append(frame)
            self.setStop(stop, stopAfter.contains(index))
        }
        return events
    }

    // Feeds `bytes` and returns the single frame reported, failing if there is not exactly one.
    private func singleFrame(_ bytes: [UInt8],
                             file: StaticString = #filePath,
                             line: UInt = #line) -> iTermWebSocketFrame? {
        let builder = iTermWebSocketFrameBuilder()
        let reported = Reported()
        builder.add(Data(bytes)) { frame, _ in
            reported.frames.append(frame)
        }
        XCTAssertEqual(reported.frames.count, 1, file: file, line: line)
        return reported.frames.first ?? nil
    }

    // MARK: - Single frames

    func testUnmaskedFrameIsReported() {
        let builder = iTermWebSocketFrameBuilder()
        XCTAssertEqual(feed(builder, text("hello", mask: nil)), ["1/fin/hello"])
    }

    func testMaskedFrameIsUnmasked() {
        let builder = iTermWebSocketFrameBuilder()
        XCTAssertEqual(feed(builder, text("hello, world", mask: [0xa5, 0x5a, 0xff, 0x01])),
                       ["1/fin/hello, world"])
    }

    // A frame with no payload that ends exactly where the data ends is complete: the request for
    // zero payload bytes at the end of the data is answered.
    func testEmptyPayloadAtTheEndOfTheDataIsAFrame() {
        let builder = iTermWebSocketFrameBuilder()
        XCTAssertEqual(feed(builder, [0x89, 0x00]), ["9/fin/"])
        XCTAssertEqual(feed(builder, [0x8a, 0x80, 0x01, 0x02, 0x03, 0x04]), ["10/fin/"])
    }

    // MARK: - Length encodings

    // Checks that a frame whose payload has `count` bytes is reported with exactly that payload
    // when its last byte arrives, and that nothing is reported while that byte is missing.
    private func assertPayloadOfLength(_ count: Int,
                                       encoding: LengthEncoding,
                                       file: StaticString = #filePath,
                                       line: UInt = #line) {
        let payload = pattern(count)
        let bytes = frame(opcode: 2, payload: payload, encoding: encoding, mask: [0x01, 0x80, 0x7f, 0xfe])
        let builder = iTermWebSocketFrameBuilder()
        let reported = Reported()
        XCTAssertEqual(feed(builder, Array(bytes.dropLast()), reported: reported), [], file: file, line: line)
        XCTAssertEqual(feed(builder, Array(bytes.suffix(1)), reported: reported).count, 1, file: file, line: line)
        XCTAssertEqual(reported.frames.count, 1, file: file, line: line)
        XCTAssertEqual(reported.frames.first??.payload, Data(payload), file: file, line: line)
    }

    func testLargestSevenBitLength() {
        assertPayloadOfLength(125, encoding: .sevenBit)
    }

    func testSmallestSixteenBitLength() {
        assertPayloadOfLength(126, encoding: .sixteenBit)
    }

    func testLargestSixteenBitLength() {
        assertPayloadOfLength(65535, encoding: .sixteenBit)
    }

    func testSmallestSixtyFourBitLength() {
        assertPayloadOfLength(65536, encoding: .sixtyFourBit)
    }

    // The 16-bit and 64-bit lengths are read most significant byte first. 300 is 0x012c and
    // 66051 is 0x010203; read in the other order they would be far larger and the frame would
    // never be complete.
    func testLengthsAreReadInNetworkByteOrder() {
        XCTAssertEqual(singleFrame(frame(opcode: 2, payload: pattern(300)))?.payload,
                       Data(pattern(300)))
        XCTAssertEqual(singleFrame(frame(opcode: 2, payload: pattern(66051)))?.payload,
                       Data(pattern(66051)))
    }

    // A short length written in a longer encoding than it needs is accepted as it is.
    func testLengthsInLongerEncodingsThanNeededAreAccepted() {
        let builder = iTermWebSocketFrameBuilder()
        let sixteen = frame(opcode: 1, payload: Array("abc".utf8), encoding: .sixteenBit)
        let sixtyFour = frame(opcode: 1, payload: Array("de".utf8), encoding: .sixtyFourBit, mask: [1, 2, 3, 4])
        XCTAssertEqual(feed(builder, sixteen + sixtyFour), ["1/fin/abc", "1/fin/de"])
    }

    // The largest length the protocol allows is waited for like any other incomplete frame. The
    // header is consumed only once the whole frame is there, so nothing is reported however much
    // more data arrives, and the end of the frame is far beyond any offset the builder can reach.
    func testLargestAllowedLengthIsWaitedFor() {
        for mask in [nil, [UInt8]([0x89, 0x00, 0x89, 0x00])] {
            let builder = iTermWebSocketFrameBuilder()
            let bytes = header(opcode: 2, length: 0x7fff_ffff_ffff_ffff, encoding: .sixtyFourBit, mask: mask)
            XCTAssertEqual(feed(builder, bytes), [], "mask \(String(describing: mask))")
            XCTAssertEqual(feed(builder, text("more")), [], "mask \(String(describing: mask))")
        }
    }

    // MARK: - Data arriving in pieces

    // A masked frame with a 16-bit length arrives one byte per read. Nothing is reported until
    // its last byte, and then the frame is reported once with its whole payload.
    func testFrameArrivingOneByteAtATime() {
        let payload = pattern(200)
        let bytes = frame(opcode: 2, payload: payload, mask: [9, 8, 7, 6])
        let builder = iTermWebSocketFrameBuilder()
        let reported = Reported()
        for (i, byte) in bytes.enumerated() {
            let events = feed(builder, [byte], reported: reported)
            XCTAssertEqual(events, i == bytes.count - 1 ? ["2/fin/200 bytes"] : [], "after byte \(i)")
        }
        XCTAssertEqual(reported.frames.first??.payload, Data(payload))
    }

    // A frame with a 64-bit length and a masking key is split in two at every position. Whatever
    // the split, the first read reports nothing and the second reports the frame.
    func testFrameSplitAtEveryPosition() {
        let bytes = frame(opcode: 1, payload: Array("split".utf8), encoding: .sixtyFourBit, mask: [1, 2, 3, 4])
        for split in 1..<bytes.count {
            let builder = iTermWebSocketFrameBuilder()
            XCTAssertEqual(feed(builder, Array(bytes[..<split])), [], "split at \(split)")
            XCTAssertEqual(feed(builder, Array(bytes[split...])), ["1/fin/split"], "split at \(split)")
        }
    }

    func testSeveralFramesInOneRead() {
        let builder = iTermWebSocketFrameBuilder()
        XCTAssertEqual(feed(builder, text("one") + text("two", mask: nil) + [0x89, 0x00] + text("three")),
                       ["1/fin/one", "1/fin/two", "9/fin/", "1/fin/three"])
    }

    // The bytes after the last complete frame are kept and joined with the next read.
    func testCompleteFrameFollowedByPartOfTheNext() {
        let builder = iTermWebSocketFrameBuilder()
        let second = text("second")
        XCTAssertEqual(feed(builder, text("first") + second.prefix(4)), ["1/fin/first"])
        XCTAssertEqual(feed(builder, Array(second.dropFirst(4)) + text("third")),
                       ["1/fin/second", "1/fin/third"])
    }

    // A read with no data, or with nil instead of data, adds nothing but still reports the frames
    // that are already complete.
    func testEmptyAndNilReadsReportBufferedFrames() {
        let builder = iTermWebSocketFrameBuilder()
        XCTAssertEqual(feed(builder, text("a") + text("b") + text("c"), stopAfter: [0]), ["1/fin/a"])
        XCTAssertEqual(feed(builder, [], stopAfter: [0]), ["1/fin/b"])
        let reported = Reported()
        builder.add(nil) { frame, _ in
            reported.frames.append(frame)
        }
        XCTAssertEqual(reported.frames.map { describe($0) }, ["1/fin/c"])
        builder.add(nil) { frame, _ in
            reported.frames.append(frame)
        }
        XCTAssertEqual(reported.frames.map { describe($0) }, ["1/fin/c"])
    }

    // MARK: - Stopping

    // When the block asks to stop, the builder returns at once. The frames after the one that
    // stopped it stay in its buffer and are reported on the next read, before the new data.
    func testStopLeavesLaterFramesForTheNextRead() {
        let builder = iTermWebSocketFrameBuilder()
        XCTAssertEqual(feed(builder, text("a") + text("b") + text("c"), stopAfter: [0]), ["1/fin/a"])
        XCTAssertEqual(feed(builder, text("d")), ["1/fin/b", "1/fin/c", "1/fin/d"])
    }

    // A stop asked for while a control frame between fragments is reported leaves the fragmented
    // message in progress, and its remaining fragments complete it later.
    func testStopAtAControlFrameInsideAFragmentedMessageKeepsTheMessage() {
        let builder = iTermWebSocketFrameBuilder()
        let bytes = text("ab", fin: false) + text("ping", opcode: 9) + text("cd", fin: false, opcode: 0)
        XCTAssertEqual(feed(builder, bytes, stopAfter: [0]), ["9/fin/ping"])
        XCTAssertEqual(feed(builder, text("ef", opcode: 0)), ["1/fin/abcdef"])
    }

    // A stop asked for when a fragmented message is reported still ends that message, so the next
    // frame starts a new one.
    func testStopAtACompletedFragmentedMessageEndsTheMessage() {
        let builder = iTermWebSocketFrameBuilder()
        let bytes = text("ab", fin: false) + text("cd", opcode: 0) + text("new")
        XCTAssertEqual(feed(builder, bytes, stopAfter: [0]), ["1/fin/abcd"])
        XCTAssertEqual(feed(builder, []), ["1/fin/new"])
        XCTAssertEqual(feed(builder, text("x", fin: false, opcode: 2) + text("y", opcode: 0)), ["2/fin/xy"])
    }

    // MARK: - Fragmented messages

    // Fragments without FIN are joined silently; only the completed message is reported, with the
    // opcode and payload start of its first frame.
    func testFragmentsAreJoinedAndReportedOnceComplete() {
        let builder = iTermWebSocketFrameBuilder()
        XCTAssertEqual(feed(builder, text("one ", fin: false, opcode: 2)), [])
        XCTAssertEqual(feed(builder, text("two ", fin: false, opcode: 0)), [])
        XCTAssertEqual(feed(builder, text("three ", fin: false, opcode: 0)), [])
        XCTAssertEqual(feed(builder, text("four", opcode: 0)), ["2/fin/one two three four"])
    }

    // Opcodes 0xb to 0xf are reserved control opcodes. Between fragments they are reported at
    // once, as close, ping and pong are, because the 0x08 bit marks a control frame.
    func testReservedControlOpcodeInsideAFragmentedMessageIsReportedAtOnce() {
        let builder = iTermWebSocketFrameBuilder()
        let bytes = text("ab", fin: false) + text("r", opcode: 0x0b) + text("cd", opcode: 0)
        XCTAssertEqual(feed(builder, bytes), ["11/fin/r", "1/fin/abcd"])
    }

    // A control frame without FIN that arrives when no message is in progress starts a fragmented
    // message, which continuation frames then extend and complete like any other.
    func testControlFrameWithoutFinStartsAFragmentedMessage() {
        let builder = iTermWebSocketFrameBuilder()
        let bytes = text("pi", fin: false, opcode: 9) + text("ng", opcode: 0)
        XCTAssertEqual(feed(builder, bytes), ["9/fin/ping"])
    }

    // A text or binary frame inside a fragmented message is a protocol error. The builder reports
    // it and stops, whatever the block says, and does not read the frames after it in that read.
    // The rejected frame is dropped, the message stays in progress, and the next read goes on
    // from the frame after the rejected one.
    func testNewMessageInsideAFragmentedMessageIsAnError() {
        let builder = iTermWebSocketFrameBuilder()
        let bytes = text("ab", fin: false) + text("new") + text("cd", fin: false, opcode: 0)
        XCTAssertEqual(feed(builder, bytes, stopAfter: []), ["error"])
        XCTAssertEqual(feed(builder, text("ef", opcode: 0)), ["1/fin/abcdef"])
    }

    // MARK: - Malformed frames

    // A 64-bit length with its most significant bit set is a protocol error. The builder reports
    // it and stops. The header up to the length has been consumed, so the next read starts at the
    // masking key, whose bytes here read as two complete empty pings.
    func testLengthWithTheTopBitSetIsAnErrorAndConsumesItsHeader() {
        let builder = iTermWebSocketFrameBuilder()
        let bytes = header(opcode: 2,
                           length: 0x8000_0000_0000_0000,
                           encoding: .sixtyFourBit,
                           mask: [0x89, 0x00, 0x89, 0x00])
        XCTAssertEqual(feed(builder, bytes + text("after")), ["error"])
        XCTAssertEqual(feed(builder, []), ["9/fin/", "9/fin/", "1/fin/after"])
    }
}
