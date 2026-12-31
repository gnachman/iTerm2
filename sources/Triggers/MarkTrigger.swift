//
//  MarkTrigger.swift
//  iTerm
//
//  Created by George Nachman on 4/22/14.
//

/// A trigger that sets a mark on the cursor's line when it fires. Its parameter, chosen from a
/// popup, says whether the session also stops scrolling so the marked line stays in view.
@objc(MarkTrigger)
class MarkTrigger: Trigger {
    /// The tags of the parameter popup's items, which are stored as the trigger's parameter.
    private enum Tag: Int32 {
        case keepScrolling = 0
        case stopScrolling = 1
    }

    override class var title: String {
        return String(localized: "Trigger.Mark.Title", defaultValue: "Set Mark", comment: "Trigger action name: set a mark at the matching line")
    }

    override var description: String {
        if shouldStopScrolling() {
            return String(localized: "Trigger.Mark.DescriptionStopScrolling", defaultValue: "Set Mark and stop scrolling", comment: "Description of a Set Mark trigger that also stops scrolling")
        }
        return String(localized: "Trigger.Mark.DescriptionContinueScrolling", defaultValue: "Set Mark and continue scrolling", comment: "Description of a Set Mark trigger that keeps scrolling")
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return ""
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func paramIsPopupButton() -> Bool {
        return true
    }

    // Marking the same line again changes nothing, so the trigger may run again on a line it has
    // already matched.
    override var isIdempotent: Bool {
        return true
    }

    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesSet)
        return set
    }

    // The popup lists its items sorted by title, so an item's index is its tag's position in
    // that order. An object equal to no tag has index -1.
    override func index(for object: Any) -> Int {
        return objectsSortedByValue(inDict: menuItemsForPoupupButton() ?? [:]).firstIndex { tag in
            (tag as? NSObject)?.isEqual(object) ?? false
        } ?? -1
    }

    // The tag shown at a popup index, or nil for an index outside the popup.
    override func object(at index: Int) -> Any? {
        let tags = objectsSortedByValue(inDict: menuItemsForPoupupButton() ?? [:])
        guard tags.indices.contains(index) else {
            return nil
        }
        return tags[index]
    }

    override func menuItemsForPoupupButton() -> [AnyHashable: Any]? {
        return [NSNumber(value: Tag.keepScrolling.rawValue): String(localized: "Trigger.Mark.Param.KeepScrolling", defaultValue: "Keep Scrolling", comment: "Set Mark trigger option: keep the terminal scrolling when the mark is set"),
                NSNumber(value: Tag.stopScrolling.rawValue): String(localized: "Trigger.Mark.Param.StopScrolling", defaultValue: "Stop Scrolling", comment: "Set Mark trigger option: stop scrolling and hold the view at the mark")]
    }

    // Whether the parameter selects the item that stops scrolling. The parameter is the popup's
    // tag as a number, or as a string in a hand-written trigger, and is read the way -intValue
    // reads it: a number keeps its low 32 bits and drops any fraction, and a string gives its
    // leading integer, saturated to the range of Int32, or 0. A missing parameter is 0.
    @objc private func shouldStopScrolling() -> Bool {
        let value: Int32
        switch param {
        case nil:
            value = 0
        case let number as NSNumber:
            value = number.int32Value
        case let string as NSString:
            value = string.intValue
        case let other?:
            it_fatalError("MarkTrigger parameter of unexpected type \(type(of: other))")
        }
        return value == Tag.stopScrolling.rawValue
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString stringLine: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        session.triggerSession(self, saveCursorLineAndStopScrolling: shouldStopScrolling())
        return true
    }

    // The index is 0, 1 or -1, so narrowing it to the 32-bit result loses nothing.
    override func defaultIndex() -> Int32 {
        return Int32(truncatingIfNeeded: index(for: NSNumber(value: Tag.keepScrolling.rawValue)))
    }

    override func paramAttributedString() -> NSAttributedString? {
        let message = shouldStopScrolling() ? String(localized: "Trigger.Mark.ParamStopScrolling", defaultValue: "and stop scrolling", comment: "Shown in the trigger list right after the action name “Set Mark”, so together they read “Set Mark and stop scrolling”. Translate so it reads naturally after the translated action name.") : ""
        return NSAttributedString(string: message, attributes: regularAttributes())
    }
}
