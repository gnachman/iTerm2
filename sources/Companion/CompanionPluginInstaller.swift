//
//  CompanionPluginInstaller.swift
//  iTerm2
//
//  Downloads, installs, and registers the optional AI and companion plugins for
//  the first-run onboarding wizard. Normally these plugins are signed .app
//  bundles the user installs by hand; the wizard removes that step by fetching
//  the zip, unpacking it into Application Support, registering the bundle with
//  LaunchServices (so the existing bundle-id lookup in AIPluginClient /
//  CompanionPlugin finds it with no change to the detection code), and verifying
//  the plugin then loads and signature-checks. Egress trust still comes from the
//  baked-in code signature the plugins verify at load, not from where the bundle
//  lives.
//

import Foundation
import CoreServices

enum CompanionPluginInstallerError: LocalizedError {
    case appSupportUnavailable
    case downloadFailed(String)
    case badResponse(Int)
    case unzipFailed(String)
    case bundleNotFound
    case verificationFailed(String)

    var errorDescription: String? {
        switch self {
        case .appSupportUnavailable:
            return String(localized: "PluginInstaller.NoAppSupport", defaultValue: "Could not find iTerm2’s Application Support directory.", comment: "Error shown when installing a plugin fails")
        case .downloadFailed(let reason):
            return String(localized: "PluginInstaller.DownloadFailed", defaultValue: "Download failed: \(reason)", comment: "Error shown when installing a plugin fails; %@ is the reason")
        case .badResponse(let code):
            return String(localized: "PluginInstaller.BadStatus", defaultValue: "Download failed with HTTP status \(code).", comment: "Error shown when installing a plugin fails; the placeholder is an HTTP status code")
        case .unzipFailed(let reason):
            return String(localized: "PluginInstaller.UnzipFailed", defaultValue: "Could not unpack the downloaded plugin: \(reason)", comment: "Error shown when installing a plugin fails; %@ is the reason")
        case .bundleNotFound:
            return String(localized: "PluginInstaller.NoPlugin", defaultValue: "The downloaded archive did not contain a plugin.", comment: "Error shown when installing a plugin fails")
        case .verificationFailed(let message):
            return message
        }
    }
}

enum CompanionPluginInstaller {
    private struct Spec {
        let verificationFailedMessage: String
        let zipURL: URL
        let bundleID: String
    }

    private static let aiSpec = Spec(
        verificationFailedMessage: String(localized: "PluginInstaller.AIPluginDidNotLoad", defaultValue: "The AI plugin did not load after installation.", comment: "Error shown when installing a plugin fails"),
        zipURL: URL(string: "https://iterm2.com/downloads/ai-plugin/iTermAI-1.1.zip")!,
        bundleID: "com.googlecode.iterm2.iTermAI")

    private static let companionSpec = Spec(
        verificationFailedMessage: String(localized: "PluginInstaller.CompanionPluginDidNotLoad", defaultValue: "The companion plugin did not load after installation.", comment: "Error shown when installing a plugin fails"),
        zipURL: URL(string: "https://iterm2.com/downloads/companion-plugin/iTermCompanion-1.0.zip")!,
        bundleID: "com.googlecode.iterm2.iTermCompanion")

    /// Download, install, register, and verify the AI plugin. Throws on any
    /// failure (download, unpack, or the plugin not loading afterward).
    static func installAIPlugin() async throws {
        try await downloadUnzipRegister(aiSpec)
        let ok = await waitForSuccess(reload: { Plugin.reload() },
                                      check: { Plugin.instance().isSuccess })
        if !ok {
            throw CompanionPluginInstallerError.verificationFailed(aiSpec.verificationFailedMessage)
        }
    }

    /// Download, install, register, and verify the companion plugin.
    static func installCompanionPlugin() async throws {
        try await downloadUnzipRegister(companionSpec)
        let ok = await waitForSuccess(reload: { CompanionPlugin.reload() },
                                      check: { CompanionPlugin.instance().isSuccess })
        if !ok {
            throw CompanionPluginInstallerError.verificationFailed(companionSpec.verificationFailedMessage)
        }
    }

