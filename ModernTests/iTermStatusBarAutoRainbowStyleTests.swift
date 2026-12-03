//
//  iTermStatusBarAutoRainbowStyleTests.swift
//  ModernTests
//
//  The values of iTermStatusBarAutoRainbowStyle are kept in profiles and in
//  archives of a status bar's advanced configuration, under the key
//  “auto-rainbow style”, so they must never change. These tests pin each
//  case's value, the enum's unsigned integer type, and that the advanced
//  configuration stores and reads the value as that plain number.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermStatusBarAutoRainbowStyleTests: XCTestCase {
    private let dictionaryKey = "auto-rainbow style"

    private let expectedValues: [(iTermStatusBarAutoRainbowStyle, UInt)] = [
        (.disabled, 0),
        (.light, 1),
        (.dark, 2),
        (.automatic, 3)
    ]

    func testRawValues() {
        for (style, value) in expectedValues {
            XCTAssertEqual(style.rawValue, value)
        }
    }

    func testUnderlyingTypeIsUnsigned() {
        // The annotated type is the check: this line compiles only if the
        // enum's raw value is UInt, which is NSUInteger.
        let rawValue: UInt = iTermStatusBarAutoRainbowStyle.automatic.rawValue
        XCTAssertEqual(rawValue, 3)
        XCTAssertEqual(iTermStatusBarAutoRainbowStyle(rawValue: 2), .dark)
    }

    func testAdvancedConfigurationStoresTheRawValue() throws {
        for (style, value) in expectedValues {
            let configuration = iTermStatusBarAdvancedConfiguration()
            configuration.autoRainbowStyle = style
            let stored = try XCTUnwrap(configuration.dictionaryValue()[dictionaryKey] as? NSNumber)
            XCTAssertEqual(stored.uintValue, value)

            let read = iTermStatusBarAdvancedConfiguration(from: [dictionaryKey: NSNumber(value: value)])
            XCTAssertEqual(read.autoRainbowStyle, style)
        }
    }
}
