//
//  iTermScriptChooserTests.swift
//  ModernTests
//
//  Characterization tests for iTermScriptChooser, which shows an open panel
//  in the Scripts folder so the user can pick scripts to export, and for
//  iTermSigningAccessoryView, the panel's accessory: a checkbox to code-sign
//  the export, a pop-up of the keychain's signing identities, and a checkbox
//  to offer automatic launch on installation.
//
//  Nothing is put on screen and the keychain is never read. While a test
//  runs, -[NSOpenPanel beginWithCompletionHandler:] is replaced by an
//  implementation that records the panel and its completion handler instead
//  of showing the panel, and +[SIGIdentity allSigningIdentities] is replaced
//  by one that returns identities the test made. The originals are put back
//  afterwards. The tests reach the chooser's private methods through the
//  selectors AppKit and the chooser itself use.
//

import AppKit
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

// The chooser's private selectors, sent by name through AnyObject.
@objc private protocol ScriptChooserSelectors {
    @objc(setValidator:)
    func setValidatorBySelector(_ block: (@convention(block) (URL) -> Bool)?)

    @objc(setCompletion:)
    func setCompletionBySelector(_ block: (@convention(block) (URL?, SIGIdentity?) -> Void)?)

    @objc(panel)
    func panelBySelector() -> NSOpenPanel?

    @objc(setPanel:)
    func setPanelBySelector(_ panel: NSOpenPanel?)

    @objc(choose)
    func chooseBySelector()

    @objc(didChooseWithResult:)
    func didChooseBySelector(_ result: NSApplication.ModalResponse)

    @objc(newSigningAccessoryView)
    func newSigningAccessoryViewBySelector() -> NSView?
}

// The accessory view's selectors, sent by name through AnyObject.
@objc private protocol SigningAccessorySelectors {
    @objc(selectedSigningIdentity)
    func selectedSigningIdentityBySelector() -> SIGIdentity?

    @objc(autolaunch)
    func autolaunchBySelector() -> Bool

    @objc(setAutolaunchByDefault:)
    func setAutolaunchByDefaultBySelector(_ launch: Bool)
}

// A certificate whose description and expiration date the test chooses.
private final class FakeSigningCertificate: SIGCertificate {
    // A self-signed P-256 certificate for "Script Chooser Test". SIGCertificate
    // needs a real certificate to initialize; the description and date this
    // class reports replace the ones the certificate holds.
    private static let der = Data(base64Encoded:
        "MIIBcjCCARigAwIBAgIUR5fFXJRfIg6eRjTysG1h6rwvyM8wCgYIKoZIzj0EAwIwHjEcMBoGA1UE" +
        "AwwTU2NyaXB0IENob29zZXIgVGVzdDAgFw0yNzAxMDExMDExNTJaGA8yMTI2MTIwODEwMTE1Mlow" +
        "HjEcMBoGA1UEAwwTU2NyaXB0IENob29zZXIgVGVzdDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IA" +
        "BMb2srbmLUg7Ng7Myr6MVJZdn65BWzqUJAihaEA37e/Ho/J0HRjWwyUUrJ+hhS0Y4whdRZCw3Dd+" +
        "f5Aj8HdMjUKjMjAwMB0GA1UdDgQWBBRyy+kwgIfk1RS/Aefe3bL2IN+PsTAPBgNVHRMBAf8EBTAD" +
        "AQH/MAoGCCqGSM49BAMCA0gAMEUCIFbVJLE8aN9kl71F0zk1BFKSt9X8wGi6ixKHb7meHnlmAiEA" +
        "qIkuTWLBATteYqiCwSa+xDjh7ISW2pdhjTYhdd/X8V4=") ?? Data()

    private let fakeDescription: String?
    private let fakeExpiration: Date?

    init?(description: String?, expiration: Date?) {
        fakeDescription = description
        fakeExpiration = expiration
        super.init(data: Self.der)
    }

    override var longDescription: String? {
        return fakeDescription
    }

    override var expirationDate: Date? {
        return fakeExpiration
    }
}

