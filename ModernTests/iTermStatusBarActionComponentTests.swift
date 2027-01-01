//
//  iTermStatusBarActionComponentTests.swift
//  ModernTests
//
//  Characterization tests for the two action status bar components:
//  iTermStatusBarActionComponent (“Custom Action”), a button whose title is
//  an interpolated string and which performs one configured action when
//  clicked, and iTermStatusBarActionMenuComponent (“Actions Menu”), which
//  opens a menu of the user's actions. Their class names are saved in
//  profiles (a status bar layout names each component's class), so the tests
//  also find them through each place that looks a component class up by its
//  name. They pin the texts and icons of the setup UI, the knob and its key,
//  the title's evaluation and its variants, clicks, the menu, and the
//  messages sent to the delegate.
//
//  Nothing is put on screen. While a test opens the actions menu, NSMenu's
//  -popUpMenuPositioningItem:atLocation:inView: is replaced by an
//  implementation that records its arguments and returns at once, and the
//  original is put back afterwards.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// A component delegate that records the actions it is asked to perform and
// the requests to edit actions, and answers everything else with a neutral
// value.
private final class ActionComponentTestDelegate: NSObject, iTermStatusBarComponentDelegate {
    var performedActions = [iTermAction]()
    var editRequests = [AnyObject]()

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
    }

    func statusBarComponentIs(inSetupUI component: iTermStatusBarComponent) -> Bool {
        return false
    }

    func statusBarComponentPreferredSizeDidChange(_ component: iTermStatusBarComponent) {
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
        performedActions.append(action)
    }

    func statusBarComponentEditActions(_ component: iTermStatusBarComponent) {
        editRequests.append(component)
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
        it_fatalError("The action components never ask for triggers")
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

// Checks shared by the tests of both classes: the class is found by the name
// profiles save, and that name appears wherever the app writes it.
private func checkTheClassIsFoundByItsSavedName(_ expected: AnyClass,
                                                name: String,
                                                file: StaticString = #filePath,
                                                line: UInt = #line) throws {
    let found: AnyClass = try XCTUnwrap(NSClassFromString(name), file: file, line: line)
    XCTAssertTrue(found == expected, file: file, line: line)
    XCTAssertEqual(NSStringFromClass(expected), name, file: file, line: line)
    XCTAssertTrue(class_getSuperclass(found) == iTermStatusBarTextComponent.self, file: file, line: line)
    let checked: AnyClass = try XCTUnwrap(StatusBarComponentClass.named(name), file: file, line: line)
    XCTAssertTrue(checked == expected, file: file, line: line)
}

// Dragging a component in the status bar setup archives its factory, which
// saves the class name and finds the class by that name when unarchived.
private func checkTheFactoryArchiveFindsItByName(_ expected: iTermStatusBarBaseComponent.Type,
                                                 name: String,
                                                 file: StaticString = #filePath,
                                                 line: UInt = #line) throws {
    let factory = iTermStatusBarBuiltInComponentFactory(with: expected)
    let data = try NSKeyedArchiver.archivedData(withRootObject: factory, requiringSecureCoding: true)
    let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                              file: file, line: line)
    let objects = try XCTUnwrap(plist["$objects"] as? [Any], file: file, line: line)
    XCTAssertTrue(objects.contains { ($0 as? String) == name }, file: file, line: line)

    let decoded = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(ofClass: iTermStatusBarBuiltInComponentFactory.self,
                                                                   from: data),
                                file: file, line: line)
    XCTAssertEqual(decoded.componentDescription(), name, file: file, line: line)
    let made = decoded.newComponent(withKnobs: [:], layoutAlgorithm: .stable, scope: nil)
    XCTAssertTrue(type(of: made) == expected, file: file, line: line)
}

final class iTermStatusBarActionComponentTests: XCTestCase, iTermObject {
    private let unitClassName = "iTermStatusBarActionComponent"
    private let actionKey = "action"
    // An interpolated string that may not call functions but does. Its
    // evaluation fails at once with this error.
    private let failingTitle = #"\!\(f())"#
    private let failingReason = "Function calls are not allowed here"

    private var variables: iTermVariables!
    private var scope: iTermVariableScope!

    override func setUp() {
        super.setUp()
        variables = iTermVariables(context: [], owner: self)
        scope = iTermVariableScope()
        scope.add(variables, toScopeNamed: nil)
    }

