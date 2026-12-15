//
//  AIMenuItemVisibilityController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/9/26.
//

import AppKit

// Hides the main menu's AI items and the toolbelt's Codecierge tool while the generativeAIAllowed
// advanced setting is off. When it is turned off, also withdraws offers to set up Claude Code and
// closes the AI chat window and any sheet asking for an API key. Inline chats hide themselves (PTYSession.inlineChatEffectivelyVisible).
// Issue 13278.
//
// This isn't done in validateMenuItem: because most of these items go to the first responder, so
// nothing validates them when no terminal window is open. The Claude Code integration's items have
// rules of their own, applied where they are validated (ClaudeCodeIntegrationMenuController).
@objc(iTermAIMenuItemVisibilityController)
final class AIMenuItemVisibilityController: NSObject {
    @objc static let shared = AIMenuItemVisibilityController()

    static let engageAIIdentifier = "Engage Artificial Intelligence"
    static let explainOutputIdentifier = "Explain Output with AI"
    static let identifiers: Set<String> = [
        engageAIIdentifier,
        explainOutputIdentifier,
        "Show Inline Chat",
        "Open AI Chat",
        "AI Chats",
        "Toolbelt." + kCodeciergeToolName
    ]

    private var started = false
    private var lastAllowed: Bool?

    private override init() {
        super.init()
    }

    // Must be called on the main thread.
    @objc func start() {
        guard !started else {
            return
        }
        started = true
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(advancedSettingsDidChange(_:)),
                                               name: NSNotification.Name(iTermAdvancedSettingsDidChange),
                                               object: nil)
        update()
    }

    @objc private func advancedSettingsDidChange(_ notification: Notification) {
        // This is posted synchronously by whoever changed the user default.
        DispatchQueue.main.async { [weak self] in
            self?.update()
        }
    }

    private func update() {
        guard let menu = NSApp.mainMenu else {
            DLog("No main menu")
            return
        }
        let allowed = iTermAdvancedSettingsModel.generativeAIAllowed()
        DLog("generativeAIAllowed=\(allowed)")
        Self.update(menu: menu, allowed: allowed)
        if let lastAllowed, lastAllowed != allowed {
            // Add or remove Codecierge in toolbelts that already exist.
            for terminal in iTermController.sharedInstance()?.terminals() ?? [] {
                terminal.refreshTools()
            }
            if !allowed {
                // All in one go, so that dismissing a visible offer doesn't reveal a queued one.
                ClaudeWatcher.withdrawOffers()
                ClaudeCodeModeController.instance.withdrawOffers()
                ClaudeCodeBrowserNavigation.withdrawOfferUntilAIAllowed()
                AITermControllerRegistrationHelper.instance.cancelRegistrationSheets()
                ChatWindowController.closeWindowBecauseAIIsDisallowed()
            }
        }
        lastAllowed = allowed
    }

    // Whether the toolbelt may show the tool named `name`.
    @objc(toolIsAllowed:)
    static func toolIsAllowed(_ name: String) -> Bool {
        return name != kCodeciergeToolName || iTermAdvancedSettingsModel.generativeAIAllowed()
    }

    static func update(menu: NSMenu, allowed: Bool) {
        let items = menu.items
        for (i, item) in items.enumerated() {
            if let submenu = item.submenu {
                update(menu: submenu, allowed: allowed)
            }
            guard let identifier = item.identifier?.rawValue, identifiers.contains(identifier) else {
                continue
            }
            item.isHidden = !allowed
            // Engage Artificial Intelligence and Explain Output are a section to themselves. Hide
            // its trailing separator too so there aren't two in a row.
            if identifier == explainOutputIdentifier, i + 1 < items.count, items[i + 1].isSeparatorItem {
                items[i + 1].isHidden = !allowed
            }
        }
    }
}
