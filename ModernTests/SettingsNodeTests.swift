//
//  SettingsNodeTests.swift
//  ModernTests
//
//  Settings pages as data: building a tree, modifiers, walking it with each node's path and
//  effective conditions, and validation.
//

import XCTest
@testable import iTerm2SharedARC

private typealias FakeNodeContext = FakeSettingsConditionContext

final class SettingsNodeTests: XCTestCase {
    private let hdrCursor = SettingReference(ProfileKey<Bool>.hdrCursor)
    private let context = FakeNodeContext()

    private func cursorPage(onChange: @escaping (SettingsNodeContext) -> Void = { _ in }) -> [SettingsNode] {
        [
            .section("Cursor", [
                .row("Cursor boost:", .slider(.cursorBoost, range: 0...80)),
                .checkbox("Use HDR cursor when available", .hdrCursor)
                    .help("Brighter than the rest of the display.")
                    .hiddenFromActions()
                    .refinedBy([
                        .row("Brightness:", .slider(.hdrCursorBrightness, range: 0...16)),
                        .checkbox("Blink", .blinkingCursor).independent(),
                    ]),
                .popup(.cursorType, [
                    .item("Box", tag: 2),
                    .item("Vertical Bar", tag: 1),
                    .item("Underline", tag: 0),
                ])
                .refinedBy(when: .equals(2), [
                    .checkbox("Smooth blink", .cursorSmoothBlink),
                ])
                .onChange(onChange),
            ]),
        ]
    }

    private func visits(_ page: [SettingsNode]) -> [String: SettingsNodeVisit] {
        Dictionary(uniqueKeysWithValues: page.bindingVisits.map { ($0.node.binding!.identifier, $0) })
    }

    func testBindingVisitsListEachControl() {
        let names = cursorPage().bindingVisits.compactMap { $0.node.setting?.name }
        XCTAssertEqual(names, ["Cursor Boost", "HDR Cursor", "HDR Cursor Brightness", "Blinking Cursor",
                               "Cursor Type", "Cursor Smooth Blink"])
    }

    func testPathsAndTitles() {
        let page = cursorPage()
        XCTAssertEqual(page.bindingVisits.map { $0.path.map(\.string) }, [
            ["Cursor"],
            ["Cursor"],
            ["Cursor", "Use HDR cursor when available"],
            ["Cursor", "Use HDR cursor when available"],
            ["Cursor"],
            ["Cursor"],
        ])
        XCTAssertEqual(page.bindingVisits.map { $0.title?.string }, [
            "Cursor boost:", "Use HDR cursor when available", "Brightness:", "Blink", nil, "Smooth blink",
        ])
    }

    func testModifiersStayOnTheControlInARow() throws {
        let condition = SettingsCondition.state(SettingsStateID("SettingsNodeTests.state"))
        let page: [SettingsNode] = [
            .row("Lines:", [
                .textField(ProfileKey<Int>.scrollbackLines, range: 0...1_000_000)
                    .stepper()
                    .enabled(when: condition)
                    .xib("numScrollbackLines", label: "numScrollbackLinesLabel"),
                .label("lines"),
            ]),
        ]
        let visit = try XCTUnwrap(page.bindingVisits.first)
        XCTAssertEqual(page.bindingVisits.count, 1)
        XCTAssertEqual(visit.title?.string, "Lines:")
        XCTAssertEqual(visit.node.xibOutlet, "numScrollbackLines")
        XCTAssertEqual(visit.node.xibLabelOutlet, "numScrollbackLinesLabel")
        XCTAssertTrue(visit.node.hasStepper)
        XCTAssertNotNil(visit.enabledCondition)
        XCTAssertEqual(page.validate(), [])
    }

    func testRefinementsAreEnabledByTheRefinedCheckbox() throws {
        let all = visits(cursorPage())
        let brightness = try XCTUnwrap(all["profile:HDR Cursor Brightness"])
        XCTAssertEqual(brightness.refinedSetting, hdrCursor)
        let condition = try XCTUnwrap(brightness.enabledCondition)
        let values = FakeSettingsConditionContext()
        XCTAssertFalse(condition.evaluate(in: values))
        values.values[hdrCursor] = NSNumber(value: true)
        XCTAssertTrue(condition.evaluate(in: values))
        XCTAssertNil(brightness.enabledConditions.first?.reason, "A refinement's condition has no reason of its own")

        XCTAssertNil(all["profile:Blinking Cursor"]?.enabledCondition, "An independent refinement isn't disabled")
        XCTAssertNil(all["profile:HDR Cursor"]?.enabledCondition)
    }

