//
//  SystemLogTests.swift
//  iTerm2
//
//  SLog writes to the macOS unified log as well as the retrospective ring.
//

import OSLog
import XCTest
@testable import iTerm2SharedARC

final class SystemLogTests: XCTestCase {
    func testSLogWritesToTheUnifiedLog() throws {
        let marker = "SystemLogTests-\(UUID().uuidString)"
        let start = Date()
        SLog(marker)

        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let entries = try store.getEntries(at: store.position(date: start.addingTimeInterval(-1)),
                                           matching: NSPredicate(format: "subsystem == %@ AND category == %@",
                                                                 "com.googlecode.iterm2", "SLog"))
        let messages = entries.compactMap { ($0 as? OSLogEntryLog)?.composedMessage }
        XCTAssertTrue(messages.contains { $0.contains(marker) && $0.contains("SystemLogTests.swift") },
                      "SLog message not found in the unified log")
    }

    func testSLogAlsoWritesToTheRetrospectiveRing() {
        guard !gDebugLogging.boolValue else {
            // With debug logging on, RLog writes to the debug log instead of the ring.
            return
        }
        let marker = "SystemLogTests-\(UUID().uuidString)"
        SLog(marker)
        XCTAssertTrue((iTermRetrospectiveLogString() ?? "").contains(marker))
    }
}