    override func tearDown() {
        scope = nil
        variables = nil
        super.tearDown()
    }

    // The tests own the variables of the scope they make; they offer no
    // methods and no scope of their own.
    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    // MARK: - Helpers

    // A saved action, as the action knob stores it: an action code, a title
    // and a parameter, in the newest format.
    private func actionDictionary(title: String, parameter: String = "p") -> [String: Any] {
        return ["title": title, "action": 60, "parameter": parameter, "version": 2, "escaping": 0, "applyMode": 0]
    }

    private func component(knobs: [String: Any]?) -> iTermStatusBarActionComponent {
        var configuration: [iTermStatusBarComponentConfigurationKey: Any] = [:]
        if let knobs {
            configuration[.knobValues] = knobs
        }
        return iTermStatusBarActionComponent(configuration: configuration, scope: scope)
    }

    private func component(action: [String: Any]) -> iTermStatusBarActionComponent {
        return component(knobs: [actionKey: action])
    }

    // Runs the main run loop until `condition` holds and returns whether it
    // held within `timeout` seconds. Reevaluation of a changed title or
    // variable is scheduled on the main queue, so the run loop must turn for
    // it to happen. The timeout only bounds a failure.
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

    // Sets the component's value, as a finished evaluation of its title does,
    // by sending it -setStringValue:.
    private func setStringValue(_ value: String, of component: iTermStatusBarActionComponent) {
        component.perform(NSSelectorFromString("setStringValue:"), with: value)
    }

    private func exemplar(_ component: iTermStatusBarActionComponent) -> String? {
        return component.statusBarComponentExemplar(withBackgroundColor: .black, textColor: .white) as? String
    }

    // MARK: - The class name

    func testTheClassIsFoundByItsSavedName() throws {
        try checkTheClassIsFoundByItsSavedName(iTermStatusBarActionComponent.self, name: unitClassName)
    }

