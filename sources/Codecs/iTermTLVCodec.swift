//
//  iTermTLVCodec.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/20/21.
//

import Foundation

// iTermTLVEncoder writes a sequence of values as bytes, and iTermTLVDecoder reads them back in the
// same order. The bytes are saved with line metadata and external attributes in saved state and
// arrangements, so the layout must never change. Each value is written at its C width in
// little-endian byte order, which is the native order of every Mac this app runs on:
//   int and unsigned int: 4 bytes.
//   double: the 8 bytes of its IEEE 754 bit pattern.
//   BOOL: 1 byte, 1 for YES and 0 for NO.
//   NSRange: the location and then the length, 8 bytes each.
//   data: its length as a 4-byte int, followed by its bytes.
@objc(iTermTLVEncoder)
class iTermTLVEncoder: NSObject {
    // The bytes encoded so far. A byte array is cheaper to append to one byte at a time than Data.
    private var storage = [UInt8]()

    // Everything encoded so far.
    @objc var data: Data {
        Data(storage)
    }

    @objc(encodeInt:)
    func encode(_ i: Int32) {
        appendLittleEndian(UInt32(bitPattern: i))
    }

    @objc(encodeUnsignedInt:)
    func encodeUnsignedInt(_ i: UInt32) {
        appendLittleEndian(i)
    }

    // Objective-C callers may pass nil, for example the result of -dataUsingEncoding:. It is
    // written as an empty blob.
    @objc(encodeData:)
    func encodeData(_ data: Data?) {
        let data = data ?? Data()
        it_assert(data.count <= Int32.max, "Data of \(data.count) bytes is too long to encode")
        // The assertion above stops the app before a count that does not fit is narrowed.
        encode(it_narrow(data.count, to: Int32.self))
        storage.append(contentsOf: data)
    }

    @objc(encodeRange:)
    func encode(_ range: NSRange) {
        appendLittleEndian(UInt(bitPattern: range.location))
        appendLittleEndian(UInt(bitPattern: range.length))
    }

    @objc(encodeBool:)
    func encode(_ b: Bool) {
        storage.append(b ? 1 : 0)
    }

    @objc(encodeDouble:)
    func encode(_ d: Double) {
        appendLittleEndian(d.bitPattern)
    }

    private func appendLittleEndian<T: FixedWidthInteger & UnsignedInteger>(_ value: T) {
        for shift in stride(from: 0, to: T.bitWidth, by: 8) {
            // Each step keeps the low 8 bits of the value shifted right, which is one byte of it.
            // bounded-by-type: shift is below T.bitWidth, so the shift cannot overflow.
            storage.append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }
}

// Reads what iTermTLVEncoder wrote. Each decode method reads the next value. When fewer bytes
// remain than the value needs, it returns NO, writes nothing and consumes nothing, so a caller
// may stop at the end of data written by an older version that had fewer fields.
@objc(iTermTLVDecoder)
class iTermTLVDecoder: NSObject {
    // The data being read, as given.
    @objc let data: Data

    // A copy of the data's bytes, indexed from zero, which is cheaper to read than Data.
    private let bytes: [UInt8]

    // The number of bytes already read. It never exceeds bytes.count.
    private var offset = 0

    // True when every byte has been read.
    @objc var finished: Bool {
        offset >= bytes.count
    }

    // Objective-C callers may pass nil, which reads as empty data.
    @objc(initWithData:)
    init(data: Data?) {
        let data = data ?? Data()
        self.data = data
        bytes = [UInt8](data)
        super.init()
    }

    // Each decode method returns whether it read a value. Objective-C callers that read optional
    // trailing fields ignore the result, so it may be discarded.
    @discardableResult
    @objc(decodeInt:)
    // SWIFT-MIGRATION-SHIM: iTermMetadata.m and iTermExternalAttributeIndex.m, in Objective-C, pass the address of an int to fill.
    func decode(_ i: UnsafeMutablePointer<Int32>) -> Bool {
        guard let value = take(UInt32.self) else {
            return false
        }
        // SWIFT-MIGRATION-SHIM: iTermMetadata.m and iTermExternalAttributeIndex.m, in Objective-C, pass the address of an int to fill.
        i.pointee = Int32(bitPattern: value)
        return true
    }

