//
//  PTYSession+CodeReviewPrompt.swift
//  iTerm2SharedARC
//
//  Helper that presents the in-session Code Review prompt overlay and
//  defers the program launch until the user clicks Start. Once Start
//  is pressed the entered text is exposed as the variable
//  `codeReviewPrompt`, the (swifty-templated) raw command is evaluated
//  and login-shell-wrapped, and the launch request is finally fired.
//

import AppKit

extension PTYSession {
    // Initial spawn (deferred launch). The session has been created but
    // no program has run yet; on Start, fire attachOrLaunch with the
    // resolved command.
    @objc
    func presentCodeReviewPromptOverlay(rawCommand: String,
                                         urlString: String?,
                                         objectType: iTermObjectType,
                                         factory: iTermSessionFactory,
                                         windowController: PseudoTerminal?,
                                         oldCWD: String?) {
        RLog("PTYSession[\(guid)]: presentCodeReviewPromptOverlay (initial deferred launch)")
        codeReviewRawCommand = rawCommand
        showCodeReviewPromptOverlay { [weak self] text in
            guard let self else { return }
            RLog("PTYSession[\(self.guid)]: code-review overlay Start pressed, launching deferred program")
            self.prepareCodeReviewCommand(text: text, rawCommand: rawCommand) { [weak self] wrapped in
                guard let self else { return }
                let request = iTermSessionAttachOrLaunchRequest(
                    session: self,
                    canPrompt: false,
                    objectType: objectType,
                    hasServerConnection: false,
                    serverConnection: iTermGeneralServerConnection(),
                    urlString: urlString,
                    allowURLSubs: false,
                    environment: nil,
                    customShell: nil,
                    oldCWD: oldCWD,
                    forceUseOldCWD: true,
                    command: wrapped,
                    isUTF8: nil,
                    substitutions: nil,
                    windowController: windowController,
                    ready: nil) { _, _ in }
                factory.attachOrLaunch(with: request)
            }
        }
    }

    // Reload (toolbar reload button on a code-review-mode session, or
    // the broken-pipe restart announcement). The program is already
    // running; on Start, kill+restart the session with the new
    // resolved command. Reads the raw template from the cached
    // `codeReviewRawCommand` set during the initial spawn.
    @objc
    func reloadCodeReviewPromptOverlay() {
        RLog("PTYSession[\(guid)]: reloadCodeReviewPromptOverlay")
        guard let rawCommand = codeReviewRawCommand else {
            RLog("PTYSession[\(guid)]: reloadCodeReviewPromptOverlay aborted, codeReviewRawCommand is nil")
            return
        }
        showCodeReviewPromptOverlay { [weak self] text in
            guard let self else { return }
            RLog("PTYSession[\(self.guid)]: code-review overlay Start pressed, restarting program")
            if let binding = self.workgroupTmuxBinding {
                self.startTmuxCodeReview(binding, text: text, rawCommand: rawCommand, onlyIfWaiting: false)
                return
            }
            self.prepareCodeReviewCommand(text: text, rawCommand: rawCommand) { [weak self] wrapped in
                self?.restart(withCommand: wrapped ?? "")
            }
        }
    }

    /// A code review member on a tmux server that has not started: its prompt overlay, whose Start
    /// starts it unless another client already did.
    func presentTmuxCodeReviewPromptOverlay(rawCommand: String) {
        RLog("PTYSession[\(guid)]: presentTmuxCodeReviewPromptOverlay")
        codeReviewRawCommand = rawCommand
        showCodeReviewPromptOverlay { [weak self] text in
            guard let self, let binding = self.workgroupTmuxBinding else { return }
            RLog("PTYSession[\(self.guid)]: code-review overlay Start pressed, starting the tmux member")
            self.tmuxWorkgroupMemberWillStart()
            self.startTmuxCodeReview(binding, text: text, rawCommand: rawCommand, onlyIfWaiting: true)
        }
    }

