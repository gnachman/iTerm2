//
//  QuickLookSignInDomainsTests.swift
//  ModernTests
//
//  Hover previews use the user’s sign-ins only for hosts listed for that exactly, never while
//  every domain may be previewed, and then use the store a force press preview would.
//

import XCTest
import WebKit
@testable import iTerm2SharedARC

final class QuickLookSignInDomainsTests: XCTestCase {
    private var savedHosts: Any?

    override func setUp() {
        super.setUp()
        // The stored value, not iTermPreferences, which fills in defaults, so tearDown can remove
        // a key that was unset.
        savedHosts = iTermUserDefaults.userDefaults().object(forKey: kPreferenceKeyQuickLookHoverSignInDomains)
    }

    override func tearDown() {
        iTermPreferences.setObject(savedHosts, forKey: kPreferenceKeyQuickLookHoverSignInDomains)
        super.tearDown()
    }

    private func signIns(_ entries: [String], allowsAllDomains: Bool = false) -> iTermQuickLookSignInDomains {
        return iTermQuickLookSignInDomains(entries: entries, allowsAllDomains: allowsAllDomains)
    }

    private func uses(_ signIns: iTermQuickLookSignInDomains, _ string: String) -> Bool {
        return signIns.usesSignIns(for: URL(string: string)!)
    }

    func testMatchesHostsExactly() {
        let list = signIns(["github.com", "linear.app"])
        XCTAssertTrue(uses(list, "https://github.com/gnachman/iTerm2/pull/823"))
        XCTAssertTrue(uses(list, "http://GitHub.com./a"), "case and a trailing dot don’t matter")
        XCTAssertTrue(uses(list, "https://github.com:443/a"), "the port doesn’t matter")
        XCTAssertTrue(uses(list, "https://linear.app/team/issue/X-1"))
        XCTAssertFalse(uses(list, "https://gist.github.com/a"), "a subdomain must be listed itself")
        XCTAssertFalse(uses(list, "https://www.github.com/a"))
        XCTAssertFalse(uses(list, "https://evilgithub.com/a"))
        XCTAssertFalse(uses(list, "https://github.com.evil.example/a"))
    }

    func testOnlyWebAddresses() {
        let list = signIns(["github.com"])
        XCTAssertFalse(uses(list, "ftp://github.com/a"))
        XCTAssertFalse(uses(list, "file:///github.com"))
        XCTAssertFalse(uses(list, "ssh://github.com"))
    }

    // Sending cookies is never covered by the setting that previews every domain.
    func testNothingWhileEveryDomainMayBePreviewed() {
        let list = signIns(["github.com"], allowsAllDomains: true)
        XCTAssertTrue(list.hosts.isEmpty)
        XCTAssertFalse(uses(list, "https://github.com/a"))
    }

    func testNormalizesWhatPeoplePasteButRejectsWildcards() {
        XCTAssertEqual(iTermQuickLookSignInDomains.normalizedHost(" https://Linear.app/team?x=1 "), "linear.app")
        XCTAssertEqual(iTermQuickLookSignInDomains.normalizedHost("github.com:443"), "github.com")
        XCTAssertEqual(iTermQuickLookSignInDomains.normalizedHost("bücher.de"), "xn--bcher-kva.de")
        XCTAssertNil(iTermQuickLookSignInDomains.normalizedHost("*.github.com"), "a host matches only itself")
        XCTAssertNil(iTermQuickLookSignInDomains.normalizedHost(".github.com"))
        XCTAssertNil(iTermQuickLookSignInDomains.normalizedHost(" "))
        XCTAssertNil(iTermQuickLookSignInDomains.normalizedHost("not a host"))
    }

    func testSavedHostsNormalizeAndDropDuplicatesAndWildcards() {
        iTermPreferences.setObject(["GitHub.com", "github.com.", "*.example.com", "https://linear.app/x"],
                                   forKey: kPreferenceKeyQuickLookHoverSignInDomains)
        XCTAssertEqual(iTermQuickLookSignInDomains.savedHosts(), ["github.com", "linear.app"])

        iTermPreferences.setObject(nil, forKey: kPreferenceKeyQuickLookHoverSignInDomains)
        XCTAssertEqual(iTermQuickLookSignInDomains.savedHosts(), [], "off by default")
    }

    // MARK: - Choosing the store

    private func store(for string: String,
                       signIns list: iTermQuickLookSignInDomains,
                       engine: iTermQuickLookEngine) -> iTermQuickLookWebsiteDataStore {
        return iTermQuickLookSignInDomains.hoverPreviewDataStore(for: URL(string: string)!,
                                                                 signInDomains: list,
                                                                 engine: { engine })
    }

    func testAnUnlistedHostGetsAThrowawayStoreWithoutAskingForTheEngine() {
        let store = iTermQuickLookSignInDomains.hoverPreviewDataStore(for: URL(string: "https://gist.github.com/a")!,
                                                                      signInDomains: signIns(["github.com"]),
                                                                      engine: {
            XCTFail("finding the engine may check the plugin, so it must not happen for unlisted hosts")
            return .browser
        })
        XCTAssertEqual(store, .throwaway)
    }

    // A listed host uses the store a force press preview would with the current engine.
    func testAListedHostUsesTheForcePressStore() {
        let list = signIns(["github.com"])
        XCTAssertEqual(store(for: "https://github.com/a", signIns: list, engine: .browser), .browserRegularUser)
        XCTAssertEqual(store(for: "https://github.com/a", signIns: list, engine: .legacy), .systemDefault)
        XCTAssertEqual(store(for: "https://github.com/a", signIns: signIns(["github.com"], allowsAllDomains: true), engine: .legacy),
                       .throwaway)
    }

    func testStores() {
        XCTAssertFalse(iTermQuickLookWebsiteDataStore.throwaway.makeStore().isPersistent)
        XCTAssertFalse(iTermQuickLookWebsiteDataStore.throwaway.isPersistent)
        // The legacy preview’s store, chosen explicitly rather than through the browser’s fallback.
        XCTAssertTrue(iTermQuickLookWebsiteDataStore.systemDefault.makeStore() === WKWebsiteDataStore.default())
        XCTAssertTrue(iTermQuickLookWebsiteDataStore.systemDefault.isPersistent)
        let browserStore = iTermQuickLookWebsiteDataStore.browserRegularUser.makeStore()
        XCTAssertTrue(browserStore.isPersistent)
        if #available(macOS 14, *) {
            XCTAssertEqual(browserStore.identifier, iTermBrowserEngineDefaults.regularUserStoreID)
        }
    }
}
