//
//  ImportExport.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/4/23.
//

import Foundation
import UniformTypeIdentifiers

@objc(iTerm2ImportExport)
class ImportExport: NSObject {
    fileprivate enum ExportOutcome {
        case success
        case cancelled
        case failure(String)
    }

    fileprivate struct ExportDestination {
        var url: URL
        var includePasswords: Bool
    }

    // Returns nil if the user cancelled. Passwords are offered only when `offerPasswords` is set
    // and some password manager scope uses the Keychain.
    fileprivate static func chooseExportDestination(offerPasswords: Bool) -> ExportDestination? {
        DLog("Begin")
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = ["itermexport"].compactMap { UTType(filenameExtension: $0) }
        savePanel.nameFieldStringValue = String(localized: "ImportExport.DefaultExportFileName", defaultValue: "iTerm2 State.itermexport", comment: "Default file name suggested when exporting settings and data")
        savePanel.title = String(localized: "ImportExport.ExportPanelTitle", defaultValue: "Export iTerm2 Settings and Data", comment: "Title of the save panel for exporting settings and data")
        let passwordsCheckbox = offerPasswords ? PasswordArchiveController.makeIncludePasswordsCheckbox() : nil
        if let passwordsCheckbox {
            passwordsCheckbox.sizeToFit()
            let margin = CGFloat(8)
            let accessory = NSView(frame: NSRect(x: 0,
                                                 y: 0,
                                                 width: passwordsCheckbox.frame.width + margin * 2,
                                                 height: passwordsCheckbox.frame.height + margin * 2))
            passwordsCheckbox.frame.origin = NSPoint(x: margin, y: margin)
            accessory.addSubview(passwordsCheckbox)
            savePanel.accessoryView = accessory
        }

        let response = savePanel.runModal()
        guard response == NSApplication.ModalResponse.OK else {
            return nil
        }
        guard let url = savePanel.url else {
            return nil
        }
        return ExportDestination(url: url, includePasswords: passwordsCheckbox?.state == .on)
    }

