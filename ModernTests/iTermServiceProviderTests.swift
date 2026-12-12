//
//  iTermServiceProviderTests.swift
//  ModernTests
//
//  Characterization tests for iTermServiceProvider, the object the
//  application delegate passes to -[NSApplication setServicesProvider:].
//  The system finds its methods through the NSServices entries of
//  Info.plist: each entry's NSMessage, "openTab" and "openWindow", names the
//  method -<NSMessage>:userData:error:. The tests call those methods through
//  the Objective-C runtime, as the system reaches them.
//
//  Opening a directory starts a shell, so the tests replace
//  +[iTermSessionLauncher launchBookmark:...makeSession:didMakeSession:completion:]
//  with a stub for the duration of each test. The stub records the
//  arguments of every launch and then calls the provider's makeSession block
//  at once, as the real launcher does, with a fixed profile and a stand-in
//  window controller. The stand-in records the profile the block gives it
//  in place of creating a tab.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

@objc private protocol iTermServiceProviderTestSelectors {
    @objc(openTab:userData:error:)
    func serviceProviderTest_openTab(_ pasteboard: NSPasteboard?,
                                     userData: String?,
                                     error: NSErrorPointer)

    @objc(openWindow:userData:error:)
    func serviceProviderTest_openWindow(_ pasteboard: NSPasteboard?,
                                        userData: String?,
                                        error: NSErrorPointer)
}

// Stands in for the PseudoTerminal that the session launcher passes to the
// provider's makeSession block. The provider sends it only
// -asyncCreateTabWithProfile:withCommand:environment:tabIndex:didMakeSession:completion:,
// which this class answers by recording its arguments.
private final class iTermServiceProviderFakeWindowController: NSObject {
    struct TabRequest {
        var profile: NSDictionary
        var command: String?
        var environment: NSDictionary?
        var tabIndex: NSNumber?
        var didMakeSession: ((AnyObject?) -> Void)?
        var hasCompletion: Bool
    }

    let name: String
    private(set) var tabRequests = [TabRequest]()

    init(name: String) {
        self.name = name
        super.init()
    }

    @objc(asyncCreateTabWithProfile:withCommand:environment:tabIndex:didMakeSession:completion:)
    func asyncCreateTab(withProfile profile: NSDictionary,
                        withCommand command: String?,
                        environment: NSDictionary?,
                        tabIndex: NSNumber?,
                        didMakeSession: ((AnyObject?) -> Void)?,
                        completion: AnyObject?) {
        tabRequests.append(TabRequest(profile: profile,
                                      command: command,
                                      environment: environment,
                                      tabIndex: tabIndex,
                                      didMakeSession: didMakeSession,
                                      hasCompletion: completion != nil))
    }
}

final class iTermServiceProviderTests: XCTestCase {
    // One call of +[iTermSessionLauncher launchBookmark:...], as the stub saw
    // it, and the stand-in window controller the stub gave the makeSession
    // block.
    private struct Launch {
        var bookmark: NSDictionary?
        var inTerminal: AnyObject?
        var style: UInt
        var url: NSString?
        var hotkeyWindowType: UInt
        var makeKey: Bool
        var canActivate: Bool
        var respectTabbingMode: Bool
        var index: NSNumber?
        var command: NSString?
        var hasMakeSession: Bool
        var hasDidMakeSession: Bool
        var hasCompletion: Bool
        var windowController: iTermServiceProviderFakeWindowController
        // What the provider passed to the makeSession block's completion.
        var sessionsReported = [AnyObject?]()
    }

    private typealias MakeSessionCompletion = @convention(block) (AnyObject?) -> Void
    private typealias MakeSession = @convention(block) (NSDictionary, AnyObject, @escaping MakeSessionCompletion) -> Void
    private typealias LaunchStub = @convention(block) (AnyObject, NSDictionary?, AnyObject?, UInt, NSString?, UInt,
                                                       Bool, Bool, Bool, NSNumber?, NSString?,
                                                       MakeSession?, AnyObject?, AnyObject?) -> Void
    private typealias CurrentTerminalStub = @convention(block) (AnyObject) -> AnyObject?

