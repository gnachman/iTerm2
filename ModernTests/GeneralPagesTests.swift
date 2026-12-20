//
//  GeneralPagesTests.swift
//  ModernTests
//
//  The new Settings window's pages under General.
//

import XCTest
@testable import iTerm2SharedARC

final class GeneralPagesTests: XCTestCase {
    func testPagesValidate() {
        for page in [GeneralClosingPage(), GeneralSoftwareUpdatePage(), GeneralExperimentalPage(),
                     ClipboardPage(), IntegrationsTmuxPage(), IntegrationsShellPage(), IntegrationsSSHPage(),
                     GeneralScriptingPage(), AppearanceWindowsPage(),
                     GeneralStartupPage(), GeneralPerformancePage(), GeneralSettingsPage()] as [SettingsPage] {
            XCTAssertEqual(page.define().validate(), [], "\(type(of: page))")
        }
    }

    /// A nightly build can't switch to beta updates, and says so.
    func testNightlyBuildCantUpdateToBetas() throws {
        let context = FakeSettingsConditionContext()
        context.states = [GeneralSoftwareUpdatePage.isNightlyBuild]
        let form = SettingsFormRenderer(context: context).render(GeneralSoftwareUpdatePage().define())
        form.refresh(in: context)
        let beta = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Bool>.checkTestRelease)) as? NSButton)
        XCTAssertFalse(beta.isEnabled)
        context.states = []
        form.refresh(in: context)
        XCTAssertTrue(beta.isEnabled)
    }

    /// “Even if there are no windows” goes with confirming quitting.
    func testEvenIfNoWindowsRefinesConfirmQuit() throws {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Bool>.promptOnQuit)] = false
        let form = SettingsFormRenderer(context: context).render(GeneralClosingPage().define())
        form.refresh(in: context)
        let refinement = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Bool>.promptOnQuitEvenIfThereAreNoWindows)) as? NSButton)
        XCTAssertFalse(refinement.isEnabled)
    }

    /// The word characters field or the regular expression field, by mode; neither when double-
    /// click uses smart selection.
    func testWordSelection() throws {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Int>.wordSelectionMode)] = 1
        context.values[SettingReference(GlobalKey<Bool>.doubleClickPerformsSmartSelection)] = false
        let form = SettingsFormRenderer(context: context).render(ClipboardPage().define())
        form.refresh(in: context)
        let list = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<String>.wordCharacters)) as? NSControl)
        let regex = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<String>.wordSelectionRegexPattern)) as? NSControl)
        XCTAssertTrue(list.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(regex.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(regex.isEnabled)
        context.values[SettingReference(GlobalKey<Bool>.doubleClickPerformsSmartSelection)] = true
        form.refresh(in: context)
        XCTAssertFalse(regex.isEnabled, "Double-click selects with smart selection instead")
    }

    /// The checkbox and menu share where tmux windows open, as in the classic window.
    func testTmuxWindows() throws {
        let context = FakeSettingsConditionContext()
        let openIn = SettingReference(GlobalKey<Int>.openTmuxWindowsIn)
        context.values[openIn] = 0
        let form = SettingsFormRenderer(context: context).render(IntegrationsTmuxPage().define())
        form.refresh(in: context)
        let checkbox = try XCTUnwrap(form.control(forNodeIdentifier: "general.tmux.tabsInAttachingWindow") as? NSButton)
        let popup = try XCTUnwrap(form.control(forNodeIdentifier: "general.tmux.unrecognizedWindows") as? NSPopUpButton)
        XCTAssertEqual(checkbox.state, .off)
        XCTAssertTrue(popup.isEnabled)
        XCTAssertEqual(popup.selectedTag(), 0)
        context.values[openIn] = 2
        form.refresh(in: context)
        XCTAssertEqual(checkbox.state, .on)
        XCTAssertFalse(popup.isEnabled, "Tabs go in the attaching window")
        XCTAssertEqual(popup.selectedTag(), 0, "The choice that comes back when the checkbox is turned off")
    }

    /// Turning “tabs in the attaching window” on and off again brings back the menu's choice, as
    /// in the classic window, rather than always tabs in a new window.
    func testTmuxCheckboxRestoresTheMenusChoice() throws {
        let context = FakeSettingsConditionContext()
        let openIn = SettingReference(GlobalKey<Int>.openTmuxWindowsIn)
        context.values[openIn] = 0
        let form = SettingsFormRenderer(context: context).render(IntegrationsTmuxPage().define())
        form.refresh(in: context)
        let checkbox = try XCTUnwrap(form.control(forNodeIdentifier: "general.tmux.tabsInAttachingWindow") as? NSButton)
        let popup = try XCTUnwrap(form.control(forNodeIdentifier: "general.tmux.unrecognizedWindows") as? NSPopUpButton)
        checkbox.performClick(nil)
        XCTAssertEqual(context.values[openIn] as? Int, 2)
        form.refresh(in: context)
        XCTAssertEqual(popup.selectedTag(), 0, "The menu keeps showing the choice that comes back")
        checkbox.performClick(nil)
        XCTAssertEqual(context.values[openIn] as? Int, 0)
    }

    /// The menu shows it's changed when its choice isn't the default, Windows.
    func testTmuxMenuIndicatesAChangedChoice() throws {
        let wasOn = iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyIndicateNonDefaultValues)
        defer { iTermPreferences.setBool(wasOn, forKey: kPreferenceKeyIndicateNonDefaultValues) }
        let context = FakeSettingsConditionContext()
        let openIn = SettingReference(GlobalKey<Int>.openTmuxWindowsIn)
        context.values[openIn] = 1
        let form = SettingsFormRenderer(context: context).render(IntegrationsTmuxPage().define())
        form.refresh(in: context)
        let popup = try XCTUnwrap(form.control(forNodeIdentifier: "general.tmux.unrecognizedWindows") as? NSPopUpButton)
        XCTAssertEqual(form.nonDefaultIndicator(for: popup)?.isHidden, false)
        context.values[openIn] = 0
        form.refresh(in: context)
        XCTAssertEqual(form.nonDefaultIndicator(for: popup)?.isHidden ?? true, true)
    }

    /// The menu's choice comes back after the checkbox is turned on elsewhere (another window, a
    /// script), though the page also asks the menu what it shows with every setting at its
    /// default, for the indicator of changed settings.
    func testTmuxCheckboxRestoresTheChoiceNotTheDefault() throws {
        let wasOn = iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyIndicateNonDefaultValues)
        defer { iTermPreferences.setBool(wasOn, forKey: kPreferenceKeyIndicateNonDefaultValues) }
        let context = FakeSettingsConditionContext()
        let openIn = SettingReference(GlobalKey<Int>.openTmuxWindowsIn)
        context.values[openIn] = 1
        let form = SettingsFormRenderer(context: context).render(IntegrationsTmuxPage().define())
        form.refresh(in: context)
        let checkbox = try XCTUnwrap(form.control(forNodeIdentifier: "general.tmux.tabsInAttachingWindow") as? NSButton)
        let popup = try XCTUnwrap(form.control(forNodeIdentifier: "general.tmux.unrecognizedWindows") as? NSPopUpButton)
        context.values[openIn] = 2
        form.refresh(in: context)
        XCTAssertEqual(popup.selectedTag(), 1)
        checkbox.performClick(nil)
        XCTAssertEqual(context.values[openIn] as? Int, 1)
    }

    /// Window placement is a radio group showing the stored choice and storing the one chosen.
    func testWindowPlacementRadioButtons() throws {
        let context = FakeSettingsConditionContext()
        let placement = SettingReference(GlobalKey<Int>.windowPlacement)
        context.values[placement] = 2
        let form = SettingsFormRenderer(context: context).render(AppearanceWindowsPage().define())
        form.refresh(in: context)
        let group = try XCTUnwrap(form.control(for: placement) as? SettingsFormRadioGroup)
        XCTAssertEqual(group.radioButtons.map(\.tag), [3, 0, 2, 1])
        XCTAssertEqual(group.radioButtons.filter { $0.state == .on }.map(\.tag), [2])
        XCTAssertTrue(group.radioButtons.allSatisfy { !($0.toolTip ?? "").isEmpty }, "Each choice explains itself")
        let smart = try XCTUnwrap(group.radioButtons.first { $0.tag == 1 })
        smart.performClick(nil)
        XCTAssertEqual(context.values[placement] as? Int, 1)
        XCTAssertEqual(group.radioButtons.filter { $0.state == .on }.map(\.tag), [1])
    }

    /// The startup policy menu stands for two settings, as in the classic window.
    func testStartupPolicy() throws {
        let context = FakeSettingsConditionContext()
        let arrangement = SettingReference(GlobalKey<Bool>.openArrangementAtStartup)
        let noWindows = SettingReference(GlobalKey<Bool>.openNoWindowsAtStartup)
        context.values[arrangement] = false
        context.values[noWindows] = true
        let form = SettingsFormRenderer(context: context).render(GeneralStartupPage().define())
        form.refresh(in: context)
        let popup = try XCTUnwrap(form.control(forNodeIdentifier: "general.startup.policy") as? NSPopUpButton)
        XCTAssertEqual(popup.selectedTag(), 2)
        popup.selectItem(withTag: 0)
        _ = popup.target?.perform(popup.action, with: popup)
        XCTAssertEqual(context.values[arrangement] as? Bool, false)
        XCTAssertEqual(context.values[noWindows] as? Bool, false)
        // “Always open a window” is for the system policy.
        let alwaysOpen = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Bool>.alwaysOpenWindowAtStartup)) as? NSButton)
        XCTAssertTrue(alwaysOpen.isEnabled)
    }

    /// The warning about macOS not restoring windows shows only when it matters.
    func testSystemRestorationWarning() throws {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Bool>.openArrangementAtStartup)] = false
        context.values[SettingReference(GlobalKey<Bool>.openNoWindowsAtStartup)] = false
        context.states = [GeneralStartupPage.systemRestorationDisabled]
        let form = SettingsFormRenderer(context: context).render(GeneralStartupPage().define())
        form.refresh(in: context)
        let button = try XCTUnwrap(form.control(forNodeIdentifier: "general.startup.openSystemSettings"))
        XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
        let sameSpaces = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Bool>.restoreWindowsToSameSpaces)) as? NSButton)
        XCTAssertFalse(sameSpaces.isEnabled)
        context.states = []
        form.refresh(in: context)
        XCTAssertTrue(button.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(sameSpaces.isEnabled)
    }

    /// The slider shows how many sessions process output at once; automatic (stored as 0) shows
    /// the number it stands for, disabled, and turning it off starts from that number.
    func testConcurrentSessions() throws {
        let context = FakeSettingsConditionContext()
        let concurrency = SettingReference(GlobalKey<Int>.maximumConcurrentTokenExecutions)
        context.values[concurrency] = 0
        context.states = [GeneralPerformancePage.limitApplies]
        let form = SettingsFormRenderer(context: context).render(GeneralPerformancePage().define())
        form.refresh(in: context)
        let slider = try XCTUnwrap(form.control(forNodeIdentifier: "MaximumConcurrentTokenExecutions") as? NSSlider)
        let automatic = try XCTUnwrap(form.control(forNodeIdentifier: "MaximumConcurrentTokenExecutionsAutomatic") as? NSButton)
        XCTAssertEqual(automatic.state, .on)
        XCTAssertFalse(slider.isEnabled)
        XCTAssertEqual(slider.integerValue, ExecutionPermits.automaticCapacity)
        XCTAssertEqual(slider.minValue, Double(ExecutionPermits.minimumCapacity))
        XCTAssertEqual(slider.maxValue, Double(ExecutionPermits.maximumCapacity))

        automatic.performClick(nil)
        XCTAssertEqual(context.values[concurrency] as? Int, ExecutionPermits.automaticCapacity)
        XCTAssertTrue(slider.isEnabled)

        slider.doubleValue = slider.minValue
        _ = slider.target?.perform(slider.action, with: slider)
        XCTAssertEqual(context.values[concurrency] as? Int, ExecutionPermits.minimumCapacity)

        // Where the limit does nothing, neither does either control.
        context.states = []
        form.refresh(in: context)
        XCTAssertFalse(slider.isEnabled)
        XCTAssertFalse(automatic.isEnabled)
    }

    /// The scripts folder field goes with its checkbox.
    func testCustomScriptsFolder() throws {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Bool>.enableAPIServer)] = true
        context.values[SettingReference(GlobalKey<Bool>.useCustomScriptsFolder)] = false
        context.values[SettingReference(GlobalKey<String>.customScriptsFolder)] = "/tmp"
        let form = SettingsFormRenderer(context: context).render(GeneralScriptingPage().define())
        form.refresh(in: context)
        let folder = try XCTUnwrap(form.control(forNodeIdentifier: "general.magic.customScriptsFolder") as? SettingsFolderField)
        XCTAssertEqual(folder.path, "/tmp")
        XCTAssertNil(folder.isValidShown, "No verdict on a folder that isn't used")
        context.values[SettingReference(GlobalKey<Bool>.useCustomScriptsFolder)] = true
        form.refresh(in: context)
        XCTAssertNotNil(folder.isValidShown)
    }

    /// The scripts folder holds AppleScripts too, so it can be changed with the Python API off.
    func testCustomScriptsFolderIsEnabledWithTheAPIOff() throws {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Bool>.enableAPIServer)] = false
        context.values[SettingReference(GlobalKey<Bool>.useCustomScriptsFolder)] = true
        context.values[SettingReference(GlobalKey<String>.customScriptsFolder)] = "/tmp"
        let form = SettingsFormRenderer(context: context).render(GeneralScriptingPage().define())
        form.refresh(in: context)
        let checkbox = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Bool>.useCustomScriptsFolder)) as? NSButton)
        XCTAssertTrue(checkbox.isEnabled)
        let folder = try XCTUnwrap(form.control(forNodeIdentifier: "general.magic.customScriptsFolder") as? SettingsFolderField)
        XCTAssertNotNil(folder.isValidShown, "The folder in use is checked")
    }

    /// The permission lists can be changed with the Python API off, so a grant can be revoked
    /// without turning the API on (which would make it usable again), as in the classic window.
    func testPermissionsAreUsableWithTheAPIOff() throws {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Bool>.enableAPIServer)] = false
        let form = SettingsFormRenderer(context: context).render(GeneralScriptingPage().define())
        form.refresh(in: context)
        let permissions = try XCTUnwrap(form.control(forNodeIdentifier: "general.integrations.permissions") as? ScriptingPermissionsView)
        XCTAssertEqual(permissions.alphaValue, 1)
        // Laid out without a window, it has no size of its own.
        permissions.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let middle = NSPoint(x: permissions.frame.midX, y: permissions.frame.midY)
        XCTAssertNotNil(permissions.hitTest(middle), "It takes clicks")
    }

    /// Saving to the custom folder is offered only for a folder that can be saved to, and the
    /// save menu shows “Manually” until a choice is made.
    func testSaveChanges() throws {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Bool>.loadPrefsFromCustomFolder)] = true
        context.values[SettingReference(GlobalKey<Bool>.noSyncNeverRemindPrefsChangesLostForFile)] = false
        let form = SettingsFormRenderer(context: context).render(GeneralSettingsPage().define())
        form.refresh(in: context)
        let popup = try XCTUnwrap(form.control(forNodeIdentifier: "NoSyncNeverRemindPrefsChangesLostForFile_selection") as? NSPopUpButton)
        let saveNow = try XCTUnwrap(form.control(forNodeIdentifier: "general.settings.saveNow") as? NSButton)
        XCTAssertEqual(popup.selectedTag(), 1)
        XCTAssertFalse(popup.isEnabled)
        XCTAssertFalse(saveNow.isEnabled)

        context.states = [GeneralSettingsPage.customFolderIsWritable]
        form.refresh(in: context)
        XCTAssertTrue(popup.isEnabled)
        XCTAssertTrue(saveNow.isEnabled)
        popup.selectItem(withTag: 0)
        _ = popup.target?.perform(popup.action, with: popup)
        XCTAssertEqual(context.values[SettingReference(GlobalKey<Bool>.noSyncNeverRemindPrefsChangesLostForFile)] as? Bool, true)
        XCTAssertEqual(context.values[SettingReference(GlobalKey<Int>.noSyncNeverRemindPrefsChangesLostForFileSelection)] as? Int, 0)
    }

    /// Export and Import share a row.
    func testBackupButtonsShareARow() throws {
        let context = FakeSettingsConditionContext()
        let form = SettingsFormRenderer(context: context).render(GeneralSettingsPage().define())
        form.refresh(in: context)
        let export = try XCTUnwrap(form.control(forNodeIdentifier: "general.settings.exportAll"))
        let importButton = try XCTUnwrap(form.control(forNodeIdentifier: "general.settings.importAll"))
        XCTAssertTrue(export.superview === importButton.superview)
    }
}
