//
//  iTermPromptOnCloseReason.swift
//  iTerm2
//
//  Created by George Nachman on 11/29/16.
//

import Foundation

/// A reason to ask the user before closing a session, tab or window, or before quitting.
///
/// The class methods make the reasons, each kind as an instance of its own subclass.
/// `noReason()` makes an empty compound reason, to which other reasons are added. A compound
/// reason's message lists every reason it holds and is the text of the confirmation.
@objc(iTermPromptOnCloseReason)
class iTermPromptOnCloseReason: NSObject {
    @objc var hasReason: Bool {
        true
    }

    /// The text that explains the reason to the user. Every subclass that is made overrides it.
    @objc var message: String {
        it_fatalError("\(type(of: self)) does not provide a message")
    }

    /// Orders the reasons a compound reason lists, lowest first. Every subclass that is added to a
    /// compound reason overrides it.
    @objc var priority: NSNumber? {
        nil
    }

    /// The text shown after a run of reasons of this class in a compound reason's message, or nil
    /// for none.
    @objc class func groupFooter() -> String? {
        nil
    }

    @objc(noReason)
    class func noReason() -> iTermPromptOnCloseReason {
        iTermPromptOnCloseCompoundReason()
    }

    @objc(profileAlwaysPrompts:)
    class func profileAlwaysPrompts(_ profile: [AnyHashable: Any]?) -> iTermPromptOnCloseReason {
        iTermPromptOnCloseAlwaysReason(profileName: displayedName(of: profile))
    }

    @objc(profile:blockedByJobs:)
    class func profile(_ profile: [AnyHashable: Any]?, blockedByJobs jobs: [String]?) -> iTermPromptOnCloseReason {
        guard let jobs else {
            it_fatalError("No jobs were given for a profile blocked by jobs")
        }
        return iTermPromptOnCloseBlockedReason(name: displayedName(of: profile), jobs: jobs)
    }

    @objc(alwaysConfirmQuitPreferenceEnabled)
    class func alwaysConfirmQuitPreferenceEnabled() -> iTermPromptOnCloseReason {
        iTermPromptOnCloseMessageReason(messageProvider: {
            String(format: String(localized: "PromptOnCloseReason.ConfirmQuitEnabled",
                                  defaultValue: "“%@” is enabled and there is at least one terminal window.",
                                  comment: "A reason iTerm2 asks for confirmation before quitting. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."),
                   SettingsPathReference.confirmQuit.path)
        }, priority: 100)
    }

    @objc(alwaysConfirmQuitPreferenceEvenIfThereAreNoWindowsEnabled)
    class func alwaysConfirmQuitPreferenceEvenIfThereAreNoWindowsEnabled() -> iTermPromptOnCloseReason {
        iTermPromptOnCloseMessageReason(messageProvider: {
            String(format: String(localized: "PromptOnCloseReason.ConfirmQuitEvenWithNoWindowsEnabled",
                                  defaultValue: "“%1$@” and “%2$@” are enabled.",
                                  comment: "A reason iTerm2 asks for confirmation before quitting. Each placeholder is the path to a setting in Settings, such as “Settings › General › Closing › Confirm “Quit iTerm2 (⌘Q)””, shown verbatim. Use words that take the grammatical case themselves so the paths needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."),
                   SettingsPathReference.confirmQuit.path,
                   SettingsPathReference.confirmQuitEvenIfThereAreNoWindows.path)
        }, priority: 100)
    }

    @objc(closingMultipleSessionsPreferenceEnabled)
    class func closingMultipleSessionsPreferenceEnabled() -> iTermPromptOnCloseReason {
        iTermPromptOnCloseMessageReason(messageProvider: {
            String(format: String(localized: "PromptOnCloseReason.ConfirmClosingMultipleSessionsEnabled",
                                  defaultValue: "“%@” is enabled.",
                                  comment: "A reason iTerm2 asks for confirmation before closing more than one session. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."),
                   SettingsPathReference.confirmClosingMultipleSessions.path)
        }, priority: 90)
    }

