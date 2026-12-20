//
//  LaunchRestorationFactsTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

final class LaunchRestorationFactsTests: XCTestCase {
    func testBlocksWaitForApplicationDidFinishLaunchingAndRunInOrder() {
        let facts = LaunchRestorationFacts()
        var ran = [Int]()
        facts.whenKnown { ran.append(1) }
        facts.whenKnown { ran.append(2) }
        XCTAssertFalse(facts.isKnown)
        XCTAssertTrue(ran.isEmpty)
        facts.applicationDidFinishLaunching(relaunchedByLoginWindow: false)
        XCTAssertEqual(ran, [1, 2])
        facts.whenKnown { ran.append(3) }
        XCTAssertEqual(ran, [1, 2, 3], "Runs at once when the facts are known")
    }

    func testAppKitRestoresSpacesWhenRelaunchedByLoginWindowOrAskedToRestoreAWindow() {
        let plain = LaunchRestorationFacts()
        plain.applicationDidFinishLaunching(relaunchedByLoginWindow: false)
        XCTAssertFalse(plain.appKitRestoresSpaces)

        let relaunched = LaunchRestorationFacts()
        relaunched.applicationDidFinishLaunching(relaunchedByLoginWindow: true)
        XCTAssertTrue(relaunched.appKitRestoresSpaces)

        let asked = LaunchRestorationFacts()
        asked.appKitWillRestoreWindow(identifier: "w")
        asked.applicationDidFinishLaunching(relaunchedByLoginWindow: false)
        XCTAssertTrue(asked.appKitRestoresSpaces)
    }

    func testOnlyTheFirstApplicationDidFinishLaunchingCounts() {
        let facts = LaunchRestorationFacts()
        facts.applicationDidFinishLaunching(relaunchedByLoginWindow: false)
        facts.applicationDidFinishLaunching(relaunchedByLoginWindow: true)
        XCTAssertEqual(facts.relaunchedByLoginWindow, false)
    }
}
