//
//  iTermHotKeyProfileBindingControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermHotKeyProfileBindingController, the shared
//  object that keeps the hotkeys of profiles with a hotkey window registered
//  with iTermHotKeyController in step with the profiles. The application
//  delegate creates the shared instance at launch, the profile manager sends
//  it -refresh after loading the profiles, and it refreshes itself when the
//  profile model posts kReloadAllProfiles or kReloadAddressBookNotification.
//
//  The tests add profiles of their own to the shared profile model and read
//  what the shared hotkey controller holds for their GUIDs. To see what
//  -refresh does apart from the notifications, a test changes the model
//  inside -performBlockWithCoalescedNotifications:, which holds the model's
//  notifications back until the block ends, and calls -refresh (or posts a
//  notification) inside the block.
//
//  A profile whose hotkey has a key code is really registered as a
//  system-wide Carbon hotkey, F17 or F16 with Control, Option, Shift and
//  Command, for a few milliseconds. tearDown removes the test's profiles,
//  which unregisters their hotkeys, and releases the system registration of
//  any hotkey still left for a test profile. A crashed test host gives up its
//  registrations when it exits.
//
//  A hotkey with double-tap activation adds itself to the shared keyboard
//  event taps when it registers, and an event tap with an observer tries to
//  install itself and asks for the Accessibility permission when it cannot.
//  The event taps stay off while secure keyboard entry is on, so the one test
//  that registers a double-tap hotkey turns secure keyboard entry on for the
//  test process and tearDown turns it off after the hotkey is gone.
//

import Carbon.HIToolbox
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

final class iTermHotKeyProfileBindingControllerTests: XCTestCase {
    private var guids = [String]()
    private var secureInputEnabled = false

    private let modifierFlags: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    override func tearDown() {
        for guid in guids {
            // Removing the profile posts the model's reload notification, and
            // the shared instance then unregisters the profile's hotkey.
            ProfileModel.sharedInstance()?.removeProfile(withGuid: guid)
            // If a hotkey is still registered for the profile, the test has
            // already failed; release its system registration anyway. The
            // hotkey stays in the controller's list so that the binding
            // controller and the hotkey controller still agree about it.
            for leftOver in profileHotKeys(guid) {
                leftOver.unregister()
            }
        }
        guids = []
        if secureInputEnabled {
            DisableSecureEventInput()
            secureInputEnabled = false
        }
        super.tearDown()
    }

    // MARK: - Helpers

    // The shared instance, held as an optional so that a test reports a
    // missing instance instead of trapping.
    private var shared: iTermHotKeyProfileBindingController? {
        let instance: iTermHotKeyProfileBindingController? = iTermHotKeyProfileBindingController.sharedInstance()
        return instance
    }

    // The hotkeys the shared controller holds for the profile with this GUID.
    // They are found by the GUID each hotkey keeps from its creation, because
    // -[iTermHotKeyController profileHotKeyForGUID:] looks each hotkey's
    // profile up in the model and cannot find one whose profile was removed.
    private func profileHotKeys(_ guid: String) -> [iTermProfileHotKey] {
        let all: [iTermProfileHotKey]? = iTermHotKeyController.sharedInstance()?.profileHotKeys
        return (all ?? []).filter { $0.profileGuid == guid }
    }

    private func profileHotKey(_ guid: String) -> iTermProfileHotKey? {
        return profileHotKeys(guid).first
    }

    // A profile with a new GUID. `keyCode` 0 means the main hotkey is not
    // assigned (no key code, no modifiers and no characters).
    private func makeProfile(guid: String,
                             hasHotKey: Bool,
                             keyCode: Int,
                             activateWithModifier: Bool,
                             modifierActivation: iTermHotKeyModifierActivation) -> [AnyHashable: Any] {
        return [KEY_GUID: guid,
                KEY_NAME: "iTermHotKeyProfileBindingControllerTests \(guid)",
                KEY_HAS_HOTKEY: hasHotKey,
                KEY_HOTKEY_KEY_CODE: keyCode,
                KEY_HOTKEY_MODIFIER_FLAGS: NSNumber(value: keyCode == 0 ? 0 : modifierFlags.rawValue),
                KEY_HOTKEY_CHARACTERS: "",
                KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS: "",
                KEY_HOTKEY_ALTERNATE_SHORTCUTS: [Any](),
                KEY_HOTKEY_ACTIVATE_WITH_MODIFIER: activateWithModifier,
                KEY_HOTKEY_MODIFIER_ACTIVATION: NSNumber(value: modifierActivation.rawValue)]
    }