    @discardableResult
    @objc(decodeUnsignedInt:)
    // SWIFT-MIGRATION-SHIM: iTermExternalAttributeIndex.m, in Objective-C, passes the address of an unsigned int to fill.
    func decodeUnsignedInt(_ i: UnsafeMutablePointer<UInt32>) -> Bool {
        guard let value = take(UInt32.self) else {
            return false
        }
        // SWIFT-MIGRATION-SHIM: iTermExternalAttributeIndex.m, in Objective-C, passes the address of an unsigned int to fill.
        i.pointee = value
        return true
    }

    // Returns nil when the length cannot be read, when it is negative, or when fewer bytes remain
    // than it says. In the last two cases the four bytes of the length have been consumed.
    @objc func decodeData() -> Data? {
        guard let rawLength = take(UInt32.self) else {
            return nil
        }
        let length: Int = numericCast(Int32(bitPattern: rawLength))
        guard length >= 0, length <= bytes.count - offset else {
            return nil
        }
        let start = offset
        offset += length
        return Data(bytes[start..<offset])
    }

    @discardableResult
    @objc(decodeRange:)
    // SWIFT-MIGRATION-SHIM: iTermExternalAttributeIndex.m, in Objective-C, passes the address of an NSRange to fill.
    func decode(_ range: UnsafeMutablePointer<NSRange>) -> Bool {
        // Both words must be present before either is consumed.
        guard MemoryLayout<NSRange>.size <= bytes.count - offset,
              let location = take(UInt.self),
              let length = take(UInt.self) else {
            return false
        }
        // SWIFT-MIGRATION-SHIM: iTermExternalAttributeIndex.m, in Objective-C, passes the address of an NSRange to fill.
        range.pointee = NSRange(location: Int(bitPattern: location), length: Int(bitPattern: length))
        return true
    }

    // Any nonzero byte reads as YES.
    @discardableResult
    @objc(decodeBool:)
    // SWIFT-MIGRATION-SHIM: iTermMetadata.m and iTermExternalAttributeIndex.m, in Objective-C, pass the address of a BOOL to fill.
    func decode(_ b: UnsafeMutablePointer<ObjCBool>) -> Bool {
        guard let byte = take(UInt8.self) else {
            return false
        }
        // SWIFT-MIGRATION-SHIM: iTermMetadata.m and iTermExternalAttributeIndex.m, in Objective-C, pass the address of a BOOL to fill.
        b.pointee = ObjCBool(byte != 0)
        return true
    }

    @discardableResult
    @objc(decodeDouble:)
    // SWIFT-MIGRATION-SHIM: iTermMetadata.m, in Objective-C, passes the address of a double to fill.
    func decode(_ d: UnsafeMutablePointer<Double>) -> Bool {
        guard let value = take(UInt64.self) else {
            return false
        }
        // SWIFT-MIGRATION-SHIM: iTermMetadata.m, in Objective-C, passes the address of a double to fill.
        d.pointee = Double(bitPattern: value)
        return true
    }

    // Reads the next value of type T, stored least significant byte first, and moves past it.
    // Returns nil and consumes nothing when fewer bytes remain than T needs.
    private func take<T: FixedWidthInteger & UnsignedInteger>(_ type: T.Type) -> T? {
        let size = MemoryLayout<T>.size
        guard size <= bytes.count - offset else {
            return nil
        }
        var result: T = 0
        for i in 0..<size {
            // bounded-by-type: i is below the size of T in bytes, so i * 8 is below T.bitWidth.
            result |= T(bytes[offset + i]) << (i * 8)
        }
        offset += size
        return result
    }
}
