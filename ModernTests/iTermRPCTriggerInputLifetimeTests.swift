//
//  iTermRPCTriggerInputLifetimeTests.swift
//  ModernTests
//
//  An Invoke Script Function trigger (iTermRPCTrigger) hands the session a function call and a
//  dictionary of temporary variables, and the session runs the call later, after the line that
//  matched has been released. An iTermStringLine's stringValue reads its characters from a buffer
//  the line owns and frees when it is deallocated, so the trigger.input variable must hold text
//  that does not depend on that buffer.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermRPCTriggerInputLifetimeTests: XCTestCase {
    // The trigger.input variable keeps the line's text after the line's own buffer changes. The
    // buffer is overwritten here while the line is still alive, which stands in, deterministically,
    // for the reuse of that memory after the line is deallocated and the buffer freed.
    func testInputDoesNotReadTheLineBuffer() throws {
        // The text is long and not ASCII, so that the trigger's copy cannot be a tagged pointer and has characters of its own.
        let text = "see disk: the volume “Macintosh HD” is almost full, 99% used"
        let trigger = try XCTUnwrap(Trigger(fromUntrustedDict: ["action": "iTermRPCTrigger",
                                                                 "regex": "(see) (disk)",
                                                                 "parameter": "f()"]))
        let session = InvokeRecordingTriggerSession()
        let stringLine = try XCTUnwrap(iTermStringLine(string: text))
        // stringValue is read through the Objective-C runtime so that the test holds the line's
        // own string object rather than a Swift String bridged from it.
        let lineString = try XCTUnwrap(stringLine.perform(NSSelectorFromString("stringValue"))?.takeUnretainedValue() as? NSString)
        // SWIFT-MIGRATION-UNSAFE(system): CFStringGetCharactersPtr is the only way to reach the
        // buffer that the line's string reads its characters from.
        let buffer = try XCTUnwrap(CFStringGetCharactersPtr(lineString as CFString),
                                   "the line's string should read its characters from the line's own buffer")

        _ = trigger.tryString(stringLine, in: session, partialLine: false, lineNumber: 3, useInterpolation: false)
        let variables = try XCTUnwrap(session.temporaryVariables.first)
        let input = try XCTUnwrap(variables["trigger.input"] as? NSString)

        // The line owns this buffer as malloc'ed memory; writing into it changes what a string reading it sees.
        // SWIFT-MIGRATION-UNSAFE(system): the test overwrites the line's buffer through a mutable pointer.
        let writableBuffer = UnsafeMutablePointer(mutating: buffer)
        for i in 0..<text.utf16.count {
            writableBuffer[i] = numericCast(UInt8(ascii: "#"))
        }
        XCTAssertEqual(lineString as String, String(repeating: "#", count: text.utf16.count),
                       "the line's string should show the overwritten buffer")
        XCTAssertEqual(input as String, text)
        withExtendedLifetime(stringLine) {}
    }
}

/// A session that keeps the temporary variables of each function call a trigger asks it to
/// invoke and ignores every other message.
private final class InvokeRecordingTriggerSession: NSObject, iTermTriggerSession {
    private(set) var temporaryVariables: [[AnyHashable: Any]] = []
    private let scopeProvider = TriggerTestScopeProvider()

    func triggerSession(_ trigger: Trigger, invoke invocation: String, withVariables temporaryVariables: [AnyHashable: Any], captures captureStringArray: [String]) {
        self.temporaryVariables.append(temporaryVariables)
    }

    func triggerSessionRingBell(_ trigger: Trigger) {}
    func triggerSessionShowCapturedOutputTool(_ trigger: Trigger) {}
    func triggerSessionIsShellIntegrationInstalled(_ trigger: Trigger) -> Bool { return true }
    func triggerSessionShowShellIntegrationRequiredAnnouncement(_ trigger: Trigger) {}
    func triggerSession(_ trigger: Trigger, didCapture output: CapturedOutput) {}
    func triggerSessionShowCapturedOutputToolNotVisibleAnnouncementIfNeeded(_ trigger: Trigger) {}
    func triggerSession(_ trigger: Trigger, launchCoprocessWithCommand command: String, identifier: String?, silent: Bool) {}
    func triggerSessionVariableScopeProvider(_ trigger: Trigger) -> iTermTriggerScopeProvider { return scopeProvider }
    func triggerSessionShouldUseInterpolatedStrings(_ trigger: Trigger) -> Bool { return false }
    func triggerSession(_ trigger: Trigger, postUserNotificationWithMessage message: String, rateLimit: iTermRateLimitedUpdate) {}
    func triggerSession(_ trigger: Trigger, highlightTextIn rangeInScreenChars: NSRange, absoluteLine lineNumber: Int64, colors: [String: NSColor]) {}
    func triggerSession(_ trigger: Trigger, saveCursorLineAndStopScrolling stopScrolling: Bool) {}
    func triggerSession(_ trigger: Trigger, openPasswordManagerToAccountName accountName: String) {}
    func triggerSession(_ trigger: Trigger, runCommand command: String, with pool: iTermBackgroundCommandRunnerPool) {}
    func triggerSession(_ trigger: Trigger, writeText text: String) {}
    func triggerSession(_ trigger: Trigger, setRemoteHostName remoteHost: String) {}
    func triggerSession(_ trigger: Trigger, setCurrentDirectory text: String) {}
    func triggerSession(_ trigger: Trigger, didChangeNameTo newName: String) {}
    func triggerSession(_ trigger: Trigger, didDetectPromptAtAbsLine lineNumber: Int64, range: NSRange) {}
    func triggerSession(_ trigger: Trigger, makeHyperlinkTo url: URL, in rangeInString: NSRange, line lineNumber: Int64) {}
    func triggerSession(_ trigger: Trigger, setAnnotation annotation: PTYAnnotationReading, stringTo stringValue: String) {}
    func triggerSession(_ trigger: Trigger, highlightLineAt absCoord: VT100GridAbsCoord, colors: [AnyHashable: Any]) {}
    func triggerSession(_ trigger: Trigger, inject data: Data) {}
    func triggerSession(_ trigger: Trigger, setVariableNamed name: String, toValue value: Any) {}
    func triggerSession(_ trigger: Trigger, setSessionSpecificProfileBool value: Bool, forKey profileKey: String) {}
    func triggerSession(_ trigger: Trigger, showAlertWithMessage message: String, rateLimit: iTermRateLimitedUpdate, disable: @escaping () -> Void) {}
    func triggerSession(_ trigger: Trigger, makeAnnotationIn rangeInScreenChars: NSRange, line lineNumber: Int64) -> PTYAnnotationReading? { return nil }
    func triggerSessionIsInAlternateScreen() -> Bool { return false }
    func triggerSession(_ trigger: Trigger, addNamedMarkWithName identifier: String, atAbsoluteLine absLine: Int64) {}
    func triggerSession(_ trigger: Trigger, foldFromNamedMark identifier: String, toAbsoluteLine absLine: Int64) {}
    func triggerSession(_ trigger: Trigger, setRange rangeInScreenChars: NSRange, absoluteLine lineNumber: Int64, sgr csi: CSIParam) {}
    func triggerSetBufferInput(_ trigger: Trigger, shouldBuffer: Bool) {}
    func triggerSession(_ trigger: Trigger, setTabStatus status: VT100TabStatusUpdate) {}
    func triggerSession(_ trigger: Trigger, enterWorkgroupWithIdentifier workgroupUniqueIdentifier: String) {}
    func triggerSessionExitWorkgroup(_ trigger: Trigger, leaderOnly: Bool) {}
}
