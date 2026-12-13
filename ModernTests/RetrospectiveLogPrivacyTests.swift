//
//  RetrospectiveLogPrivacyTests.swift
//  ModernTests
//
//  The retrospective log is an always-on in-memory ring that is saved with
//  Save Retrospective Debug Logs, typically to send to the developer. When
//  debug logging is off it must not collect private values such as the
//  directories, hosts and user names a user works with. These tests make
//  each code path that reports such a value log it once and check that the
//  value does not reach the ring.
//

import XCTest
@testable import iTerm2SharedARC

final class RetrospectiveLogPrivacyTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        // The redacting form of RLog logs the full value when debug logging is
        // on, so these tests are only meaningful with it off.
        XCTAssertFalse(gDebugLogging.boolValue)
    }

    // A unique value, so that a match in the ring can only come from this test.
    private func uniqueValue(_ prefix: String) -> String {
        return "\(prefix)-\(UUID().uuidString)"
    }

    // A Report Directory trigger that fires logs that it ran, but not the directory it reports.
    func testSetDirectoryTriggerDoesNotLogDirectory() throws {
        let directory = "/Users/" + uniqueValue("private-directory")
        let trigger = try TriggerTestSupport.trigger(action: "SetDirectoryTrigger", parameter: directory)
        let session = TriggerTestSession()
        _ = TriggerTestSupport.perform(trigger,
                                       strings: ["george@mac"],
                                       ranges: [NSRange(location: 0, length: 10)],
                                       stringLine: iTermStringLine(string: "george@mac"),
                                       session: session)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "setCurrentDirectory:\(directory)"])

        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(directory))
        XCTAssertTrue(log.contains("SetDirectoryTrigger completed substitution with [redacted]"))
    }

    // An event trigger evaluator told of a directory change logs the change, but not the path.
    func testEventTriggerEvaluatorDoesNotLogDirectory() {
        let directory = "/Users/" + uniqueValue("private-directory")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.directoryChanged(to: directory)
        XCTAssertFalse((iTermRetrospectiveLogString() ?? "").contains(directory))
    }

    // An event trigger evaluator told of a host change logs the change, but not the host name.
    func testEventTriggerEvaluatorDoesNotLogHost() {
        let host = uniqueValue("private-host") + ".example.com"
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.hostChanged(to: host)
        XCTAssertFalse((iTermRetrospectiveLogString() ?? "").contains(host))
    }

    // An event trigger evaluator told of a user change logs the change, but not the user name.
    func testEventTriggerEvaluatorDoesNotLogUser() {
        let user = uniqueValue("private-user")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.userChanged(to: user)
        XCTAssertFalse((iTermRetrospectiveLogString() ?? "").contains(user))
    }

    // The title and body of a notification a program posts with a control sequence are terminal
    // contents, so they stay out of the ring.
    func testEventTriggerEvaluatorDoesNotLogNotificationText() {
        let title = uniqueValue("private-title")
        let body = uniqueValue("private-body")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.notificationPosted(messages: [title, body])
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(title))
        XCTAssertFalse(log.contains(body))
    }

    // A trigger dictionary that cannot be loaded holds text the user wrote, such as its parameter,
    // so it stays out of the ring.
    func testEventTriggerEvaluatorDoesNotLogUnloadableTriggerDictionary() {
        let parameter = uniqueValue("private-parameter")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.loadFromProfileArray([
            [
                "action": "NoSuchTriggerClass",
                "regex": "",
                "parameter": parameter,
                "matchType": NSNumber(value: iTermTriggerMatchType.eventBellReceived.rawValue)
            ],
            [
                "regex": "",
                "parameter": parameter,
                "matchType": NSNumber(value: iTermTriggerMatchType.eventBellReceived.rawValue)
            ]
        ])
        XCTAssertFalse((iTermRetrospectiveLogString() ?? "").contains(parameter))
    }

    // A job-ended trigger without a job name filter is skipped. The name of the job that ended is
    // the name of a program the user ran, so it stays out of the ring.
    func testEventTriggerEvaluatorDoesNotLogJobName() {
        let job = uniqueValue("private-job")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.loadFromProfileArray([
            [
                "action": "AlertTrigger",
                "regex": "",
                "parameter": "test",
                "matchType": NSNumber(value: iTermTriggerMatchType.eventJobEnded.rawValue)
            ]
        ])
        evaluator.reconcileRestoredBaseline([job], currentAncestry: [])
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertTrue(log.contains("because no jobName filter is set"))
        XCTAssertFalse(log.contains(job))
    }

    // A directory-changed trigger whose filter is not a valid regular expression falls back to a
    // substring match. The filter is text the user wrote, so it stays out of the ring.
    func testEventTriggerEvaluatorDoesNotLogInvalidFilterRegex() {
        let pattern = "(" + uniqueValue("private-pattern")
        let evaluator = EventTriggerEvaluator(sessionDescription: "RetrospectiveLogPrivacyTests")
        evaluator.loadFromProfileArray([
            [
                "action": "AlertTrigger",
                "regex": "",
                "parameter": "test",
                "matchType": NSNumber(value: iTermTriggerMatchType.eventDirectoryChanged.rawValue),
                "eventParams": ["directoryRegex": pattern]
            ]
        ])
        evaluator.directoryChanged(to: "/tmp")
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertTrue(log.contains("Invalid regex"))
        XCTAssertFalse(log.contains(pattern))
    }
}

