//
//  iTermStatusBarBaseLayoutAlgorithmWidthTests.swift
//  ModernTests
//
//  The base status bar layout algorithm's statusBarWidth property reads the
//  width given to the initializer, for each layout setting.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermStatusBarBaseLayoutAlgorithmWidthTests: XCTestCase {
    private func makeAlgorithm(setting: iTermStatusBarLayoutAlgorithmSetting,
                               width: CGFloat) throws -> iTermStatusBarBaseLayoutAlgorithm {
        let algorithm = iTermStatusBarLayoutAlgorithm.makeLayoutAlgorithm(containerViews: [],
                                                                          mandatoryView: nil,
                                                                          statusBarWidth: width,
                                                                          setting: setting,
                                                                          removeEmptyComponents: false)
        return try XCTUnwrap(algorithm as? iTermStatusBarBaseLayoutAlgorithm)
    }

    func testStatusBarWidthIsTheInitializersWidth() throws {
        XCTAssertEqual(try makeAlgorithm(setting: .stable, width: 123.5).statusBarWidth, 123.5)
        XCTAssertEqual(try makeAlgorithm(setting: .tightlyPacked, width: 640).statusBarWidth, 640)
        XCTAssertEqual(try makeAlgorithm(setting: .stable, width: -2).statusBarWidth, -2)
    }

    func testStatusBarWidthIsAReadOnlyProperty() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermStatusBarBaseLayoutAlgorithm"))
        let property = try XCTUnwrap(class_getProperty(cls, "statusBarWidth"))
        let attributes = String(cString: try XCTUnwrap(property_getAttributes(property)))
            .components(separatedBy: ",")
        XCTAssertEqual(attributes.first, "Td")
        XCTAssertTrue(attributes.contains("R"), "readonly: \(attributes)")
        XCTAssertTrue(attributes.contains("N"), "nonatomic: \(attributes)")
        XCTAssertNil(class_getInstanceMethod(cls, NSSelectorFromString("setStatusBarWidth:")))
    }
}
