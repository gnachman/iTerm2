//
//  ProfilesSemanticHistoryPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Semantic History page.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesSemanticHistoryPageTests: XCTestCase {
    private let guid = "ProfilesSemanticHistoryPageTests"

    private func makeModel() -> ProfileModel {
        let model = ProfileModel(name: "ProfilesSemanticHistoryPageTests")!
        model.addBookmark([KEY_GUID: guid, KEY_NAME: "Semantic History"])
        model.setDefaultByGuid(guid)
        return model
    }

    /// Choosing an action stores it, and an action that takes text shows the field for it.
    func testChoosingAnAction() throws {
        XCTAssertEqual(ProfilesSemanticHistoryPage().define().validate(), [])
        let model = makeModel()
        let controller = SettingsPageViewController(page: ProfilesSemanticHistoryPage(), profileModel: model)
        controller.select(profileGuid: guid)
        _ = controller.view
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "semanticHistory.editor") as? SemanticHistoryEditor)
        XCTAssertEqual(editor.actionPopUp.numberOfItems, 7)
        editor.actionPopUp.selectItem(withTag: 4)
        _ = editor.actionPopUp.target?.perform(editor.actionPopUp.action, with: editor.actionPopUp)
        let stored = try XCTUnwrap(model.bookmark(withGuid: guid)?[KEY_SEMANTIC_HISTORY] as? [String: Any])
        XCTAssertEqual(stored[kSemanticHistoryActionKey] as? String, kSemanticHistoryCommandAction)
        XCTAssertFalse(editor.textField.isHidden, "Run command takes a command")
    }

    /// With ⌘-click not opening files, the page says why it does nothing.
    func testDisabledByPointerSetting() throws {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Bool>.commandSelection)] = false
        let form = SettingsFormRenderer(context: context).render(ProfilesSemanticHistoryPage().define())
        form.refresh(in: context)
        let editor = try XCTUnwrap(form.control(forNodeIdentifier: "semanticHistory.editor") as? SemanticHistoryEditor)
        XCTAssertFalse(editor.actionPopUp.isEnabled)
    }
}
