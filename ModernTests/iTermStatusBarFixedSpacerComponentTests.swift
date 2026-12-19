//
//  iTermStatusBarFixedSpacerComponentTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarFixedSpacerComponent, the status
//  bar component that adds a fixed amount of empty space. Its class name is
//  saved in profiles (a status bar layout names each component's class), so
//  the tests load it by that name as well as making it directly. They pin
//  the width knob's key and default, the width read once from the knob
//  values, the view, the background color, the knobs, the default knob
//  values (including whether each number is an integer or a floating-point
//  value, which a property list keeps), and the texts shown in the setup UI.
//

import XCTest
@testable import iTerm2SharedARC

// A spacer whose minimum width differs from the width its knob gives, to
// show which of the two the view is sized by.
private final class FixedSpacerTestWiderSubclass: iTermStatusBarFixedSpacerComponent {
    override func statusBarComponentMinimumWidth() -> CGFloat {
        return 40
    }
}

final class iTermStatusBarFixedSpacerComponentTests: XCTestCase {
    private let unitClassName = "iTermStatusBarFixedSpacerComponent"
    private let widthKey = "iTermStatusBarFixedSpacerComponentWidthKnob"
    private let backgroundColorKey = "shared background color"
    private let priorityKey = "base: priority"
    private let compressionResistanceKey = "base: compression resistance"

    private func spacer(knobs: [String: Any],
                        advanced: [String: Any]? = nil) -> iTermStatusBarFixedSpacerComponent {
        var configuration: [iTermStatusBarComponentConfigurationKey: Any] = [.knobValues: knobs]
        if let advanced {
            configuration[.layoutAdvancedConfigurationDictionaryValue] = advanced
        }
        return iTermStatusBarFixedSpacerComponent(configuration: configuration, scope: nil)
    }

    private func width(_ value: Any) -> CGFloat {
        return spacer(knobs: [widthKey: value]).statusBarComponentMinimumWidth()
    }

    private func isFloatingPoint(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber else {
            return nil
        }
        return CFNumberIsFloatType(number)
    }

    // MARK: - The class name

    func testTheClassIsFoundByItsSavedName() throws {
        let found: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(found == iTermStatusBarFixedSpacerComponent.self)
        XCTAssertEqual(NSStringFromClass(iTermStatusBarFixedSpacerComponent.self), unitClassName)
        XCTAssertTrue(class_getSuperclass(found) == iTermStatusBarBaseComponent.self)
        let checked: AnyClass = try XCTUnwrap(StatusBarComponentClass.named(unitClassName))
        XCTAssertTrue(checked == iTermStatusBarFixedSpacerComponent.self)
    }

    func testTheIdentifierNamesTheClass() {
        XCTAssertEqual(spacer(knobs: [:]).statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarFixedSpacerComponent")
    }

    // The base class's description names the class.
    func testTheDescriptionNamesTheClass() {
        let description = spacer(knobs: [:]).description
        XCTAssertTrue(description.hasPrefix("<iTermStatusBarFixedSpacerComponent: 0x"), description)
        XCTAssertTrue(description.hasSuffix(" priority=5>"), description)
    }

    // Dragging a component in the status bar setup archives its factory,
    // which saves the class name and finds the class by that name when
    // unarchived.
    func testTheFactoryArchiveFindsItByName() throws {
        let factory = iTermStatusBarBuiltInComponentFactory(with: iTermStatusBarFixedSpacerComponent.self)
        let data = try NSKeyedArchiver.archivedData(withRootObject: factory, requiringSecureCoding: true)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        XCTAssertTrue(objects.contains { ($0 as? String) == unitClassName })

        let decoded = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(ofClass: iTermStatusBarBuiltInComponentFactory.self,
                                                                       from: data))
        XCTAssertEqual(decoded.componentDescription(), unitClassName)
        let component = decoded.newComponent(withKnobs: [widthKey: 12], layoutAlgorithm: .stable, scope: nil)
        XCTAssertTrue(component is iTermStatusBarFixedSpacerComponent)
        XCTAssertEqual(component.statusBarComponentMinimumWidth(), 12)
    }

