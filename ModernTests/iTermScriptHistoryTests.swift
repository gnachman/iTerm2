//
//  iTermScriptHistoryTests.swift
//  iTerm2 ModernTests
//
//  Removing terminated (non-running) entries from the Script Console history
//  leaves running entries and persistent pseudo-entries untouched.
//

import XCTest
@testable import iTerm2SharedARC

// An empty protobuf message has a valid zero-length payload.
private let receivedMessageUserInfo: [String: Any] = ["request": ITMClientOriginatedMessage(),
                                                      "data": Data()]

final class iTermScriptHistoryTests: XCTestCase {
    private func makeEntry(_ name: String) -> iTermScriptHistoryEntry {
        return iTermScriptHistoryEntry(name: name,
                                       fullPath: nil,
                                       identifier: name,
                                       relaunch: nil)
    }

    func testRemoveTerminatedEntriesKeepsRunningAndPersistent() {
        let history = iTermScriptHistory()
        // Fresh history already contains the persistent global entry, which is
        // always "running" and must survive.
        let persistentCount = history.entries.count

        let running = makeEntry("running")
        let stopped = makeEntry("stopped")
        history.addEntry(running)
        history.addEntry(stopped)
        stopped.stopRunning()

        history.removeTerminatedEntries()

        XCTAssertTrue(history.entries.contains(running))
        XCTAssertFalse(history.entries.contains(stopped))
        XCTAssertEqual(history.entries.count, persistentCount + 1)
    }

    func testRemoveTerminatedEntriesIsNoOpWhenNothingTerminated() {
        let history = iTermScriptHistory()
        let running = makeEntry("running")
        history.addEntry(running)
        let before = history.entries.count

        history.removeTerminatedEntries()

        XCTAssertEqual(history.entries.count, before)
        XCTAssertTrue(history.entries.contains(running))
    }

    func testRemoveHistoryEntryRemovesOnlyThatEntry() {
        let history = iTermScriptHistory()
        let a = makeEntry("a")
        let b = makeEntry("b")
        history.addEntry(a)
        history.addEntry(b)

        history.removeEntry(a)

        XCTAssertFalse(history.entries.contains(a))
        XCTAssertTrue(history.entries.contains(b))
    }

    func testAddingTheSameEntryTwiceKeepsOneCopy() {
        let history = iTermScriptHistory()
        let entry = makeEntry("entry")
        history.addEntry(entry)
        history.addEntry(entry)

        XCTAssertEqual(history.entries.filter { $0 === entry }.count, 1)
    }

    func testTerminatedEntriesAreCappedOldestFirst() {
        let history = iTermScriptHistory()
        let running = makeEntry("running")
        history.addEntry(running)
        var stopped = [iTermScriptHistoryEntry]()
        for i in 0..<250 {
            let entry = makeEntry("stopped \(i)")
            history.addEntry(entry)
            entry.stopRunning()
            stopped.append(entry)
        }
        // The limit is enforced when an entry is added.
        history.addEntry(makeEntry("trigger"))

        let terminated = history.entries.filter { !$0.isRunning }
        XCTAssertEqual(terminated.count, 200)
        XCTAssertTrue(history.entries.contains(running))
        XCTAssertFalse(history.entries.contains(stopped[49]))
        XCTAssertTrue(history.entries.contains(stopped[50]))
        XCTAssertTrue(history.entries.contains(stopped[249]))
    }

