//
//  iTermBaseHotKeyRegistrationTests.swift
//  ModernTests
//
//  Registration of a hotkey whose key combination the system refuses. The
//  system refuses a combination that this process has already registered
//  through Carbon without going through iTermCarbonHotKeyController:
//  RegisterEventHotKey then returns eventHotKeyExistsErr. Each test
//  registers the combination through Carbon first and then asks a hotkey
//  to register it. Both registrations are removed when the test ends,
//  whether it passed or not.
//

import Carbon.HIToolbox
import XCTest
@testable import iTerm2SharedARC

final class iTermBaseHotKeyRegistrationTests: XCTestCase {
    // Function key F19 with Command, Option, Control and Shift held, a
    // combination nothing else in the test host registers.
    private let keyCode = UInt32(kVK_F19)

    // Registers the test's combination directly with Carbon, so that a
    // later registration of the same combination in this process fails,
    // and removes that registration when the test ends.
    private func occupyCombination() throws {
        var eventHotKey: EventHotKeyRef?
        // The signature is the four characters “TEST”, which no hotkey of
        // the app uses.
        let hotKeyID = EventHotKeyID(signature: OSType(0x5445_5354), id: 1)
        let status = RegisterEventHotKey(keyCode,
                                         UInt32(cmdKey | optionKey | controlKey | shiftKey),
                                         hotKeyID,
                                         GetEventDispatcherTarget(),
                                         0,
                                         &eventHotKey)
        XCTAssertEqual(status, noErr)
        let occupied = try XCTUnwrap(eventHotKey)
        addTeardownBlock {
            UnregisterEventHotKey(occupied)
        }
    }

    // A hotkey for the test's combination, unregistered when the test ends.
    private func makeHotKey() throws -> iTermBaseHotKey {
        let shortcut = iTermShortcut(keyCode: UInt(keyCode),
                                     hasKeyCode: true,
                                     modifiers: [.command, .option, .control, .shift],
                                     characters: "",
                                     charactersIgnoringModifiers: "")
        let hotKey = try XCTUnwrap(iTermBaseHotKey(shortcuts: [shortcut],
                                                   hasModifierActivation: false,
                                                   modifierActivation: .shift))
        addTeardownBlock {
            hotKey.unregister()
        }
        return hotKey
    }

    // Registering a hotkey whose combination the system refuses raises no
    // exception, and the hotkey can then be unregistered.
    func testRegisteringACombinationTheSystemRefusesRaisesNothing() throws {
        try occupyCombination()
        let hotKey = try makeHotKey()

        XCTAssertNoThrow(try ObjCTry { hotKey.register() })
        XCTAssertNoThrow(try ObjCTry { hotKey.unregister() })
    }
}