    @objc(tmuxClientsAlwaysPromptBecauseJobsAreNotExposed)
    class func tmuxClientsAlwaysPromptBecauseJobsAreNotExposed() -> iTermPromptOnCloseReason {
        iTermPromptOnCloseMessageReason(message: String(localized: "PromptOnCloseReason.TmuxJobsNotExposed",
                                                        defaultValue: "A tmux session is configured to prompt if jobs are running, but tmux doesn’t expose the process tree.",
                                                        comment: "Reason shown for a close or quit confirmation when iTerm2 can’t tell which jobs are running in tmux"),
                                        priority: 80)
    }

    @objc(sessionIsLocked)
    class func sessionIsLocked() -> iTermPromptOnCloseReason {
        iTermPromptOnCloseMessageReason(message: String(localized: "PromptOnCloseReason.PaneLocked",
                                                        defaultValue: "This pane is locked.",
                                                        comment: "Reason shown for a close or quit confirmation when a split pane is locked"),
                                        priority: 75)
    }

    @objc(tabIsPinnedWithNumber:)
    class func tabIsPinned(withNumber tabNumber: Int32) -> iTermPromptOnCloseReason {
        // String(format:) writes the number without the digit grouping and the digits of the
        // user's language, which a localized format would use.
        let message = String(format: String(localized: "PromptOnCloseReason.TabPinned",
                                            defaultValue: "Tab #%d is pinned.",
                                            comment: "Reason shown for a close or quit confirmation; %d is the tab’s number"),
                             tabNumber)
        return iTermPromptOnCloseMessageReason(message: message, priority: 70)
    }

    /// Adds a reason. Only a compound reason, as `noReason()` makes, can hold other reasons.
    @objc(addReason:)
    func add(_ reason: iTermPromptOnCloseReason?) {
        it_fatalError("\(type(of: self)) cannot hold other reasons")
    }

    /// The profile's name as a %@ format shows it: a profile with no name shows as “(null)”, and
    /// a name that is not a string, which only a hand-edited profile can hold, by its description.
    private static func displayedName(of profile: [AnyHashable: Any]?) -> String {
        switch profile?[KEY_NAME] {
        case let name as String:
            return name
        case let .some(value):
            return String(describing: value)
        case .none:
            return "(null)"
        }
    }
}

/// Holds any number of other reasons and lists them all in its message.
@objc(iTermPromptOnCloseCompoundReason)
final class iTermPromptOnCloseCompoundReason: iTermPromptOnCloseReason {
    /// Never holds a compound reason: adding one adds its children instead.
    private var children = [iTermPromptOnCloseReason]()

    override var hasReason: Bool {
        !children.isEmpty
    }

    /// One line per reason, each starting with a bullet, ordered by priority, lowest first. A reason
    /// whose message is the same as the one before it is left out. After each run of reasons of
    /// one class comes that class's footer, if it has one, and between such a footer and the next
    /// reason an empty line.
    override var message: String {
        it_betaAssert(Thread.isMainThread, "A compound prompt-on-close reason is read only on the main thread")
        // Swift's sort is stable, so reasons of equal priority keep the order in which they were
        // added.
        let sorted = children.sorted { Self.sortKey($0) < Self.sortKey($1) }

        var unique = [(reasonClass: iTermPromptOnCloseReason.Type, message: String)]()
        var previousMessage: String?
        for reason in sorted {
            let message = reason.message
            // Compared by UTF-16 code units, so a precomposed and a decomposed spelling of the
            // same name are different messages. Swift's == would find them equal.
            let repeatsPrevious = previousMessage.map { $0.utf16.elementsEqual(message.utf16) } ?? false
            if !repeatsPrevious {
                unique.append((type(of: reason), message))
            }
            previousMessage = message
        }

        var previousClass = unique.first?.reasonClass
        var lines = [String]()
        for (reasonClass, message) in unique {
            let formattedMessage = "• " + message
            if reasonClass != previousClass, let groupFooter = previousClass?.groupFooter() {
                lines += [groupFooter, "", formattedMessage]
            } else {
                lines.append(formattedMessage)
            }
            previousClass = reasonClass
        }
        if let groupFooter = previousClass?.groupFooter() {
            lines.append(groupFooter)
        }
        return lines.joined(separator: "\n")
    }

    override func add(_ reason: iTermPromptOnCloseReason?) {
        it_betaAssert(Thread.isMainThread, "Reasons are added to a compound prompt-on-close reason only on the main thread")
        guard let reason else {
            it_fatalError("A nil reason was added")
        }
        if let compound = reason as? iTermPromptOnCloseCompoundReason {
            for child in compound.children {
                add(child)
            }
        } else {
            children.append(reason)
        }
    }