    func testStoppedEntryStopsLoggingAPITraffic() {
        let running = makeEntry(UUID().uuidString)
        let stopped = makeEntry(UUID().uuidString)
        stopped.stopRunning()

        for entry in [running, stopped] {
            NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerDidReceiveMessage),
                                            object: entry.identifier,
                                            userInfo: receivedMessageUserInfo)
        }

        XCTAssertEqual(running.callEntries.count, 1)
        XCTAssertEqual(stopped.callEntries.count, 0)
    }

    func testCallEntriesDescribeTheWireData() throws {
        let entry = makeEntry(UUID().uuidString)
        let request = ITMClientOriginatedMessage()
        request.id_p = 1234
        let requestData = try XCTUnwrap(request.data())
        request.id_p = 42
        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerDidReceiveMessage),
                                        object: entry.identifier,
                                        userInfo: ["request": request, "data": requestData])
        let response = ITMServerOriginatedMessage()
        response.id_p = 5678
        let responseData = try XCTUnwrap(response.data())
        response.id_p = 42
        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerWillSendMessage),
                                        object: entry.identifier,
                                        userInfo: ["message": response, "data": responseData])

        let calls = entry.callEntries
        XCTAssertEqual(calls.count, 2)
        let sent = try XCTUnwrap(calls.first)
        let received = try XCTUnwrap(calls.last)
        XCTAssertTrue(sent.hasPrefix("Script → iTerm2 "))
        XCTAssertTrue(sent.contains("id: 1234"), sent)
        XCTAssertTrue(received.hasPrefix("Script ← iTerm2 "))
        XCTAssertTrue(received.contains("id: 5678"), received)
        XCTAssertEqual(entry.callEntries, calls)
    }

    func testMissingPayloadsFallBackToTheMessage() throws {
        let entry = makeEntry(UUID().uuidString)
        let request = ITMClientOriginatedMessage()
        request.id_p = 1234
        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerDidReceiveMessage),
                                        object: entry.identifier,
                                        userInfo: ["request": request])
        let response = ITMServerOriginatedMessage()
        response.id_p = 5678
        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerWillSendMessage),
                                        object: entry.identifier,
                                        userInfo: ["message": response])

        let calls = entry.callEntries
        XCTAssertEqual(calls.count, 2)
        let sent = try XCTUnwrap(calls.first)
        let received = try XCTUnwrap(calls.last)
        XCTAssertTrue(sent.hasPrefix("Script → iTerm2 "))
        XCTAssertTrue(sent.contains("Could not serialize"), sent)
        XCTAssertTrue(sent.contains("id: 1234"), sent)
        XCTAssertTrue(received.hasPrefix("Script ← iTerm2 "))
        XCTAssertTrue(received.contains("Could not serialize"), received)
        XCTAssertTrue(received.contains("id: 5678"), received)
    }

    func testNotificationsWithoutPayloadOrMessageAreSkipped() {
        let entry = makeEntry(UUID().uuidString)
        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerDidReceiveMessage),
                                        object: entry.identifier,
                                        userInfo: [:])
        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerWillSendMessage),
                                        object: entry.identifier,
                                        userInfo: nil)
        XCTAssertTrue(entry.callEntries.isEmpty)
    }

    func testUnparseablePayloadSaysSo() throws {
        let entry = makeEntry(UUID().uuidString)
        // 0xFF starts a field with an invalid wire type.
        let garbage = Data([0xFF, 0xFF, 0xFF])
        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerDidReceiveMessage),
                                        object: entry.identifier,
                                        userInfo: ["request": ITMClientOriginatedMessage(), "data": garbage])
        let call = try XCTUnwrap(entry.callEntries.first)
        XCTAssertTrue(call.contains("Could not parse this 3-byte message"), call)
        XCTAssertEqual(entry.callEntries, [call])
    }

    // A connection that reuses a closed connection's key (it2 over SSH, or a
    // client reconnecting) resumes the old entry, which must log again.
    func testResumedEntryLogsAPITrafficAgain() {
        let entry = makeEntry(UUID().uuidString)
        entry.stopRunning()
        entry.resumeRunning()

        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerDidReceiveMessage),
                                        object: entry.identifier,
                                        userInfo: receivedMessageUserInfo)

        XCTAssertTrue(entry.isRunning)
        XCTAssertEqual(entry.callEntries.count, 1)
    }

    func testResumedEntryIsNotEvictedAsTerminated() {
        let history = iTermScriptHistory()
        let resumed = makeEntry("resumed")
        history.addEntry(resumed)
        resumed.stopRunning()
        resumed.resumeRunning()
        for i in 0..<250 {
            let entry = makeEntry("stopped \(i)")
            history.addEntry(entry)
            entry.stopRunning()
        }
        history.addEntry(makeEntry("trigger"))

        XCTAssertTrue(history.entries.contains(resumed))
    }

    func testResumingARunningEntryRegistersOnce() {
        let entry = makeEntry(UUID().uuidString)
        entry.resumeRunning()

        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerDidReceiveMessage),
                                        object: entry.identifier,
                                        userInfo: receivedMessageUserInfo)

        XCTAssertEqual(entry.callEntries.count, 1)
    }

    func testResumingClearsTerminatedByUser() {
        let entry = makeEntry(UUID().uuidString)
        entry.terminatedByUser = true
        entry.stopRunning()

        entry.resumeRunning()

        XCTAssertFalse(entry.terminatedByUser)
    }

    private func postReceivedMessage(for entry: iTermScriptHistoryEntry) {
        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerDidReceiveMessage),
                                        object: entry.identifier,
                                        userInfo: receivedMessageUserInfo)
    }

    func testEntryStaysRunningUntilItsLastConnectionCloses() {
        let history = iTermScriptHistory()
        let entry = makeEntry(UUID().uuidString)
        history.addEntry(entry)
        entry.connectionDidOpen(withPIDs: nil)  // A
        entry.connectionDidOpen(withPIDs: nil)  // B

        entry.connectionDidClose()  // A
        XCTAssertTrue(entry.isRunning)
        postReceivedMessage(for: entry)
        XCTAssertEqual(entry.callEntries.count, 1)
        for i in 0..<201 {
            let stopped = makeEntry("stopped \(i)")
            history.addEntry(stopped)
            stopped.stopRunning()
        }
        history.addEntry(makeEntry("trigger"))
        XCTAssertTrue(history.entries.contains(entry))

        entry.connectionDidClose()  // B
        XCTAssertFalse(entry.isRunning)
        postReceivedMessage(for: entry)
        XCTAssertEqual(entry.callEntries.count, 1)
    }

    func testConnectionOpeningOnAStoppedEntryResumesIt() {
        let entry = makeEntry(UUID().uuidString)
        entry.connectionDidOpen(withPIDs: nil)
        entry.connectionDidClose()
        XCTAssertFalse(entry.isRunning)

        entry.connectionDidOpen(withPIDs: nil)
        XCTAssertTrue(entry.isRunning)
        postReceivedMessage(for: entry)
        XCTAssertEqual(entry.callEntries.count, 1)
    }

    // Stopping for any other reason, like the API shutting down, forgets open
    // connections so a close that never arrives can't keep the entry alive.
    func testStoppingForgetsOpenConnections() {
        let entry = makeEntry(UUID().uuidString)
        entry.connectionDidOpen(withPIDs: nil)
        entry.connectionDidOpen(withPIDs: nil)
        entry.stopRunning()

        entry.connectionDidOpen(withPIDs: nil)
        entry.connectionDidClose()
        XCTAssertFalse(entry.isRunning)
    }

    // An entry made outside connectionAccepted: (a launched script's) may see a
    // close without a matching open; that still stops it.
    func testCloseWithoutOpenStops() {
        let entry = makeEntry(UUID().uuidString)
        entry.connectionDidClose()
        XCTAssertFalse(entry.isRunning)
    }

    // These pids are never signaled: nothing here posts the API shutdown
    // notification, which other objects in the test host also observe.

    func testAdHocEntryStopsObservingShutdownWhenItsConnectionCloses() {
        let entry = makeEntry(UUID().uuidString)
        entry.connectionDidOpen(withPIDs: [111])
        XCTAssertTrue(entry.observesAPIShutdown)

        entry.connectionDidClose()

        XCTAssertFalse(entry.observesAPIShutdown)
    }

    // A launched script can outlive its connection, for example while it waits
    // to reconnect, and must still be killed if the API shuts down.
    func testLaunchedEntryObservesShutdownUntilItsProcessExits() {
        let entry = makeEntry(UUID().uuidString)
        entry.trackProcess(111)
        entry.connectionDidOpen(withPIDs: [111])
        entry.connectionDidClose()

        XCTAssertFalse(entry.isRunning)
        XCTAssertTrue(entry.observesAPIShutdown)

        entry.processDidExit()
        XCTAssertFalse(entry.observesAPIShutdown)
    }

    // Clear Terminated is enabled only for finished entries, so the console
    // must hear when a stopped entry's process exits.
    func testProcessExitOfAStoppedEntryPostsDidChange() {
        let entry = makeEntry(UUID().uuidString)
        entry.trackProcess(111)
        entry.connectionDidOpen(withPIDs: [111])
        entry.connectionDidClose()
        XCTAssertFalse(entry.isFinished)

        let posted = expectation(forNotification: .iTermScriptHistoryEntryDidChange,
                                 object: entry)
        entry.processDidExit()

        wait(for: [posted], timeout: 0)
        XCTAssertTrue(entry.isFinished)
    }

    func testProcessExitStopsARunningEntry() {
        let entry = makeEntry(UUID().uuidString)
        entry.trackProcess(111)

        entry.processDidExit()

        XCTAssertFalse(entry.isRunning)
        XCTAssertFalse(entry.observesAPIShutdown)
    }

    func testReconnectingAdHocEntryTakesTheNewPIDs() {
        let entry = makeEntry(UUID().uuidString)
        entry.connectionDidOpen(withPIDs: [111])
        entry.connectionDidClose()

        entry.connectionDidOpen(withPIDs: [222])

        XCTAssertEqual(entry.onlyPid, 222)
    }

    func testReconnectingLaunchedEntryKeepsTheLaunchedPID() {
        let entry = makeEntry(UUID().uuidString)
        entry.trackProcess(111)
        entry.connectionDidOpen(withPIDs: [111])
        entry.connectionDidClose()

        entry.connectionDidOpen(withPIDs: [111, 1])

        XCTAssertEqual(entry.onlyPid, 111)
        entry.processDidExit()
    }

    private func addFinishedEntries(_ count: Int, to history: iTermScriptHistory) {
        for i in 0..<count {
            let entry = makeEntry("finished \(i)")
            history.addEntry(entry)
            entry.stopRunning()
        }
        // The cap is enforced when an entry is added.
        history.addEntry(makeEntry("trigger"))
    }

    // The built-in entries log iTerm2's own activity and have no process, so
    // an API shutdown must not stop them and the cap must not drop them.
    func testBuiltInEntriesNeverStop() {
        let global = iTermScriptHistoryEntry.global()
        XCTAssertFalse(global.observesAPIShutdown)

        global.stopRunning()

        XCTAssertTrue(global.isRunning)
        XCTAssertFalse(global.isFinished)
        let history = iTermScriptHistory()
        addFinishedEntries(201, to: history)
        XCTAssertTrue(history.entries.contains(global))
    }

    // A launched script can lose its connection and keep running; its entry
    // must keep collecting its output and be found again when it reconnects.
    func testLaunchedEntryWithLiveProcessIsNotRemoved() {
        let history = iTermScriptHistory()
        let launched = makeEntry(UUID().uuidString)
        history.addEntry(launched)
        launched.trackProcess(111)
        launched.connectionDidOpen(withPIDs: [111])
        launched.connectionDidClose()
        XCTAssertFalse(launched.isFinished)

        addFinishedEntries(201, to: history)
        XCTAssertTrue(history.entries.contains(launched))
        history.removeTerminatedEntries()
        XCTAssertTrue(history.entries.contains(launched))

        launched.processDidExit()
        XCTAssertTrue(launched.isFinished)
        history.removeTerminatedEntries()
        XCTAssertFalse(history.entries.contains(launched))
    }
}