    private static let launchSelector = NSSelectorFromString(
        "launchBookmark:inTerminal:style:withURL:hotkeyWindowType:makeKey:canActivate:respectTabbingMode:index:command:makeSession:didMakeSession:completion:")

    // The profile the stub passes to the makeSession block, standing in for
    // the default profile the real launcher would pass.
    private static let launcherProfile: NSDictionary = ["Name": "iTermServiceProviderTests", "Guid": "test-guid"]

    private let unitClassName = "iTermServiceProvider"
    private var pasteboard: NSPasteboard?
    private var temporaryDirectory: URL?
    private var launches = [Launch]()
    private var restorations = [() -> Void]()

    override func tearDown() {
        for restore in restorations.reversed() {
            restore()
        }
        restorations.removeAll()
        pasteboard?.releaseGlobally()
        pasteboard = nil
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        temporaryDirectory = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func unitClass() throws -> AnyClass {
        return try XCTUnwrap(NSClassFromString(unitClassName))
    }

    private func makeProvider() throws -> NSObject {
        let cls = try XCTUnwrap(unitClass() as? NSObject.Type)
        return cls.init()
    }

    // The provider implements the service methods without declaring the
    // test protocol, as the system expects of a services provider. An
    // optional call through AnyObject looks the method up by its selector
    // and sends the Objective-C message; it gives nil, and the assertion
    // fails, if the provider does not respond to the selector.
    private func openTab(_ provider: AnyObject, _ board: NSPasteboard?, userData: String?) {
        let sent: Void? = provider.serviceProviderTest_openTab?(board, userData: userData, error: nil)
        XCTAssertNotNil(sent, "the provider does not respond to openTab:userData:error:")
    }

    private func openWindow(_ provider: AnyObject, _ board: NSPasteboard?, userData: String?) {
        let sent: Void? = provider.serviceProviderTest_openWindow?(board, userData: userData, error: nil)
        XCTAssertNotNil(sent, "the provider does not respond to openWindow:userData:error:")
    }

    private func makePasteboard() -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("iTermServiceProviderTests-\(UUID().uuidString)"))
        board.clearContents()
        pasteboard = board
        return board
    }

    // Makes a new empty directory under the system's temporary directory and
    // returns its URL. The directory is deleted in tearDown.
    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("iTermServiceProviderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        temporaryDirectory = url
        return url
    }

    // Replaces the session launcher's full launch method with a stub that
    // records each call in `launches` and calls the makeSession block at once
    // with `launcherProfile` and a new stand-in window controller.
    private func stubSessionLauncher() throws {
        let launcherClass: AnyClass = try XCTUnwrap(NSClassFromString("iTermSessionLauncher"))
        let method = try XCTUnwrap(class_getClassMethod(launcherClass, Self.launchSelector))
        let stub: LaunchStub = { [weak self] _, bookmark, inTerminal, style, url, hotkeyWindowType,
                                 makeKey, canActivate, respectTabbingMode, index, command,
                                 makeSession, didMakeSession, completion in
            guard let self else {
                return
            }
            let windowController = iTermServiceProviderFakeWindowController(name: "launch \(self.launches.count)")
            self.launches.append(Launch(bookmark: bookmark,
                                        inTerminal: inTerminal,
                                        style: style,
                                        url: url,
                                        hotkeyWindowType: hotkeyWindowType,
                                        makeKey: makeKey,
                                        canActivate: canActivate,
                                        respectTabbingMode: respectTabbingMode,
                                        index: index,
                                        command: command,
                                        hasMakeSession: makeSession != nil,
                                        hasDidMakeSession: didMakeSession != nil,
                                        hasCompletion: completion != nil,
                                        windowController: windowController))
            let index = self.launches.count - 1
            makeSession?(Self.launcherProfile, windowController, { [weak self] session in
                self?.launches[index].sessionsReported.append(session)
            })
        }
        let stubIMP = imp_implementationWithBlock(stub)
        let original = method_setImplementation(method, stubIMP)
        restorations.append {
            method_setImplementation(method, original)
            imp_removeBlock(stubIMP)
        }
    }

    // Makes -[iTermController currentTerminal] return `terminal` until
    // tearDown.
    private func stubCurrentTerminal(_ terminal: AnyObject?) throws {
        let method = try XCTUnwrap(class_getInstanceMethod(iTermController.self,
                                                           NSSelectorFromString("currentTerminal")))
        let stub: CurrentTerminalStub = { _ in terminal }
        let stubIMP = imp_implementationWithBlock(stub)
        let original = method_setImplementation(method, stubIMP)
        restorations.append {
            method_setImplementation(method, original)
            imp_removeBlock(stubIMP)
        }
    }

    // The profile the provider gives the new tab for `directory`: the
    // launcher's profile with a custom directory, taken literally.
    private func expectedProfile(directory: String) -> NSDictionary {
        let profile = NSMutableDictionary(dictionary: Self.launcherProfile)
        profile[KEY_CUSTOM_DIRECTORY] = "Yes"
        profile[KEY_WORKING_DIRECTORY] = iTermExpressionParser.directory(forLiteralPath: directory)
        return profile
    }

    private func profiles(of launch: Launch) -> [NSDictionary] {
        return launch.windowController.tabRequests.map { $0.profile }
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try unitClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
        XCTAssertNotNil(try makeProvider())
    }

    func testServiceMethodsAndEncodings() throws {
        let cls: AnyClass = try unitClass()
        for name in ["openTab:userData:error:", "openWindow:userData:error:"] {
            let method = try XCTUnwrap(class_getInstanceMethod(cls, NSSelectorFromString(name)), name)
            XCTAssertEqual(method_getTypeEncoding(method).map { String(cString: $0) }, "v40@0:8@16@24^@32", name)
        }
    }

    // Every NSServices entry of the app's Info.plist names a method the
    // provider implements, and the two the provider implements are the two
    // the plist names.
    func testInfoPlistServicesReachTheProvider() throws {
        let cls: AnyClass = try unitClass()
        let services = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]])
        let messages = services.compactMap { $0["NSMessage"] as? String }
        XCTAssertEqual(Set(messages), ["openTab", "openWindow"])
        for message in messages {
            let selector = NSSelectorFromString(message + ":userData:error:")
            XCTAssertTrue(class_respondsToSelector(cls, selector), message)
        }
    }

    // The provider keeps nothing alive and is not kept alive by a call that
    // opens a directory: once the last reference goes, it is deallocated.
    func testProviderIsDeallocatedAfterUse() throws {
        try stubCurrentTerminal(nil)
        try stubSessionLauncher()
        let directory = try makeTemporaryDirectory()
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([directory as NSURL]))
        weak var weakProvider: NSObject?
        try autoreleasepool {
            let cls = try XCTUnwrap(unitClass() as? NSObject.Type)
            let object = cls.init()
            weakProvider = object
            openTab(object, board, userData: nil)
        }
        XCTAssertEqual(launches.count, 1)
        XCTAssertNil(weakProvider)
    }

    // MARK: - Opening nothing

    func testOpenTabWithAnEmptyPasteboardOpensNothing() throws {
        try stubSessionLauncher()
        let provider = try makeProvider()
        openTab(provider, makePasteboard(), userData: nil)
        XCTAssertEqual(launches.count, 0)
    }

    func testOpenWindowWithAnEmptyPasteboardOpensNothing() throws {
        try stubSessionLauncher()
        let provider = try makeProvider()
        openWindow(provider, makePasteboard(), userData: "ignored")
        XCTAssertEqual(launches.count, 0)
    }

    // A nil pasteboard yields no URLs, so neither service opens anything.
    func testNilPasteboardOpensNothing() throws {
        try stubSessionLauncher()
        let provider = try makeProvider()
        openTab(provider, nil, userData: nil)
        openWindow(provider, nil, userData: nil)
        XCTAssertEqual(launches.count, 0)
    }

    // A file URL whose file does not exist is skipped.
    func testMissingFileOpensNothing() throws {
        try stubSessionLauncher()
        let provider = try makeProvider()
        let board = makePasteboard()
        let missing = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/file.txt")
        XCTAssertTrue(board.writeObjects([missing as NSURL]))
        openTab(provider, board, userData: nil)
        openWindow(provider, board, userData: nil)
        XCTAssertEqual(launches.count, 0)
    }

    // Text that is not a URL is ignored.
    func testPlainTextOpensNothing() throws {
        try stubSessionLauncher()
        let provider = try makeProvider()
        let board = makePasteboard()
        XCTAssertTrue(board.setString("not a file", forType: .string))
        openWindow(provider, board, userData: nil)
        XCTAssertEqual(launches.count, 0)
    }

    // The services entries accept plain text, but the provider reads only
    // URLs from the pasteboard, so the path of an existing directory sent
    // as plain text opens nothing.
    func testPlainTextNamingAnExistingDirectoryOpensNothing() throws {
        try stubSessionLauncher()
        let provider = try makeProvider()
        let directory = try makeTemporaryDirectory()
        let board = makePasteboard()
        XCTAssertTrue(board.setString(directory.path, forType: .string))
        openTab(provider, board, userData: nil)
        openWindow(provider, board, userData: nil)
        XCTAssertEqual(launches.count, 0)
    }

    // MARK: - Opening directories and files

    // A directory opens one tab whose profile is the launcher's profile with
    // a custom working directory set to that directory. The launch asks for
    // a tab in the current terminal, with the launcher's other options at
    // fixed values.
    func testOpenTabOnADirectoryLaunchesInTheCurrentTerminal() throws {
        let current = iTermServiceProviderFakeWindowController(name: "current")
        try stubCurrentTerminal(current)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let directory = try makeTemporaryDirectory()
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([directory as NSURL]))

        openTab(provider, board, userData: nil)

        XCTAssertEqual(launches.count, 1)
        let launch = try XCTUnwrap(launches.first)
        XCTAssertNil(launch.bookmark)
        XCTAssertTrue(launch.inTerminal === current)
        XCTAssertEqual(launch.style, iTermOpenStyle.tab.rawValue)
        XCTAssertNil(launch.url)
        XCTAssertEqual(launch.hotkeyWindowType, iTermHotkeyWindowType.none.rawValue)
        XCTAssertTrue(launch.makeKey)
        XCTAssertTrue(launch.canActivate)
        XCTAssertFalse(launch.respectTabbingMode)
        XCTAssertNil(launch.index)
        XCTAssertNil(launch.command)
        XCTAssertTrue(launch.hasMakeSession)
        XCTAssertFalse(launch.hasDidMakeSession)
        XCTAssertFalse(launch.hasCompletion)

        XCTAssertEqual(launch.windowController.tabRequests.count, 1)
        let request = try XCTUnwrap(launch.windowController.tabRequests.first)
        XCTAssertEqual(request.profile, expectedProfile(directory: directory.path))
        XCTAssertNil(request.command)
        XCTAssertNil(request.environment)
        XCTAssertNil(request.tabIndex)
        XCTAssertNotNil(request.didMakeSession)
        XCTAssertFalse(request.hasCompletion)
    }

    // The window service ignores the current terminal and launches with no
    // window, so the launcher makes a new one.
    func testOpenWindowOnADirectoryLaunchesWithNoTerminal() throws {
        let current = iTermServiceProviderFakeWindowController(name: "current")
        try stubCurrentTerminal(current)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let directory = try makeTemporaryDirectory()
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([directory as NSURL]))

        openWindow(provider, board, userData: nil)

        XCTAssertEqual(launches.count, 1)
        let launch = try XCTUnwrap(launches.first)
        XCTAssertNil(launch.inTerminal)
        XCTAssertEqual(launch.style, iTermOpenStyle.tab.rawValue)
        XCTAssertEqual(profiles(of: launch), [expectedProfile(directory: directory.path)])
    }

    // A file that exists opens its parent directory.
    func testAFileOpensItsParentDirectory() throws {
        try stubCurrentTerminal(nil)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let directory = try makeTemporaryDirectory()
        let file = directory.appendingPathComponent("file.txt")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data("x".utf8)))
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([file as NSURL]))

        openTab(provider, board, userData: nil)

        XCTAssertEqual(launches.count, 1)
        let launch = try XCTUnwrap(launches.first)
        XCTAssertEqual(profiles(of: launch), [expectedProfile(directory: directory.path)])
    }

    // The working directory setting is an interpolated string. A directory
    // whose name looks like an interpolation is escaped, so that the new
    // tab starts in the directory with that literal name.
    func testDirectoryNameIsTakenLiterally() throws {
        try stubCurrentTerminal(nil)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let parent = try makeTemporaryDirectory()
        let directory = parent.appendingPathComponent(#"\(user.home)"#, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([directory as NSURL]))

        openWindow(provider, board, userData: nil)

        let launch = try XCTUnwrap(launches.first)
        let request = try XCTUnwrap(launch.windowController.tabRequests.first)
        let workingDirectory = try XCTUnwrap(request.profile[KEY_WORKING_DIRECTORY] as? String)
        XCTAssertNotEqual(workingDirectory, directory.path)
        XCTAssertEqual(workingDirectory, iTermExpressionParser.directory(forLiteralPath: directory.path))
    }

    // With no current terminal, the tab service opens the first directory
    // in a new window and every later one as a tab of that window.
    func testOpenTabWithNoCurrentTerminalPutsLaterDirectoriesInTheFirstNewWindow() throws {
        try stubCurrentTerminal(nil)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let parent = try makeTemporaryDirectory()
        let first = parent.appendingPathComponent("first", isDirectory: true)
        let second = parent.appendingPathComponent("second", isDirectory: true)
        let third = parent.appendingPathComponent("third", isDirectory: true)
        for directory in [first, second, third] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([first as NSURL, second as NSURL, third as NSURL]))

        openTab(provider, board, userData: nil)

        XCTAssertEqual(launches.count, 3)
        guard launches.count == 3 else {
            return
        }
        XCTAssertNil(launches[0].inTerminal)
        XCTAssertTrue(launches[1].inTerminal === launches[0].windowController)
        XCTAssertTrue(launches[2].inTerminal === launches[0].windowController)
        XCTAssertEqual(profiles(of: launches[0]), [expectedProfile(directory: first.path)])
        XCTAssertEqual(profiles(of: launches[1]), [expectedProfile(directory: second.path)])
        XCTAssertEqual(profiles(of: launches[2]), [expectedProfile(directory: third.path)])
    }

    // With a current terminal, every directory goes to that terminal.
    func testOpenTabWithACurrentTerminalPutsEveryDirectoryThere() throws {
        let current = iTermServiceProviderFakeWindowController(name: "current")
        try stubCurrentTerminal(current)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let parent = try makeTemporaryDirectory()
        let first = parent.appendingPathComponent("first", isDirectory: true)
        let second = parent.appendingPathComponent("second", isDirectory: true)
        for directory in [first, second] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([first as NSURL, second as NSURL]))

        openTab(provider, board, userData: nil)

        XCTAssertEqual(launches.count, 2)
        XCTAssertTrue(launches.allSatisfy { $0.inTerminal === current })
    }

    // The window service opens every directory in a window of its own.
    func testOpenWindowOpensEachDirectoryInItsOwnWindow() throws {
        try stubCurrentTerminal(nil)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let parent = try makeTemporaryDirectory()
        let first = parent.appendingPathComponent("first", isDirectory: true)
        let second = parent.appendingPathComponent("second", isDirectory: true)
        for directory in [first, second] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([first as NSURL, second as NSURL]))

        openWindow(provider, board, userData: nil)

        XCTAssertEqual(launches.count, 2)
        XCTAssertTrue(launches.allSatisfy { $0.inTerminal == nil })
        XCTAssertEqual(launches.map { profiles(of: $0) },
                       [[expectedProfile(directory: first.path)], [expectedProfile(directory: second.path)]])
    }

    // A missing path among existing ones is skipped, and the order of the
    // others is kept.
    func testMissingPathAmongExistingOnesIsSkipped() throws {
        try stubCurrentTerminal(nil)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let parent = try makeTemporaryDirectory()
        let existing = parent.appendingPathComponent("existing", isDirectory: true)
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        let missing = parent.appendingPathComponent("missing", isDirectory: true)
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([missing as NSURL, existing as NSURL]))

        openWindow(provider, board, userData: nil)

        XCTAssertEqual(launches.count, 1)
        XCTAssertEqual(launches.map { profiles(of: $0) }, [[expectedProfile(directory: existing.path)]])
    }

    // The tab's didMakeSession block passes the new session on to the
    // completion block the launcher gave makeSession, which is how the
    // launcher learns that the session exists.
    func testNewSessionIsReportedToTheLauncher() throws {
        try stubCurrentTerminal(nil)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let directory = try makeTemporaryDirectory()
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([directory as NSURL]))

        openTab(provider, board, userData: nil)

        let launch = try XCTUnwrap(launches.first)
        let request = try XCTUnwrap(launch.windowController.tabRequests.first)
        let didMakeSession = try XCTUnwrap(request.didMakeSession)
        XCTAssertTrue(launches[0].sessionsReported.isEmpty)
        let session = NSObject()
        didMakeSession(session)
        XCTAssertEqual(launches[0].sessionsReported.count, 1)
        XCTAssertTrue(launches[0].sessionsReported.first.flatMap { $0 } === session)
    }

    // MARK: - Symbolic links

    // A symbolic link to a directory counts as a directory, because the
    // existence check follows links, and the new tab starts at the link's
    // own path, not at the directory it points to.
    func testLinkToADirectoryOpensTheLinkItself() throws {
        try stubCurrentTerminal(nil)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let parent = try makeTemporaryDirectory()
        let target = parent.appendingPathComponent("target", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let links = parent.appendingPathComponent("links", isDirectory: true)
        try FileManager.default.createDirectory(at: links, withIntermediateDirectories: true)
        let link = links.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([link as NSURL]))

        openWindow(provider, board, userData: nil)

        XCTAssertEqual(launches.count, 1)
        XCTAssertEqual(launches.map { profiles(of: $0) }, [[expectedProfile(directory: link.path)]])
    }

    // A symbolic link to a file opens the folder that holds the link, not
    // the folder that holds the file.
    func testLinkToAFileOpensTheLinksParent() throws {
        try stubCurrentTerminal(nil)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let parent = try makeTemporaryDirectory()
        let targets = parent.appendingPathComponent("targets", isDirectory: true)
        try FileManager.default.createDirectory(at: targets, withIntermediateDirectories: true)
        let file = targets.appendingPathComponent("file.txt")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data("x".utf8)))
        let links = parent.appendingPathComponent("links", isDirectory: true)
        try FileManager.default.createDirectory(at: links, withIntermediateDirectories: true)
        let link = links.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([link as NSURL]))

        openWindow(provider, board, userData: nil)

        XCTAssertEqual(launches.count, 1)
        XCTAssertEqual(launches.map { profiles(of: $0) }, [[expectedProfile(directory: links.path)]])
    }

    // A symbolic link whose target does not exist is skipped, like a
    // missing file.
    func testBrokenLinkOpensNothing() throws {
        try stubCurrentTerminal(nil)
        try stubSessionLauncher()
        let provider = try makeProvider()
        let parent = try makeTemporaryDirectory()
        let link = parent.appendingPathComponent("broken")
        try FileManager.default.createSymbolicLink(at: link,
                                                   withDestinationURL: parent.appendingPathComponent("missing"))
        let board = makePasteboard()
        XCTAssertTrue(board.writeObjects([link as NSURL]))

        openWindow(provider, board, userData: nil)

        XCTAssertEqual(launches.count, 0)
    }
}
