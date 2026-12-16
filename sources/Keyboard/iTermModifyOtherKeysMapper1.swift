//
//  iTermModifyOtherKeysMapper1.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 10/1/20.
//

import AppKit
import Carbon.HIToolbox

// The key mapper used while the program in the terminal has turned on xterm's modifyOtherKeys
// at level 1. At that level only some modified keys are reported in xterm's
// CSI 27 ; modifiers ; code ~ form: those that have no well-known encoding of their own. This
// mapper decides which keys those are and hands them to an iTermModifyOtherKeysMapper, which
// encodes them. Every other key goes to an iTermStandardKeyMapper, which sends what it would
// send with modifyOtherKeys off.
@objc(iTermModifyOtherKeysMapper1)
class iTermModifyOtherKeysMapper1: NSObject, iTermKeyMapper, iTermTmuxControlModeKeyNaming {
    private let standard = iTermStandardKeyMapper()
    private let modifyOther = iTermModifyOtherKeysMapper()

    // Both inner mappers take their configuration from this delegate, so setting it sets theirs.
    @objc weak var delegate: (any iTermStandardKeyMapperDelegate & iTermModifyOtherKeysMapperDelegate)? {
        didSet {
            standard.delegate = delegate
            modifyOther.delegate = delegate
        }
    }

    var keyMapperWantsKeyUp: Bool {
        false
    }

    func keyMapperString(forPreCocoaEvent event: NSEvent) -> String? {
        if shouldModifyOtherKeys(for: event) {
            return modifyOther.keyMapperString(forPreCocoaEvent: event)
        }
        return standard.keyMapperString(forPreCocoaEvent: event)
    }

    func keyMapperData(forPostCocoaEvent event: NSEvent) -> Data? {
        if shouldModifyOtherKeys(for: event) {
            return modifyOther.keyMapperData(forPostCocoaEvent: event)
        }
        return standard.keyMapperData(forPostCocoaEvent: event)
    }

    func keyMapperData(forKeyUp event: NSEvent) -> Data? {
        if shouldModifyOtherKeys(for: event) {
            return modifyOther.keyMapperData(forKeyUp: event)
        }
        return standard.keyMapperData(forKeyUp: event)
    }

    func keyMapperShouldBypassPreCocoa(for event: NSEvent) -> Bool {
        if shouldModifyOtherKeys(for: event) {
            return modifyOther.keyMapperShouldBypassPreCocoa(for: event)
        }
        return standard.keyMapperShouldBypassPreCocoa(for: event)
    }

    func keyMapperSetEvent(_ event: NSEvent) {
        if shouldModifyOtherKeys(for: event) {
            modifyOther.keyMapperSetEvent(event)
        } else {
            standard.keyMapperSetEvent(event)
        }
    }

    // When a keystroke is routed to performKeyEquivalent instead of keyDown, this is called to
    // check if the key mapper is interested in it.
    func keyMapperWantsKeyEquivalent(_ event: NSEvent) -> Bool {
        if shouldModifyOtherKeys(for: event) {
            DLog("Passing to other")
            return modifyOther.keyMapperWantsKeyEquivalent(event)
        }
        DLog("Passing to standard")
        return standard.keyMapperWantsKeyEquivalent(event)
    }

    // Each inner mapper's own dictionary value is exactly its part of this one: the standard
    // mapper's asks its delegate to update its configuration and then describes that
    // configuration, and the modifyOtherKeys mapper's describes what its delegate reports. Both
    // inner mappers have this mapper's delegate.
    //
    // The session compares this value with the one it saved, using isEqual:, on every screen
    // refresh. Each inner value therefore stays the NSDictionary its mapper returns. A direct
    // call from Swift would convert it to a Swift dictionary, and isEqual: on converted
    // dictionaries is several times slower than on NSDictionary objects.
    func keyMapperDictionaryValue() -> [AnyHashable: Any] {
        ["standard": Self.unconvertedDictionaryValue(of: standard),
         "modifyOther": Self.unconvertedDictionaryValue(of: modifyOther)]
    }

