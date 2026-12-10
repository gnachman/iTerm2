//
//  AIDisallowedVisibilityTests.swift
//  iTerm2 ModernTests
//
//  Issue 13278: AI features stay out of sight when the generativeAIAllowed
//  advanced setting is off.
//

import XCTest
@testable import iTerm2SharedARC

final class AIDisallowedVisibilityTests: XCTestCase {
    private func item(_ identifier: String) -> NSMenuItem {
        let item = NSMenuItem(title: identifier, action: nil, keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier(identifier)
        return item
    }

    private func find(_ identifier: String, in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.identifier?.rawValue == identifier {
                return item
            }
            if let submenu = item.submenu, let hit = find(identifier, in: submenu) {
                return hit
            }
        }
        return nil
    }

    func testHidesAndRestoresAIItemsInSubmenus() {
        let main = NSMenu()
        let top = NSMenuItem()
        let edit = NSMenu()
        top.submenu = edit
        main.addItem(top)
        let before = NSMenuItem.separator()
        let after = NSMenuItem.separator()
        let engage = item(AIMenuItemVisibilityController.engageAIIdentifier)
        let explain = item(AIMenuItemVisibilityController.explainOutputIdentifier)
        let other = item("Snippets")
        [before, engage, explain, after, other].forEach { edit.addItem($0) }

        AIMenuItemVisibilityController.update(menu: main, allowed: false)
        XCTAssertEqual(edit.items.map(\.isHidden), [false, true, true, true, false])

        AIMenuItemVisibilityController.update(menu: main, allowed: true)
        XCTAssertEqual(edit.items.map(\.isHidden), [false, false, false, false, false])
    }

    // The items are found by identifier, so a rename in MainMenu.xib would silently break hiding.
    func testIdentifiersExistInMainMenu() throws {
        let menu = try XCTUnwrap(NSApp.mainMenu)
        for identifier in AIMenuItemVisibilityController.identifiers {
            XCTAssertNotNil(find(identifier, in: menu), identifier)
        }
    }

    func testTips() throws {
        let keys = try XCTUnwrap(iTermTipData.allTips() as? [String: Any]).keys.sorted()
        XCTAssertTrue(AITips.identifiers.isSubset(of: keys))
        XCTAssertEqual(AITips.tipKeys(from: keys, aiAllowed: true), keys)
        XCTAssertEqual(AITips.tipKeys(from: keys, aiAllowed: false),
                       keys.filter { !AITips.identifiers.contains($0) })
    }

    // Codecierge isn't offered or shown while AI is disallowed, but the user's choice to show it is
    // kept for when AI is allowed again.
    func testCodeciergeHiddenButStillConfigured() throws {
        let key = "ToolbeltTools"
        let defaults = iTermUserDefaults.userDefaults()
        let saved = defaults.object(forKey: key)
        defer { defaults.set(saved, forKey: key) }
        defaults.set([kNotesToolName, kCodeciergeToolName], forKey: key)

        func menuItemIsHidden(_ name: String) throws -> Bool {
            let menu = NSMenu()
            iTermToolbeltView.populateMenu(menu)
            return try XCTUnwrap(find("Toolbelt." + name, in: menu)).isHidden
        }

        try withAdvancedSetting("GenerativeAIAllowed", false) {
            XCTAssertFalse(iTermToolbeltView.shouldShowTool(kCodeciergeToolName, profileType: .terminal))
            XCTAssertTrue(iTermToolbeltView.shouldShowTool(kNotesToolName, profileType: .terminal))
            XCTAssertTrue(try menuItemIsHidden(kCodeciergeToolName))
            XCTAssertFalse(try menuItemIsHidden(kNotesToolName))
            XCTAssertEqual(iTermToolbeltView.configuredTools() as? [String], [kNotesToolName, kCodeciergeToolName])
        }
        try withAdvancedSetting("GenerativeAIAllowed", true) {
            XCTAssertTrue(iTermToolbeltView.shouldShowTool(kCodeciergeToolName, profileType: .terminal))
            XCTAssertFalse(try menuItemIsHidden(kCodeciergeToolName))
        }
    }

    // Buddy works without AI, so its tip isn't one of the AI tips.
    func testBuddyTipIsShownWhenAIDisallowed() {
        XCTAssertEqual(AITips.tipKeys(from: ["0129", "0142"], aiAllowed: false), ["0129"])
    }

    func testLastSeenTipSkipsDisallowedTips() {
        XCTAssertEqual(AITips.lastSeenTipKey(in: ["0001", "0002", "0142"], available: ["0001", "0002"]), "0002")
        XCTAssertEqual(AITips.lastSeenTipKey(in: ["0001", "0142"], available: ["0001", "0142"]), "0142")
        XCTAssertNil(AITips.lastSeenTipKey(in: ["0142"], available: ["0001"]))
        XCTAssertNil(AITips.lastSeenTipKey(in: [], available: ["0001"]))
    }

