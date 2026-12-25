//
//  AppleScriptDictionaryAccessTests.swift
//  ModernTests
//
//  Checks the AppleScript dictionary (iTerm2.sdef) as Cocoa scripting loads it from the app
//  bundle. The test host is the app, so the registered class descriptions are the ones a script
//  talks to. Properties that have a getter but no setter must be declared read-only, so that a
//  script that sets one gets Cocoa's “can't set” error instead of an exception in the app. The
//  session property “use underline color” must read and write the profile setting that decides
//  whether the session draws underlines in the dedicated underline color. A reference to a tab
//  must keep naming the same tab when other tabs close.
//

import XCTest
@testable import iTerm2SharedARC

final class AppleScriptDictionaryAccessTests: XCTestCase {
    // Each entry names the class that implements an sdef class and the cocoa key of a property
    // that the class can read but not write. Classes are looked up by name, as Cocoa scripting
    // looks up the sdef's cocoa class names.
    private let readOnlyKeys: [(String, String)] = [
        ("iTermApplication", "currentScriptingWindow"),
        ("iTermScriptingWindow", "scriptFrontmost"),
        ("iTermScriptingWindow", "currentTab"),
        ("iTermScriptingWindow", "currentSession"),
        ("iTermScriptingWindow", "isHotkeyWindow"),
        ("iTermScriptingWindow", "hotkeyWindowProfile"),
        ("PTYTab", "indexOfTab"),
        ("PTYTab", "title"),
        ("PTYTab", "uniqueId"),
        ("PTYSession", "isProcessing"),
        ("PTYSession", "isAtShellPrompt"),
        ("PTYSession", "text"),
    ]

    // Cocoa scripting refuses a set command for a key that
    // -[NSScriptClassDescription isReadOnlyKey:] reports as read-only, even where another property
    // shares the key (the session's `text`). Swift cannot call that method because it is
    // deprecated, and hasWritablePropertyForKey: answers differently for a shared key, so this
    // calls it through its implementation pointer.
    private func isReadOnly(_ description: NSScriptClassDescription, _ key: String) -> Bool {
        typealias Function = @convention(c) (AnyObject, Selector, NSString) -> Bool
        let selector = NSSelectorFromString("isReadOnlyKey:")
        guard let implementation = description.method(for: selector) else {
            XCTFail("NSScriptClassDescription does not implement isReadOnlyKey:")
            return false
        }
        return unsafeBitCast(implementation, to: Function.self)(description, selector, key as NSString)
    }

    func testPropertiesWithoutSettersAreReadOnly() throws {
        for (className, key) in readOnlyKeys {
            let cls: AnyClass = try XCTUnwrap(NSClassFromString(className), "no class named \(className)")
            let description = try XCTUnwrap(NSScriptClassDescription(for: cls),
                                            "no script class description for \(className)")
            XCTAssertTrue(isReadOnly(description, key),
                          "\(className).\(key) is writable in the dictionary but has no setter")
        }
    }

    // A script can keep a reference to a tab, and through it to the tab's sessions, while earlier
    // tabs close. The reference must still lead to the same tab, not to the one that took its
    // position, and to nothing once the tab itself has closed.
    func testTabReferenceFollowsTheTabWhenOtherTabsClose() throws {
        let fixture = TerminalWindowTestFixture()
        defer {
            fixture.close()
        }
        fixture.addTab()
        fixture.addTab()
        let tabs = try XCTUnwrap(fixture.terminal.tabs())
        XCTAssertEqual(tabs.count, 3)
        let session = try XCTUnwrap(tabs[1].sessions().first)
        let tabReference = try XCTUnwrap(tabs[1].objectSpecifier)
        let sessionReference = try XCTUnwrap(session.objectSpecifier)

        fixture.terminal.close(tabs[0])
        XCTAssertTrue(tabReference.objectsByEvaluatingSpecifier as? PTYTab === tabs[1])
        XCTAssertTrue(sessionReference.objectsByEvaluatingSpecifier as? PTYSession === session)

        fixture.terminal.close(tabs[1])
        XCTAssertNil(tabReference.objectsByEvaluatingSpecifier)
    }

    func testUseUnderlineColorIsReadWriteInTheDictionary() throws {
        let description = try XCTUnwrap(NSScriptClassDescription(for: PTYSession.self))
        XCTAssertTrue(description.hasProperty(forKey: "useUnderlineColor"))
        XCTAssertFalse(isReadOnly(description, "useUnderlineColor"))
    }

    func testUseUnderlineColorReadsAndWritesTheSessionsProfile() throws {
        let fixture = TerminalWindowTestFixture()
        defer {
            fixture.close()
        }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let profileKey = session.amendedColorKey(KEY_USE_UNDERLINE_COLOR)
        let underlineColor = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1)

        // Cocoa scripting reads and writes the property through key-value coding with the cocoa
        // key. Key-value coding raises an Objective-C exception for a key the class does not
        // implement, so the accessors are checked first and the test stops if they are missing.
        let hasGetter = session.responds(to: NSSelectorFromString("useUnderlineColor"))
        let hasSetter = session.responds(to: NSSelectorFromString("setUseUnderlineColor:"))
        XCTAssertTrue(hasGetter, "PTYSession has no getter for useUnderlineColor")
        XCTAssertTrue(hasSetter, "PTYSession has no setter for useUnderlineColor")
        guard hasGetter && hasSetter else {
            return
        }
        // The stock profile has no underline color, so one is set first. While the setting is
        // off, the color map has no underline color and underlines use the text color.
        session.setValue(false, forKey: "useUnderlineColor")
        session.setValue(underlineColor, forKey: "underlineColor")
        XCTAssertNil(session.screen.colorMap.color(forKey: kColorMapUnderline))

        session.setValue(true, forKey: "useUnderlineColor")
        XCTAssertEqual(session.value(forKey: "useUnderlineColor") as? Bool, true)
        XCTAssertEqual(session.profile?[profileKey] as? Bool, true)
        let drawn = try XCTUnwrap(session.screen.colorMap.color(forKey: kColorMapUnderline)?.usingColorSpace(.sRGB),
                                  "turning on the underline color should give the color map an underline color")
        XCTAssertEqual(drawn.redComponent, 0.2, accuracy: 0.01)
        XCTAssertEqual(drawn.greenComponent, 0.4, accuracy: 0.01)
        XCTAssertEqual(drawn.blueComponent, 0.8, accuracy: 0.01)

        session.setValue(false, forKey: "useUnderlineColor")
        XCTAssertEqual(session.value(forKey: "useUnderlineColor") as? Bool, false)
        XCTAssertEqual(session.profile?[profileKey] as? Bool, false)
        XCTAssertNil(session.screen.colorMap.color(forKey: kColorMapUnderline),
                     "turning off the underline color should remove it from the color map")
    }
}
