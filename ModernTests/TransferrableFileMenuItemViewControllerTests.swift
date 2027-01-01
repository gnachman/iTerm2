//
//  TransferrableFileMenuItemViewControllerTests.swift
//  iTerm2 ModernTests
//
//  TransferrableFileMenuItemViewController is the controller of one file transfer's item in the
//  Downloads or Uploads menu. It owns the item's view (a selection background and a
//  TransferrableFileMenuItemView), copies the transfer's state into that view, shrinks the item
//  when no progress bar is needed, opens the menu when a transfer starts or fails, validates the
//  item and its submenu, and carries out the submenu's actions (Stop, Show in Finder, Remove from
//  List, Open and Get Info). FileTransferManager makes the menu items with the controller as their
//  target, so these tests reach the actions and the validation the way AppKit does: through
//  NSMenu's validation of its items, through the NSMenuItemValidation protocol and through the
//  menu performing an item's action. Nothing here opens Finder, opens a file, shows an alert or
//  opens a menu: those calls are redirected to recorders for the length of each test.
//

import XCTest
@testable import iTerm2SharedARC

// A transfer whose every answer the test sets. TransferrableFile's own versions of these methods
// assert, since every real transfer is a subclass. The status is stored here so that setting it
// posts no notification.
private final class FakeTransferrableFile: TransferrableFile {
    var fakeStatus: TransferrableFileStatus = .unstarted
    var fakeDisplayName: String? = "report.pdf"
    var fakeShortName: String? = "report.pdf"
    var fakeSubheading: String? = "george@example.com:/tmp/report.pdf"
    var fakeLocalPath: String?
    var fakeError: String?
    var fakeDestination: String?
    var downloading = true
    var fakeTimeOfLastStatusChange: TimeInterval = 0
    var stopCount = 0

    override var status: TransferrableFileStatus {
        get {
            return fakeStatus
        }
        set {
            fakeStatus = newValue
        }
    }

    override func displayName() -> String? {
        return fakeDisplayName
    }

    override func shortName() -> String? {
        return fakeShortName
    }

    override func subheading() -> String? {
        return fakeSubheading
    }

    override func localPath() -> String? {
        return fakeLocalPath
    }

    override func error() -> String? {
        return fakeError
    }

    override func destination() -> String? {
        return fakeDestination
    }

    override func isDownloading() -> Bool {
        return downloading
    }

    override func timeOfLastStatusChange() -> TimeInterval {
        return fakeTimeOfLastStatusChange
    }

    override func stop() {
        stopCount += 1
    }
}

// What the redirected system calls received during one test.
private enum Recorded {
    static var fileViewerURLs = [[URL]]()
    static var openedURLs = [URL]()
    static var downloadsMenuOpens = 0
    static var uploadsMenuOpens = 0

    static func reset() {
        fileViewerURLs = []
        openedURLs = []
        downloadsMenuOpens = 0
        uploadsMenuOpens = 0
    }
}

// Replacements exchanged with NSWorkspace's methods while a test runs, so that no Finder window
// opens and no file is opened.
extension NSWorkspace {
    @objc fileprivate func tfmivcTest_activateFileViewerSelecting(_ fileURLs: [URL]) {
        Recorded.fileViewerURLs.append(fileURLs)
    }

    @objc fileprivate func tfmivcTest_open(_ url: URL) -> Bool {
        Recorded.openedURLs.append(url)
        return true
    }
}

// Replacements exchanged with FileTransferManager's methods while a test runs, so that no menu is
// pressed and the test sees which one would have been.
extension FileTransferManager {
    @objc fileprivate func tfmivcTest_openDownloadsMenu() {
        Recorded.downloadsMenuOpens += 1
    }

    @objc fileprivate func tfmivcTest_openUploadsMenu() {
        Recorded.uploadsMenuOpens += 1
    }
}

@MainActor
final class TransferrableFileMenuItemViewControllerTests: XCTestCase, iTermWarningHandler {
    private var shownAlerts = [(heading: String, text: String)]()

    override func setUp() {
        super.setUp()
        Recorded.reset()
        shownAlerts = []
        iTermWarning.setWarningHandler(self)
    }