// MARK: - Paths and typed text

extension RetrospectiveLogPrivacyTests {
    // An undo-close archive that cannot be read is logged without its path,
    // which is under the user's home directory.
    func testUndoCloseArchivesDoNotLogAnUnreadableArchivesPath() {
        let path = "/Users/" + uniqueValue("private-archive") + "/archive.plist"
        let guid = uniqueValue("session")
        _ = iTermUndoCloseArchives(pathsBySessionGUID: [guid: path])
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(path))
        XCTAssertTrue(log.contains("Could not read archive"), "The failure is still logged")
    }

    // An undo-close archive that does not hold the session is logged without
    // its path.
    func testUndoCloseArchivesDoNotLogThePathOfAnArchiveWithoutTheSession() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(uniqueValue("private-archive-directory"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let url = directory.appendingPathComponent("archive.plist")
        XCTAssertTrue(NSDictionary(dictionary: [TERMINAL_ARRANGEMENT_TABS: []]).write(to: url, atomically: true))
        let guid = uniqueValue("session")
        _ = iTermUndoCloseArchives(pathsBySessionGUID: [guid: url.path])
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(directory.lastPathComponent))
        XCTAssertTrue(log.contains("does not contain session"), "The failure is still logged")
    }

    // Cancelling an expectation logs the cancellation but not the regular
    // expression, which can be built from text the user pasted.
    func testCancellingAnExpectationDoesNotLogItsRegularExpression() {
        let regex = uniqueValue("private-pasted-text")
        let expect = iTermExpect(dry: true)
        let expectation = expect.expectRegularExpression(regex,
                                                         after: nil,
                                                         deadline: nil,
                                                         willExpect: nil,
                                                         completion: nil)
        expect.cancelExpectation(expectation)
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(regex))
        // The cancellation is still logged with the expectation's address and
        // the length of its regular expression.
        let address = String(format: "%p", unsafeBitCast(expectation, to: Int.self))
        XCTAssertTrue(log.contains("cancel \(address) regexLength=\(regex.count)"),
                      "The cancellation is still logged")
    }
}

// MARK: - Notification clicks

extension RetrospectiveLogPrivacyTests {
    // A click on a notification logs the keys of its user info but not the
    // values, which can hold a URL or a web page's origin.
    @MainActor
    func testANotificationClickDoesNotLogItsUserInfo() throws {
        let controller = try XCTUnwrap(iTermNotificationController.sharedInstance())
        let origin = "https://" + uniqueValue("private-origin") + ".example"
        let userInfo: [AnyHashable: Any] = [
            "origin": origin,
            iTermBrowserNotificationHandler.webNotificationUserInfoKey: true,
            iTermBrowserNotificationHandler.notificationIDUserInfoKey: "iterm_notification_test_1",
            // No session has this ID, so the click reveals nothing.
            iTermNotificationController.sessionStableIDUserInfoKey: uniqueValue("no-such-session")
        ]
        controller.notificationWasClicked(userInfo)
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(origin))
        XCTAssertTrue(log.contains("notificationWasClicked:[keys: "), "The click is still logged")
    }
}

