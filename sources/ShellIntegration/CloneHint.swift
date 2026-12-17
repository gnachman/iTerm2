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

    private var shownThisLaunch = false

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

    private var mayShow: Bool {
        return !suppressed && !shownThisLaunch
    }

    /// Whether `it2 clone` would work in `session`.
    private static func canClone(_ session: PTYSession) -> Bool {
        guard !session.isTmuxClient, !session.isTmuxGateway, !session.exited else {
            return false
        }
        guard session.screen.shellIntegrationInstalled else {
            return false
        }
        // A host reached with plain ssh has no way back to iTerm2 for it2.
        if let host = session.currentHost, host.isRemoteHost {
            return session.sshIdentity != nil
        }
        return true
    }

    // MARK: Events

    /// Session > Duplicate Session made `duplicate` from `source`.
    @objc(sessionWasDuplicatedFrom:to:)
    func sessionWasDuplicated(from source: PTYSession, to duplicate: PTYSession) {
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
        let actions = [
            String(localized: "CloneHint.CopyCommand",
                   defaultValue: "Copy Command",
                   comment: "Button in the it2 clone hint that copies the command to the clipboard"),
            String(localized: "CloneHint.LearnMore",
                   defaultValue: "Learn More",
                   comment: "Button in the it2 clone hint that opens its documentation"),
            String(localized: "CloneHint.DontShowAgain",
                   defaultValue: "Don’t Show Again",
                   comment: "Button in the it2 clone hint that turns it off for good")
        ]
        let completion: (Int32) -> Void = { [weak self] choice in
            switch choice {
            case 0:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            case 1:
                NSWorkspace.shared.open(Self.documentationURL)
            case 2:
                self?.suppressed = true
            default:
                break
            }
        }
        guard let announcement = iTermAnnouncementViewController.announcement(withMarkdownTitle: title,
                                                                                style: .kiTermAnnouncementViewStyleQuestion,
                                                                                withActions: actions,
                                                                                completion: completion) else {
            return
        }
        session.queueAnnouncement(announcement, identifier: "CloneHint")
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
