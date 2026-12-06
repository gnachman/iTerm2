//
//  OpenQuicklyPreviewTabNumberTests.swift
//  ModernTests
//
//  The detail line beside a session in Open Quickly's preview, and in the AI
//  chat's mention picker, names the tab that holds the session by its
//  position. That position is the tab's number whether or not the tab bar is
//  set to hide tab numbers. Nothing is put on screen.
//

import XCTest
@testable import iTerm2SharedARC

// The Open Quickly window controller's private method that builds the detail
// line, sent by name.
@objc private protocol OpenQuicklyPreviewDetail {
    @objc(previewDetailForSession:)
    func previewDetail(for session: PTYSession) -> String
}

final class OpenQuicklyPreviewTabNumberTests: XCTestCase {
    private var savedHideTabNumber = false
    private var tabViewItems = [NSTabViewItem]()

    override func setUp() {
        super.setUp()
        savedHideTabNumber = iTermPreferences.bool(forKey: kPreferenceKeyHideTabNumber)
    }

    override func tearDown() {
        iTermPreferences.setBool(savedHideTabNumber, forKey: kPreferenceKeyHideTabNumber)
        tabViewItems.removeAll()
        super.tearDown()
    }

    // Makes a session in a tab with no window, numbered `number` as the
    // window would number the tab in the second position.
    private func makeSession(inTabNumbered number: Int32) -> PTYSession {
        let session = PTYSession(synthetic: false)!
        session.view = SessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let tab = PTYTab(session: session, parentWindow: nil)!
        let item = NSTabViewItem(identifier: tab)
        tabViewItems.append(item)
        tab.tabViewItem = item
        tab.objectCount = number
        return session
    }

    private func openQuicklyDetail(for session: PTYSession) -> String {
        let controller = iTermOpenQuicklyWindowController()
        let detail = unsafeBitCast(controller, to: OpenQuicklyPreviewDetail.self)
        return detail.previewDetail(for: session)
    }

    func testOpenQuicklyNamesTheTabsPositionWhenTabNumbersAreHidden() {
        iTermPreferences.setBool(true, forKey: kPreferenceKeyHideTabNumber)
        let session = makeSession(inTabNumbered: 2)
        XCTAssertEqual(openQuicklyDetail(for: session), "Tab 2")
    }

    func testOpenQuicklyNamesTheTabsPositionWhenTabNumbersAreShown() {
        iTermPreferences.setBool(false, forKey: kPreferenceKeyHideTabNumber)
        let session = makeSession(inTabNumbered: 2)
        XCTAssertEqual(openQuicklyDetail(for: session), "Tab 2")
    }

    func testMentionPickerNamesTheTabsPositionWhenTabNumbersAreHidden() {
        iTermPreferences.setBool(true, forKey: kPreferenceKeyHideTabNumber)
        let session = makeSession(inTabNumbered: 3)
        XCTAssertEqual(ChatMentionPickerController.detail(for: session), "Tab 3")
    }

    func testMentionPickerNamesTheTabsPositionWhenTabNumbersAreShown() {
        iTermPreferences.setBool(false, forKey: kPreferenceKeyHideTabNumber)
        let session = makeSession(inTabNumbered: 3)
        XCTAssertEqual(ChatMentionPickerController.detail(for: session), "Tab 3")
    }
}