    func testTheIdentifierNamesTheClass() {
        XCTAssertEqual(component(knobs: nil).statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarActionComponent")
        XCTAssertEqual(iTermStatusBarActionComponent.statusBarComponentIdentifier(),
                       "com.iterm2.iTermStatusBarActionComponent")
    }

    // The base class's description names the class.
    func testTheDescriptionNamesTheClass() {
        let description = component(knobs: nil).description
        XCTAssertTrue(description.hasPrefix("<iTermStatusBarActionComponent: 0x"), description)
        XCTAssertTrue(description.contains(" priority="), description)
    }

    func testTheFactoryArchiveFindsItByName() throws {
        try checkTheFactoryArchiveFindsItByName(iTermStatusBarActionComponent.self, name: unitClassName)
    }

    // A profile's status bar layout names the class and gives the action
    // knob; the component shows the action's title once it has a delegate,
    // and the layout writes the same name and knobs back.
    func testALayoutLoadsItByNameAndSavesTheName() throws {
        let action = actionDictionary(title: "Go")
        let saved: [String: Any] = [
            "components": [["class": unitClassName,
                            "configuration": ["knobs": [actionKey: action]]]]
        ]
        let layout = iTermStatusBarLayout(dictionary: saved, scope: scope)
        XCTAssertEqual(layout.components.count, 1)
        let loaded = try XCTUnwrap(layout.components.first as? iTermStatusBarActionComponent)
        let delegate = ActionComponentTestDelegate()
        loaded.delegate = delegate
        XCTAssertEqual(loaded.stringVariants, ["Go"])

        let components = try XCTUnwrap(layout.dictionaryValue()["components"] as? [[String: Any]])
        XCTAssertEqual(components.first?["class"] as? String, unitClassName)
        let configuration = components.first?["configuration"] as? [String: Any]
        let knobs = configuration?["knobs"] as? [String: Any]
        XCTAssertEqual(knobs?[actionKey] as? NSDictionary, action as NSDictionary)
        loaded.delegate = nil
    }

    // MARK: - What the setup UI shows

    func testTheIcon() throws {
        let icon = try XCTUnwrap(component(knobs: nil).statusBarComponentIcon())
        let expected = NSImage.it_cacheableImageNamed("StatusBarIconAction",
                                                      for: iTermStatusBarActionComponent.self)
        XCTAssertTrue(icon === expected)
    }

    func testTheShortDescription() {
        XCTAssertEqual(component(knobs: nil).statusBarComponentShortDescription(), "Custom Action")
    }

    func testTheDetailedDescription() {
        XCTAssertEqual(component(knobs: nil).statusBarComponentDetailedDescription(),
                       "Adds a button that performs a user-configurable action, similar to a key binding.")
    }

    // The first knob picks the action and is saved under the key "action"
    // with no placeholder and no default; the text component's knobs follow,
    // with the compression resistance knob that a component that can
    // stretch has.
    func testTheKnobs() throws {
        let knobs = component(knobs: nil).statusBarComponentKnobs()
        let first = try XCTUnwrap(knobs.first)
        XCTAssertEqual(first.key, actionKey)
        XCTAssertEqual(first.labelText, "Action")
        XCTAssertEqual(first.type, .action)
        XCTAssertNil(first.placeholder)
        XCTAssertNil(first.value)
        XCTAssertEqual(knobs.map(\.key),
                       [actionKey, "shared text color", "shared background color", "shared font",
                        "base: compression resistance", "base: priority", "minwidth", "maxwidth"])
        XCTAssertEqual(knobs.map(\.labelText),
                       ["Action", "Text Color:", "Background Color:", "Custom Font", "Size Multiple:",
                        "Priority:", "Minimum Width:", "Maximum Width:"])
    }

    // The exemplar is the action's title when an action is configured, and
    // the component's name otherwise, or when the action is malformed.
    func testTheExemplarIsTheTitleOfTheAction() {
        XCTAssertEqual(exemplar(component(action: actionDictionary(title: "Go"))), "Go")
        XCTAssertEqual(exemplar(component(action: actionDictionary(title: ""))), "")
    }

    func testTheExemplarWithoutAnActionIsTheName() {
        XCTAssertEqual(exemplar(component(knobs: nil)), "Custom Action")
        XCTAssertEqual(exemplar(component(knobs: [:])), "Custom Action")
        XCTAssertEqual(exemplar(component(action: [:])), "Custom Action")
        var malformed = actionDictionary(title: "Bad")
        malformed["applyMode"] = "0"
        XCTAssertEqual(exemplar(component(action: malformed)), "Custom Action")
    }

    func testItCanStretch() {
        XCTAssertTrue(component(knobs: nil).statusBarComponentCanStretch())
    }

    func testItHasNoCopyableString() {
        XCTAssertNil(component(action: actionDictionary(title: "Go")).statusBarComponentCopyableString())
    }

    func testItHandlesClicks() {
        XCTAssertTrue(component(knobs: nil).statusBarComponentHandlesClicks())
    }

    // A button is never empty, even with no title.
    func testItIsNeverEmpty() {
        XCTAssertFalse(component(knobs: nil).statusBarComponentIsEmpty())
        XCTAssertFalse(component(action: actionDictionary(title: "")).statusBarComponentIsEmpty())
    }

    // MARK: - The title

    // Until it has a delegate the component has no value and no variants.
    func testNoVariantsBeforeADelegateIsSet() {
        XCTAssertEqual(component(action: actionDictionary(title: "Go")).stringVariants, [])
    }

    // Setting the delegate evaluates the action's title in the component's
    // scope.
    func testSettingTheDelegateEvaluatesTheTitle() {
        scope.setValue("1", forVariableNamed: "x")
        let component = component(action: actionDictionary(title: #"Hi \(x)"#))
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        XCTAssertEqual(component.stringVariants, ["Hi", "Hi 1"])
        component.delegate = nil
    }

    // A change to a variable the title reads changes the value.
    func testTheTitleFollowsAVariable() {
        scope.setValue("1", forVariableNamed: "x")
        let component = component(action: actionDictionary(title: #"Hi \(x)"#))
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        scope.setValue("2", forVariableNamed: "x")
        XCTAssertTrue(spinMainRunLoop { component.stringVariants == ["Hi", "Hi 2"] },
                      "\(String(describing: component.stringVariants))")
        component.delegate = nil
    }

    // Setting the delegate again takes the title of the action configured
    // then.
    func testSettingTheDelegateAgainTakesTheNewTitle() {
        let component = component(action: actionDictionary(title: "Old"))
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        XCTAssertEqual(component.stringVariants, ["Old"])
        component.statusBarComponentSetKnobValues([actionKey: actionDictionary(title: "New title")])
        component.delegate = delegate
        XCTAssertTrue(spinMainRunLoop { component.stringVariants == ["New", "New title"] },
                      "\(String(describing: component.stringVariants))")
        component.delegate = nil
    }

    // With no action the title is empty, which has no variants.
    func testWithoutAnActionTheTitleIsEmpty() {
        let component = component(knobs: nil)
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        XCTAssertEqual(component.stringVariants, [])
        component.delegate = nil
    }

    // A title whose evaluation fails shows a ladybug and the error.
    func testAFailedEvaluationShowsALadybug() {
        let component = component(action: actionDictionary(title: failingTitle))
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        XCTAssertTrue(spinMainRunLoop { component.stringVariants?.last == "🐞 \(failingReason)" },
                      "\(String(describing: component.stringVariants))")
        XCTAssertEqual(component.stringVariants?.first, "🐞")
        component.delegate = nil
    }

    // The evaluator keeps its observer, and the observer does not keep the
    // component, so the component goes away once nothing else holds it.
    func testTheEvaluatorDoesNotKeepTheComponentAlive() {
        weak var weakComponent: iTermStatusBarActionComponent?
        let delegate = ActionComponentTestDelegate()
        autoreleasepool {
            let component = component(action: actionDictionary(title: "Go"))
            component.delegate = delegate
            XCTAssertEqual(component.stringVariants, ["Go"])
            weakComponent = component
        }
        XCTAssertNil(weakComponent)
    }

    // MARK: - The variants

    // Each variant is the value up to the end of one of its words, where
    // words are separated by runs of horizontal whitespace, measured in
    // UTF-16 code units.
    func testTheVariantsArePrefixesEndingAtWords() {
        let cases: [(String, [String])] = [
            ("", []),
            ("abc", ["abc"]),
            ("a b c", ["a", "a b", "a b c"]),
            ("a  b", ["a", "a  b"]),
            ("a\tb", ["a", "a\tb"]),
            ("a\u{00A0}b", ["a", "a\u{00A0}b"]),
            ("a\nb", ["a\nb"]),
            ("a ", ["a"]),
            ("a b  ", ["a", "a b"]),
            (" ", []),
            ("   ", []),
            (" a", ["", " a"]),
            ("  a b ", ["", "  a", "  a b"]),
            ("a \u{200D}b", ["a", "a \u{200D}b"]),
            ("a \u{0301}b", ["a", "a \u{0301}b"]),
            ("é 😀 z", ["é", "é 😀", "é 😀 z"]),
        ]
        for (value, expected) in cases {
            let component = component(knobs: nil)
            setStringValue(value, of: component)
            XCTAssertEqual(component.stringVariants, expected, "for \(value.debugDescription)")
        }
    }

    // MARK: - Clicks

    // A click performs the configured action through the delegate.
    func testAClickPerformsTheAction() throws {
        let component = component(action: actionDictionary(title: "Go", parameter: "param"))
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        component.statusBarComponentDidClick(with: NSView())
        XCTAssertEqual(delegate.performedActions.count, 1)
        let performed = try XCTUnwrap(delegate.performedActions.first)
        XCTAssertEqual(performed.title, "Go")
        XCTAssertEqual(performed.parameter, "param")
        XCTAssertEqual(performed.action.rawValue, 60)
        XCTAssertEqual(performed.dictionaryValue as NSDictionary,
                       actionDictionary(title: "Go", parameter: "param") as NSDictionary)
        component.delegate = nil
    }

    // An empty action dictionary is still an action, with empty values.
    func testAClickWithAnEmptyActionPerformsAnEmptyAction() throws {
        let component = component(action: [:])
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        component.statusBarComponentDidClick(with: NSView())
        XCTAssertEqual(delegate.performedActions.count, 1)
        let performed = try XCTUnwrap(delegate.performedActions.first)
        XCTAssertEqual(performed.title, "")
        XCTAssertEqual(performed.parameter, "")
        XCTAssertEqual(performed.action.rawValue, 0)
        component.delegate = nil
    }

    func testAClickWithoutAnActionDoesNothing() {
        let component = component(knobs: nil)
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        component.statusBarComponentDidClick(with: NSView())
        XCTAssertEqual(delegate.performedActions.count, 0)
        component.delegate = nil
    }

    func testAClickWithAMalformedActionDoesNothing() {
        var malformed = actionDictionary(title: "Bad")
        malformed["title"] = 7
        let component = component(action: malformed)
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        component.statusBarComponentDidClick(with: NSView())
        XCTAssertEqual(delegate.performedActions.count, 0)
        component.delegate = nil
    }
}

// One call of NSMenu's -popUpMenuPositioningItem:atLocation:inView: as the
// replacement recorded it.
private struct ActionMenuPopUpCall {
    var menu: NSMenu
    var item: NSMenuItem?
    var location: NSPoint
    var view: NSView?
}

private final class ActionMenuPopUpRecorder {
    var calls = [ActionMenuPopUpCall]()
}

final class iTermStatusBarActionMenuComponentTests: XCTestCase {
    private let unitClassName = "iTermStatusBarActionMenuComponent"
    private let label = "Perform Action…"

    // The user's actions and their saved form, put back after each test.
    private var savedActions = [iTermAction]()
    private var savedStoredActions: Any?

    override func setUp() {
        super.setUp()
        savedStoredActions = iTermUserDefaults.userDefaults().object(forKey: kPreferenceKeyActions)
        savedActions = iTermActionsModel.sharedInstance().actions
    }

    override func tearDown() {
        iTermActionsModel.sharedInstance().setActions(savedActions)
        if let savedStoredActions {
            iTermUserDefaults.userDefaults().set(savedStoredActions, forKey: kPreferenceKeyActions)
        } else {
            iTermUserDefaults.userDefaults().removeObject(forKey: kPreferenceKeyActions)
        }
        super.tearDown()
    }

    private func makeComponent() -> iTermStatusBarActionMenuComponent {
        return iTermStatusBarActionMenuComponent(configuration: [.knobValues: [String: Any]()], scope: nil)
    }

    private func makeAction(_ title: String) throws -> iTermAction {
        return try XCTUnwrap(iTermAction(dictionary: ["title": title, "action": 60, "parameter": "",
                                                      "version": 2, "escaping": 0, "applyMode": 0]))
    }

    // Makes the user's actions two known ones and returns them.
    private func useTwoActions() throws -> [iTermAction] {
        let actions = [try makeAction("First"), try makeAction("Second")]
        iTermActionsModel.sharedInstance().setActions(actions)
        return actions
    }

    // Runs body while NSMenu's pop-up method is replaced by a recorder, and
    // puts the original back.
    private func recordingPopUps(_ body: (ActionMenuPopUpRecorder) throws -> Void) throws {
        let recorder = ActionMenuPopUpRecorder()
        let selector = #selector(NSMenu.popUp(positioning:at:in:))
        let method = try XCTUnwrap(class_getInstanceMethod(NSMenu.self, selector))
        let popUp: @convention(block) (NSMenu, NSMenuItem?, NSPoint, NSView?) -> Bool = { menu, item, location, view in
            recorder.calls.append(ActionMenuPopUpCall(menu: menu, item: item, location: location, view: view))
            return false
        }
        let popUpIMP = imp_implementationWithBlock(popUp)
        let original = method_setImplementation(method, popUpIMP)
        defer {
            method_setImplementation(method, original)
            imp_removeBlock(popUpIMP)
        }
        try body(recorder)
    }

    // A view inside another view, as a status bar component's view is.
    private func viewWithSuperview() -> (view: NSView, superview: NSView) {
        let superview = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 22))
        let view = NSView(frame: NSRect(x: 10, y: 0, width: 100, height: 22))
        superview.addSubview(view)
        return (view, superview)
    }

    // Checks the menu that one recorded call opened: an item per action,
    // each sending -performAction: to the component and identified by the
    // action's identifier, then a separator and an item that edits actions.
    private func checkMenu(_ call: ActionMenuPopUpCall,
                           actions: [iTermAction],
                           component: iTermStatusBarActionMenuComponent,
                           file: StaticString = #filePath,
                           line: UInt = #line) throws {
        let items = call.menu.items
        XCTAssertEqual(items.map(\.title), actions.map(\.title) + ["", "Edit Actions…"], file: file, line: line)
        XCTAssertTrue(call.item === items.first, file: file, line: line)
        XCTAssertEqual(call.location, .zero, file: file, line: line)
        for (item, action) in zip(items, actions) {
            XCTAssertEqual(item.action, NSSelectorFromString("performAction:"), file: file, line: line)
            XCTAssertTrue(item.target === component, file: file, line: line)
            XCTAssertEqual(item.identifier?.rawValue, String(action.identifier), file: file, line: line)
            XCTAssertEqual(item.keyEquivalent, "", file: file, line: line)
        }
        let separator = try XCTUnwrap(items.dropLast().last, file: file, line: line)
        XCTAssertTrue(separator.isSeparatorItem, file: file, line: line)
        let edit = try XCTUnwrap(items.last, file: file, line: line)
        XCTAssertEqual(edit.action, NSSelectorFromString("editActions:"), file: file, line: line)
        XCTAssertTrue(edit.target === component, file: file, line: line)
        XCTAssertEqual(edit.keyEquivalent, "", file: file, line: line)
    }

    // MARK: - The class name

    func testTheClassIsFoundByItsSavedName() throws {
        try checkTheClassIsFoundByItsSavedName(iTermStatusBarActionMenuComponent.self, name: unitClassName)
    }

    func testTheIdentifierNamesTheClass() {
        XCTAssertEqual(makeComponent().statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarActionMenuComponent")
    }

    // The base class's description names the class.
    func testTheDescriptionNamesTheClass() {
        let description = makeComponent().description
        XCTAssertTrue(description.hasPrefix("<iTermStatusBarActionMenuComponent: 0x"), description)
        XCTAssertTrue(description.contains(" priority="), description)
    }

    func testTheFactoryArchiveFindsItByName() throws {
        try checkTheFactoryArchiveFindsItByName(iTermStatusBarActionMenuComponent.self, name: unitClassName)
    }

    // A profile's status bar layout names the class; the layout writes the
    // same name back.
    func testALayoutLoadsItByNameAndSavesTheName() throws {
        let saved: [String: Any] = [
            "components": [["class": unitClassName,
                            "configuration": ["knobs": [String: Any]()]]]
        ]
        let layout = iTermStatusBarLayout(dictionary: saved, scope: nil)
        XCTAssertEqual(layout.components.count, 1)
        XCTAssertTrue(layout.components.first is iTermStatusBarActionMenuComponent)

        let components = try XCTUnwrap(layout.dictionaryValue()["components"] as? [[String: Any]])
        XCTAssertEqual(components.first?["class"] as? String, unitClassName)
    }

    // MARK: - What the setup UI shows

    // The icon is the custom action component's, looked up for this class.
    func testTheIcon() throws {
        let icon = try XCTUnwrap(makeComponent().statusBarComponentIcon())
        let expected = NSImage.it_cacheableImageNamed("StatusBarIconAction",
                                                      for: iTermStatusBarActionMenuComponent.self)
        XCTAssertTrue(icon === expected)
    }

    func testTheShortDescription() {
        XCTAssertEqual(makeComponent().statusBarComponentShortDescription(), "Actions Menu")
    }

    func testTheDetailedDescription() {
        XCTAssertEqual(makeComponent().statusBarComponentDetailedDescription(),
                       "When clicked, opens a menu of actions. Actions are like custom key bindings, but without a keystroke attached.")
    }

    func testTheExemplar() {
        let exemplar = makeComponent().statusBarComponentExemplar(withBackgroundColor: .black,
                                                                  textColor: .white)
        XCTAssertEqual(exemplar as? String, "Action…")
    }

    func testItCanStretch() {
        XCTAssertTrue(makeComponent().statusBarComponentCanStretch())
    }

    // MARK: - The label

    // -stringValue is the component's own method, reached here by its
    // selector.
    func testTheStringValue() {
        let value = makeComponent().perform(NSSelectorFromString("stringValue"))?.takeUnretainedValue()
        XCTAssertEqual(value as? String, label)
    }

    // The label is the same whatever the width.
    func testTheStringForTheCurrentWidth() {
        XCTAssertEqual(makeComponent().stringValueForCurrentWidth(), label)
    }

    func testTheStringVariants() {
        XCTAssertEqual(makeComponent().stringVariants, [label])
    }

    func testItHasNoCopyableString() {
        XCTAssertNil(makeComponent().statusBarComponentCopyableString())
    }

    // MARK: - Clicks

    func testItHandlesClicks() {
        XCTAssertTrue(makeComponent().statusBarComponentHandlesClicks())
    }

    func testItHandlesMouseDown() {
        XCTAssertTrue(makeComponent().statusBarComponentHandlesMouseDown())
    }

    // Empty means the user has no actions, whatever the label says.
    func testItIsEmptyExactlyWhenThereAreNoActions() throws {
        iTermActionsModel.sharedInstance().setActions([])
        XCTAssertTrue(makeComponent().statusBarComponentIsEmpty())
        _ = try useTwoActions()
        XCTAssertFalse(makeComponent().statusBarComponentIsEmpty())
    }

    // A click opens the actions menu at its first item, at the origin of the
    // view that holds the clicked view.
    func testAClickOpensTheActionsMenu() throws {
        let actions = try useTwoActions()
        let component = makeComponent()
        let (view, superview) = viewWithSuperview()
        try recordingPopUps { recorder in
            component.statusBarComponentDidClick(with: view)
            XCTAssertEqual(recorder.calls.count, 1)
            let call = try XCTUnwrap(recorder.calls.first)
            XCTAssertTrue(call.view === superview)
            try checkMenu(call, actions: actions, component: component)
        }
    }

    func testAMouseDownOpensTheActionsMenu() throws {
        let actions = try useTwoActions()
        let component = makeComponent()
        let (view, superview) = viewWithSuperview()
        try recordingPopUps { recorder in
            component.statusBarComponentMouseDown(with: view)
            XCTAssertEqual(recorder.calls.count, 1)
            let call = try XCTUnwrap(recorder.calls.first)
            XCTAssertTrue(call.view === superview)
            try checkMenu(call, actions: actions, component: component)
        }
    }

    // With no actions the menu holds only the separator and the edit item,
    // and a view with no superview opens it in no view.
    func testWithNoActionsAndNoSuperviewTheMenuOnlyEdits() throws {
        iTermActionsModel.sharedInstance().setActions([])
        let component = makeComponent()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        try recordingPopUps { recorder in
            component.statusBarComponentDidClick(with: view)
            XCTAssertEqual(recorder.calls.count, 1)
            let call = try XCTUnwrap(recorder.calls.first)
            XCTAssertNil(call.view)
            try checkMenu(call, actions: [], component: component)
        }
    }

    // MARK: - The menu's items

    // Choosing an action's item sends -performAction: to the component,
    // which finds the action by the item's identifier and asks the delegate
    // to perform it.
    func testChoosingAnActionPerformsIt() throws {
        let application: NSApplication = try XCTUnwrap(NSApp)
        let actions = try useTwoActions()
        let component = makeComponent()
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        var menu: NSMenu?
        try recordingPopUps { recorder in
            component.statusBarComponentDidClick(with: viewWithSuperview().view)
            menu = recorder.calls.first?.menu
        }
        let item = try XCTUnwrap(menu?.items.dropFirst().first)
        XCTAssertTrue(application.sendAction(NSSelectorFromString("performAction:"), to: component, from: item))
        XCTAssertEqual(delegate.performedActions.count, 1)
        XCTAssertTrue(delegate.performedActions.first === actions[1])
        component.delegate = nil
    }

    // A sender that is not a menu item, or an item naming no action, does
    // nothing.
    func testPerformActionIgnoresOtherSenders() throws {
        let application: NSApplication = try XCTUnwrap(NSApp)
        let actions = try useTwoActions()
        let component = makeComponent()
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        let selector = NSSelectorFromString("performAction:")
        XCTAssertTrue(application.sendAction(selector, to: component, from: NSObject()))
        let stranger = NSMenuItem(title: "x", action: selector, keyEquivalent: "")
        let unused = (actions.map(\.identifier).max() ?? 0) + 1000
        stranger.identifier = NSUserInterfaceItemIdentifier(String(unused))
        XCTAssertTrue(application.sendAction(selector, to: component, from: stranger))
        XCTAssertEqual(delegate.performedActions.count, 0)
        component.delegate = nil
    }

    // The “Edit Actions…” item sends -editActions: to the component, which
    // asks its delegate to edit actions.
    func testEditActionsAsksTheDelegate() throws {
        let application: NSApplication = try XCTUnwrap(NSApp)
        let component = makeComponent()
        let delegate = ActionComponentTestDelegate()
        component.delegate = delegate
        XCTAssertTrue(application.sendAction(NSSelectorFromString("editActions:"), to: component, from: nil))
        XCTAssertEqual(delegate.editRequests.count, 1)
        XCTAssertTrue(delegate.editRequests.first === component)
        component.delegate = nil
    }
}