    fileprivate static func performExport(to url: URL, passwords: PasswordsToExport?) -> ExportOutcome {
        // Not private: the path is where the user chose to save the export.
        RLog("Export to \(url.path) passwords=\(passwords != nil)")
        do {
            let exporter = Exporter(passwords: passwords)
            try exporter.export(to: url)
            if iTermAdvancedSettingsModel.revealExportedSettingsAndData() {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            return .success
        } catch {
            RLog("Failed: \(error)")
            switch error {
            case ImportExportError.failedToCreateTempDir(let reason):
                return .failure(String(localized: "ImportExport.FailedToCreateTempDir", defaultValue: "Failed to create temporary directory: \(reason)", comment: "Export error; the placeholder is the failure reason"))
            case ImportExportError.failedToCreateIntermediateFolder(let reason):
                return .failure(String(localized: "ImportExport.FailedToCreateFolder", defaultValue: "Failed to create folder: \(reason)", comment: "Export error; the placeholder is the failure reason"))
            case ImportExportError.failedToCopyFile(let reason):
                return .failure(String(localized: "ImportExport.FailedToCopyFile", defaultValue: "Failed to copy file: \(reason)", comment: "Export error; the placeholder is the failure reason"))
            case ImportExportError.failedToSaveFile(let reason):
                return .failure(String(localized: "ImportExport.FailedToSaveFile", defaultValue: "Failed to save file: \(reason)", comment: "Export error; the placeholder is the failure reason"))
            case ImportExportError.bug(let reason):
                return .failure(String(localized: "ImportExport.BugEncountered", defaultValue: "A bug was encountered: \(reason). Please report this at https://iterm2.com/bugs", comment: "Export error shown when an internal bug occurs; the placeholder is the failure reason"))
            case ImportExportError.failedToCreateArchive(let reason):
                return .failure(String(localized: "ImportExport.FailedToCreateArchive", defaultValue: "Failed to create archive: \(reason)", comment: "Export error; the placeholder is the failure reason"))
            case ImportExportError.failedToLoadFile(let reason):
                return .failure(String(localized: "ImportExport.FailedToLoadFile", defaultValue: "Failed to load file: \(reason)", comment: "Export error; the placeholder is the failure reason"))
            case ImportExportError.corruptDataFound(let reason):
                return .failure(String(localized: "ImportExport.MalformedDataFound", defaultValue: "Malformed data found: \(reason)", comment: "Export error; the placeholder is the failure reason"))
            case ImportExportError.scriptExportFailed(let reason):
                return .failure(String(localized: "ImportExport.ScriptExportFailed", defaultValue: "Script could not be exported: \(reason)", comment: "Export error; the placeholder is the failure reason"))
            case ImportExportError.failedToInstallPythonRuntime:
                return .failure(String(localized: "ImportExport.FailedToInstallPythonRuntime", defaultValue: "Failed to install Python runtime", comment: "Export error shown when the Python runtime cannot be installed"))
            default:
                return .failure(String(localized: "ImportExport.UnexpectedError", defaultValue: "Unexpected error: \(error.localizedDescription)", comment: "Generic export error; the placeholder is the system error description"))
            }
        }
    }

    // The completion receives an error message, or nil on success or cancellation.
    @objc
    static func exportAll(window: NSWindow?, completion: @escaping (String?) -> ()) {
        guard let destination = chooseExportDestination(offerPasswords: true) else {
            completion(nil)
            return
        }
        let finish = { (passwords: PasswordsToExport?) in
            switch performExport(to: destination.url, passwords: passwords) {
            case .success, .cancelled:
                completion(nil)
            case .failure(let message):
                completion(message)
            }
        }
        guard destination.includePasswords else {
            finish(nil)
            return
        }
        PasswordArchiveController.preparePasswordsForSettingsExport(window: window) { prepared in
            guard let prepared else {
                // Cancelled, or the failure was already reported. Export nothing rather than
                // quietly leaving out the passwords the user asked for.
                completion(nil)
                return
            }
            finish(PasswordsToExport(entries: prepared.entries, passphrase: prepared.passphrase))
        }
    }

    @objc
    static func importAll() -> String? {
        let openPanel = NSOpenPanel()
        openPanel.allowedContentTypes = ["itermexport"].compactMap { UTType(filenameExtension: $0) }
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = false
        openPanel.allowsMultipleSelection = false

        guard openPanel.runModal() == .OK, let url = openPanel.url else {
            return nil
        }

        do {
            let selection = iTermWarning.show(
                withTitle: String(localized: "ImportExport.ImportConfirmBody", defaultValue: "Any needed Python runtimes will be installed and secure settings will be updated, which may require you to enter your password. Then iTerm2 will restart and finish importing. This can take several minutes.", comment: "Body warning shown before importing settings and data"),
                actions: [iTermLocalizedOK(), iTermLocalizedCancel()],
                accessory: nil,
                identifier: nil,
                silenceable: .kiTermWarningTypePersistent,
                heading: String(localized: "ImportExport.ImportingHeading", defaultValue: "Importing Settings and Data", comment: "Heading of the dialog that imports settings and data"),
                window: nil)
            if selection == .kiTermWarningSelection1 {
                return nil
            }
            try Importer().importEntities(from: url)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @objc
    static func finishImporting() {
        let path = iTermUserDefaults.importPath!
        let url = URL(fileURLWithPath: path)
        _ = try? Importer().importExtractedEntities(from: url, phase: .final)
        precondition(url.lastPathComponent.hasPrefix(".") && url.lastPathComponent.utf16.count > 12)
        try? FileManager.default.removeItem(at: url)
        NSApp.relaunch()
    }

    // Returns nil on success or cancellation. Returns an error message string if
    // the optional export step failed and the caller should surface it to the
    // user. On a successful erase, this method does not return: it calls
    // _exit(0) so no normal teardown code path can re-save state.
    @objc
    static func eraseAll(window: NSWindow?) -> String? {
        let exportSelection = iTermWarning.show(
            withTitle: String(localized: "ImportExport.EraseExportFirstBody", defaultValue: "Would you like to export your settings and data first? You will be able to re-import the exported file later if you change your mind.", comment: "Body asking whether to export before erasing everything"),
            actions: [iTermWarningAction.localOnlyAction(withLabel: String(localized: "ImportExport.ExportFirstAction", defaultValue: "Export First", comment: "Button to export settings before erasing")), String(localized: "ImportExport.SkipExportAction", defaultValue: "Skip Export", comment: "Button to skip exporting before erasing"), iTermLocalizedCancel()],
            accessory: nil,
            identifier: nil,
            silenceable: .kiTermWarningTypePersistent,
            heading: String(localized: "ImportExport.EraseAllHeading", defaultValue: "Erase All Settings and Data", comment: "Heading of the dialog that erases all settings and data"),
            window: window)

        switch exportSelection {
        case .kiTermWarningSelection0:
            // Passwords aren't offered because erasing leaves the keychain alone.
            guard let destination = chooseExportDestination(offerPasswords: false) else {
                // Cancelling the save panel during "Export First" cancels
                // the whole erase flow rather than silently proceeding to
                // the destructive confirmation with no backup made.
                return nil
            }
            switch performExport(to: destination.url, passwords: nil) {
            case .success:
                break
            case .cancelled:
                return nil
            case .failure(let message):
                // Show the export failure under its own heading rather
                // than letting the caller surface it under "Problem
                // Erasing Settings and Data" — the failure was during
                // export, not erase, and the erase has not happened.
                _ = iTermWarning.show(
                    withTitle: message,
                    actions: [iTermLocalizedOK()],
                    accessory: nil,
                    identifier: nil,
                    silenceable: .kiTermWarningTypePersistent,
                    heading: String(localized: "ImportExport.ProblemExportingHeading", defaultValue: "Problem Exporting Settings and Data", comment: "Heading shown when exporting settings and data fails"),
                    window: window)
                return nil
            }
        case .kiTermWarningSelection1:
            break  // Skip Export
        default:
            return nil
        }

        let dryRun = iTermAdvancedSettingsModel.dryRunEraseAllSettingsAndData()
        let confirmTitle: String
        let confirmHeading: String
        let actionLabel: String
        if dryRun {
            confirmTitle = String(localized: "ImportExport.DryRunConfirmTitle", defaultValue: """
            Dry-run mode is enabled. iTerm2 will log to Console.app what it would erase and stay running. Nothing will actually be deleted.
            """, comment: "Confirmation body shown before a dry-run erase")
            confirmHeading = String(localized: "ImportExport.DryRunConfirmHeading", defaultValue: "Dry-Run Erase?", comment: "Confirmation heading shown before a dry-run erase")
            actionLabel = String(localized: "ImportExport.DryRunActionLabel", defaultValue: "Run Dry Run", comment: "Button label to start a dry-run erase")
        } else {
            confirmTitle = String(localized: "ImportExport.EraseConfirmTitle", defaultValue: """
            The following will be erased and iTerm2 will quit immediately:

            \u{2022} Preferences (profiles, key bindings, arrangements, advanced settings)
            \u{2022} Saved windows and sessions
            \u{2022} Python API scripts and runtimes
            \u{2022} Secure settings
            \u{2022} The contents of ~/.iterm2 and ~/Library/Application Support/iTerm2

            Items stored in the macOS Keychain (such as the AI API key and Password Manager entries) are not erased and must be removed manually from Keychain Access if you want them gone too. On systems with networked home directories, secure settings stored under /usr/local are written by an administrator and may also need to be removed manually.

            This cannot be undone.
            """, comment: "Confirmation body listing everything that will be erased")
            confirmHeading = String(localized: "ImportExport.EraseConfirmHeading", defaultValue: "Erase Everything?", comment: "Confirmation heading shown before erasing everything")
            actionLabel = String(localized: "ImportExport.EraseActionLabel", defaultValue: "Erase Everything and Quit", comment: "Button label to erase everything and quit")
        }

        let warning = iTermWarning()
        warning.title = confirmTitle
        warning.heading = confirmHeading
        let eraseAction = iTermWarningAction(label: actionLabel, block: nil)
        eraseAction.destructive = !dryRun
        warning.warningActions = [iTermWarningAction(label: iTermLocalizedCancel()), eraseAction]
        warning.warningType = .kiTermWarningTypePersistent
        warning.window = window
        let confirm = warning.runModal()
        if confirm != .kiTermWarningSelection1 {
            return nil
        }

        Eraser(dryRun: dryRun).eraseEverything()
        if !dryRun {
            _exit(0)
        }
        _ = iTermWarning.show(
            withTitle: String(localized: "ImportExport.DryRunCompleteBody", defaultValue: "iTerm2 logged what it would have erased to Console.app. Nothing was actually deleted because the “Dry-run Erase All Settings and Data” advanced setting is enabled.", comment: "Body of the alert shown after a dry-run erase completes"),
            actions: [iTermLocalizedOK()],
            accessory: nil,
            identifier: nil,
            silenceable: .kiTermWarningTypePersistent,
            heading: String(localized: "ImportExport.DryRunCompleteHeading", defaultValue: "Dry Run Complete", comment: "Heading of the alert shown after a dry-run erase completes"),
            window: window)
        return nil
    }
}

// Wraps every state-mutating action the eraser performs so a single dry-run
// flag can divert it into NSLog instead of actually deleting things. Use this
// for every file/system mutation; do not call FileManager.removeItem or
// removePersistentDomain directly from an eraser.
private struct EraseAction {
    let dryRun: Bool

    func remove(atPath path: String) {
        if dryRun {
            NSLog("[Erase dry-run] would remove %@", path)
            return
        }
        try? FileManager.default.removeItem(atPath: path)
    }

    func removeUserDefaults(suiteName: String) {
        if dryRun {
            NSLog("[Erase dry-run] would removePersistentDomain forName: %@", suiteName)
            return
        }
        // The forName: variant of removePersistentDomain is routed through
        // cfprefsd by domain name, so the receiver instance is functionally
        // irrelevant here. Use iTermUserDefaults.userDefaults() anyway to
        // match the project convention from CLAUDE.md.
        let defaults = iTermUserDefaults.userDefaults()
        defaults.removePersistentDomain(forName: suiteName)
        defaults.synchronize()
    }
}

private struct Eraser {
    private let config = ImportExportConfig()
    private let action: EraseAction
    // Resolved before any erase happens because scriptsPath() depends on
    // iTermPreferences.boolForKey(kPreferenceKeyUseCustomScriptsFolder)
    // and the user-defaults entity wipes that key. If we resolved
    // lazily, a user with a custom scripts folder would silently keep
    // their scripts on disk after clicking "Erase Everything and Quit".
    private let scriptsPath: String?

    init(dryRun: Bool) {
        self.action = EraseAction(dryRun: dryRun)
        self.scriptsPath = (FileManager.default.scriptsPath() as String?).flatMap {
            $0.isEmpty ? nil : $0
        }
    }

    func eraseEverything() {
        // Iterate the same entity list used by export/import so any new
        // entity automatically participates in erase too. FolderImporter
        // Exporter.erase resolves .applicationSupport via the canonical
        // app-support path (not via the lazily-created ~/.iterm2/AppSupport
        // symlink), so folder iteration order does not matter for
        // correctness. The scripts entity is order-sensitive because it
        // depends on a user-default that the user-defaults entity wipes;
        // that lookup is captured eagerly in init so iteration order is
        // not load-bearing here either.
        for entity in config.entities {
            erase(entity: entity)
        }
        eraseSavedApplicationState()
    }

    // The export/import config does not include macOS's per-app saved
    // window-restoration directory because export/import has no use for
    // it, but for "Erase All Settings and Data" leaving it behind would
    // contradict the confirmation dialog and let macOS attempt window
    // restoration on next launch.
    private func eraseSavedApplicationState() {
        // macOS keys saved-state directories by bundle identifier. The
        // -suite argv only changes which NSUserDefaults suite is used; it
        // does not change the bundle identifier, so customSuiteName is
        // not relevant here.
        guard let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty else {
            return
        }
        let path = (NSHomeDirectory() as NSString)
            .appendingPathComponent("Library/Saved Application State")
            .appendingPathComponent("\(bundleID).savedState")
        action.remove(atPath: path)
    }

    private func erase(entity: ImportExportConfig.Entity) {
        switch entity.flavor {
        case .pythonRuntimes:
            // Runtime files (iterm2env*) live inside the app-support folder
            // and are removed by that entity's folder erase.
            break
        case .disableAutomationAuth:
            // The disable-automation-auth file lives inside app-support and
            // is removed by that entity's folder erase.
            break
        case .secureUserDefaults:
            SecureUserDefaultsImporterExporter().erase(action: action)
        case .userDefaults:
            UserDefaultsImporterExporter().erase(action: action)
        case let .folder(path, _):
            // Exclusions exist for export (skip transient/redundant files).
            // Erase ignores them; we want a clean slate.
            FolderImporterExporter().erase(path: path, action: action)
        case .scripts:
            ScriptsImporterExporter().erase(scriptsPath: scriptsPath, action: action)
        case .keychainPasswords:
            // Keychain items are not erased. The erase confirmation says so.
            break
        }
    }
}

private enum ImportExportError: Error {
    case failedToCreateTempDir(String)
    case failedToCreateIntermediateFolder(String)
    case failedToCopyFile(String)
    case failedToSaveFile(String)
    case bug(String)
    case failedToCreateArchive(String)
    case failedToLoadFile(String)
    case corruptDataFound(String)
    case scriptExportFailed(String)
    case failedToInstallPythonRuntime
}

private func iTermMakeTempDir() throws -> URL {
    let tempDirURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDirURL, withIntermediateDirectories: true, attributes: nil)
    return tempDirURL
}

private struct ImportExportConfig {
    enum BaseDirectory {
        case home
        case applicationSupport
    }
    struct Path {
        var baseDirectory: BaseDirectory
        var relativePath: String?

        var url: URL {
            let base = {
                switch baseDirectory {
                case .home:
                    return NSHomeDirectory()
                case .applicationSupport:
                    return FileManager.default.spacelessAppSupportWithoutCreatingLink()
                }
            }()
            guard let relativePath else {
                return URL(fileURLWithPath: base)
            }
            let fullPath = base.appendingPathComponent(relativePath)
            return URL(fileURLWithPath: fullPath)
        }
    }

    struct Entity {
        enum Flavor {
            case pythonRuntimes
            // Exclusions are glob paths relative to the base directory + path.
            case folder(Path, exclude: Set<String>)
            case userDefaults
            case secureUserDefaults
            // Remember that the scripts folder is customizable and you should not assume it's in
            // application support.
            case scripts
            case disableAutomationAuth  // a legacy secure settings before it was made general
            // Saved passwords from the Keychain password manager, encrypted with a passphrase.
            // Exported only when the user opts in.
            case keychainPasswords
        }

        var key: String
        var displayName: String
        var flavor: Flavor
    }
    var entities: [Entity] = [
        Entity(key: "python-runtimes",
               displayName: String(localized: "ImportExport.EntityPythonRuntimes", defaultValue: "Python Runtimes", comment: "Name of the Python runtimes item in the import/export list"),
               flavor: .pythonRuntimes),
        Entity(key: "secure-user-defaults",
               displayName: String(localized: "ImportExport.EntitySecureSettings", defaultValue: "Secure Settings", comment: "Name of the secure settings item in the import/export list"),
               flavor: .secureUserDefaults),
        Entity(key: "disable-automation-auth",
               displayName: String(localized: "ImportExport.EntityPythonAPIAuthorization", defaultValue: "Python API Authorization Setting", comment: "Name of the Python API authorization setting item in the import/export list"),
               flavor: .disableAutomationAuth),
        // Before user-defaults, whose import relaunches the app, so the passphrase is asked for
        // before the relaunch.
        Entity(key: "keychain-passwords",
               displayName: String(localized: "ImportExport.EntitySavedPasswords", defaultValue: "Saved Passwords", comment: "Name of the saved passwords item in the import/export list"),
               flavor: .keychainPasswords),
        Entity(key: "user-defaults",
               displayName: String(localized: "ImportExport.EntityUserDefaults", defaultValue: "User Defaults", comment: "Name of the user defaults item in the import/export list"),
               flavor: .userDefaults),
        Entity(key: "dot-iterm2",
               // Localization unneeded
               displayName: "~/.iterm2",
               flavor: .folder(Path(baseDirectory: .home, relativePath: ".iterm2"),
                               // it2 holds the live sockets and locks of it2 over SSH.
                               exclude: Set(["AppSupport", "iTermServer-*", "it2", "sockets", "Scripts"]))),
        Entity(key: "app-support",
               displayName: String(localized: "ImportExport.EntityApplicationSupport", defaultValue: "Application Support", comment: "Name of the Application Support folder item in the import/export list"),
               flavor: .folder(Path(baseDirectory: .applicationSupport, relativePath: nil),
                               exclude: Set(["????????-????-????-????-????????????",
                                             "*.secureSetting",
                                             "Scripts",
                                             "adblock-compiled.json",
                                             "disable-automation-auth",
                                             "iTermServer-*",
                                             "iterm2-daemon-*",
                                             "iterm2env*",
                                             "parsers",
                                             "private",
                                             "servers",
                                             "version.txt"]))),
        Entity(key: "scripts",
               displayName: String(localized: "ImportExport.EntityPythonAPIScripts", defaultValue: "Python API Scripts", comment: "Name of the Python API scripts item in the import/export list"),
               flavor: .scripts),
    ]
}

private class Importer {
    private let config = ImportExportConfig()

    static func launchStatusApp() -> FileHandle? {
        let appPath = Bundle.main.bundlePath + "/Contents/MacOS/iTerm2ImportStatus.app/Contents/MacOS/iTerm2ImportStatus"
        let task = Process()
        task.launchPath = appPath

        // Create a pipe and assign it to the task's standard input.
        let pipe = Pipe()
        task.standardInput = pipe

        do {
            try task.run()
        } catch {
            print("Failed to launch task: \(error)")
            return nil
        }
        try? pipe.fileHandleForReading.close()
        return pipe.fileHandleForWriting
    }

    private let statusFileHandle: FileHandle?

    init() {
        statusFileHandle = Self.launchStatusApp()
    }

    private func setStatus(_ status: String) {
        guard let fileHandle = statusFileHandle else {
            print("File handle is nil")
            return
        }

        DispatchQueue.global().async {
            if let data = (status + "\n").data(using: .utf8) {
                do {
                    try ObjC.catching {
                        fileHandle.write(data)
                    }
                } catch {
                    DLog("Failed to write to file handle: \(error)")
                }
            } else {
                DLog("Failed to convert string to data")
            }
        }
    }

    func importEntities(from url: URL) throws {
        let tempDir = try makeTempDir()
        setStatus(String(localized: "ImportExport.ExtractingArchive", defaultValue: "Extracting Archive", comment: "Progress status shown while extracting the import archive"))
        if NSData.untar(fromArchive: url, to: tempDir) != 0 {
            return
        }

        try importExtractedEntities(from: tempDir, phase: .initial)
    }

    fileprivate enum Phase {
        case initial
        case final
    }

    fileprivate func importExtractedEntities(from sourceFolder: URL, phase: Phase) throws {
        for entity in config.entities {
            try importEntity(entity, from: sourceFolder, phase: phase)
        }
    }

    private func importEntity(_ entity: ImportExportConfig.Entity,
                              from baseURL: URL,
                              phase: Phase) throws {
        let url = baseURL.appendingPathComponent(entity.key)
        setStatus(String(localized: "ImportExport.ImportingEntity", defaultValue: "Importing \(entity.displayName)", comment: "Progress status while importing an entity; the placeholder is the entity name"))
        switch entity.flavor {
        case .pythonRuntimes:
            switch phase {
            case .initial:
                try PythonRuntimesImporterExporter().performImport(from: url)
            case .final:
                break
            }
        case .secureUserDefaults:
            switch phase {
            case .initial:
                try SecureUserDefaultsImporterExporter().performImport(from: url)
            case .final:
                break
            }
        case .disableAutomationAuth:
            switch phase {
            case .initial:
                try AutomationAuthImporterExporter().performImport(from: url)
            case .final:
                break
            }
        case .userDefaults:
            try UserDefaultsImporterExporter().performImport(from: url)
        case let .folder(path, _):
            try FolderImporterExporter().performImport(from: url, to: path)
        case .scripts:
            try ScriptsImporterExporter(setStatus: self.setStatus).performImport(from: url)
        case .keychainPasswords:
            switch phase {
            case .initial:
                KeychainPasswordsImporterExporter().performImport(from: url)
            case .final:
                break
            }
        }
    }

    private func makeTempDir() throws -> URL {
        do {
            let tempDirURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("." + UUID().uuidString)
            try FileManager.default.createDirectory(at: tempDirURL, withIntermediateDirectories: true, attributes: nil)
            return tempDirURL
        } catch {
            throw ImportExportError.failedToCreateTempDir(error.localizedDescription)
        }
    }
}

private class Exporter {
    private let config = ImportExportConfig()
    private let passwords: PasswordsToExport?

    init(passwords: PasswordsToExport?) {
        self.passwords = passwords
    }

    func export(to url: URL) throws {
        let tempDir = try makeTempDir()

        for entity in config.entities {
            try export(entity: entity, to: tempDir)
        }

        return try archive(filesInFolder: tempDir, to: url)
    }

    private func makeTempDir() throws -> URL {
        do {
            return try iTermMakeTempDir()
        } catch {
            throw ImportExportError.failedToCreateTempDir(error.localizedDescription)
        }
    }

    private func export(entity: ImportExportConfig.Entity, to base: URL) throws {
        DLog("Begin \(entity.key)")
        let destination = base.appendingPathComponent(entity.key)
        do {
            try FileManager.default.createDirectory(at: destination,
                                                    withIntermediateDirectories: true,
                                                    attributes: nil)
        } catch {
            DLog("\(error)")
            throw ImportExportError.failedToCreateIntermediateFolder(error.localizedDescription)
        }

        switch entity.flavor {
        case .pythonRuntimes:
            try PythonRuntimesImporterExporter().export(to: destination)
        case .folder(let path, exclude: let exclusions):
            try FolderImporterExporter().export(path: path,
                                                exclude: exclusions,
                                                destination: destination)
        case .userDefaults:
            try UserDefaultsImporterExporter().export(to: destination)
        case .secureUserDefaults:
            try SecureUserDefaultsImporterExporter().export(to: destination)
        case .scripts:
            try ScriptsImporterExporter().export(to: destination)
        case .disableAutomationAuth:
            try AutomationAuthImporterExporter().export(to: destination)
        case .keychainPasswords:
            if let passwords {
                try KeychainPasswordsImporterExporter().export(passwords, to: destination)
            }
        }
    }

    func archive(filesInFolder source: URL, to destination: URL) throws {
        let sourceFiles = try FileManager.default.contentsOfDirectory(at: source,
                                                                      includingPropertiesForKeys: nil,
                                                                      options: .skipsHiddenFiles)
        let data: NSData
        do {
            data = try NSData(tgzContainingFiles: sourceFiles.map { $0.resolvingSymlinksInPath().lastPathComponent },
                              relativeToPath: source.resolvingSymlinksInPath().path,
                              includeExtendedAttrs: true)
        } catch {
            throw ImportExportError.failedToCreateArchive(error.localizedDescription)
        }
        do {
            try data.write(to: destination)
        } catch {
            throw ImportExportError.failedToSaveFile(error.localizedDescription)
        }
    }

}

private struct FolderImporterExporter {
    func export(path: ImportExportConfig.Path,
                exclude: Set<String>,
                destination: URL) throws {
        DLog("Begin")
        var isDirectory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: path.url.resolvingSymlinksInPath().path, isDirectory: &isDirectory) && isDirectory.boolValue else {
            return
        }
        do {
            try FileManager.default.deepCopyContentsOfDirectory(source: path.url,
                                                                to: destination,
                                                                excluding: exclude)
        } catch {
            throw ImportExportError.failedToCopyFile(error.localizedDescription)
        }
    }

    func performImport(from source: URL,
                       to destination: ImportExportConfig.Path) throws {
        do {
            try FileManager.default.deepCopyContentsOfDirectory(source: source,
                                                                to: destination.url,
                                                                excluding: Set())
        } catch {
            throw ImportExportError.failedToCopyFile(error.localizedDescription)
        }
    }

    func erase(path: ImportExportConfig.Path, action: EraseAction) {
        // Path.url resolves .applicationSupport via the spaceless symlink
        // ~/.iterm2/AppSupport, which is created lazily and may not exist
        // yet on a fresh install or after the dot-dir entity unlinks it
        // earlier in this same session. Use the canonical app-support path
        // directly so we don't silently no-op and leave the user's
        // profiles, arrangements, and SavedState on disk after they
        // confirmed "Erase Everything and Quit".
        let target: String
        switch path.baseDirectory {
        case .home:
            target = path.url.resolvingSymlinksInPath().path
        case .applicationSupport:
            guard let real = FileManager.default.applicationSupportDirectoryWithoutCreating(),
                  !real.isEmpty else {
                return
            }
            if let relative = path.relativePath, !relative.isEmpty {
                target = (real as NSString).appendingPathComponent(relative)
            } else {
                target = real
            }
        }
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: target) else {
            return
        }
        for item in items {
            let fullPath = (target as NSString).appendingPathComponent(item)
            action.remove(atPath: fullPath)
        }
    }
}

