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

    /// The editor fills its row whatever the action's explanation, short or long.
    func testEditorFillsTheRow() throws {
        let model = makeModel()
        let controller = SettingsPageViewController(page: ProfilesSemanticHistoryPage(), profileModel: model)
        controller.select(profileGuid: guid)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 714, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        defer {
            window.close()
        }
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "semanticHistory.editor") as? SemanticHistoryEditor)
        var widths = [CGFloat]()
        for tag in [2, 4] {
            editor.actionPopUp.selectItem(withTag: tag)
            _ = editor.actionPopUp.target?.perform(editor.actionPopUp.action, with: editor.actionPopUp)
            window.layoutIfNeeded()
            widths.append(editor.textField.frame.width)
        }
        XCTAssertEqual(widths[0], widths[1], accuracy: 1, "Open URL's field is as wide as Run command's")
        XCTAssertGreaterThan(widths[0], 500, "It fills the row")
        XCTAssertLessThanOrEqual(editor.convert(editor.bounds, to: nil).maxX, window.contentView!.bounds.maxX)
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
