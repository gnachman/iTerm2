//
//  BrowserClearDataTests.swift
//  ModernTests
//
//  Clear All Data in the browser’s settings page used to erase the whole browser
//  database, which would have deleted bookmarks, named marks and site permissions
//  without saying so.
//

import XCTest
@testable import iTerm2SharedARC

final class BrowserClearDataTests: XCTestCase {
    func testDeletingHistoryKeepsEverythingElse() async throws {
        let database = await BrowserDatabase.makeEphemeralInstance()
        let url = "https://example.com/\(UUID().uuidString)"
        let guid = UUID().uuidString
        await database.recordVisit(url: url, title: "Example", sessionGuid: guid, referrerUrl: nil, transitionType: .link)
        let bookmarked = await database.addBookmark(url: url, title: "Example")
        XCTAssertTrue(bookmarked)
        let marked = await database.addNamedMark(guid: guid, url: url, name: "Mark")
        XCTAssertTrue(marked)
        let permitted = await database.savePermission(origin: url, permissionType: .camera, decision: .granted)
        XCTAssertTrue(permitted)
        let before = await database.getRecentHistory()
        XCTAssertFalse(before.isEmpty)

        let deleted = await database.deleteAllHistory()
        XCTAssertTrue(deleted)

        let history = await database.getRecentHistory()
        XCTAssertTrue(history.isEmpty)
        let topSites = await database.topVisitedUrls(limit: 5)
        XCTAssertTrue(topSites.isEmpty)
        let stillBookmarked = await database.isBookmarked(url: url)
        XCTAssertTrue(stillBookmarked)
        let mark = await database.getNamedMark(guid: guid)
        XCTAssertNotNil(mark)
        let permission = await database.getPermission(origin: url, permissionType: .camera)
        XCTAssertNotNil(permission)
    }
}
