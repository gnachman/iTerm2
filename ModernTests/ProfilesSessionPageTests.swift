//
//  ProfilesSessionPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Session page.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesSessionPageTests: XCTestCase {
    private let guid = "ProfilesSessionPageTests"

    private func makeModel(_ values: [String: Any] = [:]) -> ProfileModel {
        let model = ProfileModel(name: "ProfilesSessionPageTests")!
        var profile: [String: Any] = [KEY_GUID: guid, KEY_NAME: "Session"]
        profile.merge(values) { _, new in new }
        model.addBookmark(profile)
        model.setDefaultByGuid(guid)
        return model
    }

    private func show(_ model: ProfileModel, page: SettingsPage = ProfilesSessionPage()) -> SettingsPageViewController {
        XCTAssertEqual(page.define().validate(), [])
        let controller = SettingsPageViewController(page: page, profileModel: model)
        controller.select(profileGuid: guid)
        _ = controller.view
        return controller
    }

    private func profile(_ model: ProfileModel) throws -> [AnyHashable: Any] {
        try XCTUnwrap(model.bookmark(withGuid: guid))
    }

    private func set(_ value: Any, _ key: String, in model: ProfileModel, controller: SettingsPageViewController) throws {
        iTermProfilePreferences.setObject(value, forKey: key, inProfile: try profile(model), model: model)
        controller.form?.refresh(in: controller)
    }

    private func control<T>(_ controller: SettingsPageViewController, _ key: ProfileKey<T>) throws -> NSView {
        try XCTUnwrap(controller.form?.control(for: SettingReference(key)))
    }

    private func node(_ controller: SettingsPageViewController, _ id: String) throws -> NSView {
        try XCTUnwrap(controller.form?.control(forNodeIdentifier: id))
    }

    /// The jobs list is for “If There Are Jobs Besides These”; + and − edit it.
    func testJobsToIgnore() throws {
        let model = makeModel([KEY_PROMPT_CLOSE: 0, KEY_JOBS: ["vim"]])
        let controller = show(model)
        let jobs = try XCTUnwrap(try node(controller, "session.jobs") as? JobsToIgnoreEditor)
        XCTAssertEqual(jobs.shownJobs, ["vim"])
        XCTAssertTrue(jobs.isHiddenOrHasHiddenAncestor, "Only for “If There Are Jobs Besides These”")
        try set(Int(PROMPT_EX_JOBS), KEY_PROMPT_CLOSE, in: model, controller: controller)
        XCTAssertFalse(jobs.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(jobs.tableView.isEnabled)
        jobs.addJob()
        XCTAssertEqual(try profile(model)[KEY_JOBS] as? [String], ["vim", "Job Name"])
        jobs.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        jobs.removeJob()
        XCTAssertEqual(try profile(model)[KEY_JOBS] as? [String], ["Job Name"])
    }

    /// Warning about short-lived sessions is a silenced warning, per profile, and only means
    /// something when sessions close when they end.
    func testShortLivedSessionsWarning() throws {
        let identifier = iTermPreferences.warningIdentifier(forNeverWarnAboutShortLivedSessions: guid)
        iTermWarning.unsilenceIdentifier(identifier)
        defer {
            iTermWarning.unsilenceIdentifier(identifier)
        }
        let model = makeModel([KEY_SESSION_END_ACTION: Int(iTermSessionEndAction.default.rawValue)])
        let controller = show(model)
        let checkbox = try XCTUnwrap(try node(controller, "session.warnAboutShortLivedSessions") as? NSButton)
        XCTAssertEqual(checkbox.state, .on)
        XCTAssertFalse(checkbox.isEnabled)
        try set(Int(iTermSessionEndAction.close.rawValue), KEY_SESSION_END_ACTION, in: model, controller: controller)
        XCTAssertTrue(checkbox.isEnabled)
        checkbox.performClick(nil)
        XCTAssertTrue(iTermWarning.identifierIsSilenced(identifier))
    }

    /// Turning archiving on with no folder chooses the default one.
    func testArchivingChoosesAFolder() throws {
        let model = makeModel([KEY_ARCHIVE: false, KEY_ARCHIVEDIR: ""])
        let controller = show(model, page: ProfilesLogsPage())
        let archive = try XCTUnwrap(try control(controller, ProfileKey<Bool>.archiveOnClosure) as? NSButton)
        archive.performClick(nil)
        let folder = try XCTUnwrap(try profile(model)[KEY_ARCHIVEDIR] as? String)
        XCTAssertFalse(folder.isEmpty)
    }

    /// A folder chosen in the sheet goes to the profile the sheet was opened for; if another
    /// profile is shown by then (chosen in the Profiles window), it isn't stored in that one.
    func testChosenFolderGoesOnlyToTheProfileItWasChosenFor() throws {
        let model = makeModel([KEY_AUTOLOG: true, KEY_LOGDIR: "/tmp/before"])
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Other", KEY_AUTOLOG: true, KEY_LOGDIR: "/tmp/other"])
        let controller = show(model, page: ProfilesLogsPage())
        let chooser = try XCTUnwrap(try node(controller, "session.logFolder") as? FolderChooser)
        chooser.finishChoosing("/tmp/chosen", profileGuid: guid)
        XCTAssertEqual(try profile(model)[KEY_LOGDIR] as? String, "/tmp/chosen")
        controller.select(profileGuid: "other")
        chooser.finishChoosing("/tmp/late", profileGuid: guid)
        XCTAssertEqual(model.bookmark(withGuid: "other")?[KEY_LOGDIR] as? String, "/tmp/other")
        XCTAssertEqual(try profile(model)[KEY_LOGDIR] as? String, "/tmp/chosen")
    }

    /// UI Elements says its settings need shell integration with the same note as Terminal: a
    /// button that explains, shown only until command history has been used.
    func testUIElementsShellIntegrationNote() throws {
        let controller = show(makeModel(), page: ProfilesUIElementsPage())
        let note = try XCTUnwrap(try node(controller, "uiElements.shellIntegrationRequired") as? ShellIntegrationRequiredNote)
        XCTAssertEqual(note.isHiddenOrHasHiddenAncestor,
                       iTermShellHistoryController.sharedInstance().commandHistoryHasEverBeenUsed())
    }

    /// A folder shows whether it can be written to.
    func testFolderWritability() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let model = makeModel([KEY_AUTOLOG: true, KEY_LOGDIR: directory.path])
        let controller = show(model, page: ProfilesLogsPage())
        let chooser = try XCTUnwrap(try node(controller, "session.logFolder") as? FolderChooser)
        XCTAssertEqual(chooser.path, directory.path)
        XCTAssertEqual(chooser.isWritableShown, true)
        try set("/nonexistent/folder", KEY_LOGDIR, in: model, controller: controller)
        XCTAssertEqual(chooser.isWritableShown, false)
        try set(false, KEY_AUTOLOG, in: model, controller: controller)
        XCTAssertNil(chooser.isWritableShown, "Nothing to say while logging is off")
    }

    /// The progress bar can't be taller than the top margin.
    func testProgressBarHeightIsLimitedByTheMargin() throws {
        let model = makeModel([KEY_ENABLE_PROGRESS_BARS: true])
        let controller = show(model, page: ProfilesUIElementsPage())
        let field = try XCTUnwrap(try control(controller, ProfileKey<Int>(KEY_PROGRESS_BAR_HEIGHT)) as? SettingsFormTextField)
        let margin = Int(iTermPreferences.topBottomMargins())
        try XCTSkipIf(margin < 2, "The test host's top margin leaves no room to clamp")
        field.stringValue = String(margin + 50)
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual((try profile(model)[KEY_PROGRESS_BAR_HEIGHT] as? NSNumber)?.intValue, margin)
    }

    /// Buffering input with no trigger to stop it gets a warning.
    func testBufferWarning() throws {
        let model = makeModel([KEY_BUFFER_BY_DEFAULT: false])
        let controller = show(model)
        let warning = try XCTUnwrap(controller.view.firstDescendant {
            ($0 as? NSTextField)?.stringValue.contains("trigger to stop buffering") == true
        })
        XCTAssertTrue(warning.isHiddenOrHasHiddenAncestor)
        try set(true, KEY_BUFFER_BY_DEFAULT, in: model, controller: controller)
        XCTAssertFalse(warning.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(ProfilesSessionPage.hasUnbufferTrigger(nil))
    }

    /// The timestamp style stays editable with timestamps off: View › Show Timestamps uses it.
    func testTimestampStyleIsAlwaysEditable() throws {
        let controller = show(makeModel([KEY_TIMESTAMPS_VISIBLE: false]), page: ProfilesUIElementsPage())
        let style = try XCTUnwrap(try control(controller, ProfileKey<Int>.timestampsStyle) as? NSControl)
        XCTAssertTrue(style.isEnabled)
    }

    /// The snippets filter is a token field of tags, stored as an array.
    func testSnippetsFilter() throws {
        let model = makeModel([KEY_SNIPPETS_FILTER: ["git"]])
        let controller = show(model, page: ProfilesGeneralPage())
        let field = try XCTUnwrap(try control(controller, ProfileKey<[Any]>.snippetsFilter) as? SettingsFormTokenField)
        XCTAssertEqual(field.tokens, ["git"])
        XCTAssertNotNil(field.completions)
        field.objectValue = ["git", "docker"]
        field.onChange?()
        XCTAssertEqual(try profile(model)[KEY_SNIPPETS_FILTER] as? [String], ["git", "docker"])
    }

    func testSleepStatusText() {
        XCTAssertEqual(SleepStatusLabel.text(holding: 0, requesting: 0), "No sessions are currently preventing sleep.")
        XCTAssertEqual(SleepStatusLabel.text(holding: 2, requesting: 2), "2 sessions are currently preventing sleep.")
        XCTAssertEqual(SleepStatusLabel.text(holding: 0, requesting: 3),
                       "3 sessions would prevent sleep, but it is disabled while on battery.")
    }

    /// Edit Session can't change what only matters when a session starts.
    func testEditSessionCantChangeWhatsSetAtStart() throws {
        let context = FakeSettingsConditionContext()
        context.isEditingCurrentSession = true
        for (page, keys) in [(ProfilesSessionPage() as SettingsPage, [ProfileKey<Bool>.defaultPaneLocked, .bufferInputByDefault]),
                             (ProfilesLogsPage(), [.automaticallyLog, .archiveOnClosure])] {
            let form = SettingsFormRenderer(context: context).render(page.define())
            form.refresh(in: context)
            for key in keys {
                XCTAssertFalse(try XCTUnwrap(form.control(for: SettingReference(key)) as? NSControl).isEnabled, key.name)
            }
        }
        let text = SettingsFormRenderer(context: context).render(ProfilesTextPage().define())
        text.refresh(in: context)
        XCTAssertTrue(try XCTUnwrap(text.control(for: SettingReference(ProfileKey<Bool>.reduceFlicker)) as? NSControl).isEnabled)
    }

    /// tmux sessions don't have status bars of their own.
    func testTmuxHasNoStatusBar() throws {
        let context = FakeSettingsConditionContext()
        context.isEditingCurrentSession = true
        context.isEditingTmuxSession = true
        let form = SettingsFormRenderer(context: context).render(ProfilesUIElementsPage().define())
        form.refresh(in: context)
        XCTAssertFalse(try XCTUnwrap(form.control(for: SettingReference(ProfileKey<Bool>.showStatusBar)) as? NSControl).isEnabled)
    }

    /// A browser profile has no jobs, idle codes and the like: only the settings that
    /// make sense for it show, and prompting before closing is always or never.
    func testBrowserProfilesShowOnlyWhatAppliesToThem() throws {
        let context = FakeSettingsConditionContext()
        context.profileType = .browser
        context.values[SettingReference(ProfileKey<Int>.promptBeforeClosing2)] = 1
        let form = SettingsFormRenderer(context: context).render(ProfilesSessionPage().define())
        form.refresh(in: context)
        let terminalPrompt = try XCTUnwrap(form.control(for: SettingReference(ProfileKey<Int>.promptBeforeClosing2)))
        XCTAssertTrue(terminalPrompt.isHiddenOrHasHiddenAncestor)
        let browserPrompt = try XCTUnwrap(form.control(forNodeIdentifier: "session.promptBeforeClosing.browser") as? NSPopUpButton)
        XCTAssertFalse(browserPrompt.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(browserPrompt.itemArray.map(\.tag), [0, 1])
        XCTAssertEqual(browserPrompt.selectedTag(), 1)
        for setting in [SettingReference(ProfileKey<Int>.closeSessionsOnEnd), SettingReference(ProfileKey<Bool>.sendCodeWhenIdle)] {
            let control = try XCTUnwrap(form.control(for: setting), "\(setting)")
            XCTAssertTrue(control.isHiddenOrHasHiddenAncestor, "\(setting)")
        }
        context.profileType = .terminal
        form.refresh(in: context)
        XCTAssertFalse(terminalPrompt.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(browserPrompt.isHiddenOrHasHiddenAncestor)
    }
}

private extension NSView {
    func firstDescendant(where predicate: (NSView) -> Bool) -> NSView? {
        for subview in subviews {
            if predicate(subview) {
                return subview
            }
            if let found = subview.firstDescendant(where: predicate) {
                return found
            }
        }
        return nil
    }
}
