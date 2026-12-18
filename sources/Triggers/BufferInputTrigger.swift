//
//  BufferInputTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 12/12/25.
//


@objc(iTermBufferInputTrigger)
class BufferInputTrigger: Trigger {
    private enum Tag: Int {
        case start = 0
        case stop = 1
    }

    @objc var shouldBuffer: Bool {
        switch Tag(rawValue: (self.param as? NSNumber)?.intValue ?? 0) {
        case .none, .start:
            return true
        case .stop:
            return false
        }
    }
    override var description: String {
        if shouldBuffer {
            return String(localized: "Trigger.BufferInput.DescriptionStart", defaultValue: "Buffer Input", comment: "Description of a Buffer Input trigger that starts buffering keyboard input")
        } else {
            return String(localized: "Trigger.BufferInput.DescriptionStop", defaultValue: "Stop Buffering Input", comment: "Description of a Buffer Input trigger that stops buffering and releases buffered input")
        }
    }

    override static var title: String {
        return String(localized: "Trigger.BufferInput.Title", defaultValue: "Buffer Input…", comment: "Trigger action name: buffer keyboard input until told to stop")
    }

    override func takesParameter() -> Bool {
        return true
    }

    // Requires a live session to buffer input
    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesExceptSessionEndedSet)
        return set
    }

    override func paramIsPopupButton() -> Bool {
        true
    }

    override var isIdempotent: Bool {
        return true
    }

    override func index(for object: Any?) -> Int {
        return objectsSortedByValue(inDict: menuItemsForPoupupButton()!).firstIndex { obj in
            (obj as? NSNumber) == (object as? NSNumber)
        } ?? -1
    }

    override func object(at index: Int) -> Any? {
        let sorted = objectsSortedByValue(inDict: menuItemsForPoupupButton()!)
        return sorted[index]
    }

    override func menuItemsForPoupupButton() -> [AnyHashable : Any]? {
        [ NSNumber(value: Tag.start.rawValue): String(localized: "Trigger.BufferInput.Param.Start", defaultValue: "Start Buffering Input", comment: "Buffer Input trigger option: begin buffering keyboard input"),
          NSNumber(value: Tag.stop.rawValue): String(localized: "Trigger.BufferInput.Param.Stop", defaultValue: "Stop Buffering Input", comment: "Buffer Input trigger option: stop buffering and release buffered input") ]
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString s: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        session.triggerSetBufferInput(self, shouldBuffer: shouldBuffer)
        return false
    }

    override func paramAttributedString() -> NSAttributedString? {
        NSAttributedString(string: shouldBuffer ? String(localized: "Trigger.BufferInput.ParamStart", defaultValue: "Start buffering", comment: "Trigger list label for a Buffer Input trigger that starts buffering keyboard input") : String(localized: "Trigger.BufferInput.ParamStop", defaultValue: "Stop buffering", comment: "Trigger list label for a Buffer Input trigger that stops buffering keyboard input"),
                           attributes: regularAttributes())
    }
}