// MARK: - URLs, commands and titles

extension RetrospectiveLogPrivacyTests {
    // Asking a terminal session to open a URL, which only a browser session
    // can do, logs the refusal but not the URL.
    func testOpeningAURLInATerminalSessionDoesNotLogTheURL() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let host = uniqueValue("private-host").lowercased() + ".example.com"
        let url = try XCTUnwrap(URL(string: "https://\(host)/page"))
        XCTAssertFalse(session.open(url: url))
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(host))
        XCTAssertTrue(log.contains("Can't open https URL, not a browser"), "The refusal is still logged")
    }

    // A line from tmux that looks like a notification but is not one is logged
    // without its text, which can hold a command or a pane's contents.
    func testAnUnrecognizedTmuxNotificationDoesNotLogItsText() {
        let text = uniqueValue("private-command")
        let gateway = TmuxGateway(delegate: nil, dcsID: "dcs")!
        let line = "%no-such-notification " + text
        let token = VT100Token()
        token.type = TMUX_LINE
        token.string = line
        token.savedData = line.data(using: .utf8)
        gateway.execute(token)
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(text))
        XCTAssertTrue(log.contains("Unrecognized notification: [\(line.count) characters]"),
                      "The notification is still logged")
    }

    // A tab whose title changes logs the change without the new title. The
    // message also includes the tab's description, which shows the label the
    // tab had before the change, so only the new title is checked.
    func testATabTitleChangeDoesNotLogTheNewTitle() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.view = SessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let tab = try XCTUnwrap(PTYTab(session: session, parentWindow: nil))
        let item = NSTabViewItem(identifier: tab)
        tab.tabViewItem = item
        let firstTitle = uniqueValue("private-first-title")
        let secondTitle = uniqueValue("private-second-title")
        tab.name(of: session, didChangeTo: firstTitle)
        tab.name(of: session, didChangeTo: secondTitle)
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(secondTitle))
        XCTAssertTrue(log.contains("tab title changes from [title] to [title]"), "The change is still logged")
    }
}

// MARK: - File paths

extension RetrospectiveLogPrivacyTests {
    // A file that cannot be monitored is logged without its path.
    func testMonitoringAMissingFileDoesNotLogItsPath() {
        let path = "/Users/" + uniqueValue("private-monitored-file") + "/file.txt"
        let monitor = FileManager.default.monitorFile(path) { _ in }
        XCTAssertNil(monitor)
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(path))
        XCTAssertTrue(log.contains("Failed to open [path]"), "The failure is still logged")
    }

    // A file that cannot be quarantined is logged with a placeholder for its
    // path. The error that follows is logged in full, and its text can name
    // the file.
    func testAFailedQuarantineLogsAPlaceholderForThePath() {
        let directoryName = uniqueValue("private-quarantine-directory")
        let path = NSTemporaryDirectory() + directoryName + "/file.txt"
        let file = TransferrableFile()
        XCTAssertFalse(file.quarantine(path, sourceURL: nil))
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertTrue(log.contains("quarantine of [path] failed: Error Domain=NSCocoaErrorDomain"),
                      "The failure is still logged with the full error")
    }
}

// MARK: - Settings

