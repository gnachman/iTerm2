//
//  iTermModernSavePanelTests.swift
//  ModernTests
//
//  Tests for the suggested directory of iTermModernSavePanel. Callers suggest
//  a directory through the iTermDirectoryURLSetting protocol, and the panel
//  must open the system save panel there. No panel is shown: the tests record
//  the directory the panel gives a stand-in for the system save panel.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermModernSavePanelTests: XCTestCase {
    private let documents = URL(fileURLWithPath: "/Users/example/Documents", isDirectory: true)
    private let downloads = URL(fileURLWithPath: "/Users/example/Downloads", isDirectory: true)

    private var remoteIdentity: SSHIdentity {
        return SSHIdentity(host: "remote.example.com",
                           hostname: "remote.example.com",
                           username: "someone",
                           port: 22)
    }

    func testSetDirectoryURLStoresTheGivenURL() {
        let panel = iTermModernSavePanel()
        panel.setDirectoryURL(documents)
        XCTAssertEqual(panel.directoryURL, documents)
    }

    func testSetDirectoryURLReplacesAnEarlierURL() {
        let panel = iTermModernSavePanel()
        panel.setDirectoryURL(documents)
        panel.setDirectoryURL(downloads)
        XCTAssertEqual(panel.directoryURL, downloads)
    }

    func testSystemPanelOpensInSuggestedDirectoryForLocalhost() {
        let panel = iTermModernSavePanel()
        panel.preferredSSHIdentity = .localhost
        panel.setDirectoryURL(documents)
        let systemPanel = RecordingDirectoryPanel()
        panel.applyDirectory(toSystemPanel: systemPanel)
        XCTAssertEqual(systemPanel.receivedURLs, [documents])
    }

    // The screenshot panel's Save As suggests a directory without choosing a
    // host. The system save panel only ever shows the local file system, so
    // the suggested directory applies to it.
    func testSystemPanelOpensInSuggestedDirectoryWithNoPreferredHost() {
        let panel = iTermModernSavePanel()
        panel.setDirectoryURL(documents)
        XCTAssertNil(panel.preferredSSHIdentity)
        let systemPanel = RecordingDirectoryPanel()
        panel.applyDirectory(toSystemPanel: systemPanel)
        XCTAssertEqual(systemPanel.receivedURLs, [documents])
    }

    // A directory chosen for a remote host names a path on that host, so the
    // system save panel must not be given it.
    func testSystemPanelIsNotGivenDirectoryForRemoteHost() {
        let panel = iTermModernSavePanel()
        panel.preferredSSHIdentity = remoteIdentity
        panel.setDirectoryURL(documents)
        let systemPanel = RecordingDirectoryPanel()
        panel.applyDirectory(toSystemPanel: systemPanel)
        XCTAssertEqual(systemPanel.receivedURLs, [])
    }

    // With localhost preferred and no directory suggested, the system save
    // panel is given nil, which leaves it in the directory it chooses itself.
    func testSystemPanelIsGivenNilWhenNoDirectoryWasSuggested() {
        let panel = iTermModernSavePanel()
        panel.preferredSSHIdentity = .localhost
        let systemPanel = RecordingDirectoryPanel()
        panel.applyDirectory(toSystemPanel: systemPanel)
        XCTAssertEqual(systemPanel.receivedURLs, [nil])
    }
}

// Stands in for the system save panel and records each directory it is given.
private final class RecordingDirectoryPanel: NSObject, iTermDirectoryURLSetting {
    var receivedURLs = [URL?]()

    func setDirectoryURL(_ url: URL!) {
        receivedURLs.append(url)
    }
}

// The folder a save panel remembers is stored as a local path and given to the
// system save panel the next time, so only a folder on this Mac is remembered.
final class iTermSavePanelItemRememberedDirectoryTests: XCTestCase {
    @MainActor
    func testLocalItemRemembersItsFolder() {
        let item = iTermSavePanelItem(filename: "/Users/example/Documents/out.txt", host: .localhost)
        let remembered = item.directoryToRemember
        XCTAssertEqual(remembered, "/Users/example/Documents")
    }

    // A folder on a remote host names a path on that host. Remembering it as a
    // local path would open a different folder, or none, on this Mac.
    @MainActor
    func testRemoteItemRemembersNothing() {
        let remote = SSHIdentity(host: "remote.example.com",
                                 hostname: "remote.example.com",
                                 username: "someone",
                                 port: 22)
        let item = iTermSavePanelItem(filename: "/home/someone/out.txt", host: remote)
        let remembered = item.directoryToRemember
        XCTAssertNil(remembered)
    }
}
