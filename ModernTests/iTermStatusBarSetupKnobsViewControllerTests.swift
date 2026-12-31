//
//  iTermStatusBarSetupKnobsViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarSetupKnobsViewController, the
//  view controller of the status bar setup's Configure Component sheet. It
//  makes one child view controller for each of a component's knobs, lines
//  the children's controls up in one column, and writes the edited values
//  back to the knobs and the component.
//

import XCTest
@testable import iTerm2SharedARC

// A component whose knobs the test chooses, and which records the knob
// values it is given instead of applying them.
private final class KnobsTestComponent: iTermStatusBarBaseComponent {
    var testKnobs: [iTermStatusBarComponentKnob] = []
    var setKnobValues: [[AnyHashable: Any]] = []

    override func statusBarComponentKnobs() -> [iTermStatusBarComponentKnob] {
        return testKnobs
    }

    override func statusBarComponentSetKnobValues(_ knobValues: [AnyHashable: Any]) {
        setKnobValues.append(knobValues)
    }
}

final class iTermStatusBarSetupKnobsViewControllerTests: XCTestCase {
    private let margin: CGFloat = 5
    private let spacing: CGFloat = 5
    private let minimumWidth: CGFloat = 150

    private func knob(_ key: String,
                      _ type: iTermStatusBarComponentKnobType,
                      label: String? = "Label:",
                      placeholder: String? = nil,
                      value: Any? = nil) -> iTermStatusBarComponentKnob {
        return iTermStatusBarComponentKnob(labelText: label,
                                           type: type,
                                           placeholder: placeholder,
                                           defaultValue: value,
                                           key: key)
    }

    private func component(_ knobs: [iTermStatusBarComponentKnob],
                           saved: [String: Any] = [:]) -> KnobsTestComponent {
        let component = KnobsTestComponent(configuration: [.knobValues: saved], scope: nil)
        component.testKnobs = knobs
        return component
    }

    private func controller(_ component: KnobsTestComponent,
                            profileType: ProfileType = .terminal) -> iTermStatusBarSetupKnobsViewController {
        return iTermStatusBarSetupKnobsViewController(component: component, profileType: profileType)
    }

    private func knobControllers(_ controller: NSViewController) throws -> [NSViewController & iTermStatusBarKnobViewController] {
        return try controller.children.map {
            try XCTUnwrap($0 as? NSViewController & iTermStatusBarKnobViewController)
        }
    }

    private func className(_ object: AnyObject) -> String {
        return NSStringFromClass(type(of: object))
    }

    // MARK: - Making the knobs

    // The knobs are the component's, last first.
    func testKnobsAreTheComponentsKnobsInReverseOrder() {
        let a = knob("a", .text)
        let b = knob("b", .double)
        let c = knob("c", .checkbox)
        let controller = controller(component([a, b, c]))
        XCTAssertEqual(controller.knobs.map(\.key), ["c", "b", "a"])
        XCTAssertTrue(controller.knobs[0] === c)
        XCTAssertTrue(controller.knobs[2] === a)
    }

    // A value saved in the component's configuration replaces the knob's
    // default. A knob with no saved value keeps its default, and a saved
    // value whose knob the component no longer has is ignored.
    func testSavedValuesReplaceDefaults() {
        let a = knob("a", .text, value: "default a")
        let b = knob("b", .text, value: "default b")
        let controller = controller(component([a, b], saved: ["b": "saved b", "gone": "x"]))
        XCTAssertEqual(a.value as? String, "default a")
        XCTAssertEqual(b.value as? String, "saved b")
        XCTAssertEqual(controller.knobValues as NSDictionary,
                       ["a": "default a", "b": "saved b"] as NSDictionary)
    }

    // Each knob type gets its own kind of control, in the order of the knobs.
    func testChildControllerForEachKnobType() throws {
        let knobs = [knob("checkbox", .checkbox),
                     knob("text", .text),
                     knob("double", .double),
                     knob("color", .color),
                     knob("action", .action),
                     knob("invocation", .invocation),
                     knob("font", .font)]
        let controller = controller(component(knobs), profileType: .browser)
        let children = controller.children
        XCTAssertEqual(children.map { className($0) },
                       ["iTermStatusBarKnobFontViewController",
                        "iTermStatusBarKnobTextViewController",
                        "iTermStatusBarKnobActionViewController",
                        "iTermStatusBarKnobColorViewController",
                        "iTermStatusBarKnobNumericViewController",
                        "iTermStatusBarKnobTextViewController",
                        "iTermStatusBarKnobCheckboxViewController"])

        // The action knob's control is made for the setup's profile type.
        let action = try XCTUnwrap(children[2] as? iTermStatusBarKnobActionViewController)
        XCTAssertEqual(action.profileType, .browser)

        // An invocation knob's text field suggests function calls; a plain
        // text knob's does not.
        let invocation = try XCTUnwrap(children[1] as? iTermStatusBarKnobTextViewController)
        let invocationDelegate = try XCTUnwrap(invocation.textField?.delegate)
        XCTAssertEqual(className(invocationDelegate as AnyObject), "iTermFunctionCallTextFieldDelegate")
        let text = try XCTUnwrap(children[5] as? iTermStatusBarKnobTextViewController)
        XCTAssertNotEqual(text.textField?.delegate.map { className($0 as AnyObject) },
                          "iTermFunctionCallTextFieldDelegate")
    }

