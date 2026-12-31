//
//  PasswordTriggerTests.swift
//  ModernTests
//
//  Characterization tests for PasswordTrigger, the “Open Password Manager…” trigger. Profiles
//  store a trigger by its class name, so the runtime name "PasswordTrigger" is stored state. The
//  trigger's parameter is an account name chosen from a popup that lists the account names the
//  password manager last loaded. When no account names are known, the popup offers the account
//  named by the parameter, if any, and a placeholder item, “Open Password Manager to Unlock”, which
//  the trigger reads as no account. When the trigger fires, it fills in the parameter's
//  backreferences and then, from a callback it schedules on the session's callback scheduler, asks
//  the session to open the password manager to that account. The session here is a stand-in that
//  records what it is asked, so no password manager window opens.
//

import ColorPicker
import XCTest
@testable import iTerm2SharedARC

/// Receives the parameter popup's action. The tests read the popup directly, so it does nothing.
private final class PasswordTriggerTestParameterController: NSObject, iTermTriggerParameterController {
    func parameterPopUpButtonDidChange(_ sender: Any) {}
    func settingPickerDidChange(_ picker: ProfileBoolSettingPickerView) {}
}

/// Records each trigger that tells its delegate that its parameter's options changed.
private final class PasswordTriggerTestDelegate: NSObject, iTermTriggerDelegate {
    private(set) var changedTriggers: [Trigger] = []

    func triggerDidChangeParameterOptions(_ trigger: Trigger) {
        changedTriggers.append(trigger)
    }
}

final class PasswordTriggerTests: XCTestCase {
    private let triggerName = "PasswordTrigger"
    private let placeholder = "Open Password Manager to Unlock"
    private var savedAccountNames: [String]?

    override func setUp() {
        super.setUp()
        savedAccountNames = iTermPasswordManagerWindowController.cachedCombinedAccountNames()
    }

    override func tearDown() {
        setCachedAccountNames(savedAccountNames)
        super.tearDown()
    }

    /// Replaces the account names the password manager keeps for the trigger editor. The class
    /// method +setCachedCombinedAccountNames: is private to the password manager, which calls it
    /// after it loads the accounts, so it is reached here by key-value coding on the class object.
    /// Like the password manager's own call, this posts the notification that the accounts were
    /// loaded.
    private func setCachedAccountNames(_ names: [String]?) {
        iTermPasswordManagerWindowController.setValue(names, forKey: "cachedCombinedAccountNames")
    }

    private func trigger(parameter: Any? = nil) throws -> Trigger {
        return try TriggerTestSupport.trigger(action: triggerName, parameter: parameter)
    }

    /// The account names the popup offers, sorted for comparison.
    private func menuKeys(_ trigger: Trigger) throws -> [String] {
        let items = try XCTUnwrap(trigger.menuItemsForPoupupButton())
        for (key, value) in items {
            XCTAssertEqual(key as? String, value as? String)
        }
        return items.keys.compactMap { $0 as? String }.sorted()
    }

    /// The objects at each popup index, from 0 until the first index with none.
    private func objects(_ trigger: Trigger) -> [String] {
        var result: [String] = []
        while let object = trigger.object(at: result.count) {
            result.append(object as? String ?? "not a string")
        }
        return result
    }

    // MARK: - The runtime contract

    // Profiles store a trigger's class by name, so the class must be found under that name, must
    // be a direct subclass of Trigger, and must have its own methods for the selectors the
    // settings UI, the trigger engine and the notification center send.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        XCTAssertTrue(class_getSuperclass(cls) === Trigger.self)
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["init", "description", "param", "takesParameter", "paramIsPopupButton",
                         "allowedMatchTypes", "indexForObject:", "objectAtIndex:",
                         "menuItemsForPoupupButton", "groupedMenuItemsForPopupButton",
                         "defaultIndex", "defaultPopupParameterObject",
                         "reloadData", "passwordManagerDidLoadAccounts:",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["isIdempotent", "detectsPrompt", "paramAttributedString",
                         "triggerOptionalDefaultParameterValueWithInterpolation:"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        XCTAssertTrue(type(of: try trigger()) == cls)
    }

    // A trigger dictionary in the form a profile stores loads as this class and is written back
    // unchanged.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "work")
    }

