//
//  iTermStatusBarSearchFieldComponentTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarSearchFieldComponent, the status
//  bar component that shows a small search field (“Search Tool”). Its class
//  name is saved in profiles (a status bar layout names each component's
//  class), so the tests load it by that name as well as making it directly.
//  They pin the texts shown in the setup UI, the widths, the knobs, the
//  search view controller and the knob that lets it close, the view's
//  appearance for each tab style and background, and the text color.
//

import XCTest
@testable import iTerm2SharedARC

// A component delegate that answers the questions the search field asks
// with values a test chooses, and fails the test if anything else is asked.
private final class SearchFieldTestDelegate: NSObject, iTermStatusBarComponentDelegate {
    var terminalBackgroundIsDark = false
    var effectiveBackgroundColor: NSColor?
    var defaultTextColor: NSColor?

    func statusBarComponentTerminalBackgroundColorIsDark(_ component: iTermStatusBarComponent) -> Bool {
        return terminalBackgroundIsDark
    }

    func statusBarComponentEffectiveBackgroundColor(_ component: iTermStatusBarComponent) -> NSColor? {
        return effectiveBackgroundColor
    }

    func statusBarComponentDefaultTextColor() -> NSColor? {
        return defaultTextColor
    }

    func statusBarComponentKnobsDidChange(_ component: iTermStatusBarComponent, updatedKeys: Set<String>) {
        XCTFail("unexpected")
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
        XCTFail("unexpected")
    }

