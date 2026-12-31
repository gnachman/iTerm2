//
//  iTermRPCTrigger.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/22/18.
//

/// A trigger that invokes a function registered by a Python API script. Its parameter is the
/// function call. The call sees the match through temporary variables: the captured strings,
/// their ranges, the text of the line and its absolute line number.
@objc(iTermRPCTrigger)
class iTermRPCTrigger: Trigger {
    private static let capturedStringsPath = "trigger.captured_strings"
    private static let capturedRangesPath = "trigger.captured_ranges"
    private static let inputPath = "trigger.input"
    private static let lineNumberPath = "trigger.line_number"

    override class var title: String {
        return String(localized: "Trigger.RPC.Title", defaultValue: "Invoke Script Function", comment: "Trigger action name: invoke a registered Python API script function")
    }

    override var description: String {
        // A missing parameter is shown as "(null)", and a parameter that is not a string, such
        // as a number in a hand-written trigger, by its own description.
        let shown = param.map { "\($0)" } ?? "(null)"
        return String(localized: "Trigger.RPC.Description", defaultValue: "Invoke Script Function “\(shown)”", comment: "Description of an Invoke Script Function trigger. The placeholder is the function call.")
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.RPC.Placeholder", defaultValue: "Function call", comment: "Placeholder for the parameter field of an Invoke Script Function trigger: a script function call expression")
    }

    override func takesParameter() -> Bool {
        return true
    }

    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesSet)
        return set
    }

    /// The names of the temporary variables that performAction defines for the function call.
    /// The parameter editor offers them as completions, so a new variable must be added here too.
    @objc private func allPaths() -> [String] {
        return [Self.capturedStringsPath,
                Self.capturedRangesPath,
                Self.inputPath,
                Self.lineNumberPath]
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString stringLine: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        guard let invocation = param as? String else {
            DLog("Not invoking: parameter is not a string: \(param.map { "\($0)" } ?? "(null)")")
            return true
        }

        // SWIFT-MIGRATION-SHIM: Trigger, still in Objective-C, passes the captured ranges as a C array with one range for each captured string.
        let ranges = UnsafeBufferPointer(start: capturedRanges, count: strings.count)
        let captureRanges: [[NSNumber]] = ranges.map {
            [NSNumber(value: $0.location), NSNumber(value: $0.length)]
        }

        let temporaryVariables: [AnyHashable: Any] = [
            Self.capturedStringsPath: strings,
            Self.capturedRangesPath: captureRanges,
            Self.inputPath: stringLine.stringValue ?? "",
            Self.lineNumberPath: NSNumber(value: lineNumber)
        ]
        session.triggerSession(self, invoke: invocation, withVariables: temporaryVariables, captures: strings)
        return true
    }

    override func newParameterDelegate(withPassthrough passthrough: NSTextFieldDelegate) -> iTermFocusReportingTextFieldDelegate? {
        let pathSource = iTermVariableHistory.pathSource(for: .session, augmentedWith: Set(allPaths()))
        return iTermFunctionCallTextFieldDelegate(pathSource: pathSource,
                                                  passthrough: passthrough,
                                                  functionsOnly: true)
    }
}
