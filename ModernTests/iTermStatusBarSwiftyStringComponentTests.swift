//
//  iTermStatusBarSwiftyStringComponentTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarSwiftyStringComponent, the
//  “Interpolated String” status bar component, which shows the evaluation of
//  a string with inline expressions. Its class name is saved in profiles (a
//  status bar layout names each component's class), so the tests also find
//  it through each place that looks a component class up by its name. They
//  pin the texts of the setup UI, the knobs and their defaults, the value
//  and its variants as variables change, the unevaluated expression shown
//  in the setup UI, the text field and its click recognizer, and the error
//  shown on a click after an evaluation fails.
//

import XCTest
@testable import iTerm2SharedARC

// A component delegate that answers whether the component is in the setup
// UI with a value the test chooses and counts the notifications it gets.
private final class SwiftyStringTestDelegate: NSObject, iTermStatusBarComponentDelegate {
    var isInSetupUI = false
    var preferredSizeChanges = 0
    var knobChanges = 0

    func statusBarComponentTerminalBackgroundColorIsDark(_ component: iTermStatusBarComponent) -> Bool {
        return false
    }

    func statusBarComponentEffectiveBackgroundColor(_ component: iTermStatusBarComponent) -> NSColor? {
        return nil
    }

    func statusBarComponentDefaultTextColor() -> NSColor? {
        return nil
    }

    func statusBarComponentKnobsDidChange(_ component: iTermStatusBarComponent, updatedKeys: Set<String>) {
        knobChanges += 1
    }

    func statusBarComponentIs(inSetupUI component: iTermStatusBarComponent) -> Bool {
        return isInSetupUI
    }

    func statusBarComponentPreferredSizeDidChange(_ component: iTermStatusBarComponent) {
        preferredSizeChanges += 1
    }

    func statusBarComponentIsVisible(_ component: iTermStatusBarComponent) -> Bool {
        return true
    }

    func statusBarComponentTerminalFont(_ component: iTermStatusBarComponent) -> NSFont {
        return NSFont.systemFont(ofSize: 12)
    }

    func statusBarComponent(_ component: iTermStatusBarComponent, write string: String) {
        XCTFail("unexpected")
    }