    func testIndependentAppliesToNodesInside() throws {
        let page: [SettingsNode] = [
            .checkbox("HDR", .hdrCursor).refinedBy([
                .group([
                    .row("Brightness:", .slider(.hdrCursorBrightness, range: 0...16)),
                ]).independent(),
            ]),
        ]
        XCTAssertNil(visits(page)["profile:HDR Cursor Brightness"]?.enabledCondition)
    }

    func testRefinementWithACondition() throws {
        let smooth = try XCTUnwrap(visits(cursorPage())["profile:Cursor Smooth Blink"]?.enabledCondition)
        let values = FakeSettingsConditionContext()
        let cursorType = SettingReference(ProfileKey<Int>.cursorType)
        values.values[cursorType] = NSNumber(value: 1)
        XCTAssertFalse(smooth.evaluate(in: values))
        values.values[cursorType] = NSNumber(value: 2)
        XCTAssertTrue(smooth.evaluate(in: values))
    }

    func testInvertedCheckboxRefinements() throws {
        let page: [SettingsNode] = [
            .checkbox("Hide the bell", .silenceBell, inverted: true)
                .refinedBy([.checkbox("Blink", .blinkingCursor)]),
        ]
        let blink = try XCTUnwrap(page.bindingVisits.last?.enabledCondition)
        let values = FakeSettingsConditionContext()
        let silence = SettingReference(ProfileKey<Bool>.silenceBell)
        values.values[silence] = NSNumber(value: false)
        XCTAssertTrue(blink.evaluate(in: values), "An inverted checkbox is checked when its setting is off")
        values.values[silence] = NSNumber(value: true)
        XCTAssertFalse(blink.evaluate(in: values))
    }

    func testConditionsApplyToNodesInsideAndKeepTheirReasons() throws {
        let a = SettingsStateID("SettingsNodeTests.a")
        let b = SettingsStateID("SettingsNodeTests.b")
        let page: [SettingsNode] = [
            .terminalOnly([
                .section("Cursor", [
                    .checkbox("Blink", .blinkingCursor).enabled(when: .state(b), because: "Needs B"),
                ])
                .enabled(when: .state(a), because: "Needs A"),
            ]),
        ]
        let visit = try XCTUnwrap(page.bindingVisits.first)
        XCTAssertEqual(visit.enabledConditions.compactMap { $0.reason.map { String(localized: $0) } },
                       ["Needs A", "Needs B"])
        let values = FakeSettingsConditionContext()
        let enabled = try XCTUnwrap(visit.enabledCondition)
        XCTAssertFalse(enabled.evaluate(in: values))
        values.states = [a, b]
        XCTAssertTrue(enabled.evaluate(in: values))
        let visible = try XCTUnwrap(visit.visibleCondition)
        XCTAssertTrue(visible.evaluate(in: values))
        values.profileType = .browser
        XCTAssertFalse(visible.evaluate(in: values))
    }

    func testSyntheticBinding() throws {
        var stored = false
        let page: [SettingsNode] = [
            .checkbox("Open tmux windows as tabs", synthetic: "tmuxTabs",
                      get: { _ in stored }, set: { $0.set(NSNumber(value: $1), for: self.hdrCursor); stored = $1 }),
        ]
        let node = try XCTUnwrap(page.bindingVisits.first?.node)
        XCTAssertNil(node.setting)
        XCTAssertEqual(node.binding?.identifier, "tmuxTabs")
        guard case .synthetic(_, let get, let set)? = node.binding else {
            return XCTFail("Expected a synthetic binding")
        }
        set(context, true)
        XCTAssertEqual(get(context) as? Bool, true)
        XCTAssertEqual(context.values[hdrCursor] as? NSNumber, NSNumber(value: true), "Writes go through the context")
        XCTAssertTrue(page.editedSettings.isEmpty)
    }

