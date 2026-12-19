//
//  CloneSessionMenu.swift
//  iTerm2SharedARC
//

import AppKit

/// Session > Clone Session: opens a session like the current one, with its shell's directory and
/// the exported variables it changed, from the state the shell last reported (see
/// CloneStateRegistry). The first time, it asks to turn on tracking. When it can't clone, it says
/// why and offers Duplicate Session.
@MainActor
enum CloneSessionMenu {
    static func clone(from windowController: PseudoTerminal,
                      placement: CloneSessionBuiltInFunction.Placement) {
        guard let current = windowController.currentSession() else {
            NSSound.beep()
            return
        }
        // Under Find › Filter or Instant Replay the current session is a stand-in with no shell,
        // in place of the real one, which is in no window meanwhile. The state is the real one's;
        // the clone goes beside the stand-in. Duplicate Session acts on the stand-in, as from
        // its menu item.
        let duplicate: (() -> Void)? = windowController.canDuplicate(current) ? { [weak current] in
            // The session may have moved to another window since.
            guard let current, let terminal = iTermController.sharedInstance().terminal(with: current) else {
                return
            }
            // Clone Session has just explained itself, so CloneHint's suggestions would repeat it.
            terminal.duplicate(current, offeringHints: false)
        } : nil
        clone(current.sessionBeneathStandIns,
              beside: current,
              placement: placement,
              window: windowController.window(),
              duplicate: duplicate)
    }

    /// `anchor` is as for CloneSessionBuiltInFunction.clone. `duplicate` runs Duplicate Session,
    /// for when the user picks it in place of a clone, or is nil if it can't run.
    static func clone(_ session: PTYSession,
                      beside anchor: PTYSession? = nil,
                      placement: CloneSessionBuiltInFunction.Placement,
                      window: NSWindow?,
                      duplicate: (() -> Void)?) {
        clone(session,
              beside: anchor,
              source: { session.cloneSourceForMenu() },
              placement: placement,
              window: window,
              duplicate: duplicate)
    }

    /// `source` gives the state to clone and whether it's from over SSH Integration, once
    /// tracking is known to be on.
    static func clone(_ session: PTYSession,
                      beside anchor: PTYSession? = nil,
                      source sourceProvider: () -> (state: String, remote: Bool)?,
                      placement: CloneSessionBuiltInFunction.Placement,
                      window: NSWindow?,
                      duplicate: (() -> Void)?) {
        if session.isTmuxClient || session.isTmuxGateway {
            // Duplicate Session doesn't work there either.
            offerDuplicate(nil,
                           reason: String(localized: "CloneSession.Tmux",
                                          defaultValue: "Clone Session doesn’t work in tmux integration sessions.",
                                          comment: "Explanation shown when Session › Clone Session is chosen in a tmux integration session"),
                           window: window)
            return
        }
        if !iTermPreferences.bool(forKey: kPreferenceKeyTrackShellStateForCloning) {
            guard askForConsent(window: window) else {
                return
            }
            iTermPreferences.setBool(true, forKey: kPreferenceKeyTrackShellStateForCloning)
            offerDuplicate(duplicate,
                           reason: String(localized: "CloneSession.StartedBefore",
                                          defaultValue: "Clone Session works in shells started from now on. This session’s shell started before, so it can’t be cloned.",
                                          comment: "Explanation shown right after turning on Clone Session, for the session it was chosen in"),
                           window: window)
            return
        }
        // Only while ssh runs: a host that's remembered after ssh ended, or a container's shell,
        // leaves the local shell's state to clone. The host needn't have Shell Integration: the
        // state there would be the Mac's, from before ssh.
        if let ssh = plainSSHLogin(in: session) {
            explainPlainSSH(ssh, window: window, duplicate: duplicate)
            return
        }
        guard let source = sourceProvider() else {
            offerDuplicate(duplicate,
                           reason: String(localized: "CloneSession.NoState",
                                          defaultValue: "This session’s shell hasn’t told iTerm2 its environment. A shell can if it started after Clone Session was turned on and has up-to-date Shell Integration. Over SSH, it must be connected with SSH Integration.",
                                          comment: "Explanation shown when Session › Clone Session is chosen but the shell has not reported its state"),
                           window: window)
            return
        }
        if source.remote && CloneSessionBuiltInFunction.remoteHost(of: session) == nil {
            offerDuplicate(duplicate,
                           reason: String(localized: "CloneSession.NoSecondConnection",
                                          defaultValue: "iTerm2 can’t open another SSH Integration connection to this session’s host, so it can’t clone it there.",
                                          comment: "Explanation shown when Session › Clone Session is chosen in a session whose SSH Integration connection can’t open a second connection"),
                           window: window)
            return
        }
        CloneSessionBuiltInFunction.clone(session,
                                          beside: anchor,
                                          placement: placement,
                                          environmentValue: source.state,
                                          directory: CloneStateWords.directory(inEnvironmentValue: source.state) ?? "",
                                          remote: source.remote) { _, error in
            guard let error else {
                return
            }
            RLog("Clone Session failed: \(error.localizedDescription)")
            offerDuplicate(duplicate,
                           reason: String(localized: "CloneSession.Failed",
                                          defaultValue: "iTerm2 couldn’t clone this session.",
                                          comment: "Shown when Session › Clone Session fails for an unexpected reason"),
                           window: window)
        }
    }