// Drives the Script Console with the notifications iTermAPIServer posts. Uses
// the shared console and history, with a unique key per test.
final class iTermScriptConsoleConnectionTests: XCTestCase {
    private let key = UUID().uuidString

    override func setUp() {
        super.setUp()
        _ = iTermScriptConsole.sharedInstance()
    }

    private func post(_ name: String, userInfo: [String: Any]? = nil) {
        NotificationCenter.default.post(name: NSNotification.Name(name),
                                        object: key,
                                        userInfo: userInfo)
    }

    private func accept(pids: [Int]) {
        post(iTermAPIServerConnectionAccepted, userInfo: ["reason": "test", "job": "test", "pids": pids])
    }

    private var entry: iTermScriptHistoryEntry? {
        return iTermScriptHistory.sharedInstance().entry(withIdentifier: key)
    }

    func testRejectedRequestDoesNotDisturbAnOpenConnectionsEntry() throws {
        accept(pids: [111])
        let entry = try XCTUnwrap(self.entry)

        post(iTermAPIServerConnectionRejected, userInfo: ["reason": "bad cookie", "pids": [222]])

        XCTAssertTrue(entry.isRunning)
        XCTAssertEqual(entry.onlyPid, 111)
        post(iTermAPIServerDidReceiveMessage, userInfo: receivedMessageUserInfo)
        XCTAssertEqual(entry.callEntries.count, 1)
        post(iTermAPIServerConnectionClosed)
        XCTAssertFalse(entry.isRunning)
    }

