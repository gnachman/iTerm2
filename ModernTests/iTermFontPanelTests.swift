//
//  iTermFontPanelTests.swift
//  ModernTests
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

private class FontPanelSubclass: iTermFontPanel {
}

// Runs another class's -validModesForFontPanel: while a test has installed
// that implementation here.
private class ResponderStandIn: NSObject, NSFontChanging {
    @objc dynamic func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask {
        return []
    }
}

final class iTermFontPanelTests: XCTestCase {
    // Typeface, size and collection, without any of the effects.
    private let expectedModes: UInt = 0b111

    // Returns the classes passed to +[NSFontManager setFontPanelFactory:]
    // while `body` runs. A stand-in receives them, because the real method
    // changes state that the whole process shares and that cannot be read back.
    private func factoriesRegistered(during body: () -> Void) throws -> [AnyClass?] {
        let method = try XCTUnwrap(class_getClassMethod(NSFontManager.self,
                                                        NSSelectorFromString("setFontPanelFactory:")))
        var factories = [AnyClass?]()
        let standIn: @convention(block) (AnyObject, AnyClass?) -> Void = { _, factory in
            factories.append(factory)
        }
        let standInIMP = imp_implementationWithBlock(standIn)
        let original = method_setImplementation(method, standInIMP)
        defer {
            method_setImplementation(method, original)
            imp_removeBlock(standInIMP)
        }
        body()
        return factories
    }

    // Calls -validModesForFontPanel: as `cls` implements it. None of the
    // implementations use the receiver, so the stand-in can take the place of
    // an instance of a class that is expensive to make.
    private func validModes(implementedBy cls: AnyClass) throws -> UInt {
        let selector = NSSelectorFromString("validModesForFontPanel:")
        let method = try XCTUnwrap(class_getInstanceMethod(cls, selector))
        let standInMethod = try XCTUnwrap(class_getInstanceMethod(ResponderStandIn.self, selector))
        let original = method_setImplementation(standInMethod, method_getImplementation(method))
        defer {
            method_setImplementation(standInMethod, original)
        }
        return ResponderStandIn().validModesForFontPanel(makePanel()).rawValue
    }

    // NSFontManager makes its panel with this initializer.
    private func makePanel() -> iTermFontPanel {
        let panel = iTermFontPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                                   styleMask: [.titled, .closable],
                                   backing: .buffered,
                                   defer: true)
        panel.isReleasedWhenClosed = false
        return panel
    }

    func testMakeDefaultRegistersTheClassAsTheFontPanelFactory() throws {
        let factories = try factoriesRegistered {
            iTermFontPanel.makeDefault()
        }
        XCTAssertEqual(factories.map { $0.map(NSStringFromClass) }, ["iTermFontPanel"])
    }

    func testMakeDefaultSentToASubclassRegistersTheBaseClass() throws {
        let factories = try factoriesRegistered {
            FontPanelSubclass.makeDefault()
        }
        XCTAssertEqual(factories.map { $0.map(NSStringFromClass) }, ["iTermFontPanel"])
    }

    func testPanelAllowsTypefaceSizeAndCollectionOnly() throws {
        XCTAssertEqual(try validModes(implementedBy: iTermFontPanel.self),
                       expectedModes)
    }

    // The class is asked, because an NSFontPanel instance answers no even when
    // its class conforms.
    func testPanelConformsToFontChanging() {
        XCTAssertTrue(iTermFontPanel.conforms(to: NSFontChanging.self))
    }

    // The first responder decides which modes the panel offers, so these
    // classes must give the same answer as the panel.
    func testTerminalWindowControllerAllowsTheSameModes() throws {
        XCTAssertEqual(try validModes(implementedBy: PseudoTerminal.self),
                       expectedModes)
    }

    func testStatusBarSetupViewControllerAllowsTheSameModes() throws {
        XCTAssertEqual(try validModes(implementedBy: iTermStatusBarSetupViewController.self),
                       expectedModes)
    }
}
