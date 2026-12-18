//
//  iTermBrowserLocalPageManager.swift
//  iTerm2
//
//  Created by George Nachman on 6/22/25.
//

import Foundation
@preconcurrency import WebKit

// MARK: - Page Handler Protocol

@MainActor
protocol iTermBrowserPageHandler {
    func start(urlSchemeTask: WKURLSchemeTask, url: URL)
    func injectJavaScript(into webView: iTermBrowserWebView)
    func resetState()
}

// MARK: - Page Context


private struct iTermBrowserPageContext {
    let handler: any iTermBrowserPageHandler
    var messageHandlerRegistered: Bool
    let requiresMessageHandler: Bool
    
    init(handler: any iTermBrowserPageHandler, requiresMessageHandler: Bool) {
        self.handler = handler
        self.messageHandlerRegistered = false
        self.requiresMessageHandler = requiresMessageHandler
    }
}

// MARK: - Local Page Manager Delegate

@MainActor
protocol iTermBrowserLocalPageManagerDelegate: AnyObject {
    func localPageManagerDidUpdateAdblockSettings(_ manager: iTermBrowserLocalPageManager)
    func localPageManagerDidRequestAdblockUpdate(_ manager: iTermBrowserLocalPageManager)
    func localPageManagerDidNavigateToURL(_ manager: iTermBrowserLocalPageManager, url: String)
    func localPageManagerWebView(_ manager: iTermBrowserLocalPageManager) -> iTermBrowserWebView?
    func localPageManagerExtensionManager(_ manager: iTermBrowserLocalPageManager) -> iTermBrowserExtensionManagerProtocol?
    func localPageManagerOpenPasswordManager(_ manager: iTermBrowserLocalPageManager)
    
    // Onboarding delegate methods
    func localPageManagerOnboardingEnableAdBlocker(_ manager: iTermBrowserLocalPageManager)
    func localPageManagerOnboardingEnableInstantReplay(_ manager: iTermBrowserLocalPageManager)
    func localPageManagerOnboardingCreateBrowserProfile(_ manager: iTermBrowserLocalPageManager) -> String?
    func localPageManagerOnboardingSwitchToProfile(_ manager: iTermBrowserLocalPageManager, guid: String)
    func localPageManagerOnboardingCheckBrowserProfileExists(_ manager: iTermBrowserLocalPageManager) -> Bool
    func localPageManagerOnboardingFindBrowserProfileGuid(_ manager: iTermBrowserLocalPageManager) -> String?
    func localPageManagerOnboardingGetSettings(_ manager: iTermBrowserLocalPageManager) -> iTermBrowserOnboardingSettings
}

// MARK: - Local Page Manager

struct iTermBrowserSchemes {
    static let about = "iterm2-about"
    static let ssh = "iterm2-ssh"
    static let file = "iterm2-file"

    static var allSchemes: [String] { [about, ssh, file] }
}

@MainActor
class iTermBrowserLocalPageManager: NSObject {
    weak var delegate: iTermBrowserLocalPageManagerDelegate?
    private var activePageContexts: [String: iTermBrowserPageContext] = [:]
    private let historyController: iTermBrowserHistoryController
    private let user: iTermBrowserUser
    private lazy var welcomeHandler: iTermBrowserWelcomePageHandler? = {
        iTermBrowserWelcomePageHandler(user: user)
    }()
    private lazy var onboardingHandler: iTermBrowserOnboardingHandler? = {
        iTermBrowserOnboardingHandler(user: user)
    }()
    // Kept for the manager's lifetime rather than per page context: the source
    // HTML is stored here before navigating to iterm2-about:source, and
    // decidePolicyFor drops all page contexts before the scheme handler runs.
    private let sourceHandler = iTermBrowserSourceHandler()

    init(user: iTermBrowserUser,
         historyController: iTermBrowserHistoryController) {
        self.user = user
        self.historyController = historyController
        super.init()
    }
    
    // MARK: - Public API
    
    /// Prepare page context for navigation to a local page
    func prepareForNavigation(to url: URL) {
        guard let scheme = url.scheme, scheme == iTermBrowserSchemes.about else {
            return
        }

        let urlString = url.absoluteString
        setupPageContext(for: urlString)
    }
    
