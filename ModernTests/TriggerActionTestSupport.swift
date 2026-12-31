//
//  TriggerActionTestSupport.swift
//  ModernTests
//
//  Stand-ins for the session and scope provider that a trigger's action talks to, and helpers
//  that load a trigger the way profiles do and perform its action, shared by the tests of the
//  individual trigger classes.
//

import XCTest
@testable import iTerm2SharedARC

/// A scope provider and callback scheduler that never evaluates anything. Callbacks are held
/// until the test runs them, so a test can tell what a trigger does at once from what it
/// schedules. A request for a scope is answered with no scope, as a session with no delegate
/// answers it.
final class TriggerTestScopeProvider: NSObject, iTermTriggerScopeProvider, iTermTriggerCallbackScheduler {
    private(set) var scopeRequests = 0
    private(set) var pendingCallbacks: [() -> Void] = []

    func performBlock(scope block: @escaping (iTermVariableScope?, iTermObject?) -> Void) {
        scopeRequests += 1
        block(nil, nil)
    }

    func triggerCallbackScheduler() -> iTermTriggerCallbackScheduler {
        return self
    }

    func scheduleTriggerCallback(_ block: @escaping () -> Void) {
        pendingCallbacks.append(block)
    }

    /// Runs the callbacks scheduled so far, in the order they were scheduled.
    func runPendingCallbacks() {
        let callbacks = pendingCallbacks
        pendingCallbacks = []
        for callback in callbacks {
            callback()
        }
    }
}

/// A session that records each message a trigger sends it. Every entry of `calls` names the
/// message and the arguments that matter to the tests. `triggers` holds the trigger argument of
/// each message that has one, in the same order; triggerSessionIsInAlternateScreen has no trigger
/// argument, so it adds to `calls` but not to `triggers`.
final class TriggerTestSession: NSObject, iTermTriggerSession {
    let scopeProvider = TriggerTestScopeProvider()
    var shellIntegrationInstalled = true
    var shouldUseInterpolatedStrings = false
    var inAlternateScreen = false
    var annotationToMake: PTYAnnotationReading?

    private(set) var calls: [String] = []
    private(set) var triggers: [Trigger] = []
    private(set) var capturedOutputs: [CapturedOutput] = []
    private(set) var annotationsSet: [PTYAnnotationReading] = []
    /// The runner pool given with each request to run a command, in order.
    private(set) var runnerPools: [iTermBackgroundCommandRunnerPool] = []
    /// The disable block of each alert a trigger asked to show, in order. Calling one does what
    /// the alert's Disable This Alert button does.
    private(set) var alertDisableBlocks: [() -> Void] = []
    /// The stop-scrolling argument of each request to save the cursor line, in order.
    private(set) var saveCursorLineStopScrollingFlags: [Bool] = []
    /// The coordinate and colors of each request to highlight a line, in order.
    private(set) var highlightLineRequests: [(coord: VT100GridAbsCoord, colors: [AnyHashable: Any])] = []

    private func record(_ trigger: Trigger, _ call: String) {
        triggers.append(trigger)
        calls.append(call)
    }

    func triggerSessionRingBell(_ trigger: Trigger) {
        record(trigger, "ringBell")
    }

    func triggerSessionShowCapturedOutputTool(_ trigger: Trigger) {
        record(trigger, "showCapturedOutputTool")
    }

    func triggerSessionIsShellIntegrationInstalled(_ trigger: Trigger) -> Bool {
        record(trigger, "isShellIntegrationInstalled")
        return shellIntegrationInstalled
    }

    func triggerSessionShowShellIntegrationRequiredAnnouncement(_ trigger: Trigger) {
        record(trigger, "showShellIntegrationRequiredAnnouncement")
    }

    func triggerSession(_ trigger: Trigger, didCapture output: CapturedOutput) {
        capturedOutputs.append(output)
        record(trigger, "didCaptureOutput")
    }

    func triggerSessionShowCapturedOutputToolNotVisibleAnnouncementIfNeeded(_ trigger: Trigger) {
        record(trigger, "showCapturedOutputToolNotVisibleAnnouncementIfNeeded")
    }