private struct PythonRuntimesImporterExporter {
    struct Info: Codable {
        var requirements: [Requirement]
        var haveAnyBasicScripts: Bool
    }
    struct Requirement: Hashable, Codable, CustomDebugStringConvertible {
        var debugDescription: String {
            return "<Requirement runtime >= \(minimumRuntime), python=\(pythonVersion)>"
        }
        var minimumRuntime: Int
        var pythonVersion: String
    }
    private let filename = "PythonRuntimes.json"
    var setStatus: ((String) -> ())?

    init(setStatus: ((String) -> ())? = nil) {
        self.setStatus = setStatus
    }

    func export(to destination: URL) throws {
        DLog("Begin")
        var requirements = Set<Requirement>()
        var haveAnyBasicScripts = false

        let scriptsPath: String = FileManager.default.scriptsPath()
        let base = URL(fileURLWithPath: scriptsPath)
        let regularItems = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
        let autolaunch = base.appendingPathComponent("AutoLaunch")
        let autolaunchItems = (try? FileManager.default.contentsOfDirectory(at: autolaunch, includingPropertiesForKeys: nil)) ?? []
        for item in (regularItems + autolaunchItems) {
            DLog("item is \(item)")
            var isDirectory = ObjCBool(false)
            guard FileManager.default.fileExists(atPath: item.path, isDirectory: &isDirectory) else {
                DLog("skip \(item.path)")
                continue
            }
            if !isDirectory.boolValue {
                if item.lastPathComponent.hasSuffix(".py") {
                    DLog("Found basic script")
                    haveAnyBasicScripts = true
                }
                continue
            }
            let setup = item.appendingPathComponent("setup.cfg")
            DLog("Parse \(setup.path)")
            if let parser = iTermSetupCfgParser(path: setup.path) {
                requirements.insert(Requirement(minimumRuntime: parser.minimumEnvironmentVersion,
                                                pythonVersion: parser.pythonVersion))
            }
        }
        DLog("Requirements are \(requirements)")
        let encoder = JSONEncoder()
        let encoded = try! encoder.encode(Info(requirements: Array(requirements),
                                               haveAnyBasicScripts: haveAnyBasicScripts))
        do {
            DLog("Write \(encoded) to \(destination.appendingPathComponent(filename))")
            try encoded.write(to: destination.appendingPathComponent(filename))
        } catch {
            DLog("\(error)")
            throw ImportExportError.failedToSaveFile(error.localizedDescription)
        }
    }