    func testEditedSettingsIncludeVariantsPopoversAndCustomViews() {
        let alertsKey = SettingReference(ProfileKey<Bool>.silenceBell)
        let page: [SettingsNode] = [
            .colorWell(.ansi0Color).appearanceVariants(),
            .popover("Filter Alerts…", id: "filterAlerts", [
                .checkbox("Blink", .blinkingCursor),
            ]),
            .custom(id: "preview", edits: [alertsKey]) { _ in NSView() },
        ]
        XCTAssertEqual(page.editedSettings.map(\.name), [
            "Ansi 0 Color", "Ansi 0 Color (Light)", "Ansi 0 Color (Dark)", "Blinking Cursor", "Silence Bell",
        ])
        let blink = visits(page)["profile:Blinking Cursor"]
        XCTAssertEqual(blink?.path.map(\.string), ["Filter Alerts…"])
    }

    func testCallbacksGetAContext() throws {
        var changedWith: SettingsNodeContext?
        let popup = try XCTUnwrap(visits(cursorPage(onChange: { changedWith = $0 }))["profile:Cursor Type"])
        popup.node.onChange?(context)
        XCTAssertTrue(changedWith === context)

        var clicked = false
        var made = false
        let page: [SettingsNode] = [
            .label("Explanation"),
            .button("Edit…", id: "edit") { _ in clicked = true },
            .custom(id: "preview") { _ in
                made = true
                return NSView()
            },
        ]
        page.walk { visit in
            switch visit.node.kind {
            case .button(_, let action):
                action(context)
            case .custom(let make):
                _ = make(context)
            default:
                break
            }
        }
        XCTAssertTrue(clicked)
        XCTAssertTrue(made)
    }

    func testWillChangeCanRefuse() throws {
        let node = SettingsNode.checkbox("Blink", .blinkingCursor).willChange { _, value in (value as? Bool) != true }
        XCTAssertEqual(node.willChange?(context, true), false)
        XCTAssertEqual(node.willChange?(context, false), true)
    }

    func testLazyItemsAreNotBuiltByWalking() {
        var built = false
        let page: [SettingsNode] = [
            .popup(ProfileKey<Int>.characterEncoding, .lazy(rebuildOn: [NSLocale.currentLocaleDidChangeNotification]) { _ in
                built = true
                return [.item(verbatim: "UTF-8", tag: 4)]
            })
            .allowsUnlistedValue(),
        ]
        XCTAssertEqual(page.bindingVisits.count, 1)
        XCTAssertFalse(built)
        XCTAssertEqual(page.validate(), [])
    }

    func testControlRef() {
        let ref = ControlRef<NSButton>()
        let node = SettingsNode.checkbox("Blink", .blinkingCursor).ref(ref)
        let button = NSButton()
        node.controlRef?.setView(button)
        XCTAssertTrue(ref.control === button)
        node.controlRef?.setView(NSTextField())
        XCTAssertNil(ref.control, "A view of the wrong type isn't kept")
    }

    func testOnlyIf() {
        let shown: [SettingsNode] = [.only(if: true, [.checkbox("Blink", .blinkingCursor)])]
        let hidden: [SettingsNode] = [.only(if: false, [.checkbox("Blink", .blinkingCursor)])]
        XCTAssertEqual(shown.bindingVisits.count, 1)
        XCTAssertEqual(hidden.bindingVisits.count, 0)
    }

    func testValidation() {
        let page: [SettingsNode] = [
            .group([]).refinedBy([.checkbox("Blink", .blinkingCursor)]),
            .slider(.cursorBoost, range: 0...1).refinedBy([.checkbox("Blink", .blinkingCursor)]),
            .popup(.cursorType, [.item("Box", value: "box")]),
            .popup(.cursorType, [.item("Box", tag: 0)]).refinedBy(when: .equals("box"), []),
            .checkbox("Blink", .blinkingCursor).alphaAllowed().stepper().allowsUnlistedValue(),
            .row("Label:", .checkbox("Blink", .blinkingCursor)).hiddenFromActions(),
        ]
        let problems = page.validate()
        func expect(_ fragment: String) {
            XCTAssertTrue(problems.contains { $0.contains(fragment) }, "Missing problem: \(fragment) in \(problems)")
        }
        expect("refinedBy on a node that edits nothing")
        expect("refinedBy needs refinedBy(when:) or refinedBy(enabledWhen:) here")
        expect("a string item in a popup that stores tags")
        expect("refinedBy condition tests String, but the setting is Int")
        expect("alphaAllowed on something other than a color well")
        expect("stepper on something other than a numeric text field")
        expect("allowsUnlistedValue on something other than a popup")
        expect("hiddenFromActions belong on a control, not here")
        XCTAssertEqual(cursorPage().validate(), [])
    }

