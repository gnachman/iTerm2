//
//  StopTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 5/15/15.
//

/// A trigger that stops any further triggers from being evaluated on the line it matches.
@objc(StopTrigger)
class StopTrigger: Trigger {
    override class var title: String {
        return String(localized: "Trigger.Stop.Title", defaultValue: "Stop Processing Triggers", comment: "Trigger action name: stop evaluating any further triggers on this line")
    }

    override var description: String {
        return StopTrigger.title
    }

    override func takesParameter() -> Bool {
        return false
    }

    override var isIdempotent: Bool {
        return true
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString s: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        // SWIFT-MIGRATION-SHIM: Trigger, still in Objective-C, passes the stop flag as a BOOL pointer. The pointer goes away when Trigger is ported.
        stop.pointee = true
        return false
    }
}
