//
//  ProfileListActions.swift
//  iTerm2
//
//  What the buttons and menu under a Settings profile list do: add, remove, duplicate, set as
//  default, bulk copy, and import and save JSON. Both Settings windows use it (the classic
//  window's Profiles pane, and the new window's profile list).
//

import AppKit
import UniformTypeIdentifiers

@MainActor
@objc(iTermProfileListActions)
final class ProfileListActions: NSObject {
    private let model: ProfileModel
    private weak var listView: ProfileListView?
    /// The window sheets and warnings attach to.
    private let window: () -> NSWindow?
    private var bulkCopyController: NSWindowController?

    @objc(initWithModel:listView:window:)
    init(model: ProfileModel, listView: ProfileListView, window: @escaping () -> NSWindow?) {
        self.model = model
        self.listView = listView
        self.window = window
        super.init()
    }

    private var selectedProfile: [AnyHashable: Any]? {
        listView?.selectedGuid.flatMap { model.bookmark(withGuid: $0) }
    }

    /// Whether there's a profile for the actions that need one.
    @objc var hasSelection: Bool { selectedProfile != nil }

    /// Whether the selected profiles can be removed (not all of them, and at least two exist).
    @objc var canRemove: Bool {
        guard let listView, selectedProfile != nil, model.numberOfBookmarks() > 1 else {
            return false
        }
        return listView.selectedGuids.count < model.numberOfBookmarks()
    }

    // MARK: - Add, remove, duplicate, default

