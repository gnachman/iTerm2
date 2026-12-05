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
                     GeneralSelectionPage(), GeneralTmuxPage()] as [SettingsPage] {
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
        let form = SettingsFormRenderer(context: context).render(GeneralSelectionPage().define())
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
        let form = SettingsFormRenderer(context: context).render(GeneralTmuxPage().define())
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
        XCTAssertEqual(popup.selectedTag(), 1)
    }
}