    // A profile's status bar layout names the class and gives its knobs; the
    // layout writes the same name back.
    func testALayoutLoadsItByNameAndSavesTheName() throws {
        let saved: [String: Any] = [
            "components": [["class": unitClassName,
                            "configuration": ["knobs": [widthKey: 12]]]]
        ]
        let layout = iTermStatusBarLayout(dictionary: saved, scope: nil)
        XCTAssertEqual(layout.components.count, 1)
        let component = try XCTUnwrap(layout.components.first as? iTermStatusBarFixedSpacerComponent)
        XCTAssertEqual(component.statusBarComponentMinimumWidth(), 12)

        let components = try XCTUnwrap(layout.dictionaryValue()["components"] as? [[String: Any]])
        XCTAssertEqual(components.first?["class"] as? String, unitClassName)
    }

    // The component is archived under its class name, and unarchiving it
    // goes through its initializer, which reads the width again.
    func testAKeyedArchiveRoundTrip() throws {
        let data = try NSKeyedArchiver.archivedData(withRootObject: spacer(knobs: [widthKey: 12]),
                                                    requiringSecureCoding: false)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        let classNames = objects.compactMap { ($0 as? [String: Any])?["$classname"] as? String }
        XCTAssertTrue(classNames.contains(unitClassName), "\(classNames)")

        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
        let component = try XCTUnwrap(decoded as? iTermStatusBarFixedSpacerComponent)
        XCTAssertEqual(component.statusBarComponentMinimumWidth(), 12)
    }

    // MARK: - The width

    func testTheWidthComesFromItsKnob() {
        XCTAssertEqual(width(12), 12)
        XCTAssertEqual(width(2.5), 2.5)
        XCTAssertEqual(width(-3), -3)
        XCTAssertEqual(spacer(knobs: [widthKey: 12]).statusBarComponentPreferredWidth(), 12)
    }

    // The knob value is read with -doubleValue, which a string answers too.
    func testTheWidthIsReadFromAString() {
        XCTAssertEqual(width("7.5"), 7.5)
    }

    // A missing value, and any value whose -doubleValue is zero, gives 5.
    func testTheWidthIsFiveWhenMissingOrZero() {
        XCTAssertEqual(spacer(knobs: [:]).statusBarComponentMinimumWidth(), 5)
        XCTAssertEqual(width(0), 5)
        XCTAssertEqual(width(-0.0), 5)
        XCTAssertEqual(width("abc"), 5)
    }

    // A configuration with no knob values at all gives the default width
    // and no color of its own.
    func testTheWidthIsFiveWithoutKnobValues() {
        let component = iTermStatusBarFixedSpacerComponent(configuration: [:], scope: nil)
        XCTAssertEqual(component.statusBarComponentMinimumWidth(), 5)
        XCTAssertNil(component.statusBarBackgroundColor)
    }

    // Only a value equal to zero is replaced; not a number and infinity are
    // kept.
    func testNotANumberAndInfinityAreKept() {
        XCTAssertTrue(width(Double.nan).isNaN)
        XCTAssertEqual(width(Double.infinity), .infinity)
    }

    // The width is read when the component is made. Changing the knob values
    // later changes the configuration but not the width.
    func testTheWidthIsReadOnlyWhenMade() {
        let component = spacer(knobs: [widthKey: 12])
        component.statusBarComponentSetKnobValues([widthKey: 30])
        XCTAssertEqual(component.statusBarComponentKnobValues()[widthKey] as? Int, 30)
        XCTAssertEqual(component.statusBarComponentMinimumWidth(), 12)
    }

    // MARK: - The view

    func testTheViewIsMadeOnceWithTheWidthAndALayer() {
        let color = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
        let component = spacer(knobs: [widthKey: 12, backgroundColorKey: color.dictionaryValue])
        let view = component.statusBarComponentView()
        XCTAssertEqual(view.frame, NSRect(x: 0, y: 0, width: 12, height: 0))
        XCTAssertTrue(view.wantsLayer)
        XCTAssertEqual(view.layer?.backgroundColor, component.statusBarBackgroundColor?.cgColor)
        XCTAssertNotNil(view.layer?.backgroundColor)
        XCTAssertTrue(component.statusBarComponentView() === view)
    }

    func testTheViewHasNoBackgroundColorWithoutOne() {
        let view = spacer(knobs: [widthKey: 12]).statusBarComponentView()
        XCTAssertTrue(view.wantsLayer)
        XCTAssertNil(view.layer?.backgroundColor)
    }

    // The view's width is the minimum width as the object answers it, which
    // a subclass may change.
    func testTheViewIsSizedByTheMinimumWidthMethod() {
        let component = FixedSpacerTestWiderSubclass(configuration: [.knobValues: [widthKey: 12]], scope: nil)
        XCTAssertEqual(component.statusBarComponentView().frame.width, 40)
    }

