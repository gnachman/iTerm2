//
//  iTermRightGutterPanelRegistryTests.swift
//  ModernTests
//
//  Tests of the registry of right-gutter panel types. Each test makes its own
//  registry so that the panels the app registers at launch in the shared one
//  do not affect the results.
//

import XCTest
@testable import iTerm2SharedARC

// A panel that records which factory made it. The registry only creates and
// returns panels, so nothing here is drawn or attached to a session.
private final class FakeRightGutterPanel: NSObject, iTermRightGutterPanel {
    let panelIdentifier: String
    let maker: String
    let view = NSView()
    let width: CGFloat = 10
    let visible = true
    weak var panelDelegate: iTermRightGutterPanelDelegate?

    init(identifier: String, maker: String) {
        panelIdentifier = identifier
        self.maker = maker
        super.init()
    }

    func attach(to session: PTYSession) {
    }

    func detach() {
    }
}

final class iTermRightGutterPanelRegistryTests: XCTestCase {
    private func register(_ registry: iTermRightGutterPanelRegistry,
                          _ identifier: String,
                          width: CGFloat,
                          maker: String = "") {
        registry.registerPanelType(identifier,
                                   factory: { FakeRightGutterPanel(identifier: identifier, maker: maker) },
                                   widthProvider: { _, _ in width })
    }

    func testSharedInstanceIsOneObject() {
        let first = iTermRightGutterPanelRegistry.sharedInstance()
        let second = iTermRightGutterPanelRegistry.sharedInstance()
        XCTAssertTrue(first === second)
    }

    func testEnabledIdentifiersKeepRegistrationOrder() {
        let registry = iTermRightGutterPanelRegistry()
        register(registry, "c", width: 1)
        register(registry, "a", width: 2)
        register(registry, "b", width: 3)
        XCTAssertEqual(registry.enabledPanelIdentifiers(forProfile: [:], session: nil),
                       ["c", "a", "b"])
    }

    // A panel whose width provider answers zero or less is not enabled.
    func testEnabledIdentifiersLeaveOutPanelsWithoutPositiveWidth() {
        let registry = iTermRightGutterPanelRegistry()
        register(registry, "zero", width: 0)
        register(registry, "negative", width: -3)
        register(registry, "positive", width: 5)
        XCTAssertEqual(registry.enabledPanelIdentifiers(forProfile: [:], session: nil),
                       ["positive"])
    }

    // Registering an identifier again replaces the earlier registration in
    // its place, so the panel keeps its position in the gutter.
    func testRegisteringAnIdentifierAgainReplacesItInPlace() {
        let registry = iTermRightGutterPanelRegistry()
        register(registry, "a", width: 1, maker: "first")
        register(registry, "b", width: 2)
        register(registry, "a", width: 10, maker: "second")
        XCTAssertEqual(registry.enabledPanelIdentifiers(forProfile: [:], session: nil),
                       ["a", "b"])
        XCTAssertEqual(registry.totalWidth(forProfile: [:], session: nil), 12)
        let panel = registry.createPanel(withIdentifier: "a") as? FakeRightGutterPanel
        XCTAssertEqual(panel?.maker, "second")
    }

    // Only positive widths count toward the total.
    func testTotalWidthSumsOnlyPositiveWidths() {
        let registry = iTermRightGutterPanelRegistry()
        register(registry, "a", width: 2.5)
        register(registry, "b", width: 0)
        register(registry, "c", width: -4)
        register(registry, "d", width: 3)
        XCTAssertEqual(registry.totalWidth(forProfile: nil, session: nil), 5.5)
    }

    // Each width provider is asked with the profile it was given, and the
    // session, which may be nil.
    func testWidthProvidersReceiveTheProfile() {
        let registry = iTermRightGutterPanelRegistry()
        var totalProfiles: [NSDictionary?] = []
        var enabledProfiles: [NSDictionary?] = []
        var sessionWasNil: [Bool] = []
        var recordInto = 0
        registry.registerPanelType("a",
                                   factory: { FakeRightGutterPanel(identifier: "a", maker: "") },
                                   widthProvider: { profile, session in
            if recordInto == 0 {
                totalProfiles.append(profile)
            } else {
                enabledProfiles.append(profile)
            }
            sessionWasNil.append(session == nil)
            return 1
        })
        XCTAssertEqual(registry.totalWidth(forProfile: ["Name": "first"], session: nil), 1)
        recordInto = 1
        XCTAssertEqual(registry.enabledPanelIdentifiers(forProfile: ["Name": "second"], session: nil),
                       ["a"])
        XCTAssertEqual(totalProfiles.count, 1)
        XCTAssertEqual(totalProfiles.first??["Name"] as? String, "first")
        XCTAssertEqual(enabledProfiles.count, 1)
        XCTAssertEqual(enabledProfiles.first??["Name"] as? String, "second")
        XCTAssertEqual(sessionWasNil, [true, true])
    }

    // Objective-C callers pass a session's profile, a dictionary of hundreds
    // of keys, every time a layout budget is computed. The width providers
    // must get that same object, not a Swift copy of it: copying every key on
    // each call made resizing a window with many tmux tabs freeze (issue
    // 13321).
    func testWidthProvidersGetTheCallersDictionaryWithoutACopy() {
        let registry = iTermRightGutterPanelRegistry()
        var received: [NSDictionary?] = []
        registry.registerPanelType("a",
                                   factory: { FakeRightGutterPanel(identifier: "a", maker: "") },
                                   widthProvider: { profile, _ in
            received.append(profile)
            return 1
        })
        let profile = NSMutableDictionary(dictionary: ["Name": "mutable"])
        _ = registry.totalWidth(forProfile: profile, session: nil)
        _ = registry.enabledPanelIdentifiers(forProfile: profile, session: nil)
        XCTAssertEqual(received.count, 2)
        XCTAssertTrue(received[0] === profile)
        XCTAssertTrue(received[1] === profile)
    }

    // A panel is made only when asked for, by its own factory, and a new one
    // each time.
    func testCreatePanelCallsTheFactoryOfThatIdentifier() {
        let registry = iTermRightGutterPanelRegistry()
        var factoryCalls: [String] = []
        for identifier in ["a", "b"] {
            registry.registerPanelType(identifier,
                                       factory: {
                factoryCalls.append(identifier)
                return FakeRightGutterPanel(identifier: identifier, maker: identifier)
            },
                                       widthProvider: { _, _ in 1 })
        }
        _ = registry.enabledPanelIdentifiers(forProfile: [:], session: nil)
        _ = registry.totalWidth(forProfile: nil, session: nil)
        XCTAssertEqual(factoryCalls, [])

        let first = registry.createPanel(withIdentifier: "b") as? FakeRightGutterPanel
        let second = registry.createPanel(withIdentifier: "b") as? FakeRightGutterPanel
        XCTAssertEqual(first?.maker, "b")
        XCTAssertEqual(second?.maker, "b")
        XCTAssertFalse(first === second)
        XCTAssertEqual(factoryCalls, ["b", "b"])
    }

    func testCreatePanelWithUnknownIdentifierIsNil() {
        let registry = iTermRightGutterPanelRegistry()
        register(registry, "a", width: 1)
        XCTAssertNil(registry.createPanel(withIdentifier: "b"))
        XCTAssertNil(registry.createPanel(withIdentifier: "A"))
    }
}