    func triggerSession(_ trigger: Trigger, launchCoprocessWithCommand command: String, identifier: String?, silent: Bool) {
        record(trigger, "launchCoprocess:\(command):\(identifier ?? "nil"):\(silent ? "silent" : "shown")")
    }

    func triggerSessionVariableScopeProvider(_ trigger: Trigger) -> iTermTriggerScopeProvider {
        record(trigger, "variableScopeProvider")
        return scopeProvider
    }

    func triggerSessionShouldUseInterpolatedStrings(_ trigger: Trigger) -> Bool {
        record(trigger, "shouldUseInterpolatedStrings")
        return shouldUseInterpolatedStrings
    }

    /// The rate limit given with each request to post a user notification, in order.
    private(set) var userNotificationRateLimits: [iTermRateLimitedUpdate] = []

    func triggerSession(_ trigger: Trigger, postUserNotificationWithMessage message: String, rateLimit: iTermRateLimitedUpdate) {
        userNotificationRateLimits.append(rateLimit)
        record(trigger, "postUserNotification:\(message)")
    }

    func triggerSession(_ trigger: Trigger, highlightTextIn rangeInScreenChars: NSRange, absoluteLine lineNumber: Int64, colors: [String: NSColor]) {
        record(trigger, "highlightText")
    }

    func triggerSession(_ trigger: Trigger, saveCursorLineAndStopScrolling stopScrolling: Bool) {
        saveCursorLineStopScrollingFlags.append(stopScrolling)
        record(trigger, "saveCursorLine")
    }

    func triggerSession(_ trigger: Trigger, openPasswordManagerToAccountName accountName: String) {
        record(trigger, "openPasswordManager:\(accountName)")
    }

    func triggerSession(_ trigger: Trigger, runCommand command: String, with pool: iTermBackgroundCommandRunnerPool) {
        runnerPools.append(pool)
        record(trigger, "runCommand:\(command)")
    }

    func triggerSession(_ trigger: Trigger, writeText text: String) {
        record(trigger, "writeText:\(text)")
    }

    func triggerSession(_ trigger: Trigger, setRemoteHostName remoteHost: String) {
        record(trigger, "setRemoteHostName:\(remoteHost)")
    }

    func triggerSession(_ trigger: Trigger, setCurrentDirectory text: String) {
        record(trigger, "setCurrentDirectory:\(text)")
    }

    func triggerSession(_ trigger: Trigger, didChangeNameTo newName: String) {
        record(trigger, "didChangeNameTo:\(newName)")
    }

    func triggerSession(_ trigger: Trigger, didDetectPromptAtAbsLine lineNumber: Int64, range: NSRange) {
        record(trigger, "didDetectPrompt:\(lineNumber):\(range.location),\(range.length)")
    }

    func triggerSession(_ trigger: Trigger, makeHyperlinkTo url: URL, in rangeInString: NSRange, line lineNumber: Int64) {
        record(trigger, "makeHyperlink:\(url.absoluteString):\(rangeInString.location),\(rangeInString.length):\(lineNumber)")
    }

    /// The temporary variables and the captured strings given with each request to invoke a script
    /// function, in order.
    private(set) var invocations: [(variables: [AnyHashable: Any], captures: [String])] = []

    func triggerSession(_ trigger: Trigger, invoke invocation: String, withVariables temporaryVariables: [AnyHashable: Any], captures captureStringArray: [String]) {
        invocations.append((variables: temporaryVariables, captures: captureStringArray))
        record(trigger, "invoke:\(invocation)")
    }

    func triggerSession(_ trigger: Trigger, setAnnotation annotation: PTYAnnotationReading, stringTo stringValue: String) {
        annotationsSet.append(annotation)
        record(trigger, "setAnnotation:\(stringValue)")
    }

    func triggerSession(_ trigger: Trigger, highlightLineAt absCoord: VT100GridAbsCoord, colors: [AnyHashable: Any]) {
        highlightLineRequests.append((coord: absCoord, colors: colors))
        record(trigger, "highlightLine")
    }

    func triggerSession(_ trigger: Trigger, inject data: Data) {
        record(trigger, "inject")
    }

    func triggerSession(_ trigger: Trigger, setVariableNamed name: String, toValue value: Any) {
        record(trigger, "setVariable:\(name)")
    }