    // MARK: - The background color

    func testTheBackgroundColorComesFromItsKnob() throws {
        let knobColor = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
        let layoutColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let advanced = iTermStatusBarAdvancedConfiguration()
        advanced.backgroundColor = layoutColor
        let advancedDictionary = try XCTUnwrap(advanced.dictionaryValue() as? [String: Any])
        let component = spacer(knobs: [backgroundColorKey: knobColor.dictionaryValue],
                               advanced: advancedDictionary)
        let expected = (knobColor.dictionaryValue as NSDictionary).colorValue()
        XCTAssertEqual(component.statusBarBackgroundColor, expected)
    }

    // Without a color of its own it takes the layout's background color, and
    // without that it has none.
    func testTheBackgroundColorFallsBackToTheLayouts() throws {
        let layoutColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let advanced = iTermStatusBarAdvancedConfiguration()
        advanced.backgroundColor = layoutColor
        let advancedDictionary = try XCTUnwrap(advanced.dictionaryValue() as? [String: Any])
        for component in [spacer(knobs: [widthKey: 12], advanced: advancedDictionary),
                          spacer(knobs: [:], advanced: advancedDictionary)] {
            let expected = try XCTUnwrap(component.advancedConfiguration.backgroundColor)
            XCTAssertEqual(expected.usingColorSpace(.sRGB)?.redComponent, 1)
            XCTAssertEqual(component.statusBarBackgroundColor, expected)
        }
        XCTAssertNil(spacer(knobs: [widthKey: 12]).statusBarBackgroundColor)
    }

    // MARK: - What the setup UI shows

    func testTheExemplar() {
        let exemplar = spacer(knobs: [:]).statusBarComponentExemplar(withBackgroundColor: .black,
                                                                     textColor: .white)
        XCTAssertEqual(exemplar as? String, "╠══╣")
    }

    func testTheDescriptions() {
        let component = spacer(knobs: [:])
        XCTAssertEqual(component.statusBarComponentShortDescription(), "Fixed-size Spacer")
        XCTAssertEqual(component.statusBarComponentDetailedDescription(), "Adds a fixed amount of space")
    }

    // Color, then width, then priority, with the width's default an integer 5
    // and the priority's the class's default priority.
    func testTheKnobs() throws {
        let knobs = spacer(knobs: [:]).statusBarComponentKnobs()
        XCTAssertEqual(knobs.map(\.key), [backgroundColorKey, widthKey, priorityKey])
        XCTAssertEqual(knobs.map(\.labelText), ["Color", "Width", "Priority:"])
        XCTAssertEqual(knobs.map(\.type), [.color, .double, .double])
        XCTAssertEqual(knobs.map(\.placeholder), [nil, nil, ""])

        XCTAssertNil(knobs[0].value)
        XCTAssertEqual(knobs[1].value as? Double, 5)
        XCTAssertEqual(isFloatingPoint(knobs[1].value), false)
        XCTAssertEqual(knobs[2].value as? Double, 5)
        XCTAssertEqual(isFloatingPoint(knobs[2].value), true)
    }

    // The base class's defaults with a width of 5 added. These are what a new
    // spacer saves in the profile, where an integer and a floating-point
    // number are written differently.
    func testTheDefaultKnobs() throws {
        let defaults = iTermStatusBarFixedSpacerComponent.statusBarComponentDefaultKnobs()
        XCTAssertEqual(Set(defaults.keys.compactMap { $0 as? String }),
                       [compressionResistanceKey, priorityKey, widthKey])
        XCTAssertEqual(defaults[widthKey] as? Double, 5)
        XCTAssertEqual(isFloatingPoint(defaults[widthKey]), false)
        XCTAssertEqual(defaults[priorityKey] as? Double, 5)
        XCTAssertEqual(isFloatingPoint(defaults[priorityKey]), true)
        XCTAssertEqual(defaults[compressionResistanceKey] as? Double, 1)
        XCTAssertEqual(isFloatingPoint(defaults[compressionResistanceKey]), false)

        let factory = iTermStatusBarBuiltInComponentFactory(with: iTermStatusBarFixedSpacerComponent.self)
        XCTAssertEqual(factory.defaultKnobs() as NSDictionary, defaults as NSDictionary)
    }
}