    /// Handle URL scheme task for local pages
    func handleURLSchemeTask(_ urlSchemeTask: WKURLSchemeTask, url: URL) -> Bool {
        guard let scheme = url.scheme else {
            return false
        }

        // Handle iterm2-file:// URLs
        if scheme == iTermBrowserSchemes.file {
            let handler = iTermBrowserFileHandler()
            handler.start(urlSchemeTask: urlSchemeTask, url: url)
            return true
        }

        // Handle iterm2-about: URLs
        guard scheme == iTermBrowserSchemes.about else {
            return false
        }

        let urlString = url.absoluteString
        setupPageContext(for: urlString)

        guard let context = activePageContexts[urlString] else {
            urlSchemeTask.didFailWithError(NSError(domain: "iTermBrowserLocalPageManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Unknown \(iTermBrowserSchemes.about) URL"]))
            return true
        }

        context.handler.start(urlSchemeTask: urlSchemeTask, url: url)

        return true
    }
    
    /// Setup message handlers for current page
    func setupMessageHandlers(for webView: iTermBrowserWebView, currentURL: String?) {
        guard let currentURL = currentURL else { return }
        
        // Setup context for current page if needed
        setupPageContext(for: currentURL)
        
        // Message handler registration will be done by the browser manager
    }
    
    /// Handle JavaScript message from local page
    func handleMessage(_ message: WKScriptMessage, webView: iTermBrowserWebView, currentURL: URL?) -> Bool {
        guard let messageDict = message.body as? [String: Any],
              let currentURL = currentURL else {
            return false
        }
        
        // Route message based on URL (message.name is now the URL)
        let messageURL = message.name
        
        // Verify the message is coming from the expected page
        guard currentURL.absoluteString == messageURL,
              let webViewURL = webView.url?.absoluteString,
              webViewURL == messageURL else {
            RLog("Message from wrong URL: webView=\(redacted: webView.url?.absoluteString ?? "nil", or: webView.url?.it_redactedDescription ?? "nil"), currentURL=\(redacted: currentURL.absoluteString, or: currentURL.it_redactedDescription), message=\(redacted: messageURL, or: "[url]")")
            return false
        }
        
        guard let context = activePageContexts[messageURL] else {
            RLog("No active context for message URL: \(redacted: messageURL, or: "[url]")")
            return false
        }
        
        return handleMessageForContext(context, messageURL: messageURL, messageDict: messageDict, message: message, webView: webView)
    }
    
    /// Reset state for all active handlers
    func resetAllHandlerState() {
        for context in activePageContexts.values {
            context.handler.resetState()
        }
        // The source handler may not be in activePageContexts.
        sourceHandler.resetState()
    }
    
    /// Show error page
    func showErrorPage(for error: Error, failedURL: URL?, webView: iTermBrowserWebView) {
        let urlString = iTermBrowserErrorHandler.errorURL.absoluteString
        setupPageContext(for: urlString)
        
        guard let context = activePageContexts[urlString],
              let errorHandler = context.handler as? iTermBrowserErrorHandler else {
            return
        }
        
        let errorHTML = errorHandler.generateErrorPageHTML(for: error, failedURL: failedURL)
        errorHandler.setPendingErrorHTML(errorHTML)
        
        // Navigate to iterm2-about:error which our custom URL scheme handler will serve
        webView.load(URLRequest(url: iTermBrowserErrorHandler.errorURL))
    }

    func showFilePage(for path: String, webView: iTermBrowserWebView) {
        // Navigate to iterm2-file:// URL with the file path
        guard let fileURL = URL(string: "\(iTermBrowserSchemes.file)://\(path)") else {
            showErrorPage(for: iTermError(String(localized: "BrowserLocalPageManager.InvalidFilePath", defaultValue: "Invalid file path: \(path)", comment: "Error shown when a local file path is invalid")),
                          failedURL: URL(fileURLWithPath: path),
                          webView: webView)
            return
        }

        webView.load(URLRequest(url: fileURL))
    }

    /// Show source page
    func showSourcePage(htmlSource: String, url: URL, webView: iTermBrowserWebView) {
        // Generate the formatted source page HTML
        let sourceHTML = sourceHandler.generateSourcePageHTML(for: htmlSource, url: url)
        
        // Store the source HTML to serve when iterm2-about:source is requested
        sourceHandler.setPendingSourceHTML(sourceHTML)
        
        // Navigate to iterm2-about:source which our custom URL scheme handler will serve
        webView.load(URLRequest(url: iTermBrowserSourceHandler.sourceURL))
    }
    
    /// Forget source stored by showSourcePage that hasn't been served yet.
    func clearPendingSource() {
        sourceHandler.clearPendingSource()
    }

    /// Notify settings page of adblock update
    func notifySettingsPageOfAdblockUpdate(success: Bool, error: String?, webView: iTermBrowserWebView) {
        let urlString = iTermBrowserSettingsHandler.settingsURL.absoluteString
        if let context = activePageContexts[urlString],
           let settingsHandler = context.handler as? iTermBrowserSettingsHandler {
            if success {
                settingsHandler.showAdblockUpdateSuccess(in: webView)
            } else if let error = error {
                settingsHandler.showAdblockUpdateError(error, in: webView)
            }
        }
    }
    
    /// Check if message handler should be registered for URL
    func shouldRegisterMessageHandler(for urlString: String) -> Bool {
        guard let context = activePageContexts[urlString] else { return false }
        return context.requiresMessageHandler && !context.messageHandlerRegistered
    }

    func unregisterAllMessageHandlers(webView: iTermBrowserWebView, except: URL?) {
        for url in activePageContexts.keys {
            if url == except?.absoluteString {
                continue
            }
            if activePageContexts[url]?.messageHandlerRegistered == true {
                webView.configuration.userContentController.removeScriptMessageHandler(forName: url)
            }
        }
        let saved: iTermBrowserPageContext? = if let except {
            activePageContexts[except.absoluteString]
        } else {
            nil
        }
        activePageContexts.removeAll()
        if let saved, let except {
            activePageContexts[except.absoluteString] = saved
        }
    }

    /// Mark message handler as registered for URL
    func markMessageHandlerRegistered(for urlString: String) {
        guard var context = activePageContexts[urlString] else { return }
        context.messageHandlerRegistered = true
        activePageContexts[urlString] = context
    }
    
    /// Inject JavaScript for URL
    func injectJavaScript(for urlString: String, webView: iTermBrowserWebView) {
        guard let context = activePageContexts[urlString] else { return }
        context.handler.injectJavaScript(into: webView)
    }
}

