import XCTest
@testable import iTerm2SharedARC

// These tests assume the English strings, as the rest of ModernTests does.
final class iTermPromptOnCloseReasonTests: XCTestCase {
    private func compound() -> iTermPromptOnCloseReason {
        return iTermPromptOnCloseReason.noReason()
    }

    private func pinned(_ tabNumber: Int32) -> iTermPromptOnCloseReason {
        return iTermPromptOnCloseReason.tabIsPinned(withNumber: tabNumber)
    }

    private var footer: String {
        "You can change this setting in “\(SettingsPathReference.promptBeforeClosing.path)”."
    }

    func testNoReasonHasNoReason() {
        XCTAssertFalse(compound().hasReason)
    }

    func testTabIsPinnedHasReasonAndIncludesTabNumber() {
        let reason: iTermPromptOnCloseReason = pinned(3)
        XCTAssertTrue(reason.hasReason)
        XCTAssertEqual(reason.message, "Tab #3 is pinned.")
    }

    func testCompoundContainsAddedReasonMessage() {
        let c = compound()
        c.add(pinned(7))
        XCTAssertTrue(c.hasReason)
        XCTAssertTrue(c.message.contains("Tab #7 is pinned."))
    }

    func testCompoundListsEveryPinnedTabSeparately() {
        let c = compound()
        c.add(pinned(1))
        c.add(pinned(2))
        c.add(pinned(3))
        XCTAssertTrue(c.message.contains("Tab #1 is pinned."))
        XCTAssertTrue(c.message.contains("Tab #2 is pinned."))
        XCTAssertTrue(c.message.contains("Tab #3 is pinned."))
    }

    func testCompoundDeduplicatesIdenticalMessages() {
        let c = compound()
        c.add(iTermPromptOnCloseReason.sessionIsLocked())
        c.add(iTermPromptOnCloseReason.sessionIsLocked())
        let occurrences = c.message.components(separatedBy: "This pane is locked.").count - 1
        XCTAssertEqual(occurrences, 1)
    }

    func testTabIsPinnedAndSessionIsLockedBothAppear() {
        let c = compound()
        c.add(iTermPromptOnCloseReason.sessionIsLocked())
        c.add(pinned(5))
        XCTAssertTrue(c.message.contains("This pane is locked."))
        XCTAssertTrue(c.message.contains("Tab #5 is pinned."))
    }

    private func blocked(_ jobs: [String], name: String = "Default") -> iTermPromptOnCloseReason {
        return iTermPromptOnCloseReason.profile([KEY_NAME: name], blockedByJobs: jobs)
    }

    private func always(_ name: String) -> iTermPromptOnCloseReason {
        return iTermPromptOnCloseReason.profileAlwaysPrompts([KEY_NAME: name])
    }

    func testBlockedByOneJob() {
        XCTAssertEqual(blocked(["vim"]).message,
                       "A session with profile “Default” is running vim.")
    }

    func testBlockedByManyJobsUsesSingularForOneExtraJob() {
        XCTAssertEqual(blocked(["a", "b", "c", "d"]).message,
                       "A session with profile “Default” is running a, b, c, and 1 other job.")
    }

    func testBlockedByManyJobsUsesPluralForSeveralExtraJobs() {
        XCTAssertEqual(blocked(["a", "b", "c", "d", "e"]).message,
                       "A session with profile “Default” is running a, b, c, and 2 other jobs.")
    }

    func testProfileReasonsShareOneFooter() {
        let c = compound()
        c.add(blocked(["vim"]))
        c.add(blocked(["make"]))
        XCTAssertEqual(c.message.components(separatedBy: footer).count - 1, 1)
    }

    // Three jobs is the most that are listed in full, through the list formatter.
    func testBlockedByThreeJobsListsThemAll() {
        let reason: iTermPromptOnCloseReason = blocked(["vim", "make", "ssh"])
        XCTAssertTrue(reason.hasReason)
        XCTAssertEqual(reason.message,
                       "A session with profile “Default” is running vim, make, and ssh.")
    }

