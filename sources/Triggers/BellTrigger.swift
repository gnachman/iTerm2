//
//  BellTrigger.swift
//  iTerm
//
//  Created by George Nachman on 9/23/11.
//

/// A trigger that rings the terminal bell in the session where it fires.
@objc(BellTrigger)
class BellTrigger: Trigger {
    override var description: String {
        return String(localized: "Trigger.Bell.Description", defaultValue: "Ring Bell", comment: "Description of a Ring Bell trigger, shown when importing triggers and in the Triggers menu")
    }

    override class var title: String {
        return String(localized: "Trigger.Bell.Title", defaultValue: "Ring Bell", comment: "Trigger action name: ring the terminal bell")
    }

    override func takesParameter() -> Bool {
        return false
    }

    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesSet)
        return set
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString s: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        DLog("Ring bell trigger running")
        session.triggerSessionRingBell(self)
        return true
    }
}