// MARK: - Private Implementation

@MainActor
private extension iTermBrowserLocalPageManager {
    
    func setupPageContext(for urlString: String) {
        guard activePageContexts[urlString] == nil else { return }
        
        let context: iTermBrowserPageContext?
        
        switch urlString {
        case iTermBrowserSettingsHandler.settingsURL.absoluteString:
            let handler = iTermBrowserSettingsHandler(user: user)
            handler.delegate = self
            // Set up extension manager delegate for automatic refresh
            if let extensionManager = delegate?.localPageManagerExtensionManager(self) {
                extensionManager.delegate = handler
            }
            context = iTermBrowserPageContext(handler: handler, requiresMessageHandler: true)
            
        case iTermBrowserHistoryViewHandler.historyURL.absoluteString:
            let handler = iTermBrowserHistoryViewHandler(user: user,
                                                         historyController: historyController)
            handler.delegate = self
            context = iTermBrowserPageContext(handler: handler, requiresMessageHandler: true)
            
        case iTermBrowserBookmarkViewHandler.bookmarksURL.absoluteString:
            let handler = iTermBrowserBookmarkViewHandler(user: user)
            handler.delegate = self
            context = iTermBrowserPageContext(handler: handler, requiresMessageHandler: true)
            
        case iTermBrowserPermissionsViewHandler.permissionsURL.absoluteString:
            let handler = iTermBrowserPermissionsViewHandler(user: user)
            handler.delegate = self
            context = iTermBrowserPageContext(handler: handler, requiresMessageHandler: true)
            
        case iTermBrowserErrorHandler.errorURL.absoluteString:
            context = iTermBrowserPageContext(handler: iTermBrowserErrorHandler(), requiresMessageHandler: false)
            
        case iTermBrowserSourceHandler.sourceURL.absoluteString:
            context = iTermBrowserPageContext(handler: sourceHandler, requiresMessageHandler: false)
            
        case iTermBrowserOnboardingHandler.setupURL.absoluteString,
             iTermBrowserOnboardingHandler.profileURL.absoluteString:
            guard let handler = onboardingHandler else {
                context = nil
                break
            }
            handler.delegate = self
            context = iTermBrowserPageContext(handler: handler, requiresMessageHandler: true)

        case iTermBrowserWelcomePageHandler.welcomeURL.absoluteString:
            guard let handler = welcomeHandler else {
                RLog("Failed to create welcome page handler")
                context = nil
                break
            }
            handler.delegate = self
            context = iTermBrowserPageContext(handler: handler, requiresMessageHandler: true)

        default:
            // Check if this is a registered static page
            if let staticConfig = iTermBrowserStaticPageRegistry.shared.getConfig(for: urlString) {
                let handler = iTermBrowserStaticPageHandler(config: staticConfig)
                context = iTermBrowserPageContext(handler: handler, requiresMessageHandler: false)
            } else {
                context = nil
            }
        }
        
        if let context = context {
            activePageContexts[urlString] = context
        }
    }
    
    
    func handleMessageForContext(_ context: iTermBrowserPageContext, messageURL: String, messageDict: [String: Any], message: WKScriptMessage, webView: iTermBrowserWebView) -> Bool {
        switch messageURL {
        case iTermBrowserSettingsHandler.settingsURL.absoluteString:
            if let settingsHandler = context.handler as? iTermBrowserSettingsHandler {
                settingsHandler.handleSettingsMessage(messageDict, webView: webView)
                return true
            }
            
        case iTermBrowserHistoryViewHandler.historyURL.absoluteString:
            if let historyHandler = context.handler as? iTermBrowserHistoryViewHandler,
               let webView = message.webView as? iTermBrowserWebView {
                DLog("Received history message, forwarding to handler")
                Task { @MainActor in
                    await historyHandler.handleHistoryMessage(messageDict, webView: webView)
                }
                return true
            }
            
        case iTermBrowserBookmarkViewHandler.bookmarksURL.absoluteString:
            if let bookmarkHandler = context.handler as? iTermBrowserBookmarkViewHandler,
               let webView = message.webView as? iTermBrowserWebView {
                DLog("Received bookmark message, forwarding to handler")
                Task { @MainActor in
                    await bookmarkHandler.handleBookmarkMessage(messageDict, webView: webView)
                }
                return true
            }
            
        case iTermBrowserPermissionsViewHandler.permissionsURL.absoluteString:
            if let permissionsHandler = context.handler as? iTermBrowserPermissionsViewHandler,
               let webView = message.webView as? iTermBrowserWebView {
                DLog("Received permissions message, forwarding to handler")
                Task { @MainActor in
                    await permissionsHandler.handlePermissionMessage(messageDict, webView: webView)
                }
                return true
            }
            
        case iTermBrowserOnboardingHandler.setupURL.absoluteString,
             iTermBrowserOnboardingHandler.profileURL.absoluteString:
            if let onboardingHandler = context.handler as? iTermBrowserOnboardingHandler {
                DLog("Received onboarding message, forwarding to handler")
                onboardingHandler.handleOnboardingMessage(messageDict, webView: webView)
                return true
            }
            
        case iTermBrowserWelcomePageHandler.welcomeURL.absoluteString:
            if let welcomeHandler = context.handler as? iTermBrowserWelcomePageHandler,
               let webView = message.webView as? iTermBrowserWebView {
                DLog("Received welcome message, forwarding to handler")
                Task { @MainActor in
                    await welcomeHandler.handleWelcomeMessage(messageDict, webView: webView)
                }
                return true
            }
            
        default:
            DLog("Unknown message URL: \(messageURL)")
        }
        
        return false
    }
}