    // Objective-C callers may pass a nil profile; the message then shows “(null)” for its name.
    func testBlockedWithNilProfile() {
        let reason: iTermPromptOnCloseReason = iTermPromptOnCloseReason.profile(nil, blockedByJobs: ["vim"])
        XCTAssertEqual(reason.message,
                       "A session with profile “(null)” is running vim.")
    }

    func testProfileAlwaysPrompts() {
        let reason: iTermPromptOnCloseReason = always("Work")
        XCTAssertTrue(reason.hasReason)
        XCTAssertEqual(reason.message, "The profile “Work” always requires confirmation.")
    }

    func testProfileAlwaysPromptsWithNilProfile() {
        XCTAssertEqual(iTermPromptOnCloseReason.profileAlwaysPrompts(nil).message,
                       "The profile “(null)” always requires confirmation.")
    }

    // A hand-edited profile can hold a name that is not a string. It is shown by its description.
    func testProfileAlwaysPromptsWithNonStringName() {
        let profile: [AnyHashable: Any] = [KEY_NAME: NSNumber(value: 5)]
        XCTAssertEqual(iTermPromptOnCloseReason.profileAlwaysPrompts(profile).message,
                       "The profile “5” always requires confirmation.")
    }

    func testAlwaysConfirmQuitPreferenceEnabled() {
        let reason: iTermPromptOnCloseReason = iTermPromptOnCloseReason.alwaysConfirmQuitPreferenceEnabled()
        XCTAssertTrue(reason.hasReason)
        XCTAssertEqual(reason.message,
                       "“\(SettingsPathReference.confirmQuit.path)” is enabled and there is at least one terminal window.")
    }

    func testAlwaysConfirmQuitPreferenceEvenIfThereAreNoWindowsEnabled() {
        let reason: iTermPromptOnCloseReason = iTermPromptOnCloseReason.alwaysConfirmQuitPreferenceEvenIfThereAreNoWindowsEnabled()
        XCTAssertTrue(reason.hasReason)
        XCTAssertEqual(reason.message,
                       "“\(SettingsPathReference.confirmQuit.path)” and “\(SettingsPathReference.confirmQuitEvenIfThereAreNoWindows.path)” are enabled.")
    }

    func testClosingMultipleSessionsPreferenceEnabled() {
        let reason: iTermPromptOnCloseReason = iTermPromptOnCloseReason.closingMultipleSessionsPreferenceEnabled()
        XCTAssertTrue(reason.hasReason)
        XCTAssertEqual(reason.message,
                       "“\(SettingsPathReference.confirmClosingMultipleSessions.path)” is enabled.")
    }

    func testTmuxClientsAlwaysPrompt() {
        let reason: iTermPromptOnCloseReason = iTermPromptOnCloseReason.tmuxClientsAlwaysPromptBecauseJobsAreNotExposed()
        XCTAssertTrue(reason.hasReason)
        XCTAssertEqual(reason.message,
                       "A tmux session is configured to prompt if jobs are running, but tmux doesn’t expose the process tree.")
    }

    func testSessionIsLocked() {
        let reason: iTermPromptOnCloseReason = iTermPromptOnCloseReason.sessionIsLocked()
        XCTAssertTrue(reason.hasReason)
        XCTAssertEqual(reason.message, "This pane is locked.")
    }

    // The tab number is formatted without digit grouping.
    func testTabIsPinnedWithLargeNumbers() {
        XCTAssertEqual(pinned(1234).message, "Tab #1234 is pinned.")
        XCTAssertEqual(pinned(Int32.max).message, "Tab #2147483647 is pinned.")
    }

    func testEmptyCompoundHasEmptyMessage() {
        XCTAssertEqual(compound().message, "")
    }