// A signing identity that reports a fake certificate. SIGIdentity only
// retains and releases the reference it is made with until one of its own
// accessors calls a Security function on it, and the accessor the code under
// test uses, -signingCertificate, is overridden here. So the certificate's
// reference stands in for an identity reference, which cannot be made without
// a private key in a keychain.
private final class FakeSigningIdentity: SIGIdentity {
    private let certificate: FakeSigningCertificate

    init?(description: String?, expiration: Date?) {
        guard let certificate = FakeSigningCertificate(description: description, expiration: expiration),
              let reference = certificate.secCertificate else {
            return nil
        }
        self.certificate = certificate
        // SWIFT-MIGRATION-UNSAFE(system): the Security framework makes a SecIdentity only from a private key in a keychain, and SIGIdentity only retains and releases this reference.
        super.init(secIdentity: unsafeBitCast(reference, to: SecIdentity.self))
    }

    override var signingCertificate: SIGCertificate? {
        return certificate
    }
}

// An open panel that reports chosen URLs the test sets and records every
// directory URL assigned to it.
private final class StubOpenPanel: NSOpenPanel {
    var chosenURLs = [URL]()
    var assignedDirectoryURLs = [URL?]()

    override var urls: [URL] {
        return chosenURLs
    }

    override var url: URL? {
        return chosenURLs.first
    }

    override var directoryURL: URL? {
        get {
            return super.directoryURL
        }
        set {
            assignedDirectoryURLs.append(newValue)
            super.directoryURL = newValue
        }
    }
}

// What the replacement of -beginWithCompletionHandler: saw. It holds the
// completion handler as a shown panel would until it completes.
private final class PanelRecorder {
    var panel: NSSavePanel?
    var handler: ((NSApplication.ModalResponse) -> Void)?
    var beginCount = 0
}

// What one call of a completion block received.
private struct MultiCompletionCall {
    var urls: [URL]?
    var identity: SIGIdentity?
    var autolaunch: Bool
}

// The identities the replacement of +allSigningIdentities returns.
private final class IdentityStore {
    var identities = [SIGIdentity]()
}

private struct SingleCompletionCall {
    var url: URL?
    var identity: SIGIdentity?
}

final class iTermScriptChooserTests: XCTestCase {
    private var recorder = PanelRecorder()
    private let identityStore = IdentityStore()
    private var restorers = [() -> Void]()
    private var temporaryDirectories = [URL]()

    private let expiration = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private var identities: [SIGIdentity] {
        get {
            return identityStore.identities
        }
        set {
            identityStore.identities = newValue
        }
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        recorder = PanelRecorder()
        identities = []

        let beginSelector = #selector(NSSavePanel.begin(completionHandler:))
        let beginMethod = try XCTUnwrap(class_getInstanceMethod(NSOpenPanel.self, beginSelector))
        let begin: @convention(block) (NSSavePanel, @escaping @convention(block) (NSApplication.ModalResponse) -> Void) -> Void = { [recorder] panel, handler in
            recorder.panel = panel
            recorder.handler = handler
            recorder.beginCount += 1
        }
        let beginIMP = imp_implementationWithBlock(begin)
        let originalBegin = method_setImplementation(beginMethod, beginIMP)
        restorers.append {
            method_setImplementation(beginMethod, originalBegin)
            imp_removeBlock(beginIMP)
        }

        let identitiesSelector = #selector(SIGIdentity.allSigningIdentities)
        let identitiesMethod = try XCTUnwrap(class_getClassMethod(SIGIdentity.self, identitiesSelector))
        let allIdentities: @convention(block) (AnyObject) -> NSArray = { [identityStore] _ in
            return identityStore.identities as NSArray
        }
        let identitiesIMP = imp_implementationWithBlock(allIdentities)
        let originalIdentities = method_setImplementation(identitiesMethod, identitiesIMP)
        restorers.append {
            method_setImplementation(identitiesMethod, originalIdentities)
            imp_removeBlock(identitiesIMP)
        }
    }