// MARK: - Handler Delegates

@MainActor
extension iTermBrowserLocalPageManager: iTermBrowserSettingsHandlerDelegate {
    func settingsHandlerDidUpdateAdblockSettings(_ handler: iTermBrowserSettingsHandler) {
        delegate?.localPageManagerDidUpdateAdblockSettings(self)
    }
    
    func settingsHandlerDidRequestAdblockUpdate(_ handler: iTermBrowserSettingsHandler) {
        delegate?.localPageManagerDidRequestAdblockUpdate(self)
    }
    
    func settingsHandlerWebView(_ handler: iTermBrowserSettingsHandler) -> iTermBrowserWebView? {
        return delegate?.localPageManagerWebView(self)
    }
    
    func settingsHandlerExtensionManager(_ handler: iTermBrowserSettingsHandler) -> iTermBrowserExtensionManagerProtocol? {
        return delegate?.localPageManagerExtensionManager(self)
    }

    func settingsHandlerOpenPasswordManager(_ handler: iTermBrowserSettingsHandler) {
        delegate?.localPageManagerOpenPasswordManager(self)
    }
}

@MainActor
extension iTermBrowserLocalPageManager: iTermBrowserHistoryViewHandlerDelegate {
    func historyViewHandlerDidNavigateToURL(_ handler: iTermBrowserHistoryViewHandler, url: String) {
        delegate?.localPageManagerDidNavigateToURL(self, url: url)
    }
}