    // The placeholder item stands for no account, so a trigger whose parameter is the placeholder
    // writes an empty parameter back.
    func testStoredPlaceholderIsWrittenBackEmpty() throws {
        let trigger = try trigger(parameter: placeholder)
        XCTAssertEqual(NSStringFromClass(type(of: trigger)), triggerName)
        XCTAssertEqual(trigger.dictionaryValue()["parameter"] as? String, "")
    }

    // The settings UI offers the classes of this list, so a terminal trigger editor lists this
    // class and a browser trigger editor does not. The list is sorted by localized title, so only
    // its membership is checked.
    func testSettingsListIncludesTheClassForTerminalsOnly() throws {
        let terminalClasses: [AnyClass]? = TriggerController.triggerClasses(forTerminal: true)
        let terminalNames = try XCTUnwrap(terminalClasses).map { NSStringFromClass($0) }
        XCTAssertEqual(terminalNames.filter { $0 == triggerName }.count, 1)
        let browserClasses: [AnyClass]? = TriggerController.triggerClasses(forTerminal: false)
        let browserNames = try XCTUnwrap(browserClasses).map { NSStringFromClass($0) }
        XCTAssertFalse(browserNames.contains(triggerName))
    }

    // MARK: - What the settings UI shows

    func testTitle() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.Password.Title", "Open Password Manager…"))
    }

    // The description names the account when the parameter is a non-empty string other than the
    // placeholder.
    func testDescription() throws {
        XCTAssertEqual(try trigger(parameter: "work").description, "Open Password Manager to “work”")
        XCTAssertEqual(try trigger(parameter: "%@ 100%").description, "Open Password Manager to “%@ 100%”")
        for parameter in [nil, "", placeholder, NSNumber(value: 3)] as [Any?] {
            XCTAssertEqual(try trigger(parameter: parameter).description, "Open Password Manager", "\(String(describing: parameter))")
        }
    }

    // The parameter reads as an empty string when it is the placeholder, and as stored otherwise.
    // Only the exact placeholder text is hidden.
    func testParamHidesThePlaceholder() throws {
        XCTAssertEqual(try trigger(parameter: placeholder).param as? String, "")
        XCTAssertEqual(try trigger(parameter: "work").param as? String, "work")
        XCTAssertEqual(try trigger(parameter: placeholder.lowercased()).param as? String, placeholder.lowercased())
        XCTAssertEqual(try trigger(parameter: NSNumber(value: 1)).param as? NSNumber, NSNumber(value: 1))
        XCTAssertNil(try trigger(parameter: nil).param)

        let trigger = try trigger()
        trigger.param = placeholder
        XCTAssertEqual(trigger.param as? String, "")
        trigger.param = "home"
        XCTAssertEqual(trigger.param as? String, "home")
    }

    func testTakesParameter() throws {
        XCTAssertTrue(try trigger().takesParameter())
    }

    func testParamIsPopupButton() throws {
        XCTAssertTrue(try trigger().paramIsPopupButton())
    }

    // The popup needs no placeholder text, with or without interpolation.
    func testPlaceholderIsEmpty() throws {
        let trigger = try trigger()
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "")
    }

    // The trigger may match a regular expression or any event.
    func testAllowedMatchTypes() throws {
        XCTAssertEqual(try trigger().allowedMatchTypes,
                       TriggerTestSupport.regexMatchType.union(TriggerTestSupport.allEventMatchTypes))
    }

    // With no parameter the popup selects its first item, and a new trigger's parameter is an
    // empty string.
    func testDefaultIndex() throws {
        XCTAssertEqual(try trigger().defaultIndex(), 0)
    }

    func testDefaultPopupParameterObject() throws {
        XCTAssertEqual(try trigger().defaultPopupParameterObject() as? String, "")
    }

    // MARK: - The popup's account names

    // A new trigger takes the account names the password manager has loaded. Each popup item's
    // title is its account name.
    func testMenuItemsAreTheLoadedAccountNames() throws {
        setCachedAccountNames(["work", "Home", "bank"])
        XCTAssertEqual(try menuKeys(try trigger()), ["Home", "bank", "work"])
        XCTAssertEqual(try menuKeys(try trigger(parameter: "other")), ["Home", "bank", "work"])
    }

    // The settings UI builds the popup from the first dictionary of the grouped items and lists
    // its keys sorted by title, so names equal ignoring case appear in the dictionary's key order.
    // That order is the one an NSMutableDictionary filled in the account names' order has, which
    // is the same on every launch.
    func testGroupedMenuItemsKeepTheDictionaryOrderOfTheAccountNames() throws {
        let names = ["work", "GitHub", "bank", "github", "Home", "mail", "zeta", "alpha", "Caf\u{E9}", "news"]
        let expected = NSMutableDictionary()
        for name in names {
            expected[name] = name
        }
        let expectedKeys = expected.allKeys.compactMap { $0 as? String }
        XCTAssertEqual(expectedKeys.count, names.count)
        XCTAssertNotEqual(expectedKeys, expectedKeys.sorted())
        XCTAssertNotEqual(expectedKeys, names)

        setCachedAccountNames(names)
        let trigger = try trigger()
        let groups = try XCTUnwrap(trigger.groupedMenuItemsForPopupButton())
        XCTAssertEqual(groups.count, 1)
        let items = try XCTUnwrap(groups.first as? NSDictionary)
        XCTAssertEqual(items, expected)
        XCTAssertEqual(items.allKeys.compactMap { $0 as? String }, expectedKeys)
        let selector = #selector(NSString.localizedCaseInsensitiveCompare(_:))
        XCTAssertEqual(items.keysSortedByValue(using: selector).compactMap { $0 as? String },
                       expected.keysSortedByValue(using: selector).compactMap { $0 as? String })
    }

    // With no account names loaded, the popup offers only the placeholder; with a parameter, it
    // offers the parameter's account before the placeholder. A list holding only the placeholder
    // counts as empty.
    func testMenuItemsWithNoLoadedAccounts() throws {
        for names in [nil, [], [placeholder]] as [[String]?] {
            setCachedAccountNames(names)
            XCTAssertEqual(try menuKeys(try trigger()), [placeholder], "\(String(describing: names))")
            XCTAssertEqual(try menuKeys(try trigger(parameter: "work")), [placeholder, "work"].sorted(), "\(String(describing: names))")
            XCTAssertEqual(try menuKeys(try trigger(parameter: placeholder)), [placeholder], "\(String(describing: names))")
        }
    }

    // A popup index counts in the account names sorted case-insensitively, and an object that is
    // not one of them has index -1. Names are matched by their UTF-16 code units, so a decomposed
    // accented name does not match the precomposed one.
    func testIndexForObject() throws {
        setCachedAccountNames(["work", "Home", "bank", "Caf\u{E9}"])
        let trigger = try trigger()
        XCTAssertEqual(trigger.index(for: "bank"), 0)
        XCTAssertEqual(trigger.index(for: "Caf\u{E9}"), 1)
        XCTAssertEqual(trigger.index(for: "Home"), 2)
        XCTAssertEqual(trigger.index(for: "work"), 3)
        XCTAssertEqual(trigger.index(for: "home"), -1)
        XCTAssertEqual(trigger.index(for: "Cafe\u{301}"), -1)
        XCTAssertEqual(trigger.index(for: NSNumber(value: 0)), -1)
    }

    // Names that differ only in case are counted in the order the settings UI's popup lists
    // them.
    func testIndexForObjectCountsNamesEqualIgnoringCaseInThePopupOrder() throws {
        let names = ["Work", "work", "WORK"]
        setCachedAccountNames(names)
        let trigger = try trigger()
        let popupOrder = try popup(for: trigger, value: nil).itemTitles
        XCTAssertEqual(popupOrder.sorted(), names.sorted())
        for (index, name) in popupOrder.enumerated() {
            XCTAssertEqual(trigger.index(for: name), index, name)
            XCTAssertEqual(trigger.object(at: index) as? String, name)
        }
    }

    // The object at each popup index is the account name there; an index outside the list has
    // none.
    func testObjectAtIndex() throws {
        setCachedAccountNames(["work", "Home", "bank"])
        let trigger = try trigger()
        XCTAssertEqual(objects(trigger), ["bank", "Home", "work"])
        XCTAssertNil(trigger.object(at: -1))
        XCTAssertNil(trigger.object(at: 3))
    }

    // The list the indexes count in is the one the trigger holds. A trigger made while no account
    // names were loaded holds only the placeholder until something lists or reloads its items, even
    // after its parameter is set.
    func testObjectAtIndexBeforeAndAfterListingItems() throws {
        setCachedAccountNames(nil)
        let trigger = try trigger(parameter: "work")
        XCTAssertEqual(objects(trigger), [placeholder])
        XCTAssertEqual(trigger.index(for: "work"), -1)
        _ = trigger.menuItemsForPoupupButton()
        XCTAssertEqual(objects(trigger), [placeholder, "work"])
        XCTAssertEqual(trigger.index(for: "work"), 1)
    }

    // Reloading takes the account names the password manager holds now, and with none loaded it
    // offers the parameter's account and the placeholder.
    func testReloadData() throws {
        setCachedAccountNames(["work"])
        let trigger = try trigger(parameter: "work")
        NotificationCenter.default.removeObserver(trigger)

        setCachedAccountNames(["bank", "Home"])
        XCTAssertEqual(objects(trigger), ["work"])
        trigger.reloadData()
        XCTAssertEqual(objects(trigger), ["bank", "Home"])

        setCachedAccountNames(nil)
        trigger.reloadData()
        XCTAssertEqual(objects(trigger), [placeholder, "work"])
    }

    // When the password manager loads its accounts, every trigger reloads its account names and
    // tells its delegate that the popup's options changed.
    func testLoadingAccountsReloadsAndTellsTheDelegate() throws {
        setCachedAccountNames(["work"])
        let trigger = try trigger()
        let delegate = PasswordTriggerTestDelegate()
        trigger.delegate = delegate

        setCachedAccountNames(["bank", "Home"])
        XCTAssertEqual(objects(trigger), ["bank", "Home"])
        XCTAssertEqual(delegate.changedTriggers.filter { $0 === trigger }.count, 1)

        let name: String? = iTermPasswordManagerDidLoadAccounts
        NotificationCenter.default.post(name: NSNotification.Name(try XCTUnwrap(name)), object: nil)
        XCTAssertEqual(delegate.changedTriggers.filter { $0 === trigger }.count, 2)
    }

    // MARK: - Choosing an account in the settings UI

    /// The popup the settings UI makes for a trigger's parameter, selecting `value`'s item.
    private func popup(for trigger: Trigger, value: Any?) throws -> NSPopUpButton {
        var delegate: AnyObject?
        let view = TriggerController.viewForParameter(for: trigger,
                                                      size: NSSize(width: 320, height: 21),
                                                      value: value,
                                                      receiver: PasswordTriggerTestParameterController(),
                                                      interpolatedStrings: false,
                                                      tableView: NSTableView(),
                                                      // SWIFT-MIGRATION-SHIM: TriggerController is Objective-C and returns the parameter's delegate through an out parameter.
                                                      delegateOut: &delegate,
                                                      wellFactory: { frame, _ in
            // A popup parameter has no color wells, so this is never called.
            guard let well = CPKColorWell(frame: frame, colorSpace: NSColorSpace.it_default()) else {
                it_fatalError("CPKColorWell could not be made")
            }
            return well
        })
        return try XCTUnwrap(view as? NSPopUpButton)
    }

    /// Account names as password managers give them: the duplicate is two accounts with the same
    /// title and user, and two names are equal ignoring case.
    private let accountNamesWithDuplicates = ["A - u", "A - u", "B - v", "GitHub", "github", "bank", "Zed"]

    // When the user picks a popup item, the trigger editor sets the trigger's parameter to the
    // object at the picked item's index of the trigger the popup was made for. The stored account
    // must be the picked item's title, so every account can be chosen. The placeholder item is
    // stored as itself and reads as an empty parameter.
    private func checkPickingEachItem(of trigger: Trigger, value: Any?, file: StaticString = #filePath, line: UInt = #line) throws {
        let button = try popup(for: trigger, value: value)
        for index in 0..<button.numberOfItems {
            button.selectItem(at: index)
            trigger.param = trigger.object(at: button.indexOfSelectedItem)
            let title = try XCTUnwrap(button.titleOfSelectedItem)
            XCTAssertEqual(trigger.param as? String, title == placeholder ? "" : title,
                           "item \(index)", file: file, line: line)
        }
    }

    func testPickingEachPopupItemStoresThatItemsAccount() throws {
        setCachedAccountNames(accountNamesWithDuplicates)
        let trigger = try trigger()
        let button = try popup(for: trigger, value: nil)
        XCTAssertEqual(Set(button.itemTitles), Set(accountNamesWithDuplicates))
        XCTAssertEqual(button.numberOfItems, Set(accountNamesWithDuplicates).count)
        try checkPickingEachItem(of: trigger, value: nil)
    }

    // When the trigger editor shows a trigger that stores an account, its popup selects that
    // account's item.
    func testEditingATriggerSelectsItsStoredAccount() throws {
        setCachedAccountNames(accountNamesWithDuplicates)
        for name in Set(accountNamesWithDuplicates) {
            let button = try popup(for: try trigger(parameter: name), value: name)
            XCTAssertEqual(button.titleOfSelectedItem, name)
        }
    }

    // With no account names loaded, the popup offers the stored account and the placeholder.
    // Editing selects the stored account, and picking either item stores that item.
    func testPickingWithNoLoadedAccounts() throws {
        setCachedAccountNames(nil)
        let button = try popup(for: try trigger(parameter: "work"), value: "work")
        XCTAssertEqual(Set(button.itemTitles), ["work", placeholder])
        XCTAssertEqual(button.titleOfSelectedItem, "work")
        try checkPickingEachItem(of: try trigger(parameter: "work"), value: "work")
    }

    // MARK: - Performing the action

    /// Performs the action on a line whose regex captured `strings`, and runs the callbacks it
    /// scheduled. Returns the session's calls before and after the callbacks run.
    private func performAction(parameter: Any?, strings: [String] = ["login"]) throws -> (before: [String], after: [String]) {
        let trigger = try trigger(parameter: parameter)
        let session = TriggerTestSession()
        let line = strings[0]
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: strings,
                                                 ranges: strings.map { _ in NSRange(location: 0, length: line.utf16.count) },
                                                 stringLine: try XCTUnwrap(iTermStringLine(string: line)),
                                                 session: session)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
        let before = session.calls
        session.scopeProvider.runPendingCallbacks()
        return (before, session.calls)
    }

    // The action asks the session for its scope provider at once, and asks it to open the password
    // manager to the account from a scheduled callback. It returns YES and leaves the stop flag
    // alone.
    func testPerformOpensThePasswordManagerFromACallback() throws {
        let calls = try performAction(parameter: "work")
        XCTAssertEqual(calls.before, ["variableScopeProvider"])
        XCTAssertEqual(calls.after, ["variableScopeProvider", "openPasswordManager:work"])
    }

    // The account name is the parameter with its backreferences filled in from the match. The
    // placeholder, a missing parameter and a number give an empty or numeric account name.
    func testPerformUsesTheParameterWithBackreferences() throws {
        XCTAssertEqual(try performAction(parameter: "\\1@host", strings: ["login alice", "alice"]).after.last,
                       "openPasswordManager:alice@host")
        XCTAssertEqual(try performAction(parameter: placeholder).after.last, "openPasswordManager:")
        XCTAssertEqual(try performAction(parameter: nil).after.last, "openPasswordManager:")
        XCTAssertEqual(try performAction(parameter: NSNumber(value: 7)).after.last, "openPasswordManager:7")
    }
}