extension RetrospectiveLogPrivacyTests {
    // Answers the warning that reports a bad Dynamic Profiles file, in place
    // of the user.
    private final class WarningAnswerer: NSObject, iTermWarningHandler {
        func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
            return .alertFirstButtonReturn
        }
    }

    // A profile's custom command is logged when it has been computed, but
    // only as its length, because a command can hold a password or a host.
    func testComputingACustomCommandDoesNotLogTheCommand() {
        let text = uniqueValue("private-command")
        let profile: [AnyHashable: Any] = [KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeCustomValue,
                                           KEY_COMMAND_LINE: "echo " + text]
        var command: String?
        let done = expectation(description: "computed")
        ITAddressBookMgr.computeCommand(forProfile: profile,
                                        objectType: .windowObject,
                                        scope: iTermVariableScope()) { result, _ in
            command = result
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertTrue(command?.contains(text) ?? false, "The command is still computed: \(String(describing: command))")
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(text))
        XCTAssertTrue(log.contains("Finish with "), "The computed command is still logged")
    }

    // A new color preset is logged without its name, which the user chose,
    // and without its colors.
    func testAddingAColorPresetDoesNotLogItsName() {
        let name = uniqueValue("private-preset-name")
        addTeardownBlock {
            iTermColorPresets.deletePreset(withName: name)
        }
        let colors: [String: Any] = [KEY_FOREGROUND_COLOR: ["Red Component": 0.25,
                                                            "Green Component": 0.5,
                                                            "Blue Component": 0.75,
                                                            "Color Space": "sRGB"]]
        iTermColorPresets.addColorPreset(name, withColors: colors)
        XCTAssertNotNil(iTermColorPresets.preset(withName: name), "The preset is still added")
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(name))
        XCTAssertFalse(log.contains("Red Component"))
        XCTAssertTrue(log.contains("Add color preset with name [name] and dictionary [1 colors]"),
                      "The addition is still logged")
    }

    // A Dynamic Profiles file whose “Profiles” value is not an array is
    // logged with that value's class only, because the value is the file's
    // own contents.
    func testADynamicProfilesFileWithoutAnArrayDoesNotLogItsContents() throws {
        let contents = uniqueValue("private-file-contents")
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("RetrospectiveLogPrivacyTests-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: ["Profiles": contents]).write(to: file)
        let answerer = WarningAnswerer()
        let savedHandler = iTermWarning.warningHandler()
        iTermWarning.setWarningHandler(answerer)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: file)
            // The bad file is reported by a block dispatched to the main
            // queue. Main queue blocks run in order, so once this one has run,
            // that report has been answered and the handler can be restored.
            let drained = self.expectation(description: "main queue drained")
            DispatchQueue.main.async {
                drained.fulfill()
            }
            self.wait(for: [drained], timeout: 10)
            iTermWarning.setWarningHandler(savedHandler)
        }
        let manager = try XCTUnwrap(iTermDynamicProfileManager.sharedInstance())
        XCTAssertNil(manager.profiles(inFile: file.path, fileType: nil))
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(contents))
        XCTAssertTrue(log.contains("has no array of entries: "), "The bad file is still logged")
    }
}

// MARK: - Source scan

// Reads every RLog call in sources/ and fails for an argument that is not
// wrapped in the redacting form (`\(redacted:)` in Swift, `RLogRedact` in
// Objective-C) and that looks private: a profile name read with KEY_NAME, or a
// value whose name ends in path, directory, dir, url, title, origin, command,
// host, hostname, query, filename, pwd, cwd or text, or that contains
// accountName. Error text is logged in full on purpose, so a name containing
// “error” is not flagged. It recognizes a value by the last identifier of the
// argument's expression, looking through `d(...)`, `String(describing:)`, `??`
// and descriptions, so it cannot catch a private value held in a variable with
// another name; it exists to stop the common cases from coming back. A call whose comment just
// above says “// Not private:” and why is skipped. Files under sources/Logging/ are skipped because
// they define RLog.
extension RetrospectiveLogPrivacyTests {
    private static let privateSuffixes = [
        "path", "directory", "dir", "url", "title", "origin", "command",
        "host", "hostname", "query", "filename", "pwd", "cwd", "text"
    ]
    private static let exemptionMarker = Array("// Not private:".utf8)
    private static let needle = Array("RLog(".utf8)

    private var sourcesDirectory: String {
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // ModernTests
            .deletingLastPathComponent()  // repository root
            .appendingPathComponent("sources")
            .path
    }