    private static func askForConsent(window: NSWindow?) -> Bool {
        let selection = iTermWarning.show(
            withTitle: String(localized: "CloneSession.Consent",
                              defaultValue: "To clone a session at any time, even while a command is running, each shell tells iTerm2 its directory and the exported variables you’ve changed since it started, including any secrets you’ve exported by hand. iTerm2 keeps them only in memory and never writes them to disk. Over SSH Integration they travel inside the SSH connection. Nothing is reported in tmux. This applies to shells started from now on, and you can turn it off in Settings.",
                              comment: "Body of the question asked the first time Session › Clone Session is chosen"),
            actions: [String(localized: "CloneSession.TurnOn",
                             defaultValue: "Turn On",
                             comment: "Button that agrees to let shells report their state for Clone Session"),
                      String(localized: "CloneSession.NotNow",
                             defaultValue: "Not Now",
                             comment: "Button that declines to let shells report their state for Clone Session")],
            accessory: nil,
            identifier: nil,
            silenceable: .kiTermWarningTypePersistent,
            heading: String(localized: "CloneSession.ConsentHeading",
                            defaultValue: "Let iTerm2 keep track of your shells’ environments?",
                            comment: "Heading of the question asked the first time Session › Clone Session is chosen"),
            window: window)
        return selection == .kiTermWarningSelection0
    }

    /// The plain ssh `session` is logged in to another host with, if any. Over SSH Integration
    /// there's none: a plain ssh from the host it reached leaves that host's shell to clone.
    private static func plainSSHLogin(in session: PTYSession) -> SSHClientProcessLocator.PlainSSHClient? {
        guard session.sshIdentity == nil else {
            return nil
        }
        return SSHClientProcessLocator.shared.plainSSHClient(amongDescendantsOf: session.shell.processInfoPID)
    }

    /// Says why it can't clone, offering Duplicate Session if it can run.
    private static func offerDuplicate(_ duplicate: (() -> Void)?, reason: String, window: NSWindow?) {
        var buttons = [Button]()
        if let duplicate {
            buttons.append(Button(label: duplicateLabel) { duplicate() })
            buttons.append(Button(label: iTermLocalizedCancel()))
        } else {
            buttons.append(Button(label: iTermLocalizedOK()))
        }
        show(reason, buttons: buttons, window: window)
    }

    private struct Button {
        var label: Any
        var action: () -> Void = {}
    }

    /// Shows a Can’t Clone Session warning and runs the action of the button chosen.
    private static func show(_ text: String, buttons: [Button], window: NSWindow?) {
        let selection = iTermWarning.show(withTitle: text,
                                          actions: buttons.map(\.label),
                                          accessory: nil,
                                          identifier: nil,
                                          silenceable: .kiTermWarningTypePersistent,
                                          heading: cantCloneHeading,
                                          window: window)
        if buttons.indices.contains(selection.rawValue) {
            buttons[selection.rawValue].action()
        }
    }