    override func tearDownWithError() throws {
        for restore in restorers.reversed() {
            restore()
        }
        restorers = []
        for directory in temporaryDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        temporaryDirectories = []
        recorder = PanelRecorder()
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func identity(_ description: String?, expiration: Date? = nil) throws -> SIGIdentity {
        return try XCTUnwrap(FakeSigningIdentity(description: description,
                                                 expiration: expiration ?? self.expiration))
    }

    private func localized(_ key: String, _ value: String) -> String {
        return Bundle.main.localizedString(forKey: key, value: value, table: nil)
    }

    private var signTitle: String {
        return localized("ScriptChooser.CodeSignLabel", "Code-sign exported script using identity: ")
    }

    private var launchTitle: String {
        return localized("ScriptChooser.OfferAutoLaunch", "Offer to launch automatically during installation")
    }

    private func expectedTitle(_ description: String, _ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = DateFormatter.dateFormat(fromTemplate: "MM-dd-yyyy", options: 0, locale: Locale.current)
        let format = localized("ScriptChooser.IdentityExpires", "%1$@, expires %2$@")
        return String(format: format, description, formatter.string(from: date))
    }

    private func controls(of view: NSView) throws -> (sign: NSButton, identities: NSPopUpButton, launch: NSButton) {
        XCTAssertEqual(view.subviews.count, 3)
        let popUp = try XCTUnwrap(view.subviews.compactMap { $0 as? NSPopUpButton }.first)
        let buttons = view.subviews.compactMap { $0 as? NSButton }.filter { !($0 is NSPopUpButton) }
        let sign = try XCTUnwrap(buttons.first { $0.title == signTitle })
        let launch = try XCTUnwrap(buttons.first { $0.title == launchTitle })
        return (sign, popUp, launch)
    }

    private func makeAccessoryView() throws -> NSView {
        let chooser = iTermScriptChooser()
        let object: AnyObject = chooser
        let view = try XCTUnwrap(object.newSigningAccessoryViewBySelector?() ?? nil)
        return view
    }

    // Starts the chooser through its class method and returns the panel it
    // began, with the calls its completion block received.
    private func chooseMultiple(autoLaunchByDefault: Bool = false,
                                validator: @escaping (URL?) -> Bool = { _ in true }) throws -> (NSSavePanel, () -> [MultiCompletionCall]) {
        var calls = [MultiCompletionCall]()
        iTermScriptChooser.chooseMultiple(validator: { url in validator(url) },
                                          autoLaunchByDefault: autoLaunchByDefault,
                                          completion: { urls, identity, autolaunch in
            calls.append(MultiCompletionCall(urls: urls, identity: identity, autolaunch: autolaunch))
        })
        XCTAssertEqual(recorder.beginCount, 1)
        let panel = try XCTUnwrap(recorder.panel)
        return (panel, { calls })
    }

    private func chooser(of panel: NSSavePanel) throws -> AnyObject {
        return try XCTUnwrap(panel.delegate as AnyObject?)
    }

    private func complete(_ result: NSApplication.ModalResponse) throws {
        let handler = try XCTUnwrap(recorder.handler)
        autoreleasepool {
            handler(result)
        }
    }

    private func resolvedPath(_ url: URL?) -> String? {
        return url?.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private func resolvedPath(_ path: String) -> String {
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    // Makes a new empty directory whose last component is `name`.
    private func makeDirectory(named name: String) throws -> String {
        let parent = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("iTermScriptChooserTests-\(UUID().uuidString)")
        temporaryDirectories.append(parent)
        let directory = parent.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.path
    }

    // Runs body with the custom Scripts folder setting turned on and pointing
    // at `path`, and puts both settings back afterwards.
    private func withCustomScriptsFolder(_ path: String, _ body: () throws -> Void) rethrows {
        let keys = [kPreferenceKeyUseCustomScriptsFolder, kPreferenceKeyCustomScriptsFolder]
        let saved = keys.map { iTermUserDefaults.userDefaults().object(forKey: $0) }
        iTermPreferences.setObject(NSNumber(value: true), forKey: kPreferenceKeyUseCustomScriptsFolder)
        iTermPreferences.setObject(path, forKey: kPreferenceKeyCustomScriptsFolder)
        defer {
            for (key, value) in zip(keys, saved) {
                iTermPreferences.setObject(value, forKey: key)
            }
        }
        try body()
    }

    // MARK: - Choosing

    func testChooseMultipleConfiguresThePanel() throws {
        identities = [try identity("Alpha")]
        let (panel, _) = try chooseMultiple()
        let openPanel = try XCTUnwrap(panel as? NSOpenPanel)
        let delegate = try chooser(of: panel)
        XCTAssertEqual(NSStringFromClass(type(of: delegate)), "iTermScriptChooser")
        XCTAssertTrue(openPanel.canChooseFiles)
        XCTAssertTrue(openPanel.canChooseDirectories)
        XCTAssertTrue(openPanel.allowsMultipleSelection)
        let accessory = try XCTUnwrap(openPanel.accessoryView)
        XCTAssertEqual(NSStringFromClass(type(of: accessory)), "iTermSigningAccessoryView")
        XCTAssertTrue(openPanel.isAccessoryViewDisclosed)
    }

    func testChooseStartsInTheCustomScriptsFolder() throws {
        let folder = try makeDirectory(named: "CustomScripts")
        try withCustomScriptsFolder(folder) {
            let (panel, _) = try chooseMultiple()
            XCTAssertEqual(resolvedPath(panel.directoryURL), resolvedPath(folder))
        }
    }

    func testTheChooserLivesUntilThePanelCompletesAndThenGoesAway() throws {
        weak var weakChooser: AnyObject?
        try autoreleasepool {
            let (panel, _) = try chooseMultiple()
            weakChooser = try chooser(of: panel)
        }
        XCTAssertNotNil(weakChooser, "The panel's completion handler keeps the chooser alive")
        try complete(.cancel)
        recorder.handler = nil
        recorder.panel = nil
        XCTAssertNil(weakChooser, "Nothing keeps the chooser once the panel has completed")
    }

    func testCancelReportsNoURLsAndNoIdentity() throws {
        identities = [try identity("Alpha")]
        let (panel, calls) = try chooseMultiple()
        let accessory = try XCTUnwrap(panel.accessoryView)
        try controls(of: accessory).sign.performClick(nil)
        try complete(.cancel)
        XCTAssertEqual(calls().count, 1)
        XCTAssertNil(calls().first?.urls)
        XCTAssertNil(calls().first?.identity)
        XCTAssertEqual(calls().first?.autolaunch, false)
    }

    func testCancelReportsTheAutolaunchCheckbox() throws {
        identities = [try identity("Alpha")]
        let (panel, calls) = try chooseMultiple()
        let parts = try controls(of: try XCTUnwrap(panel.accessoryView))
        parts.sign.performClick(nil)
        parts.launch.performClick(nil)
        try complete(.cancel)
        XCTAssertNil(calls().first?.urls)
        XCTAssertEqual(calls().first?.autolaunch, true)
    }

    func testOKReportsTheChosenURLsTheSelectedIdentityAndAutolaunch() throws {
        let alpha = try identity("Alpha")
        let beta = try identity("Beta")
        identities = [beta, alpha]
        let (panel, calls) = try chooseMultiple()
        let parts = try controls(of: try XCTUnwrap(panel.accessoryView))
        parts.sign.performClick(nil)
        parts.identities.selectItem(at: 1)
        parts.launch.performClick(nil)

        let stub = StubOpenPanel()
        let chosen = [URL(fileURLWithPath: "/tmp/one.py"), URL(fileURLWithPath: "/tmp/two")]
        stub.chosenURLs = chosen
        try chooser(of: panel).setPanelBySelector?(stub)
        try complete(.OK)

        XCTAssertEqual(calls().count, 1)
        XCTAssertEqual(calls().first?.urls, chosen)
        XCTAssertTrue(calls().first?.identity === beta)
        XCTAssertEqual(calls().first?.autolaunch, true)
    }

    func testOKWithSigningOffReportsNoIdentity() throws {
        identities = [try identity("Alpha")]
        let (panel, calls) = try chooseMultiple()
        let stub = StubOpenPanel()
        stub.chosenURLs = [URL(fileURLWithPath: "/tmp/one.py")]
        try chooser(of: panel).setPanelBySelector?(stub)
        try complete(.OK)
        XCTAssertEqual(calls().first?.urls, stub.chosenURLs)
        XCTAssertNil(calls().first?.identity)
        XCTAssertEqual(calls().first?.autolaunch, false)
    }

    func testWithNoSigningIdentitiesThereIsNoAccessoryView() throws {
        identities = []
        let (panel, calls) = try chooseMultiple(autoLaunchByDefault: true)
        XCTAssertNil(panel.accessoryView)
        let stub = StubOpenPanel()
        stub.chosenURLs = [URL(fileURLWithPath: "/tmp/one.py")]
        try chooser(of: panel).setPanelBySelector?(stub)
        try complete(.OK)
        XCTAssertEqual(calls().first?.urls, stub.chosenURLs)
        XCTAssertNil(calls().first?.identity)
        XCTAssertEqual(calls().first?.autolaunch, false)
    }

    func testAutoLaunchByDefaultChecksTheBoxWithoutTurningAutolaunchOn() throws {
        identities = [try identity("Alpha")]
        let (panel, calls) = try chooseMultiple(autoLaunchByDefault: true)
        let accessory = try XCTUnwrap(panel.accessoryView)
        XCTAssertEqual(try controls(of: accessory).launch.state, .on)
        XCTAssertEqual((accessory as AnyObject).autolaunchBySelector?(), false)
        try complete(.cancel)
        XCTAssertEqual(calls().first?.autolaunch, false)
    }

    func testDidChooseReleasesThePanel() throws {
        let (panel, _) = try chooseMultiple()
        let object = try chooser(of: panel)
        XCTAssertNotNil(object.panelBySelector?() ?? nil)
        try complete(.cancel)
        XCTAssertNil(object.panelBySelector?() ?? nil)
    }

    // MARK: - A single selection

    func testSingleSelectionReportsTheChosenURLAndIdentity() throws {
        let alpha = try identity("Alpha")
        identities = [alpha]
        let chooser = iTermScriptChooser()
        let object: AnyObject = chooser
        var calls = [SingleCompletionCall]()
        object.setCompletionBySelector?({ url, identity in
            calls.append(SingleCompletionCall(url: url, identity: identity))
        })
        XCTAssertNotNil(object.chooseBySelector?())
        let panel = try XCTUnwrap(recorder.panel as? NSOpenPanel)
        XCTAssertFalse(panel.allowsMultipleSelection)
        try controls(of: try XCTUnwrap(panel.accessoryView)).sign.performClick(nil)

        let stub = StubOpenPanel()
        stub.chosenURLs = [URL(fileURLWithPath: "/tmp/only.py"), URL(fileURLWithPath: "/tmp/other.py")]
        object.setPanelBySelector?(stub)
        try complete(.OK)
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.url, URL(fileURLWithPath: "/tmp/only.py"))
        XCTAssertTrue(calls.first?.identity === alpha)
    }

    func testSingleSelectionCancelReportsNothing() throws {
        identities = [try identity("Alpha")]
        let chooser = iTermScriptChooser()
        let object: AnyObject = chooser
        var calls = [SingleCompletionCall]()
        object.setCompletionBySelector?({ url, identity in
            calls.append(SingleCompletionCall(url: url, identity: identity))
        })
        XCTAssertNotNil(object.chooseBySelector?())
        try controls(of: try XCTUnwrap(recorder.panel?.accessoryView)).sign.performClick(nil)
        let stub = StubOpenPanel()
        stub.chosenURLs = [URL(fileURLWithPath: "/tmp/only.py")]
        object.setPanelBySelector?(stub)
        try complete(.cancel)
        XCTAssertEqual(calls.count, 1)
        XCTAssertNil(calls.first?.url)
        XCTAssertNil(calls.first?.identity)
    }

    // MARK: - The panel's delegate

    func testShouldEnableURLAsksTheValidator() throws {
        var asked = [URL?]()
        let (panel, _) = try chooseMultiple(validator: { url in
            asked.append(url)
            return url?.lastPathComponent == "yes.py"
        })
        let delegate = try XCTUnwrap(panel.delegate)
        let yes = URL(fileURLWithPath: "/tmp/yes.py")
        let no = URL(fileURLWithPath: "/tmp/no.py")
        XCTAssertEqual(delegate.panel?(panel, shouldEnable: yes), true)
        XCTAssertEqual(delegate.panel?(panel, shouldEnable: no), false)
        XCTAssertEqual(asked, [yes, no])
    }

    func testChangingToADirectoryInsideTheScriptsFolderIsAllowed() throws {
        let folder = try makeDirectory(named: "Scripts")
        try withCustomScriptsFolder(folder) {
            let (panel, _) = try chooseMultiple()
            let delegate = try XCTUnwrap(panel.delegate)
            let sender = StubOpenPanel()
            delegate.panel?(sender, didChangeToDirectoryURL: URL(fileURLWithPath: folder + "/Sub"))
            delegate.panel?(sender, didChangeToDirectoryURL: URL(fileURLWithPath: folder))
            XCTAssertEqual(sender.assignedDirectoryURLs.count, 0)
        }
    }

    func testChangingToADirectoryOutsideTheScriptsFolderGoesBack() throws {
        let folder = try makeDirectory(named: "Scripts")
        try withCustomScriptsFolder(folder) {
            let (panel, _) = try chooseMultiple()
            let delegate = try XCTUnwrap(panel.delegate)
            let sender = StubOpenPanel()
            delegate.panel?(sender, didChangeToDirectoryURL: URL(fileURLWithPath: "/tmp"))
            delegate.panel?(sender, didChangeToDirectoryURL: nil)
            XCTAssertEqual(sender.assignedDirectoryURLs.map { $0?.path }, [folder, folder])
        }
    }

    // The prefix test is -[NSString hasPrefix:] on the path of the URL the
    // panel passes. That method compares a string Foundation made literally,
    // UTF-16 code unit by code unit, and a Swift-native string by canonical
    // equivalence, so whether a precomposed "é" in the Scripts folder's path
    // matches the same letter written as "e" and a combining acute accent
    // depends on how the URL's path was made. The expected answer is the one
    // that method gives for this URL.
    func testTheScriptsFolderPrefixIsNSStringHasPrefixOfTheURLsPath() throws {
        let folder = try makeDirectory(named: "Scr\u{00E9}pts")
        let decomposed = URL(fileURLWithPath: (folder as NSString).deletingLastPathComponent + "/Scre\u{0301}pts/Sub")
        let matches = ((decomposed as NSURL).path as NSString?)?.hasPrefix(folder) ?? false
        try withCustomScriptsFolder(folder) {
            let (panel, _) = try chooseMultiple()
            let delegate = try XCTUnwrap(panel.delegate)
            let sender = StubOpenPanel()
            delegate.panel?(sender, didChangeToDirectoryURL: URL(fileURLWithPath: folder + "/Sub"))
            XCTAssertEqual(sender.assignedDirectoryURLs.count, 0)
            delegate.panel?(sender, didChangeToDirectoryURL: decomposed)
            XCTAssertEqual(sender.assignedDirectoryURLs.map { $0?.path }, matches ? [] : [folder])
        }
    }

    // MARK: - The signing accessory view

    func testNoAccessoryViewWithoutSigningIdentities() throws {
        identities = []
        let object: AnyObject = iTermScriptChooser()
        XCTAssertNil(object.newSigningAccessoryViewBySelector?() ?? nil)
    }

    func testAccessoryViewControlsStartUnchecked() throws {
        identities = [try identity("Alpha")]
        let view = try makeAccessoryView()
        let parts = try controls(of: view)
        XCTAssertEqual(parts.sign.state, .off)
        XCTAssertTrue(parts.sign.isEnabled)
        XCTAssertFalse(parts.identities.isEnabled)
        XCTAssertFalse(parts.identities.pullsDown)
        XCTAssertEqual(parts.launch.state, .off)
        XCTAssertFalse(parts.launch.isEnabled)
        XCTAssertNil((view as AnyObject).selectedSigningIdentityBySelector?() ?? nil)
        XCTAssertEqual((view as AnyObject).autolaunchBySelector?(), false)
    }

    func testIdentitiesAreListedByDescriptionAsCompareOrdersThem() throws {
        let dates = [Date(timeIntervalSinceReferenceDate: 700_000_000),
                     Date(timeIntervalSinceReferenceDate: 710_000_000),
                     Date(timeIntervalSinceReferenceDate: 720_000_000),
                     Date(timeIntervalSinceReferenceDate: 730_000_000)]
        // -[NSString compare:] puts a precomposed "É" with "E"; Swift's < puts
        // it after "Z".
        identities = [try identity("Fermer", expiration: dates[0]),
                      try identity("Zulu", expiration: dates[1]),
                      try identity("\u{00C9}diter", expiration: dates[2]),
                      try identity("Alpha", expiration: dates[3])]
        let parts = try controls(of: try makeAccessoryView())
        let items = parts.identities.itemArray
        XCTAssertEqual(items.map(\.title), [expectedTitle("Alpha", dates[3]),
                                            expectedTitle("\u{00C9}diter", dates[2]),
                                            expectedTitle("Fermer", dates[0]),
                                            expectedTitle("Zulu", dates[1])])
        XCTAssertEqual(items.map(\.tag), [0, 1, 2, 3])
        XCTAssertEqual(items.map(\.keyEquivalent), ["", "", "", ""])
    }

    func testAnIdentityWithNoDescriptionOrDateIsTitledNull() throws {
        identities = [try XCTUnwrap(FakeSigningIdentity(description: nil, expiration: nil))]
        let parts = try controls(of: try makeAccessoryView())
        let format = localized("ScriptChooser.IdentityExpires", "%1$@, expires %2$@")
        XCTAssertEqual(parts.identities.itemArray.map(\.title),
                       [String(format: format, "(null)", "(null)")])
    }

    func testTheSignCheckboxEnablesThePopUpAndTheAutolaunchCheckbox() throws {
        identities = [try identity("Alpha")]
        let parts = try controls(of: try makeAccessoryView())
        parts.sign.performClick(nil)
        XCTAssertEqual(parts.sign.state, .on)
        XCTAssertTrue(parts.identities.isEnabled)
        XCTAssertTrue(parts.launch.isEnabled)
        parts.sign.performClick(nil)
        XCTAssertEqual(parts.sign.state, .off)
        XCTAssertFalse(parts.identities.isEnabled)
        XCTAssertFalse(parts.launch.isEnabled)
    }

    func testTheSelectedIdentityFollowsThePopUpWhileSigningIsOn() throws {
        let alpha = try identity("Alpha")
        let beta = try identity("Beta")
        identities = [beta, alpha]
        let view = try makeAccessoryView()
        let parts = try controls(of: view)
        let object: AnyObject = view
        parts.sign.performClick(nil)
        XCTAssertTrue((object.selectedSigningIdentityBySelector?() ?? nil) === alpha)
        parts.identities.selectItem(at: 1)
        XCTAssertTrue((object.selectedSigningIdentityBySelector?() ?? nil) === beta)
        parts.sign.performClick(nil)
        XCTAssertNil(object.selectedSigningIdentityBySelector?() ?? nil)
    }

    func testTheAutolaunchCheckboxSetsAutolaunch() throws {
        identities = [try identity("Alpha")]
        let view = try makeAccessoryView()
        let parts = try controls(of: view)
        let object: AnyObject = view
        parts.sign.performClick(nil)
        parts.launch.performClick(nil)
        XCTAssertEqual(parts.launch.state, .on)
        XCTAssertEqual(object.autolaunchBySelector?(), true)
        parts.launch.performClick(nil)
        XCTAssertEqual(object.autolaunchBySelector?(), false)
    }

    func testSetAutolaunchByDefaultSetsTheCheckboxOnly() throws {
        identities = [try identity("Alpha")]
        let view = try makeAccessoryView()
        let parts = try controls(of: view)
        let object: AnyObject = view
        object.setAutolaunchByDefaultBySelector?(true)
        XCTAssertEqual(parts.launch.state, .on)
        XCTAssertEqual(object.autolaunchBySelector?(), false)
        object.setAutolaunchByDefaultBySelector?(false)
        XCTAssertEqual(parts.launch.state, .off)
    }
}