    func performImport(from source: URL) throws {
        DLog("Begin")
        let data: Data
        let url = source.appendingPathComponent(filename)
        do {
            DLog("Read \(url.path)")
            data = try Data(contentsOf: url)
        } catch {
            DLog("\(error)")
            throw ImportExportError.failedToLoadFile(error.localizedDescription)
        }

        let decoder = JSONDecoder()
        let info: Info
        do {
            info = try decoder.decode(Info.self, from: data)
        } catch {
            DLog("\(error) for \(data)")
            throw ImportExportError.corruptDataFound(error.localizedDescription)
        }

        var i = 1
        let n = (info.haveAnyBasicScripts ? 1 : 0) + info.requirements.count
        if info.haveAnyBasicScripts {
            DLog("Install most recent")
            if !install(requirement: nil) {
                throw ImportExportError.failedToInstallPythonRuntime
            }
            setStatus?(String(localized: "ImportExport.InstallingPythonRuntimeProgress", defaultValue: "Installing Python runtime \(i) of \(n)", comment: "Progress status while installing Python runtimes; first number is current, second is total"))
            i += 1
        }
        for requirement in info.requirements {
            setStatus?(String(localized: "ImportExport.InstallingPythonRuntimeProgress", defaultValue: "Installing Python runtime \(i) of \(n)", comment: "Progress status while installing Python runtimes; first number is current, second is total"))
            i += 1
            DLog("Install \(requirement)")
            if !install(requirement: requirement) {
                throw ImportExportError.failedToInstallPythonRuntime
            }
        }
    }