    // Going back from an AI tip that was showing when AI was disallowed works.
    func testPreviousTipFromDisallowedTip() {
        XCTAssertEqual(AITips.tipKey(before: "0117", in: ["0116", "0118"]), "0116")
        XCTAssertEqual(AITips.tipKey(before: "0118", in: ["0116", "0118"]), "0116")
        XCTAssertNil(AITips.tipKey(before: "0116", in: ["0116", "0118"]))
    }

    func testWorkgroupUpsellRequiresAI() {
        XCTAssertTrue(ClaudeCodeModeController.shouldOffer(aiAllowed: true, workgroupInstalled: false))
        XCTAssertFalse(ClaudeCodeModeController.shouldOffer(aiAllowed: false, workgroupInstalled: false))
        XCTAssertFalse(ClaudeCodeModeController.shouldOffer(aiAllowed: true, workgroupInstalled: true))
    }

    // While AI is disallowed the once-per-launch check isn't used up, so allowing AI later works
    // without a relaunch.
    func testHealthMonitorKeepsItsCheckWhileAIDisallowed() {
        let completed = iTermUserDefaults.claudeCodeIntegrationCompleted
        defer { iTermUserDefaults.claudeCodeIntegrationCompleted = completed }
        // With no completed integration an evaluation finishes without reading the disk.
        iTermUserDefaults.claudeCodeIntegrationCompleted = false

        var allowed = false
        let monitor = ClaudeIntegrationHealthMonitor(aiAllowedProvider: { allowed })
        monitor.evaluateAndPromptIfBroken(sessionGUIDs: ["a"])
        XCTAssertFalse(monitor.hasEvaluated)

        allowed = true
        monitor.evaluateAndPromptIfBroken(sessionGUIDs: ["a"])
        XCTAssertTrue(monitor.hasEvaluated)
    }

    // The one-time offer isn't made or used up while AI is disallowed.
    func testBrowserNavigationOfferIsKeptWhileAIDisallowed() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let saved = iTermUserDefaults.claudeCodeBrowserNavigationOffered
        defer { iTermUserDefaults.claudeCodeBrowserNavigationOffered = saved }
        iTermUserDefaults.claudeCodeBrowserNavigationOffered = false
        XCTAssertFalse(ClaudeCodeBrowserNavigation.offeredThisLaunch)