    func testMoreValidation() {
        var stored = false
        let page: [SettingsNode] = [
            .popup(.cursorType, [.item("Box", tag: 0)])
                .refinedBy(when: .equals(0), []),
            .popup(ProfileKey<String>.badgeText, [.item("Box", tag: 0)]),
            .checkbox("Synthetic", synthetic: "s", get: { _ in stored }, set: { stored = $1 })
                .refinedBy(when: .isOn, []),
            .group([]).excludedFromBulkCopy().onChange { _ in },
            .row("Label:", .checkbox("Blink", .blinkingCursor)).displayName("Other"),
            .checkbox("Blink", .blinkingCursor).updatesWhenEditingEnds(),
            .label("x").appearanceVariants(),
        ]
        let problems = page.validate()
        func expect(_ fragment: String) {
            XCTAssertTrue(problems.contains { $0.contains(fragment) }, "Missing problem: \(fragment) in \(problems)")
        }
        expect("a tag item in a popup that stores strings")
        expect("refinedBy(when:) needs a stored setting")
        expect("onChange, excludedFromBulkCopy belong on a control")
        expect("displayName belong on a control")
        expect("updatesWhenEditingEnds on something other than a text field")
        expect("appearanceVariants on something with no stored setting")
        XCTAssertFalse(problems.contains { $0.hasPrefix("Cursor Type") || $0.hasPrefix("profile:Cursor Type") },
                       "A matching refinedBy(when:) is fine: \(problems)")

        // Help, conditions and visibility may go on a row; conditions reach its controls.
        let state = SettingsStateID("SettingsNodeTests.row")
        let row: [SettingsNode] = [
            .row("Lines:", .textField(ProfileKey<Int>.scrollbackLines, range: 0...10))
                .help("Help on a row")
                .enabled(when: .state(state)),
        ]
        XCTAssertEqual(row.validate(), [])
        XCTAssertNotNil(row.bindingVisits.first?.enabledCondition)
    }

    func testIndependentIgnoresTheRefinedControlsOwnConditions() throws {
        // Like the menu bar item string: enabled when the item is forced on, even though the
        // checkbox it refines is disabled then.
        let forced = SettingsStateID("SettingsNodeTests.forced")
        let page: [SettingsNode] = [
            .checkbox("Show menu bar icon", .hdrCursor)
                .enabled(when: !.state(forced))
                .refinedBy([
                    .row("Title:", .textField(ProfileKey<String>.badgeText))
                        .independent()
                        .enabled(when: .state(forced) || .setting(ProfileKey<Bool>.hdrCursor, .isOn)),
                    .checkbox("Dependent", .blinkingCursor),
                ]),
        ]
        let all = visits(page)
        let title = try XCTUnwrap(all["profile:Badge Text"]?.enabledCondition)
        let dependent = try XCTUnwrap(all["profile:Blinking Cursor"]?.enabledCondition)
        let values = FakeSettingsConditionContext()
        values.states = [forced]
        XCTAssertTrue(title.evaluate(in: values), "Forced: the independent field is enabled")
        XCTAssertFalse(dependent.evaluate(in: values), "Forced: the refined checkbox is disabled, so this is too")
    }

    func testIndependentKeepsConditionsFromFurtherUpTheChain() throws {
        // A refines B refines C; C is independent of B, but not of A.
        let page: [SettingsNode] = [
            .checkbox("A", .hdrCursor).refinedBy([
                .checkbox("B", .blinkingCursor).refinedBy([
                    .checkbox("C", .cursorSmoothBlink).independent(),
                ]),
            ]),
        ]
        let c = try XCTUnwrap(visits(page)["profile:Cursor Smooth Blink"]?.enabledCondition)
        let values = FakeSettingsConditionContext()
        values.values[hdrCursor] = NSNumber(value: false)
        values.values[SettingReference(ProfileKey<Bool>.blinkingCursor)] = NSNumber(value: false)
        XCTAssertFalse(c.evaluate(in: values), "A is off, so C is disabled")
        values.values[hdrCursor] = NSNumber(value: true)
        XCTAssertTrue(c.evaluate(in: values), "A is on; B being off doesn't matter to C")
    }

