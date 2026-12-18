//
//  iTermStatusBarLayoutAlgorithmTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarLayoutAlgorithm, the abstract
//  root of the status bar layout algorithms. Its factory makes the subclass
//  that a layout setting names and returns nil for a setting it does not
//  know, which a hand-edited profile can hold. Its initializer keeps the
//  mandatory view and the flag that says whether empty components are left
//  out, and the flag can be changed afterward.
//

import XCTest
@testable import iTerm2SharedARC

// A status bar component with a view of its own and no icon.
private final class LayoutAlgorithmTestComponent: iTermStatusBarBaseComponent {
    private let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))

    override func statusBarComponentView() -> NSView { view }
    override func statusBarComponentIcon() -> NSImage? { nil }
}

final class iTermStatusBarLayoutAlgorithmTests: XCTestCase {
    private let knownSettings: [iTermStatusBarLayoutAlgorithmSetting] = [.stable, .tightlyPacked]

    private func containerView() throws -> iTermStatusBarContainerView {
        let component = LayoutAlgorithmTestComponent(configuration: [:], scope: nil)
        return try XCTUnwrap(iTermStatusBarContainerView(component: component))
    }

    private func make(_ setting: iTermStatusBarLayoutAlgorithmSetting,
                      views: [iTermStatusBarContainerView] = [],
                      mandatory: iTermStatusBarContainerView? = nil,
                      removeEmpty: Bool = false) -> iTermStatusBarLayoutAlgorithm? {
        return iTermStatusBarLayoutAlgorithm.makeLayoutAlgorithm(containerViews: views,
                                                                 mandatoryView: mandatory,
                                                                 statusBarWidth: 100,
                                                                 setting: setting,
                                                                 removeEmptyComponents: removeEmpty)
    }

    // MARK: - The factory

    // A profile can hold any integer for the setting. The factory makes no
    // algorithm for a value that names none.
    func testFactoryReturnsNilForAnUnknownSetting() throws {
        for rawValue: UInt in [2, UInt.max] {
            let setting = try XCTUnwrap(iTermStatusBarLayoutAlgorithmSetting(rawValue: rawValue))
            XCTAssertNil(make(setting, views: [try containerView()]), "raw value \(rawValue)")
        }
    }

    // MARK: - The mandatory view

    func testMandatoryViewIsTheObjectGiven() throws {
        for setting in knownSettings {
            let mandatory = try containerView()
            let other = try containerView()
            let algorithm = try XCTUnwrap(make(setting, views: [other, mandatory], mandatory: mandatory))
            XCTAssertIdentical(algorithm.mandatoryView, mandatory, "setting \(setting.rawValue)")
        }
    }

    // Having container views does not make one of them mandatory.
    func testNoMandatoryViewGivenMeansNone() throws {
        for setting in knownSettings {
            let algorithm = try XCTUnwrap(make(setting, views: [try containerView(), try containerView()]))
            XCTAssertNil(algorithm.mandatoryView, "setting \(setting.rawValue)")
        }
    }

    // MARK: - Removing empty components

    func testRemoveEmptyComponentsIsTheValueGiven() throws {
        for setting in knownSettings {
            for removeEmpty in [false, true] {
                let algorithm = try XCTUnwrap(make(setting, removeEmpty: removeEmpty))
                XCTAssertEqual(algorithm.removeEmptyComponents, removeEmpty,
                               "setting \(setting.rawValue)")
            }
        }
    }

    func testSettingRemoveEmptyComponentsChangesIt() throws {
        for setting in knownSettings {
            for initial in [false, true] {
                let algorithm = try XCTUnwrap(make(setting, removeEmpty: initial))
                algorithm.removeEmptyComponents = !initial
                XCTAssertEqual(algorithm.removeEmptyComponents, !initial,
                               "setting \(setting.rawValue), set from \(initial)")
            }
        }
    }
}
