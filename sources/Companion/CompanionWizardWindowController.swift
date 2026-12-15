//
//  CompanionWizardWindowController.swift
//  iTerm2
//
//  The first-run onboarding wizard for pairing a companion device. It replaces
//  the scavenger hunt of installing two plugins, granting two consents, and
//  finding the phone app with a single guided flow: install (download both
//  plugins, grant both consents in one password prompt), then phone-app install,
//  show the pairing code, confirm the SAS, and finish on a live status screen.
//  Only first-time users see it; CompanionOnboardingRouter sends everyone else to
//  the plain CompanionPairingWindowController. The actual pairing (QR, handshake,
//  SAS, relay status) is all CompanionPairingController, reached through the same
//  callbacks the plain window uses, so this controller is just presentation.
//  Layout uses explicit frames (no auto layout).
//

import AppKit
import CompanionProtocol

@MainActor
@objc(iTermCompanionWizardWindowController)
final class CompanionWizardWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, NSMenuItemValidation {
    @objc static let shared = CompanionWizardWindowController()

    /// The wizard's steps. The router picks the starting step from how much setup
    /// is already done; transitions from there are driven by the buttons and the
    /// pairing controller's callbacks.
    enum Screen: Equatable {
        case chooseMode     // 1.0: pick AI features vs terminal-viewing-only
        case fullSetup      // 1.1: install both plugins + grant both consents
        case companionOnly  // 1.2: install the companion plugin + grant its consent
        case phoneApp       // 2: install iTerm2 Buddy on the phone
        case showCode       // 3: authenticate, then show the pairing QR
        case sasEntry       // 4: confirm the 6-digit code the phone shows
        case paired         // 5: paired, with live connection status
    }

    private static let contentWidth: CGFloat = 460
    private static let contentHeight: CGFloat = 560

    private let controller = CompanionPairingController.shared
    private(set) var currentScreen: Screen = .fullSetup
    private var screenView: NSView?
    // How the full-setup screen handles AI credentials, decided when that
    // screen is built so Install acts on what the user was shown.
    private var aiMode: CompanionWizardAIMode = .keyEntry

    // Controls whose state outlives a single action, rebuilt with each screen.
    private weak var activeStatusLabel: NSTextField?
    private weak var apiKeyField: NSSecureTextField?
    private weak var providerPopup: NSPopUpButton?
    private weak var apiKeyHelpButton: NSButton?
    private weak var installButton: NSButton?
    private weak var installSpinner: NSProgressIndicator?
    private weak var showCodeButton: NSButton?
    private weak var qrImageView: NSImageView?
    private weak var sasField: NSTextField?
    private weak var sasVerifyButton: NSButton?
    private weak var checkmarkImageView: NSImageView?
    private weak var pairedInstructionsLabel: NSTextField?

    private var relayStatusTimer: Timer?
    // The in-flight install (download + consent + persist). Held so it can be
    // cancelled if the user closes the wizard mid-install.
    private(set) var installTask: Task<Void, Never>?
    // Install's side effects. Tests replace this with fakes.
    var setupSteps = CompanionWizardSetupSteps.live