    func testRejectedRequestWithANewKeyMakesAStoppedEntry() throws {
        post(iTermAPIServerConnectionRejected, userInfo: ["reason": "bad cookie", "pids": [222]])

        let entry = try XCTUnwrap(self.entry)
        XCTAssertFalse(entry.isRunning)
        XCTAssertEqual(entry.onlyPid, 222)
    }

    func testEntryStopsWhenTheLastOfTwoConnectionsCloses() throws {
        accept(pids: [111])
        accept(pids: [111])
        let entry = try XCTUnwrap(self.entry)

        post(iTermAPIServerConnectionClosed)
        XCTAssertTrue(entry.isRunning)

        post(iTermAPIServerConnectionClosed)
        XCTAssertFalse(entry.isRunning)
    }

    func testReacceptedKeyResumesTheEntryWithTheNewPIDs() throws {
        accept(pids: [111])
        post(iTermAPIServerConnectionClosed)
        let entry = try XCTUnwrap(self.entry)

        accept(pids: [222])

        XCTAssertTrue(entry.isRunning)
        XCTAssertEqual(entry.onlyPid, 222)
        post(iTermAPIServerDidReceiveMessage, userInfo: receivedMessageUserInfo)
        XCTAssertEqual(entry.callEntries.count, 1)
        post(iTermAPIServerConnectionClosed)
    }
}

