//
//  iTermStatusBarSpringComponentTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarSpringComponent, the status bar
//  component that stretches to fill free space (“Spring” in a tightly packed
//  layout, “Empty Space” in a stable one). Its class name is saved in
//  profiles (a status bar layout names each component's class), so the tests
//  load it by that name as well as making it directly. They pin the
//  initializer, the texts shown in the setup UI for each layout algorithm,
//  the view and its color, how the view is sized, the widths, the knobs and
//  their defaults, and the spring constant read from the knob values. The
//  factory method, which only Objective-C calls, is tested in
//  iTermStatusBarSpringComponentObjCTests.m.
//

import XCTest
@testable import iTerm2SharedARC

// A spring whose minimum width is not zero, to show which width the view is
// made with.
private final class SpringTestWiderSubclass: iTermStatusBarSpringComponent {
    override func statusBarComponentMinimumWidth() -> CGFloat {
        return 40
    }
}

final class iTermStatusBarSpringComponentTests: XCTestCase {
    private let unitClassName = "iTermStatusBarSpringComponent"
    private let springConstantKey = "iTermStatusBarSpringComponentSpringConstantKey"
    private let sizeMultipleKey = "iTermStatusBarSpringComponentSizeMultipleKey"
    private let backgroundColorKey = "shared background color"
    private let priorityKey = "base: priority"
    private let compressionResistanceKey = "base: compression resistance"

    // The layout algorithm values a profile saves under "algorithm".
    private let stable = 0
    private let tightlyPacked = 1

    private func spring(knobs: [String: Any]? = [:],
                        algorithm: Int? = nil,
                        layoutBackgroundColor: NSColor? = nil) throws -> iTermStatusBarSpringComponent {
        var configuration: [iTermStatusBarComponentConfigurationKey: Any] = [:]
        if let knobs {
            configuration[.knobValues] = knobs
        }
        if algorithm != nil || layoutBackgroundColor != nil {
            let advanced = iTermStatusBarAdvancedConfiguration()
            advanced.backgroundColor = layoutBackgroundColor
            var dictionary = try XCTUnwrap(advanced.dictionaryValue() as? [String: Any])
            if let algorithm {
                dictionary["algorithm"] = algorithm
            }
            configuration[.layoutAdvancedConfigurationDictionaryValue] = dictionary
        }
        return iTermStatusBarSpringComponent(configuration: configuration, scope: nil)
    }

    private func springConstant(_ knobs: [String: Any]?, algorithm: Int) throws -> CGFloat {
        return try spring(knobs: knobs, algorithm: algorithm).statusBarComponentSpringConstant()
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
        XCTAssertTrue(found == iTermStatusBarSpringComponent.self)
        XCTAssertEqual(NSStringFromClass(iTermStatusBarSpringComponent.self), unitClassName)
        XCTAssertTrue(class_getSuperclass(found) == iTermStatusBarBaseComponent.self)
        let checked: AnyClass = try XCTUnwrap(StatusBarComponentClass.named(unitClassName))
        XCTAssertTrue(checked == iTermStatusBarSpringComponent.self)
    }

    func testTheIdentifierNamesTheClass() throws {
        XCTAssertEqual(try spring().statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarSpringComponent")
    }

    // The base class's description names the class.
    func testTheDescriptionNamesTheClass() throws {
        let description = try spring().description
        XCTAssertTrue(description.hasPrefix("<iTermStatusBarSpringComponent: 0x"), description)
        XCTAssertTrue(description.hasSuffix(" priority=5>"), description)
    }

    // Dragging a component in the status bar setup archives its factory,
    // which saves the class name and finds the class by that name when
    // unarchived.
    func testTheFactoryArchiveFindsItByName() throws {
        let factory = iTermStatusBarBuiltInComponentFactory(with: iTermStatusBarSpringComponent.self)
        let data = try NSKeyedArchiver.archivedData(withRootObject: factory, requiringSecureCoding: true)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        XCTAssertTrue(objects.contains { ($0 as? String) == unitClassName })

        let decoded = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(ofClass: iTermStatusBarBuiltInComponentFactory.self,
                                                                       from: data))
        XCTAssertEqual(decoded.componentDescription(), unitClassName)
        let component = decoded.newComponent(withKnobs: [sizeMultipleKey: 3], layoutAlgorithm: .stable, scope: nil)
        XCTAssertTrue(component is iTermStatusBarSpringComponent)
    }