    @objc init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0,
                                                width: Self.contentWidth,
                                                height: Self.contentHeight),
                            styleMask: [.titled, .closable],
                            backing: .buffered,
                            defer: false)
        panel.isFloatingPanel = true
        panel.title = String(localized: "Companion.WindowTitle",
                             defaultValue: "Set Up a Companion Device",
                             comment: "Title of the companion device setup wizard window")
        super.init(window: panel)
        panel.delegate = self
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(advancedSettingsDidChange(_:)),
                                               name: NSNotification.Name(iTermAdvancedSettingsDidChange),
                                               object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        it_fatalError("CompanionWizardWindowController does not support coder initialization")
    }

    /// Show the wizard starting at the given screen and wire up the pairing
    /// controller's callbacks.
    func show(startingAt screen: Screen) {
        // Never re-drive a wizard that is already open. Re-routing here (e.g. the
        // user clicks the menu again while a QR is shown or a handshake is in
        // progress) would jump the window back to an earlier screen and abandon
        // the live pairing the controller is still running. Just surface it.
        if window?.isVisible == true {
            leaveAIScreenIfDisallowed()
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        installCallbacks()
        showWindow(nil)
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        goTo(screen)
    }

    // MARK: Navigation

    /// The screen to show in place of `screen`. While AI is disallowed (the
    /// generativeAIAllowed advanced setting) nothing in the wizard mentions AI:
    /// there is no choice of mode to make, so go straight to the companion-only
    /// install.
    static func screen(for screen: Screen, aiAllowed: Bool) -> Screen {
        switch screen {
        case .chooseMode, .fullSetup:
            return aiAllowed ? screen : .companionOnly
        case .companionOnly, .phoneApp, .showCode, .sasEntry, .paired:
            return screen
        }
    }

    /// If AI was disallowed while a screen about AI was showing, replace it.
    /// Returns whether it did.
    @discardableResult
    private func leaveAIScreenIfDisallowed() -> Bool {
        let allowedScreen = Self.screen(for: currentScreen,
                                        aiAllowed: iTermAdvancedSettingsModel.generativeAIAllowed())
        guard allowedScreen != currentScreen else {
            return false
        }
        DLog("Companion wizard: AI is disallowed; leaving \(currentScreen)")
        // Setup with AI may be under way. Stop it; the runner undoes what it did.
        installTask?.cancel()
        installTask = nil
        goTo(allowedScreen)
        return true
    }

    // Posted synchronously, on whatever thread changed the user default.
    @objc nonisolated private func advancedSettingsDidChange(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.leaveAIScreenIfShowing()
        }
    }

    // Internal rather than private for tests.
    func leaveAIScreenIfShowing() {
        guard window?.isVisible == true else { return }
        leaveAIScreenIfDisallowed()
    }

    private func goTo(_ requestedScreen: Screen) {
        let screen = Self.screen(for: requestedScreen,
                                 aiAllowed: iTermAdvancedSettingsModel.generativeAIAllowed())
        // Always tear down any running relay-status timer first. buildPairedScreen
        // schedules a fresh one, so even a .paired -> .paired transition (a phone
        // reconnect re-firing onPaired) must not orphan the previous timer.
        relayStatusTimer?.invalidate()
        relayStatusTimer = nil
        currentScreen = screen
        // Clear the per-screen control references; the builder repopulates the
        // ones its screen uses.
        activeStatusLabel = nil
        apiKeyField = nil
        providerPopup = nil
        installButton = nil
        installSpinner = nil
        showCodeButton = nil
        qrImageView = nil
        sasField = nil
        sasVerifyButton = nil
        checkmarkImageView = nil
        pairedInstructionsLabel = nil

        screenView?.removeFromSuperview()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: Self.contentWidth, height: Self.contentHeight))
        switch screen {
        case .chooseMode: buildChooseModeScreen(in: view)
        case .fullSetup: buildInstallScreen(in: view, full: true)
        case .companionOnly: buildInstallScreen(in: view, full: false)
        case .phoneApp: buildPhoneAppScreen(in: view)
        case .showCode: buildShowCodeScreen(in: view)
        case .sasEntry: buildSASScreen(in: view)
        case .paired: buildPairedScreen(in: view)
        }
        window?.contentView?.addSubview(view)
        screenView = view

        // First responder must be set after the view is in the window hierarchy,
        // not during the builder. Put the cursor in the SAS field so the user can
        // type the code immediately after scanning.
        if screen == .sasEntry, let field = sasField {
            window?.makeFirstResponder(field)
        }
    }

    // MARK: Shared builders

    private func addTitle(_ text: String, to view: NSView) {
        let title = NSTextField(labelWithString: text)
        title.font = .boldSystemFont(ofSize: 20)
        title.alignment = .center
        title.frame = NSRect(x: 20, y: Self.contentHeight - 64, width: Self.contentWidth - 40, height: 28)
        view.addSubview(title)
    }

    static let bodyLabelWidth = contentWidth - 80

    static func makeBodyLabel(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.alignment = .center
        label.isSelectable = false
        label.font = .systemFont(ofSize: 13)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func addBodyLabel(_ text: String, to view: NSView, y: CGFloat, height: CGFloat) {
        let label = Self.makeBodyLabel(text)
        label.frame = NSRect(x: 40, y: y, width: Self.bodyLabelWidth, height: height)
        view.addSubview(label)
    }

    private func makeStatusLabel() -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        label.alignment = .center
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.maximumNumberOfLines = 3
        label.frame = NSRect(x: 30, y: 96, width: Self.contentWidth - 60, height: 48)
        return label
    }

    private func makeButton(_ title: String, action: Selector, isDefault: Bool = false) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        if isDefault {
            button.keyEquivalent = "\r"
        }
        button.sizeToFit()
        return button
    }

    /// A centered, full-width-ish button at a given y.
    private func place(_ button: NSButton, centeredAtY y: CGFloat, minWidth: CGFloat = 0) {
        let width = max(button.frame.width + 30, minWidth)
        button.frame = NSRect(x: (Self.contentWidth - width) / 2, y: y, width: width, height: 32)
    }

    /// - details: a longer explanation, shown as the label's tooltip since the
    ///   label holds only a few lines. Nil clears it.
    private func setStatus(_ text: String, color: NSColor, details: String? = nil) {
        activeStatusLabel?.stringValue = text
        activeStatusLabel?.textColor = color
        activeStatusLabel?.toolTip = details
    }

    // MARK: Screen 1.0 - choose mode

    /// The first screen a new user sees: use the companion with AI features, or as
    /// a terminal viewer/controller only. Each button routes to the matching
    /// install screen (1.1 requires an API key; 1.2 installs only the companion
    /// plugin). AI is no longer a prerequisite for pairing, so both are valid
    /// starting points. Not shown while AI is disallowed; see screen(for:aiAllowed:).
    private func buildChooseModeScreen(in view: NSView) {
        addTitle(String(localized: "Companion.ChooseMode.Title",
                        defaultValue: "How Do You Want to Use the Companion?",
                        comment: "Title of the wizard screen where the user chooses AI vs terminal-only setup"),
                 to: view)
        addBodyLabel(String(localized: "Companion.ChooseMode.Body",
                            defaultValue: "You can pair your iPhone to chat with AI about your sessions, or just to view and control your terminals remotely. You can turn on AI later if you change your mind.",
                            comment: "Explanatory paragraph on the choose-mode screen"),
                     to: view, y: Self.contentHeight - 170, height: 80)

        let withAIDetail: String
        switch Self.currentAIMode() {
        case .keyEntry:
            withAIDetail = String(localized: "Companion.ChooseMode.WithAIDetail",
                                  defaultValue: "Chat with the orchestrator and per-session agents. Requires an AI API key.",
                                  comment: "Detail under the with-AI button on the choose-mode screen")
        case .alreadyConfigured:
            withAIDetail = String(localized: "Companion.ChooseMode.WithAIConfiguredDetail",
                                  defaultValue: "Chat with the orchestrator and per-session agents using the AI model you already set up.",
                                  comment: "Detail under the with-AI button on the choose-mode screen when the user’s AI model already works")
        case .manualModelNeedsConfiguration:
            withAIDetail = String(localized: "Companion.ChooseMode.WithAIManualModelDetailIn",
                                  defaultValue: "Chat with the orchestrator and per-session agents. Requires the AI model selected in “\(SettingsPathReference.aiModel.path)” to be configured.",
                                  comment: "Detail under the with-AI button on the choose-mode screen when the user’s manually chosen AI model is not yet usable. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”).")
        }
        let withAI = makeButton(String(localized: "Companion.ChooseMode.WithAIButton",
                                       defaultValue: "Set Up with AI Features",
                                       comment: "Button that starts the full AI + companion setup"),
                                action: #selector(chooseWithAI), isDefault: true)
        let terminalOnlyDetail = String(localized: "Companion.ChooseMode.TerminalOnlyDetail",
                                        defaultValue: "Browse sessions, watch live output, and type from your iPhone. No AI or API key needed.",
                                        comment: "Detail under the terminal-only button on the choose-mode screen")
        // Size each detail to its text (long strings and translations can need
        // more than two lines) and push the controls below it down to match.
        let layout = Self.chooseModeLayout(withAIDetail: withAIDetail,
                                           terminalOnlyDetail: terminalOnlyDetail)
        place(withAI, centeredAtY: layout.withAIButtonY, minWidth: 260)
        view.addSubview(withAI)
        addBodyLabel(withAIDetail, to: view, y: layout.withAIDetailY, height: layout.withAIDetailHeight)

        let terminalOnly = makeButton(String(localized: "Companion.ChooseMode.TerminalOnlyButton",
                                             defaultValue: "Terminal Viewing & Control Only",
                                             comment: "Button that starts companion-only (no AI) setup"),
                                      action: #selector(chooseTerminalOnly))
        place(terminalOnly, centeredAtY: layout.terminalOnlyButtonY, minWidth: 260)
        view.addSubview(terminalOnly)
        addBodyLabel(terminalOnlyDetail, to: view, y: layout.terminalOnlyDetailY, height: layout.terminalOnlyDetailHeight)
    }

    /// Positions for the choose-mode screen with each detail label sized to fit
    /// its text.
    static func chooseModeLayout(withAIDetail: String,
                                 terminalOnlyDetail: String) -> CompanionWizardChooseModeLayout {
        return CompanionWizardChooseModeLayout(contentHeight: contentHeight,
                                               withAIDetailHeight: bodyLabelHeight(withAIDetail),
                                               terminalOnlyDetailHeight: bodyLabelHeight(terminalOnlyDetail))
    }

    /// The height a body label needs to show all of `text`, but never less than
    /// the two lines the choose-mode screen was designed around.
    static func bodyLabelHeight(_ text: String) -> CGFloat {
        return max(CompanionWizardChooseModeLayout.minimumDetailHeight,
                   CompanionWizardChooseModeLayout.fittingHeight(of: makeBodyLabel(text),
                                                                 width: bodyLabelWidth))
    }

    @objc private func chooseWithAI(_ sender: Any) {
        goTo(.fullSetup)
    }

    @objc private func chooseTerminalOnly(_ sender: Any) {
        goTo(.companionOnly)
    }

    // MARK: Screen 1.1 / 1.2 - install

    private func buildInstallScreen(in view: NSView, full: Bool) {
        addTitle(full
                 ? String(localized: "Companion.InstallTitle.Full",
                          defaultValue: "Set Up Your Companion Device",
                          comment: "Title of the full setup screen (AI + companion plugins)")
                 : String(localized: "Companion.InstallTitle.CompanionOnly",
                          defaultValue: "Enable Companion Pairing",
                          comment: "Title of the companion-only setup screen"),
                 to: view)

        let explanation = full
            ? String(localized: "Companion.InstallExplanation.Full",
                     defaultValue: "This installs the AI and Companion plugins and turns on both features. Afterward, iTerm2 can send data off this Mac, but only with your explicit consent.",
                     comment: "Explanatory paragraph on the full setup screen")
            : String(localized: "Companion.InstallExplanation.CompanionOnly",
                     defaultValue: "This installs the Companion plugin and turns on companion device pairing. Afterward, iTerm2 can send data off this Mac, but only with your explicit consent.",
                     comment: "Explanatory paragraph on the companion-only setup screen")
        addBodyLabel(explanation, to: view, y: Self.contentHeight - 160, height: 80)

        // Learn-more link sits right under the introductory paragraph, above the
        // API key controls.
        let learnMore = makeButton(String(localized: "Companion.LearnMoreButton",
                                          defaultValue: "Learn About the Companion App",
                                          comment: "Button that opens the companion app documentation"),
                                   action: #selector(openDocs))
        place(learnMore, centeredAtY: Self.contentHeight - 200)
        view.addSubview(learnMore)

        var nextY = Self.contentHeight - 250
        if full {
            aiMode = Self.currentAIMode()
        }
        if full && aiMode != .keyEntry {
            // A vendor key entered here would either be unnecessary (AI already
            // works) or might not be the key a manual model uses (the wizard
            // can't tell which one it uses), so explain instead of asking.
            addBodyLabel(aiMode == .alreadyConfigured
                         ? String(localized: "Companion.InstallAIConfiguredIn",
                                  defaultValue: "AI features will use the model you already set up in “\(SettingsPathReference.aiModel.path)”, so no API key is needed here.",
                                  comment: "Shown on the full setup screen instead of the API key field when the user’s AI model already works. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”).")
                         : String(localized: "Companion.InstallAIManualModelNeedsConfigurationIn",
                                  defaultValue: "The AI model selected in “\(SettingsPathReference.aiModel.path)” needs an API key or a valid configuration before AI features will work. You can install now and finish setting up the model later.",
                                  comment: "Shown on the full setup screen instead of the API key field when the user’s manually chosen AI model cannot authenticate. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."),
                         to: view, y: nextY - 80, height: 80)
        } else if full {
            let keyLabel = NSTextField(labelWithString: String(localized: "Companion.APIKeyLabel",
                                                               defaultValue: "API key:",
                                                               comment: "Label for the API key text field"))
            keyLabel.alignment = .right
            keyLabel.frame = NSRect(x: 20, y: nextY - 5, width: 90, height: 22)
            view.addSubview(keyLabel)

            let keyField = NSSecureTextField(frame: NSRect(x: 118, y: nextY - 2, width: Self.contentWidth - 138, height: 24))
            keyField.placeholderString = String(localized: "Companion.APIKeyPlaceholder",
                                                defaultValue: "Paste your API key",
                                                comment: "Placeholder text in the API key field")
            // Pre-fill an existing key so a user who already configured AI doesn't
            // have to find it again; Install stays gated on the field being non-empty.
            keyField.stringValue = AITermControllerObjC.apiKey ?? ""
            keyField.delegate = self
            view.addSubview(keyField)
            apiKeyField = keyField

            nextY -= 38
            let providerLabel = NSTextField(labelWithString: String(localized: "Companion.ProviderLabel",
                                                                    defaultValue: "Provider:",
                                                                    comment: "Label for the AI provider popup"))
            providerLabel.alignment = .right
            providerLabel.frame = NSRect(x: 20, y: nextY - 5, width: 90, height: 22)
            view.addSubview(providerLabel)

            let popup = NSPopUpButton(frame: NSRect(x: 114, y: nextY - 3, width: 200, height: 26))
            // Each item's tag is the iTermAIVendor raw value. Apple Intelligence is
            // intentionally absent: it runs on-device and uses no API key, so it has
            // no place on a "paste your API key" screen.
            // Vendor names are brand/product names and are not localized. // Localization unneeded
            let vendors: [(String, Int)] = [
                ("Anthropic", Int(iTermAIVendor.anthropic.rawValue)),
                ("OpenAI", Int(iTermAIVendor.openAI.rawValue)),
                ("Gemini", Int(iTermAIVendor.gemini.rawValue)),
                ("DeepSeek", Int(iTermAIVendor.deepSeek.rawValue)),
                ("Grok", Int(iTermAIVendor.xAI.rawValue)),
                ("Llama", Int(iTermAIVendor.llama.rawValue))]
            for (title, tag) in vendors {
                popup.addItem(withTitle: title)
                popup.lastItem?.tag = tag
            }
            // Preserve the user's existing provider choice: the prefilled key
            // belongs to that vendor, so defaulting to Anthropic would silently
            // re-pair the key with the wrong provider (and overwrite the saved
            // vendor on Install). Fall back to Anthropic only when there is no
            // saved (or no listed) vendor.
            let savedVendor = Int(iTermPreferences.int(forKey: kPreferenceKeyAIVendor))
            if !popup.selectItem(withTag: savedVendor) {
                popup.selectItem(withTag: Int(iTermAIVendor.anthropic.rawValue))
            }
            popup.target = self
            popup.action = #selector(providerChanged)
            view.addSubview(popup)
            providerPopup = popup

            nextY -= 36
            let getKey = makeButton(String(localized: "Companion.GetAPIKeyButton",
                                           defaultValue: "Get an API Key",
                                           comment: "Button that opens the provider's API key page"),
                                    action: #selector(openGetAPIKey))
            getKey.frame = NSRect(x: 114, y: nextY, width: getKey.frame.width + 24, height: 28)
            view.addSubview(getKey)
            apiKeyHelpButton = getKey
            updateAPIKeyHelpButton()
        }

        let status = makeStatusLabel()
        view.addSubview(status)
        activeStatusLabel = status

        let spinner = NSProgressIndicator(frame: NSRect(x: (Self.contentWidth - 24) / 2, y: 150, width: 24, height: 24))
        spinner.style = .spinning
        spinner.isDisplayedWhenStopped = false
        view.addSubview(spinner)
        installSpinner = spinner

        let install = makeButton(String(localized: "Companion.InstallButton",
                                        defaultValue: "Install",
                                        comment: "Button that begins the plugin install"),
                                 action: #selector(installPressed), isDefault: true)
        place(install, centeredAtY: 40, minWidth: 160)
        view.addSubview(install)
        installButton = install
        // Screen 1.1 requires an API key when it shows the key field; 1.2 has no
        // key field and stays enabled.
        updateInstallEnabled()
    }

    private static func currentAIMode() -> CompanionWizardAIMode {
        return .mode(usingRecommendedModel: iTermPreferences.bool(forKey: kPreferenceKeyUseRecommendedAIModel),
                     defaultModelRegistrationAvailable: AITermControllerRegistrationHelper.instance.defaultModelRegistration != nil)
    }

    /// The iTermAIVendor raw value currently selected in the provider popup,
    /// falling back to Anthropic (the default provider) when there is no popup.
    private var selectedVendorTag: Int {
        return providerPopup?.selectedTag() ?? Int(iTermAIVendor.anthropic.rawValue)
    }

    private func updateInstallEnabled() {
        guard currentScreen == .fullSetup else { return }
        guard aiMode == .keyEntry else {
            installButton?.isEnabled = true
            return
        }
        let hasKey = !(apiKeyField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        installButton?.isEnabled = hasKey
    }

    private func setInstalling(_ installing: Bool) {
        installButton?.isEnabled = !installing
        apiKeyField?.isEnabled = !installing
        providerPopup?.isEnabled = !installing
        if installing {
            installSpinner?.startAnimation(nil)
        } else {
            installSpinner?.stopAnimation(nil)
        }
    }

    @objc private func installPressed(_ sender: Any) {
        // Never install the AI plugin if AI was disallowed after this screen was
        // built. Show the companion-only screen and let the user click Install.
        if leaveAIScreenIfDisallowed() {
            return
        }
        let full = (currentScreen == .fullSetup)
        // If the AI settings changed since this screen was built, what it shows
        // (key field or not) is stale. Rebuild it rather than act on it.
        if full {
            let latestAIMode = Self.currentAIMode()
            if latestAIMode != aiMode {
                DLog("Companion wizard: AI mode changed from \(aiMode) to \(latestAIMode); rebuilding the setup screen")
                goTo(.fullSetup)
                setStatus(String(localized: "Companion.Status.AISettingsChanged",
                                 defaultValue: "Your AI settings changed. Review this screen and click Install again.",
                                 comment: "Status shown on the companion setup screen when it was rebuilt because AI settings changed while it was open"),
                          color: .secondaryLabelColor)
                return
            }
        }
        let aiMode = self.aiMode
        // Only the key-entry path stores a key and vendor.
        let storesKey = full && aiMode == .keyEntry
        let apiKey = (apiKeyField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if storesKey && apiKey.isEmpty {
            setStatus(String(localized: "Companion.Status.EnterAPIKey",
                             defaultValue: "Enter your API key to continue.",
                             comment: "Error status when Install is pressed with no API key"),
                      color: .systemRed)
            return
        }
        let selectedVendor = iTermAIVendor(rawValue: UInt(selectedVendorTag)) ?? .anthropic
        // Capture the prior AI defaults and consents so a failed or abandoned
        // setup can restore them: we must not silently change the user's saved
        // key/vendor, nor leave consent on (possibly with no usable key), when
        // install never completes. Snapshot the popup vendor's existing key (not
        // effectiveVendor's) so rollback restores that slot instead of parking
        // the old default vendor's secret there.
        let priorSelectedVendorKey = storesKey ? AITermControllerObjC.apiKey(for: selectedVendor) : nil
        let priorVendor = storesKey ? iTermPreferences.int(forKey: kPreferenceKeyAIVendor) : 0
        let plan = CompanionWizardSetupRunner.Plan(
            full: full,
            keyCommit: storesKey
                ? CompanionWizardAIKeyPlan.commit(selectedVendor: selectedVendor, pastedKey: apiKey)
                : nil,
            keyRollback: storesKey
                ? CompanionWizardAIKeyPlan.rollback(selectedVendor: selectedVendor,
                                                    priorSelectedVendorKey: priorSelectedVendorKey,
                                                    priorVendorRaw: Int(priorVendor))
                : nil,
            priorEnableAI: SecureUserDefaults.instance.enableAI.value,
            priorEnableCompanion: SecureUserDefaults.instance.enableCompanionPairing.value)
        let installScreen = currentScreen
        setInstalling(true)
        installTask = Task { [weak self] in
            guard let self else { return }
            // windowWillClose cancels this Task. Once it has, the runner does
            // nothing more, undoes what it wrote, and nothing is shown: no admin
            // prompt, no failure sheet, no reopened window.
            let outcome = await CompanionWizardSetupRunner.run(
                plan: plan,
                steps: self.setupSteps,
                isCancelled: { [weak self] in
                    guard let self, !Task.isCancelled else { return true }
                    return self.currentScreen != installScreen
                },
                progress: { [weak self] stage in
                    self?.setStatus(Self.statusText(for: stage), color: .secondaryLabelColor)
                },
                verify: { [weak self] in
                    self?.verifyReady(full: full, aiMode: aiMode) ?? .pluginsNotLoaded
                })
            switch outcome {
            case .completed:
                self.goTo(.phoneApp)
            case .failed(let error):
                self.setInstalling(false)
                self.failAndFallBackToPlainWindow(error)
            case .cancelled:
                DLog("Companion wizard: install cancelled")
            }
        }
    }

    private static func statusText(for stage: CompanionWizardSetupRunner.Stage) -> String {
        switch stage {
        case .downloadingAIPlugin:
            return String(localized: "Companion.Status.DownloadingAIPlugin",
                          defaultValue: "Downloading the AI plugin…",
                          comment: "Progress status while the AI plugin downloads")
        case .downloadingCompanionPlugin:
            return String(localized: "Companion.Status.DownloadingCompanionPlugin",
                          defaultValue: "Downloading the companion plugin…",
                          comment: "Progress status while the companion plugin downloads")
        case .grantingConsent:
            return String(localized: "Companion.Status.GrantingConsent",
                          defaultValue: "Granting consent…",
                          comment: "Progress status while consent is granted")
        case .verifying:
            return String(localized: "Companion.Status.Verifying",
                          defaultValue: "Verifying…",
                          comment: "Progress status while the install is verified")
        }
    }

    private func verifyReady(full: Bool, aiMode: CompanionWizardAIMode) -> CompanionWizardVerification {
        return .verify(full: full,
                       aiMode: aiMode,
                       companionConfigured: CompanionSetupState.companionConfigured,
                       aiPluginInstalled: iTermAITermGatekeeper.pluginInstalled(),
                       aiEnabled: SecureUserDefaults.instance.enableAI.value,
                       defaultModelRegistrationAvailable: AITermControllerRegistrationHelper.instance.defaultModelRegistration != nil)
    }

    /// On any setup failure, explain it and hand the user to the plain settings
    /// window so they can finish manually (the status quo before the wizard).
    private func failAndFallBackToPlainWindow(_ error: Error) {
        let warning = iTermWarning()
        warning.heading = String(localized: "Companion.SetupFailed.Title",
                                   defaultValue: "Setup Could Not Be Completed",
                                   comment: "Title of the alert shown when setup fails")
        warning.title = error.localizedDescription
            + String(localized: "Companion.SetupFailed.Suffix",
                     defaultValue: "\n\nYou can finish setting up in Companion Device Settings.",
                     comment: "Text appended after the error message in the setup-failed alert")
        warning.actionLabels = [iTermLocalizedOK()]
        warning.warningType = .kiTermWarningTypePersistent
        // A sheet that does not block when there is a window; app-modal otherwise.
        warning.window = window
        warning.runModalAsync { [weak self] _, _ in
            self?.close()
            CompanionPairingWindowController.shared.showAndBeginPairing()
        }
    }

    // MARK: Screen 2 - phone app

    // Flip to true in the launch build once iTerm2 Buddy is live on the App
    // Store. When true, the setup wizard links straight to the App Store and
    // never mentions the TestFlight beta, whatever this iTerm2 build's release
    // channel is. Leave false until the iOS app is released.
    private static let companionIOSAppIsOnAppStore = true

    private static let companionAppStoreURL = "https://iterm2.com/companion-app.html"

    private func buildPhoneAppScreen(in view: NSView) {
        addTitle(String(localized: "Companion.PhoneApp.Title",
                        defaultValue: "Install iTerm2 Buddy on Your iPhone",
                        comment: "Title of the phone-app install screen"),
                 to: view)
        addBodyLabel(String(localized: "Companion.PhoneApp.Body",
                            defaultValue: "Pairing connects this Mac to the iTerm2 Buddy app on your iPhone. Install it now, then come back and continue.",
                            comment: "Explanatory paragraph on the phone-app install screen"),
                     to: view, y: Self.contentHeight - 170, height: 80)

        if !Self.companionIOSAppIsOnAppStore && (Bundle.it_isEarlyAdopter() || Bundle.it_isNightlyBuild()) {
            addBodyLabel(String(localized: "Companion.PhoneApp.BetaBody",
                                defaultValue: "This is a beta build, so iTerm2 Buddy is distributed through TestFlight. Install TestFlight, then join the beta.",
                                comment: "Explanatory paragraph shown for beta builds on the phone-app install screen"),
                         to: view, y: Self.contentHeight - 260, height: 60)
            let testFlight = makeButton(String(localized: "Companion.PhoneApp.InstallTestFlightButton",
                                              defaultValue: "Install TestFlight",
                                              comment: "Button that opens the TestFlight App Store page"),
                                        action: #selector(openTestFlightApp))
            place(testFlight, centeredAtY: Self.contentHeight - 300, minWidth: 220)
            view.addSubview(testFlight)

            let join = makeButton(String(localized: "Companion.PhoneApp.JoinBetaButton",
                                        defaultValue: "Join the iTerm2 Buddy Beta",
                                        comment: "Button that opens the iTerm2 Buddy TestFlight beta invite"),
                                  action: #selector(openJoinBeta))
            place(join, centeredAtY: Self.contentHeight - 342, minWidth: 220)
            view.addSubview(join)
        } else {
            let appStore = makeButton(String(localized: "Companion.PhoneApp.GetAppButton",
                                            defaultValue: "Get iTerm2 Buddy",
                                            comment: "Button that opens the iTerm2 Buddy App Store page"),
                                      action: #selector(openReleaseApp))
            place(appStore, centeredAtY: Self.contentHeight - 280, minWidth: 220)
            view.addSubview(appStore)
        }

        let next = makeButton(String(localized: "Companion.NextButton",
                                     defaultValue: "Next",
                                     comment: "Button that advances from the phone-app screen"),
                              action: #selector(phoneAppNextPressed), isDefault: true)
        place(next, centeredAtY: 40, minWidth: 160)
        view.addSubview(next)
    }

    @objc private func phoneAppNextPressed(_ sender: Any) {
        goTo(.showCode)
    }

    // MARK: Screen 3 - show code

    private func buildShowCodeScreen(in view: NSView) {
        addTitle(String(localized: "Companion.ShowCode.Title",
                        defaultValue: "Show the Pairing Code",
                        comment: "Title of the show-pairing-code screen"),
                 to: view)
        addBodyLabel(String(localized: "Companion.ShowCode.Body",
                            defaultValue: "On your iPhone, open iTerm2 Buddy and tap Scan. Then reveal the pairing code below and point the camera at it.",
                            comment: "Explanatory paragraph on the show-pairing-code screen"),
                     to: view, y: Self.contentHeight - 170, height: 80)

        let qr = NSImageView(frame: NSRect(x: (Self.contentWidth - 240) / 2, y: 190, width: 240, height: 240))
        qr.imageScaling = .scaleProportionallyUpOrDown
        qr.wantsLayer = true
        qr.layer?.backgroundColor = NSColor.white.cgColor
        qr.isHidden = true
        view.addSubview(qr)
        qrImageView = qr

        let showButton = NSButton(title: String(localized: "Companion.ShowCode.ShowButton",
                                                defaultValue: "Show Pairing Code",
                                                comment: "Button that reveals the pairing QR code"),
                                  target: self, action: #selector(showPairingCodePressed))
        showButton.bezelStyle = .rounded
        showButton.controlSize = .large
        showButton.sizeToFit()
        let width = showButton.frame.width + 48
        showButton.frame = NSRect(x: (Self.contentWidth - width) / 2, y: 290, width: width, height: showButton.frame.height)
        view.addSubview(showButton)
        showCodeButton = showButton

        let status = makeStatusLabel()
        view.addSubview(status)
        activeStatusLabel = status

        let back = makeButton(String(localized: "Companion.BackButton",
                                     defaultValue: "Back",
                                     comment: "Button that returns to the previous wizard screen"),
                              action: #selector(backToPhoneAppPressed))
        back.frame = NSRect(x: 20, y: 40, width: 90, height: 32)
        view.addSubview(back)
    }

    @objc private func backToPhoneAppPressed(_ sender: Any) {
        controller.stopAdvertising()
        goTo(.phoneApp)
    }

    @objc private func showPairingCodePressed(_ sender: Any) {
        showCodeButton?.isEnabled = false
        setStatus(String(localized: "Companion.Status.Authenticating",
                         defaultValue: "Authenticating…",
                         comment: "Status while authenticating before showing the pairing code"),
                  color: .secondaryLabelColor)
        Task { [weak self] in
            guard let self else { return }
            let authenticated = await self.controller.authenticateToPair()
            guard self.window?.isVisible == true, self.currentScreen == .showCode else { return }
            if !authenticated {
                self.showCodeButton?.isEnabled = true
                self.setStatus(String(localized: "Companion.Status.AuthenticationRequired",
                                      defaultValue: "Authentication is required to show the pairing code.",
                                      comment: "Error status when authentication fails on the show-code screen"),
                               color: .systemRed)
                return
            }
            do {
                let code = try self.controller.startPairing()
                self.showCodeButton?.isHidden = true
                self.qrImageView?.isHidden = false
                self.qrImageView?.image = CompanionPairingController.qrImage(for: code.urlString(), pointSize: 240)
                self.setStatus(String(localized: "Companion.Status.WaitingForPhone",
                                      defaultValue: "Waiting for your iPhone…",
                                      comment: "Status shown after the QR code appears, waiting for the phone to scan"),
                               color: .secondaryLabelColor)
            } catch {
                self.showCodeButton?.isEnabled = true
                self.setStatus(String(localized: "Companion.Status.CouldNotStartPairing",
                                      defaultValue: "Could not start pairing: \(error.localizedDescription)",
                                      comment: "Error status when pairing cannot start; the placeholder is the error message"),
                               color: .systemRed)
            }
        }
    }

    // MARK: Screen 4 - SAS entry

    private func buildSASScreen(in view: NSView) {
        addTitle(String(localized: "Companion.SAS.Title",
                        defaultValue: "Confirm the Code",
                        comment: "Title of the SAS (short authentication string) confirmation screen"),
                 to: view)
        addBodyLabel(String(localized: "Companion.SAS.Body",
                            defaultValue: "Type the 6-digit code shown on your iPhone. This confirms you’re pairing with your own phone.",
                            comment: "Explanatory paragraph on the SAS confirmation screen"),
                     to: view, y: Self.contentHeight - 170, height: 70)

        let field = NSTextField(string: "")
        field.alignment = .center
        field.font = .monospacedDigitSystemFont(ofSize: 30, weight: .medium)
        field.placeholderString = "000000"  // Localization unneeded (digit-format sample)
        field.frame = NSRect(x: (Self.contentWidth - 170) / 2, y: 300, width: 170, height: 48)
        field.target = self
        field.action = #selector(sasVerifyPressed)
        field.delegate = self
        view.addSubview(field)
        sasField = field

        let verify = makeButton(String(localized: "Companion.SAS.VerifyButton",
                                       defaultValue: "Verify",
                                       comment: "Button that submits the entered SAS code"),
                                action: #selector(sasVerifyPressed), isDefault: true)
        place(verify, centeredAtY: 250, minWidth: 120)
        verify.isEnabled = false
        view.addSubview(verify)
        sasVerifyButton = verify

        let status = makeStatusLabel()
        view.addSubview(status)
        activeStatusLabel = status

        let back = makeButton(String(localized: "Companion.BackButton",
                                     defaultValue: "Back",
                                     comment: "Button that returns to the previous wizard screen"),
                              action: #selector(backFromSASPressed))
        back.frame = NSRect(x: 20, y: 40, width: 90, height: 32)
        view.addSubview(back)
    }

    @objc private func backFromSASPressed(_ sender: Any) {
        // Abort the in-progress attempt and return to the code screen so the user
        // can reveal a fresh code and rescan.
        controller.stopAdvertising()
        goTo(.showCode)
    }

    @objc private func sasVerifyPressed(_ sender: Any) {
        guard let field = sasField,
              CompanionPairingController.isCompleteSAS(field.stringValue) else { return }
        controller.submitSASEntry(field.stringValue)
        field.stringValue = ""
        sasVerifyButton?.isEnabled = false
    }

    func controlTextDidChange(_ obj: Notification) {
        switch currentScreen {
        case .fullSetup:
            updateInstallEnabled()
        case .sasEntry:
            sasVerifyButton?.isEnabled = CompanionPairingController.isCompleteSAS(sasField?.stringValue ?? "")
        default:
            break
        }
    }

    // MARK: Screen 5 - paired

    private func buildPairedScreen(in view: NSView) {
        addTitle(String(localized: "Companion.Paired.Title",
                        defaultValue: "Companion Device Paired",
                        comment: "Title of the final paired-status screen"),
                 to: view)

        let check = NSImageView(frame: NSRect(x: (Self.contentWidth - 130) / 2, y: 320, width: 130, height: 130))
        check.imageScaling = .scaleProportionallyUpOrDown
        let config = NSImage.SymbolConfiguration(pointSize: 96, weight: .regular)
        let image = NSImage(systemSymbolName: SFSymbol.checkmarkCircleFill.rawValue,
                            accessibilityDescription: String(localized: "Companion.Paired.CheckmarkAccessibility",
                                                             defaultValue: "Companion device connection status",
                                                             comment: "VoiceOver description of the paired-status checkmark image"))?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        check.image = image
        view.addSubview(check)
        checkmarkImageView = check

        let instructions = NSTextField(wrappingLabelWithString: "")
        instructions.alignment = .center
        instructions.font = .systemFont(ofSize: 13)
        instructions.textColor = .secondaryLabelColor
        instructions.maximumNumberOfLines = 3
        instructions.frame = NSRect(x: 40, y: 230, width: Self.contentWidth - 80, height: 70)
        view.addSubview(instructions)
        pairedInstructionsLabel = instructions

        let status = makeStatusLabel()
        view.addSubview(status)
        activeStatusLabel = status

        let close = makeButton(String(localized: "Companion.CloseButton",
                                      defaultValue: "Close",
                                      comment: "Button that closes the wizard from the paired screen"),
                               action: #selector(closePressed), isDefault: true)
        place(close, centeredAtY: 40, minWidth: 160)
        view.addSubview(close)

        updatePairedConnectionText()
        relayStatusTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updatePairedConnectionText()
            }
        }
    }

    private func updatePairedConnectionText() {
        guard currentScreen == .paired else { return }
        if controller.isConnected {
            pairedInstructionsLabel?.stringValue = String(localized: "Companion.Paired.Connected",
                                                          defaultValue: "Your companion device is paired and connected.",
                                                          comment: "Status text when the paired device is connected")
            checkmarkImageView?.contentTintColor = .systemGreen
            setStatus("", color: .secondaryLabelColor)
        } else if controller.isListening {
            pairedInstructionsLabel?.stringValue = String(localized: "Companion.Paired.WaitingToConnect",
                                                          defaultValue: "Your companion device is paired. Waiting for it to connect.",
                                                          comment: "Status text when paired but the device has not yet connected")
            checkmarkImageView?.contentTintColor = .tertiaryLabelColor
            setStatus("", color: .secondaryLabelColor)
        } else {
            pairedInstructionsLabel?.stringValue = String(localized: "Companion.Paired.Reconnecting",
                                                          defaultValue: "Your companion device is paired but iTerm2 isn’t listening for it yet. Reconnecting…",
                                                          comment: "Status text when paired but iTerm2 is not yet listening")
            checkmarkImageView?.contentTintColor = .systemYellow
            setStatus("", color: .systemYellow)
        }
    }

    @objc private func closePressed(_ sender: Any) {
        close()
    }

    // MARK: Link actions

    private func open(_ string: String) {
        if let url = URL(string: string) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openGetAPIKey(_ sender: Any) {
        if let urlString = apiKeyURL(forVendor: selectedVendorTag) {
            open(urlString)
        }
    }

    @objc private func providerChanged(_ sender: Any) {
        updateAPIKeyHelpButton()
    }

    /// The page where the selected provider issues API keys, or nil for a
    /// provider that has none (Llama), in which case the help button is disabled.
    private func apiKeyURL(forVendor tag: Int) -> String? {
        switch tag {
        case Int(iTermAIVendor.anthropic.rawValue): return "https://platform.claude.com/"
        case Int(iTermAIVendor.openAI.rawValue): return "https://platform.openai.com/api-keys"
        case Int(iTermAIVendor.gemini.rawValue): return "https://aistudio.google.com/app/api-keys"
        case Int(iTermAIVendor.deepSeek.rawValue): return "https://platform.deepseek.com/api_keys"
        case Int(iTermAIVendor.xAI.rawValue): return "https://console.x.ai/team/default/api-keys"
        default: return nil
        }
    }

    private func updateAPIKeyHelpButton() {
        apiKeyHelpButton?.isEnabled = apiKeyURL(forVendor: selectedVendorTag) != nil
    }

    @objc private func openDocs(_ sender: Any) { open("https://iterm2.com/companion-app.html") }
    @objc private func openTestFlightApp(_ sender: Any) { open("https://apps.apple.com/app/testflight/id899247664") }
    @objc private func openJoinBeta(_ sender: Any) { open("https://testflight.apple.com/join/hMsVghmx") }
    @objc private func openReleaseApp(_ sender: Any) { open(Self.companionAppStoreURL) }

    // MARK: Pairing controller callbacks

    private func installCallbacks() {
        // Every callback is gated on the wizard being visible. The controller has
        // a single shared callback slot, so once the wizard is hidden these must
        // be inert: a later reconnect must not fire onPaired -> goTo(.paired) on a
        // closed window (rebuilding subviews and scheduling a fresh timer), and if
        // the plain window is also open it may own the slot, so the wizard must
        // not act on its behalf either.
        controller.onStatus = { [weak self] status in
            // Status from the controller is relevant on the pairing screens; the
            // paired screen manages its own connection text.
            guard let self, self.isShowing,
                  self.currentScreen == .showCode || self.currentScreen == .sasEntry else { return }
            self.setStatus(status, color: .secondaryLabelColor)
        }
        controller.onFailed = { [weak self] message, details in
            guard let self, self.isShowing,
                  self.currentScreen == .showCode || self.currentScreen == .sasEntry else { return }
            self.setStatus(String(localized: "Companion.Status.PairingFailed",
                                  defaultValue: "Pairing failed: \(message)",
                                  comment: "Error status when pairing fails; the placeholder is the failure detail"),
                           color: .systemRed,
                           details: details)
        }
        controller.onPaired = { [weak self] in
            guard let self, self.isShowing else { return }
            self.goTo(.paired)
        }
        controller.onDisconnect = { [weak self] in
            guard let self, self.isShowing else { return }
            self.updatePairedConnectionText()
        }
        controller.onSASEntryNeeded = { [weak self] in
            // A phone scanned the code and the handshake reached confirmation.
            guard let self, self.isShowing else { return }
            self.goTo(.sasEntry)
        }
        controller.onSASEntryDismissed = { [weak self] accepted in
            guard let self, self.isShowing else { return }
            // Acceptance is handled by onPaired (which moves to the paired
            // screen). A non-acceptance means the code was mistyped past the
            // limit or pairing was declined: tell the user to go back and rescan.
            if !accepted, self.currentScreen == .sasEntry {
                self.setStatus(String(localized: "Companion.Status.SASRejected",
                                      defaultValue: "That didn’t work. Tap Back to reveal a new code and scan again.",
                                      comment: "Error status when the SAS code was rejected or pairing declined"),
                               color: .systemRed)
            }
        }
        controller.onPairingCodeChanged = { [weak self] code in
            guard let self, self.isShowing, self.currentScreen == .showCode else { return }
            self.qrImageView?.image = CompanionPairingController.qrImage(for: code.urlString(), pointSize: 240)
        }
    }

    private var isShowing: Bool {
        return window?.isVisible == true
    }

    // MARK: Window lifecycle

    // The Close menu item (Cmd-W) is wired to closeCurrentSession: rather than
    // performClose:. Without these, Cmd-W in the wizard went to the main
    // terminal window (or beeped) and the wizard kept installing.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else {
            return false
        }
        // Leave every other action enabled exactly as AppKit would without
        // this method.
        return action == #selector(closeCurrentSession(_:)) || responds(to: action)
    }

    @objc(closeCurrentSession:)
    func closeCurrentSession(_ sender: Any?) {
        window?.performClose(sender)
    }

    func windowWillClose(_ notification: Notification) {
        relayStatusTimer?.invalidate()
        relayStatusTimer = nil
        // Cancel an install in flight so it cannot raise an admin prompt or write
        // defaults after the window is gone. The controller callbacks are NOT
        // cleared here: they are guarded on isShowing, so a hidden wizard is
        // already inert, and clearing the single shared slot could wipe the plain
        // window's callbacks when it is open at the same time.
        installTask?.cancel()
        installTask = nil
        if controller.hasPairedDevice {
            // A pairing happened: leave the background listener running so the
            // phone stays connected and can reconnect. (Same single-relay-slot
            // reasoning as the plain window: a stop/restart would displace the
            // live connection.)
            return
        }
        // Closed without pairing: stop advertising the QR.
        controller.stopAdvertising()
    }
}

// MARK: - API key persist/rollback (extracted from installPressed)

/// Vendor-slot writes `installPressed` performs on a successful full setup and
/// on a failed one. Pure so tests can pin the keychain account without driving
/// the plugin-install Task. The slot is always the Provider popup, never
/// `LLMMetadata.effectiveVendor`.
enum CompanionWizardAIKeyPlan {
    struct Write: Equatable {
        var vendor: iTermAIVendor
        var key: String?
        var vendorPreference: Int
    }

    static func commit(selectedVendor: iTermAIVendor, pastedKey: String) -> Write {
        Write(vendor: selectedVendor,
              key: pastedKey,
              vendorPreference: Int(selectedVendor.rawValue))
    }

    static func rollback(selectedVendor: iTermAIVendor,
                         priorSelectedVendorKey: String?,
                         priorVendorRaw: Int) -> Write {
        Write(vendor: selectedVendor,
              key: priorSelectedVendorKey,
              vendorPreference: priorVendorRaw)
    }
}

// MARK: - Choose-mode screen layout

/// Vertical positions on the choose-mode screen, stacked top-down so a detail
/// label taller than two lines pushes the controls below it down instead of
/// being clipped. Each value is a frame origin y in the screen's (flipped =
/// false) coordinates.
struct CompanionWizardChooseModeLayout {
    /// Two lines of 13 pt text: what the screen was designed around.
    static let minimumDetailHeight: CGFloat = 34
    static let buttonHeight: CGFloat = 32
    /// Gap between a button and the detail label under it.
    static let buttonToDetailGap: CGFloat = 4
    /// Gap between a detail label and the next button.
    static let detailToButtonGap: CGFloat = 20
    /// Distance from the top of the screen to the top of the first button.
    static let firstButtonTopInset: CGFloat = 198

    let withAIButtonY: CGFloat
    let withAIDetailY: CGFloat
    let withAIDetailHeight: CGFloat
    let terminalOnlyButtonY: CGFloat
    let terminalOnlyDetailY: CGFloat
    let terminalOnlyDetailHeight: CGFloat

    init(contentHeight: CGFloat,
         withAIDetailHeight: CGFloat,
         terminalOnlyDetailHeight: CGFloat) {
        self.withAIDetailHeight = withAIDetailHeight
        self.terminalOnlyDetailHeight = terminalOnlyDetailHeight
        withAIButtonY = contentHeight - Self.firstButtonTopInset - Self.buttonHeight
        withAIDetailY = withAIButtonY - Self.buttonToDetailGap - withAIDetailHeight
        terminalOnlyButtonY = withAIDetailY - Self.detailToButtonGap - Self.buttonHeight
        terminalOnlyDetailY = terminalOnlyButtonY - Self.buttonToDetailGap - terminalOnlyDetailHeight
    }

    /// The height `label` needs to show all of its text when wrapped to `width`.
    @MainActor
    static func fittingHeight(of label: NSTextField, width: CGFloat) -> CGFloat {
        guard let cell = label.cell else {
            return label.frame.height
        }
        let bounds = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
        return ceil(cell.cellSize(forBounds: bounds).height)
    }
}

// MARK: - AI setup state (pure decisions for the full-setup screen)

/// How the full-setup screen treats AI credentials. The wizard can only store a
/// vendor key for the recommended model, so it asks for one only when that is
/// what would make AI work.
enum CompanionWizardAIMode: Equatable {
    /// The recommended model is selected and cannot authorize: show the API
    /// key field and Provider popup, and require a key to install.
    case keyEntry
    /// The default model already has what it authorizes with (a key, or none
    /// needed): install without asking for a key or touching the saved key or vendor.
    case alreadyConfigured
    /// A manual model is selected and cannot authenticate. The wizard can't
    /// tell which key (if any) that model uses, so hide the key controls, point
    /// the user at Settings, and let them install anyway.
    case manualModelNeedsConfiguration

    static func mode(usingRecommendedModel: Bool,
                     defaultModelRegistrationAvailable: Bool) -> CompanionWizardAIMode {
        // AI consent is not considered: Install grants it. Only whether the
        // default model can authorize matters, which also covers vendors that
        // need no key (Apple Intelligence is not in the Provider popup, so key
        // entry would force a vendor switch).
        if defaultModelRegistrationAvailable {
            return .alreadyConfigured
        }
        // A manual model's key settings live in its model configuration, which
        // the wizard can't edit, so send the user to Settings instead.
        return usingRecommendedModel ? .keyEntry : .manualModelNeedsConfiguration
    }
}

/// A setup failure that is not a plugin install problem.
enum CompanionWizardSetupError: LocalizedError {
    case aiModelCannotAuthenticate

    var errorDescription: String? {
        switch self {
        case .aiModelCannotAuthenticate:
            return String(localized: "Companion.SetupFailed.AIModelCannotAuthenticateIn",
                          defaultValue: "The AI and companion plugins were installed, but the AI model is not configured to use the API key you entered. Check the provider and the AI model in “\(SettingsPathReference.aiGeneral.path)”, then try again.",
                          comment: "Error shown when the companion setup wizard installed its plugins but the AI model still cannot authenticate with the entered API key. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”).")
        }
    }
}

/// The result of checking the install, so a failure says what actually failed.
enum CompanionWizardVerification: Equatable {
    case ready
    /// A plugin is missing, did not load, or its consent is off.
    case pluginsNotLoaded
    /// The plugins loaded, but the default model still has no usable key after
    /// the user entered one. Normally unreachable, since the key is stored for
    /// the recommended model's vendor; it guards against settings changing
    /// underneath the wizard or a failed keychain write.
    case aiModelCannotAuthenticate

    static func verify(full: Bool,
                       aiMode: CompanionWizardAIMode,
                       companionConfigured: Bool,
                       aiPluginInstalled: Bool,
                       aiEnabled: Bool,
                       defaultModelRegistrationAvailable: Bool) -> CompanionWizardVerification {
        if !companionConfigured {
            return .pluginsNotLoaded
        }
        if !full {
            return .ready
        }
        // Mirrors CompanionSetupState.aiConfigured, split so a model that
        // can't authorize is reported separately from a plugin problem.
        if !aiPluginInstalled || !aiEnabled {
            return .pluginsNotLoaded
        }
        // Only the key-entry path promises a working model, since it just stored
        // the key. Otherwise the model was either working already or the screen
        // told the user it needs configuring in Settings, so a model that can't
        // authenticate does not fail (or roll back) the install.
        if aiMode == .keyEntry && !defaultModelRegistrationAvailable {
            return .aiModelCannotAuthenticate
        }
        return .ready
    }
}