    func statusBarComponentComposerRevealComposer(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponentActivityInfo(_ component: iTermStatusBarComponent) -> iTermActivityInfo {
        return iTermActivityInfo()
    }

    func statusBarComponentTriggersDataSource(_ component: iTermStatusBarComponent) -> TriggersDataSource {
        it_fatalError("The search field never asks for triggers")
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

// A search field whose search view controller comes from an override, to
// show that the view and its appearance come from that method.
private final class SearchFieldWithOtherViewController: iTermStatusBarSearchFieldComponent {
    let other = iTermMiniSearchFieldViewController(nibName: "iTermMiniSearchFieldViewController",
                                                   bundle: Bundle(for: iTermStatusBarSearchFieldComponent.self))

    override func statusBarComponentSearchViewController() -> (NSViewController & iTermFindViewController)? {
        return other
    }
}

final class iTermStatusBarSearchFieldComponentTests: XCTestCase {
    private let unitClassName = "iTermStatusBarSearchFieldComponent"
    private let isTemporaryKey = "search: temporary"
    private let textColorKey = "shared text color"

    private let knobRed = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
    private let layoutGreen = NSColor(srgbRed: 0.1, green: 0.6, blue: 0.2, alpha: 1)
    private let delegateBlue = NSColor(srgbRed: 0.2, green: 0.3, blue: 0.9, alpha: 1)

    private func component(knobs: [String: Any]? = [:],
                           layoutTextColor: NSColor? = nil,
                           layoutFont: NSFont? = nil) throws -> iTermStatusBarSearchFieldComponent {
        var configuration: [iTermStatusBarComponentConfigurationKey: Any] = [:]
        if let knobs {
            configuration[.knobValues] = knobs
        }
        if layoutTextColor != nil || layoutFont != nil {
            let advanced = iTermStatusBarAdvancedConfiguration()
            advanced.defaultTextColor = layoutTextColor
            advanced.font = layoutFont
            configuration[.layoutAdvancedConfigurationDictionaryValue] = try XCTUnwrap(advanced.dictionaryValue() as? [String: Any])
        }
        return iTermStatusBarSearchFieldComponent(configuration: configuration, scope: nil)
    }

    private func searchViewController(_ component: iTermStatusBarSearchFieldComponent) throws -> iTermMiniSearchFieldViewController {
        return try XCTUnwrap(component.statusBarComponentSearchViewController() as? iTermMiniSearchFieldViewController)
    }

    private func searchField(in view: NSView) -> NSSearchField? {
        if let field = view as? NSSearchField {
            return field
        }
        for subview in view.subviews {
            if let field = searchField(in: subview) {
                return field
            }
        }
        return nil
    }

    // Sets the tab style for the rest of the test and restores the saved one
    // afterwards.
    private func useTabStyle(_ style: iTermPreferencesTabStyle) {
        let saved = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        addTeardownBlock {
            iTermPreferences.setInt(saved, forKey: kPreferenceKeyTabStyle)
        }
        iTermPreferences.setInt(style.rawValue, forKey: kPreferenceKeyTabStyle)
    }

    private func colorDictionary(_ color: NSColor) -> [AnyHashable: Any] {
        return (color as NSColor).dictionaryValue as? [AnyHashable: Any] ?? [:]
    }

    // The color the component reads from a knob value is the color that the
    // knob's dictionary decodes to.
    private func decoded(_ color: NSColor) -> NSColor? {
        return (colorDictionary(color) as NSDictionary).colorValue()
    }

    // MARK: - The class name

    func testTheClassIsFoundByItsSavedName() throws {
        let found: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(found == iTermStatusBarSearchFieldComponent.self)
        XCTAssertEqual(NSStringFromClass(iTermStatusBarSearchFieldComponent.self), unitClassName)
        XCTAssertTrue(class_getSuperclass(found) == iTermStatusBarBaseComponent.self)
        let checked: AnyClass = try XCTUnwrap(StatusBarComponentClass.named(unitClassName))
        XCTAssertTrue(checked == iTermStatusBarSearchFieldComponent.self)
    }

    // SessionView reads the temporary knob's key from the class property
    // by its selector.
    func testTheTemporaryKeyIsReadByItsSelector() throws {
        // A class object is an NSObject, so key-value coding sends it the
        // getter named by the key.
        let classObject: AnyObject = iTermStatusBarSearchFieldComponent.self
        let value = try XCTUnwrap(classObject as? NSObject).value(forKey: "isTemporaryKey")
        XCTAssertEqual(value as? String, isTemporaryKey)
        XCTAssertEqual(iTermStatusBarSearchFieldComponent.isTemporaryKey, "search: temporary")
    }

    func testTheIdentifierNamesTheClass() throws {
        XCTAssertEqual(try component().statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarSearchFieldComponent")
    }

    // The base class's description names the class.
    func testTheDescriptionNamesTheClass() throws {
        let description = try component().description
        XCTAssertTrue(description.hasPrefix("<iTermStatusBarSearchFieldComponent: 0x"), description)
        XCTAssertTrue(description.hasSuffix(" priority=5>"), description)
    }

    // Dragging a component in the status bar setup archives its factory,
    // which saves the class name and finds the class by that name when
    // unarchived.
    func testTheFactoryArchiveFindsItByName() throws {
        let factory = iTermStatusBarBuiltInComponentFactory(with: iTermStatusBarSearchFieldComponent.self)
        let data = try NSKeyedArchiver.archivedData(withRootObject: factory, requiringSecureCoding: true)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        XCTAssertTrue(objects.contains { ($0 as? String) == unitClassName })

        let decoded = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(ofClass: iTermStatusBarBuiltInComponentFactory.self,
                                                                       from: data))
        XCTAssertEqual(decoded.componentDescription(), unitClassName)
        let made = decoded.newComponent(withKnobs: [:], layoutAlgorithm: .stable, scope: nil)
        XCTAssertTrue(made is iTermStatusBarSearchFieldComponent)
    }

    // A profile's status bar layout names the class and gives its knobs; the
    // layout writes the same name back.
    func testALayoutLoadsItByNameAndSavesTheName() throws {
        let saved: [String: Any] = [
            "components": [["class": unitClassName,
                            "configuration": ["knobs": [isTemporaryKey: true]]]]
        ]
        let layout = iTermStatusBarLayout(dictionary: saved, scope: nil)
        XCTAssertEqual(layout.components.count, 1)
        let loaded = try XCTUnwrap(layout.components.first as? iTermStatusBarSearchFieldComponent)
        XCTAssertTrue(try searchViewController(loaded).canClose)

        let components = try XCTUnwrap(layout.dictionaryValue()["components"] as? [[String: Any]])
        XCTAssertEqual(components.first?["class"] as? String, unitClassName)
    }

    // The component is archived under its class name, and unarchiving it
    // gives a search field with the same configuration.
    func testAKeyedArchiveRoundTrip() throws {
        let data = try NSKeyedArchiver.archivedData(withRootObject: component(knobs: [isTemporaryKey: true]),
                                                    requiringSecureCoding: false)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        let classNames = objects.compactMap { ($0 as? [String: Any])?["$classname"] as? String }
        XCTAssertTrue(classNames.contains(unitClassName), "\(classNames)")

        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
        let restored = try XCTUnwrap(decoded as? iTermStatusBarSearchFieldComponent)
        XCTAssertTrue(try searchViewController(restored).canClose)
    }

    // The initializer, which the metatype reaches as SessionView and the
    // layout do, keeps the scope and the configuration it is given.
    func testTheInitializerKeepsTheScopeAndTheConfiguration() throws {
        let scope = iTermVariableScope()
        let componentClass: iTermStatusBarBaseComponent.Type = try XCTUnwrap(NSClassFromString(unitClassName) as? iTermStatusBarBaseComponent.Type)
        let made = componentClass.init(configuration: [.knobValues: [isTemporaryKey: true]], scope: scope)
        XCTAssertTrue(made is iTermStatusBarSearchFieldComponent)
        XCTAssertTrue(made.scope === scope)
        let knobs = try XCTUnwrap(made.configuration[.knobValues] as? [String: Any])
        XCTAssertEqual(knobs[isTemporaryKey] as? Bool, true)
    }

    // MARK: - What the setup UI shows

    func testTheShortDescription() throws {
        XCTAssertEqual(try component().statusBarComponentShortDescription(), "Search Tool")
    }

    func testTheDetailedDescription() throws {
        XCTAssertEqual(try component().statusBarComponentDetailedDescription(),
                       "Search tool to find text in the terminal window.")
    }

    func testTheExemplar() throws {
        let exemplar = try component().statusBarComponentExemplar(withBackgroundColor: .black, textColor: .white)
        XCTAssertEqual(exemplar as? String, "🔎 Search")
    }

    // The only knob is the text color, with no placeholder and no default.
    func testTheKnobs() throws {
        let knobs = try component().statusBarComponentKnobs()
        XCTAssertEqual(knobs.map(\.key), [textColorKey])
        XCTAssertEqual(knobs.map(\.labelText), ["Color"])
        XCTAssertEqual(knobs.map(\.type), [.color])
        XCTAssertEqual(knobs.map(\.placeholder), [nil])
        XCTAssertNil(knobs.first?.value)
    }

    // MARK: - Size and position

    func testTheMinimumWidth() throws {
        XCTAssertEqual(try component().statusBarComponentMinimumWidth(), 125)
    }

    func testThePreferredWidth() throws {
        XCTAssertEqual(try component().statusBarComponentPreferredWidth(), 200)
    }

    func testItCanStretch() throws {
        XCTAssertTrue(try component().statusBarComponentCanStretch())
    }

    func testTheVerticalOffset() throws {
        XCTAssertEqual(try component().statusBarComponentVerticalOffset(), 0)
    }

    // Sizing the view gives the search view controller's view the width
    // asked for.
    func testSizingTheViewSetsItsWidth() throws {
        let searchField = try component()
        let view = try searchViewController(searchField).view
        searchField.statusBarComponentSizeView(view, toFitWidth: 173)
        XCTAssertEqual(view.frame.size.width, 173)
        searchField.statusBarComponentSizeView(view, toFitWidth: 241)
        XCTAssertEqual(view.frame.size.width, 241)
    }

    // MARK: - The search view controller

    // It is a mini search field loaded from its nib, made once.
    func testTheSearchViewControllerIsMadeOnceFromItsNib() throws {
        let searchField = try component()
        let viewController = try searchViewController(searchField)
        XCTAssertEqual(viewController.nibName, "iTermMiniSearchFieldViewController")
        XCTAssertEqual(viewController.nibBundle, Bundle(for: iTermStatusBarSearchFieldComponent.self))
        XCTAssertTrue(try searchViewController(searchField) === viewController)
    }

    // The view is the search view controller's view.
    func testTheViewIsTheSearchViewControllersView() throws {
        let searchField = try component()
        let view = searchField.statusBarComponentView()
        XCTAssertTrue(view === (try searchViewController(searchField)).view)
        XCTAssertTrue(searchField.statusBarComponentView() === view)
    }

    // The temporary knob, which the find command sets when it shows the
    // search field in a status bar without one, lets the field close. It is
    // read as a boolean, so a number or a string works.
    func testTheTemporaryKnobLetsItClose() throws {
        XCTAssertTrue(try searchViewController(component(knobs: [isTemporaryKey: true])).canClose)
        XCTAssertTrue(try searchViewController(component(knobs: [isTemporaryKey: NSNumber(value: 2)])).canClose)
        XCTAssertTrue(try searchViewController(component(knobs: [isTemporaryKey: "YES"])).canClose)
        XCTAssertFalse(try searchViewController(component(knobs: [isTemporaryKey: false])).canClose)
        XCTAssertFalse(try searchViewController(component(knobs: [isTemporaryKey: "no"])).canClose)
        XCTAssertFalse(try searchViewController(component(knobs: [:])).canClose)
        XCTAssertFalse(try searchViewController(component(knobs: nil)).canClose)
    }

    // The layout's font, when it has one, is the search field's font.
    func testTheLayoutFontIsTheSearchFieldsFont() throws {
        let font = try XCTUnwrap(NSFont(name: "Menlo", size: 17))
        let viewController = try searchViewController(component(layoutFont: font))
        let field = try XCTUnwrap(searchField(in: viewController.view))
        XCTAssertEqual(field.font?.fontName, "Menlo-Regular")
        XCTAssertEqual(field.font?.pointSize, 17)

        let plain = try searchViewController(component())
        let plainField = try XCTUnwrap(searchField(in: plain.view))
        XCTAssertNotEqual(plainField.font?.fontName, "Menlo-Regular")
    }

    // MARK: - Appearance

    // A subclass that supplies its own search view controller gets that
    // controller's view in the status bar, with the appearance set on it.
    func testTheViewAndItsAppearanceComeFromTheSearchViewControllerMethod() throws {
        useTabStyle(.TAB_STYLE_MINIMAL)
        let delegate = SearchFieldTestDelegate()
        delegate.terminalBackgroundIsDark = true
        let searchField = SearchFieldWithOtherViewController(configuration: [.knobValues: [String: Any]()], scope: nil)
        searchField.delegate = delegate
        let view = searchField.statusBarComponentView()
        XCTAssertTrue(view === searchField.other.view)
        XCTAssertEqual(searchField.other.view.appearance?.name, .darkAqua)
    }

    // With the minimal tab style the view's appearance follows the
    // terminal's background as the delegate judges it.
    func testWithTheMinimalTabStyleTheAppearanceFollowsTheTerminal() throws {
        useTabStyle(.TAB_STYLE_MINIMAL)
        let delegate = SearchFieldTestDelegate()
        delegate.effectiveBackgroundColor = .white
        delegate.terminalBackgroundIsDark = true
        let dark = try component()
        dark.delegate = delegate
        XCTAssertEqual(dark.statusBarComponentView().appearance?.name, .darkAqua)

        delegate.terminalBackgroundIsDark = false
        delegate.effectiveBackgroundColor = .black
        let light = try component()
        light.delegate = delegate
        XCTAssertEqual(light.statusBarComponentView().appearance?.name, .aqua)

        let noDelegate = try component()
        XCTAssertEqual(noDelegate.statusBarComponentView().appearance?.name, .aqua)
    }

    // With another tab style a dark background makes the view dark when its
    // superview is not dark.
    func testWithAnotherTabStyleADarkBackgroundMakesTheViewDark() throws {
        useTabStyle(.TAB_STYLE_LIGHT)
        let delegate = SearchFieldTestDelegate()
        delegate.effectiveBackgroundColor = .black
        let searchField = try component()
        searchField.delegate = delegate
        XCTAssertEqual(searchField.statusBarComponentView().appearance?.name, .darkAqua)
    }

    // A light background in a superview that is not dark needs no
    // appearance of its own.
    func testWithAnotherTabStyleALightBackgroundClearsTheAppearance() throws {
        useTabStyle(.TAB_STYLE_LIGHT)
        let delegate = SearchFieldTestDelegate()
        delegate.effectiveBackgroundColor = .white
        let searchField = try component()
        searchField.delegate = delegate
        let view = try searchViewController(searchField).view
        view.appearance = NSAppearance(named: .darkAqua)
        XCTAssertNil(searchField.statusBarComponentView().appearance)
    }

    // A light background in a dark superview makes the view light.
    func testWithAnotherTabStyleALightBackgroundInADarkSuperviewMakesTheViewLight() throws {
        useTabStyle(.TAB_STYLE_LIGHT)
        let delegate = SearchFieldTestDelegate()
        delegate.effectiveBackgroundColor = .white
        let searchField = try component()
        searchField.delegate = delegate
        let superview = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        superview.appearance = NSAppearance(named: .darkAqua)
        superview.addSubview(try searchViewController(searchField).view)
        XCTAssertEqual(searchField.statusBarComponentView().appearance?.name, .aqua)
    }

    // A dark background in a dark superview needs no appearance of its own.
    func testWithAnotherTabStyleADarkBackgroundInADarkSuperviewClearsTheAppearance() throws {
        useTabStyle(.TAB_STYLE_DARK)
        let delegate = SearchFieldTestDelegate()
        delegate.effectiveBackgroundColor = .black
        let searchField = try component()
        searchField.delegate = delegate
        let superview = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        superview.appearance = NSAppearance(named: .darkAqua)
        let view = try searchViewController(searchField).view
        superview.addSubview(view)
        view.appearance = NSAppearance(named: .aqua)
        XCTAssertNil(searchField.statusBarComponentView().appearance)
    }

    // With no background color (no delegate) and another tab style the view
    // has no appearance of its own.
    func testWithAnotherTabStyleNoBackgroundClearsTheAppearance() throws {
        useTabStyle(.TAB_STYLE_LIGHT)
        let searchField = try component()
        let view = try searchViewController(searchField).view
        view.appearance = NSAppearance(named: .darkAqua)
        XCTAssertNil(searchField.statusBarComponentView().appearance)
    }

    // A change of the terminal's background updates the appearance.
    func testABackgroundChangeUpdatesTheAppearance() throws {
        useTabStyle(.TAB_STYLE_MINIMAL)
        let delegate = SearchFieldTestDelegate()
        let searchField = try component()
        searchField.delegate = delegate
        let view = searchField.statusBarComponentView()
        XCTAssertEqual(view.appearance?.name, .aqua)

        delegate.terminalBackgroundIsDark = true
        searchField.statusBarTerminalBackgroundColorDidChange()
        XCTAssertEqual(view.appearance?.name, .darkAqua)
    }

    // MARK: - Text color

    // The color knob comes first, then the layout's default text color, then
    // the delegate's, and otherwise there is none.
    func testTheTextColor() throws {
        let delegate = SearchFieldTestDelegate()
        delegate.defaultTextColor = delegateBlue

        let knob = try component(knobs: [textColorKey: colorDictionary(knobRed)], layoutTextColor: layoutGreen)
        knob.delegate = delegate
        XCTAssertEqual(knob.statusBarTextColor(), decoded(knobRed))

        let layout = try component(knobs: [:], layoutTextColor: layoutGreen)
        layout.delegate = delegate
        XCTAssertEqual(layout.statusBarTextColor(), layout.defaultTextColor)
        XCTAssertNotNil(layout.defaultTextColor)

        let fromDelegate = try component()
        fromDelegate.delegate = delegate
        XCTAssertEqual(fromDelegate.statusBarTextColor(), delegateBlue)

        XCTAssertNil(try component().statusBarTextColor())
    }

    // A knob value that is not a color dictionary, or knob values that are
    // not a dictionary, are ignored.
    func testATextColorKnobOfTheWrongTypeIsIgnored() throws {
        let delegate = SearchFieldTestDelegate()
        delegate.defaultTextColor = delegateBlue

        let wrongValue = try component(knobs: [textColorKey: "red"])
        wrongValue.delegate = delegate
        XCTAssertEqual(wrongValue.statusBarTextColor(), delegateBlue)

        let wrongKnobs = iTermStatusBarSearchFieldComponent(configuration: [.knobValues: "not a dictionary"], scope: nil)
        wrongKnobs.delegate = delegate
        XCTAssertEqual(wrongKnobs.statusBarTextColor(), delegateBlue)
    }

    // Updating the colors tints the search field with the text color.
    func testUpdatingTheColorsTintsTheSearchField() throws {
        let delegate = SearchFieldTestDelegate()
        delegate.defaultTextColor = delegateBlue

        let knob = try component(knobs: [textColorKey: colorDictionary(knobRed)])
        knob.delegate = delegate
        let knobViewController = try searchViewController(knob)
        knob.statusBarComponentUpdateColors()
        XCTAssertEqual(knobViewController.tintColor, decoded(knobRed))

        let fromDelegate = try component()
        fromDelegate.delegate = delegate
        let delegateViewController = try searchViewController(fromDelegate)
        fromDelegate.statusBarComponentUpdateColors()
        XCTAssertEqual(delegateViewController.tintColor, delegateBlue)
    }

    // With no text color at all the tint is left as it was.
    func testUpdatingTheColorsWithNoColorLeavesTheTint() throws {
        let searchField = try component()
        let viewController = try searchViewController(searchField)
        viewController.tintColor = layoutGreen
        searchField.statusBarComponentUpdateColors()
        XCTAssertEqual(viewController.tintColor, layoutGreen)
    }

    // Updating the colors before the search view controller exists does not
    // make it, so the controller made later has no tint.
    func testUpdatingTheColorsFirstDoesNotMakeTheSearchViewController() throws {
        let delegate = SearchFieldTestDelegate()
        delegate.defaultTextColor = delegateBlue
        let searchField = try component(knobs: [textColorKey: colorDictionary(knobRed)])
        searchField.delegate = delegate
        searchField.statusBarComponentUpdateColors()
        XCTAssertNil(try searchViewController(searchField).tintColor)
    }
}
