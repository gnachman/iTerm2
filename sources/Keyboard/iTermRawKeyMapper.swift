//
//  iTermRawKeyMapper.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/6/19.
//

import AppKit

// The key mapper used while raw key reporting (DECSET 1337) is on. It reports every key
// down, key up and flags-changed event to the program in the terminal:
//
//   esc ] 1337 ; f ; flags ^G
//   esc ] 1337 ; u ; flags ; hex-string ; key-code ; hex-string-ignoring-modifiers-except-shift ^G
//   esc ] 1337 ; d ; flags ; hex-string ; key-code ; hex-string-ignoring-modifiers-except-shift ^G
//
// The hex strings are the UTF-8 bytes of the event's characters, two lowercase hex digits
// per byte.
@objc(iTermRawKeyMapper)
class iTermRawKeyMapper: NSObject, iTermKeyMapper {
    // Returns false because key up events are reported only when the program turns on key-up
    // reporting with DECSET 1337, which PTYSession checks on its own.
    var keyMapperWantsKeyUp: Bool {
        false
    }

    func keyMapperSetEvent(_ event: NSEvent) {
    }

    func keyMapperString(forPreCocoaEvent event: NSEvent) -> String? {
        rawKeyString(for: event)
    }

    func keyMapperData(forPostCocoaEvent event: NSEvent) -> Data? {
        rawKeyString(for: event).map { Data($0.utf8) }
    }

    func keyMapperData(forKeyUp event: NSEvent) -> Data? {
        rawKeyString(for: event).map { Data($0.utf8) }
    }

    func keyMapperShouldBypassPreCocoa(for event: NSEvent) -> Bool {
        DLog("Raw key  mapper never bypasses pre-cocoa")
        return false
    }

    func keyMapperWantsKeyEquivalent(_ event: NSEvent) -> Bool {
        DLog("Raw key mapper always wants key equivalent")
        return true
    }

    func keyMapperDictionaryValue() -> [AnyHashable: Any] {
        [:]
    }

    func transformedText(toInsert text: String) -> String {
        text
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
}

private extension iTermRawKeyMapper {
    // For each modifier, the device-dependent flag that says the right-hand key is down,
    // and the bits reported for the left-hand and right-hand keys.
    static let modifierBits: [(modifier: NSEvent.ModifierFlags,
                               right: NSEvent.ModifierFlags,
                               leftBit: Int,
                               rightBit: Int)] = [
        (.shift, .rightShift, 1, 2),
        (.option, .rightOption, 4, 8),
        (.control, .rightControl, 16, 32),
        (.command, .rightCommand, 64, 128),
    ]
    static let repeatBit = 256

    // A modifier whose right-hand key is down is reported as the right-hand key only, even
    // when the left-hand key is down too. The result is one more than the bits, so that no
    // modifiers is reported as 1.
    func csiModifiers(_ modifiers: NSEvent.ModifierFlags, isRepeat: Bool) -> Int {
        var bits = 0
        for entry in Self.modifierBits where modifiers.contains(entry.modifier) {
            bits |= modifiers.contains(entry.right) ? entry.rightBit : entry.leftBit
        }
        if isRepeat {
            bits |= Self.repeatBit
        }
        return bits + 1
    }

    // The UTF-8 bytes of the string as lowercase hex, up to the first NUL. A string that
    // holds an unpaired surrogate has no UTF-8 form and gives the empty string, as does nil.
    // The string is converted through NSString because a Swift String would replace the
    // unpaired surrogate with U+FFFD and report its bytes instead.
    func hex(_ string: String?) -> String {
        guard let string,
              let data = (string as NSString).data(using: String.Encoding.utf8.rawValue) else {
            return ""
        }
        return data.prefix { $0 != 0 }.map { byte in
            let digits = String(byte, radix: 16)
            return byte < 16 ? "0" + digits : digits
        }.joined()
    }

    // Returns nil for an event that is not a key down, key up or flags-changed event.
    func rawKeyString(for event: NSEvent) -> String? {
        let name: String
        switch event.type {
        case .flagsChanged:
            return "\u{1b}]1337;f;\(csiModifiers(event.it_modifierFlags, isRepeat: false))\u{07}"
        case .keyDown:
            name = "d"
        case .keyUp:
            name = "u"
        default:
            return nil
        }
        let modifiers = event.it_modifierFlags
        let flags = csiModifiers(modifiers, isRepeat: event.isARepeat)
        // Function keys, such as the arrows and F1, report no characters.
        let isFunctionKey = modifiers.contains(.function)
        let characters = isFunctionKey ? "" : hex(event.characters)
        let charactersIgnoringModifiers = isFunctionKey ? "" : hex(event.charactersIgnoringModifiers)
        return "\u{1b}]1337;\(name);\(flags);\(characters);\(event.keyCode);\(charactersIgnoringModifiers)\u{07}"
    }
}