    /// The shell is on a host reached without SSH Integration, where iTerm2 can't reconnect.
    private static func explainPlainSSH(_ ssh: SSHClientProcessLocator.PlainSSHClient,
                                        window: NSWindow?,
                                        duplicate: (() -> Void)?) {
        var buttons = [Button]()
        if let command = CloneHintCommand.it2sshCommand(sshArguments: ssh.arguments) {
            // It copies to this Mac's clipboard.
            let label = iTermWarningAction.localOnlyAction(withLabel: String(localized: "CloneHint.CopyCommand",
                                                                             defaultValue: "Copy Command",
                                                                             comment: "Button in a hint about it2 clone or SSH Integration that copies a command to the clipboard"))
            buttons.append(Button(label: label) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            })
        }
        if let duplicate {
            buttons.append(Button(label: duplicateLabel) { duplicate() })
        }
        buttons.append(Button(label: iTermLocalizedCancel()))
        show(String(localized: "CloneSession.PlainSSH",
                    defaultValue: "This session’s shell is on a host you reached with plain ssh, so iTerm2 can’t connect a clone to it. Connect with SSH Integration by running “it2ssh” in place of “ssh”, and Clone Session works there too.",
                    comment: "Explanation shown when Session › Clone Session is chosen in a session connected to another computer with the ssh command. it2ssh and ssh are commands, not translated."),
             buttons: buttons,
             window: window)
    }

    private static var duplicateLabel: String {
        String(localized: "CloneSession.DuplicateInstead",
               defaultValue: "Duplicate Session",
               comment: "Button that runs Session › Duplicate Session when Clone Session can’t clone")
    }

    private static var cantCloneHeading: String {
        String(localized: "CloneSession.CantClone",
               defaultValue: "Can’t Clone Session",
               comment: "Heading shown when Session › Clone Session can’t clone the session")
    }
}

/// Reading the state a shell reports for Clone Session: unpadded base64url of POSIX
/// single-quoted words, the directory first.
enum CloneStateWords {
    /// The directory in the encoded state `value`, or nil if it can't be read.
    static func directory(inEnvironmentValue value: String) -> String? {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 {
            base64.append("=")
        }
        guard let data = Data(base64Encoded: base64),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return firstWord(text)
    }

    /// The first shell word of `text`, which holds words quoted as 'it'\''s' and separated by
    /// spaces.
    static func firstWord(_ text: String) -> String? {
        var word = ""
        var started = false
        var quoted = false
        var escaped = false
        for c in text {
            if quoted {
                if c == "'" {
                    quoted = false
                } else {
                    word.append(c)
                }
            } else if escaped {
                word.append(c)
                escaped = false
            } else if c == "'" {
                quoted = true
                started = true
            } else if c == "\\" {
                escaped = true
                started = true
            } else if c == " " || c == "\n" || c == "\t" {
                if started {
                    return word
                }
            } else {
                word.append(c)
                started = true
            }
        }
        return started && !quoted ? word : nil
    }
}

extension PseudoTerminal {
    @objc(cloneSessionInNewTab:)
    @IBAction func cloneSessionInNewTab(_ sender: Any?) {
        CloneSessionMenu.clone(from: self, placement: .tab)
    }

    @objc(cloneSessionInNewWindow:)
    @IBAction func cloneSessionInNewWindow(_ sender: Any?) {
        CloneSessionMenu.clone(from: self, placement: .window)
    }

    @objc(cloneSessionSplitVertically:)
    @IBAction func cloneSessionSplitVertically(_ sender: Any?) {
        CloneSessionMenu.clone(from: self, placement: .vertical)
    }

    @objc(cloneSessionSplitHorizontally:)
    @IBAction func cloneSessionSplitHorizontally(_ sender: Any?) {
        CloneSessionMenu.clone(from: self, placement: .horizontal)
    }

    @objc(cloneSessionInFloatingPane:)
    @IBAction func cloneSessionInFloatingPane(_ sender: Any?) {
        CloneSessionMenu.clone(from: self, placement: .floating)
    }
}