    override func tearDown() {
        // nil goes back to real alerts.
        iTermWarning.setWarningHandler(nil)
        Recorded.reset()
        super.tearDown()
    }

    nonisolated func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        MainActor.assumeIsolated {
            shownAlerts.append((heading: alert.messageText, text: alert.informativeText))
        }
        return .alertFirstButtonReturn
    }

    // MARK: - Helpers

    private func localized(_ key: String, _ value: String) -> String {
        return Bundle.main.localizedString(forKey: key, value: value, table: nil)
    }

    private func makeController(_ file: FakeTransferrableFile) -> TransferrableFileMenuItemViewController {
        return TransferrableFileMenuItemViewController(transferrableFile: file)
    }

    private func contentView(of controller: TransferrableFileMenuItemViewController) throws -> TransferrableFileMenuItemView {
        return try XCTUnwrap(controller.view.subviews.compactMap { $0 as? TransferrableFileMenuItemView }.first)
    }

    private func effectView(of controller: TransferrableFileMenuItemViewController) throws -> NSVisualEffectView {
        return try XCTUnwrap(controller.view.subviews.compactMap { $0 as? NSVisualEffectView }.first)
    }

    // Runs body with FileTransferManager's openDownloadsMenu and openUploadsMenu replaced by
    // recorders.
    private func withMenuOpeningRecorded(_ body: () -> Void) throws {
        try withExchangedMethod(FileTransferManager.self,
                                #selector(FileTransferManager.openDownloadsMenu),
                                #selector(FileTransferManager.tfmivcTest_openDownloadsMenu)) {
            do {
                try withExchangedMethod(FileTransferManager.self,
                                        #selector(FileTransferManager.openUploadsMenu),
                                        #selector(FileTransferManager.tfmivcTest_openUploadsMenu)) {
                    body()
                }
            } catch {
                XCTFail("Could not exchange openUploadsMenu: \(error)")
            }
        }
    }

    // A menu like the one FileTransferManager makes for a transfer's submenu: an item for each
    // action with the controller as its target. AppKit enables each item by asking the target.
    private func makeSubmenu(target: AnyObject) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = true
        for action in [#selector(TransferrableFileMenuItemViewController.itemSelected(_:)),
                       #selector(TransferrableFileMenuItemViewController.stop(_:)),
                       #selector(TransferrableFileMenuItemViewController.showInFinder(_:)),
                       #selector(TransferrableFileMenuItemViewController.removeFromList(_:)),
                       #selector(TransferrableFileMenuItemViewController.open(_:)),
                       #selector(TransferrableFileMenuItemViewController.getInfo(_:))] {
            let item = NSMenuItem(title: NSStringFromSelector(action), action: action, keyEquivalent: "")
            item.target = target
            menu.addItem(item)
        }
        return menu
    }

    // Which of the submenu's actions AppKit enables for a transfer in the given state, by the
    // action's selector name.
    private func enabledActions(status: TransferrableFileStatus,
                                localPath: String? = "/tmp/report.pdf") -> Set<String> {
        let file = FakeTransferrableFile()
        file.fakeStatus = status
        file.fakeLocalPath = localPath
        let controller = makeController(file)
        let menu = makeSubmenu(target: controller)
        menu.update()
        return Set(menu.items.filter { $0.isEnabled }.compactMap { $0.action.map(NSStringFromSelector) })
    }

    // Performs the action the way a click on the menu item does: the menu sends the item's action
    // to the item's target.
    private func perform(_ action: Selector, on controller: TransferrableFileMenuItemViewController) {
        let menu = NSMenu()
        let item = NSMenuItem(title: "Item", action: action, keyEquivalent: "")
        item.target = controller
        menu.addItem(item)
        menu.performActionForItem(at: 0)
    }

    // The status text that Get Info shows for a transfer in the given state.
    private func infoStatusText(_ file: FakeTransferrableFile) throws -> String {
        file.fakeDisplayName = "report.pdf"
        file.fakeDestination = nil
        file.fakeLocalPath = nil
        shownAlerts = []
        perform(#selector(TransferrableFileMenuItemViewController.getInfo(_:)), on: makeController(file))
        let text = try XCTUnwrap(shownAlerts.last?.text)
        let prefix = "report.pdf\n\nStatus: "
        XCTAssertTrue(text.hasPrefix(prefix), text)
        return String(text.dropFirst(prefix.count))
    }

    // MARK: - The view

    func testInitializerBuildsTheItemView() throws {
        let file = FakeTransferrableFile()
        let controller = makeController(file)
        XCTAssertTrue(controller.transferrableFile === file)
        XCTAssertEqual(controller.view.frame, NSRect(x: 0, y: 0, width: 300, height: 63))
        XCTAssertTrue(controller.view.autoresizesSubviews)
        XCTAssertEqual(controller.view.subviews.count, 2)

        let effect = try effectView(of: controller)
        XCTAssertTrue(controller.view.subviews.first === effect, "The selection background is behind the item view")
        XCTAssertEqual(effect.frame, NSRect(x: 5, y: 0, width: 290, height: 63))
        XCTAssertEqual(effect.material, .selection)
        XCTAssertEqual(effect.blendingMode, .behindWindow)
        XCTAssertTrue(effect.isEmphasized)
        XCTAssertEqual(effect.state, .active)
        XCTAssertEqual(effect.autoresizingMask, [.width, .height])
        XCTAssertTrue(effect.wantsLayer)
        XCTAssertEqual(effect.layer?.cornerRadius, 4)
        XCTAssertEqual(effect.layer?.masksToBounds, true)

        let content = try contentView(of: controller)
        XCTAssertTrue(controller.view.subviews.last === content)
        XCTAssertEqual(content.frame, NSRect(x: 0, y: 0, width: 300, height: 63))
        XCTAssertEqual(content.autoresizingMask, [.width, .height])
        XCTAssertNil(content.statusMessage, "Nothing is shown until the first update")
    }

    func testUpdateCopiesTheTransferIntoTheView() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .transferring
        file.fakeShortName = "short.txt"
        file.fakeSubheading = "from host"
        file.fileSize = 400
        file.bytesTransferred = 100
        let controller = makeController(file)
        try withMenuOpeningRecorded {
            controller.update()
        }
        let content = try contentView(of: controller)
        XCTAssertEqual(content.filename, "short.txt")
        XCTAssertEqual(content.subheading, "from host")
        XCTAssertEqual(content.size, 400)
        XCTAssertEqual(content.bytesTransferred, 100)
        XCTAssertEqual(content.progressIndicator?.fraction, 0.25)
        XCTAssertEqual(content.progressIndicator?.isHidden, false)
    }

    func testUpdateWithUnknownSizeHidesTheProgressBarAndKeepsTheFraction() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .transferring
        file.fileSize = -1
        file.bytesTransferred = 100
        let controller = makeController(file)
        try withMenuOpeningRecorded {
            controller.update()
        }
        let content = try contentView(of: controller)
        XCTAssertEqual(content.size, -1)
        XCTAssertEqual(content.progressIndicator?.fraction, 0)
        XCTAssertEqual(content.progressIndicator?.isHidden, true)
        XCTAssertEqual(controller.view.frame.height, 63)
    }

    func testStartingTransferIsCollapsed() throws {
        for status in [TransferrableFileStatus.unstarted, .starting] {
            let file = FakeTransferrableFile()
            file.fakeStatus = status
            file.fileSize = 10
            let controller = makeController(file)
            controller.view.frame = NSRect(x: 0, y: 0, width: 280, height: 63)
            controller.update()
            let content = try contentView(of: controller)
            XCTAssertEqual(content.statusMessage, localized("TransferrableFileMenu.Starting", "Starting…"))
            XCTAssertEqual(controller.view.frame, NSRect(x: 0, y: 0, width: 280, height: 51), "status \(status.rawValue)")
            XCTAssertEqual(content.progressIndicator?.isHidden, true)
        }
    }

    func testTransferringDownloadIsExpanded() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .transferring
        file.fileSize = 10
        let controller = makeController(file)
        controller.view.frame = NSRect(x: 0, y: 0, width: 280, height: 51)
        try withMenuOpeningRecorded {
            controller.update()
        }
        let content = try contentView(of: controller)
        XCTAssertEqual(content.statusMessage, localized("TransferrableFileMenu.Downloading", "Downloading…"))
        XCTAssertEqual(controller.view.frame, NSRect(x: 0, y: 0, width: 280, height: 63))
        XCTAssertEqual(content.progressIndicator?.isHidden, false)
    }

    func testTransferringUploadSaysUploading() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .transferring
        file.downloading = false
        file.fileSize = 10
        let controller = makeController(file)
        try withMenuOpeningRecorded {
            controller.update()
        }
        XCTAssertEqual(try contentView(of: controller).statusMessage,
                       localized("TransferrableFileMenu.Uploading", "Uploading…"))
    }

    func testFinishedTransferIsCollapsed() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .finishedSuccessfully
        file.fileSize = 10
        let controller = makeController(file)
        controller.update()
        let content = try contentView(of: controller)
        XCTAssertEqual(content.statusMessage, localized("TransferrableFileMenu.Finished", "Finished"))
        XCTAssertEqual(controller.view.frame.height, 51)
        XCTAssertEqual(content.progressIndicator?.isHidden, true)
    }

    func testFinishedTransferWithANoteSaysItemsWereLeftOut() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .finishedSuccessfully
        file.completionNote = "Two files could not be read."
        let controller = makeController(file)
        controller.update()
        XCTAssertEqual(try contentView(of: controller).statusMessage,
                       localized("TransferrableFileMenu.FinishedIncomplete", "Finished, with some items left out"))
    }

    func testFailedTransferIsCollapsed() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .finishedWithError
        let controller = makeController(file)
        try withMenuOpeningRecorded {
            controller.update()
        }
        let content = try contentView(of: controller)
        XCTAssertEqual(content.statusMessage, localized("TransferrableFileMenu.MessageFailed", "Failed"))
        XCTAssertEqual(controller.view.frame.height, 51)
        XCTAssertEqual(content.progressIndicator?.isHidden, true)
    }

    func testCancellingTransferIsExpanded() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .cancelling
        let controller = makeController(file)
        controller.view.frame = NSRect(x: 0, y: 0, width: 300, height: 51)
        controller.update()
        let content = try contentView(of: controller)
        XCTAssertEqual(content.statusMessage, localized("TransferrableFileMenu.MessageCancelling", "Cancelling…"))
        XCTAssertEqual(controller.view.frame.height, 63)
        XCTAssertEqual(content.progressIndicator?.isHidden, false)
    }

    func testCancelledTransferIsCollapsed() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .cancelled
        let controller = makeController(file)
        controller.update()
        let content = try contentView(of: controller)
        XCTAssertEqual(content.statusMessage, localized("TransferrableFileMenu.MessageCancelled", "Cancelled"))
        XCTAssertEqual(controller.view.frame.height, 51)
        XCTAssertEqual(content.progressIndicator?.isHidden, true)
    }

    // MARK: - Opening the menu

    func testTransferringDownloadOpensTheDownloadsMenuOnce() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .transferring
        let controller = makeController(file)
        try withMenuOpeningRecorded {
            controller.update()
            controller.update()
        }
        XCTAssertEqual(Recorded.downloadsMenuOpens, 1)
        XCTAssertEqual(Recorded.uploadsMenuOpens, 0)
    }

    func testFailedUploadOpensTheUploadsMenu() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .finishedWithError
        file.downloading = false
        let controller = makeController(file)
        try withMenuOpeningRecorded {
            controller.update()
        }
        XCTAssertEqual(Recorded.downloadsMenuOpens, 0)
        XCTAssertEqual(Recorded.uploadsMenuOpens, 1)
    }

    func testSuppressedTransferOpensNoMenu() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .transferring
        file.suppressesAutomaticMenu = true
        let controller = makeController(file)
        try withMenuOpeningRecorded {
            controller.update()
        }
        XCTAssertEqual(Recorded.downloadsMenuOpens, 0)
        XCTAssertEqual(Recorded.uploadsMenuOpens, 0)
    }

    // MARK: - Validation

    func testValidationOfEachStatus() {
        let always: Set<String> = ["itemSelected:", "getInfo:"]
        XCTAssertEqual(enabledActions(status: .unstarted), always)
        XCTAssertEqual(enabledActions(status: .starting), always.union(["stop:"]))
        XCTAssertEqual(enabledActions(status: .transferring), always.union(["stop:"]))
        XCTAssertEqual(enabledActions(status: .finishedSuccessfully),
                       always.union(["showInFinder:", "removeFromList:", "open:"]))
        XCTAssertEqual(enabledActions(status: .finishedWithError), always.union(["removeFromList:"]))
        XCTAssertEqual(enabledActions(status: .cancelling), always)
        XCTAssertEqual(enabledActions(status: .cancelled), always.union(["removeFromList:"]))
    }

    func testShowInFinderNeedsAPathThatMakesAFileURL() {
        // NSURL makes no file URL from an empty path.
        XCTAssertFalse(enabledActions(status: .finishedSuccessfully, localPath: nil).contains("showInFinder:"))
        XCTAssertFalse(enabledActions(status: .finishedSuccessfully, localPath: "").contains("showInFinder:"))
        XCTAssertTrue(enabledActions(status: .finishedSuccessfully, localPath: "/tmp/x").contains("showInFinder:"))
        XCTAssertTrue(enabledActions(status: .finishedSuccessfully, localPath: nil).contains("open:"))
    }

    func testValidationThroughTheProtocolRefusesOtherActions() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .finishedSuccessfully
        let controller = makeController(file)
        let validation = try XCTUnwrap(controller as AnyObject as? NSMenuItemValidation)
        let other = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        XCTAssertFalse(validation.validateMenuItem(other))
        let info = NSMenuItem(title: "Info",
                              action: #selector(TransferrableFileMenuItemViewController.getInfo(_:)),
                              keyEquivalent: "")
        XCTAssertTrue(validation.validateMenuItem(info))
    }

    // MARK: - Actions

    func testItemSelectedIsHandledByTheController() {
        let controller = makeController(FakeTransferrableFile())
        let action = #selector(TransferrableFileMenuItemViewController.itemSelected(_:))
        XCTAssertTrue(controller.responds(to: action))
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: controller, from: nil))
    }

    func testStopStopsTheTransfer() {
        let file = FakeTransferrableFile()
        file.fakeStatus = .transferring
        perform(#selector(TransferrableFileMenuItemViewController.stop(_:)), on: makeController(file))
        XCTAssertEqual(file.stopCount, 1)
    }

    func testShowInFinderSelectsTheFile() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .finishedSuccessfully
        file.fakeLocalPath = "/tmp/Some Folder/report.pdf"
        let controller = makeController(file)
        try withExchangedMethod(NSWorkspace.self,
                                #selector(NSWorkspace.activateFileViewerSelecting(_:)),
                                #selector(NSWorkspace.tfmivcTest_activateFileViewerSelecting(_:))) {
            perform(#selector(TransferrableFileMenuItemViewController.showInFinder(_:)), on: controller)
        }
        XCTAssertEqual(Recorded.fileViewerURLs, [[URL(fileURLWithPath: "/tmp/Some Folder/report.pdf")]])
    }

    func testShowInFinderWithAnEmptyPathDoesNothing() throws {
        let file = FakeTransferrableFile()
        file.fakeLocalPath = ""
        let controller = makeController(file)
        try withExchangedMethod(NSWorkspace.self,
                                #selector(NSWorkspace.activateFileViewerSelecting(_:)),
                                #selector(NSWorkspace.tfmivcTest_activateFileViewerSelecting(_:))) {
            perform(#selector(TransferrableFileMenuItemViewController.showInFinder(_:)), on: controller)
        }
        XCTAssertEqual(Recorded.fileViewerURLs, [])
    }

    func testOpenOpensTheFile() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .finishedSuccessfully
        file.fakeLocalPath = "/tmp/Some Folder/report.pdf"
        let controller = makeController(file)
        try withExchangedMethod(NSWorkspace.self,
                                #selector(NSWorkspace.open(_:) as (NSWorkspace) -> (URL) -> Bool),
                                #selector(NSWorkspace.tfmivcTest_open(_:))) {
            perform(#selector(TransferrableFileMenuItemViewController.open(_:)), on: controller)
        }
        XCTAssertEqual(Recorded.openedURLs, [URL(fileURLWithPath: "/tmp/Some Folder/report.pdf")])
    }

    func testRemoveFromListRemovesTheMenuItem() {
        let file = FakeTransferrableFile()
        file.fakeStatus = .finishedSuccessfully
        let controller = makeController(file)
        let menu = NSMenu()
        let other = NSMenuItem(title: "Other", action: nil, keyEquivalent: "")
        menu.addItem(other)
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.view = controller.view
        menu.addItem(item)
        perform(#selector(TransferrableFileMenuItemViewController.removeFromList(_:)), on: controller)
        XCTAssertEqual(menu.items, [other])
    }

    func testGetInfoShowsTheDestination() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .finishedSuccessfully
        file.fakeDisplayName = "Report"
        file.fakeDestination = "/remote/report.pdf"
        file.fakeLocalPath = "/tmp/report.pdf"
        perform(#selector(TransferrableFileMenuItemViewController.getInfo(_:)), on: makeController(file))
        XCTAssertEqual(shownAlerts.count, 1)
        XCTAssertEqual(shownAlerts.first?.heading,
                       localized("TransferrableFileMenu.SummaryTitle", "File Transfer Summary"))
        XCTAssertEqual(shownAlerts.first?.text, "Report\n\nStatus: Finished\nDestination: /remote/report.pdf")
    }

    func testGetInfoShowsTheLocalPathWithoutADestination() {
        let file = FakeTransferrableFile()
        file.fakeStatus = .finishedSuccessfully
        file.fakeDisplayName = "Report"
        file.fakeLocalPath = "/tmp/report.pdf"
        perform(#selector(TransferrableFileMenuItemViewController.getInfo(_:)), on: makeController(file))
        XCTAssertEqual(shownAlerts.first?.text, "Report\n\nStatus: Finished\nLocal path: /tmp/report.pdf")
    }

    func testGetInfoWithNoPathAndNoName() {
        let file = FakeTransferrableFile()
        file.fakeStatus = .cancelled
        file.fakeDisplayName = nil
        perform(#selector(TransferrableFileMenuItemViewController.getInfo(_:)), on: makeController(file))
        XCTAssertEqual(shownAlerts.first?.text, "(null)\n\nStatus: Canceled by user")
    }

    func testGetInfoStatusTextForEachStatus() throws {
        let file = FakeTransferrableFile()
        let expectations: [(TransferrableFileStatus, String)] = [
            (.unstarted, "Unstarted"),
            (.starting, "Starting"),
            (.transferring, "Transferring"),
            (.finishedSuccessfully, "Finished"),
            (.cancelling, "Waiting to cancel"),
            (.cancelled, "Canceled by user")]
        for (status, expected) in expectations {
            file.fakeStatus = status
            XCTAssertEqual(try infoStatusText(file), expected, "status \(status.rawValue)")
        }
    }

    func testGetInfoStatusTextForAFailureAndANote() throws {
        let file = FakeTransferrableFile()
        file.fakeStatus = .finishedWithError
        file.fakeError = "Permission denied"
        XCTAssertEqual(try infoStatusText(file), "Failed with error “Permission denied”")
        file.fakeError = nil
        XCTAssertEqual(try infoStatusText(file), "Failed with error “(null)”")

        file.fakeStatus = .finishedSuccessfully
        file.completionNote = "Two files could not be read."
        XCTAssertEqual(try infoStatusText(file), "Finished. Two files could not be read.")
    }

    // MARK: - Age

    func testTimeSinceLastStatusChange() {
        let file = FakeTransferrableFile()
        file.fakeTimeOfLastStatusChange = Date.timeIntervalSinceReferenceDate - 1000
        let elapsed = makeController(file).timeSinceLastStatusChange()
        XCTAssertGreaterThanOrEqual(elapsed, 1000)
        XCTAssertLessThan(elapsed, 1000 + 3600)
    }
}