    // Each control shows its knob's label, placeholder and value.
    func testChildControllersShowLabelPlaceholderAndValue() throws {
        let name = knob("name", .text, label: "Name:", placeholder: "Your name", value: "Ada")
        let count = knob("count", .double, label: "Count:", value: NSNumber(value: 3))
        let controller = controller(component([name, count]))
        let children = controller.children

        let countControl = try XCTUnwrap(children[0] as? iTermStatusBarKnobNumericViewController)
        XCTAssertEqual(countControl.label?.stringValue, "Count:")
        XCTAssertEqual((countControl.value() as? NSNumber)?.doubleValue, 3)

        let nameControl = try XCTUnwrap(children[1] as? iTermStatusBarKnobTextViewController)
        XCTAssertEqual(nameControl.label?.stringValue, "Name:")
        XCTAssertEqual(nameControl.textField?.placeholderString, "Your name")
        XCTAssertEqual(nameControl.value() as? String, "Ada")
    }

    // A knob with no placeholder gives its control an empty one.
    func testKnobWithoutPlaceholderGivesEmptyPlaceholder() throws {
        let controller = controller(component([knob("name", .text, placeholder: nil, value: "x")]))
        let control = try XCTUnwrap(controller.children.first as? iTermStatusBarKnobTextViewController)
        XCTAssertEqual(control.textField?.placeholderString ?? "", "")
        XCTAssertEqual(control.value() as? String, "x")
    }

    // A knob with a help URL gives its control a help button; a knob
    // without one gives none.
    func testHelpURLGivesTheControlAHelpButton() throws {
        let withHelp = knob("help", .text, value: "")
        withHelp.helpURL = try XCTUnwrap(URL(string: "https://example.com/help"))
        let withoutHelp = knob("plain", .text, value: "")
        let controller = controller(component([withHelp, withoutHelp]))
        func helpButtons(_ child: NSViewController) -> [NSButton] {
            return child.view.subviews.compactMap { $0 as? NSButton }.filter { $0.bezelStyle == .helpButton }
        }
        XCTAssertEqual(helpButtons(controller.children[0]).count, 0)
        XCTAssertEqual(helpButtons(controller.children[1]).count, 1)
    }

    // MARK: - Size and layout

    // The width fits the widest control after the controls are lined up at
    // the largest control offset, plus a margin on each side, and is at
    // least 150 points. The height is the controls' heights with 5 points
    // between controls and a margin above and below.
    func testPreferredContentSize() throws {
        let knobs = [knob("count", .double, label: "A rather long label for a number:", value: NSNumber(value: 1)),
                     knob("flag", .checkbox, label: "Flag", value: NSNumber(value: true)),
                     knob("name", .text, label: "Name:", value: "x")]
        let controller = controller(component(knobs))
        let children = try knobControllers(controller)
        XCTAssertEqual(children.count, 3)
        let maxOffset = children.map { $0.controlOffset() }.max() ?? 0
        let maxControlWidth = children.map { $0.view.frame.width - $0.controlOffset() }.max() ?? 0
        let expectedWidth = max(minimumWidth, maxOffset + maxControlWidth + 2 * margin)
        let expectedHeight = 2 * margin + children.map { $0.view.frame.height }.reduce(0, +) + 2 * spacing
        XCTAssertGreaterThan(expectedWidth, minimumWidth)
        XCTAssertEqual(controller.preferredContentSize, NSSize(width: expectedWidth, height: expectedHeight))
    }

    // A component without knobs gets the smallest size: 150 points wide and
    // the two margins high.
    func testPreferredContentSizeWithoutKnobs() {
        let controller = controller(component([]))
        XCTAssertEqual(controller.preferredContentSize, NSSize(width: 150, height: 10))
        XCTAssertTrue(controller.children.isEmpty)
    }

    // A narrow control still gets the 150 point minimum width.
    func testPreferredContentSizeHasMinimumWidth() throws {
        let controller = controller(component([knob("flag", .checkbox, label: "F", value: NSNumber(value: false))]))
        let child = try XCTUnwrap(try knobControllers(controller).first)
        XCTAssertLessThan(child.view.frame.width + 2 * margin, minimumWidth)
        XCTAssertEqual(controller.preferredContentSize,
                       NSSize(width: minimumWidth, height: child.view.frame.height + 2 * margin))
    }

