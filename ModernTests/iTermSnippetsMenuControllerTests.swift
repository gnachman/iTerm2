//
//  iTermSnippetsMenuControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermSnippetsMenuController, the object that
//  fills a menu with the user's snippets. MainMenu.xib creates one instance,
//  connects the Edit > Snippets menu item to its outlet `_menuItem`, and the
//  instance fills that item's submenu when the nib wakes it and again when
//  the snippets or the current window's snippet tags change. The status bar's
//  “Send Snippet…” component makes its own instance and gives it a menu to
//  fill through the `menu` property.
//
//  A filled menu starts with a disabled hint item and a separator, then has
//  one item per snippet without tags, in the model's order. When any snippet
//  has tags, a separator follows, then one submenu per top-level tag. A tag
//  written with slashes (“a/b”) makes nested submenus.
//
//  The class is found by its runtime name, and its outlet is set by key-value
//  coding under the nib's key, as nib loading does, so the tests run
//  unchanged against a Swift class with the same runtime name. The snippets
//  model is changed through its instance variable `_snippets`, which writes
//  nothing to disk; the original list is put back afterwards and every
//  subscriber is told.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermSnippetsMenuControllerTests: XCTestCase {
    private let hintTitle = "Press Option to Edit Before Sending"
    private var savedSnippets: NSArray?
    private var controllers = [NSObject]()

    override func setUp() {
        super.setUp()
        savedSnippets = iTermSnippetsModel.sharedInstance().snippets as NSArray
        // Every test expects all snippets to be shown, which needs an empty
        // filter: the test host has no window that has chosen snippet tags.
        XCTAssertEqual(iTermController.sharedInstance()?.currentSnippetsFilter(), [])
    }

    override func tearDown() {
        if let savedSnippets {
            replaceModelSnippets(savedSnippets, notify: true)
        }
        controllers = []
        super.tearDown()
    }

    // MARK: - Helpers

    private func snippet(_ title: String, tags: [String] = [], value: String? = nil) -> iTermSnippet {
        return iTermSnippet(title: title,
                            value: value ?? "value of \(title)",
                            guid: UUID().uuidString,
                            tags: tags,
                            escaping: .none,
                            version: iTermSnippet.currentVersion())
    }

    // Replaces the model's snippets without saving them. With notify, posts
    // the full-replacement notification that the model posts for a new list.
    private func replaceModelSnippets(_ snippets: NSArray, notify: Bool) {
        iTermSnippetsModel.sharedInstance().setValue(NSMutableArray(array: snippets as [AnyObject]),
                                                     forKey: "_snippets")
        if notify {
            iTermSnippetsDidChangeNotification.fullReplacement().post()
        }
    }

    private func setModel(_ snippets: [iTermSnippet], notify: Bool = true) {
        replaceModelSnippets(snippets as NSArray, notify: notify)
    }

    private func newController() throws -> iTermSnippetsMenuController {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermSnippetsMenuController"))
        XCTAssertTrue(cls == iTermSnippetsMenuController.self)
        XCTAssertTrue(class_getSuperclass(cls) == NSObject.self)
        // Made through NSObject's -init, as nib loading makes the object.
        let object = try XCTUnwrap((cls as? NSObject.Type)?.init())
        let controller = try XCTUnwrap(object as? iTermSnippetsMenuController)
        controllers.append(controller)
        return controller
    }

    // A controller set up as MainMenu.xib sets it up: the outlet is connected
    // to a menu item with a submenu, then -awakeFromNib runs. Returns the
    // controller and the submenu it fills.
    private func makeNibController(awake: Bool = true) throws -> (iTermSnippetsMenuController, NSMenu) {
        let controller = try newController()
        let item = NSMenuItem(title: "Snippets", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Snippets")
        item.submenu = submenu
        controller.setValue(item, forKey: "_menuItem")
        XCTAssertTrue(controller.value(forKey: "_menuItem") as? NSMenuItem === item)
        if awake {
            controller.awakeFromNib()
        }
        return (controller, submenu)
    }

    // A controller given a menu through the property, as the status bar
    // component does.
    private func fill(_ menu: NSMenu) throws {
        let controller = try newController()
        controller.menu = menu
    }

    private func filledMenu(_ snippets: [iTermSnippet]) throws -> NSMenu {
        setModel(snippets)
        let menu = NSMenu()
        try fill(menu)
        return menu
    }

    // Titles of a menu's items. A separator is "-" and a submenu is its
    // title followed by its own items in brackets, so that a whole tree can be
    // compared at once.
    private func outline(_ menu: NSMenu?) -> [String] {
        guard let menu else {
            return ["<no menu>"]
        }
        return menu.items.map { item in
            if item.isSeparatorItem {
                return "-"
            }
            if let submenu = item.submenu {
                return item.title + " [" + outline(submenu).joined(separator: ", ") + "]"
            }
            return item.title
        }
    }

    private func hintAndSeparator() -> [String] {
        return [hintTitle, "-"]
    }

    // The items under the hint and separator that stand for snippets, in
    // order, depth first.
    private func snippetItems(_ menu: NSMenu) -> [NSMenuItem] {
        return menu.items.flatMap { item -> [NSMenuItem] in
            if let submenu = item.submenu {
                return snippetItems(submenu)
            }
            return item.representedObject is iTermSnippet ? [item] : []
        }
    }

    private func submenu(_ title: String, in menu: NSMenu) throws -> NSMenu {
        let item = try XCTUnwrap(menu.items.first { $0.title == title }, title)
        return try XCTUnwrap(item.submenu, title)
    }

    // MARK: - What a filled menu holds

    // The menu begins with a hint whose action, bogus, nothing implements in
    // the responder chain, and a separator.
    func testMenuBeginsWithTheHintAndASeparator() throws {
        let menu = try filledMenu([])
        XCTAssertEqual(outline(menu), hintAndSeparator())
        let hint = menu.items[0]
        XCTAssertEqual(hint.action, NSSelectorFromString("bogus"))
        XCTAssertNil(hint.target)
        XCTAssertEqual(hint.keyEquivalent, "")
        XCTAssertNil(hint.representedObject)
    }

    // Snippets without tags follow in the model's order, each item sending
    // sendSnippet: up the responder chain with the snippet as its
    // represented object. A snippet with an empty title shows the start of
    // its value.
    func testUntaggedSnippetsFollowInModelOrder() throws {
        let beta = snippet("Beta")
        let alpha = snippet("Alpha")
        let untitled = snippet("", value: "echo untitled")
        let menu = try filledMenu([beta, alpha, untitled])
        XCTAssertEqual(outline(menu), hintAndSeparator() + ["Beta", "Alpha", "echo untitled"])
        let items = snippetItems(menu)
        XCTAssertEqual(items.count, 3)
        for (item, expected) in zip(items, [beta, alpha, untitled]) {
            XCTAssertTrue(item.representedObject as? iTermSnippet === expected, item.title)
            XCTAssertEqual(item.action, NSSelectorFromString("sendSnippet:"), item.title)
            XCTAssertNil(item.target, item.title)
            XCTAssertEqual(item.keyEquivalent, "", item.title)
        }
    }

    // Tagged snippets go in one submenu per tag, after a separator. The
    // submenus are ordered by -[NSString compare:], which puts “Éditer”
    // before “Fermer”; Swift's < on String puts it after. Inside a submenu
    // the snippets are ordered by title.
    func testTaggedSnippetsGoInSubmenusOrderedByNSStringCompare() throws {
        let menu = try filledMenu([snippet("Zed", tags: ["Fermer"]),
                                   snippet("Plain"),
                                   snippet("Ann", tags: ["\u{00C9}diter"]),
                                   snippet("Bob", tags: ["Fermer"]),
                                   snippet("Aaa", tags: ["Fermer"])])
        XCTAssertEqual(outline(menu),
                       hintAndSeparator() + ["Plain", "-", "\u{00C9}diter [Ann]", "Fermer [Aaa, Bob, Zed]"])
        let tagItem = menu.items[4]
        XCTAssertNil(tagItem.representedObject)
        XCTAssertEqual(tagItem.keyEquivalent, "")
        for item in snippetItems(menu) {
            XCTAssertEqual(item.action, NSSelectorFromString("sendSnippet:"), item.title)
            XCTAssertNil(item.target, item.title)
        }
    }

    // Snippets with equal titles in one tag keep the model's order.
    func testEqualTitlesInATagKeepTheModelsOrder() throws {
        let first = snippet("Same", tags: ["t"], value: "first")
        let second = snippet("Same", tags: ["t"], value: "second")
        let third = snippet("Same", tags: ["t"], value: "third")
        let menu = try filledMenu([first, second, third])
        let items = snippetItems(menu)
        XCTAssertEqual(items.count, 3)
        XCTAssertTrue(zip(items, [first, second, third]).allSatisfy { item, expected in
            item.representedObject as? iTermSnippet === expected
        })
    }

    // With no tagged snippet there is no separator after the untagged ones.
    func testNoSeparatorAfterUntaggedSnippetsWhenNothingIsTagged() throws {
        let menu = try filledMenu([snippet("One"), snippet("Two")])
        XCTAssertEqual(outline(menu), hintAndSeparator() + ["One", "Two"])
    }

    // A tag with slashes makes nested submenus. A submenu that holds both
    // nested submenus and snippets puts the submenus first, then a separator.
    func testTagsWithSlashesMakeNestedSubmenus() throws {
        let menu = try filledMenu([snippet("Leaf", tags: ["a"]),
                                   snippet("Mid", tags: ["a/b"]),
                                   snippet("Deep", tags: ["a/b/c"]),
                                   snippet("Other", tags: ["z/y"])])
        XCTAssertEqual(outline(menu),
                       hintAndSeparator() + ["-", "a [b [c [Deep], -, Mid], -, Leaf]", "z [y [Other]]"])
    }

    // A snippet with two tags is in both submenus.
    func testASnippetWithTwoTagsIsInBothSubmenus() throws {
        let both = snippet("Both", tags: ["x", "w/v"])
        let menu = try filledMenu([both])
        XCTAssertEqual(outline(menu), hintAndSeparator() + ["-", "w [v [Both]]", "x [Both]"])
        XCTAssertTrue(snippetItems(menu).allSatisfy { $0.representedObject as? iTermSnippet === both })
    }

    // A tag that is first seen alone and later as a folder (“f”, then
    // “f/g”) holds both its snippets and the nested submenu.
    func testATagSeenAloneBeforeAsAFolderHoldsBoth() throws {
        let menu = try filledMenu([snippet("Alone", tags: ["f"]),
                                   snippet("Nested", tags: ["f/g"])])
        XCTAssertEqual(outline(menu), hintAndSeparator() + ["-", "f [g [Nested], -, Alone]"])
    }

    // A tag that is first seen as a folder and later alone (“f/g”, then
    // “f”) holds both, laid out as when the order is the other way round:
    // the nested submenu, a separator, then the snippet.
    func testATagSeenAsAFolderBeforeAloneHoldsBoth() throws {
        let menu = try filledMenu([snippet("Nested", tags: ["f/g"]),
                                   snippet("Alone", tags: ["f"])])
        XCTAssertEqual(outline(menu), hintAndSeparator() + ["-", "f [g [Nested], -, Alone]"])
    }

    // Several snippets tagged like an earlier folder are all in its submenu,
    // after the separator and ordered by title.
    func testSnippetsTaggedLikeAnEarlierFolderAreOrderedByTitle() throws {
        let menu = try filledMenu([snippet("Nested", tags: ["f/g"]),
                                   snippet("Zed", tags: ["f"]),
                                   snippet("Alpha", tags: ["f"])])
        XCTAssertEqual(outline(menu), hintAndSeparator() + ["-", "f [g [Nested], -, Alpha, Zed]"])
    }

    // A folder below the top level (“a/b” for “a/b/c”) also takes a later
    // snippet tagged with its whole path.
    func testANestedTagSeenAsAFolderBeforeAloneHoldsBoth() throws {
        let menu = try filledMenu([snippet("Deep", tags: ["a/b/c"]),
                                   snippet("Shallow", tags: ["a/b"])])
        XCTAssertEqual(outline(menu), hintAndSeparator() + ["-", "a [b [c [Deep], -, Shallow]]"])
    }

    // The Edit > Snippets menu, filled through the nib's outlet, shows the
    // snippet tagged like an earlier folder too.
    func testTheEditMenuShowsASnippetTaggedLikeAnEarlierFolder() throws {
        setModel([snippet("Nested", tags: ["f/g"]),
                  snippet("Alone", tags: ["f"])])
        let (_, submenu) = try makeNibController()
        XCTAssertEqual(outline(submenu), hintAndSeparator() + ["-", "f [g [Nested], -, Alone]"])
    }

    // Tags are matched unit by unit, as NSString's -isEqual: does, so a
    // precomposed “é” and an “e” followed by a combining accent make two
    // submenus. Swift's == on String would find them equal.
    func testTagsAreMatchedUnitByUnit() throws {
        let precomposed = "caf\u{00E9}"
        let decomposed = "cafe\u{0301}"
        let menu = try filledMenu([snippet("One", tags: [precomposed]),
                                   snippet("Two", tags: [decomposed])])
        let titles = menu.items.compactMap { $0.submenu == nil ? nil : $0.title }
        XCTAssertEqual(titles.map { Array($0.utf16) }, [Array(precomposed.utf16), Array(decomposed.utf16)])
    }

    // Tags are split at every slash, as NSString splits them. A Swift String
    // would not split before a zero-width joiner, which joins the slash to
    // the character after it.
    func testTagsAreSplitAtEverySlashAsNSStringSplitsThem() throws {
        let menu = try filledMenu([snippet("Joined", tags: ["x/\u{200D}y"])])
        let folder = try submenu("x", in: menu)
        XCTAssertEqual(folder.items.map { Array($0.title.utf16) }, [Array("\u{200D}y".utf16)])
        XCTAssertEqual(outline(folder.items.first?.submenu), ["Joined"])
    }

    // MARK: - Menu validation

    // Validation disables only the hint item, by its action.
    func testValidationDisablesOnlyTheHint() throws {
        let controller = try newController()
        let hint = NSMenuItem(title: "hint", action: NSSelectorFromString("bogus"), keyEquivalent: "")
        let send = NSMenuItem(title: "send", action: NSSelectorFromString("sendSnippet:"), keyEquivalent: "")
        let none = NSMenuItem(title: "none", action: nil, keyEquivalent: "")
        XCTAssertTrue(controller.conforms(to: NSMenuItemValidation.self))
        let validator: NSMenuItemValidation = controller
        XCTAssertFalse(validator.validateMenuItem(hint))
        XCTAssertTrue(validator.validateMenuItem(send))
        XCTAssertTrue(validator.validateMenuItem(none))
    }

    // MARK: - The menu property

    // Setting the menu fills it at once.
    func testSettingTheMenuFillsIt() throws {
        setModel([snippet("One")])
        let menu = NSMenu()
        menu.addItem(withTitle: "Old", action: nil, keyEquivalent: "")
        try fill(menu)
        XCTAssertEqual(outline(menu), hintAndSeparator() + ["One"])
    }

    // The menu set through the property takes the place of the outlet's
    // submenu until it is set to nil again.
    func testTheMenuPropertyPrefersTheMenuItWasGiven() throws {
        setModel([snippet("One")])
        let (controller, submenu) = try makeNibController()
        XCTAssertTrue(controller.menu === submenu)
        let given = NSMenu()
        controller.menu = given
        XCTAssertTrue(controller.menu === given)
        XCTAssertEqual(outline(given), hintAndSeparator() + ["One"])

        setModel([snippet("Two")])
        XCTAssertEqual(outline(given), hintAndSeparator() + ["Two"])
        XCTAssertEqual(outline(submenu), hintAndSeparator() + ["One"])

        controller.menu = nil
        XCTAssertTrue(controller.menu === submenu)
        XCTAssertEqual(outline(submenu), hintAndSeparator() + ["Two"])
    }

    // With neither an outlet nor a given menu there is no menu.
    func testTheMenuIsNilWithNoOutletAndNoGivenMenu() throws {
        let controller = try newController()
        XCTAssertNil(controller.menu)
        controller.menu = nil
        XCTAssertNil(controller.menu)
    }

    // MARK: - Following changes

    // -awakeFromNib fills the outlet's submenu and subscribes to the model's
    // changes.
    func testAwakeFromNibFillsTheSubmenuAndFollowsTheModel() throws {
        setModel([snippet("Before")])
        let (_, submenu) = try makeNibController()
        XCTAssertEqual(outline(submenu), hintAndSeparator() + ["Before"])
        setModel([snippet("After", tags: ["t"])])
        XCTAssertEqual(outline(submenu), hintAndSeparator() + ["-", "t [After]"])
    }

    // The model's change notification calls snippetsDidChange:, which
    // rebuilds the menu.
    func testSnippetsDidChangeRebuildsTheMenu() throws {
        setModel([snippet("Before")])
        let (controller, submenu) = try makeNibController(awake: false)
        controller.perform(NSSelectorFromString("snippetsDidChange:"),
                           with: iTermSnippetsDidChangeNotification.fullReplacement())
        XCTAssertEqual(outline(submenu), hintAndSeparator() + ["Before"])
    }

    // snippetsTagsDidChange: rebuilds the menu when the filter differs from
    // the one the menu was last built with. A controller that has never built
    // its menu has no filter, which differs from the empty one.
    func testTagsDidChangeRebuildsWhenTheFilterDiffers() throws {
        setModel([snippet("One")])
        let (controller, submenu) = try makeNibController(awake: false)
        XCTAssertEqual(outline(submenu), [])
        controller.perform(NSSelectorFromString("snippetsTagsDidChange:"),
                           with: Notification(name: Notification.Name(iTermSnippetsTagsDidChange)))
        XCTAssertEqual(outline(submenu), hintAndSeparator() + ["One"])
    }

    // After -awakeFromNib the tags notification is observed, and it leaves
    // the menu alone while the filter is the same.
    func testTagsNotificationLeavesTheMenuAloneWhenTheFilterIsUnchanged() throws {
        setModel([snippet("One")])
        let (_, submenu) = try makeNibController()
        setModel([snippet("Two")], notify: false)
        NotificationCenter.default.post(name: Notification.Name(iTermSnippetsTagsDidChange), object: nil)
        XCTAssertEqual(outline(submenu), hintAndSeparator() + ["One"])
    }

    // MARK: - MainMenu.xib

    // The app's main menu was loaded from MainMenu.xib when the test host
    // started. The controller the nib made has its outlet connected to
    // Edit > Snippets, was woken, and keeps that submenu in step with the
    // model.
    func testMainMenuSnippetsSubmenuFollowsTheModel() throws {
        let app: NSApplication = try XCTUnwrap(NSApp)
        let mainMenu = try XCTUnwrap(app.mainMenu)
        let item = try XCTUnwrap(itemWithIdentifier("Edit.Snippets", in: mainMenu))
        let submenu = try XCTUnwrap(item.submenu)

        setModel([snippet("MainMenuOne"), snippet("MainMenuTwo", tags: ["mm"])])
        XCTAssertEqual(outline(submenu), hintAndSeparator() + ["MainMenuOne", "-", "mm [MainMenuTwo]"])
    }

    private func itemWithIdentifier(_ identifier: String, in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.identifier?.rawValue == identifier {
                return item
            }
            if let submenu = item.submenu, let found = itemWithIdentifier(identifier, in: submenu) {
                return found
            }
        }
        return nil
    }
}