    func testNoRLogCallLogsAnUnredactedPrivateValue() throws {
        var offenders = [String]()
        var callCount = 0
        let relativePaths = try XCTUnwrap(FileManager.default.subpaths(atPath: sourcesDirectory))
        for relative in relativePaths.sorted() {
            if relative.hasPrefix("Logging/") {
                continue
            }
            let isSwift = relative.hasSuffix(".swift")
            guard isSwift || relative.hasSuffix(".m") || relative.hasSuffix(".mm") else {
                continue
            }
            let data = try XCTUnwrap(FileManager.default.contents(atPath: sourcesDirectory + "/" + relative))
            let calls = Self.rlogCalls(in: data)
            callCount += calls.count
            for call in calls where !call.exempt {
                let arguments = isSwift ? Self.swiftArguments(call.body) : Self.objectiveCArguments(call.body)
                for argument in arguments where Self.looksPrivate(argument) {
                    offenders.append("\(relative):\(call.line): \(argument)")
                }
            }
        }
        // There are thousands of RLog calls, so a much smaller count means the
        // scan read the wrong directory or its parser broke.
        XCTAssertGreaterThan(callCount, 1000)
        XCTAssertEqual(offenders, [], "These RLog arguments should use the redacting form")
    }

    private static func isIdentifierByte(_ byte: UInt8) -> Bool {
        return (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5a) ||
            (byte >= 0x61 && byte <= 0x7a) || byte == 0x5f
    }

    private static func contains(_ bytes: UnsafeBufferPointer<UInt8>, _ pattern: [UInt8], in range: Range<Int>) -> Bool {
        guard range.count >= pattern.count else {
            return false
        }
        return pattern.withUnsafeBufferPointer { needle in
            memmem(bytes.baseAddress! + range.lowerBound, range.count, needle.baseAddress!, needle.count) != nil
        }
    }

    // The comment lines directly above the line that starts at `lineStart`.
    private static func commentBlock(above lineStart: Int, in bytes: UnsafeBufferPointer<UInt8>) -> Range<Int> {
        let slash = UInt8(ascii: "/"), space = UInt8(ascii: " "), newline = UInt8(ascii: "\n")
        var blockStart = lineStart
        while blockStart > 0 {
            var start = blockStart - 1
            while start > 0 && bytes[start - 1] != newline {
                start -= 1
            }
            var first = start
            while first < blockStart && bytes[first] == space {
                first += 1
            }
            guard first + 1 < blockStart && bytes[first] == slash && bytes[first + 1] == slash else {
                break
            }
            blockStart = start
        }
        return blockStart..<lineStart
    }

    // The text between the parentheses of each RLog call, the line it starts
    // on, and whether the comment directly above it holds the exemption marker.
    // memmem and memchr do the searching, because a byte-by-byte loop over all
    // of sources/ is slow in an unoptimized test build.
    private static func rlogCalls(in data: Data) -> [(line: Int, body: String, exempt: Bool)] {
        return data.withUnsafeBytes { raw -> [(line: Int, body: String, exempt: Bool)] in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let base = bytes.baseAddress else {
                return []
            }
            let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\")
            let open = UInt8(ascii: "("), close = UInt8(ascii: ")"), newline = UInt8(ascii: "\n")
            var result = [(line: Int, body: String, exempt: Bool)]()
            var line = 1
            var counted = 0
            var lineStart = 0
            // Advances `line` and `lineStart` over the newlines before `offset`.
            func countLines(upTo offset: Int) {
                while counted < offset,
                      let found = memchr(base + counted, Int32(newline), offset - counted) {
                    let index = base.distance(to: UnsafePointer(found.assumingMemoryBound(to: UInt8.self)))
                    line += 1
                    lineStart = index + 1
                    counted = index + 1
                }
                counted = max(counted, offset)
            }
            var searchFrom = 0
            while searchFrom < bytes.count,
                  let found = needle.withUnsafeBufferPointer({ pattern in
                      memmem(base + searchFrom, bytes.count - searchFrom, pattern.baseAddress!, pattern.count)
                  }) {
                let i = base.distance(to: UnsafePointer(found.assumingMemoryBound(to: UInt8.self)))
                guard i == 0 || !isIdentifierByte(bytes[i - 1]) else {
                    searchFrom = i + needle.count
                    continue
                }
                countLines(upTo: i)
                let exempt = contains(bytes, exemptionMarker, in: commentBlock(above: lineStart, in: bytes))
                let bodyStart = i + needle.count
                var j = bodyStart
                var depth = 1
                var inString = false
                var escaped = false
                while j < bytes.count && depth > 0 {
                    let c = bytes[j]
                    if inString {
                        if escaped {
                            escaped = false
                        } else if c == backslash {
                            escaped = true
                        } else if c == quote {
                            inString = false
                        }
                    } else if c == quote {
                        inString = true
                    } else if c == open {
                        depth += 1
                    } else if c == close {
                        depth -= 1
                    }
                    j += 1
                }
                let bodyEnd = max(bodyStart, j - 1)
                result.append((line: line,
                               body: String(decoding: UnsafeBufferPointer(rebasing: bytes[bodyStart..<bodyEnd]), as: UTF8.self),
                               exempt: exempt))
                searchFrom = j
            }
            return result
        }
    }