    private func install(requirement: Requirement?) -> Bool {
        if iTermAdvancedSettingsModel.pythonRuntimeUsesUV() {
            // With uv there is no shared runtime to pre-fetch during import; each
            // restored script is provisioned (or migrated) on first launch.
            return true
        }
        var result: Bool?
        DLog("Begin \(String(describing: requirement))")
        iTermPythonRuntimeDownloader.sharedInstance().downloadOptionalComponentsIfNeeded(
            withConfirmation: false,
            pythonVersion: requirement?.pythonVersion,
            minimumEnvironmentVersion: requirement?.minimumRuntime ?? 0,
            requiredToContinue: true) { status in
                switch status {
                case .unknown, .working:
                    DLog("Unknown/working")
                    break
                case .notNeeded, .downloaded:
                    DLog("not needed/downloaded")
                    result = true
                case .canceledByUser, .requestedVersionNotFound, .error:
                    DLog("canceled/not found/error")
                    result = false
                @unknown default:
                    it_fatalError()
                }
                if result != nil {
                    DLog("Stop runloop")
                    CFRunLoopStop(RunLoop.current.getCFRunLoop())
                }
            }
        DLog("Begin spinning")
        let runLoop = RunLoop.current
        while result == nil && runLoop.run(mode: .default, before: .distantFuture) {
            // Do nothing
        }
        DLog("Done")
        return result ?? false
    }
}