    /// A compound reason is never held by another, so it is never sorted.
    override var priority: NSNumber? {
        it_fatalError("A compound reason has no priority")
    }

    private static func sortKey(_ reason: iTermPromptOnCloseReason) -> Double {
        guard let priority = reason.priority else {
            it_fatalError("\(type(of: reason)) has no priority")
        }
        return priority.doubleValue
    }
}

/// The base class of reasons that come from the profile’s prompt-on-close setting.
@objc(iTermPromptOnCloseProfileReason)
class iTermPromptOnCloseProfileReason: iTermPromptOnCloseReason {
    override class func groupFooter() -> String? {
        String(format: String(localized: "PromptOnCloseReason.ChangeSettingIn",
                              defaultValue: "You can change this setting in “%@”.",
                              comment: "Footer under the reasons iTerm2 asks for confirmation before closing sessions because of a profile setting. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."),
               SettingsPathReference.promptBeforeClosing.path)
    }
}

/// The profile asks before closing whatever is running.
@objc(iTermPromptOnCloseAlwaysReason)
final class iTermPromptOnCloseAlwaysReason: iTermPromptOnCloseProfileReason {
    private let name: String

    @objc(initWithProfileName:)
    init(profileName name: String) {
        self.name = name
        super.init()
    }

    override var message: String {
        String(format: String(localized: "PromptOnCloseReason.ProfileAlwaysPrompts",
                              defaultValue: "The profile “%@” always requires confirmation.",
                              comment: "Reason shown for a close or quit confirmation; %@ is a profile name"),
               name)
    }

    override var priority: NSNumber? {
        50
    }
}

/// The profile asks before closing when jobs other than the ones it lists are running.
@objc(iTermPromptOnCloseBlockedReason)
final class iTermPromptOnCloseBlockedReason: iTermPromptOnCloseProfileReason {
    private let name: String
    private let jobs: [String]

    @objc(initWithName:jobs:)
    init(name: String, jobs: [String]) {
        self.name = name
        self.jobs = jobs
        super.init()
    }

    override var message: String {
        let maxJobsToList = 3
        guard jobs.count > maxJobsToList else {
            return String(format: String(localized: "PromptOnCloseReason.RunningJobs",
                                         defaultValue: "A session with profile “%1$@” is running %2$@.",
                                         comment: "Reason shown for a close or quit confirmation; %1$@ is a profile name and %2$@ is a list of one to three job names like “vim, make, and ssh”"),
                          name,
                          ListFormatter.localizedString(byJoining: jobs))
        }
        // The format's %lld reads a 64-bit integer.
        let otherJobCount: Int64 = numericCast(jobs.count - maxJobsToList)
        return String.localizedStringWithFormat(String(localized: "PromptOnCloseReason.RunningManyJobs",
                                                       defaultValue: "A session with profile “%1$@” is running %2$@, and %3$lld other jobs.",
                                                       comment: "Reason shown for a close or quit confirmation; %1$@ is a profile name, %2$@ is a comma-separated list of three job names, and %3$lld is the number of additional jobs"),
                                                name,
                                                jobs.prefix(maxJobsToList).joined(separator: ", "),
                                                otherJobCount)
    }

    override var priority: NSNumber? {
        25
    }
}

/// A reason given by a fixed message, or by a closure that makes the message.
@objc(iTermPromptOnCloseMessageReason)
final class iTermPromptOnCloseMessageReason: iTermPromptOnCloseReason {
    /// Makes the message when it is shown. A message that names a place in Settings is made this
    /// way because finding that place's path can load the Settings window, which is not worth
    /// doing for a reason that is never shown.
    private let messageProvider: () -> String
    private let priorityValue: Double

    @objc(initWithMessage:priority:)
    init(message: String, priority: Double) {
        messageProvider = { message }
        priorityValue = priority
        super.init()
    }

    @objc(initWithMessageProvider:priority:)
    init(messageProvider: @escaping () -> String, priority: Double) {
        self.messageProvider = messageProvider
        priorityValue = priority
        super.init()
    }

    override var message: String {
        messageProvider()
    }

    override var priority: NSNumber? {
        NSNumber(value: priorityValue)
    }
}
