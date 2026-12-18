//
//  PSMTabBarProgressSyncTests.swift
//  ModernTests
//
//  Setting a tab's progress syncs every tab's progress bar. A window updating the progress of all its tabs
//  sets each one without syncing and then syncs once, because syncing for each tab made adding a tab take
//  time proportional to the cube of the number of tabs.
//

import XCTest
@testable import iTerm2SharedARC

final class PSMTabBarProgressSyncTests: XCTestCase {
    private final class CountingTabBarControl: PSMTabBarControl {
        var numberOfSyncs = 0

        override func syncTabProgressBars() {
            numberOfSyncs += 1
            super.syncTabProgressBars()
        }
    }

    private var control: CountingTabBarControl!
    private var identifiers = [NSObject]()

    override func setUp() {
        super.setUp()
        control = CountingTabBarControl(frame: NSRect(x: 0, y: 0, width: 900, height: 24))
        control.style.tabBar = control
        identifiers = (0..<5).map { _ in NSObject() }
        for identifier in identifiers {
            let cell = PSMTabBarCell(controlView: control)!
            cell.representedObject = NSTabViewItem(identifier: identifier)
            control.cells().add(cell)
        }
        control.numberOfSyncs = 0
    }

    override func tearDown() {
        control = nil
        identifiers = []
        super.tearDown()
    }

    private func cell(for identifier: NSObject) -> PSMTabBarCell? {
        return control.cells().compactMap { $0 as? PSMTabBarCell }.first {
            ($0.representedObject as? NSTabViewItem)?.identifier as? NSObject === identifier
        }
    }

    func testSettingOneTabsProgressSyncs() {
        control.setProgress(.indeterminate, forTabWithIdentifier: identifiers[2])
        XCTAssertEqual(cell(for: identifiers[2])?.progress, .indeterminate)
        XCTAssertEqual(control.numberOfSyncs, 1)

        control.setProgress(.error, forTabWithIdentifier: identifiers[0], syncing: true)
        XCTAssertEqual(cell(for: identifiers[0])?.progress, .error)
        XCTAssertEqual(control.numberOfSyncs, 2)
    }

    func testSettingProgressWithoutSyncingSetsItAndDoesNotSync() {
        for (i, identifier) in identifiers.enumerated() {
            control.setProgress(PSMProgress(rawValue: PSMProgress.successBase.rawValue + i * 10)!,
                                forTabWithIdentifier: identifier,
                                syncing: false)
        }
        XCTAssertEqual(control.numberOfSyncs, 0)
        for (i, identifier) in identifiers.enumerated() {
            XCTAssertEqual(cell(for: identifier)?.progress.rawValue, PSMProgress.successBase.rawValue + i * 10)
        }
    }
}

// A window updating the progress of all its tabs syncs the progress bars once, not once per tab.
final class PseudoTerminalTabProgressSyncTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture?

    override func setUp() {
        super.setUp()
        let fixture = TerminalWindowTestFixture()
        for _ in 0..<5 {
            fixture.addTab()
        }
        self.fixture = fixture
    }

    override func tearDown() {
        fixture?.close()
        fixture = nil
        super.tearDown()
    }

    func testUpdatingTabProgressSyncsOnce() throws {
        let terminal = try XCTUnwrap(fixture?.terminal)
        XCTAssertEqual(terminal.numberOfTabs(), 6)
        let numberOfSyncs = try iTermTabBarControlView.countingSyncs {
            terminal.updateTabProgress()
        }
        XCTAssertEqual(numberOfSyncs, 1)
    }
}

private extension iTermTabBarControlView {
    private static var numberOfSyncs = 0

    /// Runs `body` and returns how many times any iTermTabBarControlView synced its progress bars.
    static func countingSyncs(_ body: () -> Void) throws -> Int {
        numberOfSyncs = 0
        try withExchangedMethod(iTermTabBarControlView.self,
                                #selector(iTermTabBarControlView.syncTabProgressBars),
                                #selector(iTermTabBarControlView.progressSyncTests_syncTabProgressBars),
                                body)
        return numberOfSyncs
    }

    @objc dynamic func progressSyncTests_syncTabProgressBars() {
        Self.numberOfSyncs += 1
        // The implementations are exchanged while this runs, so this calls the original method.
        progressSyncTests_syncTabProgressBars()
    }
}