    // A profile's status bar layout names the class and gives its knobs; the
    // layout writes the same name back.
    func testALayoutLoadsItByNameAndSavesTheName() throws {
        let saved: [String: Any] = [
            "components": [["class": unitClassName,
                            "configuration": ["knobs": [sizeMultipleKey: 3]]]]
        ]
        let layout = iTermStatusBarLayout(dictionary: saved, scope: nil)
        XCTAssertEqual(layout.components.count, 1)
        XCTAssertTrue(layout.components.first is iTermStatusBarSpringComponent)

        let components = try XCTUnwrap(layout.dictionaryValue()["components"] as? [[String: Any]])
        XCTAssertEqual(components.first?["class"] as? String, unitClassName)
    }

    // The component is archived under its class name, and unarchiving it
    // gives a spring with the same configuration.
    func testAKeyedArchiveRoundTrip() throws {
        let data = try NSKeyedArchiver.archivedData(withRootObject: spring(knobs: [sizeMultipleKey: 3]),
                                                    requiringSecureCoding: false)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        let classNames = objects.compactMap { ($0 as? [String: Any])?["$classname"] as? String }
        XCTAssertTrue(classNames.contains(unitClassName), "\(classNames)")

        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
        let component = try XCTUnwrap(decoded as? iTermStatusBarSpringComponent)
        XCTAssertEqual(component.statusBarComponentSpringConstant(), 3)
    }

    // MARK: - Making one

    // The initializer keeps the scope and the configuration it is given.
    func testTheInitializerKeepsTheScopeAndTheConfiguration() throws {
        let scope = iTermVariableScope()
        let component = iTermStatusBarSpringComponent(configuration: [.knobValues: [sizeMultipleKey: 3]],
                                                      scope: scope)
        XCTAssertTrue(component.scope === scope)
        let knobs = try XCTUnwrap(component.configuration[.knobValues] as? [String: Any])
        XCTAssertEqual(knobs[sizeMultipleKey] as? Int, 3)
    }

    // MARK: - What the setup UI shows

    func testTheExemplar() throws {
        let stableExemplar = try spring(algorithm: stable).statusBarComponentExemplar(withBackgroundColor: .black,
                                                                                       textColor: .white)
        XCTAssertEqual(stableExemplar as? String, "       ")
        let packedExemplar = try spring(algorithm: tightlyPacked).statusBarComponentExemplar(withBackgroundColor: .black,
                                                                                              textColor: .white)
        XCTAssertEqual(packedExemplar as? String, "║〜〜║")
    }

    func testTheShortDescription() throws {
        XCTAssertEqual(try spring(algorithm: stable).statusBarComponentShortDescription(), "Empty Space")
        XCTAssertEqual(try spring(algorithm: tightlyPacked).statusBarComponentShortDescription(), "Spring")
    }

    func testTheDetailedDescription() throws {
        XCTAssertEqual(try spring(algorithm: stable).statusBarComponentDetailedDescription(),
                       "Empty space that draws only a background color.")
        XCTAssertEqual(try spring(algorithm: tightlyPacked).statusBarComponentDetailedDescription(),
                       "Pushes items apart. Use one spring to right-align status bar elements that follow it. Use two to center those in between.")
    }

    // MARK: - The view

    // The view is made once, at the minimum width and zero height, and has a
    // layer.
    func testTheViewIsMadeOnceAtTheMinimumWidthWithALayer() throws {
        let component = try spring()
        let view = component.statusBarComponentView()
        XCTAssertEqual(view.frame, NSRect(x: 0, y: 0, width: 0, height: 0))
        XCTAssertTrue(view.wantsLayer)
        XCTAssertTrue(component.statusBarComponentView() === view)
    }

    // The view's width is the minimum width as the object answers it, which
    // a subclass may change.
    func testTheViewIsSizedByTheMinimumWidthMethod() {
        let component = SpringTestWiderSubclass(configuration: [.knobValues: [String: Any]()], scope: nil)
        XCTAssertEqual(component.statusBarComponentView().frame, NSRect(x: 0, y: 0, width: 40, height: 0))
    }

    // The component's own color knob fills the view, even when the layout
    // has a background color.
    func testTheViewIsFilledWithTheColorKnob() throws {
        let knobColor = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
        let layoutColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let component = try spring(knobs: [backgroundColorKey: knobColor.dictionaryValue],
                                   layoutBackgroundColor: layoutColor)
        let expected = try XCTUnwrap((knobColor.dictionaryValue as NSDictionary).colorValue())
        XCTAssertEqual(component.statusBarComponentView().layer?.backgroundColor, expected.cgColor)
    }

