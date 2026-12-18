import XCTest
@testable import iTerm2SharedARC

// The bytes iTermTLVEncoder writes are saved with line metadata and external attributes in saved
// state and arrangements, so these tests pin the exact layout: each integer and double in
// little-endian byte order at its C width, a BOOL as one byte, an NSRange as two 64-bit words, and
// a data blob as a 32-bit length followed by its bytes. They also pin what iTermTLVDecoder does with
// short or malformed input, which decides how older or damaged saved data is read.
final class iTermTLVCodecTests: XCTestCase {

    // MARK: - Helpers

    private func bytes(_ data: Data) -> [UInt8] {
        return [UInt8](data)
    }

    private func decoder(_ bytes: [UInt8]) -> iTermTLVDecoder {
        return iTermTLVDecoder(data: Data(bytes))
    }

    // MARK: - Encoder

    func testNewEncoderHasNoData() {
        XCTAssertEqual(bytes(iTermTLVEncoder().data), [])
    }

    func testEncodeIntWritesFourLittleEndianBytes() {
        let encoder = iTermTLVEncoder()
        encoder.encode(Int32(0x01020304))
        encoder.encode(Int32(-2))
        XCTAssertEqual(bytes(encoder.data), [0x04, 0x03, 0x02, 0x01,
                                             0xFE, 0xFF, 0xFF, 0xFF])
    }

    func testEncodeUnsignedIntWritesFourLittleEndianBytes() {
        let encoder = iTermTLVEncoder()
        encoder.encodeUnsignedInt(0xA1B2C3D4)
        encoder.encodeUnsignedInt(UInt32.max)
        XCTAssertEqual(bytes(encoder.data), [0xD4, 0xC3, 0xB2, 0xA1,
                                             0xFF, 0xFF, 0xFF, 0xFF])
    }

    func testEncodeDoubleWritesEightLittleEndianBytes() {
        let encoder = iTermTLVEncoder()
        encoder.encode(1.5)
        encoder.encode(-0.0)
        XCTAssertEqual(bytes(encoder.data), [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF8, 0x3F,
                                             0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80])
    }

    func testEncodeBoolWritesOneByte() {
        let encoder = iTermTLVEncoder()
        encoder.encode(true)
        encoder.encode(false)
        XCTAssertEqual(bytes(encoder.data), [0x01, 0x00])
    }

    func testEncodeRangeWritesLocationThenLengthAsEightByteWords() {
        let encoder = iTermTLVEncoder()
        encoder.encode(NSRange(location: 0x0102, length: 0x03_0405_0607))
        XCTAssertEqual(bytes(encoder.data), [0x02, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                                             0x07, 0x06, 0x05, 0x04, 0x03, 0x00, 0x00, 0x00])
    }

    func testEncodeDataWritesLengthThenBytes() {
        let encoder = iTermTLVEncoder()
        encoder.encodeData(Data([0xAA, 0xBB, 0xCC]))
        encoder.encodeData(Data())
        XCTAssertEqual(bytes(encoder.data), [0x03, 0x00, 0x00, 0x00, 0xAA, 0xBB, 0xCC,
                                             0x00, 0x00, 0x00, 0x00])
    }

    // Objective-C callers can pass nil for the data, for example the result of
    // -dataUsingEncoding:. It is written as an empty blob.
    func testEncodeNilDataFromObjectiveCWritesZeroLength() {
        let encoder = iTermTLVEncoder()
        encoder.encode(true)
        _ = encoder.perform(NSSelectorFromString("encodeData:"), with: nil)
        XCTAssertEqual(bytes(encoder.data), [0x01, 0x00, 0x00, 0x00, 0x00])
    }

    // The layout a line's metadata uses: timestamp, external attributes, rtlFound, line
    // attribute, bidi direction, imageFound.
    func testEncodeMetadataSequence() {
        let encoder = iTermTLVEncoder()
        encoder.encode(2.0)
        encoder.encodeData(Data([0x7F]))
        encoder.encode(true)
        encoder.encode(Int32(3))
        encoder.encode(Int32(-1))
        encoder.encode(false)
        XCTAssertEqual(bytes(encoder.data), [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x40,
                                             0x01, 0x00, 0x00, 0x00, 0x7F,
                                             0x01,
                                             0x03, 0x00, 0x00, 0x00,
                                             0xFF, 0xFF, 0xFF, 0xFF,
                                             0x00])
    }

