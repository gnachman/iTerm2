//
//  CloneHint.swift
//  iTerm2SharedARC
//

import AppKit

/// Tells people about `it2 clone` when they've just done by hand what it would have done for them:
/// right after Session > Duplicate Session, which can't bring a shell's exported variables or
/// Python virtual environment, and after a split when the new pane's first command goes to the
/// other pane's directory or activates its virtual environment.
///
/// The hint appears at most once per launch, and never again once its Don't Show Again is
/// chosen or `it2 clone` has been used. It's offered only for a session running Shell
/// Integration where `it2 clone` works: on this Mac, or on a host reached through SSH
/// Integration, outside tmux integration.
@objc(iTermCloneHint)
@MainActor
final class CloneHint: NSObject {
    @objc static let shared = CloneHint()

    /// Set once the hint is turned off for good. Not a setting, so it isn't synced.
    static let suppressedUserDefaultsKey = "NoSyncCloneHintSuppressed"
    static let documentationURL = URL(string: "https://iterm2.com/documentation-utilities.html#it2-clone")!

    /// Set once the suggestion to use SSH Integration is turned off for good. Separate from
    /// suppressedUserDefaultsKey: someone who uses it2 clone at home may still reach other hosts
    /// with plain ssh.
    static let sshSuppressedUserDefaultsKey = "NoSyncCloneSSHHintSuppressed"
    static let sshDocumentationURL = URL(string: "https://iterm2.com/documentation-shell-integration.html#ssh-integration")!

    private var shownThisLaunch = false
    private var sshHintShownThisLaunch = false

    /// The virtual environment each session last activated, by session GUID. See
    /// CloneHintCommand.activatedEnvironment.
    private var activatedEnvironments = [String: String]()

    /// A pane made by a split, waiting to see what its first command does.
    private struct Watch {
        weak var source: PTYSession?
        /// The other pane's directory when it was split.
        var sourceDirectory: String?
        /// The virtual environment the other pane last activated.
        var sourceEnvironment: String?
        var vertical: Bool
        /// Whether the first command has started. Once the second one starts, the watch ends.
        var firstCommandStarted = false
        /// The new pane's directory when its first command started.
        var directoryBeforeFirstCommand: String?
    }
    private var watches = [String: Watch]()

    private var suppressed: Bool {
        get {
            iTermUserDefaults.userDefaults().bool(forKey: Self.suppressedUserDefaultsKey)
        }
        set {
            iTermUserDefaults.userDefaults().set(newValue, forKey: Self.suppressedUserDefaultsKey)
        }
    }

    private var sshSuppressed: Bool {
        get {
            iTermUserDefaults.userDefaults().bool(forKey: Self.sshSuppressedUserDefaultsKey)
        }
        set {
            iTermUserDefaults.userDefaults().set(newValue, forKey: Self.sshSuppressedUserDefaultsKey)
        }
    }

    private var mayShow: Bool {
        return !suppressed && !shownThisLaunch
    }

    private var mayShowSSHHint: Bool {
        return !sshSuppressed && !sshHintShownThisLaunch
    }

    /// Whether `session` is at a shell running Shell Integration, outside tmux integration.
    private static func hasShellIntegration(_ session: PTYSession) -> Bool {
        return !session.isTmuxClient && !session.isTmuxGateway && !session.exited &&
            session.screen.shellIntegrationInstalled
    }

    /// Whether the shell in `session` is on another host without SSH Integration.
    private static func isOnHostWithoutSSHIntegration(_ session: PTYSession) -> Bool {
        guard let host = session.currentHost, host.isRemoteHost else {
            return false
        }
        return session.sshIdentity == nil
    }

    /// Whether `it2 clone` would work in `session`. A host reached with plain ssh has no way back
    /// to iTerm2 for it2.
    private static func canClone(_ session: PTYSession) -> Bool {
        return hasShellIntegration(session) && !isOnHostWithoutSSHIntegration(session)
    }