private struct UserDefaultsImporterExporter {
    private let filename = "UserDefaults.plist"
    func export(to destination: URL) throws {
        DLog("Begin")
        let dictionary = iTermRemotePreferences.sharedInstance().userDefaultsDictionary
        try dictionary.saveAsPropertyList(to: destination.appendingPathComponent(filename))
    }

    func performImport(from source: URL) throws {
        DLog("Begin")
        if iTermUserDefaults.importPath != nil {
            DLog("Have import path")
            iTermPreferences.initializeUserDefaults()
            iTermPreferences.setBool(false, forKey: kPreferenceKeyLoadPrefsFromCustomFolder)
            iTermPreferences.setString(nil, forKey: kPreferenceKeyCustomFolder)
            iTermUserDefaults.importPath = nil
            return
        }
        DLog("No import path")
        iTermPreferences.setBool(true, forKey: kPreferenceKeyLoadPrefsFromCustomFolder)
        iTermPreferences.setString(source.appendingPathComponent(filename).path,
                                   forKey: kPreferenceKeyCustomFolder)
        iTermUserDefaults.importPath = source.deletingLastPathComponent().path

        NSApp.relaunch()
    }

    func erase(action: EraseAction) {
        // The main suite (settings, profiles, advanced settings, etc.).
        let mainSuite: String
        if let custom = iTermUserDefaults.customSuiteName() as String?, !custom.isEmpty {
            mainSuite = custom
        } else if let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            mainSuite = bundleID
        } else {
            return
        }
        eraseSuite(mainSuite, action: action)

        // iTermPrivateUserDefaults (defined in iTermUserDefaults.m) writes
        // to a separate ".private" suite that holds NoSyncSearchHistory2
        // and similar private state. Mirror its naming exactly: when no
        // -suite was given the private suite is the literal string
        // "com.googlecode.iterm2.private", not a derivation of the bundle
        // identifier.
        let privateSuite: String
        if let custom = iTermUserDefaults.customSuiteName() as String?, !custom.isEmpty {
            privateSuite = "\(custom).private"
        } else {
            privateSuite = "com.googlecode.iterm2.private"
        }
        eraseSuite(privateSuite, action: action)
    }

    private func eraseSuite(_ suiteName: String, action: EraseAction) {
        action.removeUserDefaults(suiteName: suiteName)
        // removePersistentDomain + synchronize asks cfprefsd to clear and
        // flush, but cfprefsd's on-disk behavior for an empty domain is
        // implementation-defined (it may rewrite an empty plist or leave
        // the existing file alone). Remove the file directly so the next
        // launch definitely sees no preferences regardless of which path
        // cfprefsd takes.
        let plistPath = (NSHomeDirectory() as NSString)
            .appendingPathComponent("Library/Preferences")
            .appendingPathComponent("\(suiteName).plist")
        action.remove(atPath: plistPath)
    }
}

extension NSApplication {
    @objc
    func relaunch() -> Never {
        RLog("Relaunch")
        let pid = ProcessInfo().processIdentifier
        let pathToSelf = Bundle.main.bundlePath
        let quotedPathToSelf = pathToSelf.withEscapedShellCharacters(includingNewlines: true) as String
        // Preserve -suite so the relaunched instance uses the same defaults domain. -n forces a
        // new instance, since open ignores --args when it finds a running copy to activate.
        let openCommand: String
        if let suiteName = iTermUserDefaults.customSuiteName() {
            let quotedSuiteName = suiteName.withEscapedShellCharacters(includingNewlines: true) as String
            openCommand = "/usr/bin/open -n \(quotedPathToSelf) --args -suite \(quotedSuiteName)"
        } else {
            openCommand = "/usr/bin/open \(quotedPathToSelf)"
        }
        DLog("Relaunch with: \(openCommand)")
        let script = ["while /bin/kill -0 \(pid) >&/dev/null",
                      "do /bin/sleep 0.1",
                      "done",
                      openCommand].joined(separator: ";")
        Process.launchedProcess(launchPath: "/bin/sh", arguments: ["-c", "(" + script + ")&"])
        exit(0)
    }
}