    // The view is made at the preferred size.
    func testViewIsMadeAtThePreferredSize() {
        let controller = controller(component([knob("count", .double, value: NSNumber(value: 1)),
                                               knob("name", .text, value: "x")]))
        let size = controller.preferredContentSize
        XCTAssertEqual(controller.view.frame, NSRect(x: 0, y: 0, width: size.width, height: size.height))
    }

    // Loading the view adds each control's view to it, in the order of the
    // knobs.
    func testLoadingTheViewAddsTheControlsViews() {
        let controller = controller(component([knob("count", .double, value: NSNumber(value: 1)),
                                               knob("flag", .checkbox, value: NSNumber(value: true)),
                                               knob("name", .text, value: "x")]))
        let view = controller.view
        XCTAssertEqual(view.subviews.count, 3)
        for (subview, child) in zip(view.subviews, controller.children) {
            XCTAssertTrue(subview === child.view)
        }
    }

    // The controls are stacked from the bottom, 5 points from the edge and
    // 5 points apart, and moved right so that their controls line up at the
    // largest control offset, plus the margin.
    func testControlsAreLinedUp() throws {
        let controller = controller(component([knob("count", .double, label: "A rather long label for a number:", value: NSNumber(value: 1)),
                                               knob("flag", .checkbox, value: NSNumber(value: true)),
                                               knob("name", .text, label: "Name:", value: "x")]))
        let children = try knobControllers(controller)
        let sizesBefore = children.map { $0.view.frame.size }
        _ = controller.view
        let maxOffset = children.map { $0.controlOffset() }.max() ?? 0
        XCTAssertGreaterThan(maxOffset, 0)
        var y = margin
        for (child, size) in zip(children, sizesBefore) {
            XCTAssertEqual(child.view.frame,
                           NSRect(x: maxOffset - child.controlOffset() + margin,
                                  y: y,
                                  width: size.width,
                                  height: size.height))
            y += size.height + spacing
        }
        // The number control, whose long label gives it the largest offset,
        // sits at the margin, and the checkbox, whose offset is zero, is
        // moved right by the largest offset.
        XCTAssertEqual(children[2].view.frame.minX, margin)
        XCTAssertEqual(children[1].controlOffset(), 0)
        XCTAssertEqual(children[1].view.frame.minX, maxOffset + margin)
    }

    // MARK: - Committing

    // Committing writes each control's value to its knob and gives the
    // component the knobs' values.
    func testCommitWritesControlValuesToKnobsAndComponent() throws {
        let count = knob("count", .double, value: NSNumber(value: 1))
        let name = knob("name", .text, value: "old")
        let component = component([count, name])
        let controller = controller(component)
        let children = try knobControllers(controller)
        children[0].setValue("new")
        children[1].setValue(NSNumber(value: 7))
        XCTAssertEqual(name.value as? String, "old")

        controller.commit()

        XCTAssertEqual(name.value as? String, "new")
        XCTAssertEqual((count.value as? NSNumber)?.doubleValue, 7)
        XCTAssertEqual(component.setKnobValues.count, 1)
        XCTAssertEqual(component.setKnobValues.first as NSDictionary?,
                       ["count": NSNumber(value: 7), "name": "new"] as NSDictionary)
    }

    // MARK: - Knob values

    // The knob values map each knob's key to its value, leaving out knobs
    // whose value is nil.
    func testKnobValuesLeaveOutNilValues() {
        let controller = controller(component([knob("count", .double, value: NSNumber(value: 2)),
                                               knob("empty", .text, value: nil),
                                               knob("name", .text, value: "n")]))
        XCTAssertEqual(controller.knobValues as NSDictionary,
                       ["count": NSNumber(value: 2), "name": "n"] as NSDictionary)
        XCTAssertEqual(controller.knobs.count, 3)
    }

    // When two knobs share a key, the value of the one earlier in `knobs`,
    // which is later in the component's list, is kept.
    func testKnobValuesWithDuplicateKeys() {
        let first = knob("same", .text, value: "first")
        let second = knob("same", .text, value: "second")
        let controller = controller(component([first, second]))
        XCTAssertTrue(controller.knobs.last === first)
        XCTAssertEqual(controller.knobValues as NSDictionary, ["same": "second"] as NSDictionary)
    }

    // Key-value coding reaches the knobs and their values by name, as the
    // Configure Component sheet's tests do.
    func testKeyValueCoding() throws {
        let controller = controller(component([knob("a", .text, value: "1"), knob("b", .text, value: "2")]))
        let knobs = try XCTUnwrap(controller.value(forKey: "knobs") as? [iTermStatusBarComponentKnob])
        XCTAssertEqual(knobs.map(\.key), ["b", "a"])
        let values = try XCTUnwrap(controller.value(forKey: "knobValues") as? NSDictionary)
        XCTAssertEqual(values, ["a": "1", "b": "2"] as NSDictionary)
    }
}