    /// The plain ssh that took `session` to the host its shell is on, or nil if the shell isn't
    /// on another host, the connection is SSH Integration's, or no ssh runs in the session (as
    /// for a container's shell, or after the ssh ended while the host is still remembered).
    private static func plainSSHClient(for session: PTYSession) -> SSHClientProcessLocator.PlainSSHClient? {
        guard hasShellIntegration(session), isOnHostWithoutSSHIntegration(session) else {
            return nil
        }
        return SSHClientProcessLocator.shared.plainSSHClient(amongDescendantsOf: session.shell.processInfoPID)
    }

    // MARK: Events

    /// Session > Duplicate Session made `duplicate` from `source`.
    @objc(sessionWasDuplicatedFrom:to:)
    func sessionWasDuplicated(from source: PTYSession, to duplicate: PTYSession) {
        if let ssh = Self.plainSSHClient(for: source) {
            // When the session runs ssh itself (a profile whose command is ssh), the duplicate
            // runs it again and does reach the host.
            guard mayShowSSHHint, ssh.startedByShell else {
                return
            }
            DLog("Suggesting SSH Integration after Duplicate Session of \(source)")
            showSSHHint(in: duplicate,
                        ssh: ssh,
                        title: String(localized: "CloneHint.SSHAfterDuplicate",
                                      defaultValue: "Duplicate Session can’t reconnect to a host you reached with plain ssh. Connect with SSH Integration by running `it2ssh` in place of `ssh`, and it can. Then `it2 clone` can bring the shell’s directory, exported variables, and Python virtual environment too.",
                                      comment: "Hint shown after Session > Duplicate Session in a session connected to another computer with the ssh command. it2ssh, ssh and it2 clone are commands, not translated. Markdown: the backticks mark code."))
            return
        }
        guard mayShow, Self.canClone(source) else {
            return
        }
        DLog("Offering it2 clone after Duplicate Session of \(source)")
        show(in: duplicate,
             title: String(localized: "CloneHint.AfterDuplicate",
                           defaultValue: "Duplicate Session doesn’t bring a shell’s exported variables or Python virtual environment. To copy those too, run `it2 clone` in the session you want to copy.",
                           comment: "Hint shown after Session > Duplicate Session. it2 clone is a command, not translated. Markdown: the backticks mark code."),
             command: "it2 clone")
    }

    /// A split made `newSession` next to `source`. `vertical` is true for side-by-side panes.
    @objc(paneWasSplitFrom:into:vertically:)
    func paneWasSplit(from source: PTYSession, into newSession: PTYSession, vertically vertical: Bool) {
        guard mayShow, Self.canClone(source) else {
            return
        }
        let directory = source.variablesScope.path
        let environment = activatedEnvironments[source.guid]
        guard directory != nil || environment != nil else {
            return
        }
        watches[newSession.guid] = Watch(source: source,
                                         sourceDirectory: directory,
                                         sourceEnvironment: environment,
                                         vertical: vertical)
    }