private struct SecureUserDefaultsImporterExporter {
    private let filename = "SecureUserDefaults.plist"
    func export(to destination: URL) throws {
        DLog("Begin")
        let dictionary = SecureUserDefaults.serializeAll()
        try dictionary.saveAsPropertyList(to: destination.appendingPathComponent(filename))
    }

    func performImport(from source: URL) throws {
        DLog("Begin")
        let data: Data
        do {
            data = try Data(contentsOf: source.appendingPathComponent(filename))
        } catch {
            DLog("\(error)")
            throw ImportExportError.failedToLoadFile(error.localizedDescription)
        }
        let plist: Any
        do {
            plist = PlistNULCodec.decode(try PropertyListSerialization.propertyList(from: data, options: [], format: nil))
        } catch {
            DLog("\(error) for \(data.stringOrHex)")
            throw ImportExportError.corruptDataFound(String(localized: "ImportExport.InvalidDataFound", defaultValue: "Invalid data found at \(source.path)", comment: "Error shown when imported data is invalid; the placeholder is a file path"))
        }
        if let stringDict = plist as? [String: String] {
            reallyPerformImport(stringDict)
        } else {
            DLog("Cast failed for \(plist)")
            throw ImportExportError.corruptDataFound(String(localized: "ImportExport.WrongFormatContent", defaultValue: "Wrong format content for \(source.path)", comment: "Error shown when imported data has the wrong format; the placeholder is a file path"))
        }
    }

    private func reallyPerformImport(_ dict: [String: String]) {
        SecureUserDefaults.deserializeAll(dict: dict)
    }

    func erase(action: EraseAction) {
        // Secure user defaults files in the app support directory are
        // removed by the app-support folder erase (they match the
        // *.secureSetting suffix). The fallback location used when the home
        // directory is on a network mount lives outside any folder entity,
        // so clear it explicitly here.
        let folder: String
        if let suite = iTermUserDefaults.customSuiteDirectoryName() as String?, !suite.isEmpty {
            folder = "/usr/local/\(suite)-secure-settings"
        } else {
            folder = "/usr/local/iTerm2-secure-settings"
        }
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
            return
        }
        for item in items where (item as NSString).pathExtension == "secureSetting" {
            let fullPath = (folder as NSString).appendingPathComponent(item)
            action.remove(atPath: fullPath)
        }
    }
}

func relativePath(base: URL, absolutePath: URL) -> String? {
    let baseComponents = base.pathComponents
    let absoluteComponents = absolutePath.pathComponents

    // If the absolute path is not within the base directory, return nil
    guard absoluteComponents.starts(with: baseComponents) else {
        return nil
    }

    guard absoluteComponents.count > baseComponents.count else {
        return nil
    }

    return absoluteComponents[baseComponents.count...].joined(separator: "/")
}

private struct ScriptsImporterExporter {
    private let iterm2env = "iterm2env"
    var setStatus: ((String) -> ())?

    init(setStatus: ((String) -> ())? = nil) {
        self.setStatus = setStatus
    }

    func export(to destination: URL) throws {
        DLog("Begin")
        let scriptsPath: String = FileManager.default.scriptsPath()
        let base = URL(fileURLWithPath: scriptsPath)
        do {
            let items = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)
            for item in (items ?? []) {
                if item.lastPathComponent == ".DS_Store" {
                    continue
                }
                if item.lastPathComponent.lowercased() == "autolaunch" {
                    continue
                }
                try export(item: item, to: destination, autolaunch: false)
            }
        }
        do {
            let autolaunch = base.appendingPathComponent("AutoLaunch")
            let items = try? FileManager.default.contentsOfDirectory(at: autolaunch, includingPropertiesForKeys: nil)
            for item in (items ?? []) {
                try export(item: item, to: destination, autolaunch: true)
            }
        }
    }

    private func export(item: URL, to destination: URL, autolaunch: Bool) throws {
        DLog("Export \(item.path) to \(destination.path), autolaunch=\(autolaunch)")
        if !iTermScriptExporter.urlIsScript(item) {
            DLog("Skip non-script \(item.path)")
            return
        }
        var isDirectory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: item.path, isDirectory: &isDirectory) else {
            return
        }
        let group = DispatchGroup()
        group.enter()
        var error: String?
        let name: String
        if autolaunch {
            name = "autolaunch \(UUID().uuidString).zip"
        } else {
            name = "script \(UUID().uuidString).zip"
        }
        let zip = destination.appendingPathComponent(name)
        iTermScriptExporter.exportScript(at: item,
                                         signing: nil,
                                         callbackQueue: DispatchQueue.global(),
                                         destination: zip,
                                         autolaunch: autolaunch) { maybeError, maybeZip in
            error = maybeError
            group.leave()
        }
        group.wait()
        if let error {
            RLog("Failed \(error)")
            throw ImportExportError.scriptExportFailed(error)
        }
    }

    func performImport(from source: URL) throws {
        DLog("Begin")
        guard let items = try? FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) else {
            return
        }
        for (i, path) in items.enumerated() {
            DLog("\(path)")
            setStatus?(String(localized: "ImportExport.ImportScriptProgress", defaultValue: "Import script \(i + 1) of \(items.count)", comment: "Progress status while importing scripts; first number is current, second is total"))
            importScript(from: path, autolaunch: path.lastPathComponent.hasPrefix("autolaunch"))
        }
    }


    private func importScript(from source: URL, autolaunch: Bool) {
        var error: String?

        var unblockRunloop = false
        func waitForDone() {
            let runLoop = RunLoop.current
            while !unblockRunloop && runLoop.run(mode: .default, before: .distantFuture) {
                // Do nothing
            }
        }

        DLog("Start importing")
        iTermScriptImporter.importScript(from: source,
                                         userInitiated: true,
                                         offerAutoLaunch: autolaunch,
                                         callbackQueue: DispatchQueue.main,
                                         avoidUI: true) { maybeErrorMessage, _, _ in
            DLog("Done \(String(describing: maybeErrorMessage))")
            error = maybeErrorMessage
            unblockRunloop = true
            CFRunLoopStop(RunLoop.current.getCFRunLoop())
        }
        waitForDone()
        // Not private: the path is the file of the script being imported.
        RLog("\(source.path) \(autolaunch) \(error ?? "ok")")
    }

    // The scripts path is passed in (rather than re-queried) because it
    // depends on iTermPreferences keys that the user-defaults entity will
    // wipe before this method runs. The Eraser captures it in init, before
    // any erase happens, so a custom scripts folder is still discoverable
    // here.
    func erase(scriptsPath: String?, action: EraseAction) {
        guard let scriptsPath, !scriptsPath.isEmpty else {
            return
        }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: scriptsPath) else {
            return
        }
        for item in items {
            let fullPath = (scriptsPath as NSString).appendingPathComponent(item)
            action.remove(atPath: fullPath)
        }
    }
}