    // Without a color knob the layout's background color fills the view, and
    // without that the view has no background color. A configuration with no
    // knob values at all, as the tmux status bar makes, is the same.
    func testTheViewFallsBackToTheLayoutsBackgroundColor() throws {
        let layoutColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        for knobs in [[sizeMultipleKey: 2], nil] as [[String: Any]?] {
            let component = try spring(knobs: knobs, layoutBackgroundColor: layoutColor)
            let expected = try XCTUnwrap(component.statusBarBackgroundColor)
            XCTAssertEqual(expected.usingColorSpace(.sRGB)?.redComponent, 1)
            let layer = try XCTUnwrap(component.statusBarComponentView().layer)
            XCTAssertEqual(layer.backgroundColor, expected.cgColor)

            let plain = try spring(knobs: knobs)
            XCTAssertNil(plain.statusBarComponentView().layer?.backgroundColor)
        }
    }

    // A color knob with too few components is read as opaque black, which
    // wins over the layout's color.
    func testAnEmptyColorKnobIsBlack() throws {
        let layoutColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let component = try spring(knobs: [backgroundColorKey: [String: Any]()],
                                   layoutBackgroundColor: layoutColor)
        let expected = NSColor(calibratedRed: 0, green: 0, blue: 0, alpha: 1)
        XCTAssertEqual(component.statusBarComponentView().layer?.backgroundColor, expected.cgColor)
    }

    // MARK: - Sizing the view