    /// Runs the review in this member's tmux pane, its input files written by the same script under
    /// the server's home, since the command names them by path and runs there.
    private func startTmuxCodeReview(_ binding: TmuxWorkgroupBinding,
                                     text: String,
                                     rawCommand: String,
                                     onlyIfWaiting: Bool) {
        // Where the pane is, whether or not iTerm2 may connect there again.
        let onRemoteHost = MainActor.assumeIsolated { WorkgroupRemoteHost.leaderIsOnRemoteHost(self) }
        let it2 = CodeReviewIt2.command(onRemoteHost: onRemoteHost, bundlePath: Bundle.main.bundlePath)
        let systemPrompt = CodeReviewIt2.substitute(
            iTermPreferences.string(forKey: kPreferenceKeyAIPromptCodeReviewSystem) ?? "", command: it2)
        let settings = String(decoding: CodeReviewIt2.substituteInJSON(
            FileManager.default.contents(atPath: Self.bundledCodeReviewSettingsPath) ?? Data(), command: it2),
                              as: UTF8.self)
        let promptName = "system-prompt-\(guid).txt"
        let settingsName = "settings.txt"
        binding.relaunch(paneID: Int(tmuxPane),
                         onlyIfWaiting: onlyIfWaiting,
                         needsHome: true,
                         command: { [weak self] home in
            guard let self, let home else { return nil }
            let directory = home + "/.iterm2/code-review"
            let resolved = self.resolvedCodeReviewCommand(
                text: text,
                rawCommand: rawCommand,
                remoteInputs: (directory + "/" + promptName, directory + "/" + settingsName))
            return TmuxWorkgroupCommands.writeFilesScript(directory: directory,
                                                          files: [(promptName, systemPrompt),
                                                                  (settingsName, settings)]) + "\n" + resolved
        },
                         completion: { [weak self] started in
            guard let self else { return }
            RLog("PTYSession[\(self.guid)]: code review in tmux started=\(started)")
            if onlyIfWaiting {
                self.tmuxWorkgroupMemberDidStart(started)
            }
        })
    }

    // Programmatically kick off a code review without a manual Start click.
    // Used by the main session's "auto-request review when idle" toggle,
    // which targets this (the sole code-review) session. Returns true if a
    // review was started.
    //
    // Two cases, both reusing the overlay's own onStart (the tested launch /
    // restart path) rather than duplicating command assembly:
    //   1. An overlay is already showing (initial deferred launch not yet
    //      started, or a prior reload) — submit it with its current default
    //      text so its onStart fires.
    //   2. The review already ran and there's no overlay — re-present it
    //      (restart path) and immediately submit, so a fresh review runs.
    //      Gated on canRelaunchWorkgroupMember exactly like the toolbar Reload button.
    @objc @discardableResult
    func autoRequestCodeReview() -> Bool {
        RLog("PTYSession[\(guid)]: autoRequestCodeReview")
        guard workgroupSessionMode == .codeReview else {
            RLog("PTYSession[\(guid)]: autoRequestCodeReview aborted, not a code-review session (mode=\(workgroupSessionMode))")
            return false
        }
        swiftState.codeReviewAutoRequesting = true
        defer {
            swiftState.codeReviewAutoRequesting = false
        }
        if let overlay = view?.codeReviewPromptOverlay {
            RLog("PTYSession[\(guid)]: autoRequestCodeReview submitting existing overlay")
            overlay.onStart?(overlay.text)
            return true
        }
        guard canRelaunchWorkgroupMember, codeReviewRawCommand != nil else {
            RLog("PTYSession[\(guid)]: autoRequestCodeReview aborted, relaunchable=\(canRelaunchWorkgroupMember) hasRawCommand=\(codeReviewRawCommand != nil)")
            return false
        }
        reloadCodeReviewPromptOverlay()
        guard let overlay = view?.codeReviewPromptOverlay else {
            RLog("PTYSession[\(guid)]: autoRequestCodeReview aborted, overlay not present after reload")
            return false
        }
        RLog("PTYSession[\(guid)]: autoRequestCodeReview submitting freshly-presented overlay")
        overlay.onStart?(overlay.text)
        return true
    }

    private func showCodeReviewPromptOverlay(onStart: @escaping (String) -> Void) {
        guard let sessionView: SessionView = view else {
            RLog("PTYSession[\(guid)]: showCodeReviewPromptOverlay aborted, session has no view")
            return
        }
        // On the second and later presentations for this session, default to
        // the prompt the user last submitted (a preset or a hand-edited
        // value) rather than the store's last-selected preset. The first
        // presentation has no prior submission, so fall back to the store.
        let defaultPrompt = codeReviewLastUsedPrompt ?? CodeReviewPromptStore.shared.defaultPromptText
        sessionView.presentCodeReviewPromptOverlay(defaultPrompt: defaultPrompt) { [weak self] text in
            guard let self, !self.swiftState.codeReviewPromptOfferInProgress else {
                RLog("PTYSession: code review start ignored while the prompt update offer is up")
                return
            }
            self.codeReviewLastUsedPrompt = text
            // Every start, whether by Start, Reload or the automatic request, comes here, so a
            // customized system prompt is offered its update before the first review uses it.
            self.offerCodeReviewPromptUpdateIfNeeded {
                onStart(text)
            }
            // The overlay sits over scrolled-back content; once the user
            // submits, snap to the bottom so the launched program's output
            // is visible and the session follows new output.
            self.scrollToBottomAfterCodeReviewPrompt()
        }
    }

