//
//  SettingsConditionTests.swift
//  ModernTests
//
//  Conditions for when a Settings control is enabled or visible: evaluation, the dependencies a
//  condition reports, and named states.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsConditionTests: XCTestCase {
    func testEditingConditionsAndCustomReads() {
        let context = FakeSettingsConditionContext()
        XCTAssertFalse(SettingsCondition.editingCurrentSession.evaluate(in: context))
        context.isEditingCurrentSession = true
        context.isEditingTmuxSession = true
        XCTAssertTrue(SettingsCondition.editingCurrentSession.evaluate(in: context))
        XCTAssertTrue(SettingsCondition.editingTmuxSession.evaluate(in: context))
        XCTAssertEqual(SettingsCondition.editingCurrentSession.dependencies, SettingsConditionDependencies())

        let blink = SettingReference(ProfileKey<Bool>.blinkingCursor)
        let custom = SettingsCondition.custom(name: "reads blink", reads: [blink]) {
            ($0.value(of: blink) as? NSNumber)?.boolValue == true
        }
        XCTAssertEqual(custom.dependencies.settings, [blink])
        XCTAssertFalse(custom.evaluate(in: context))
        context.values[blink] = NSNumber(value: true)
        XCTAssertTrue(custom.evaluate(in: context))
        XCTAssertEqual((!SettingsCondition.editingCurrentSession).description, "not editing current session")
    }

    private let blinks = SettingReference(ProfileKey<Bool>.blinkingCursor)
    private let fakeState = SettingsStateID("SettingsConditionTests.fake")

    func testBoolSetting() {
        let context = FakeSettingsConditionContext()
        let condition = SettingsCondition.setting(ProfileKey<Bool>.blinkingCursor, .isOn)
        XCTAssertFalse(condition.evaluate(in: context), "Unset is off")
        context.values[blinks] = NSNumber(value: true)
        XCTAssertTrue(condition.evaluate(in: context))
        context.values[blinks] = NSNumber(value: false)
        XCTAssertFalse(condition.evaluate(in: context))
    }

    func testIntSettingWithStoredNumber() {
        let key = GlobalKey<Int>.tabViewType
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(key)] = NSNumber(value: 2)
        XCTAssertTrue(SettingsCondition.setting(key, .equals(2)).evaluate(in: context))
        XCTAssertFalse(SettingsCondition.setting(key, .equals(1)).evaluate(in: context))
        XCTAssertTrue(SettingsCondition.setting(key, .oneOf([1, 2])).evaluate(in: context))
        XCTAssertTrue(SettingsCondition.setting(key, .greaterThan(1)).evaluate(in: context))
    }

    func testDoubleAndStringSettings() {
        let context = FakeSettingsConditionContext()
        let zoom = ProfileKey<Double>.browserZoom
        // A double setting stored as an integer NSNumber still compares as a number.
        context.values[SettingReference(zoom)] = NSNumber(value: 150)
        XCTAssertTrue(SettingsCondition.setting(zoom, .greaterThan(100)).evaluate(in: context))
        XCTAssertFalse(SettingsCondition.setting(zoom, .lessThan(100)).evaluate(in: context))

        let badge = ProfileKey<String>.badgeText
        XCTAssertTrue(SettingsCondition.setting(badge, .isEmpty).evaluate(in: context), "Unset is empty")
        context.values[SettingReference(badge)] = "hello" as NSString
        XCTAssertTrue(SettingsCondition.setting(badge, .isNotEmpty).evaluate(in: context))
        XCTAssertTrue(SettingsCondition.setting(badge, .equals("hello")).evaluate(in: context))
    }

    func testCombinations() {
        let context = FakeSettingsConditionContext()
        let on = SettingsCondition.setting(ProfileKey<Bool>.blinkingCursor, .isOn)
        let state = SettingsCondition.state(fakeState)
        XCTAssertFalse((on && state).evaluate(in: context))
        XCTAssertFalse((on || state).evaluate(in: context))
        XCTAssertTrue((!on).evaluate(in: context))
        context.states.insert(fakeState)
        XCTAssertTrue((on || state).evaluate(in: context))
        context.values[blinks] = NSNumber(value: true)
        XCTAssertTrue((on && state).evaluate(in: context))
        XCTAssertTrue(SettingsCondition.always.evaluate(in: context))
    }

    func testProfileType() {
        let context = FakeSettingsConditionContext()
        XCTAssertTrue(SettingsCondition.profileType(.terminal).evaluate(in: context))
        XCTAssertFalse(SettingsCondition.profileType(.browser).evaluate(in: context))
        XCTAssertTrue(SettingsCondition.profileType(.all).evaluate(in: context))
        XCTAssertFalse(SettingsCondition.profileType([]).evaluate(in: context))
        context.profileType = nil
        XCTAssertTrue(SettingsCondition.profileType(.browser).evaluate(in: context),
                      "With no profile shown, a profile type condition doesn't hide anything")
    }

    func testDependenciesComeFromTheCondition() {
        let notification = Notification.Name("SettingsConditionTests.changed")
        let condition = SettingsCondition.setting(ProfileKey<Bool>.blinkingCursor, .isOn)
            && !(SettingsCondition.state(fakeState) || .profileType(.browser))
            && .custom(name: "custom", changes: [notification], evaluate: { _ in true })
            && .setting(GlobalKey<Int>.tabViewType, .equals(1))
        let dependencies = condition.dependencies
        XCTAssertEqual(dependencies.settings, [blinks, SettingReference(GlobalKey<Int>.tabViewType)])
        XCTAssertEqual(dependencies.states, [fakeState])
        XCTAssertTrue(dependencies.profileType)
        XCTAssertEqual(dependencies.notifications, [notification])
    }

    func testDescription() {
        let condition = SettingsCondition.setting(ProfileKey<Bool>.blinkingCursor, .isOn)
            && !.setting(GlobalKey<Int>.tabViewType, .equals(1))
        XCTAssertEqual(condition.description, "(profile:Blinking Cursor is on and not TabViewType = 1)")
        XCTAssertEqual(SettingsCondition.profileType(.all).description, "profile type terminal or browser")
    }

    func testChainsFlatten() {
        let a = SettingsCondition.state(SettingsStateID("a"))
        let b = SettingsCondition.state(SettingsStateID("b"))
        let c = SettingsCondition.state(SettingsStateID("c"))
        XCTAssertEqual((a && b && c).description, "(a and b and c)")
        XCTAssertEqual((a || b || c).description, "(a or b or c)")
        XCTAssertEqual((a || b && c).description, "(a or (b and c))")
        XCTAssertEqual(((a || b) && c).description, "((a or b) and c)")
        XCTAssertEqual((!(a && b) && c).description, "(not (a and b) and c)", "Doesn't flatten across a negation")
    }

    func testEmptyCombinations() {
        let context = FakeSettingsConditionContext()
        XCTAssertTrue(SettingsCondition.all([]).evaluate(in: context))
        XCTAssertFalse(SettingsCondition.any([]).evaluate(in: context))
    }

    func testNegatedProfileTypeWithNoProfileHidesNothing() {
        let context = FakeSettingsConditionContext()
        context.profileType = nil
        XCTAssertTrue((!SettingsCondition.profileType(.browser)).evaluate(in: context))
        context.profileType = .browser
        XCTAssertFalse((!SettingsCondition.profileType(.browser)).evaluate(in: context))
    }

    func testValueConversion() {
        let context = FakeSettingsConditionContext()
        let bool = SettingsCondition.setting(ProfileKey<Bool>.blinkingCursor, .isOn)
        XCTAssertTrue(SettingsCondition.setting(ProfileKey<Bool>.blinkingCursor, .isOff).evaluate(in: context),
                      "Unset is off")
        context.values[blinks] = kCFBooleanTrue
        XCTAssertTrue(bool.evaluate(in: context))
        context.values[blinks] = NSNumber(value: 1)
        XCTAssertTrue(bool.evaluate(in: context), "A number stored for a bool setting counts")

        // As the classic window and the terminal read them (a dynamic profile's JSON can have
        // strings).
        context.values[blinks] = "true" as NSString
        XCTAssertTrue(bool.evaluate(in: context), "A string stored for a bool setting counts")
        context.values[blinks] = "false" as NSString
        XCTAssertFalse(bool.evaluate(in: context))

        let intKey = GlobalKey<Int>.tabViewType
        context.values[SettingReference(intKey)] = "2" as NSString
        XCTAssertTrue(SettingsCondition.setting(intKey, .equals(2)).evaluate(in: context),
                      "A string stored for an int setting counts")
        XCTAssertEqual(SettingsValueConversion.convert("120" as NSString, to: Int.self), 120)
        XCTAssertEqual(SettingsValueConversion.convert("1.5" as NSString, to: Double.self), 1.5)
        context.values[SettingReference(intKey)] = [2] as NSArray
        XCTAssertFalse(SettingsCondition.setting(intKey, .greaterThan(-1)).evaluate(in: context),
                       "A missing or unusable value fails comparisons")

        let stringKey = ProfileKey<String>.badgeText
        context.values[SettingReference(stringKey)] = NSNumber(value: 3)
        XCTAssertTrue(SettingsCondition.setting(stringKey, .isEmpty).evaluate(in: context),
                      "A number stored for a string setting is treated as unset")
    }

    func testStateRegistry() {
        let registry = SettingsStateRegistry()
        let notification = Notification.Name("SettingsConditionTests.stateChanged")
        var value = false
        registry.register(SettingsStateSource(id: fakeState, read: { value }, changes: [notification]))
        XCTAssertFalse(registry.isTrue(fakeState))
        value = true
        XCTAssertTrue(registry.isTrue(fakeState))
        XCTAssertFalse(registry.isTrue(SettingsStateID("SettingsConditionTests.unregistered")),
                       "An unregistered state is false")

        var calls = 0
        let observation = registry.observe([fakeState]) { calls += 1 }
        NotificationCenter.default.post(name: notification, object: nil)
        XCTAssertEqual(calls, 1)
        observation.invalidate()
        NotificationCenter.default.post(name: notification, object: nil)
        XCTAssertEqual(calls, 1, "No calls after invalidating")

        var released: SettingsStateObservation? = registry.observe([fakeState]) { calls += 1 }
        XCTAssertNotNil(released)
        released = nil
        NotificationCenter.default.post(name: notification, object: nil)
        XCTAssertEqual(calls, 1, "No calls after releasing the observation")
    }
}