    private func freshGuid() -> String {
        let guid = UUID().uuidString
        guids.append(guid)
        return guid
    }

    // Runs `block` with the profile model's notifications held back until it
    // returns, so that nothing but the block itself refreshes the bindings.
    private func withoutNotifications(_ block: @escaping () -> Void) {
        ProfileModel.sharedInstance()?.performBlock(coalescedNotifications: block)
    }

    // Adds a profile with an F17 hotkey and returns its GUID and the hotkey
    // registered for it.
    private func addRegisteredProfile(modifierActivation: iTermHotKeyModifierActivation) throws -> (String, iTermProfileHotKey) {
        let guid = freshGuid()
        withoutNotifications {
            ProfileModel.sharedInstance()?.addBookmark(self.makeProfile(guid: guid,
                                                                       hasHotKey: true,
                                                                       keyCode: kVK_F17,
                                                                       activateWithModifier: false,
                                                                       modifierActivation: modifierActivation))
            self.shared?.refresh()
        }
        return (guid, try XCTUnwrap(profileHotKey(guid)))
    }

    // MARK: - The runtime interface

    func testSharedInstanceIsOneObjectOfTheRuntimeClass() throws {
        let first = try XCTUnwrap(shared)
        let second = try XCTUnwrap(shared)
        XCTAssertTrue(first === second)
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermHotKeyProfileBindingController"))
        XCTAssertTrue(type(of: first) === cls)
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
    }

    // MARK: - -refresh

    func testRefreshRegistersTheHotKeyOfANewProfile() {
        let guid = freshGuid()
        withoutNotifications {
            ProfileModel.sharedInstance()?.addBookmark(self.makeProfile(guid: guid,
                                                                       hasHotKey: true,
                                                                       keyCode: kVK_F17,
                                                                       activateWithModifier: false,
                                                                       modifierActivation: .option))
            XCTAssertNil(self.profileHotKey(guid))
            self.shared?.refresh()
            // Checked before the held-back notifications refresh again, which
            // would update the same hotkey object in place.
            guard let hotKey = self.profileHotKey(guid) else {
                XCTFail("No hotkey was registered for the new profile")
                return
            }
            XCTAssertEqual(hotKey.profileGuid, guid)
            XCTAssertEqual((hotKey.shortcuts ?? []).map(\.keyCode), [numericCast(kVK_F17) as UInt])
            XCTAssertEqual(hotKey.shortcuts?.first?.modifiers, self.modifierFlags)
            XCTAssertFalse(hotKey.hasModifierActivation)
            XCTAssertEqual(hotKey.modifierActivation, .option)
        }
    }

    // With no key combination assigned and no double tap, there is nothing to
    // register, although the profile says it has a hotkey.
    func testRefreshRegistersNothingForAProfileWithoutAShortcutOrDoubleTap() {
        let guid = freshGuid()
        withoutNotifications {
            ProfileModel.sharedInstance()?.addBookmark(self.makeProfile(guid: guid,
                                                                       hasHotKey: true,
                                                                       keyCode: 0,
                                                                       activateWithModifier: false,
                                                                       modifierActivation: .command))
            self.shared?.refresh()
            XCTAssertNil(self.profileHotKey(guid))
        }
    }

