//
//  KittyBase64Tests.swift
//  iTerm2
//
//  KittyBase64 decodes the payload of a kitty graphics command as kitty does. The expected bytes
//  in the table below are what kitty's own decoder produced for each input: base64_decode8 from
//  kitty/base64.h at tag v0.51.1, built with kitty's copy of libbase64 and run on these inputs.
//

import XCTest
@testable import iTerm2SharedARC

final class KittyBase64Tests: XCTestCase {
    private func hex(_ data: Data) -> String {
        return data.map { String(format: "%02x", $0) }.joined()
    }

    func testDecodesAsKittyDoes() {
        let cases: [(input: String, expected: String)] = [
            ("", ""),
            ("AAAA", "000000"),
            ("QUJD", "414243"),
            ("QUJDRA", "41424344"),
            ("QUJDRA==", "41424344"),
            ("QUJDRA=", "41424344"),
            ("QUJDR", "414243"),
            ("QUJD!!!!QUJD", "414243"),
            ("QUJD\nQUJD", "414243"),
            ("QUJD\r\nQUJD", "414243"),
            ("QUJD QUJD", "414243"),
            ("QU==QUJD", "41"),
            ("@@@@", ""),
            ("QUJD-_", "414243"),
            ("Q", ""),
            ("QQ", "41"),
            ("QUI", "4142"),
            ("QUI=", "4142"),
            ("QUI=QUJD", "4142"),
            ("QQ==", "41"),
            ("QQ==QUJD", "41"),
            ("Q===", ""),
            ("QUJDQ", "414243"),
            ("QUJDQQ", "41424341"),
            ("QUJDQUI", "4142434142"),
            ("=QUJD", ""),
            ("QUJD=", "414243"),
            ("QUJD==QUJD", "414243"),
            ("QUJ\u{01}D", "4142"),
            ("QR==", "41"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(hex(KittyBase64.decodedPrefix(input)), expected, "input: \(input.debugDescription)")
        }
    }

    // For valid base64, with or without padding, the result is the same as Foundation's.
    func testValidBase64DecodesAsFoundationDoes() {
        var lengths = Array(0...300)
        lengths += [3 * 1024, 4096 - 1, 4096, 4096 + 1, 57 * 100, 48 * 100]
        for length in lengths {
            let data = Data((0..<length).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) })
            let padded = data.base64EncodedString()
            XCTAssertEqual(Data(base64Encoded: padded), data)
            XCTAssertEqual(KittyBase64.decodedPrefix(padded), data, "length \(length), padded")
            var unpadded = padded
            while unpadded.hasSuffix("=") {
                unpadded.removeLast()
            }
            XCTAssertEqual(KittyBase64.decodedPrefix(unpadded), data, "length \(length), unpadded")
            XCTAssertEqual(unpadded.base64DecodedData, data, "length \(length), Foundation unpadded")
        }
    }

    // Every byte value of the alphabet decodes to its own 6-bit value.
    func testEveryAlphabetCharacterDecodes() {
        let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        XCTAssertEqual(KittyBase64.decodedPrefix(alphabet).count, 48)
        XCTAssertEqual(KittyBase64.decodedPrefix(alphabet), Data(base64Encoded: alphabet))
    }
}
