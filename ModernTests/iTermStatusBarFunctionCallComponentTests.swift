//
//  iTermStatusBarFunctionCallComponentTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarFunctionCallComponent, the “Call
//  Script Function” status bar component: a button whose title is a
//  configured label and which, when pushed, calls a configured function
//  invocation and reports a failed call to the component's delegate. Its
//  class name is saved in profiles (a status bar layout names each
//  component's class), so the tests also find it through each place that
//  looks a component class up by its name. They pin the texts of the setup
//  UI, the knobs with their keys and defaults, the button and its colors,
//  the widths, and the call the button makes: its scope, its timeout, that
//  side effects are allowed, the error it reports, and that the component
//  stays alive until the call finishes.
//
//  The functions the button calls are built-in functions that the tests
//  register for the length of each test and remove afterwards.
//

import XCTest
@testable import iTerm2SharedARC

// A component delegate that records the scripting errors it is asked to
// report, gives a configurable default text color, and answers everything
// else with a neutral value.
private final class FunctionCallComponentTestDelegate: NSObject, iTermStatusBarComponentDelegate {
    struct Report {
        let component: AnyObject
        let error: NSError
        let invocation: String
        let origin: String
    }

    var reports = [Report]()
    var defaultTextColor: NSColor?

    func statusBarComponentTerminalBackgroundColorIsDark(_ component: iTermStatusBarComponent) -> Bool {
        return false
    }

    func statusBarComponentEffectiveBackgroundColor(_ component: iTermStatusBarComponent) -> NSColor? {
        return nil
    }

    func statusBarComponentDefaultTextColor() -> NSColor? {
        return defaultTextColor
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
        reports.append(Report(component: component, error: error as NSError, invocation: invocation, origin: origin))
    }