private struct AutomationAuthImporterExporter {
    private let filename = "exists"
    func export(to destination: URL) throws {
        DLog("Begin")
        switch iTermAPIHelper.noAuthStatus(nil) {
        case .none, .corrupt:
            return
        case .valid:
            break
        @unknown default:
            return
        }
        DLog("Write file")
        do {
            try "".write(to: destination.appendingPathComponent(filename),
                         atomically: true,
                         encoding: .utf8)
        } catch {
            throw ImportExportError.failedToSaveFile(error.localizedDescription)
        }
    }

    func performImport(from: URL) throws {
        DLog("Begin")
        // The file exists if the authorization is not required (the dangerous setting)
        let exists = FileManager.default.fileExists(atPath: from.path.appendingPathComponent(filename))
        DLog("Exists = \(exists)")
        iTermAPIHelper.setRequireApplescriptAuth(!exists,
                                                 window: nil)
    }
}

fileprivate extension Dictionary {
    func saveAsPropertyList(to destination: URL) throws {
        // XML can't hold a NUL, which some values (e.g., the characters of a Ctrl+Space hotkey)
        // contain. The user defaults import reads this back through iTermRemotePreferences, which
        // decodes it; the secure user defaults import decodes it itself.
        guard let plistData = try? PropertyListSerialization.data(fromPropertyList: PlistNULCodec.encode(self),
                                                                  format: .xml,
                                                                  options: 0) else {
            throw ImportExportError.bug(String(localized: "ImportExport.FailedToSerializeUserDefaults", defaultValue: "Failed to serialize user defaults", comment: "Error shown when user defaults cannot be serialized during export"))
        }

        do {
            try plistData.write(to: destination)
        } catch {
            throw ImportExportError.failedToSaveFile(error.localizedDescription)
        }
    }
}

extension FileManager {
    // Sockets, FIFOs, and devices can't be copied, and they are runtime state rather than data
    // (for example, the sockets it2 over SSH creates in ~/.iterm2/it2), so copies skip them.
    // Symbolic links are not special; they are copied as links.
    private func isSpecialFile(_ url: URL) -> Bool {
        guard let type = try? url.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType else {
            return false
        }
        switch type {
        case .socket, .namedPipe, .characterSpecial, .blockSpecial:
            return true
        default:
            return false
        }
    }

    func deepCopyContentsOfDirectory(source: URL,
                                     to destination: URL,
                                     excluding exclusions: Set<String>) throws {
        let fileManager = FileManager.default

        // Create the destination directory if it does not exist
        try? fileManager.createDirectory(at: destination, withIntermediateDirectories: true, attributes: nil)

        // Get the contents of the source directory
        let directoryContents = try fileManager.contentsOfDirectory(at: source.resolvingSymlinksInPath(),
                                                                    includingPropertiesForKeys: nil,
                                                                    options: .skipsHiddenFiles)

        // Loop through the contents of the source directory
        for url in directoryContents {
            let fileName = url.lastPathComponent

            // Check if the file should be excluded based on the glob pattern
            if exclusions.contains(where: { fileName.matchesGlob($0) }) {
                DLog("Skipping file: \(fileName)")
                continue
            }

            if isSpecialFile(url) {
                DLog("Skipping special file: \(url.path)")
                continue
            }

            // Determine the destination file URL
            let destinationURL = destination.appendingPathComponent(fileName)

            // Check if the item at the URL is a directory
            var isDirectory: ObjCBool = false
            guard fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                continue
            }

            // If the item is a directory, recursively copy its contents
            if isDirectory.boolValue {
                // Copy the directory recursively
                let subDestination = destination.appendingPathComponent(fileName)
                try deepCopyContentsOfDirectory(source: url, to: subDestination, excluding: Set())
            } else {
                // Copy the file to the destination directory
                if fileManager.fileExists(atPath: destinationURL.path) {
                    try fileManager.removeItem(at: destinationURL)
                }
                try fileManager.copyItem(at: url, to: destinationURL)
            }
        }
    }

    func deepCopyDirectory(at sourceURL: URL,
                           to destinationURL: URL,
                           shouldCopySubdirectory: (URL) -> Bool) throws {
        try? createDirectory(at: destinationURL, withIntermediateDirectories: true, attributes: nil)
        let contents = try contentsOfDirectory(at: sourceURL, includingPropertiesForKeys: nil, options: [])
        for item in contents {
            if isSpecialFile(item) {
                DLog("Skipping special file: \(item.path)")
                continue
            }
            let destinationItemURL = destinationURL.appendingPathComponent(item.lastPathComponent)
            var isDirectory: ObjCBool = false
            guard fileExists(atPath: item.path, isDirectory: &isDirectory) else {
                continue
            }
            if isDirectory.boolValue {
                if shouldCopySubdirectory(item) {
                    try deepCopyDirectory(at: item,
                                          to: destinationItemURL,
                                          shouldCopySubdirectory: shouldCopySubdirectory)
                }
            } else {
                try copyItem(at: item, to: destinationItemURL)
            }
        }
    }
}

extension String {
    func matchesGlob(_ pattern: String) -> Bool {
        return self.withCString { s in
            return pattern.withCString { p in
                fnmatch(p, s, FNM_PATHNAME) == 0
            }
        }
    }
}

// Collected (after authenticating) before the export starts.
fileprivate struct PasswordsToExport {
    var entries: [PasswordArchiveEntry]
    var passphrase: String
}

// The entity's folder holds one .iterm2passwords file, which is encrypted on its own: the
// .itermexport archive around it is not.
private struct KeychainPasswordsImporterExporter {
    private let filename = "Passwords." + PasswordArchive.fileExtension

    func export(_ passwords: PasswordsToExport, to destination: URL) throws {
        do {
            try PasswordArchive.write(passwords.entries,
                                      to: destination.appendingPathComponent(filename),
                                      passphrase: passwords.passphrase)
        } catch {
            throw ImportExportError.failedToSaveFile(error.localizedDescription)
        }
    }

    // Problems are reported to the user here and don't stop the rest of the import.
    func performImport(from source: URL) {
        let url = source.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        PasswordArchiveController.importPasswordsDuringSettingsImport(from: url)
    }
}