/// A request cookie command that records its deferred reply instead of handing it to the Apple
/// Event machinery. The command suspends itself and replies later through
/// `resumeExecution(withResult:)`. A command created by a test has no Apple Event to suspend or
/// answer, so neither override calls super.
private final class DeferredReplyRequestCookieCommand: iTermRequestCookieCommand {
    private(set) var didSuspend = false
    private(set) var resumedResult: Any?
    var onResume: (() -> Void)?

    override func suspendExecution() {
        didSuspend = true
    }

    override func resumeExecution(withResult result: Any?) {
        resumedResult = result
        onResume?()
    }
}

// Issue 13183: agent hooks request a cookie on every event, and under load a hook can be killed
// after getting one but before connecting. The Script Console entry must therefore come from the
// accepted connection, not from the cookie request, or each such hook leaves an entry that stays
// running forever.
final class iTermRequestCookieCommandTests: XCTestCase {
    private var savedAPIEnabled = false

    override func setUp() {
        super.setUp()
        _ = iTermScriptConsole.sharedInstance()
        savedAPIEnabled = iTermPreferences.bool(forKey: kPreferenceKeyEnableAPIServer)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyEnableAPIServer)
    }

    override func tearDown() {
        iTermPreferences.setBool(savedAPIEnabled, forKey: kPreferenceKeyEnableAPIServer)
        super.tearDown()
    }

    private func requestCookie(appName: String) throws -> (cookie: String, key: String) {
        let description = try XCTUnwrap(NSScriptCommandDescription(
            suiteName: "iTerm2",
            commandName: "request cookie",
            dictionary: ["CommandClass": "iTermRequestCookieCommand",
                         "AppleEventCode": "rqck",
                         "AppleEventClassCode": "Itrm"]))
        let command = DeferredReplyRequestCookieCommand(commandDescription: description)
        command.arguments = ["appName": appName]
        let replied = expectation(description: "request cookie replied")
        command.onResume = { replied.fulfill() }
        XCTAssertNil(command.performDefaultImplementation())
        // The reply arrives on the main queue after a check on another queue, so the wait ends as
        // soon as it is delivered; the timeout only bounds a reply that never comes.
        wait(for: [replied], timeout: 30)
        XCTAssertTrue(command.didSuspend)
        let result = try XCTUnwrap(command.resumedResult as? String)
        let parts = result.split(separator: " ").map(String.init)
        XCTAssertEqual(parts.count, 2, result)
        return (try XCTUnwrap(parts.first), try XCTUnwrap(parts.last))
    }

    private func entries(named name: String) -> [iTermScriptHistoryEntry] {
        return iTermScriptHistory.sharedInstance().entries.filter { $0.name == name }
    }

    func testCookieRequestAddsNoEntryUntilItsConnectionIsAccepted() throws {
        let appName = "cookie-test-\(UUID().uuidString)"
        let displayName = "\u{2248}" + appName
        let (_, key) = try requestCookie(appName: appName)

        XCTAssertTrue(entries(named: displayName).isEmpty)

        // What iTermAPIServer posts when a connection presenting that key is accepted.
        let identifier = try XCTUnwrap(
            iTermAPIConnectionIdentifierController.sharedInstance().identifier(forKey: key) as? String)
        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerConnectionAccepted),
                                        object: identifier,
                                        userInfo: ["reason": "test", "job": displayName, "pids": [111]])
        let entry = try XCTUnwrap(iTermScriptHistory.sharedInstance().entry(withIdentifier: identifier))
        XCTAssertEqual(entry.name, displayName)
        XCTAssertTrue(entry.isRunning)

        NotificationCenter.default.post(name: NSNotification.Name(iTermAPIServerConnectionClosed),
                                        object: identifier)
        XCTAssertTrue(entry.isFinished)
    }
}