    // MARK: - Decoder

    func testDecoderKeepsItsData() {
        let data = Data([0x01, 0x02, 0x03])
        XCTAssertEqual(iTermTLVDecoder(data: data).data, data)
    }

    func testEmptyDecoderIsFinished() {
        XCTAssertTrue(decoder([]).finished)
    }

    func testFinishedOnlyAfterAllBytesAreRead() {
        let d = decoder([0x01, 0x00])
        var b = ObjCBool(false)
        XCTAssertFalse(d.finished)
        XCTAssertTrue(d.read(&b))
        XCTAssertFalse(d.finished)
        XCTAssertTrue(d.read(&b))
        XCTAssertTrue(d.finished)
    }

    // Objective-C callers may pass nil, which decodes as empty data.
    func testInitWithNilDataFromObjectiveCDecodesAsEmpty() throws {
        // The class object and the allocated instance are messaged through NSObjectProtocol, whose
        // perform methods are declared, rather than through AnyObject's dynamic lookup.
        let decoderClass = try XCTUnwrap((iTermTLVDecoder.self as AnyObject) as? NSObjectProtocol)
        let allocated = try XCTUnwrap(decoderClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObjectProtocol)
        let object = try XCTUnwrap(allocated.perform(NSSelectorFromString("initWithData:"), with: nil)?.takeUnretainedValue())
        guard let d = object as? iTermTLVDecoder else {
            XCTFail("initWithData: did not return a decoder")
            return
        }
        XCTAssertEqual(d.data, Data())
        XCTAssertTrue(d.finished)
        var i: Int32 = 7
        XCTAssertFalse(d.read(&i))
        XCTAssertEqual(i, 7)
    }

    func testDecodeIntReadsFourLittleEndianBytes() {
        let d = decoder([0x04, 0x03, 0x02, 0x01, 0xFE, 0xFF, 0xFF, 0xFF])
        var i: Int32 = 0
        XCTAssertTrue(d.read(&i))
        XCTAssertEqual(i, 0x01020304)
        XCTAssertTrue(d.read(&i))
        XCTAssertEqual(i, -2)
        XCTAssertTrue(d.finished)
    }

    func testDecodeUnsignedIntReadsFourLittleEndianBytes() {
        let d = decoder([0xD4, 0xC3, 0xB2, 0xA1])
        var u: UInt32 = 0
        XCTAssertTrue(d.readUnsignedInt(&u))
        XCTAssertEqual(u, 0xA1B2C3D4)
        XCTAssertTrue(d.finished)
    }

    func testDecodeDoubleReadsEightLittleEndianBytes() {
        let d = decoder([0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF8, 0x3F])
        var x = 0.0
        XCTAssertTrue(d.read(&x))
        XCTAssertEqual(x, 1.5)
        XCTAssertTrue(d.finished)
    }

    // Any nonzero byte decodes as YES, and the value written is exactly YES or NO.
    func testDecodeBoolTreatsAnyNonzeroByteAsYes() {
        let d = decoder([0x00, 0x01, 0x02, 0xFF])
        var b = ObjCBool(true)
        XCTAssertTrue(d.read(&b))
        XCTAssertFalse(b.boolValue)
        XCTAssertTrue(d.read(&b))
        XCTAssertTrue(b.boolValue)
        b = ObjCBool(false)
        XCTAssertTrue(d.read(&b))
        XCTAssertTrue(b.boolValue)
        b = ObjCBool(false)
        XCTAssertTrue(d.read(&b))
        XCTAssertTrue(b.boolValue)
        XCTAssertTrue(d.finished)
    }

    func testDecodeRangeReadsLocationThenLength() {
        let d = decoder([0x02, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                         0x07, 0x06, 0x05, 0x04, 0x03, 0x00, 0x00, 0x00])
        var r = NSRange(location: 0, length: 0)
        XCTAssertTrue(d.read(&r))
        XCTAssertEqual(r.location, 0x0102)
        XCTAssertEqual(r.length, 0x03_0405_0607)
        XCTAssertTrue(d.finished)
    }

