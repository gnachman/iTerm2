//
//  TextReplacementOfferTests.swift
//  ModernTests
//
//  The offer to apply macOS Text Replacements appears while the user is typing:
//  right after a Space, Return or Tab that ends a replacement shortcut. It must not
//  take the keys typed after it. Issue 13332: the next letter typed was consumed
//  to dismiss the offer, and an Option-letter button shortcut could also catch a
//  typed character (such as ~, Option-N on a German keyboard) and answer it.
//
//  These tests show the offer through a recording delegate, then feed keys to a
//  real announcement built the way PTYSession builds one from the same arguments.
//

import XCTest
@testable import iTerm2SharedARC

private final class RecordingNaggingDelegate: NSObject, iTermNaggingControllerDelegate {
    struct Shown {
        var important: Bool
        var options: [String]
        var completion: (Int32) -> Void
    }
    var shown = [String: Shown]()
    var removedIdentifiers = [String]()

    func naggingControllerCanShowMessage(withIdentifier identifier: String) -> Bool { true }

    func naggingControllerShowMessage(_ message: String,
                                      isQuestion: Bool,
                                      important: Bool,
                                      identifier: String,
                                      options: [String],
                                      completion: @escaping (Int32) -> Void) {
        shown[identifier] = Shown(important: important, options: options, completion: completion)
    }

    func naggingControllerShowMarkdownMessage(_ message: String,
                                              isQuestion: Bool,
                                              important: Bool,
                                              identifier: String,
                                              options: [String],
                                              completion: @escaping (Int32) -> Void) {
        shown[identifier] = Shown(important: important, options: options, completion: completion)
    }

    func naggingControllerRepairSavedArrangement(_ savedArrangementName: String,
                                                 missingProfileNamed profileName: String,
                                                 guid: String) {}
    func naggingControllerRemoveMessage(withIdentifier identifier: String) {
        removedIdentifiers.append(identifier)
        // Like PTYSession, removing the announcement reports it as dismissed.
        shown.removeValue(forKey: identifier)?.completion(-2)
    }
    func naggingControllerRestart() {}
    func naggingControllerAbortDownload() {}
    func naggingControllerAbortUpload() {}
    func naggingControllerSetBackgroundImageToFile(withName filename: String?) {}
    func naggingControllerDisableMouseReportingPermanently(_ permanently: Bool) {}
    func naggingControllerDisableBracketedPasteMode() {}
    func naggingControllerResetKeyReportingMode() {}
    func naggingControllerRestoreIconName(to iconName: String, windowName: String) {}
    func naggingControllerCloseSession() {}
    func naggingControllerRepairInitialWorkingDirectoryOfSession(withGUID guid: String,
                                                                 inArrangementWithName arrangementName: String) {}
    func naggingControllerDisableTriggersInInteractiveApps() {}
    func naggingControllerAssignProfile(toSession arrangementName: String, guid: String) {}
    func naggingControllerPrettyPrintJSON() {}
    func naggingControllerWindow() -> NSWindow? { nil }
    func naggingControllerSetProfileProperties(_ dict: [AnyHashable: Any]) {}
    func naggingControllerAnnouncementWouldObscureCursor(forText text: String) -> Bool { false }
}

final class TextReplacementOfferTests: XCTestCase {
    private static let identifier = "TextReplacements"
    private static let userDefaultsKey = "NoSyncTextReplacements"

    private var savedChoice: Any?
    private var controller: iTermNaggingController!
    private var delegate: RecordingNaggingDelegate!

    override func setUp() {
        super.setUp()
        savedChoice = iTermUserDefaults.userDefaults().object(forKey: Self.userDefaultsKey)
        iTermUserDefaults.userDefaults().removeObject(forKey: Self.userDefaultsKey)
        controller = iTermNaggingController()
        delegate = RecordingNaggingDelegate()
        controller.delegate = delegate
    }

    override func tearDown() {
        if let savedChoice {
            iTermUserDefaults.userDefaults().set(savedChoice, forKey: Self.userDefaultsKey)
        } else {
            iTermUserDefaults.userDefaults().removeObject(forKey: Self.userDefaultsKey)
        }
        controller = nil
        delegate = nil
        super.tearDown()
    }

    // Shows the offer with no saved choice and returns how it was shown.
    private func showOffer() -> RecordingNaggingDelegate.Shown {
        var performed = false
        controller.offerTextReplacement { performed = true }
        XCTAssertFalse(performed, "With no saved choice, nothing should be replaced yet")
        guard let shown = delegate.shown[Self.identifier] else {
            XCTFail("The offer should be shown")
            return RecordingNaggingDelegate.Shown(important: false, options: [], completion: { _ in })
        }
        XCTAssertTrue(shown.important, "A key press must not dismiss the offer")
        return shown
    }

    // Builds the announcement as PTYSession's naggingControllerShowMessage does.
    private func announcement(for shown: RecordingNaggingDelegate.Shown) -> iTermAnnouncementViewController {
        let announcement = iTermAnnouncementViewController.announcement(withTitle: "Offer",
                                                                         style: .kiTermAnnouncementViewStyleQuestion,
                                                                         withActions: shown.options,
                                                                         completion: { _ in })!
        if !shown.important {
            announcement.dismissOnKeyDown = true
        }
        return announcement
    }

    private func keyDown(_ characters: String,
                         modifiers: NSEvent.ModifierFlags = [],
                         keyCode: UInt16) -> NSEvent {
        return NSEvent.keyEvent(with: .keyDown,
                                location: .zero,
                                modifierFlags: modifiers,
                                timestamp: 0,
                                windowNumber: 0,
                                context: nil,
                                characters: characters,
                                charactersIgnoringModifiers: characters,
                                isARepeat: false,
                                keyCode: keyCode)!
    }

    func testLetterTypedAfterOfferReachesTheSession() {
        let announcement = announcement(for: showOffer())
        XCTAssertFalse(announcement.handleKeyDown(keyDown("a", keyCode: 0)),
                       "The letter typed after the offer appears must not be consumed")
    }

    func testOptionLettersTypedWhileOfferIsUpReachTheSession() {
        let announcement = announcement(for: showOffer())
        // Every letter, so this doesn't depend on which shortcut letters a
        // localization picks.
        for scalar in UnicodeScalar("a").value...UnicodeScalar("z").value {
            let letter = String(UnicodeScalar(scalar)!)
            XCTAssertFalse(announcement.handleKeyDown(keyDown(letter, modifiers: .option, keyCode: 0)),
                           "Option-\(letter) must not be taken by the offer")
        }
    }

    func testNextWordBreakWithdrawsTheOffer() {
        _ = showOffer()
        controller.cancelTextReplacementOffer()
        XCTAssertEqual(delegate.removedIdentifiers, [Self.identifier])

        // The offer can be shown again for the next shortcut.
        delegate.shown.removeAll()
        _ = showOffer()
    }
}
