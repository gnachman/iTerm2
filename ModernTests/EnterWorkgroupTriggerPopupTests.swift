//
//  EnterWorkgroupTriggerPopupTests.swift
//  ModernTests
//
//  The Enter Workgroup trigger's parameter is a popup of the configured workgroups. With none
//  configured, the popup must not be empty: it shows a disabled item saying where to make one.
//

import ColorPicker
import XCTest
@testable import iTerm2SharedARC

private final class StubTriggerParameterController: NSObject, iTermTriggerParameterController {
    func parameterPopUpButtonDidChange(_ sender: Any) {}
    func settingPickerDidChange(_ picker: ProfileBoolSettingPickerView) {}
}

final class EnterWorkgroupTriggerPopupTests: XCTestCase {
    private var savedWorkgroups = [iTermWorkgroup]()

    override func setUp() {
        super.setUp()
        savedWorkgroups = iTermWorkgroupModel.instance.workgroups
    }

    override func tearDown() {
        iTermWorkgroupModel.instance.setAll(savedWorkgroups)
        super.tearDown()
    }

    private func popup(for trigger: Trigger) -> NSPopUpButton? {
        var delegate: AnyObject?
        let receiver = StubTriggerParameterController()
        let view = TriggerController.viewForParameter(for: trigger,
                                                      size: NSSize(width: 320, height: 21),
                                                      value: nil,
                                                      receiver: receiver,
                                                      interpolatedStrings: false,
                                                      tableView: NSTableView(),
                                                      delegateOut: &delegate,
                                                      wellFactory: { frame, _ in CPKColorWell(frame: frame, colorSpace: NSColorSpace.it_default())! })
        return view as? NSPopUpButton
    }

    private func checkPlaceholder(_ trigger: Trigger, file: StaticString = #filePath, line: UInt = #line) {
        iTermWorkgroupModel.instance.setAll([])
        guard let button = popup(for: trigger) else {
            XCTFail("Expected a popup button", file: file, line: line)
            return
        }
        XCTAssertEqual(button.numberOfItems, 1, file: file, line: line)
        guard let item = button.item(at: 0) else {
            return
        }
        XCTAssertFalse(item.title.isEmpty, file: file, line: line)
        XCTAssertFalse(item.isEnabled, file: file, line: line)
        XCTAssertEqual(button.titleOfSelectedItem, item.title, file: file, line: line)
        XCTAssertNil(trigger.object(at: button.indexOfSelectedItem), file: file, line: line)
    }

    func testTerminalTriggerShowsPlaceholderWithNoWorkgroups() {
        checkPlaceholder(EnterWorkgroupTrigger())
    }

    func testBrowserTriggerShowsPlaceholderWithNoWorkgroups() {
        checkPlaceholder(EnterWorkgroupBrowserTrigger())
    }

    func testPopupListsWorkgroupsWithoutPlaceholder() {
        let wg = iTermWorkgroup.newEmpty(name: "EnterWorkgroupTriggerPopupTests")
        iTermWorkgroupModel.instance.setAll([wg])
        guard let button = popup(for: EnterWorkgroupTrigger()) else {
            XCTFail("Expected a popup button")
            return
        }
        XCTAssertEqual(button.itemTitles, ["EnterWorkgroupTriggerPopupTests"])
        XCTAssertTrue(button.item(at: 0)?.isEnabled ?? false)
    }
}