@MainActor
extension iTermBrowserLocalPageManager: iTermBrowserBookmarkViewHandlerDelegate {
    func bookmarkViewHandlerDidNavigateToURL(_ handler: iTermBrowserBookmarkViewHandler, url: String) {
        delegate?.localPageManagerDidNavigateToURL(self, url: url)
    }
}

@MainActor
extension iTermBrowserLocalPageManager: iTermBrowserPermissionsViewHandlerDelegate {
    func permissionsViewHandlerDidRevokeAllPermissions(_ handler: iTermBrowserPermissionsViewHandler, for origin: String) {
        // Notify the browser controller that permissions have been revoked
        // This allows the browser to update any cached permission state
        RLog("All permissions revoked for origin: \(redacted: origin, or: "[origin]")")
    }
}

@MainActor
extension iTermBrowserLocalPageManager: iTermBrowserWelcomePageHandlerDelegate {
    func welcomePageHandlerDidNavigateToURL(_ handler: iTermBrowserWelcomePageHandler, url: String) {
        delegate?.localPageManagerDidNavigateToURL(self, url: url)
    }
}

@MainActor
extension iTermBrowserLocalPageManager: iTermBrowserOnboardingHandlerDelegate {
    func onboardingHandlerEnableAdBlocker(_ handler: iTermBrowserOnboardingHandler) {
        delegate?.localPageManagerOnboardingEnableAdBlocker(self)
    }
    
    func onboardingHandlerEnableInstantReplay(_ handler: iTermBrowserOnboardingHandler) {
        delegate?.localPageManagerOnboardingEnableInstantReplay(self)
    }
    
    func onboardingHandlerCreateBrowserProfile(_ handler: iTermBrowserOnboardingHandler) -> String? {
        return delegate?.localPageManagerOnboardingCreateBrowserProfile(self)
    }
    
    func onboardingHandlerSwitchToProfile(_ handler: iTermBrowserOnboardingHandler, guid: String) {
        delegate?.localPageManagerOnboardingSwitchToProfile(self, guid: guid)
    }
    
    func onboardingHandlerCheckBrowserProfileExists(_ handler: iTermBrowserOnboardingHandler) -> Bool {
        return delegate?.localPageManagerOnboardingCheckBrowserProfileExists(self) ?? false
    }
    
    func onboardingHandlerFindBrowserProfileGuid(_ handler: iTermBrowserOnboardingHandler) -> String? {
        return delegate?.localPageManagerOnboardingFindBrowserProfileGuid(self)
    }
    
    func onboardingHandlerGetSettings(_ handler: iTermBrowserOnboardingHandler) -> iTermBrowserOnboardingSettings {
        return delegate?.localPageManagerOnboardingGetSettings(self) ?? iTermBrowserOnboardingSettings(adBlockerEnabled: false, instantReplayEnabled: false)
    }
}
