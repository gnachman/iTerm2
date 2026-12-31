//
//  PTYSession+OptionArrow.swift
//  iTerm2
//

import AppKit

// ⌥← and ⌥→ send the standard xterm reports (CSI 1;3D and CSI 1;3C, or CSI 1;9D and CSI 1;9C
// when the profile doesn't treat ⌥ as Alt for special keys). Many shells don't bind them out of
// the box: zsh, tcsh, and the bash that ships with macOS ring the bell, swallow the escape and the
// two bytes after it, and insert the rest (";3D"). When that happens, offer to load the Natural
// Text Editing preset, which makes them send the readline shortcuts ESC b and ESC f instead.
extension PTYSession {
    private static let optionArrowAnnouncementIdentifier = "OfferNaturalTextEditingForOptionArrows"  // Localization unneeded

    // How long after the keypress the bell and the leftover text may arrive. Generous enough for
    // a remote host; the leftover text is distinctive enough that a long window is harmless.
    private static let optionArrowEchoTimeout: TimeInterval = 0.5

    // The preset's name in PresetKeyMappings.plist.
    private static let naturalTextEditingPresetName = "Natural Text Editing"  // Localization unneeded

    /// Call before writing the bytes a keypress was mapped to. If they are an ⌥← or ⌥→ report,
    /// watches for the bell followed by the leftover text a program that doesn't recognize the
    /// report produces.
    @objc(watchForUnhandledOptionArrowInData:)
    func watchForUnhandledOptionArrow(in data: Data) {
        guard let leftover = Self.leftoverTextForUnrecognizedOptionArrow(data) else {
            return
        }
        guard shouldOfferNaturalTextEditingForOptionArrows else {
            return
        }
        DLog("Watch for bell then \(leftover.debugDescription)")
        if let previous = swiftState.optionArrowBellExpectation {
            // Also cancels its successor.
            expect.cancelExpectation(previous)
        }
        let deadline = Date(timeIntervalSinceNow: Self.optionArrowEchoTimeout)
        // A bell is matched by itself, as a line consisting of only BEL.
        let bell = expect.expectRegularExpression("^\\x07$",
                                                  after: nil,
                                                  deadline: deadline,
                                                  willExpect: nil,
                                                  completion: nil)
        expect.expectRegularExpression(NSRegularExpression.escapedPattern(for: leftover),
                                       after: bell,
                                       deadline: deadline,
                                       willExpect: nil) { [weak self] _ in
            DispatchQueue.main.async {
                self?.offerNaturalTextEditingForOptionArrows()
            }
        }
        swiftState.optionArrowBellExpectation = bell
        // Sync so the expectations are in place before the keypress is written.
        sync()
    }

    /// The text a program that doesn't recognize `data` inserts, or nil if `data` isn't an ⌥← or
    /// ⌥→ report.
    private static func leftoverTextForUnrecognizedOptionArrow(_ data: Data) -> String? {
        let reports = ["\u{1b}[1;3D", "\u{1b}[1;3C", "\u{1b}[1;9D", "\u{1b}[1;9C"]  // Localization unneeded
        guard let string = String(data: data, encoding: .isoLatin1),
              reports.contains(string) else {
            return nil
        }
        // Drop ESC [ 1, which the program swallows.
        return String(string.dropFirst(3))
    }

    private var shouldOfferNaturalTextEditingForOptionArrows: Bool {
        return (!iTermAdvancedSettingsModel.noSyncNeverOfferNaturalTextEditingForOptionArrows() &&
                !swiftState.declinedNaturalTextEditingOffer &&
                !hasAnnouncement(withIdentifier: Self.optionArrowAnnouncementIdentifier))
    }

    private func offerNaturalTextEditingForOptionArrows() {
        DLog("Detected unrecognized option-arrow")
        swiftState.optionArrowBellExpectation = nil
        guard shouldOfferNaturalTextEditingForOptionArrows else {
            return
        }
        let title = String(localized: "PTYSession.OptionArrowNotRecognized",
                           defaultValue: "This program didn’t recognize ⌥← or ⌥→. Load the Natural Text Editing key mappings into this profile so they move by word, like in other Mac apps?",
                           comment: "Announcement shown after the user pressed Option-Left Arrow or Option-Right Arrow and the program in the terminal rang the bell and printed garbage instead of moving the cursor by word. Natural Text Editing is the name of a key mapping preset in Settings.")
        let load = String(localized: "PTYSession.LoadNaturalTextEditingPreset",
                          defaultValue: "Load Preset",
                          comment: "Button that loads the Natural Text Editing key mapping preset into the session’s profile")
        let keep = String(localized: "PTYSession.KeepStandardOptionArrowKeys",
                          defaultValue: "Keep Standard Keys",
                          comment: "Button that keeps sending the standard sequences for Option-Left Arrow and Option-Right Arrow and stops offering to change them in this session")
        let announcement = iTermAnnouncementViewController.announcement(
            withTitle: title,
            style: .kiTermAnnouncementViewStyleQuestion,
            withActions: [load, keep, AnnouncementSuppression.neverLabel]) { [weak self] selection in
                guard let self else {
                    return
                }
                switch selection {
                case 0:
                    loadNaturalTextEditingPreset()
                case 1:
                    swiftState.declinedNaturalTextEditingOffer = true
                case 2:
                    iTermAdvancedSettingsModel.setNoSyncNeverOfferNaturalTextEditingForOptionArrows(true)
                default:
                    // Closed or dismissed programmatically.
                    break
                }
            }
        guard let announcement else {
            return
        }
        queueAnnouncement(announcement, identifier: Self.optionArrowAnnouncementIdentifier)
    }

    private func loadNaturalTextEditingPreset() {
        let presetName = Self.naturalTextEditingPresetName
        // Merge rather than replace, so the profile's other key mappings survive.
        if let guid = originalProfile?[KEY_GUID] as? String {
            let model = ProfileModel.sharedInstance()!
            if let shared = model.bookmark(withGuid: guid) {
                DLog("Load \(presetName) into \(guid)")
                let updated = iTermPresetKeyMappings.profile(byLoadingPresetNamed: presetName,
                                                             intoProfile: shared,
                                                             byReplacingAll: false)
                model.setBookmark(updated, withGuid: guid)
                model.flush()
            }
        }
        if isDivorced, let profile {
            // A divorced session whose key mappings were edited doesn't take them from the
            // shared profile, so give it its own copy.
            let updated = iTermPresetKeyMappings.profile(byLoadingPresetNamed: presetName,
                                                         intoProfile: profile,
                                                         byReplacingAll: false)
            if let map = updated[KEY_KEYBOARD_MAP] {
                setSessionSpecificProfileValues([KEY_KEYBOARD_MAP: map])
            }
        }
        NotificationCenter.default.post(name: NSNotification.Name(kReloadAllProfiles), object: nil)
        NotificationCenter.default.post(name: .keyBindingsChanged, object: nil)
    }
}