    func triggerSession(_ trigger: Trigger, setSessionSpecificProfileBool value: Bool, forKey profileKey: String) {
        record(trigger, "setProfileBool:\(profileKey)")
    }

    func triggerSession(_ trigger: Trigger, showAlertWithMessage message: String, rateLimit: iTermRateLimitedUpdate, disable: @escaping () -> Void) {
        record(trigger, "showAlert:\(message)")
        alertDisableBlocks.append(disable)
    }

    func triggerSession(_ trigger: Trigger, makeAnnotationIn rangeInScreenChars: NSRange, line lineNumber: Int64) -> PTYAnnotationReading? {
        record(trigger, "makeAnnotation:\(rangeInScreenChars.location),\(rangeInScreenChars.length):\(lineNumber)")
        return annotationToMake
    }

    func triggerSessionIsInAlternateScreen() -> Bool {
        calls.append("isInAlternateScreen")
        return inAlternateScreen
    }

    func triggerSession(_ trigger: Trigger, addNamedMarkWithName identifier: String, atAbsoluteLine absLine: Int64) {
        record(trigger, "addNamedMark:\(identifier)")
    }

    func triggerSession(_ trigger: Trigger, foldFromNamedMark identifier: String, toAbsoluteLine absLine: Int64) {
        record(trigger, "fold:\(identifier)")
    }

    func triggerSession(_ trigger: Trigger, setRange rangeInScreenChars: NSRange, absoluteLine lineNumber: Int64, sgr csi: CSIParam) {
        record(trigger, "setSGR")
    }

    func triggerSetBufferInput(_ trigger: Trigger, shouldBuffer: Bool) {
        record(trigger, "setBufferInput")
    }

    func triggerSession(_ trigger: Trigger, setTabStatus status: VT100TabStatusUpdate) {
        record(trigger, "setTabStatus")
    }

    func triggerSession(_ trigger: Trigger, enterWorkgroupWithIdentifier workgroupUniqueIdentifier: String) {
        record(trigger, "enterWorkgroup:\(workgroupUniqueIdentifier)")
    }

    func triggerSessionExitWorkgroup(_ trigger: Trigger, leaderOnly: Bool) {
        record(trigger, "exitWorkgroup")
    }
}

enum TriggerTestSupport {
    /// Loads a trigger from a dictionary shaped like the ones profiles store, through the same
    /// class-name lookup the app uses.
    static func trigger(action: String,
                        parameter: Any? = nil,
                        file: StaticString = #filePath,
                        line: UInt = #line) throws -> Trigger {
        var dict: [String: Any] = ["action": action, "regex": "x"]
        if let parameter {
            dict["parameter"] = parameter
        }
        return try XCTUnwrap(Trigger(fromUntrustedDict: dict), "no trigger for \(action)", file: file, line: line)
    }

    /// Loads a trigger dictionary written the way a profile stores one, checks that it becomes an
    /// instance of the named class, and checks that the trigger writes the same dictionary back,
    /// with the keys the app adds for absent values.
    static func assertStoredDictionaryRoundTrip(action: String,
                                                parameter: String,
                                                file: StaticString = #filePath,
                                                line: UInt = #line) throws {
        let stored: [String: Any] = [
            "action": action,
            "regex": "^(\\w+)@(\\w+)",
            "parameter": parameter,
            "partial": true,
            "disabled": false,
            "matchType": 0,
            "name": "Saved trigger"
        ]
        let trigger = try XCTUnwrap(Trigger(fromUntrustedDict: stored), file: file, line: line)
        XCTAssertEqual(NSStringFromClass(type(of: trigger)), action, file: file, line: line)
        XCTAssertEqual(trigger.action, action, file: file, line: line)
        let expected: NSDictionary = [
            "action": action,
            "regex": "^(\\w+)@(\\w+)",
            "contentregex": "",
            "parameter": parameter,
            "partial": true,
            "disabled": false,
            "matchType": 0,
            "name": "Saved trigger"
        ]
        XCTAssertEqual(trigger.dictionaryValue() as NSDictionary, expected, file: file, line: line)
    }

