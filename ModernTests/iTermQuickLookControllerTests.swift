//
//  iTermQuickLookControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermQuickLookController, which holds the files
//  a Quick Look panel shows and serves as the panel's data source and
//  delegate. Showing the panel would put a window in front of whoever is
//  using this Mac, so no test here shows it: the data source and delegate
//  methods are called directly, -beginPreviewPanelControl: and
//  -endPreviewPanelControl: are given a stand-in that records what is sent
//  to it, and the tests that need the real shared panel only create it, as
//  +[QLPreviewPanel sharedPreviewPanel] does without ordering it in.
//

import XCTest
import Quartz
@testable import iTerm2SharedARC

final class iTermQuickLookControllerTests: XCTestCase {
    // Records the messages a panel receives from its controller, so that a
    // test can check them without a real panel. It is passed where a
    // QLPreviewPanel is expected through -performSelector:withObject:, which
    // does not check the class of its argument.
    private final class PanelRecorder: NSObject {
        var calls = [String]()
        var delegate: AnyObject?
        var dataSource: AnyObject?

        @objc(setDelegate:)
        func setDelegate(_ delegate: AnyObject?) {
            calls.append("setDelegate:")
            self.delegate = delegate
        }

        @objc(setDataSource:)
        func setDataSource(_ dataSource: AnyObject?) {
            calls.append("setDataSource:")
            self.dataSource = dataSource
        }

        @objc(reloadData)
        func reloadData() {
            calls.append("reloadData")
        }
    }

    // The shared panel keeps its delegate and data source without retaining
    // them, so a test that hands it a controller clears them again before the
    // controller goes away.
    override func tearDown() {
        if let panel = QLPreviewPanel.sharedPreviewPanelIfExists() {
            if panel.delegate === controllerGivenToSharedPanel {
                panel.delegate = nil
            }
            if (panel.dataSource as AnyObject?) === controllerGivenToSharedPanel {
                panel.dataSource = nil
            }
        }
        controllerGivenToSharedPanel = nil
        super.tearDown()
    }

    private var controllerGivenToSharedPanel: iTermQuickLookController?

    // The data source and delegate conformances are declared where callers
    // outside the class need not see them, so the tests reach them through a
    // cast that the runtime checks.
    private func dataSource(_ controller: AnyObject) throws -> QLPreviewPanelDataSource {
        return try XCTUnwrap(controller as? QLPreviewPanelDataSource)
    }

    private func delegate(_ controller: AnyObject) throws -> QLPreviewPanelDelegate {
        return try XCTUnwrap(controller as? QLPreviewPanelDelegate)
    }

    // -addURL: takes an NSURL, which Swift would otherwise see as a URL and
    // bridge, so the tests send it the NSURL itself.
    private func add(_ url: NSURL, to controller: iTermQuickLookController?) {
        _ = (controller as NSObject?)?.perform(NSSelectorFromString("addURL:"), with: url)
    }

