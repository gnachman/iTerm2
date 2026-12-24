//
//  iTermQuickLookSignInDomains.swift
//  iTerm2SharedARC
//
//  The hosts whose hover previews use the user’s sign-ins, and the website data store each web
//  Quick Look preview uses. Previewing a host on hover and sending it the user’s cookies are
//  different levels of trust, so this list is separate from the hover allowlist and matches hosts
//  exactly.
//

import Foundation
@preconcurrency import WebKit

// The website data store a web Quick Look preview loads its page with.
enum iTermQuickLookWebsiteDataStore: Equatable {
    // Forgotten when the preview closes, so no cookies are sent.
    case throwaway
    // The built-in browser’s login store, which previews on the browser engine use.
    case browserRegularUser
    // WKWebsiteDataStore.default(), which the legacy preview uses.
    case systemDefault

    func makeStore() -> WKWebsiteDataStore {
        switch self {
        case .throwaway:
            return .nonPersistent()
        case .browserRegularUser:
            return iTermBrowserEngineDefaults.websiteDataStoreForRegularUser()
        case .systemDefault:
            return .default()
        }
    }

    var isPersistent: Bool {
        return self != .throwaway
    }
}

struct iTermQuickLookSignInDomains {
    // Normalized hosts. Empty while hover may preview every domain: sign-ins go only to hosts the
    // user named, and never along with that setting.
    let hosts: Set<String>

    init(entries: [String], allowsAllDomains: Bool) {
        hosts = allowsAllDomains ? [] : Set(entries.compactMap { Self.normalizedHost($0) })
    }

    // The saved hosts and the secure allow-all setting.
    static func fromSettings() -> iTermQuickLookSignInDomains {
        return iTermQuickLookSignInDomains(entries: savedHosts(),
                                           allowsAllDomains: SecureUserDefaults.instance.quickLookHoverAllowsAllDomains.value)
    }

    // The saved hosts, normalized, without duplicates, in their saved order.
    static func savedHosts() -> [String] {
        let entries = iTermPreferences.object(forKey: kPreferenceKeyQuickLookHoverSignInDomains) as? [String] ?? []
        var seen = Set<String>()
        return entries.compactMap { entry in
            guard let host = normalizedHost(entry), !seen.contains(host) else {
                return nil
            }
            seen.insert(host)
            return host
        }
    }

    // The host an entry names, in the form usesSignIns(for:) compares. Accepts what people paste
    // (a scheme, a path, a port) but not a wildcard, since a host matches only itself.
    static func normalizedHost(_ entry: String) -> String? {
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("*") || trimmed.hasPrefix(".") {
            return nil
        }
        return iTermQuickLookDomainAllowlist.normalizedEntry(trimmed)
    }

    // Whether a hover preview of url uses the user’s sign-ins: its host is listed exactly, so
    // listing github.com covers neither gist.github.com nor www.github.com.
    func usesSignIns(for url: URL) -> Bool {
        guard iTermQuickLookDomainAllowlist.isWebURL(url),
              let host = url.host.flatMap({ iTermQuickLookDomainAllowlist.normalizedHost($0) }) else {
            return false
        }
        return hosts.contains(host)
    }

    // The store for a hover preview of url. A listed host uses the store a force press preview
    // would use with the current engine, so signing in from either carries over to the other.
    // engine is asked only for a listed host, since finding the engine may check the plugin.
    static func hoverPreviewDataStore(for url: URL,
                                      signInDomains: iTermQuickLookSignInDomains,
                                      engine: () -> iTermQuickLookEngine) -> iTermQuickLookWebsiteDataStore {
        guard signInDomains.usesSignIns(for: url) else {
            return .throwaway
        }
        switch engine() {
        case .browser:
            return .browserRegularUser
        case .legacy:
            // Chosen explicitly: websiteDataStoreForRegularUser() is only .default() before macOS 14.
            return .systemDefault
        @unknown default:
            return .throwaway
        }
    }

    // Signs out of every site in previews that use WKWebsiteDataStore.default(): the legacy
    // preview and hover previews of listed hosts when the browser engine is off. The built-in
    // browser’s store has its own controls and is left alone (before macOS 14 it is this store).
    static func clearSignIns(completion: @escaping () -> Void) {
        let store = WKWebsiteDataStore.default()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                         modifiedSince: .distantPast) {
            DLog("Cleared web Quick Look sign-ins")
            completion()
        }
    }
}
