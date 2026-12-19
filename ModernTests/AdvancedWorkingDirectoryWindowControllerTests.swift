//
//  AdvancedWorkingDirectoryWindowControllerTests.swift
//  ModernTests
//
//  Characterization tests for AdvancedWorkingDirectoryWindowController, the
//  File's Owner of AdvancedWorkingDirectoryWindow.xib. That sheet lets a
//  profile choose separate initial directories for new windows, tabs and
//  split panes. Each has a radio matrix (custom directory, home directory,
//  or reuse the previous session's directory) and a text field for the
//  custom directory. Assigning a profile fills the controls from its six
//  “AWDS” keys, and the OK button writes the controls back into the
//  controller's copy of the profile and ends the sheet. The callers then
//  copy those six keys into the real profile.
//
//  The outlets are read and written by their key-value coding names, as the
//  xib connects them, and OK is sent by selector, as the button sends it, so
//  the same tests run against an implementation in either language. No sheet
//  is shown and nothing is put on screen.
//

import AppKit
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

// A window that reports a given window as its sheet parent, so that the OK
// action can be observed without showing a sheet.
private final class AWDWindowWithSheetParent: NSWindow {
    var sheetParentForTesting: NSWindow?

    override var sheetParent: NSWindow? {
        return sheetParentForTesting
    }
}

// A window that records each sheet it is asked to end instead of ending it.
private final class AWDSheetEndRecorder: NSWindow {
    var endedSheets: [NSWindow] = []

    override func endSheet(_ sheetWindow: NSWindow) {
        endedSheets.append(sheetWindow)
    }

    override func endSheet(_ sheetWindow: NSWindow, returnCode: NSApplication.ModalResponse) {
        endedSheets.append(sheetWindow)
    }
}

final class AdvancedWorkingDirectoryWindowControllerTests: XCTestCase {
    // The tags of the radio cells in each matrix of the xib.
    private let customTag = 0
    private let homeTag = 1
    private let recycleTag = 2

    // MARK: - Helpers

    private func newController() -> AdvancedWorkingDirectoryWindowController {
        return AdvancedWorkingDirectoryWindowController()
    }

    // A controller whose window has been loaded from the xib, so that its
    // outlets are connected.
    private func loadedController() throws -> AdvancedWorkingDirectoryWindowController {
        let controller = newController()
        _ = try XCTUnwrap(controller.window)
        return controller
    }

    private func matrix(_ name: String, of controller: NSObject) throws -> NSMatrix {
        return try XCTUnwrap(controller.value(forKey: name) as? NSMatrix, name)
    }

    private func field(_ name: String, of controller: NSObject) throws -> NSTextField {
        return try XCTUnwrap(controller.value(forKey: name) as? NSTextField, name)
    }

    private func allSubviews(of view: NSView) -> [NSView] {
        return view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }

    private func sendOK(to controller: NSObject) {
        _ = controller.perform(NSSelectorFromString("ok:"), with: nil)
    }

