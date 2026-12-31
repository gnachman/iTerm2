//
//  iTermStatusBarLayoutTmuxTests.swift
//  ModernTests
//
//  Characterization tests for the status bar layout that tmux integration
//  uses when the tmux status bar replaces the profile's own. The layout holds
//  three components: iTermStatusBarTmuxLeftComponent showing tmux's
//  status-left, a spring, and iTermStatusBarTmuxRightComponent showing tmux's
//  status-right. The two component classes are saved by name in the layout a
//  session keeps, so the tests also find them through each place that looks
//  a component class up by its name. They pin the shorter variants each
//  component offers when space runs out (the left one drops parts from the
//  end, the right one from the start, a part being text between " | "), the
//  right one's alignment, what the layout takes from the profile, and when
//  a profile's own layout is replaced by this one.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermStatusBarLayoutTmuxTests: XCTestCase, iTermObject {
    private let leftClassName = "iTermStatusBarTmuxLeftComponent"
    private let rightClassName = "iTermStatusBarTmuxRightComponent"
    private let expressionKey = "expression"
    private var controllers: [TmuxController] = []

    override func tearDownWithError() throws {
        let registry = try XCTUnwrap(TmuxControllerRegistry.sharedInstance())
        for controller in controllers {
            registry.setController(nil, forClient: controller.clientName)
        }
        controllers = []
        try super.tearDownWithError()
    }

    // The tests own the variables of the scopes they make; they offer no
    // methods and no scope of their own.
    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    // MARK: - Helpers

    private func componentClass(_ name: String) throws -> iTermStatusBarTextComponent.Type {
        let found: AnyClass = try XCTUnwrap(NSClassFromString(name))
        return try XCTUnwrap(found as? iTermStatusBarTextComponent.Type)
    }

    // Makes a component whose interpolated string is the given expression.
    // A string with no \( ) in it evaluates to itself.
    private func component(_ name: String,
                           expression: String,
                           scope: iTermVariableScope? = nil) throws -> iTermStatusBarTextComponent {
        let found: AnyClass = try XCTUnwrap(NSClassFromString(name))
        let theClass = try XCTUnwrap(found as? iTermStatusBarComponent.Type)
        let made = theClass.init(configuration: [.knobValues: [expressionKey: expression]],
                                 scope: scope ?? iTermVariableScope())
        return try XCTUnwrap(made as? iTermStatusBarTextComponent)
    }

    private func variants(_ name: String, value: String) throws -> [String]? {
        return try component(name, expression: value).stringVariants
    }

    // A scope in which tmux's status-left and status-right have the given values.
    private func tmuxScope(left: String, right: String) -> iTermVariableScope {
        let scope = iTermVariableScope()
        scope.add(iTermVariables(context: [], owner: self), toScopeNamed: nil)
        scope.setValue(left as NSString, forVariableNamed: iTermVariableKeySessionTmuxStatusLeft)
        scope.setValue(right as NSString, forVariableNamed: iTermVariableKeySessionTmuxStatusRight)
        return scope
    }

    private func controller(profile: [AnyHashable: Any]) throws -> TmuxController {
        let controller = try XCTUnwrap(TmuxController(gateway: nil,
                                                      clientName: "status-bar-layout-tmux-test",
                                                      profile: profile,
                                                      profileModel: nil))
        controllers.append(controller)
        return controller
    }

    private func tmuxLayout(profile: [AnyHashable: Any] = [:],
                            scope: iTermVariableScope? = nil) throws -> iTermStatusBarLayout {
        return iTermStatusBarLayout.tmuxLayout(with: try controller(profile: profile),
                                               scope: scope,
                                               window: 1)
    }

    private func savedComponents(_ layout: iTermStatusBarLayout) throws -> [[String: Any]] {
        return try XCTUnwrap(layout.dictionaryValue()["components"] as? [[String: Any]])
    }

    private func savedExpression(_ saved: [String: Any]) -> String? {
        let configuration = saved["configuration"] as? [String: Any]
        let knobs = configuration?["knobs"] as? [String: Any]
        return knobs?[expressionKey] as? String
    }

    // MARK: - The class names

    func testTheClassesAreFoundByTheirSavedNames() throws {
        for name in [leftClassName, rightClassName] {
            let found: AnyClass = try XCTUnwrap(NSClassFromString(name), name)
            XCTAssertEqual(NSStringFromClass(found), name)
            let superclass: AnyClass = try XCTUnwrap(class_getSuperclass(found))
            XCTAssertEqual(NSStringFromClass(superclass), "iTermStatusBarSwiftyStringComponent")
            let checked: AnyClass = try XCTUnwrap(StatusBarComponentClass.named(name), name)
            XCTAssertTrue(checked == found, name)
        }
    }

    func testTheIdentifiersNameTheClasses() throws {
        XCTAssertEqual(try component(leftClassName, expression: "").statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarTmuxLeftComponent")
        XCTAssertEqual(try component(rightClassName, expression: "").statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarTmuxRightComponent")
    }

    // The base class's description names the class.
    func testTheDescriptionsNameTheClasses() throws {
        for name in [leftClassName, rightClassName] {
            let description = try component(name, expression: "").description
            XCTAssertTrue(description.hasPrefix("<\(name): 0x"), description)
        }
    }

    // Dragging a component in the status bar setup archives its factory,
    // which saves the class name and finds the class by that name when
    // unarchived.
    func testTheFactoryArchiveFindsThemByName() throws {
        for name in [leftClassName, rightClassName] {
            let factory = iTermStatusBarBuiltInComponentFactory(with: try componentClass(name))
            let data = try NSKeyedArchiver.archivedData(withRootObject: factory, requiringSecureCoding: true)
            let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            let objects = try XCTUnwrap(plist["$objects"] as? [Any])
            XCTAssertTrue(objects.contains { ($0 as? String) == name }, name)

            let decoded = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(ofClass: iTermStatusBarBuiltInComponentFactory.self,
                                                                           from: data))
            XCTAssertEqual(decoded.componentDescription(), name)
            let made = decoded.newComponent(withKnobs: [expressionKey: "x"], layoutAlgorithm: .stable, scope: nil)
            XCTAssertEqual(NSStringFromClass(type(of: made)), name)
        }
    }

    // A profile's status bar layout names each component's class; the layout
    // writes the same name back.
    func testALayoutLoadsThemByNameAndSavesTheNames() throws {
        let saved: [String: Any] = [
            "components": [["class": leftClassName, "configuration": ["knobs": [expressionKey: "l"]]],
                           ["class": rightClassName, "configuration": ["knobs": [expressionKey: "r"]]]]
        ]
        let layout = iTermStatusBarLayout(dictionary: saved, scope: nil)
        XCTAssertEqual(layout.components.map { NSStringFromClass(type(of: $0)) }, [leftClassName, rightClassName])
        let written = try savedComponents(layout)
        XCTAssertEqual(written.map { $0["class"] as? String }, [leftClassName, rightClassName])
    }

    // A component is archived under its class name, and unarchiving it gives
    // one of the same class with the same configuration.
    func testAKeyedArchiveRoundTrip() throws {
        for name in [leftClassName, rightClassName] {
            let data = try NSKeyedArchiver.archivedData(withRootObject: component(name, expression: "a | b"),
                                                        requiringSecureCoding: false)
            let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            let objects = try XCTUnwrap(plist["$objects"] as? [Any])
            let classNames = objects.compactMap { ($0 as? [String: Any])?["$classname"] as? String }
            XCTAssertTrue(classNames.contains(name), "\(classNames)")

            let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
            unarchiver.requiresSecureCoding = false
            let decoded = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? iTermStatusBarTextComponent)
            XCTAssertEqual(NSStringFromClass(type(of: decoded)), name)
            let knobs = decoded.configuration[.knobValues] as? [String: Any]
            XCTAssertEqual(knobs?[expressionKey] as? String, "a | b")
        }
    }

    // MARK: - The left component

    // The left component shortens tmux's status-left by dropping parts from
    // the end, one at a time, down to the first part alone.
    func testLeftVariantsDropTrailingPartsOneAtATime() throws {
        XCTAssertEqual(try variants(leftClassName, value: "a | b | c"), ["a | b | c", "a | b", "a"])
        XCTAssertEqual(try variants(leftClassName, value: "one | two"), ["one | two", "one"])
    }

    // Only a bar with a space on each side separates parts, and empty parts
    // count like any other.
    func testLeftVariantsSplitOnlyOnASpacedBar() throws {
        XCTAssertEqual(try variants(leftClassName, value: "abc"), ["abc"])
        XCTAssertEqual(try variants(leftClassName, value: "a|b | c"), ["a|b | c", "a|b"])
        XCTAssertEqual(try variants(leftClassName, value: " | x"), [" | x", ""])
    }

    func testLeftVariantsOfAnEmptyValue() throws {
        XCTAssertEqual(try variants(leftClassName, value: ""), [""])
    }

    // MARK: - The right component

    // The right component shortens tmux's status-right by dropping parts from
    // the start, one at a time, down to the last part alone.
    func testRightVariantsDropLeadingPartsOneAtATime() throws {
        XCTAssertEqual(try variants(rightClassName, value: "a | b | c"), ["a | b | c", "b | c", "c"])
        XCTAssertEqual(try variants(rightClassName, value: "one | two"), ["one | two", "two"])
    }

    func testRightVariantsSplitOnlyOnASpacedBar() throws {
        XCTAssertEqual(try variants(rightClassName, value: "abc"), ["abc"])
        XCTAssertEqual(try variants(rightClassName, value: "a | b|c"), ["a | b|c", "b|c"])
        XCTAssertEqual(try variants(rightClassName, value: "x | "), ["x | ", ""])
    }

    func testRightVariantsOfAnEmptyValue() throws {
        XCTAssertEqual(try variants(rightClassName, value: ""), [""])
    }

    // The right component's text is right-aligned, and otherwise its text
    // field is the one its superclass makes, which opens an error on a click.
    func testRightTextFieldIsRightAligned() throws {
        let right = try component(rightClassName, expression: "x")
        let made = right.newTextField()
        XCTAssertEqual(made.alignment, .right)
        XCTAssertEqual(made.gestureRecognizers.count, 1)
        XCTAssertFalse(made.isEditable)
        XCTAssertEqual(made.lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(right.textField.alignment, .right)

        let left = try component(leftClassName, expression: "x")
        XCTAssertNotEqual(left.newTextField().alignment, .right)
    }

    // MARK: - The tmux layout

    // The layout holds the left component, a spring and the right component,
    // in that order, each made with the scope given.
    func testTmuxLayoutHoldsLeftSpringAndRightWithTheScope() throws {
        let scope = tmuxScope(left: "L", right: "R")
        let layout = try tmuxLayout(scope: scope)
        XCTAssertEqual(layout.components.map { NSStringFromClass(type(of: $0)) },
                       [leftClassName, "iTermStatusBarSpringComponent", rightClassName])
        for component in layout.components {
            let base = try XCTUnwrap(component as? iTermStatusBarBaseComponent)
            XCTAssertTrue(base.scope === scope, "\(component)")
        }
    }

    // The components show tmux's status-left and status-right through an
    // interpolated string naming each variable, which is also what the
    // saved layout holds; the spring is saved with no configuration.
    func testTmuxLayoutComponentsShowTheTmuxStatus() throws {
        let layout = try tmuxLayout(scope: tmuxScope(left: "s | w", right: "h | t"))
        let texts = layout.components.compactMap { $0 as? iTermStatusBarTextComponent }
        XCTAssertEqual(texts.count, 2)
        XCTAssertEqual(texts.first?.stringVariants, ["s | w", "s"])
        XCTAssertEqual(texts.last?.stringVariants, ["h | t", "t"])

        let saved = try savedComponents(layout)
        XCTAssertEqual(saved.count, 3)
        XCTAssertEqual(saved.map { savedExpression($0) }, [#"\(tmuxStatusLeft)"#, nil, #"\(tmuxStatusRight)"#])
        let leftKnobs = try XCTUnwrap((saved.first?["configuration"] as? [String: Any])?["knobs"] as? [String: Any])
        XCTAssertEqual(leftKnobs.count, 1)
        let springConfiguration = try XCTUnwrap(saved[1]["configuration"] as? [String: Any])
        XCTAssertTrue(springConfiguration.isEmpty, "\(springConfiguration)")
    }

    // The layout keeps the advanced configuration of the status bar layout in
    // the controller's profile and drops the profile's own components.
    func testTmuxLayoutKeepsTheProfilesAdvancedConfiguration() throws {
        let advanced = iTermStatusBarAdvancedConfiguration()
        advanced.layoutAlgorithm = .tightlyPacked
        advanced.removeEmptyComponents = true
        advanced.separatorColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let profileLayout: [String: Any] = [
            "components": [["class": "iTermStatusBarClockComponent", "configuration": ["knobs": [:]]]],
            "advanced configuration": advanced.dictionaryValue()
        ]
        let layout = try tmuxLayout(profile: [KEY_STATUS_BAR_LAYOUT: profileLayout])
        XCTAssertEqual(layout.advancedConfiguration.layoutAlgorithm, .tightlyPacked)
        XCTAssertTrue(layout.advancedConfiguration.removeEmptyComponents)
        let separator = try XCTUnwrap(layout.advancedConfiguration.separatorColor?.usingColorSpace(.sRGB))
        XCTAssertEqual(separator.redComponent, 1, accuracy: 0.001)
        XCTAssertEqual(separator.greenComponent, 0, accuracy: 0.001)
        XCTAssertEqual(layout.components.map { NSStringFromClass(type(of: $0)) },
                       [leftClassName, "iTermStatusBarSpringComponent", rightClassName])
    }

    // A profile with no status bar layout gives the default advanced
    // configuration.
    func testTmuxLayoutForAProfileWithoutALayout() throws {
        let layout = try tmuxLayout(profile: [:])
        XCTAssertEqual(layout.advancedConfiguration.layoutAlgorithm, .stable)
        XCTAssertFalse(layout.advancedConfiguration.removeEmptyComponents)
        XCTAssertNil(layout.advancedConfiguration.separatorColor)
        XCTAssertEqual(layout.components.map { NSStringFromClass(type(of: $0)) },
                       [leftClassName, "iTermStatusBarSpringComponent", rightClassName])
    }

    // MARK: - When to replace a profile's layout

    func testShouldOverrideALayoutWithNoComponents() {
        XCTAssertTrue(iTermStatusBarLayout.shouldOverrideLayout([:]))
        XCTAssertTrue(iTermStatusBarLayout.shouldOverrideLayout(["advanced configuration": [:] as [String: Any]]))
        XCTAssertTrue(iTermStatusBarLayout.shouldOverrideLayout(["components": [] as [Any]]))
    }

    // A session whose profile has no status bar layout asks about a missing
    // one, which has no components.
    func testShouldOverrideAMissingLayout() {
        XCTAssertTrue(iTermStatusBarLayout.shouldOverrideLayout(nil))
    }

    func testShouldNotOverrideALayoutWithComponents() {
        let one: [String: Any] = ["class": "iTermStatusBarClockComponent", "configuration": [:] as [String: Any]]
        XCTAssertFalse(iTermStatusBarLayout.shouldOverrideLayout(["components": [one]]))
        XCTAssertFalse(iTermStatusBarLayout.shouldOverrideLayout(["components": [one, one]]))
    }
}