    /// Performs a trigger's action as the regex trigger path does and returns the action's
    /// result and the value it left in the stop flag, which starts out false.
    static func perform(_ trigger: Trigger,
                        strings: [String],
                        ranges: [NSRange],
                        stringLine: iTermStringLine,
                        session: TriggerTestSession,
                        absoluteLine: Int64 = 7,
                        useInterpolation: Bool = false) -> (result: Bool, stop: Bool) {
        var stop: ObjCBool = false
        let result = trigger.performAction(withCapturedStrings: strings,
                                           // SWIFT-MIGRATION-SHIM: Trigger, still in Objective-C, takes the captured ranges as a C array.
                                           capturedRanges: ranges,
                                           in: session,
                                           onString: stringLine,
                                           atAbsoluteLineNumber: absoluteLine,
                                           useInterpolation: useInterpolation,
                                           // SWIFT-MIGRATION-SHIM: Trigger, still in Objective-C, reports a stop through a pointer to a BOOL.
                                           stop: &stop)
        return (result, stop.boolValue)
    }

    /// Whether the class has its own method for the instance selector, rather than the one it
    /// inherits from Trigger. The runtime returns the superclass's method for a selector a class
    /// does not implement itself.
    static func overridesInstanceMethod(_ cls: AnyClass, _ selectorName: String) -> Bool {
        let selector = NSSelectorFromString(selectorName)
        guard let own = class_getInstanceMethod(cls, selector) else {
            return false
        }
        guard let inherited = class_getInstanceMethod(Trigger.self, selector) else {
            return true
        }
        return own != inherited
    }

    /// Whether the class has its own method for the class selector, rather than the one it
    /// inherits from Trigger.
    static func overridesClassMethod(_ cls: AnyClass, _ selectorName: String) -> Bool {
        let selector = NSSelectorFromString(selectorName)
        guard let own = class_getClassMethod(cls, selector) else {
            return false
        }
        guard let inherited = class_getClassMethod(Trigger.self, selector) else {
            return true
        }
        return own != inherited
    }

    /// The class the runtime finds for the name, checked to be a Trigger subclass.
    static func triggerClass(named name: String,
                             file: StaticString = #filePath,
                             line: UInt = #line) throws -> Trigger.Type {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(name), "no class named \(name)", file: file, line: line)
        XCTAssertEqual(NSStringFromClass(cls), name, file: file, line: line)
        return try XCTUnwrap(cls as? Trigger.Type, "\(name) is not a Trigger", file: file, line: line)
    }

    /// What the main bundle gives for a localized string's key and default value, which is what a
    /// trigger's title must be in whatever language the tests run.
    static func localized(_ key: String, _ defaultValue: String) -> String {
        return Bundle.main.localizedString(forKey: key, value: defaultValue, table: nil)
    }

    /// The event match types every event trigger allows: 100 through 115.
    static let allEventMatchTypes: Set<NSNumber> = Set((100...115).map { NSNumber(value: $0) })

    /// The regular-expression match type, 0.
    static let regexMatchType: Set<NSNumber> = [NSNumber(value: 0)]

    /// A string line whose first character is double width, so it takes two screen cells and the
    /// string index of each later character is one less than its cell index.
    static func doubleWidthStringLine(file: StaticString = #filePath, line: UInt = #line) throws -> iTermStringLine {
        var cells = [screen_char_t](repeating: screen_char_t(), count: 4)
        cells[0].code = 0x3042
        // SWIFT-MIGRATION-UNSAFE(system): ScreenCharSetDWC_RIGHT, an inline C function in ScreenChar.h, takes the cell by pointer, and screen_char_t and its helpers stay in C for the drawing and parsing hot paths (performance.md section 2 for the type; decisions.md, 2026-12-12, for its helpers).
        ScreenCharSetDWC_RIGHT(&cells[1])
        cells[2].code = 0x62
        cells[3].code = 0x63
        // SWIFT-MIGRATION-SHIM: iTermStringLine, still in Objective-C, reads its cells from a C pointer.
        let stringLine = try XCTUnwrap(iTermStringLine(screenChars: cells, length: cells.count), file: file, line: line)
        XCTAssertEqual(stringLine.stringValue, "\u{3042}bc", file: file, line: line)
        return stringLine
    }
}