    // The name of -keyMapperDictionaryValue, the method that value(forKey:) calls.
    private static let dictionaryValueKey = NSStringFromSelector(#selector(iTermKeyMapper.keyMapperDictionaryValue))

    // Key-value coding returns the NSDictionary unconverted.
    private static func unconvertedDictionaryValue(of mapper: NSObject) -> Any {
        // Neither inner mapper returns nil; value(forKey:) is typed optional.
        mapper.value(forKey: dictionaryValueKey) ?? NSDictionary()
    }

    func shouldHandleBuckyBits() -> Bool {
        false
    }

    func handleKeyDown(withBuckyBits event: NSEvent) -> String? {
        nil
    }

    func handleKeyUp(withBuckyBits event: NSEvent) -> String? {
        nil
    }

    func handleFlagsChanged(withBuckyBits event: NSEvent) -> String? {
        nil
    }

    func wouldReportControlReturn() -> Bool {
        true
    }

    func transformedText(toInsert text: String) -> String {
        text
    }

    func tmuxControlModeKeyName(for event: NSEvent) -> String? {
        if shouldModifyOtherKeys(for: event) {
            return modifyOther.tmuxControlModeKeyName(for: event)
        }
        // Keys that fall through to the standard mapper have format-independent encodings that
        // are already correct in a -CC pane, so they keep the byte path.
        return nil
    }
}

private extension iTermModifyOtherKeysMapper1 {
    enum KeyType {
        case regular  // Letters, unrecognized symbols, etc.
        case number(digit: Int)
        case symbol
        case function
        case tab
        case esc
        case `return`
    }

    // The modifiers that decide how a key is reported.
    static let reportedModifiers: NSEvent.ModifierFlags = [.option, .shift, .control]

    // The characters, besides digits, that are reported as symbols. The search compares
    // characters by canonical equivalence, so U+037E GREEK QUESTION MARK is found as a semicolon.
    static let symbols = ",.;=-\\?|{}_+~!@#$%^&*()"

    func keyType(for event: NSEvent) -> KeyType {
        if event.modifierFlags.contains(.function) {
            return .function
        }
        guard let c = event.charactersIgnoringModifiers?.utf16.first else {
            // A dead key gives a key-down event with no characters. It is classified as a
            // function key, which the standard mapper handles.
            return .function
        }
        let zero: UInt16 = numericCast(UInt8(ascii: "0"))
        let nine: UInt16 = numericCast(UInt8(ascii: "9"))
        if (zero...nine).contains(c) {
            // bounded-by-guard: c is at least zero here, so the subtraction cannot wrap.
            return .number(digit: numericCast(c - zero))
        }
        // A lone surrogate decodes to U+FFFD, which is not in the set, just as the lone
        // surrogate itself is not.
        if Self.symbols.contains(String(decoding: [c], as: UTF16.self)) {
            return .symbol
        }
        switch numericCast(event.keyCode) as Int {
        case kVK_Tab:
            return .tab
        case kVK_Escape:
            return .esc
        case kVK_Return:
            return .return
        default:
            return .regular
        }
    }

    // Describes each UTF-16 code unit of the string: printable ASCII as itself, anything else as
    // \u followed by four lowercase hex digits.
    func escapeString(_ string: String) -> String {
        string.utf16.map { c in
            if (0x20...0x7e).contains(c) {
                // A printable ASCII code unit is below 0x80, so its low byte is its whole value.
                return String(UnicodeScalar(UInt8(truncatingIfNeeded: c)))
            }
            let hex = String(c, radix: 16)
            return "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
        }.joined()
    }

    // Names the function, control, option and shift modifiers in the flags, such as "C_ | S_".
    func mods(_ flags: NSEvent.ModifierFlags) -> String {
        let names: [(NSEvent.ModifierFlags, String)] = [(.function, "F_"),
                                                         (.control, "C_"),
                                                         (.option, "M_"),
                                                         (.shift, "S_")]
        return names.filter { flags.contains($0.0) }.map { $0.1 }.joined(separator: " | ")
    }