    private func scrollToBottomAfterCodeReviewPrompt() {
        guard let textview else { return }
        textview.scrollEnd()
        (textview.enclosingScrollView as? PTYScrollView)?.detectUserScroll()
    }

    /// The review command, ready to launch. A peer on a remote host first gets its input files
    /// written there, since the command names them by path; that is asynchronous, and a second
    /// request while it is pending is dropped. Otherwise `completion` is called at once.
    private func prepareCodeReviewCommand(text: String,
                                          rawCommand: String,
                                          completion: @escaping (String?) -> Void) {
        guard let remote = workgroupRemoteHost else {
            completion(wrappedCommandForCodeReview(text: text, rawCommand: rawCommand,
                                                   remoteInputs: nil))
            return
        }
        guard !swiftState.codeReviewLaunchPending else {
            RLog("PTYSession[\(guid)]: code review already being prepared; ignoring this request")
            return
        }
        swiftState.codeReviewLaunchPending = true
        let it2 = CodeReviewIt2.command(onRemoteHost: true, bundlePath: Bundle.main.bundlePath)
        let systemPrompt = CodeReviewIt2.substitute(
            iTermPreferences.string(forKey: kPreferenceKeyAIPromptCodeReviewSystem) ?? "", command: it2)
        let settings = CodeReviewIt2.substituteInJSON(
            FileManager.default.contents(atPath: Self.bundledCodeReviewSettingsPath) ?? Data(), command: it2)
        MainActor.assumeIsolated {
            remote.writeCodeReviewInputs(systemPrompt: systemPrompt,
                                         settings: settings,
                                         name: guid) { [weak self] paths in
                guard let self else { return }
                self.swiftState.codeReviewLaunchPending = false
                completion(self.wrappedCommandForCodeReview(text: text, rawCommand: rawCommand,
                                                            remoteInputs: paths))
            }
        }
    }

    private static var bundledCodeReviewSettingsPath: String {
        return NSString.path(withComponents:
            [Bundle.main.bundlePath, "Contents", "Resources", "code-review-settings.txt"])
    }

    private func wrappedCommandForCodeReview(text: String,
                                               rawCommand: String,
                                               remoteInputs: (systemPrompt: String, settings: String)?) -> String? {
        let resolvedCommand = resolvedCodeReviewCommand(text: text, rawCommand: rawCommand, remoteInputs: remoteInputs)
        // On the leader's host when the leader is on one. See workgroupPeerLaunchCommand.
        return workgroupPeerLaunchCommand(resolvedCommand)
    }

    /// The review's shell command: the template evaluated with the prompt and the input files'
    /// paths. `remoteInputs` are paths where the review runs, if not on this Mac.
    private func resolvedCodeReviewCommand(text: String,
                                           rawCommand: String,
                                           remoteInputs: (systemPrompt: String, settings: String)?) -> String {
        // Single-quote wrap so the value is one positional arg in any
        // POSIX-style shell (bash, zsh, fish, …). Normalize line
        // endings first: a stray CR from NSTextView or pasted content
        // gets backslash-escaped to `\<CR>` by
        // commandByWrappingInLoginShell:, which the user's shell then
        // reads as line continuation — splitting the wrapping `'…'`
        // and producing "unmatched '". LF is safe inside `'…'`.
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let shellEscaped =
            "'" + normalized.replacingOccurrences(of: "'", with: "'\\''") + "'"
        genericScope.setValue(shellEscaped, forVariableNamed: "codeReviewPrompt")
        // Read at launch so a model picked in the toolbar applies to the
        // next review. Empty for the default model, so templates can put
        // `\(codeReviewModelFlag)` unconditionally.
        let model = workgroupInstance?.currentCodeReviewModel
            ?? WorkgroupCodeReviewModelSelectorItem.defaultModelForNewWorkgroups
        genericScope.setValue(WorkgroupCodeReviewModelSelectorItem.codeReviewModelFlag(for: model),
                              forVariableNamed: "codeReviewModelFlag")

        // The system prompt is user-editable in Settings › AI ›
        // Prompts. Materialize the current value to a per-session temp
        // file and expose its path as `codeReviewSystemPromptFile`, which
        // the command template feeds to `claude --append-system-prompt-file`.
        // The template wraps the value in single quotes, so a bare path is
        // expected here; temp paths under NSTemporaryDirectory don't
        // contain quotes. Falls back to the bundled file if the write
        // fails so the command still has a usable system prompt.
        let bundledFallback = NSString.path(withComponents:
            [Bundle.main.bundlePath, "Contents", "Resources", "code-review-system-prompt.txt"])
        if let remoteInputs {
            // Copies written where the review runs: a remote host, or a tmux server.
            genericScope.setValue(remoteInputs.systemPrompt, forVariableNamed: "codeReviewSystemPromptFile")
            genericScope.setValue(remoteInputs.settings, forVariableNamed: "codeReviewSettingsFile")
        } else {
            let systemPromptPath = writeCodeReviewSystemPromptFile() ?? bundledFallback
            genericScope.setValue(systemPromptPath, forVariableNamed: "codeReviewSystemPromptFile")
            genericScope.setValue(writeCodeReviewSettingsFile() ?? Self.bundledCodeReviewSettingsPath,
                                  forVariableNamed: "codeReviewSettingsFile")
        }

        let resolvedCommand = evaluateSwiftyTemplate(rawCommand)
        if resolvedCommand.isEmpty {
            DLog("resolvedCodeReviewCommand: resolved command is empty")
        }
        return resolvedCommand
    }