    func statusBarComponentOpenStatusBarPreferences(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponentPerform(_ action: iTermAction) {
        XCTFail("unexpected")
    }

    func statusBarComponentEditActions(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponentEditSnippets(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponentResignFirstResponder(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponent(_ component: iTermStatusBarComponent,
                            reportScriptingError error: Error,
                            forInvocation invocation: String,
                            origin: String) {
        XCTFail("unexpected")
    }

    func statusBarComponentComposerRevealComposer(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponentActivityInfo(_ component: iTermStatusBarComponent) -> iTermActivityInfo {
        return iTermActivityInfo()
    }

    func statusBarComponentTriggersDataSource(_ component: iTermStatusBarComponent) -> TriggersDataSource {
        it_fatalError("The interpolated string component never asks for triggers")
    }

    func statusBarRemoveTemporaryComponent(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarSetFilter(_ query: String?) {
        XCTFail("unexpected")
    }

    func statusBarComponentProcessInfoProvider() -> ProcessInfoProvider? {
        return nil
    }

    func statusBarComponent(_ component: iTermStatusBarComponent, performNaturalLanguageQuery query: String) {
        XCTFail("unexpected")
    }

    func statusBarComponentFindDriver(_ component: iTermStatusBarComponent) -> iTermFindDriver? {
        return nil
    }
}

final class iTermStatusBarSwiftyStringComponentTests: XCTestCase, iTermObject, iTermWarningHandler {
    private let unitClassName = "iTermStatusBarSwiftyStringComponent"
    private let expressionKey = "expression"
    // An interpolated string that may not call functions but does. Its
    // evaluation fails at once with this error.
    private let failingExpression = #"\!\(f())"#
    private let failingReason = "Function calls are not allowed here"

    private var variables: iTermVariables!
    private var scope: iTermVariableScope!
    // The warnings shown, each as its heading, its text, its buttons and its
    // identifier.
    private var warnings: [(heading: String, text: String, buttons: [String], identifier: String?)] = []

    override func setUp() {
        super.setUp()
        variables = iTermVariables(context: [], owner: self)
        scope = iTermVariableScope()
        scope.add(variables, toScopeNamed: nil)
        warnings = []
        iTermWarning.setWarningHandler(self)
    }

    override func tearDown() {
        // nil goes back to real alerts.
        iTermWarning.setWarningHandler(nil)
        scope = nil
        variables = nil
        super.tearDown()
    }

    // The tests own the variables of the scope they make; they offer no
    // methods and no scope of their own.
    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        warnings.append((heading: alert.messageText,
                         text: alert.informativeText,
                         buttons: alert.buttons.map(\.title),
                         identifier: identifier))
        return .alertFirstButtonReturn
    }

    // MARK: - Helpers

    private func component(expression: String?) -> iTermStatusBarSwiftyStringComponent {
        var configuration: [iTermStatusBarComponentConfigurationKey: Any] = [:]
        if let expression {
            configuration[.knobValues] = [expressionKey: expression]
        }
        return iTermStatusBarSwiftyStringComponent(configuration: configuration, scope: scope)
    }

    // Runs the main run loop until `condition` holds and returns whether it
    // held within `timeout` seconds. Reevaluation after a variable changes is
    // scheduled on the main queue, so the run loop must turn for it to
    // happen. The timeout only bounds a failure.
    private func spinMainRunLoop(timeout: TimeInterval = 30, until condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition() {
            if Date() >= deadline {
                return false
            }
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        return true
    }

    // Sends the click recognizer's action by its selector, as the gesture
    // recognizer does.
    private func click(_ component: iTermStatusBarSwiftyStringComponent) {
        component.perform(NSSelectorFromString("onClick:"), with: nil)
    }

    private func savedComponents(_ layout: iTermStatusBarLayout) throws -> [[String: Any]] {
        return try XCTUnwrap(layout.dictionaryValue()["components"] as? [[String: Any]])
    }

    // MARK: - The class name

    func testTheClassIsFoundByItsSavedName() throws {
        let found: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(found == iTermStatusBarSwiftyStringComponent.self)
        XCTAssertEqual(NSStringFromClass(iTermStatusBarSwiftyStringComponent.self), unitClassName)
        XCTAssertTrue(class_getSuperclass(found) == iTermStatusBarTextComponent.self)
        let checked: AnyClass = try XCTUnwrap(StatusBarComponentClass.named(unitClassName))
        XCTAssertTrue(checked == iTermStatusBarSwiftyStringComponent.self)
    }

    func testTheIdentifierNamesTheClass() {
        XCTAssertEqual(component(expression: "").statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarSwiftyStringComponent")
        XCTAssertEqual(iTermStatusBarSwiftyStringComponent.statusBarComponentIdentifier(),
                       "com.iterm2.iTermStatusBarSwiftyStringComponent")
    }

    // The base class's description names the class.
    func testTheDescriptionNamesTheClass() {
        let description = component(expression: "").description
        XCTAssertTrue(description.hasPrefix("<iTermStatusBarSwiftyStringComponent: 0x"), description)
        XCTAssertTrue(description.hasSuffix(" priority=5>"), description)
    }

    // Dragging a component in the status bar setup archives its factory,
    // which saves the class name and finds the class by that name when
    // unarchived. The factory's default knobs are the class's.
    func testTheFactoryArchiveFindsItByName() throws {
        let factory = iTermStatusBarBuiltInComponentFactory(with: iTermStatusBarSwiftyStringComponent.self)
        let data = try NSKeyedArchiver.archivedData(withRootObject: factory, requiringSecureCoding: true)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        XCTAssertTrue(objects.contains { ($0 as? String) == unitClassName })

        let decoded = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(ofClass: iTermStatusBarBuiltInComponentFactory.self,
                                                                       from: data))
        XCTAssertEqual(decoded.componentDescription(), unitClassName)
        XCTAssertEqual(decoded.defaultKnobs()[expressionKey] as? String, "")
        let made = decoded.newComponent(withKnobs: [expressionKey: "abc"], layoutAlgorithm: .stable, scope: scope)
        let swifty = try XCTUnwrap(made as? iTermStatusBarSwiftyStringComponent)
        XCTAssertEqual(swifty.value, "abc")
    }

    // A profile's status bar layout names the class and gives its knobs; the
    // layout writes the same name and knobs back.
    func testALayoutLoadsItByNameAndSavesTheName() throws {
        let saved: [String: Any] = [
            "components": [["class": unitClassName,
                            "configuration": ["knobs": [expressionKey: "hello"]]]]
        ]
        let layout = iTermStatusBarLayout(dictionary: saved, scope: scope)
        XCTAssertEqual(layout.components.count, 1)
        let loaded = try XCTUnwrap(layout.components.first as? iTermStatusBarSwiftyStringComponent)
        XCTAssertEqual(loaded.value, "hello")

        let components = try savedComponents(layout)
        XCTAssertEqual(components.first?["class"] as? String, unitClassName)
        let configuration = components.first?["configuration"] as? [String: Any]
        let knobs = configuration?["knobs"] as? [String: Any]
        XCTAssertEqual(knobs?[expressionKey] as? String, "hello")
    }

    // The component is archived under its class name, and unarchiving it
    // gives one of the same class that evaluates the same expression.
    func testAKeyedArchiveRoundTrip() throws {
        let data = try NSKeyedArchiver.archivedData(withRootObject: component(expression: "a | b"),
                                                    requiringSecureCoding: false)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        let classNames = objects.compactMap { ($0 as? [String: Any])?["$classname"] as? String }
        XCTAssertTrue(classNames.contains(unitClassName), "\(classNames)")

        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
        let restored = try XCTUnwrap(decoded as? iTermStatusBarSwiftyStringComponent)
        XCTAssertEqual(restored.value, "a | b")
    }

    // The initializer, which the metatype reaches as the layout does, keeps
    // the scope and the configuration it is given and evaluates the
    // expression in that scope.
    func testTheInitializerThroughTheMetatype() throws {
        scope.setValue("1", forVariableNamed: "x")
        let componentClass = try XCTUnwrap(NSClassFromString(unitClassName) as? iTermStatusBarBaseComponent.Type)
        let made = componentClass.init(configuration: [.knobValues: [expressionKey: #"a\(x)b"#]], scope: scope)
        XCTAssertTrue(made.scope === scope)
        let knobs = try XCTUnwrap(made.configuration[.knobValues] as? [String: Any])
        XCTAssertEqual(knobs[expressionKey] as? String, #"a\(x)b"#)
        XCTAssertEqual(try XCTUnwrap(made as? iTermStatusBarSwiftyStringComponent).value, "a1b")
    }

    // MARK: - What the setup UI shows

    func testTheShortDescription() {
        XCTAssertEqual(component(expression: "").statusBarComponentShortDescription(), "Interpolated String")
    }

    func testTheDetailedDescription() {
        XCTAssertEqual(component(expression: "").statusBarComponentDetailedDescription(),
                       "Shows the evaluation of a string with inline expressions which may include session "
                       + "variables or the output of registered scripting functions")
    }

    // The expression knob comes first, then the text component's knobs:
    // text color, background color, font, compression resistance (the
    // component can stretch), priority, and the minimum and maximum widths.
    func testTheKnobs() throws {
        let knobs = component(expression: "").statusBarComponentKnobs()
        XCTAssertEqual(knobs.map(\.key), [expressionKey,
                                          "shared text color",
                                          "shared background color",
                                          "shared font",
                                          "base: compression resistance",
                                          "base: priority",
                                          iTermStatusBarMinimumWidthKey,
                                          iTermStatusBarMaximumWidthKey])
        let first = try XCTUnwrap(knobs.first)
        XCTAssertEqual(first.labelText, "String Value:")
        XCTAssertEqual(first.type, .text)
        XCTAssertEqual(first.placeholder, #"String with \(expressions)"#)
        XCTAssertEqual(first.value as? String, "")
    }

    // The base class's defaults with an empty expression added.
    func testTheDefaultKnobs() {
        let defaults = iTermStatusBarSwiftyStringComponent.statusBarComponentDefaultKnobs()
        XCTAssertEqual(defaults as NSDictionary,
                       ["base: compression resistance": 1,
                        "base: priority": 5,
                        expressionKey: ""] as NSDictionary)
    }

    // The exemplar is the expression, unevaluated, or a sample expression
    // when it is empty.
    func testTheExemplar() {
        scope.setValue("1", forVariableNamed: "x")
        let exemplar = component(expression: #"a\(x)b"#).statusBarComponentExemplar(withBackgroundColor: .black,
                                                                                     textColor: .white)
        XCTAssertEqual(exemplar as? String, #"a\(x)b"#)
        for expression in ["", nil] {
            let empty = component(expression: expression).statusBarComponentExemplar(withBackgroundColor: .black,
                                                                                     textColor: .white)
            XCTAssertEqual(empty as? String, #"\(expression)"#)
        }
    }

    func testItCanStretch() {
        XCTAssertTrue(component(expression: "").statusBarComponentCanStretch())
    }

    // MARK: - The value

    // A string with no \( ) in it evaluates to itself.
    func testAPlainStringIsItsOwnValue() {
        let made = component(expression: "abc")
        XCTAssertEqual(made.value, "abc")
        XCTAssertFalse(made.statusBarComponentIsEmpty())
    }

    // A missing expression is an empty one.
    func testAnEmptyOrMissingExpressionIsEmpty() {
        for expression in ["", nil] {
            let made = component(expression: expression)
            XCTAssertEqual(made.value, "")
            XCTAssertTrue(made.statusBarComponentIsEmpty())
            XCTAssertEqual(made.stringVariants, [""])
        }
    }

    // The only variant is the value.
    func testTheStringVariantsAreTheValue() {
        XCTAssertEqual(component(expression: "a | b").stringVariants, ["a | b"])
    }

    // The value is evaluated when the component is made and again after a
    // variable it reads changes.
    func testTheValueFollowsAVariable() {
        scope.setValue("1", forVariableNamed: "x")
        let made = component(expression: #"a\(x)b"#)
        XCTAssertEqual(made.value, "a1b")
        scope.setValue("2", forVariableNamed: "x")
        XCTAssertTrue(spinMainRunLoop { made.value == "a2b" }, made.value)
    }

    // An undefined variable is shown as such rather than as nothing.
    func testAnUndefinedVariableIsAnnotated() {
        let made = component(expression: #"[\(bogus)]"#)
        XCTAssertEqual(made.value, "[[undef: bogus]]")
    }

    // The text field, once made, shows each new value, and the delegate hears
    // that the preferred size changed. The text field shows the longest
    // variant that fits its width and then shrinks to fit its text, so it is
    // given room first and the new value is shorter than the old one.
    func testTheTextFieldFollowsTheValue() {
        scope.setValue("11", forVariableNamed: "x")
        let delegate = SwiftyStringTestDelegate()
        let made = component(expression: #"a\(x)b"#)
        made.delegate = delegate
        made.statusBarComponentSizeView(made.textField, toFitWidth: 500)
        XCTAssertEqual(made.textField.stringValue, "a11b")
        let changesBefore = delegate.preferredSizeChanges
        scope.setValue("2", forVariableNamed: "x")
        XCTAssertTrue(spinMainRunLoop { made.textField.stringValue == "a2b" }, made.textField.stringValue)
        XCTAssertGreaterThan(delegate.preferredSizeChanges, changesBefore)
    }

    // MARK: - Changing the knobs

    // Outside the setup UI new knobs are evaluated, and the knob values
    // returned are the new ones.
    func testSettingKnobsEvaluatesTheNewExpression() throws {
        scope.setValue("1", forVariableNamed: "x")
        let delegate = SwiftyStringTestDelegate()
        let made = component(expression: "old")
        made.delegate = delegate
        made.statusBarComponentSetKnobValues([expressionKey: #"new\(x)"#])
        XCTAssertEqual(made.value, "new1")
        let knobs = made.statusBarComponentKnobValues()
        XCTAssertEqual(knobs[expressionKey] as? String, #"new\(x)"#)
        XCTAssertEqual(delegate.knobChanges, 1)
    }

    // In the setup UI the expression is shown as written, unevaluated, and
    // is also the exemplar.
    func testInTheSetupUIKnobsShowTheExpressionUnevaluated() {
        scope.setValue("1", forVariableNamed: "x")
        let delegate = SwiftyStringTestDelegate()
        delegate.isInSetupUI = true
        let made = component(expression: "old")
        made.delegate = delegate
        made.statusBarComponentSetKnobValues([expressionKey: #"new\(x)"#])
        XCTAssertEqual(made.value, #"new\(x)"#)
        let exemplar = made.statusBarComponentExemplar(withBackgroundColor: .black, textColor: .white)
        XCTAssertEqual(exemplar as? String, #"new\(x)"#)
    }

    // The knob values are those of the configuration.
    func testTheKnobValuesAreTheConfigurations() {
        let made = component(expression: "abc")
        XCTAssertEqual(made.statusBarComponentKnobValues() as NSDictionary, [expressionKey: "abc"] as NSDictionary)
    }

    // MARK: - Errors

    // The text field shows the error, if any, on a single click of the
    // primary button.
    func testTheTextFieldHasAClickRecognizer() throws {
        let made = component(expression: "x")
        let textField = made.newTextField()
        XCTAssertEqual(textField.gestureRecognizers.count, 1)
        let recognizer = try XCTUnwrap(textField.gestureRecognizers.first as? NSClickGestureRecognizer)
        XCTAssertEqual(recognizer.buttonMask, 1)
        XCTAssertEqual(recognizer.numberOfClicksRequired, 1)
        XCTAssertTrue(recognizer.target === made)
        XCTAssertEqual(recognizer.action, NSSelectorFromString("onClick:"))
        XCTAssertFalse(textField.isEditable)
        XCTAssertEqual(textField.lineBreakMode, .byTruncatingTail)
    }

    // A failed evaluation shows a ladybug, and a click then shows why.
    func testAClickShowsTheEvaluationError() throws {
        let made = component(expression: failingExpression)
        XCTAssertEqual(made.value, "🐞")
        XCTAssertFalse(made.statusBarComponentIsEmpty())
        click(made)
        XCTAssertEqual(warnings.count, 1)
        let warning = try XCTUnwrap(warnings.first)
        XCTAssertEqual(warning.heading, "Error")
        XCTAssertTrue(warning.text.hasPrefix("Error while evaluating “\(failingExpression)”:\n"), warning.text)
        XCTAssertTrue(warning.text.contains(failingReason), warning.text)
        XCTAssertEqual(warning.buttons, ["OK"])
        XCTAssertEqual(warning.identifier, "NoSyncInterpolatedStatusBarComponentError")
    }

    // A click with no error shows nothing, and an evaluation that succeeds
    // after one that failed clears the error.
    func testASuccessfulEvaluationClearsTheError() {
        let made = component(expression: "fine")
        click(made)
        XCTAssertEqual(warnings.count, 0)

        made.statusBarComponentSetKnobValues([expressionKey: failingExpression])
        click(made)
        XCTAssertEqual(warnings.count, 1)

        made.statusBarComponentSetKnobValues([expressionKey: "fine again"])
        XCTAssertEqual(made.value, "fine again")
        click(made)
        XCTAssertEqual(warnings.count, 1)
    }

    // Only the ladybug that stands for the error keeps it: an expression
    // whose value is a ladybug of its own clears the error like any other
    // value.
    func testAnExpressionThatEvaluatesToALadybugClearsTheError() {
        let made = component(expression: failingExpression)
        click(made)
        XCTAssertEqual(warnings.count, 1)

        made.statusBarComponentSetKnobValues([expressionKey: "🐞"])
        XCTAssertEqual(made.value, "🐞")
        click(made)
        XCTAssertEqual(warnings.count, 1)
    }
}