    func testXibOutletsAndHooksOnNodesWithoutBindings() {
        let page: [SettingsNode] = [
            .label("Explanation").xib("explanationLabel").visible(when: .profileType(.terminal)),
            .section("Cursor", []).xib("cursorBox"),
            .custom(id: "statusBar", edits: [SettingReference(ProfileKey<[String: Any]>.statusBarLayout)]) { _ in NSView() }
                .onChange { _ in }
                .hasDefaultValue { _ in true },
            .textField(ProfileKey<Double>.cursorBoost, range: 0...1).range({ _ in 0...1 }, dependsOn: SettingsConditionDependencies()),
        ]
        XCTAssertEqual(page.validate().count, 1)
        XCTAssertTrue(page.validate().first?.contains("onClamp or range on something other than an integer text field") == true)
    }

    func testNestedRefinementsAndRowPaths() throws {
        let page: [SettingsNode] = [
            .row("Cursor:", .checkbox("HDR", .hdrCursor).refinedBy([
                .checkbox("Blink", .blinkingCursor).refinedBy([
                    .checkbox("Smooth", .cursorSmoothBlink),
                ]),
            ])),
        ]
        let all = visits(page)
        XCTAssertEqual(all["profile:Blinking Cursor"]?.path.map(\.string), ["HDR"])
        XCTAssertEqual(all["profile:Cursor Smooth Blink"]?.path.map(\.string), ["HDR", "Blink"])
        let smooth = try XCTUnwrap(all["profile:Cursor Smooth Blink"]?.enabledCondition)
        XCTAssertEqual(smooth.dependencies.settings,
                       [hdrCursor, SettingReference(ProfileKey<Bool>.blinkingCursor)])

        let untitled: [SettingsNode] = [
            .row("Shape:", .popup(.cursorType, [.item("Box", tag: 2)]).refinedBy(when: .equals(2), [
                .checkbox("Smooth", .cursorSmoothBlink),
            ])),
        ]
        XCTAssertEqual(visits(untitled)["profile:Cursor Smooth Blink"]?.path.map(\.string), ["Shape:"],
                       "A refined control with no title uses its row's label")
    }

    func testVisibleConditionsReachRefinementsAndSheets() throws {
        let page: [SettingsNode] = [
            .browserOnly([
                .checkbox("HDR", .hdrCursor).refinedBy([.checkbox("Blink", .blinkingCursor)]),
                .sheet("More…", id: "more", [.checkbox("Smooth", .cursorSmoothBlink)]),
            ]),
        ]
        let all = visits(page)
        let values = FakeSettingsConditionContext()
        XCTAssertEqual(all["profile:Blinking Cursor"]?.visibleCondition?.evaluate(in: values), false)
        XCTAssertEqual(all["profile:Cursor Smooth Blink"]?.path.map(\.string), ["More…"])
    }

    func testDynamicRangeEditsAndDefaults() throws {
        var limit = 10
        let margins = SettingReference(GlobalKey<Int>.terminalVMargin)
        var dependencies = SettingsConditionDependencies()
        dependencies.settings = [margins]
        let page: [SettingsNode] = [
            .textField(ProfileKey<Int>.scrollbackLines, range: 1...1)
                .range({ _ in 1...limit }, dependsOn: dependencies)
                .hasDefaultValue { _ in true },
            .button("Configure Status Bar…", id: "statusBar") { _ in }
                .edits([SettingReference(ProfileKey<[String: Any]>.statusBarLayout)])
                .excludedFromBulkCopy(),
            .checkbox("Blink", .blinkingCursor).excludedFromBulkCopy(),
            .checkbox("Blink again", .blinkingCursor),
        ]
        XCTAssertEqual(page.validate(), [])
        let field = try XCTUnwrap(page.bindingVisits.first?.node)
        XCTAssertEqual(field.dynamicIntegerRange?(context), 1...10)
        limit = 20
        XCTAssertEqual(field.dynamicIntegerRange?(context), 1...20)
        XCTAssertEqual(field.rangeDependencies.settings, [margins])
        XCTAssertEqual(field.hasDefaultValue?(context), true)
        XCTAssertEqual(page.editedSettings.map(\.name), ["Scrollback Lines", "Status Bar Layout", "Blinking Cursor"],
                       "Listed once each")
        XCTAssertEqual(page.bulkCopySettings.map(\.name), ["Scrollback Lines"])
    }
}