    private static func downloadUnzipRegister(_ spec: Spec) async throws {
        RLog("Companion installer: downloading \(spec.bundleID) from \(redacted: spec.zipURL, or: "[url]")")
        let tempZip: URL
        let response: URLResponse
        do {
            (tempZip, response) = try await URLSession.shared.download(from: spec.zipURL)
        } catch {
            throw CompanionPluginInstallerError.downloadFailed(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CompanionPluginInstallerError.badResponse(http.statusCode)
        }

        let fm = FileManager.default
        guard let appSupportString = fm.applicationSupportDirectory() else {
            throw CompanionPluginInstallerError.appSupportUnavailable
        }

        // Move the download out of its auto-purged temporary slot, unpack it into
        // a scratch directory, then locate the .app inside.
        guard let workPath = fm.it_temporaryDirectory() else {
            throw CompanionPluginInstallerError.unzipFailed(String(localized: "NonTextPaste.CouldNotCreateTempDir", defaultValue: "Could not create temporary directory.", comment: "Error when a temporary directory cannot be created"))
        }
        let workDir = URL(fileURLWithPath: workPath)
        let zipDest = workDir.appendingPathComponent("plugin.zip")
        let unzipDir = workDir.appendingPathComponent("unzipped")
        do {
            try fm.moveItem(at: tempZip, to: zipDest)
            try fm.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        } catch {
            throw CompanionPluginInstallerError.unzipFailed(error.localizedDescription)
        }
        try await unzip(zipDest, to: unzipDir)
        // Unzipping can't be interrupted, so if the wizard was closed meanwhile
        // stop here, before anything is installed.
        try Task.checkCancellation()

        guard let appURL = findApp(in: unzipDir, fileManager: fm) else {
            throw CompanionPluginInstallerError.bundleNotFound
        }

        // Install into Application Support/Plugins, replacing any prior copy.
        let pluginsDir = URL(fileURLWithPath: appSupportString).appendingPathComponent("Plugins")
        let dest = pluginsDir.appendingPathComponent(appURL.lastPathComponent)
        do {
            try fm.createDirectory(at: pluginsDir, withIntermediateDirectories: true)
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.moveItem(at: appURL, to: dest)
        } catch {
            throw CompanionPluginInstallerError.unzipFailed(error.localizedDescription)
        }

        // The download carries a quarantine flag; the plugins are never launched
        // as processes (their JS is loaded and signature-checked in-process), but
        // strip it anyway so LaunchServices registration is not second-guessed.
        stripQuarantine(dest)

        // Register the installed copy so NSWorkspace.urlForApplication(bundleID)
        // resolves it. This is what lets the unchanged detection code in the
        // plugin clients find a bundle that lives in Application Support.
        let status = LSRegisterURL(dest as CFURL, true)
        RLog("Companion installer: installed \(spec.bundleID) at \(redacted: dest.path, or: "[path]"); LSRegisterURL status \(status)")
    }

    private static func unzip(_ zip: URL, to destination: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            iTermCommandRunner.unzipURL(zip,
                                        withArguments: ["-q"],
                                        destination: destination.path,
                                        callbackQueue: DispatchQueue.global()) { error in
                if let error {
                    continuation.resume(throwing: CompanionPluginInstallerError.unzipFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            }
        }
    }

    /// Find the first .app bundle within `directory` (top level first, then one
    /// level down, skipping the __MACOSX metadata folder zip writes alongside).
    private static func findApp(in directory: URL, fileManager fm: FileManager) -> URL? {
        let topLevel = (try? fm.contentsOfDirectory(at: directory,
                                                    includingPropertiesForKeys: nil)) ?? []
        if let app = topLevel.first(where: { $0.pathExtension == "app" }) {
            return app
        }
        for child in topLevel where child.lastPathComponent != "__MACOSX" {
            let grandchildren = (try? fm.contentsOfDirectory(at: child,
                                                             includingPropertiesForKeys: nil)) ?? []
            if let app = grandchildren.first(where: { $0.pathExtension == "app" }) {
                return app
            }
        }
        return nil
    }

    private static func stripQuarantine(_ url: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = ["-dr", "com.apple.quarantine", url.path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            RLog("Companion installer: could not strip quarantine from \(redacted: url.path, or: "[path]"): \(error)")
        }
    }

    /// LaunchServices may not surface a freshly registered bundle immediately, so
    /// re-probe the plugin a few times before declaring failure. The plugin
    /// detection caches a success, so reload() is needed each time to re-probe.
    private static func waitForSuccess(reload: () -> Void, check: () -> Bool) async -> Bool {
        for _ in 0..<10 {
            if Task.isCancelled {
                return false
            }
            reload()
            if check() {
                return true
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        return false
    }
}