    // The view keeps its origin, takes the width it is given, and takes the
    // height of its superview.
    func testSizingTheViewTakesTheWidthAndTheSuperviewsHeight() throws {
        let superview = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 22))
        let view = NSView(frame: NSRect(x: 3, y: 4, width: 10, height: 5))
        superview.addSubview(view)
        try spring().statusBarComponentSizeView(view, toFitWidth: 57)
        XCTAssertEqual(view.frame, NSRect(x: 3, y: 4, width: 57, height: 22))
    }

    // A view with no superview gets a height of zero.
    func testSizingAViewWithoutASuperviewGivesItNoHeight() throws {
        let view = NSView(frame: NSRect(x: 3, y: 4, width: 10, height: 5))
        try spring().statusBarComponentSizeView(view, toFitWidth: 57)
        XCTAssertEqual(view.frame, NSRect(x: 3, y: 4, width: 57, height: 0))
    }

    // MARK: - Widths and stretching

    func testTheMinimumWidthIsZero() throws {
        XCTAssertEqual(try spring().statusBarComponentMinimumWidth(), 0)
    }

    func testThePreferredWidthIsInfinite() throws {
        XCTAssertEqual(try spring().statusBarComponentPreferredWidth(), .infinity)
    }

    func testItCanStretch() throws {
        XCTAssertTrue(try spring().statusBarComponentCanStretch())
    }

    func testItHasNoMargins() throws {
        XCTAssertFalse(try spring().statusBarComponentHasMargins())
    }

    // MARK: - Knobs

    // In a tightly packed layout: the compression resistance, whose default
    // is the floating-point 0.01, then the color.
    func testTheKnobsInATightlyPackedLayout() throws {
        let knobs = try spring(algorithm: tightlyPacked).statusBarComponentKnobs()
        XCTAssertEqual(knobs.map(\.key), [springConstantKey, backgroundColorKey])
        XCTAssertEqual(knobs.map(\.labelText), ["Compression Resistance:", "Color"])
        XCTAssertEqual(knobs.map(\.type), [.double, .color])
        XCTAssertEqual(knobs.map(\.placeholder), ["", nil])
        XCTAssertEqual(knobs[0].value as? Double, 0.01)
        XCTAssertEqual(isFloatingPoint(knobs[0].value), true)
        XCTAssertNil(knobs[1].value)
    }

    // In a stable layout: the size multiple, whose default is the integer 1,
    // then the color.
    func testTheKnobsInAStableLayout() throws {
        let knobs = try spring(algorithm: stable).statusBarComponentKnobs()
        XCTAssertEqual(knobs.map(\.key), [sizeMultipleKey, backgroundColorKey])
        XCTAssertEqual(knobs.map(\.labelText), ["Size Multiple:", "Color"])
        XCTAssertEqual(knobs.map(\.type), [.double, .color])
        XCTAssertEqual(knobs.map(\.placeholder), ["", nil])
        XCTAssertEqual(knobs[0].value as? Double, 1)
        XCTAssertEqual(isFloatingPoint(knobs[0].value), false)
        XCTAssertNil(knobs[1].value)
    }

    // The base class's defaults with the compression resistance (the
    // floating-point 0.01) and the size multiple (the integer 1) added. These
    // are what a new spring saves in the profile, where an integer and a
    // floating-point number are written differently.
    func testTheDefaultKnobs() throws {
        let defaults = iTermStatusBarSpringComponent.statusBarComponentDefaultKnobs()
        XCTAssertEqual(Set(defaults.keys.compactMap { $0 as? String }),
                       [compressionResistanceKey, priorityKey, springConstantKey, sizeMultipleKey])
        XCTAssertEqual(defaults[springConstantKey] as? Double, 0.01)
        XCTAssertEqual(isFloatingPoint(defaults[springConstantKey]), true)
        XCTAssertEqual(defaults[sizeMultipleKey] as? Double, 1)
        XCTAssertEqual(isFloatingPoint(defaults[sizeMultipleKey]), false)
        XCTAssertEqual(defaults[priorityKey] as? Double, 5)
        XCTAssertEqual(isFloatingPoint(defaults[priorityKey]), true)
        XCTAssertEqual(defaults[compressionResistanceKey] as? Double, 1)
        XCTAssertEqual(isFloatingPoint(defaults[compressionResistanceKey]), false)

        let factory = iTermStatusBarBuiltInComponentFactory(with: iTermStatusBarSpringComponent.self)
        XCTAssertEqual(factory.defaultKnobs() as NSDictionary, defaults as NSDictionary)
    }

    // MARK: - The spring constant

    // A tightly packed layout reads the compression resistance knob.
    func testTheSpringConstantInATightlyPackedLayoutIsTheCompressionResistance() throws {
        XCTAssertEqual(try springConstant([springConstantKey: 3, sizeMultipleKey: 7], algorithm: tightlyPacked), 3)
        XCTAssertEqual(try springConstant([springConstantKey: 2.5], algorithm: tightlyPacked), 2.5)
    }

    // A stable layout reads the size multiple knob.
    func testTheSpringConstantInAStableLayoutIsTheSizeMultiple() throws {
        XCTAssertEqual(try springConstant([springConstantKey: 3, sizeMultipleKey: 7], algorithm: stable), 7)
        XCTAssertEqual(try springConstant([sizeMultipleKey: 2.5], algorithm: stable), 2.5)
    }

    // Without the knob the layout reads, the spring constant is 1, also with
    // no knob values at all.
    func testTheSpringConstantIsOneWithoutItsKnob() throws {
        XCTAssertEqual(try springConstant([sizeMultipleKey: 7], algorithm: tightlyPacked), 1)
        XCTAssertEqual(try springConstant([springConstantKey: 3], algorithm: stable), 1)
        XCTAssertEqual(try springConstant(nil, algorithm: tightlyPacked), 1)
        XCTAssertEqual(try springConstant(nil, algorithm: stable), 1)
    }

    // Values below a hundredth, and not a number, give a hundredth. Infinity
    // is kept.
    func testTheSpringConstantIsAtLeastAHundredth() throws {
        XCTAssertEqual(try springConstant([sizeMultipleKey: 0], algorithm: stable), 0.01)
        XCTAssertEqual(try springConstant([sizeMultipleKey: -5], algorithm: stable), 0.01)
        XCTAssertEqual(try springConstant([sizeMultipleKey: 0.005], algorithm: stable), 0.01)
        XCTAssertEqual(try springConstant([springConstantKey: Double.nan], algorithm: tightlyPacked), 0.01)
        XCTAssertEqual(try springConstant([springConstantKey: Double.infinity], algorithm: tightlyPacked), .infinity)
    }

    // The knob value is read with -doubleValue, which a string answers too: a
    // leading number is read, and text that is not a number gives zero, which
    // becomes a hundredth.
    func testTheSpringConstantIsReadFromAString() throws {
        XCTAssertEqual(try springConstant([sizeMultipleKey: "2.5"], algorithm: stable), 2.5)
        XCTAssertEqual(try springConstant([springConstantKey: "4x"], algorithm: tightlyPacked), 4)
        XCTAssertEqual(try springConstant([sizeMultipleKey: "abc"], algorithm: stable), 0.01)
    }

    // A layout algorithm value the app does not know reads no knob, which
    // gives 1.
    func testAnUnknownLayoutAlgorithmGivesASpringConstantOfOne() throws {
        XCTAssertEqual(try springConstant([springConstantKey: 3, sizeMultipleKey: 7], algorithm: 7), 1)
    }
}