    func statusBarComponentComposerRevealComposer(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponentActivityInfo(_ component: iTermStatusBarComponent) -> iTermActivityInfo {
        return iTermActivityInfo()
    }

    func statusBarComponentTriggersDataSource(_ component: iTermStatusBarComponent) -> TriggersDataSource {
        it_fatalError("The function call component never asks for triggers")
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

final class iTermStatusBarFunctionCallComponentTests: XCTestCase, iTermObject {
    private let unitClassName = "iTermStatusBarFunctionCallComponent"
    private let labelKey = "label"
    private let invocationKey = "function invocation"
    private let timeoutKey = "timeout"
    private let backgroundColorKey = "shared background color"
    private let textColorKey = "shared text color"

    private var variables: iTermVariables!
    private var scope: iTermVariableScope!
    private var savedFunctions: Any?

    // The arguments each call of fcctest_record received, in order.
    private var recordedValues = [Any?]()
    // The completions of calls of fcctest_hold that have not finished.
    private var heldCompletions = [iTermBuiltInFunctionCompletionBlock]()

    override func setUp() {
        super.setUp()
        variables = iTermVariables(context: [], owner: self)
        scope = iTermVariableScope()
        scope.add(variables, toScopeNamed: nil)
        savedFunctions = iTermBuiltInFunctions.sharedInstance().savedState()
        registerTestFunctions()
    }

    override func tearDown() {
        if let savedFunctions {
            iTermBuiltInFunctions.sharedInstance().restoreState(savedFunctions)
        }
        heldCompletions.removeAll()
        recordedValues.removeAll()
        scope = nil
        variables = nil
        super.tearDown()
    }

    // The tests own the variables of the scope they make; they offer no
    // methods and no scope of their own.
    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    // MARK: - Helpers

    // fcctest_record(value:) records its argument and returns it. Called
    // without side effects allowed it returns a placeholder instead and
    // records nothing. fcctest_fail() fails with an error at once.
    // fcctest_hold() keeps its completion for the test to call.
    private func registerTestFunctions() {
        let record = iTermBuiltInFunction(name: "fcctest_record",
                                          arguments: ["value": NSObject.self],
                                          optionalArguments: [],
                                          defaultValues: [:],
                                          context: [],
                                          sideEffectsPlaceholder: "placeholder") { [weak self] parameters, completion in
            self?.recordedValues.append(parameters["value"])
            completion(parameters["value"], nil)
        }
        iTermBuiltInFunctions.sharedInstance().register(record, namespace: nil)

        let fail = iTermBuiltInFunction(name: "fcctest_fail",
                                        arguments: [:],
                                        optionalArguments: [],
                                        defaultValues: [:],
                                        context: [],
                                        sideEffectsPlaceholder: nil) { _, completion in
            completion(nil, NSError(domain: "FunctionCallComponentTests",
                                    code: 7,
                                    userInfo: [NSLocalizedDescriptionKey: "It failed"]))
        }
        iTermBuiltInFunctions.sharedInstance().register(fail, namespace: nil)

        let hold = iTermBuiltInFunction(name: "fcctest_hold",
                                        arguments: [:],
                                        optionalArguments: [],
                                        defaultValues: [:],
                                        context: [],
                                        sideEffectsPlaceholder: nil) { [weak self] _, completion in
            self?.heldCompletions.append(completion)
        }
        iTermBuiltInFunctions.sharedInstance().register(hold, namespace: nil)
    }

    private func component(knobs: [String: Any]?,
                           advanced: iTermStatusBarAdvancedConfiguration? = nil) -> iTermStatusBarFunctionCallComponent {
        var configuration: [iTermStatusBarComponentConfigurationKey: Any] = [:]
        if let knobs {
            configuration[.knobValues] = knobs
        }
        if let advanced {
            configuration[.layoutAdvancedConfigurationDictionaryValue] = advanced.dictionaryValue()
        }
        return iTermStatusBarFunctionCallComponent(configuration: configuration, scope: scope)
    }

    private func button(of component: iTermStatusBarFunctionCallComponent) throws -> NSButton {
        return try XCTUnwrap(component.statusBarComponentView() as? NSButton)
    }

    // A color as a knob saves it, and the color the component reads back
    // from that.
    private func colorKnob(_ color: NSColor) -> (saved: [AnyHashable: Any], read: NSColor?) {
        let saved = color.dictionaryValue
        let read: NSColor? = (saved as NSDictionary).colorValue()
        return (saved, read)
    }

    private func foregroundColor(of button: NSButton) -> NSColor? {
        let title = button.attributedTitle
        guard title.length > 0 else {
            return nil
        }
        return title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    }

    // The width of a button with this title, made as the component makes
    // its button.
    private func fittedWidth(of title: NSAttributedString) -> CGFloat {
        let button = NSButton(frame: .zero)
        button.controlSize = .regular
        button.attributedTitle = title
        button.isBordered = false
        button.setButtonType(.momentaryLight)
        button.bezelStyle = .rounded
        button.sizeToFit()
        return button.frame.width
    }

    // Runs the main run loop until `condition` holds and returns whether it
    // held within `timeout` seconds. A call with a timeout evaluates its
    // arguments and reports a timeout on the main run loop, so the run loop
    // must turn for it to finish. The timeout only bounds a failure.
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

    private func push(_ component: iTermStatusBarFunctionCallComponent) throws {
        let button = try button(of: component)
        let action = try XCTUnwrap(button.action)
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: button.target, from: button))
    }

    private func exemplar(_ component: iTermStatusBarFunctionCallComponent) -> String? {
        return component.statusBarComponentExemplar(withBackgroundColor: .black, textColor: .white) as? String
    }

    // MARK: - The class name

    func testTheClassIsFoundByItsSavedName() throws {
        let found: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(found == iTermStatusBarFunctionCallComponent.self)
        XCTAssertEqual(NSStringFromClass(iTermStatusBarFunctionCallComponent.self), unitClassName)
        XCTAssertTrue(class_getSuperclass(found) == iTermStatusBarBaseComponent.self)
        let checked: AnyClass = try XCTUnwrap(StatusBarComponentClass.named(unitClassName))
        XCTAssertTrue(checked == iTermStatusBarFunctionCallComponent.self)
    }

    func testTheIdentifierNamesTheClass() {
        XCTAssertEqual(component(knobs: nil).statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarFunctionCallComponent")
        XCTAssertEqual(iTermStatusBarFunctionCallComponent.statusBarComponentIdentifier(),
                       "com.iterm2.iTermStatusBarFunctionCallComponent")
    }

    // The base class's description names the class.
    func testTheDescriptionNamesTheClass() {
        let description = component(knobs: nil).description
        XCTAssertTrue(description.hasPrefix("<iTermStatusBarFunctionCallComponent: 0x"), description)
        XCTAssertTrue(description.contains(" priority="), description)
    }

    // Dragging a component in the status bar setup archives its factory,
    // which saves the class name and finds the class by that name when
    // unarchived. The factory's default knobs are the class's.
    func testTheFactoryArchiveFindsItByName() throws {
        let factory = iTermStatusBarBuiltInComponentFactory(with: iTermStatusBarFunctionCallComponent.self)
        let data = try NSKeyedArchiver.archivedData(withRootObject: factory, requiringSecureCoding: true)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        XCTAssertTrue(objects.contains { ($0 as? String) == unitClassName })

        let decoded = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(ofClass: iTermStatusBarBuiltInComponentFactory.self,
                                                                       from: data))
        XCTAssertEqual(decoded.componentDescription(), unitClassName)
        XCTAssertEqual(decoded.defaultKnobs()[timeoutKey] as? Int, 5)
        let made = decoded.newComponent(withKnobs: [labelKey: "Go"], layoutAlgorithm: .stable, scope: scope)
        let component = try XCTUnwrap(made as? iTermStatusBarFunctionCallComponent)
        XCTAssertEqual(exemplar(component), "Go")
    }

    // A profile's status bar layout names the class and gives its knobs; the
    // layout writes the same name and knobs back.
    func testALayoutLoadsItByNameAndSavesTheName() throws {
        let knobs: [String: Any] = [labelKey: "Go", invocationKey: "fcctest_fail()", timeoutKey: 3]
        let saved: [String: Any] = [
            "components": [["class": unitClassName, "configuration": ["knobs": knobs]]]
        ]
        let layout = iTermStatusBarLayout(dictionary: saved, scope: scope)
        XCTAssertEqual(layout.components.count, 1)
        let loaded = try XCTUnwrap(layout.components.first as? iTermStatusBarFunctionCallComponent)
        XCTAssertTrue(loaded.scope === scope)
        XCTAssertEqual(exemplar(loaded), "Go")

        let components = try XCTUnwrap(layout.dictionaryValue()["components"] as? [[String: Any]])
        XCTAssertEqual(components.first?["class"] as? String, unitClassName)
        let configuration = components.first?["configuration"] as? [String: Any]
        XCTAssertEqual(configuration?["knobs"] as? NSDictionary, knobs as NSDictionary)
    }

    // The component is archived under its class name, and unarchiving it
    // gives one of the same class with the same knobs.
    func testAKeyedArchiveRoundTrip() throws {
        let data = try NSKeyedArchiver.archivedData(withRootObject: component(knobs: [labelKey: "Saved"]),
                                                    requiringSecureCoding: false)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        let classNames = objects.compactMap { ($0 as? [String: Any])?["$classname"] as? String }
        XCTAssertTrue(classNames.contains(unitClassName), "\(classNames)")

        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
        let restored = try XCTUnwrap(decoded as? iTermStatusBarFunctionCallComponent)
        XCTAssertEqual(exemplar(restored), "Saved")
    }

    // A status bar layout set by a control sequence may not contain this
    // component, because it calls a function; the untrusted profile filter
    // finds the class by its name and removes the component.
    func testALayoutFromAControlSequenceMayNotHaveIt() {
        let layout: [String: Any] = [
            "components": [["class": unitClassName, "configuration": ["knobs": [invocationKey: "f()"]]],
                           ["class": "iTermStatusBarClockComponent", "configuration": ["knobs": ["format": "h:mm"]]]],
            "advanced configuration": ["algorithm": 1]
        ]
        let safe = UntrustedProfileProperties.safeProperties(from: [KEY_STATUS_BAR_LAYOUT: layout])
        let safeLayout = safe[KEY_STATUS_BAR_LAYOUT] as? [String: Any]
        let classes = (safeLayout?["components"] as? [[String: Any]])?.compactMap { $0["class"] as? String }
        XCTAssertEqual(classes, ["iTermStatusBarClockComponent"])
    }

    // MARK: - What the setup UI shows

    func testTheShortDescription() {
        XCTAssertEqual(component(knobs: nil).statusBarComponentShortDescription(), "Call Script Function")
    }

    func testTheDetailedDescription() {
        XCTAssertEqual(component(knobs: nil).statusBarComponentDetailedDescription(),
                       "Adds a button that invokes a script function with a user-provided invocation.")
    }

    // The label, invocation, timeout, background color and text color knobs
    // come first, with the keys profiles save them under; the base
    // component's priority knob follows. A component that cannot stretch
    // has no compression resistance knob.
    func testTheKnobs() {
        let knobs = component(knobs: nil).statusBarComponentKnobs()
        XCTAssertEqual(knobs.map(\.key),
                       [labelKey, invocationKey, timeoutKey, backgroundColorKey, textColorKey, "base: priority"])
        XCTAssertEqual(knobs.map(\.labelText),
                       ["Label:", "Function call:", "Timeout (seconds):", "Background Color:", "Text Color:", "Priority:"])
        XCTAssertEqual(knobs.map(\.type), [.text, .invocation, .double, .color, .color, .double])
        XCTAssertEqual(knobs.map(\.placeholder), ["Button Label", #"foo(bar: "baz")"#, nil, nil, nil, ""])
        XCTAssertNil(knobs[0].value)
        XCTAssertNil(knobs[1].value)
        XCTAssertEqual(knobs[2].value as? Int, 5)
        XCTAssertNil(knobs[3].value)
        XCTAssertNil(knobs[4].value)
        XCTAssertEqual(knobs[5].value as? Double, 5)
    }

    // The defaults are the base component's with a timeout of 5 seconds.
    func testTheDefaultKnobs() {
        let defaults = iTermStatusBarFunctionCallComponent.statusBarComponentDefaultKnobs()
        XCTAssertEqual(defaults as NSDictionary,
                       ["base: compression resistance": 1, "base: priority": 5, timeoutKey: 5] as NSDictionary)
    }

    // The exemplar is the label, or a sample invocation when there is no
    // label or it is empty.
    func testTheExemplar() {
        XCTAssertEqual(exemplar(component(knobs: [labelKey: "Go"])), "Go")
        XCTAssertEqual(exemplar(component(knobs: [labelKey: ""])), #"foo(bar: "baz")"#)
        XCTAssertEqual(exemplar(component(knobs: [:])), #"foo(bar: "baz")"#)
        XCTAssertEqual(exemplar(component(knobs: nil)), #"foo(bar: "baz")"#)
    }

    func testItCannotStretch() {
        XCTAssertFalse(component(knobs: nil).statusBarComponentCanStretch())
    }

    func testTheVerticalOffset() {
        XCTAssertEqual(component(knobs: nil).statusBarComponentVerticalOffset(), 0.5)
    }

    // MARK: - The button

    // The view is a borderless, rounded, momentary light button of regular
    // size that sends -buttonPushed: to the component, sized to fit its
    // title.
    func testTheViewIsAButtonThatTargetsTheComponent() throws {
        let component = component(knobs: [labelKey: "Go"])
        let view = component.statusBarComponentView()
        let button = try XCTUnwrap(view as? NSButton)
        XCTAssertTrue(button.target === component)
        XCTAssertEqual(button.action, NSSelectorFromString("buttonPushed:"))
        XCTAssertFalse(button.isBordered)
        XCTAssertEqual(button.bezelStyle, .rounded)
        XCTAssertEqual(button.controlSize, .regular)
        let reference = NSButton(frame: .zero)
        reference.setButtonType(.momentaryLight)
        let cell = try XCTUnwrap(button.cell as? NSButtonCell)
        let referenceCell = try XCTUnwrap(reference.cell as? NSButtonCell)
        XCTAssertEqual(cell.highlightsBy, referenceCell.highlightsBy)
        XCTAssertEqual(cell.showsStateBy, referenceCell.showsStateBy)
        XCTAssertEqual(button.frame.width, fittedWidth(of: button.attributedTitle))
        XCTAssertGreaterThan(button.frame.width, 0)
    }

    // The view is made once and kept.
    func testTheViewIsMadeOnce() {
        let component = component(knobs: [labelKey: "Go"])
        let first = component.statusBarComponentView()
        XCTAssertTrue(component.statusBarComponentView() === first)
    }

    // The title is the label, left aligned and truncated at its tail, in the
    // text color knob's color.
    func testTheTitleIsTheLabelInTheTextColor() throws {
        let red = colorKnob(.red)
        let component = component(knobs: [labelKey: "Go", textColorKey: red.saved])
        let title = try button(of: component).attributedTitle
        XCTAssertEqual(title.string, "Go")
        XCTAssertEqual(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, red.read)
        let style = try XCTUnwrap(title.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.alignment, .left)
        XCTAssertEqual(style.lineBreakMode, .byTruncatingTail)
    }

    // Without a label the title is empty.
    func testWithoutALabelTheTitleIsEmpty() throws {
        XCTAssertEqual(try button(of: component(knobs: nil)).attributedTitle.string, "")
        XCTAssertEqual(try button(of: component(knobs: [:])).attributedTitle.string, "")
    }

    // The button's color is the background color knob's.
    func testTheButtonHasTheBackgroundColorKnobsColor() throws {
        let green = colorKnob(.green)
        let component = component(knobs: [labelKey: "Go", backgroundColorKey: green.saved])
        XCTAssertEqual(try button(of: component).bezelColor, green.read)
    }

    // Without a background color knob the button has the layout's
    // background color, and without that none.
    func testWithoutABackgroundColorKnobTheButtonHasTheLayoutsColor() throws {
        let advanced = iTermStatusBarAdvancedConfiguration()
        advanced.backgroundColor = .blue
        let withLayoutColor = component(knobs: [labelKey: "Go"], advanced: advanced)
        let expected = try XCTUnwrap(withLayoutColor.advancedConfiguration.backgroundColor)
        XCTAssertEqual(try button(of: withLayoutColor).bezelColor, expected)
        XCTAssertNil(try button(of: component(knobs: [labelKey: "Go"])).bezelColor)
    }

    // The status bar's background color for the component is the background
    // color knob's, or the layout's, or none.
    func testTheStatusBarBackgroundColor() throws {
        let green = colorKnob(.green)
        XCTAssertEqual(component(knobs: [backgroundColorKey: green.saved]).statusBarBackgroundColor, green.read)
        let advanced = iTermStatusBarAdvancedConfiguration()
        advanced.backgroundColor = .blue
        let withLayoutColor = component(knobs: [:], advanced: advanced)
        let expected = try XCTUnwrap(withLayoutColor.advancedConfiguration.backgroundColor)
        XCTAssertEqual(withLayoutColor.statusBarBackgroundColor, expected)
        XCTAssertNil(component(knobs: nil).statusBarBackgroundColor)
    }

    // The text color is the text color knob's; without one, the layout's
    // default text color; without that, the delegate's default; and without
    // that the title has no color of its own.
    func testTheTitleColorFallsBackToTheLayoutThenTheDelegate() throws {
        let red = colorKnob(.red)
        let advanced = iTermStatusBarAdvancedConfiguration()
        advanced.defaultTextColor = .orange
        let delegate = FunctionCallComponentTestDelegate()
        delegate.defaultTextColor = .brown

        let withKnob = component(knobs: [labelKey: "Go", textColorKey: red.saved], advanced: advanced)
        withKnob.delegate = delegate
        XCTAssertEqual(foregroundColor(of: try button(of: withKnob)), red.read)

        let withLayoutColor = component(knobs: [labelKey: "Go"], advanced: advanced)
        withLayoutColor.delegate = delegate
        let layoutColor = try XCTUnwrap(withLayoutColor.advancedConfiguration.defaultTextColor)
        XCTAssertEqual(foregroundColor(of: try button(of: withLayoutColor)), layoutColor)

        let withDelegateColor = component(knobs: [labelKey: "Go"])
        withDelegateColor.delegate = delegate
        XCTAssertEqual(foregroundColor(of: try button(of: withDelegateColor)), .brown)

        let withNoColor = component(knobs: [labelKey: "Go"])
        let title = try button(of: withNoColor).attributedTitle
        XCTAssertNil(title.attribute(.foregroundColor, at: 0, effectiveRange: nil))
    }

    // The status bar's text color for the component follows the same order.
    func testTheStatusBarTextColor() {
        let red = colorKnob(.red)
        let advanced = iTermStatusBarAdvancedConfiguration()
        advanced.defaultTextColor = .orange
        let delegate = FunctionCallComponentTestDelegate()
        delegate.defaultTextColor = .brown

        let withKnob = component(knobs: [textColorKey: red.saved], advanced: advanced)
        XCTAssertEqual(withKnob.statusBarTextColor(), red.read)
        let withLayoutColor = component(knobs: [:], advanced: advanced)
        XCTAssertEqual(withLayoutColor.statusBarTextColor(), withLayoutColor.advancedConfiguration.defaultTextColor)
        let withDelegateColor = component(knobs: nil)
        withDelegateColor.delegate = delegate
        XCTAssertEqual(withDelegateColor.statusBarTextColor(), .brown)
        XCTAssertNil(component(knobs: nil).statusBarTextColor())
    }

    // A change of the default text color gives the button a new title, in
    // the current text color and with the current label.
    func testADefaultTextColorChangeRetitlesTheButton() throws {
        let delegate = FunctionCallComponentTestDelegate()
        delegate.defaultTextColor = .brown
        let component = component(knobs: [labelKey: "Go"])
        component.delegate = delegate
        let button = try button(of: component)
        XCTAssertEqual(foregroundColor(of: button), .brown)

        delegate.defaultTextColor = .cyan
        component.statusBarComponentSetKnobValues([labelKey: "Stop"])
        XCTAssertEqual(button.attributedTitle.string, "Go")
        component.statusBarDefaultTextColorDidChange()
        XCTAssertEqual(button.attributedTitle.string, "Stop")
        XCTAssertEqual(foregroundColor(of: button), .cyan)
    }

    // Before the view is made a change of the default text color makes no
    // button.
    func testADefaultTextColorChangeBeforeTheViewMakesNoButton() {
        let component = component(knobs: [labelKey: "Go"])
        component.statusBarDefaultTextColorDidChange()
        component.statusBarTerminalBackgroundColorDidChange()
        XCTAssertEqual(component.statusBarComponentPreferredWidth(), 0)
    }

    // A change of the terminal's background color gives the button the
    // current background color.
    func testABackgroundColorChangeRecolorsTheButton() throws {
        let green = colorKnob(.green)
        let blue = colorKnob(.blue)
        let component = component(knobs: [labelKey: "Go", backgroundColorKey: green.saved])
        let button = try button(of: component)
        XCTAssertEqual(button.bezelColor, green.read)

        component.statusBarComponentSetKnobValues([labelKey: "Go", backgroundColorKey: blue.saved])
        XCTAssertEqual(button.bezelColor, green.read)
        component.statusBarTerminalBackgroundColorDidChange()
        XCTAssertEqual(button.bezelColor, blue.read)
    }

    // MARK: - Widths

    // The preferred width is the button's width, and 0 before the view is
    // made.
    func testThePreferredWidthIsTheButtonsWidth() throws {
        let component = component(knobs: [labelKey: "Go"])
        XCTAssertEqual(component.statusBarComponentPreferredWidth(), 0)
        let button = try button(of: component)
        XCTAssertGreaterThan(button.frame.width, 0)
        XCTAssertEqual(component.statusBarComponentPreferredWidth(), button.frame.width)
    }

    // Sizing the view to a width sizes the button to fit its title,
    // whatever the width.
    func testSizingTheViewFitsTheButtonToItsTitle() throws {
        let component = component(knobs: [labelKey: "Go"])
        let button = try button(of: component)
        let fitted = button.frame.width
        button.frame = NSRect(x: 0, y: 0, width: 1, height: button.frame.height)
        component.statusBarComponentSizeView(button, toFitWidth: 500)
        XCTAssertEqual(button.frame.width, fitted)
    }

    // The minimum width is the width of a button fitted to the current
    // title, which follows the label.
    func testTheMinimumWidthFitsTheCurrentTitle() throws {
        let component = component(knobs: [labelKey: "Go"])
        let short = component.statusBarComponentMinimumWidth()
        XCTAssertEqual(short, fittedWidth(of: NSAttributedString(string: "Go")))
        component.statusBarComponentSetKnobValues([labelKey: "A much longer label"])
        let long = component.statusBarComponentMinimumWidth()
        XCTAssertGreaterThan(long, short)
        XCTAssertEqual(long, fittedWidth(of: NSAttributedString(string: "A much longer label")))
        // Measuring does not make or change the view.
        XCTAssertEqual(component.statusBarComponentPreferredWidth(), 0)
    }

    // MARK: - Pushing the button

    // Pushing the button calls the configured function in the component's
    // scope with side effects allowed, and a call that succeeds reports
    // nothing. Without a timeout knob the call is made synchronously, so it
    // has finished when the button's action returns.
    func testPushingTheButtonCallsTheFunctionInTheScopeWithSideEffects() throws {
        scope.setValue("from the scope", forVariableNamed: "x")
        let delegate = FunctionCallComponentTestDelegate()
        let component = component(knobs: [labelKey: "Go", invocationKey: "fcctest_record(value: x)"])
        component.delegate = delegate
        try push(component)
        XCTAssertEqual(recordedValues.count, 1)
        XCTAssertEqual(recordedValues.first as? String, "from the scope")
        XCTAssertTrue(delegate.reports.isEmpty)
    }

    // A call that fails is reported to the delegate with the component, the
    // invocation and the label as the origin.
    func testAFailedCallIsReportedWithTheLabelAsTheOrigin() throws {
        let delegate = FunctionCallComponentTestDelegate()
        let component = component(knobs: [labelKey: "Go", invocationKey: "fcctest_fail()"])
        component.delegate = delegate
        try push(component)
        XCTAssertEqual(delegate.reports.count, 1)
        let report = try XCTUnwrap(delegate.reports.first)
        XCTAssertTrue(report.component === component)
        XCTAssertEqual(report.invocation, "fcctest_fail()")
        XCTAssertEqual(report.origin, "Go")
        XCTAssertEqual(report.error.domain, "FunctionCallComponentTests")
        XCTAssertEqual(report.error.code, 7)
    }

    // Without a label the origin is empty. An invocation that does not
    // parse is a failed call.
    func testWithoutALabelTheOriginIsEmpty() throws {
        let delegate = FunctionCallComponentTestDelegate()
        let component = component(knobs: [invocationKey: "fcctest_fail("])
        component.delegate = delegate
        try push(component)
        let report = try XCTUnwrap(delegate.reports.first)
        XCTAssertEqual(report.invocation, "fcctest_fail(")
        XCTAssertEqual(report.origin, "")
    }

    // With no invocation configured, pushing the button calls nothing and
    // reports that no function call is configured, rather than the error
    // the parser gives for an empty invocation. The report has an empty
    // invocation, so the warning shows the error's own message as its text.
    func testWithoutAnInvocationPushingReportsThatNoneIsConfigured() throws {
        let delegate = FunctionCallComponentTestDelegate()
        let component = component(knobs: [labelKey: "Go"])
        component.delegate = delegate
        try push(component)
        XCTAssertEqual(delegate.reports.count, 1)
        let report = try XCTUnwrap(delegate.reports.first)
        XCTAssertEqual(report.invocation, "")
        XCTAssertEqual(report.origin, "Go")
        XCTAssertTrue(report.component === component)
        XCTAssertEqual(report.error.domain, iTermStatusBarFunctionCallComponent.errorDomain)
        XCTAssertEqual(report.error.code, iTermStatusBarFunctionCallComponent.ErrorCode.noInvocation.rawValue)
    }

    // An invocation of only spaces, tabs and newlines names no function, so
    // it is reported the same way as a missing one, with an empty
    // invocation.
    func testAnInvocationOfOnlyWhitespaceReportsThatNoneIsConfigured() throws {
        let delegate = FunctionCallComponentTestDelegate()
        let component = component(knobs: [labelKey: "Go", invocationKey: " \t\n "])
        component.delegate = delegate
        try push(component)
        XCTAssertEqual(delegate.reports.count, 1)
        let report = try XCTUnwrap(delegate.reports.first)
        XCTAssertEqual(report.invocation, "")
        XCTAssertEqual(report.origin, "Go")
        XCTAssertEqual(report.error.domain, iTermStatusBarFunctionCallComponent.errorDomain)
        XCTAssertEqual(report.error.code, iTermStatusBarFunctionCallComponent.ErrorCode.noInvocation.rawValue)
    }

    // A failed call with an empty invocation is shown with the error's
    // message alone as the warning's text, because a text that quotes the
    // invocation would quote nothing. The heading still names the origin.
    func testReportingAnErrorForAnEmptyInvocationShowsTheMessageAlone() throws {
        final class AlertRecorder: NSObject, iTermWarningHandler {
            var alerts = [NSAlert]()
            func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
                alerts.append(alert)
                return .alertFirstButtonReturn
            }
        }
        let recorder = AlertRecorder()
        let savedHandler = iTermWarning.warningHandler()
        iTermWarning.setWarningHandler(recorder)
        defer {
            iTermWarning.setWarningHandler(savedHandler)
        }
        let error = NSError(domain: "FunctionCallComponentTests",
                            code: 9,
                            userInfo: [NSLocalizedDescriptionKey: "The message"])
        iTermAPIHelper.reportFunctionCallError(error, forInvocation: "", origin: "Go", window: nil)
        XCTAssertEqual(recorder.alerts.count, 1)
        let alert = try XCTUnwrap(recorder.alerts.first)
        XCTAssertEqual(alert.informativeText, "The message")
        XCTAssertTrue(alert.messageText.contains("Go"), alert.messageText)
    }

    // The call gives up after the timeout knob's number of seconds and
    // reports the timeout.
    func testTheCallTimesOutAfterTheTimeoutKnob() throws {
        let delegate = FunctionCallComponentTestDelegate()
        let component = component(knobs: [labelKey: "Wait", invocationKey: "fcctest_hold()", timeoutKey: 0.125])
        component.delegate = delegate
        try push(component)
        XCTAssertTrue(spinMainRunLoop { !delegate.reports.isEmpty })
        let report = try XCTUnwrap(delegate.reports.first)
        XCTAssertEqual(report.error.domain, "com.iterm2.call")
        XCTAssertEqual(report.error.code, 2)
        XCTAssertTrue(report.error.localizedDescription.hasPrefix("Timeout (0.125 sec) while evaluating invocation “fcctest_hold()”"),
                      report.error.localizedDescription)
        XCTAssertEqual(report.origin, "Wait")
    }

    // The call keeps the component alive until it finishes, so a failure
    // that arrives after everything else let go of the component is still
    // reported, with that component. Then the component goes away.
    func testTheComponentLivesUntilTheCallFinishes() throws {
        let delegate = FunctionCallComponentTestDelegate()
        weak var weakComponent: iTermStatusBarFunctionCallComponent?
        try autoreleasepool {
            let component = component(knobs: [labelKey: "Later", invocationKey: "fcctest_hold()"])
            component.delegate = delegate
            weakComponent = component
            try push(component)
        }
        XCTAssertEqual(heldCompletions.count, 1)
        XCTAssertNotNil(weakComponent)

        autoreleasepool {
            guard !heldCompletions.isEmpty else {
                return
            }
            let completion = heldCompletions.removeFirst()
            completion(nil, NSError(domain: "FunctionCallComponentTests",
                                    code: 8,
                                    userInfo: [NSLocalizedDescriptionKey: "Too late"]))
        }
        XCTAssertEqual(delegate.reports.count, 1)
        XCTAssertEqual(delegate.reports.first?.origin, "Later")
        XCTAssertEqual(delegate.reports.first?.error.code, 8)
        XCTAssertTrue(delegate.reports.first?.component === weakComponent)
        autoreleasepool {
            delegate.reports.removeAll()
        }
        XCTAssertNil(weakComponent)
    }
}