    // Writes the configured code-review system prompt to a stable
    // per-session temp file and returns its path, or nil if the write
    // fails. Reusing one path per session GUID means reloads overwrite
    // rather than accumulate temp files. The configured value comes from
    // kPreferenceKeyAIPromptCodeReviewSystem, whose registered default is
    // the bundled code-review-system-prompt.txt.
    private func writeCodeReviewSystemPromptFile() -> String? {
        let text = CodeReviewIt2.substitute(
            iTermPreferences.string(forKey: kPreferenceKeyAIPromptCodeReviewSystem) ?? "",
            command: CodeReviewIt2.command(onRemoteHost: false, bundlePath: Bundle.main.bundlePath))
        let filename = "iterm2-code-review-system-prompt-\(guid).txt"
        let path = NSString.path(withComponents: [NSTemporaryDirectory(), filename])
        do {
            try text.write(toFile: path, atomically: true, encoding: .utf8)
            return path
        } catch {
            RLog("Failed to write code review system prompt to \(redacted: path, or: "[path]"): \(error)")
            return nil
        }
    }

    // The bundled settings with {{it2}} filled in, written beside the system prompt and for the
    // same reason. nil if that fails, in which case the bundled copy is used as is.
    private func writeCodeReviewSettingsFile() -> String? {
        guard let template = FileManager.default.contents(atPath: Self.bundledCodeReviewSettingsPath) else {
            return nil
        }
        let data = CodeReviewIt2.substituteInJSON(
            template, command: CodeReviewIt2.command(onRemoteHost: false, bundlePath: Bundle.main.bundlePath))
        let path = NSString.path(withComponents: [NSTemporaryDirectory(), "iterm2-code-review-settings-\(guid).json"])
        do {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            return path
        } catch {
            RLog("Failed to write code review settings to \(redacted: path, or: "[path]"): \(error)")
            return nil
        }
    }

    private func evaluateSwiftyTemplate(_ template: String) -> String {
        let swifty = iTermSwiftyString(string: template,
                                        scope: genericScope,
                                        sideEffectsAllowed: false,
                                        observer: nil)
        var resolved = ""
        swifty.evaluateSynchronously(true,
                                       sideEffectsAllowed: false,
                                       with: genericScope) { value, _, _ in
            resolved = value as? String ?? ""
        }
        return resolved
    }
}

/// The code review prompt and settings say {{it2}} where they run it2. Claude Code runs it from
/// its Bash tool, where a bare `it2` depends on PATH, and an old shell-integration install on a
/// remote host does not put iTerm2's there. So iTerm2 fills in the one to run when it writes those
/// files at launch. A customized prompt without the placeholder is left alone.
enum CodeReviewIt2 {
    static let placeholder = "{{it2}}"

    /// One shell word: the wrapper iTerm2 uploads to a host reached through SSH Integration
    /// ($HOME expanded by Claude's shell there), or this app's own it2.
    static func command(onRemoteHost: Bool, bundlePath: String) -> String {
        if onRemoteHost {
            return #""$HOME/.iterm2/bin/it2""#
        }
        let path = NSString.path(withComponents: [bundlePath, "Contents", "Resources", "utilities", "it2"])
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func substitute(_ text: String, command: String) -> String {
        return text.replacingOccurrences(of: placeholder, with: command)
    }

    /// For JSON text, where the placeholder sits inside a string: the command is escaped as a
    /// JSON string's contents.
    static func substituteInJSON(_ data: Data, command: String) -> Data {
        guard let text = String(data: data, encoding: .utf8) else {
            return data
        }
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return Data(substitute(text, command: escaped).utf8)
    }
}