    // This is an attempt to port ModifyOtherKeys() from xterm's input.c in the case that
    // keyboard->modify_now.other_keys == 1. It's probably wrong because xlib's documentation is
    // aggressively vague.
    //
    // Returns true when the modifyOtherKeys mapper should report the event and false when the
    // standard mapper should.
    func shouldModifyOtherKeys(for event: NSEvent) -> Bool {
        DLog("\(event)")
        if event.type != .keyDown {
            DLog("Not key down")
            return false
        }
        let modifiers = event.it_modifierFlags
        if modifiers.contains(.function) {
            DLog("Is a function key")
            return false
        }
        if modifiers.contains(.numericPad) {
            DLog("Is numeric keypad")
            return false
        }
        if modifiers.isDisjoint(with: Self.reportedModifiers) {
            DLog("No modifier pressed")
            return false
        }

        switch keyType(for: event) {
        case .regular:
            return shouldModifyOtherKeys(forRegularEvent: event)
        case .number(let digit):
            return shouldModifyOtherKeys(forNumberEvent: event, digit: digit)
        case .symbol:
            return shouldModifyOtherKeys(forSymbolEvent: event)
        case .function:
            return shouldModifyOtherKeys(forFunctionEvent: event)
        case .tab:
            return shouldModifyOtherKeys(forTabEvent: event)
        case .esc:
            return shouldModifyOtherKeys(forEscEvent: event)
        case .return:
            return shouldModifyOtherKeys(forReturnEvent: event)
        }
    }

    func shouldModifyOtherKeys(forRegularEvent event: NSEvent) -> Bool {
        DLog("Regular event")
        return false
    }

    // Control with a digit that has a control-character equivalent sends that character (with
    // shift, control-2 is control-@ and control-6 is control-^; without it, control-2 through
    // control-8 are the classic control characters), so only the other digits are reported.
    func shouldModifyOtherKeys(forNumberEvent event: NSEvent, digit: Int) -> Bool {
        DLog("Number event")
        let flags = event.it_modifierFlags.intersection(Self.reportedModifiers)
        let control = flags.contains(.control)
        let meta = flags.contains(.option)
        let shift = flags.contains(.shift)
        DLog("control=\(control) meta=\(meta) shirt=\(shift) digit=\(digit)")
        if control && shift {
            return digit != 2 && digit != 6
        }
        if control {
            return !(2...8).contains(digit)
        }
        return false
    }

    func shouldModifyOtherKeys(forSymbolEvent event: NSEvent) -> Bool {
        let flags = event.it_modifierFlags.intersection(Self.reportedModifiers)
        let control = flags.contains(.control)
        let meta = flags.contains(.option)
        let shift = flags.contains(.shift)
        let characters = event.charactersIgnoringModifiers ?? ""
        DLog("control=\(control) meta=\(meta) shirt=\(shift) charactersIgnoringModifiers=\(characters)")

        guard control else {
            return false
        }
        // These are the symbols that have a control-character equivalent with these modifiers.
        let symbolsWithControlEquivalent = shift ? "@^{}[]\\-_`'/" : "{}[]\\`'"
        return !symbolsWithControlEquivalent.contains(characters)
    }

    func shouldModifyOtherKeys(forFunctionEvent event: NSEvent) -> Bool {
        DLog("function event")
        return false
    }

    func shouldModifyOtherKeys(forTabEvent event: NSEvent) -> Bool {
        let flags = event.it_modifierFlags.intersection(Self.reportedModifiers)
        let control = flags.contains(.control)
        let meta = flags.contains(.option)
        let shift = flags.contains(.shift)
        DLog("control=\(control) meta=\(meta) shift=\(shift)")
        return control && !meta && !shift
    }

    func shouldModifyOtherKeys(forEscEvent event: NSEvent) -> Bool {
        let flags = event.it_modifierFlags.intersection(Self.reportedModifiers)
        let control = flags.contains(.control)
        let meta = flags.contains(.option)
        let shift = flags.contains(.shift)
        DLog("control=\(control) meta=\(meta) shift=\(shift)")
        return (control && meta) || (!control && meta && shift)
    }

    func shouldModifyOtherKeys(forReturnEvent event: NSEvent) -> Bool {
        let flags = event.it_modifierFlags.intersection(Self.reportedModifiers)
        let control = flags.contains(.control)
        let shift = flags.contains(.shift)
        DLog("control=\(control) shift=\(shift)")
        return control || shift
    }
}