    /// A command started in `session`, in `directory`. `home` is the home directory for `~` there,
    /// or nil when it's not known (on another host).
    @objc(commandDidStart:inSession:directory:home:)
    func commandDidStart(_ command: String, in session: PTYSession, directory: String?, home: String?) {
        let guid = session.guid
        if mayShowSSHHint, CloneHintCommand.runsIt2Clone(command), let ssh = Self.plainSSHClient(for: session) {
            DLog("it2 clone run on a host reached with plain ssh in \(session)")
            showSSHHint(in: session,
                        ssh: ssh,
                        title: String(localized: "CloneHint.SSHAfterIt2Clone",
                                      defaultValue: "`it2 clone` works on another host only when you connect with SSH Integration, which also lets you download files, run `it2` there, and more. Connect by running `it2ssh` in place of `ssh`.",
                                      comment: "Hint shown when someone runs it2 clone on a computer they reached with the ssh command. it2 clone, it2, it2ssh and ssh are commands, not translated. Markdown: the backticks mark code."))
        }
        let activated = CloneHintCommand.activatedEnvironment(command: command,
                                                              directory: directory,
                                                              home: home)
        if let activated {
            activatedEnvironments[guid] = activated
        } else if CloneHintCommand.deactivates(command) {
            activatedEnvironments.removeValue(forKey: guid)
        }
        guard var watch = watches[guid] else {
            return
        }
        if watch.firstCommandStarted {
            // Only the first thing done in the new pane counts.
            watches.removeValue(forKey: guid)
            return
        }
        if let activated, activated == watch.sourceEnvironment {
            DLog("New pane \(guid) activated its source's virtual environment")
            showAfterSplit(watch, in: session)
            return
        }
        watch.firstCommandStarted = true
        watch.directoryBeforeFirstCommand = directory
        watches[guid] = watch
    }

    /// Shell Integration reported `session`'s directory.
    @objc(directoryDidChangeTo:inSession:)
    func directoryDidChange(to directory: String?, in session: PTYSession) {
        let guid = session.guid
        guard let watch = watches[guid], watch.firstCommandStarted else {
            return
        }
        guard let directory, directory == watch.sourceDirectory,
              watch.directoryBeforeFirstCommand != directory else {
            return
        }
        DLog("New pane \(guid) went to its source's directory")
        showAfterSplit(watch, in: session)
    }

    /// `it2 clone` was used, so there's nothing left to tell.
    @objc func cloneWasUsed() {
        suppressed = true
        watches.removeAll()
    }

    @objc(sessionWillTerminate:)
    func sessionWillTerminate(_ session: PTYSession) {
        activatedEnvironments.removeValue(forKey: session.guid)
        watches.removeValue(forKey: session.guid)
    }

    // MARK: Showing

    private func showAfterSplit(_ watch: Watch, in session: PTYSession) {
        watches.removeValue(forKey: session.guid)
        guard mayShow, let source = watch.source, Self.canClone(source) else {
            return
        }
        let command = watch.vertical ? "it2 clone --split-vertical" : "it2 clone --split-horizontal"
        let title = String(localized: "CloneHint.AfterSplit",
                           defaultValue: "Next time, run `\(command)` in the pane you want to copy. It opens a pane in the same directory, with the same exported variables and Python virtual environment.",
                           comment: "Hint shown when someone splits a pane and then goes to the other pane’s directory or activates its Python virtual environment by hand. %@ is a command such as “it2 clone --split-vertical”, not translated. Markdown: the backticks mark code.")
        show(in: session, title: title, command: command)
    }

    private func show(in session: PTYSession, title: String, command: String) {
        shownThisLaunch = true
        watches.removeAll()
        present(in: session,
                title: title,
                command: command,
                documentationURL: Self.documentationURL,
                identifier: "CloneHint") { [weak self] in
            self?.suppressed = true
        }
    }

    /// Suggests SSH Integration. Copy Command gives it2ssh with the arguments of `ssh`, rather
    /// than the host name Shell Integration reports, which may be an alias or behind a jump host.
    private func showSSHHint(in session: PTYSession, ssh: SSHClientProcessLocator.PlainSSHClient, title: String) {
        sshHintShownThisLaunch = true
        present(in: session,
                title: title,
                command: CloneHintCommand.it2sshCommand(sshArguments: ssh.arguments),
                documentationURL: Self.sshDocumentationURL,
                identifier: "CloneSSHHint") { [weak self] in
            self?.sshSuppressed = true
        }
    }