    private func keyEvent(_ type: NSEvent.EventType, characters: String) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: type,
                                              location: .zero,
                                              modifierFlags: [],
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: characters,
                                              charactersIgnoringModifiers: characters,
                                              isARepeat: false,
                                              keyCode: 53))
    }

    // MARK: - Files

    func testNewControllerHasNoPreviewItems() throws {
        let controller = iTermQuickLookController()
        XCTAssertEqual(try dataSource(controller).numberOfPreviewItems(in: nil), 0)
    }

    // Before the first URL is added there is no list at all, and asking for
    // an item gives nil instead of raising for an index out of range.
    func testPreviewItemBeforeAnyURLIsNil() throws {
        let controller = iTermQuickLookController()
        XCTAssertNil(try dataSource(controller).previewPanel(nil, previewItemAt: 0))
        XCTAssertNil(try dataSource(controller).previewPanel(nil, previewItemAt: 3))
    }

    func testAddURLAppendsInOrder() throws {
        let controller = iTermQuickLookController()
        let first = NSURL(fileURLWithPath: "/tmp/iTermQuickLookControllerTests/first.txt")
        let second = NSURL(fileURLWithPath: "/tmp/iTermQuickLookControllerTests/second.txt")
        add(first, to: controller)
        XCTAssertEqual(try dataSource(controller).numberOfPreviewItems(in: nil), 1)
        add(second, to: controller)
        XCTAssertEqual(try dataSource(controller).numberOfPreviewItems(in: nil), 2)
        XCTAssertEqual(try dataSource(controller).previewPanel(nil, previewItemAt: 0)?.previewItemURL,
                       first as URL)
        XCTAssertEqual(try dataSource(controller).previewPanel(nil, previewItemAt: 1)?.previewItemURL,
                       second as URL)
    }

    // The same URL added twice is listed twice.
    func testAddURLKeepsDuplicates() throws {
        let controller = iTermQuickLookController()
        let url = NSURL(fileURLWithPath: "/tmp/iTermQuickLookControllerTests/same.txt")
        add(url, to: controller)
        add(url, to: controller)
        XCTAssertEqual(try dataSource(controller).numberOfPreviewItems(in: nil), 2)
    }

    // The controller keeps the URLs it was given alive for as long as it
    // lives, and lets them go with it.
    func testControllerOwnsItsURLs() {
        weak var weakURL: NSURL?
        var controller: iTermQuickLookController? = iTermQuickLookController()
        autoreleasepool {
            let url = NSURL(fileURLWithPath: "/tmp/iTermQuickLookControllerTests/\(UUID().uuidString).txt")
            weakURL = url
            add(url, to: controller)
        }
        XCTAssertNotNil(weakURL)
        weak var weakController = controller
        autoreleasepool {
            controller = nil
        }
        XCTAssertNil(weakController)
        XCTAssertNil(weakURL)
    }

    // MARK: - Delegate

    func testEscapeKeyDownIsHandled() throws {
        let controller = iTermQuickLookController()
        XCTAssertEqual(try delegate(controller).previewPanel?(nil, handle: try keyEvent(.keyDown, characters: "\u{1b}")),
                       true)
    }

    func testOtherEventsAreNotHandled() throws {
        let controller = iTermQuickLookController()
        let handle = { (event: NSEvent?) throws in try self.delegate(controller).previewPanel?(nil, handle: event) }
        XCTAssertEqual(try handle(try keyEvent(.keyDown, characters: "a")), false)
        XCTAssertEqual(try handle(try keyEvent(.keyDown, characters: "\u{1b}a")), false)
        XCTAssertEqual(try handle(try keyEvent(.keyDown, characters: "")), false)
        XCTAssertEqual(try handle(try keyEvent(.keyUp, characters: "\u{1b}")), false)
        XCTAssertEqual(try handle(nil), false)
        // A mouse event has no characters; asking for them would raise, so
        // its type must be checked first.
        let mouseEvent = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                                                          location: .zero,
                                                          modifierFlags: [],
                                                          timestamp: 0,
                                                          windowNumber: 0,
                                                          context: nil,
                                                          eventNumber: 0,
                                                          clickCount: 1,
                                                          pressure: 1))
        XCTAssertEqual(try handle(mouseEvent), false)
    }

    func testSourceFrameIsZeroBeforeItIsSet() throws {
        let controller = iTermQuickLookController()
        XCTAssertEqual(try delegate(controller).previewPanel?(nil, sourceFrameOnScreenFor: nil), NSRect.zero)
    }

    // -showWithSourceRect:controller: is the only caller that sets the source
    // rectangle, and it shows the panel, so the test sets it by its key.
    func testSourceFrameIsTheStoredSourceRect() throws {
        let controller = iTermQuickLookController()
        let rect = NSRect(x: 10, y: 20, width: 30, height: 40)
        controller.setValue(NSValue(rect: rect), forKey: "sourceRect")
        let url = URL(fileURLWithPath: "/tmp/iTermQuickLookControllerTests/item.txt")
        XCTAssertEqual(try delegate(controller).previewPanel?(nil, sourceFrameOnScreenFor: url as NSURL), rect)
    }

    // The transition image is the Finder icon of the item's path: here a
    // folder's, which differs from a plain file's.
    func testTransitionImageIsTheIconOfTheItemsPath() throws {
        let controller = iTermQuickLookController()
        let folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let image = try delegate(controller).previewPanel?(nil,
                                                           transitionImageFor: folder as NSURL,
                                                           contentRect: nil)
        let icon = try XCTUnwrap(image as? NSImage)
        let expected = NSWorkspace.shared.icon(forFile: folder.path)
        XCTAssertEqual(icon.tiffRepresentation, expected.tiffRepresentation)
        let fileIcon = NSWorkspace.shared.icon(forFile: "/etc/hosts")
        XCTAssertNotEqual(icon.tiffRepresentation, fileIcon.tiffRepresentation)
    }

    // MARK: - Panel control

    func testBeginPreviewPanelControlInstallsTheControllerThenReloads() {
        let controller = iTermQuickLookController()
        let recorder = PanelRecorder()
        _ = (controller as NSObject).perform(NSSelectorFromString("beginPreviewPanelControl:"), with: recorder)
        XCTAssertEqual(recorder.calls, ["setDelegate:", "setDataSource:", "reloadData"])
        XCTAssertTrue(recorder.delegate === controller)
        XCTAssertTrue(recorder.dataSource === controller)
    }

    func testEndPreviewPanelControlSendsNothingToThePanel() {
        let controller = iTermQuickLookController()
        let recorder = PanelRecorder()
        _ = (controller as NSObject).perform(NSSelectorFromString("endPreviewPanelControl:"), with: recorder)
        XCTAssertEqual(recorder.calls, [])
    }

    // -close and +dismissSharedPanel close only a shared panel that already
    // exists, and never create one. Another test may already have created
    // the shared panel, in which case there is nothing to check here.
    func testCloseDoesNotCreateTheSharedPanel() {
        guard !QLPreviewPanel.sharedPreviewPanelExists() else {
            return
        }
        iTermQuickLookController().close()
        XCTAssertFalse(QLPreviewPanel.sharedPreviewPanelExists())
    }

    func testDismissSharedPanelDoesNotCreateTheSharedPanel() {
        guard !QLPreviewPanel.sharedPreviewPanelExists() else {
            return
        }
        iTermQuickLookController.dismissSharedPanel()
        XCTAssertFalse(QLPreviewPanel.sharedPreviewPanelExists())
    }

    // -takeControl makes the controller the shared panel's delegate and data
    // source. +sharedPreviewPanel creates the panel without ordering it in,
    // so nothing appears on screen.
    func testTakeControlInstallsTheControllerInTheSharedPanel() throws {
        let controller = iTermQuickLookController()
        controllerGivenToSharedPanel = controller
        controller.takeControl()
        let panel = try XCTUnwrap(QLPreviewPanel.sharedPreviewPanelIfExists())
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(panel.delegate === controller)
        XCTAssertTrue((panel.dataSource as AnyObject?) === controller)
    }
}