    /// Adds a profile like the default one, named “New Profile”, and selects it. Returns its guid.
    @objc @discardableResult
    func addProfile() -> String {
        let newProfile = NSMutableDictionary()
        // Copy the default profile's settings in.
        if let prototype = model.defaultBookmark() {
            newProfile.setValuesForKeys(prototype as! [String: Any])
        } else {
            ITAddressBookMgr.setDefaultsInBookmark(newProfile)
        }
        newProfile[KEY_NAME] = String(localized: "ProfilePreferences.NewProfileName",
                                                 defaultValue: "New Profile",
                                                 comment: "Default name for a newly created profile")
        newProfile[KEY_SHORTCUT] = ""
        let guid = ProfileModel.freshGuid()!
        newProfile[KEY_GUID] = guid
        // A deprecated attribute with side effects.
        newProfile.removeObject(forKey: KEY_DEFAULT_BOOKMARK)
        newProfile[KEY_TAGS] = [String]()
        newProfile[KEY_BOUND_HOSTS] = [String]()
        if ProfileModel.sharedInstance().bookmark(newProfile as? [AnyHashable: Any], hasTag: "bonjour") {
            newProfile.removeObject(forKey: KEY_BONJOUR_GROUP)
            newProfile.removeObject(forKey: KEY_BONJOUR_SERVICE)
            newProfile.removeObject(forKey: KEY_BONJOUR_SERVICE_ADDRESS)
            newProfile[KEY_COMMAND_LINE] = ""
            newProfile[KEY_INITIAL_TEXT] = ""
            newProfile[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeLoginShellValue
            newProfile[KEY_WORKING_DIRECTORY] = ""
            newProfile[KEY_CUSTOM_DIRECTORY] = "No"
        }
        Self.addAndSave([newProfile as! [AnyHashable: Any]], to: model)
        listView?.reloadData()
        listView?.eraseQuery()
        listView?.selectRow(byGuid: guid)
        return guid
    }

    /// Adds profiles and saves them: nothing else may save the model before the app quits.
    private static func addAndSave(_ profiles: [[AnyHashable: Any]], to model: ProfileModel) {
        for profile in profiles {
            model.addBookmark(profile)
        }
        model.flush()
    }

    /// Removes the selected profile after asking, and selects the one before it.
    @objc func removeProfile() {
        DLog("removeProfile called")
        guard let profile = selectedProfile, ITAddressBookMgr.canRemoveProfile(profile, from: model) else {
            DLog("Beep: failed to remove profile")
            NSSound.beep()
            return
        }
        guard confirmDeletion(of: profile) else {
            return
        }
        DLog("Remove profile with guid \(profile[KEY_GUID] ?? "") named \(profile[KEY_NAME] ?? "")")
        let lastIndex = listView?.selectedRow ?? 0
        ITAddressBookMgr.removeProfile(profile, from: model)
        listView?.selectRowIndex(Int32(max(0, lastIndex - 1)))
    }

    private func confirmDeletion(of profile: [AnyHashable: Any]) -> Bool {
        let question = String(format: String(localized: "ProfilePreferences.DeleteProfileConfirmation",
                                                        defaultValue: "Delete profile %@?",
                                                        comment: "Confirmation prompt when deleting a profile. %@ is the profile name."),
                              (profile[KEY_NAME] as? String) ?? "")
        let selection = iTermWarning.show(withTitle: question,
                                          actions: [String(localized: "General.Delete",
                                                                      defaultValue: "Delete",
                                                                      comment: "Delete: used on buttons, menu items and other controls"),
                                                    iTermLocalizedCancel()],
                                          identifier: "DeleteProfile",
                                          silenceable: .kiTermWarningTypeTemporarilySilenceable,
                                          window: window())
        return selection == .kiTermWarningSelection0
    }

    /// Adds a copy of the selected profile, named “Copy of …”, and selects it.
    @objc func duplicateProfile() {
        guard let profile = selectedProfile else {
            DLog("Beep: no profile selected")
            NSSound.beep()
            return
        }
        let newProfile = NSMutableDictionary(dictionary: profile)
        newProfile[KEY_NAME] = String(format: String(localized: "ProfilePreferences.CopyOfProfileName",
                                                                defaultValue: "Copy of %@",
                                                                comment: "Default name for a duplicated profile. %@ is the original profile name."),
                                      (profile[KEY_NAME] as? String) ?? "")
        newProfile[KEY_GUID] = ProfileModel.freshGuid()
        newProfile[KEY_DEFAULT_BOOKMARK] = "No"
        newProfile[KEY_SHORTCUT] = ""
        newProfile[KEY_BOUND_HOSTS] = [String]()
        newProfile.removeObject(forKey: KEY_DYNAMIC_PROFILE)
        if iTermAdvancedSettingsModel.addDynamicTagToDynamicProfiles(), let tags = newProfile[KEY_TAGS] as? [String] {
            newProfile[KEY_TAGS] = tags.filter { $0 != kProfileDynamicTag }
        }
        // Don't make another hotkey window with the same hotkey.
        newProfile[KEY_HAS_HOTKEY] = false
        Self.addAndSave([newProfile as! [AnyHashable: Any]], to: model)
        listView?.reloadData()
        if let guid = newProfile[KEY_GUID] as? String {
            listView?.selectRow(byGuid: guid)
        }
    }

    /// Makes the selected profile the default.
    @objc func setAsDefault() {
        guard let guid = selectedProfile?[KEY_GUID] as? String else {
            DLog("Beep: no selected profile or guid")
            NSSound.beep()
            return
        }
        ProfileModel.sharedInstance().setDefaultByGuid(guid)
    }

    // MARK: - Bulk copy

    /// Shows the bulk copy sheet, copying from the selected profile. `make` makes its window
    /// controller, a BulkCopyProfilePreferencesWindowController (it needs the categories and keys
    /// of the profile panes), from the profile's guid.
    @objc(bulkCopyWithController:)
    func bulkCopy(make: (String) -> NSWindowController?) {
        guard let guid = selectedProfile?[KEY_GUID] as? String,
              let controller = make(guid),
              let sheet = controller.window,
              let window = window() else {
            return
        }
        bulkCopyController = controller
        let model = self.model
        window.beginSheet(sheet) { [weak self] _ in
            self?.bulkCopyController?.window?.close()
            self?.bulkCopyController = nil
            model.flush()
        }
    }

    // MARK: - JSON

    /// A profile as pretty-printed JSON.
    static func json(for profile: [AnyHashable: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: (profile as NSDictionary).it_jsonSafeValue() as Any,
                                              options: .prettyPrinted)
        return String(decoding: data, as: UTF8.self)
    }

    /// Profiles as a JSON document with a “Profiles” array, and how many couldn't be converted.
    static func json(forProfiles profiles: [[AnyHashable: Any]]) -> (json: String, errors: Int) {
        var errors = 0
        let converted = profiles.compactMap { profile -> String? in
            do {
                return try json(for: profile)
            } catch {
                errors += 1
                // NSLog, not DLog: the error shown for this tells the user to look in Console.
                NSLog("Couldn't convert profile %@ to JSON: %@",
                      (profile[KEY_NAME] as? String) ?? "", error.localizedDescription)
                return nil
            }
        }
        return ("{\n\"Profiles\": [\n" + converted.joined(separator: ",\n") + "\n]\n}\n", errors)
    }

    /// Asks for JSON files and adds the profiles in them.
    @objc func importJSONProfiles() {
        let openPanel = iTermOpenPanel()
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = false
        openPanel.allowsMultipleSelection = true
        openPanel.allowedContentTypes = [.json]
        openPanel.preferredSSHIdentity = SSHIdentity.localhost
        // Holds on to self until the panel closes, as the classic window did.
        openPanel.beginWithFallback(window: window()) { response, urls in
            guard response == .OK, let urls else {
                return
            }
            for url in urls {
                do {
                    try self.importJSONProfiles(from: url)
                } catch {
                    var actions = [iTermLocalizedOK()]
                    if url != urls.last {
                        actions.append(String(localized: "ProfilePreferences.Abort",
                                                         defaultValue: "Abort",
                                                         comment: "Button to abort importing profiles"))
                    }
                    let title = String(format: String(localized: "ProfilePreferences.ImportFailedFormat",
                                                                 defaultValue: "Import from %1$@ failed: %2$@",
                                                                 comment: "Alert when profile import fails. First %@ is the file path, second %@ is the error."),
                                       url.path, error.localizedDescription)
                    let selection = iTermWarning.show(withTitle: title,
                                                      actions: actions,
                                                      accessory: nil,
                                                      identifier: "NoSyncJSONImportFailed",
                                                      silenceable: .kiTermWarningTypeTemporarilySilenceable,
                                                      heading: String(localized: "ProfilePreferences.CouldNotImportProfile",
                                                                                 defaultValue: "Could not Import Profile",
                                                                                 comment: "Heading for the profile import failure alert"),
                                                      window: self.window())
                    if selection == .kiTermWarningSelection1 {
                        return
                    }
                }
            }
        }
    }

    private static func importError(_ message: String) -> NSError {
        NSError(domain: "com.iterm2.json-import-profile", code: 0,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// Adds the profile, or profiles (a “Profiles” array), in a JSON file to the shared model.
    /// A profile whose guid is taken gets a new one.
    func importJSONProfiles(from url: URL) throws {
        DLog("Import profile from \(url.path)")
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        guard let dictionary = object as? [AnyHashable: Any] else {
            throw Self.importError(String(localized: "ProfilePreferences.InvalidJSONNoTopLevelDict",
                                                     defaultValue: "Invalid JSON: does not have a top-level dictionary.",
                                                     comment: "Error message for malformed profile JSON"))
        }
        let profile = Self.removingNulls(dictionary)
        guard profile[KEY_NAME] != nil, profile[KEY_GUID] != nil else {
            if let profiles = dictionary["Profiles"] as? [Any] {
                try importJSONProfiles(profiles)
                return
            }
            throw Self.importError(String(localized: "ProfilePreferences.InvalidJSONMissingNameOrGuid",
                                                     defaultValue: "Invalid JSON: missing Name or Guid key in top-level dictionary.",
                                                     comment: "Error message for malformed profile JSON"))
        }
        guard Self.hasLegalTags(profile) else {
            throw Self.importError(String(localized: "ProfilePreferences.InvalidJSONTagsNotArrayOfStrings",
                                                     defaultValue: "Invalid JSON: “Tags” is not an array of strings.",
                                                     comment: "Error message for malformed profile JSON whose Tags value is not an array of strings"))
        }
        Self.addAndSave([Self.withFreeGuid(profile)], to: ProfileModel.sharedInstance())
    }

    /// All of them or none.
    private func importJSONProfiles(_ profiles: [Any]) throws {
        var dictionaries = [[AnyHashable: Any]]()
        for (index, object) in profiles.enumerated() {
            guard let parsed = object as? [AnyHashable: Any] else {
                throw Self.importError(String(localized: "ProfilePreferences.InvalidJSONNotArrayOfDicts",
                                                         defaultValue: "Invalid JSON: not an array of dictionaries.",
                                                         comment: "Error message for malformed profile JSON"))
            }
            let dictionary = Self.removingNulls(parsed)
            guard dictionary[KEY_NAME] != nil, dictionary[KEY_GUID] != nil else {
                throw Self.importError(String(format: String(localized: "ProfilePreferences.InvalidJSONMissingNameOrGuidInProfile",
                                                                        defaultValue: "Invalid JSON: missing Name or Guid key in profile number %@.",
                                                                        comment: "Error message for malformed profile JSON. %@ is the profile number."),
                                              NSNumber(value: index + 1)))
            }
            guard Self.hasLegalTags(dictionary) else {
                throw Self.importError(String(format: String(localized: "ProfilePreferences.InvalidJSONTagsNotArrayOfStringsInProfile",
                                                                        defaultValue: "Invalid JSON: “Tags” is not an array of strings in profile number %@.",
                                                                        comment: "Error message for malformed profile JSON whose Tags value is not an array of strings. %@ is the profile number."),
                                              NSNumber(value: index + 1)))
            }
            dictionaries.append(Self.withFreeGuid(dictionary))
        }
        Self.addAndSave(dictionaries, to: ProfileModel.sharedInstance())
    }

    /// Returns the profile with every JSON null removed, at any depth, the same way Dynamic
    /// Profiles are cleaned when they are loaded. A null means the value is absent, and user
    /// defaults refuse to store NSNull, so saving a profile that kept one would raise an exception.
    private static func removingNulls(_ profile: [AnyHashable: Any]) -> [AnyHashable: Any] {
        guard let result = iTermDynamicProfileByRemovingNulls(profile) as? [AnyHashable: Any] else {
            it_fatalError("Removing nulls from a dictionary did not give a dictionary")
        }
        return result
    }

    /// Whether the profile has no Tags or has Tags that are an array of strings. ProfileModel
    /// copies Tags as an array when a profile is added, which raises for any other type, and code
    /// that reads tags expects each one to be a string.
    private static func hasLegalTags(_ profile: [AnyHashable: Any]) -> Bool {
        guard let tags = profile[KEY_TAGS] else {
            return true
        }
        return iTermProfilePreferences.valueIsLegal(tags, forKey: KEY_TAGS)
    }

    private static func withFreeGuid(_ profile: [AnyHashable: Any]) -> [AnyHashable: Any] {
        guard let guid = profile[KEY_GUID] as? String, ProfileModel.sharedInstance().bookmark(withGuid: guid) != nil else {
            return profile
        }
        var copy = profile
        copy[KEY_GUID] = UUID().uuidString
        return copy
    }

    /// Asks where to save the selected profile as JSON, and saves it.
    @objc func saveProfileAsJSON() {
        guard let profile = selectedProfile else {
            DLog("Beep: no profile selected")
            NSSound.beep()
            return
        }
        // Converted before asking where to save, so a failure isn't reported after choosing a
        // file, and the save panel's callback holds only the text.
        let json: String
        do {
            json = try Self.json(for: profile)
        } catch {
            Self.showError(String(format: String(localized: "ProfilePreferences.CouldntConvertProfileFormat",
                                                            defaultValue: "Couldn't convert profile to JSON: %@",
                                                            comment: "Error message when converting a profile to JSON fails. %@ is the error."),
                                  error.localizedDescription))
            return
        }
        let filename = ((profile[KEY_NAME] as? NSString)?.appendingPathExtension("json")) ?? "UnknownProfile.json"
        showSavePanel(defaultFilename: filename, json: json)
    }

    /// Asks where to save every profile in the list as JSON, and saves them.
    @objc func saveAllProfilesAsJSON() {
        let profiles = (listView?.dataSource()?.profiles() as? [[AnyHashable: Any]]) ?? []
        // Converted first, as in saveProfileAsJSON.
        let (json, errors) = Self.json(forProfiles: profiles)
        if errors > 0 {
            Self.showError(String(localized: "ProfilePreferences.CouldntConvertProfiles",
                                             defaultValue: "Couldn't convert one or more profiles to JSON. Check Console.app for errors.",
                                             comment: "Error message when converting profiles to JSON fails"))
            return
        }
        showSavePanel(defaultFilename: "Profiles.json", json: json)
    }

    /// Asks where to save profiles' JSON, and saves it there.
    private func showSavePanel(defaultFilename: String, json: String) {
        iTermSavePanel.asyncShow(options: .savePanelOptionDefaultToLocalhost,
                                 identifier: "SaveProfile",
                                 initialDirectory: NSHomeDirectory(),
                                 defaultFilename: defaultFilename,
                                 allowedFileTypes: ["json"],
                                 window: window()) { panel, _ in
            // The save panel calls back on the main thread.
            MainActor.assumeIsolated {
                guard let item = panel?.item else {
                    return
                }
                Self.save(json, to: item)
            }
        }
    }

    private static func showError(_ title: String) {
        iTermWarning.show(withTitle: title,
                          actions: [iTermLocalizedOK()],
                          accessory: nil,
                          identifier: nil,
                          silenceable: .kiTermWarningTypePersistent,
                          heading: String(localized: "General.Error", defaultValue: "Error", comment: "Generic error heading"),
                          window: nil)
    }

    /// Saves, then reveals a local file in Finder or says what went wrong.
    private static func save(_ string: String, to item: iTermSavePanelItem) {
        Task { @MainActor in
            do {
                try await (string as NSString).writeTo(saveItem: item)
                if item.host.isLocalhost {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.filename)])
                }
            } catch {
                showError(String(format: String(localized: "ProfilePreferences.CouldntSaveFormat",
                                                           defaultValue: "Couldn't save to “%1$@” on %2$@: %3$@",
                                                           comment: "Error message when saving fails. First %@ is filename, second %@ is host, third %@ is the error."),
                                 item.filename, item.host.displayName, error.localizedDescription))
            }
        }
    }
}
