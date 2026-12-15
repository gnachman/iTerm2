//
//  PTYSessionDeadKeyBindingTests.swift
//  iTerm2
//
//  A dead key (for example, the ` key on a French layout) produces a keyDown
//  with empty characters. A key binding on such a chord must still run.
//  https://gitlab.com/gnachman/iterm2/-/issues/13285
//

import XCTest
@testable import iTerm2SharedARC

private class KeyBindingSpyPTYSession: PTYSession {
    var spy_performedActions: [iTermKeyBindingAction] = []

    override func perform(_ action: iTermKeyBindingAction, event: NSEvent?) {
        spy_performedActions.append(action)
    }
}

final class PTYSessionDeadKeyBindingTests: XCTestCase {
    // kVK_ANSI_Backslash: the dead ` key on the Apple French layout.
    private let deadKeyCode: UInt16 = 42
    // kVK_ANSI_LeftBracket: the dead ^ key on the Apple French layout.
    private let otherDeadKeyCode: UInt16 = 33

    private func deadKeyEvent(keyCode: UInt16? = nil) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                              location: .zero,
                                              modifierFlags: .command,
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: "",
                                              charactersIgnoringModifiers: "",
                                              isARepeat: false,
                                              keyCode: keyCode ?? deadKeyCode))
    }

    private func makeSession(keyMap: [String: Any]) throws -> KeyBindingSpyPTYSession {
        let session = try XCTUnwrap(KeyBindingSpyPTYSession(synthetic: false))
        session.profile = [KEY_GUID: UUID().uuidString,
                           KEY_KEYBOARD_MAP: keyMap]
        return session
    }

    func testBoundDeadKeyRunsAction() throws {
        let event = try deadKeyEvent()
        let key = iTermKeystroke.withEvent(event).serialized
        let session = try makeSession(keyMap: [key: [iTermKeyBindingDictionaryKeyAction: KEY_ACTION.ACTION_NEXT_WINDOW.rawValue]])

        session.keyDown(event)

        XCTAssertEqual(session.spy_performedActions.count, 1)
        XCTAssertEqual(session.spy_performedActions.first?.keyAction, KEY_ACTION.ACTION_NEXT_WINDOW)
    }

    func testUnboundDeadKeyRunsNoAction() throws {
        let event = try deadKeyEvent()
        let session = try makeSession(keyMap: [:])

        session.keyDown(event)

        XCTAssertTrue(session.spy_performedActions.isEmpty)
    }

    // Every dead key has no character, so a binding on one must not match another by
    // character and modifiers alone.
    func testBindingOnOneDeadKeyDoesNotFireForAnother() throws {
        let key = iTermKeystroke.withEvent(try deadKeyEvent()).serialized
        let session = try makeSession(keyMap: [key: [iTermKeyBindingDictionaryKeyAction: KEY_ACTION.ACTION_NEXT_WINDOW.rawValue]])

        session.keyDown(try deadKeyEvent(keyCode: otherDeadKeyCode))

        XCTAssertTrue(session.spy_performedActions.isEmpty)
    }
}