    // One reason of each kind, added out of order. The message lists them by priority, lowest
    // first, with the footer after each run of profile reasons of one class.
    func testCompoundOrdersByPriorityAndPlacesFooters() {
        let c = compound()
        c.add(iTermPromptOnCloseReason.closingMultipleSessionsPreferenceEnabled())
        c.add(pinned(2))
        c.add(blocked(["vim"], name: "A"))
        c.add(always("P"))
        c.add(iTermPromptOnCloseReason.sessionIsLocked())
        c.add(iTermPromptOnCloseReason.alwaysConfirmQuitPreferenceEnabled())
        c.add(iTermPromptOnCloseReason.tmuxClientsAlwaysPromptBecauseJobsAreNotExposed())
        c.add(blocked(["make"], name: "B"))
        let expected = [
            "• A session with profile “A” is running vim.",
            "• A session with profile “B” is running make.",
            footer,
            "",
            "• The profile “P” always requires confirmation.",
            footer,
            "",
            "• Tab #2 is pinned.",
            "• This pane is locked.",
            "• A tmux session is configured to prompt if jobs are running, but tmux doesn’t expose the process tree.",
            "• “\(SettingsPathReference.confirmClosingMultipleSessions.path)” is enabled.",
            "• “\(SettingsPathReference.confirmQuit.path)” is enabled and there is at least one terminal window.",
        ].joined(separator: "\n")
        XCTAssertEqual(c.message, expected)
    }

    // A message that ends with a profile reason ends with its footer.
    func testCompoundEndingWithProfileReasonEndsWithFooter() {
        let c = compound()
        c.add(always("P"))
        XCTAssertEqual(c.message, "• The profile “P” always requires confirmation.\n" + footer)
    }

    // Reasons of equal priority keep the order in which they were added.
    func testCompoundKeepsInsertionOrderForEqualPriority() {
        let c = compound()
        c.add(pinned(3))
        c.add(pinned(1))
        c.add(pinned(2))
        XCTAssertEqual(c.message, "• Tab #3 is pinned.\n• Tab #1 is pinned.\n• Tab #2 is pinned.")
    }

    // A message that was already shown is dropped, even when other messages came between the two.
    func testCompoundDropsEveryRepeatedMessage() {
        let c = compound()
        c.add(always("X"))
        c.add(always("X"))
        c.add(always("Y"))
        c.add(always("X"))
        XCTAssertEqual(c.message,
                       ["• The profile “X” always requires confirmation.",
                        "• The profile “Y” always requires confirmation.",
                        footer].joined(separator: "\n"))
    }

    // Sessions of one profile running vim, make and vim give the vim line once. The dropped repeat
    // leaves the run of job reasons whole, so that run still has one footer, and the footer after
    // the always-prompt reason that follows still ends the message.
    func testCompoundShowsRepeatedJobOnceAndKeepsFooters() {
        let c = compound()
        c.add(blocked(["vim"]))
        c.add(always("P"))
        c.add(blocked(["make"]))
        c.add(blocked(["vim"]))
        XCTAssertEqual(c.message,
                       ["• A session with profile “Default” is running vim.",
                        "• A session with profile “Default” is running make.",
                        footer,
                        "",
                        "• The profile “P” always requires confirmation.",
                        footer].joined(separator: "\n"))
    }

    // Adding a compound reason adds its children, so nesting does not change the message.
    func testAddingCompoundAddsItsChildren() {
        let inner = compound()
        inner.add(pinned(4))
        inner.add(iTermPromptOnCloseReason.sessionIsLocked())
        let outer = compound()
        outer.add(inner)
        XCTAssertTrue(outer.hasReason)
        XCTAssertEqual(outer.message, "• Tab #4 is pinned.\n• This pane is locked.")
    }

    func testAddingEmptyCompoundAddsNothing() {
        let outer = compound()
        outer.add(compound())
        XCTAssertFalse(outer.hasReason)
        XCTAssertEqual(outer.message, "")
    }
}