    func testDecodeDataReadsLengthThenBytes() {
        let d = decoder([0x03, 0x00, 0x00, 0x00, 0xAA, 0xBB, 0xCC,
                         0x00, 0x00, 0x00, 0x00])
        XCTAssertEqual(d.decodeData().map { bytes($0) }, [0xAA, 0xBB, 0xCC])
        // A zero length gives empty data, not nil.
        XCTAssertEqual(d.decodeData().map { bytes($0) }, [])
        XCTAssertTrue(d.finished)
    }

    // A read that would go past the end fails, leaves the output alone, and consumes nothing.
    func testShortReadFailsWithoutConsumingOrWriting() {
        let d = decoder([0x05, 0x06, 0x07])
        var i: Int32 = 42
        XCTAssertFalse(d.read(&i))
        XCTAssertEqual(i, 42)
        var u: UInt32 = 43
        XCTAssertFalse(d.readUnsignedInt(&u))
        XCTAssertEqual(u, 43)
        var x = 44.0
        XCTAssertFalse(d.read(&x))
        XCTAssertEqual(x, 44.0)
        var r = NSRange(location: 45, length: 46)
        XCTAssertFalse(d.read(&r))
        XCTAssertEqual(r.location, 45)
        XCTAssertEqual(r.length, 46)
        XCTAssertFalse(d.finished)

        var b = ObjCBool(false)
        XCTAssertTrue(d.read(&b))
        XCTAssertTrue(b.boolValue, "The first byte, 0x05, should still be unread")
    }

    func testShortBoolReadFailsWithoutWriting() {
        let d = decoder([])
        var b = ObjCBool(true)
        XCTAssertFalse(d.read(&b))
        XCTAssertTrue(b.boolValue)
    }

    // Reading exactly up to the end succeeds.
    func testReadThatEndsExactlyAtTheEndSucceeds() {
        let d = decoder([0x01, 0x00, 0x00, 0x00])
        var i: Int32 = 0
        XCTAssertTrue(d.read(&i))
        XCTAssertEqual(i, 1)
        XCTAssertTrue(d.finished)
    }

    // A length that cannot be read fails and consumes nothing.
    func testDecodeDataWithShortLengthReturnsNilWithoutConsuming() {
        let d = decoder([0x01, 0x00])
        XCTAssertNil(d.decodeData())
        var b = ObjCBool(false)
        XCTAssertTrue(d.read(&b))
        XCTAssertTrue(b.boolValue, "The first byte, 0x01, should still be unread")
    }

    // A negative length fails after consuming the four length bytes.
    func testDecodeDataWithNegativeLengthReturnsNilAfterConsumingLength() {
        let d = decoder([0xFF, 0xFF, 0xFF, 0xFF, 0x00])
        XCTAssertNil(d.decodeData())
        var b = ObjCBool(true)
        XCTAssertTrue(d.read(&b))
        XCTAssertFalse(b.boolValue, "The byte after the length, 0x00, should be next")
        XCTAssertTrue(d.finished)
    }

    // A length longer than what remains fails after consuming the four length bytes, and leaves
    // the payload unread.
    func testDecodeDataWithShortPayloadReturnsNilAfterConsumingLength() {
        let d = decoder([0x05, 0x00, 0x00, 0x00, 0x00, 0x02])
        XCTAssertNil(d.decodeData())
        var b = ObjCBool(true)
        XCTAssertTrue(d.read(&b))
        XCTAssertFalse(b.boolValue, "The first payload byte, 0x00, should be next")
        XCTAssertTrue(d.read(&b))
        XCTAssertTrue(b.boolValue)
        XCTAssertTrue(d.finished)
    }

    // A Swift caller can pass a slice whose indices do not start at zero.
    func testDecodeFromDataSlice() {
        let whole = Data([0x09, 0x09, 0x01, 0x00, 0x00, 0x00, 0x01])
        let d = iTermTLVDecoder(data: whole[2...])
        XCTAssertEqual(bytes(d.data), [0x01, 0x00, 0x00, 0x00, 0x01])
        var i: Int32 = 0
        XCTAssertTrue(d.read(&i))
        XCTAssertEqual(i, 1)
        var b = ObjCBool(false)
        XCTAssertTrue(d.read(&b))
        XCTAssertTrue(b.boolValue)
        XCTAssertTrue(d.finished)
        XCTAssertFalse(d.read(&b))
    }

    // MARK: - Round trip