    // A double tap of a modifier is enough on its own.
    func testRefreshRegistersADoubleTapWithoutAShortcut() {
        XCTAssertEqual(EnableSecureEventInput(), noErr)
        secureInputEnabled = true
        let guid = freshGuid()
        withoutNotifications {
            ProfileModel.sharedInstance()?.addBookmark(self.makeProfile(guid: guid,
                                                                       hasHotKey: true,
                                                                       keyCode: 0,
                                                                       activateWithModifier: true,
                                                                       modifierActivation: .shift))
            self.shared?.refresh()
            // Checked before the held-back notifications refresh again, which
            // would update the same hotkey object in place.
            guard let hotKey = self.profileHotKey(guid) else {
                XCTFail("No hotkey was registered for the double tap")
                return
            }
            XCTAssertEqual(hotKey.shortcuts?.count, 0)
            XCTAssertTrue(hotKey.hasModifierActivation)
            XCTAssertEqual(hotKey.modifierActivation, .shift)
        }
    }

    func testRefreshUnregistersAProfileThatNoLongerHasAHotKey() throws {
        let (guid, _) = try addRegisteredProfile(modifierActivation: .control)
        withoutNotifications {
            ProfileModel.sharedInstance()?.setBookmark(self.makeProfile(guid: guid,
                                                                       hasHotKey: false,
                                                                       keyCode: kVK_F17,
                                                                       activateWithModifier: false,
                                                                       modifierActivation: .control),
                                                      withGuid: guid)
            XCTAssertNotNil(self.profileHotKey(guid))
            self.shared?.refresh()
            XCTAssertNil(self.profileHotKey(guid))
        }
    }

    func testRefreshUpdatesTheRegisteredHotKeyInPlace() throws {
        let (guid, hotKey) = try addRegisteredProfile(modifierActivation: .control)
        withoutNotifications {
            ProfileModel.sharedInstance()?.setBookmark(self.makeProfile(guid: guid,
                                                                       hasHotKey: true,
                                                                       keyCode: kVK_F16,
                                                                       activateWithModifier: false,
                                                                       modifierActivation: .command),
                                                      withGuid: guid)
            XCTAssertEqual((hotKey.shortcuts ?? []).map(\.keyCode), [numericCast(kVK_F17) as UInt])
            self.shared?.refresh()
            // Checked before the held-back notifications refresh again.
            XCTAssertTrue(self.profileHotKey(guid) === hotKey)
            XCTAssertEqual((hotKey.shortcuts ?? []).map(\.keyCode), [numericCast(kVK_F16) as UInt])
            XCTAssertFalse(hotKey.hasModifierActivation)
            XCTAssertEqual(hotKey.modifierActivation, .command)
        }
    }

    func testRefreshUnregistersAProfileThatWasRemoved() throws {
        let (guid, _) = try addRegisteredProfile(modifierActivation: .control)
        withoutNotifications {
            ProfileModel.sharedInstance()?.removeProfile(withGuid: guid)
            XCTAssertNotNil(self.profileHotKey(guid))
            self.shared?.refresh()
            XCTAssertNil(self.profileHotKey(guid))
        }
    }

    // MARK: - Notifications

    func testReloadAllProfilesNotificationRefreshes() throws {
        let guid = freshGuid()
        withoutNotifications {
            ProfileModel.sharedInstance()?.addBookmark(self.makeProfile(guid: guid,
                                                                       hasHotKey: true,
                                                                       keyCode: kVK_F17,
                                                                       activateWithModifier: false,
                                                                       modifierActivation: .control))
            XCTAssertNil(self.profileHotKey(guid))
            NotificationCenter.default.post(name: NSNotification.Name(kReloadAllProfiles), object: nil)
            XCTAssertNotNil(self.profileHotKey(guid))
        }
    }

    func testReloadAddressBookNotificationRefreshes() throws {
        let guid = freshGuid()
        withoutNotifications {
            ProfileModel.sharedInstance()?.addBookmark(self.makeProfile(guid: guid,
                                                                       hasHotKey: true,
                                                                       keyCode: kVK_F17,
                                                                       activateWithModifier: false,
                                                                       modifierActivation: .control))
            XCTAssertNil(self.profileHotKey(guid))
            NotificationCenter.default.post(name: .reloadAddressBook, object: nil)
            XCTAssertNotNil(self.profileHotKey(guid))
        }
    }
}