    // The interpolated expressions of a Swift RLog message, leaving out the
    // redacting ones.
    private static func swiftArguments(_ body: String) -> [String] {
        let chars = Array(body.utf8)
        var result = [String]()
        var i = 0
        while i + 1 < chars.count {
            guard chars[i] == UInt8(ascii: "\\") && chars[i + 1] == UInt8(ascii: "(") else {
                i += 1
                continue
            }
            var j = i + 2
            var depth = 1
            while j < chars.count && depth > 0 {
                if chars[j] == UInt8(ascii: "(") {
                    depth += 1
                } else if chars[j] == UInt8(ascii: ")") {
                    depth -= 1
                }
                j += 1
            }
            let expression = String(decoding: chars[(i + 2)..<max(i + 2, j - 1)], as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !expression.hasPrefix("redacted:") {
                result.append(expression)
            }
            i = j
        }
        return result
    }

    // The arguments after the format string of an Objective-C RLog call,
    // leaving out the ones passed through RLogRedact.
    private static func objectiveCArguments(_ body: String) -> [String] {
        let chars = Array(body.unicodeScalars)
        var i = 0
        // Skip the format string, which may be several adjacent literals.
        while true {
            while i < chars.count && CharacterSet.whitespacesAndNewlines.contains(chars[i]) {
                i += 1
            }
            guard i + 1 < chars.count && chars[i] == "@" && chars[i + 1] == "\"" else {
                break
            }
            i += 2
            var escaped = false
            while i < chars.count {
                let c = chars[i]
                i += 1
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    break
                }
            }
        }
        var result = [String]()
        var current = String.UnicodeScalarView()
        var depth = 0
        var inString = false
        var escaped = false
        func finish() {
            let string = String(current).trimmingCharacters(in: .whitespacesAndNewlines)
            if !string.isEmpty && !string.hasPrefix("RLogRedact(") {
                result.append(string)
            }
            current = String.UnicodeScalarView()
        }
        while i < chars.count {
            let c = chars[i]
            i += 1
            if inString {
                current.append(c)
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inString = false
                }
                continue
            }
            if c == "\"" {
                inString = true
                current.append(c)
            } else if "([{".unicodeScalars.contains(c) {
                depth += 1
                current.append(c)
            } else if ")]}".unicodeScalars.contains(c) {
                depth -= 1
                current.append(c)
            } else if c == "," && depth == 0 {
                finish()
            } else {
                current.append(c)
            }
        }
        finish()
        return result
    }

    // The expression with the wrappers that do not change what it shows
    // removed: `d(x)`, `String(describing: x)`, `x ?? fallback`, `x ?: fallback`
    // and a trailing description or unwrap.
    private static func unwrapped(_ expression: String) -> String {
        var result = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        while true {
            let before = result
            if result.hasPrefix("d(") && result.hasSuffix(")") {
                result = String(result.dropFirst(2).dropLast())
            }
            if result.hasPrefix("String(describing:") && result.hasSuffix(")") {
                result = String(result.dropFirst("String(describing:".count).dropLast())
            }
            for separator in [" ?? ", " ?: "] {
                if let range = result.range(of: separator) {
                    result = String(result[..<range.lowerBound])
                }
            }
            for suffix in [".d", ".debugDescriptionOrNil", ".debugDescription", ".description",
                           ".localizedDescription", ".absoluteString", "!", "?"] where result.hasSuffix(suffix) {
                result = String(result.dropLast(suffix.count))
            }
            result = result.trimmingCharacters(in: .whitespacesAndNewlines)
            if result == before {
                return result
            }
        }
    }

    // The identifier an expression ends with: `path` for `url.path`,
    // `localPath` for `[self localPath]` and `socketPath` for `_socketPath`.
    // An expression that ends in anything else, such as a call, a literal or
    // an operator, yields an empty string.
    private static func lastIdentifier(of expression: String) -> String {
        var trimmed = expression
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        let scalars = trimmed.unicodeScalars.reversed().prefix { scalar in
            scalar.isASCII && isIdentifierByte(UInt8(scalar.value))
        }
        var identifier = String(String.UnicodeScalarView(scalars.reversed()))
        while identifier.hasPrefix("_") {
            identifier.removeFirst()
        }
        return identifier
    }

    private static func looksPrivate(_ argument: String) -> Bool {
        let expression = unwrapped(argument)
        if expression.replacingOccurrences(of: " ", with: "").hasSuffix("[KEY_NAME]") {
            return true
        }
        // A C cast, as in `(int)err`, is a number.
        for cast in ["(int)", "(long)", "(unsigned", "(double)", "(float)"] where expression.hasPrefix(cast) {
            return false
        }
        let identifier = lastIdentifier(of: expression)
        if identifier.isEmpty {
            return false
        }
        // A Boolean such as `isDirectory` says nothing private.
        for prefix in ["is", "has", "can", "should", "was", "did"] where identifier.hasPrefix(prefix) {
            let rest = identifier.dropFirst(prefix.count)
            if let first = rest.first, first.isUppercase {
                return false
            }
        }
        let lowercased = identifier.lowercased()
        // Error text, such as `errorText`, is logged in full on purpose.
        if lowercased.hasSuffix("context") || lowercased.contains("error") {
            return false
        }
        // A password manager account name, such as
        // `accountNameToSelectAfterAuthentication`, can appear anywhere in the name.
        if lowercased.contains("accountname") {
            return true
        }
        return privateSuffixes.contains { lowercased.hasSuffix($0) }
    }

    // The scan's own parsing, checked on known inputs so that a parsing
    // mistake cannot make the scan pass by finding nothing.
    func testTheScanFindsUnredactedArguments() {
        XCTAssertEqual(Self.swiftArguments(#""Open \(url.path) and \(redacted: path) for \(count)""#),
                       ["url.path", "count"])
        XCTAssertEqual(Self.objectiveCArguments(#"@"a %@" @"b %@ %@", _socketPath, RLogRedact(path, @"[path]"), [self localPath]"#),
                       ["_socketPath", "[self localPath]"])
        XCTAssertTrue(Self.looksPrivate("_socketPath"))
        XCTAssertTrue(Self.looksPrivate("[self localPath]"))
        XCTAssertTrue(Self.looksPrivate("url.path"))
        XCTAssertTrue(Self.looksPrivate("d(lastDirectory)"))
        XCTAssertTrue(Self.looksPrivate("previousStatusText ?? \"none\""))
        XCTAssertTrue(Self.looksPrivate("profileHotKey.profile[KEY_NAME]"))
        XCTAssertTrue(Self.looksPrivate("url?.path ?? \"none\""))
        XCTAssertTrue(Self.looksPrivate("String(describing: url)"))
        XCTAssertFalse(Self.looksPrivate("error"))
        XCTAssertFalse(Self.looksPrivate("errorText"))
        XCTAssertTrue(Self.looksPrivate("origin"))
        XCTAssertTrue(Self.looksPrivate("_accountNameToSelectAfterAuthentication"))
        XCTAssertFalse(Self.looksPrivate("path.count"))
        XCTAssertFalse(Self.looksPrivate("(int)fileDescriptor"))
        XCTAssertFalse(Self.looksPrivate("isDirectory"))
        XCTAssertFalse(Self.looksPrivate("context"))
        let source = Data("x\nRLog(\"a \\(b)\")\n    // Not private: a number that\n    // says nothing.\n    RLog(\"c \\(d)\")\nDLog(e)".utf8)
        let calls = Self.rlogCalls(in: source)
        XCTAssertEqual(calls.map { $0.line }, [2, 5])
        XCTAssertEqual(calls.map { $0.exempt }, [false, true])
    }
}