        withAdvancedSetting("GenerativeAIAllowed", false) {
            ClaudeCodeBrowserNavigation.offerIfNeeded(in: session)
        }
        XCTAssertFalse(ClaudeCodeBrowserNavigation.offeredThisLaunch)
        XCTAssertFalse(iTermUserDefaults.claudeCodeBrowserNavigationOffered)
    }

    // An offer that was showing when AI was disallowed goes away without counting as an answer.
    func testBrowserNavigationOfferIsWithdrawnAndCanBeMadeAgain() throws {
        // Nothing is offered if the workgroup already shows pages in a browser.
        try XCTSkipUnless(ClaudeCodeBrowserNavigation.target == nil)
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.view = SessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let saved = iTermUserDefaults.claudeCodeBrowserNavigationOffered
        defer { iTermUserDefaults.claudeCodeBrowserNavigationOffered = saved }
        iTermUserDefaults.claudeCodeBrowserNavigationOffered = false

        withAdvancedSetting("GenerativeAIAllowed", true) {
            ClaudeCodeBrowserNavigation.offerIfNeeded(in: session)
        }
        let identifier = "ClaudeCodeBrowserNavigationOffer"
        XCTAssertTrue(session.hasAnnouncement(withIdentifier: identifier))

        ClaudeCodeBrowserNavigation.withdrawOfferUntilAIAllowed()
        XCTAssertFalse(session.hasAnnouncement(withIdentifier: identifier))
        XCTAssertFalse(ClaudeCodeBrowserNavigation.offeredThisLaunch)
        XCTAssertFalse(iTermUserDefaults.claudeCodeBrowserNavigationOffered)
    }

    func testClaudeWatcherWithdrawsOfferWithoutAnsweringIt() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.view = SessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        var answered = false
        session.naggingController.offerClaudeCodeStatusTool { _ in answered = true }
        XCTAssertTrue(session.hasAnnouncement(withIdentifier: "ClaudeCodeStatusTool"))

        ClaudeWatcher.withdrawOffers()
        XCTAssertFalse(session.hasAnnouncement(withIdentifier: "ClaudeCodeStatusTool"))
        XCTAssertFalse(answered)
    }

    func testClaudeWatcherOffersOnlyWhenAIAllowed() throws {
        var allowed = false
        var offered = Set<String>()
        let watcher = try XCTUnwrap(ClaudeWatcher(threshold: 1,
                                                  seedFromJobMonitor: false,
                                                  bypassEnabledCheck: true,
                                                  sessionExitedProvider: { _ in false },
                                                  offerOverride: { offered.insert($0) },
                                                  aiAllowedProvider: { allowed }))
        let post = {
            NotificationCenter.default.post(name: GlobalJobMonitor.didChangeNotification,
                                            object: nil,
                                            userInfo: [GlobalJobMonitor.jobNameKey: "claude",
                                                       GlobalJobMonitor.sessionGUIDsKey: Set(["a"])])
        }
        withExtendedLifetime(watcher) {
            post()
            XCTAssertEqual(offered, [])
            allowed = true
            post()
            XCTAssertEqual(offered, ["a"])
        }
    }

    // The companion setup wizard skips the choice between AI and terminal-only setup, and the AI
    // setup screen, rather than showing a disabled AI option.
    @MainActor
    func testCompanionWizardSkipsAIScreensWhenAIDisallowed() throws {
        typealias Wizard = CompanionWizardWindowController
        for screen in [Wizard.Screen.chooseMode, .fullSetup] {
            XCTAssertEqual(Wizard.screen(for: screen, aiAllowed: false), .companionOnly)
        }
        for screen in [Wizard.Screen.companionOnly, .phoneApp, .showCode, .sasEntry, .paired] {
            XCTAssertEqual(Wizard.screen(for: screen, aiAllowed: false), screen)
        }
        for screen in [Wizard.Screen.chooseMode, .fullSetup, .companionOnly, .phoneApp] {
            XCTAssertEqual(Wizard.screen(for: screen, aiAllowed: true), screen)
        }
    }

    @MainActor
    func testCompanionWizardShowsNoAIText() throws {
        func text(in view: NSView) -> [String] {
            let own = (view as? NSButton)?.title ?? (view as? NSTextField)?.stringValue
            return [own].compactMap { $0 } + view.subviews.flatMap { text(in: $0) }
        }
        func mentionsAI(_ string: String) -> Bool {
            return string.range(of: "\\bAI\\b", options: .regularExpression) != nil
        }
        let wizard = CompanionWizardWindowController()
        let window = try XCTUnwrap(wizard.window)
        let contentView = try XCTUnwrap(window.contentView)
        defer { window.close() }

        withAdvancedSetting("GenerativeAIAllowed", true) {
            wizard.show(startingAt: .chooseMode)
            XCTAssertEqual(wizard.currentScreen, .chooseMode)
            XCTAssertTrue(text(in: contentView).contains(where: mentionsAI))
        }
        // An AI screen that is showing goes away when AI is disallowed.
        for screen in [CompanionWizardWindowController.Screen.chooseMode, .fullSetup] {
            window.close()
            withAdvancedSetting("GenerativeAIAllowed", true) {
                wizard.show(startingAt: screen)
                XCTAssertEqual(wizard.currentScreen, screen)
            }
            withAdvancedSetting("GenerativeAIAllowed", false) {
                wizard.leaveAIScreenIfShowing()
                XCTAssertEqual(wizard.currentScreen, .companionOnly)
            }
        }
        window.close()
        withAdvancedSetting("GenerativeAIAllowed", true) {
            wizard.show(startingAt: .chooseMode)
        }
        // Choosing the menu item again after AI was disallowed leaves the AI screen.
        withAdvancedSetting("GenerativeAIAllowed", false) {
            wizard.show(startingAt: .chooseMode)
            XCTAssertEqual(wizard.currentScreen, .companionOnly)
            XCTAssertFalse(text(in: contentView).isEmpty)
            XCTAssertEqual(text(in: contentView).filter(mentionsAI), [])
        }
    }

    @MainActor
    func testCompanionPairingWindowMentionsAIOnlyWhenAllowed() {
        typealias Window = CompanionPairingWindowController
        XCTAssertEqual(Window.aiAdvisorySuffix(aiAllowed: false, aiAvailable: false), "")
        XCTAssertNotEqual(Window.aiAdvisorySuffix(aiAllowed: true, aiAvailable: false), "")
        XCTAssertEqual(Window.aiAdvisorySuffix(aiAllowed: true, aiAvailable: true), "")
    }

    // An inline chat goes away while AI is disallowed and comes back when it is allowed again.
    func testInlineChatIsHiddenWhileAIDisallowed() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.inlineChatID = "chat"
        session.inlineChatVisible = true

        withAdvancedSetting("GenerativeAIAllowed", true) {
            XCTAssertTrue(session.inlineChatEffectivelyVisible)
        }
        withAdvancedSetting("GenerativeAIAllowed", false) {
            XCTAssertFalse(session.inlineChatEffectivelyVisible)
            // This is saved in arrangements, so it must not change.
            XCTAssertTrue(session.inlineChatVisible)
        }
        withAdvancedSetting("GenerativeAIAllowed", true) {
            XCTAssertTrue(session.inlineChatEffectivelyVisible)
            session.inlineChatVisible = false
            XCTAssertFalse(session.inlineChatEffectivelyVisible)
        }
    }
}