    private func present(in session: PTYSession,
                         title: String,
                         command: String?,
                         documentationURL: URL,
                         identifier: String,
                         dontShowAgain: @escaping () -> Void) {
        enum Choice {
            case copy(String)
            case learnMore
            case dontShowAgain
        }
        var choices = [(title: String, choice: Choice)]()
        if let command {
            choices.append((String(localized: "CloneHint.CopyCommand",
                                   defaultValue: "Copy Command",
                                   comment: "Button in a hint about it2 clone or SSH Integration that copies a command to the clipboard"),
                            .copy(command)))
        }
        choices.append((String(localized: "CloneHint.LearnMore",
                               defaultValue: "Learn More",
                               comment: "Button in a hint about it2 clone or SSH Integration that opens its documentation"),
                        .learnMore))
        choices.append((String(localized: "CloneHint.DontShowAgain",
                               defaultValue: "Don’t Show Again",
                               comment: "Button in a hint about it2 clone or SSH Integration that turns that hint off for good"),
                        .dontShowAgain))
        let completion: (Int32) -> Void = { index in
            guard index >= 0, Int(index) < choices.count else {
                return
            }
            switch choices[Int(index)].choice {
            case .copy(let command):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            case .learnMore:
                NSWorkspace.shared.open(documentationURL)
            case .dontShowAgain:
                dontShowAgain()
            }
        }
        guard let announcement = iTermAnnouncementViewController.announcement(withMarkdownTitle: title,
                                                                                style: .kiTermAnnouncementViewStyleQuestion,
                                                                                withActions: choices.map { $0.title },
                                                                                completion: completion) else {
            return
        }
        session.queueAnnouncement(announcement, identifier: identifier)
    }
}

/// What a command line does with Python virtual environments, for CloneHint. Only what's
/// cheap to tell from the text: an activate script sourced, nushell's overlay of one, or
/// virtualenvwrapper's workon.
enum CloneHintCommand {
    /// The virtual environment `command` activates, or nil if it activates none. For an
    /// activate script, the directory above its bin, resolved against `directory` and any cd
    /// earlier in the same line; for workon, "workon:" and the name. `home` is where `~` goes,
    /// or nil to leave `~` as it is.
    static func activatedEnvironment(command: String, directory: String?, home: String?) -> String? {
        var current = directory
        var activated: String?
        for words in segments(of: command) {
            guard let first = words.first else {
                continue
            }
            switch first {
            case "cd", "pushd":
                if words.count > 1, words[1] != "-" {
                    current = resolve(words[1], in: current, home: home)
                } else if words.count == 1, let home {
                    current = home
                } else {
                    current = nil
                }
            case "source", ".":
                if words.count > 1, let environment = environmentOfActivateScript(words[1], in: current, home: home) {
                    activated = environment
                }
            case "overlay":
                if words.count > 2, words[1] == "use",
                   let environment = environmentOfActivateScript(words[2], in: current, home: home) {
                    activated = environment
                }
            case "workon":
                if words.count > 1 {
                    activated = "workon:" + words[1]
                }
            default:
                break
            }
        }
        return activated
    }

    /// Whether `command` runs it2 clone.
    static func runsIt2Clone(_ command: String) -> Bool {
        // Most commands don't mention it: skip taking them apart.
        guard command.contains("clone") else {
            return false
        }
        return segments(of: command).contains { segment in
            // Past assignments and the words that run the command after them.
            var words = segment[...]
            while let first = words.first,
                  commandPrefixes.contains(first) || isAssignment(first) {
                words = words.dropFirst()
            }
            guard words.count >= 2, words[words.startIndex + 1] == "clone", let it2 = words.first else {
                return false
            }
            return it2 == "it2" || it2.hasSuffix("/it2")
        }
    }

    private static let commandPrefixes: Set<String> = ["command", "exec", "time", "env", "nohup", "builtin"]