    func testRoundTripOfEveryKind() {
        let encoder = iTermTLVEncoder()
        encoder.encode(Int32.min)
        encoder.encodeUnsignedInt(UInt32.max)
        encoder.encode(Double.greatestFiniteMagnitude)
        encoder.encode(NSRange(location: Int.max, length: 0))
        encoder.encodeData(Data([1, 2, 3, 4, 5]))
        encoder.encode(true)

        let d = iTermTLVDecoder(data: encoder.data)
        var i: Int32 = 0
        var u: UInt32 = 0
        var x = 0.0
        var r = NSRange(location: 0, length: 1)
        var b = ObjCBool(false)
        XCTAssertTrue(d.read(&i))
        XCTAssertTrue(d.readUnsignedInt(&u))
        XCTAssertTrue(d.read(&x))
        XCTAssertTrue(d.read(&r))
        let blob = d.decodeData()
        XCTAssertTrue(d.read(&b))
        XCTAssertTrue(d.finished)
        XCTAssertEqual(i, Int32.min)
        XCTAssertEqual(u, UInt32.max)
        XCTAssertEqual(x, Double.greatestFiniteMagnitude)
        XCTAssertEqual(r.location, Int.max)
        XCTAssertEqual(r.length, 0)
        XCTAssertEqual(blob, Data([1, 2, 3, 4, 5]))
        XCTAssertTrue(b.boolValue)
    }

    // The per-line metadata functions in iTermMetadata.m use the codec; this pins their output.
    func testLineMetadataEncodingBytes() throws {
        var metadata = iTermMetadataDefault()
        metadata.timestamp = 2.0
        metadata.rtlFound = ObjCBool(true)
        metadata.lineAttribute = try XCTUnwrap(iTermLineAttribute(rawValue: 2))
        metadata.bidiDirection = try XCTUnwrap(iTermBidiDirection(rawValue: 1))
        metadata.imageFound = ObjCBool(false)
        let data = iTermMetadataEncodeToData(metadata)
        XCTAssertEqual(bytes(data), [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x40,
                                     0x00, 0x00, 0x00, 0x00,
                                     0x01,
                                     0x02, 0x00, 0x00, 0x00,
                                     0x01, 0x00, 0x00, 0x00,
                                     0x00])
        let decoded = iTermMetadataDecodedFromData(data)
        XCTAssertEqual(decoded.timestamp, 2.0)
        XCTAssertTrue(decoded.rtlFound.boolValue)
        XCTAssertEqual(decoded.lineAttribute.rawValue, 2)
        XCTAssertEqual(decoded.bidiDirection.rawValue, 1)
        XCTAssertFalse(decoded.imageFound.boolValue)
    }
}

// The decoder's methods take a pointer to the variable to fill, because Objective-C callers pass
// the address of a local. These wrappers let the tests pass a Swift variable instead, so each
// conversion to a pointer happens in one place.
private extension iTermTLVDecoder {
    func read(_ value: inout Int32) -> Bool {
        // SWIFT-MIGRATION-SHIM: decode(_:) takes a pointer because iTermMetadata.m and iTermExternalAttributeIndex.m, in Objective-C, pass the address of an int.
        decode(&value)
    }

    func readUnsignedInt(_ value: inout UInt32) -> Bool {
        // SWIFT-MIGRATION-SHIM: decodeUnsignedInt(_:) takes a pointer because iTermExternalAttributeIndex.m, in Objective-C, passes the address of an unsigned int.
        decodeUnsignedInt(&value)
    }

    func read(_ value: inout Double) -> Bool {
        // SWIFT-MIGRATION-SHIM: decode(_:) takes a pointer because iTermMetadata.m, in Objective-C, passes the address of a double.
        decode(&value)
    }

    func read(_ value: inout NSRange) -> Bool {
        // SWIFT-MIGRATION-SHIM: decode(_:) takes a pointer because iTermExternalAttributeIndex.m, in Objective-C, passes the address of an NSRange.
        decode(&value)
    }

    func read(_ value: inout ObjCBool) -> Bool {
        // SWIFT-MIGRATION-SHIM: decode(_:) takes a pointer because iTermMetadata.m and iTermExternalAttributeIndex.m, in Objective-C, pass the address of a BOOL.
        decode(&value)
    }
}