    private func newWindow<T: NSWindow>(_ type: T.Type) -> T {
        let window = T(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                       styleMask: [.titled],
                       backing: .buffered,
                       defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    // MARK: - Nib loading

    // Loads the xib as both callers do and checks that the File's Owner is
    // of the class, that every outlet the xib lists is connected to a control
    // of the expected kind, and that the OK button targets the controller,
    // which responds to ok:.
    func testNibLoadsWithEveryOutletAndAction() throws {
        let controller = newController()
        let window = try XCTUnwrap(controller.window)
        let controllerClass: AnyClass = try XCTUnwrap(object_getClass(controller))
        XCTAssertEqual(NSStringFromClass(controllerClass), "AdvancedWorkingDirectoryWindowController")
        XCTAssertTrue(window is NSPanel)

        let matrices = try ["_windowDirectoryType", "_tabDirectoryType", "_paneDirectoryType"].map {
            try matrix($0, of: controller)
        }
        let fields = try ["_windowDirectory", "_tabDirectory", "_paneDirectory"].map {
            try field($0, of: controller)
        }
        let contentView = try XCTUnwrap(window.contentView)
        let subviews = allSubviews(of: contentView)
        for control in (matrices as [NSView]) + (fields as [NSView]) {
            XCTAssertTrue(subviews.contains { $0 === control })
        }
        XCTAssertEqual(Set(matrices.map { ObjectIdentifier($0) }).count, 3)
        XCTAssertEqual(Set(fields.map { ObjectIdentifier($0) }).count, 3)
        for matrix in matrices {
            XCTAssertEqual(Set(matrix.cells.map { $0.tag }), [customTag, homeTag, recycleTag])
        }

        let okButton = try XCTUnwrap(subviews.compactMap { $0 as? NSButton }.first {
            $0.action == NSSelectorFromString("ok:")
        })
        XCTAssertTrue(okButton.target === controller)
        XCTAssertTrue(controller.responds(to: NSSelectorFromString("ok:")))
    }

    // PreferencePanel.xib holds an instance of the class as a plain object,
    // which nib loading makes with +alloc and -init by the class's runtime
    // name. -init names the sheet's nib.
    func testInitByRuntimeNameNamesTheSheetsNib() throws {
        let theClass = try XCTUnwrap(NSClassFromString("AdvancedWorkingDirectoryWindowController") as? NSObject.Type)
        // Calling init() on a metatype sends +alloc and -init through the
        // Objective-C runtime, as nib loading does.
        let made = theClass.init()
        let controller = try XCTUnwrap(made as? AdvancedWorkingDirectoryWindowController)
        XCTAssertEqual(controller.windowNibName, "AdvancedWorkingDirectoryWindow")
        XCTAssertTrue((controller.owner as AnyObject?) === controller)
        XCTAssertNotNil(controller.window)
    }

    // MARK: - allKeys

    // The six profile keys the sheet edits, in this order. The classic
    // settings add them to the keys copied by “Copy settings to other
    // profiles”, and both callers copy each back into the profile.
    func testAllKeysAreTheSixAdvancedDirectoryKeys() {
        let controller = newController()
        XCTAssertEqual(controller.allKeys, ["AWDS Window Option",
                                            "AWDS Window Directory",
                                            "AWDS Tab Option",
                                            "AWDS Tab Directory",
                                            "AWDS Pane Option",
                                            "AWDS Pane Directory"])
    }

    // MARK: - Assigning a profile

    // Each option value selects its radio cell: "Yes" the custom directory,
    // "Recycle" the previous session's directory, and "No" the home
    // directory. Each directory goes into its text field.
    func testAssigningAProfileFillsEveryControl() throws {
        let controller = try loadedController()
        controller.profile = [KEY_AWDS_WIN_OPTION: "Yes",
                              KEY_AWDS_WIN_DIRECTORY: "/window",
                              KEY_AWDS_TAB_OPTION: "Recycle",
                              KEY_AWDS_TAB_DIRECTORY: "/tab",
                              KEY_AWDS_PANE_OPTION: "No",
                              KEY_AWDS_PANE_DIRECTORY: "/pane"]

        XCTAssertEqual(try matrix("_windowDirectoryType", of: controller).selectedTag(), customTag)
        XCTAssertEqual(try matrix("_tabDirectoryType", of: controller).selectedTag(), recycleTag)
        XCTAssertEqual(try matrix("_paneDirectoryType", of: controller).selectedTag(), homeTag)
        XCTAssertEqual(try field("_windowDirectory", of: controller).stringValue, "/window")
        XCTAssertEqual(try field("_tabDirectory", of: controller).stringValue, "/tab")
        XCTAssertEqual(try field("_paneDirectory", of: controller).stringValue, "/pane")
    }

    // A missing option, or one with any other value (such as "Advanced",
    // which only the main directory setting uses), selects the home
    // directory, and a missing directory empties its field.
    func testAssigningAProfileWithoutTheKeysSelectsHomeAndEmptiesTheFields() throws {
        let controller = try loadedController()
        let windowMatrix = try matrix("_windowDirectoryType", of: controller)
        let tabMatrix = try matrix("_tabDirectoryType", of: controller)
        let paneMatrix = try matrix("_paneDirectoryType", of: controller)
        let fields = try ["_windowDirectory", "_tabDirectory", "_paneDirectory"].map {
            try field($0, of: controller)
        }
        for matrix in [windowMatrix, tabMatrix, paneMatrix] {
            matrix.selectCell(withTag: customTag)
        }
        for field in fields {
            field.stringValue = "stale"
        }

        controller.profile = [KEY_AWDS_TAB_OPTION: "Advanced", "Name": "Unrelated"]

        XCTAssertEqual(windowMatrix.selectedTag(), homeTag)
        XCTAssertEqual(tabMatrix.selectedTag(), homeTag)
        XCTAssertEqual(paneMatrix.selectedTag(), homeTag)
        XCTAssertEqual(fields.map { $0.stringValue }, ["", "", ""])
    }

    // The controller keeps a copy of the dictionary it is given, so changing
    // a mutable dictionary afterwards does not change its profile.
    func testAssigningAProfileKeepsACopy() throws {
        let controller = try loadedController()
        let mutable = NSMutableDictionary(dictionary: [KEY_AWDS_WIN_DIRECTORY: "/before"])
        _ = controller.perform(NSSelectorFromString("setProfile:"), with: mutable)
        mutable[KEY_AWDS_WIN_DIRECTORY] = "/after"

        let stored = try XCTUnwrap(controller.value(forKey: "profile") as? NSDictionary)
        XCTAssertFalse(stored === mutable)
        XCTAssertEqual(stored[KEY_AWDS_WIN_DIRECTORY] as? String, "/before")
    }

    // MARK: - OK

    // OK stores each matrix's choice and each field's text under the six
    // keys, keeps every other key of the profile, and refills the controls
    // from the result.
    func testOKWritesTheControlsIntoTheProfile() throws {
        let controller = try loadedController()
        controller.profile = [KEY_AWDS_WIN_OPTION: "No",
                              KEY_AWDS_WIN_DIRECTORY: "/old window",
                              "Name": "Kept"]
        try matrix("_windowDirectoryType", of: controller).selectCell(withTag: recycleTag)
        try matrix("_tabDirectoryType", of: controller).selectCell(withTag: customTag)
        try matrix("_paneDirectoryType", of: controller).selectCell(withTag: homeTag)
        try field("_windowDirectory", of: controller).stringValue = "/new window"
        try field("_tabDirectory", of: controller).stringValue = "/new tab"
        try field("_paneDirectory", of: controller).stringValue = "/new pane"

        sendOK(to: controller)

        let profile = try XCTUnwrap(controller.profile)
        XCTAssertEqual(profile[KEY_AWDS_WIN_OPTION] as? String, "Recycle")
        XCTAssertEqual(profile[KEY_AWDS_TAB_OPTION] as? String, "Yes")
        XCTAssertEqual(profile[KEY_AWDS_PANE_OPTION] as? String, "No")
        XCTAssertEqual(profile[KEY_AWDS_WIN_DIRECTORY] as? String, "/new window")
        XCTAssertEqual(profile[KEY_AWDS_TAB_DIRECTORY] as? String, "/new tab")
        XCTAssertEqual(profile[KEY_AWDS_PANE_DIRECTORY] as? String, "/new pane")
        XCTAssertEqual(profile["Name"] as? String, "Kept")
        XCTAssertEqual(profile.count, 7)
    }

    // A matrix with no selected cell reports the tag -1, which OK stores as
    // the home directory.
    func testOKStoresHomeForAMatrixWithNoSelection() throws {
        let controller = try loadedController()
        controller.profile = [:]
        let paneMatrix = try matrix("_paneDirectoryType", of: controller)
        paneMatrix.allowsEmptySelection = true
        paneMatrix.deselectAllCells()
        XCTAssertEqual(paneMatrix.selectedTag(), -1)

        sendOK(to: controller)

        XCTAssertEqual(controller.profile?[KEY_AWDS_PANE_OPTION] as? String, "No")
    }

    // OK ends the sheet that the controller's window is shown as.
    func testOKEndsTheSheet() throws {
        let controller = try loadedController()
        controller.profile = [:]
        let recorder = newWindow(AWDSheetEndRecorder.self)
        let sheet = newWindow(AWDWindowWithSheetParent.self)
        sheet.sheetParentForTesting = recorder
        controller.window = sheet

        sendOK(to: controller)

        XCTAssertEqual(recorder.endedSheets.count, 1)
        XCTAssertTrue(recorder.endedSheets.first === sheet)
    }

    // With no profile assigned, OK has no dictionary to write into: the
    // profile stays nil, and assigning nil resets the controls to the home
    // directory with empty fields.
    func testOKWithoutAProfileLeavesItNilAndResetsTheControls() throws {
        let controller = try loadedController()
        let windowMatrix = try matrix("_windowDirectoryType", of: controller)
        let windowField = try field("_windowDirectory", of: controller)
        windowMatrix.selectCell(withTag: customTag)
        windowField.stringValue = "/somewhere"

        sendOK(to: controller)

        XCTAssertNil(controller.profile)
        XCTAssertEqual(windowMatrix.selectedTag(), homeTag)
        XCTAssertEqual(windowField.stringValue, "")
    }
}