    private static func isAssignment(_ word: String) -> Bool {
        guard let equals = word.firstIndex(of: "="), equals != word.startIndex else {
            return false
        }
        let name = word[..<equals]
        guard let first = name.first, !first.isNumber else {
            return false
        }
        return name.allSatisfy { $0 == "_" || $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// `it2ssh` followed by ssh's arguments (after its own name), each quoted for a POSIX shell
    /// (and fish) where it needs to be. In nushell or tcsh an unusual argument may need editing.
    static func it2sshCommand(sshArguments: [String]) -> String? {
        guard sshArguments.count >= 2 else {
            return nil
        }
        return (["it2ssh"] + sshArguments.dropFirst().map(quotedIfNeeded)).joined(separator: " ")
    }

    private static let unquotedCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@%+=:,./_-")

    private static func quotedIfNeeded(_ word: String) -> String {
        // A leading = would be zsh's =command expansion.
        if !word.isEmpty, !word.hasPrefix("="), word.allSatisfy({ unquotedCharacters.contains($0) }) {
            return word
        }
        return "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// Whether `command` runs deactivate.
    static func deactivates(_ command: String) -> Bool {
        return segments(of: command).contains { $0.first == "deactivate" }
    }

    private static let activateScripts: Set<String> = ["activate", "activate.fish", "activate.csh", "activate.nu"]

    private static func environmentOfActivateScript(_ path: String, in directory: String?, home: String?) -> String? {
        guard let resolved = resolve(path, in: directory, home: home) else {
            return nil
        }
        let components = resolved.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count >= 3,
              activateScripts.contains(String(components[components.count - 1])),
              components[components.count - 2] == "bin" else {
            return nil
        }
        let environment = components.dropLast(2).joined(separator: "/")
        return environment.isEmpty ? "/" : environment
    }

    /// `path` made absolute against `directory` and tidied, without looking at the file system,
    /// which may be on another host. Nil when it can't be told.
    static func resolve(_ path: String, in directory: String?, home: String?) -> String? {
        var absolute: String
        if path == "~" || path.hasPrefix("~/") {
            guard let home else {
                // Left as it is, which still compares equal to the same path written the same way.
                return normalize(path)
            }
            absolute = home + path.dropFirst()
        } else if path.hasPrefix("/") {
            absolute = path
        } else {
            guard let directory, directory.hasPrefix("/") else {
                return nil
            }
            absolute = directory + "/" + path
        }
        return normalize(absolute)
    }

    private static func normalize(_ path: String) -> String {
        var result = [Substring]()
        let absolute = path.hasPrefix("/")
        for component in path.split(separator: "/") {
            switch component {
            case ".":
                continue
            case "..":
                if let last = result.last, last != ".." {
                    result.removeLast()
                } else if !absolute {
                    result.append(component)
                }
            default:
                result.append(component)
            }
        }
        let joined = result.joined(separator: "/")
        return absolute ? "/" + joined : joined
    }

    /// `command` split into simple commands at ;, &, | and newlines outside quotes, each split
    /// into words the way a POSIX shell would quote them. Close enough for the few commands
    /// looked at here.
    static func segments(of command: String) -> [[String]] {
        var segments = [[String]]()
        var words = [String]()
        var word = ""
        var inWord = false
        var quote: Character?
        var escaped = false
        func endWord() {
            if inWord {
                words.append(word)
            }
            word = ""
            inWord = false
        }
        func endSegment() {
            endWord()
            if !words.isEmpty {
                segments.append(words)
            }
            words = []
        }
        for c in command {
            if escaped {
                word.append(c)
                inWord = true
                escaped = false
                continue
            }
            if let q = quote {
                if c == q {
                    quote = nil
                } else if c == "\\" && q == "\"" {
                    escaped = true
                } else {
                    word.append(c)
                }
                continue
            }
            switch c {
            case "\\":
                escaped = true
            case "'", "\"":
                quote = c
                inWord = true
            case " ", "\t":
                endWord()
            case ";", "&", "|", "\n":
                endSegment()
            default:
                word.append(c)
                inWord = true
            }
        }
        endSegment()
        return segments
    }
}
