//
//  SlowOperationGatewayRoundTripTests.swift
//  ModernTests
//
//  Round trips through the real pidinfo XPC service, including the LaunchServices lookup that
//  the ⌘-hover URL check moved out of the app (issue 13327).
//

import XCTest
@testable import iTerm2SharedARC

final class SlowOperationGatewayRoundTripTests: XCTestCase {
    private func readyGateway() -> iTermSlowOperationGateway {
        let gateway = iTermSlowOperationGateway.sharedInstance()
        let ready = XCTKVOExpectation(keyPath: "ready",
                                      object: gateway,
                                      expectedValue: true,
                                      options: [.initial, .new])
        wait(for: [ready], timeout: 30)
        return gateway
    }

    private func defaultApp(for url: URL) -> URL? {
        let gateway = readyGateway()
        let replied = expectation(description: "pidinfo replied")
        var result: URL?
        gateway.fetchDefaultApplication(for: url) { appURL in
            XCTAssertTrue(Thread.isMainThread)
            result = appURL
            replied.fulfill()
        }
        wait(for: [replied], timeout: 30)
        return result
    }

    func testFileURLGivesTheSameAppAsNSWorkspace() {
        let url = URL(fileURLWithPath: "/etc/hosts")
        let expected = NSWorkspace.shared.urlForApplication(toOpen: url)
        XCTAssertNotNil(expected)
        XCTAssertEqual(defaultApp(for: url)?.standardizedFileURL, expected?.standardizedFileURL)
    }

    func testMissingFileHasNoApp() {
        // A broken round trip also gives nil, so first show that one can give an app.
        XCTAssertNotNil(defaultApp(for: URL(fileURLWithPath: "/etc/hosts")))
        let url = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/missing.txt")
        XCTAssertNil(defaultApp(for: url))
    }

    // ⌘-hover sends a lookup on every mouse move, so lookups for one link overlap. They must all
    // get the answer rather than be turned away as if an earlier lookup were stuck.
    func testOverlappingLookupsOfOneURLAllGetTheApp() {
        let gateway = readyGateway()
        let url = URL(fileURLWithPath: "/etc/hosts")
        let count = 20
        let replied = expectation(description: "pidinfo replied to every lookup")
        replied.expectedFulfillmentCount = count
        var results = [URL?]()
        for _ in 0..<count {
            gateway.fetchDefaultApplication(for: url) { appURL in
                results.append(appURL)
                replied.fulfill()
            }
        }
        wait(for: [replied], timeout: 30)
        XCTAssertEqual(results.count, count)
        XCTAssertTrue(results.allSatisfy { $0 != nil }, "\(results)")
    }

    func testResolvePathOfDirectoryFollowsSymlinks() {
        let gateway = readyGateway()
        let replied = expectation(description: "pidinfo replied")
        var result: String?
        gateway.resolvePath(ofDirectory: "/tmp") { resolved in
            XCTAssertTrue(Thread.isMainThread)
            result = resolved
            replied.fulfill()
        }
        wait(for: [replied], timeout: 30)
        XCTAssertEqual(result, "/private/tmp")
    }
}
