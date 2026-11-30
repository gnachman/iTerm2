//
//  SettingsPageTests.swift
//  ModernTests
//
//  Settings pages, their hooks, the navigation tree, and page validation.
//

import XCTest
@testable import iTerm2SharedARC

private func resource(_ key: String) -> LocalizedStringResource {
    LocalizedStringResource(String.LocalizationValue(key), comment: "A test string")
}

private final class CursorPage: SettingsPage {
    static let identifier = "profiles.text.cursor"
    static let title = resource("Settings.Profiles.Text.Cursor")
    static let scope = SettingReference.Scope.profile
    var changes = [Set<SettingReference>]()

    func define() -> [SettingsNode] {
        [
            .section(resource("Settings.Profiles.Text.Cursor.Section"), [
                .checkbox(resource("Settings.Blinking Cursor.title"), .blinkingCursor)
                    .onChange { context in (context as? PageContext)?.reveal(nodeIdentifier: "preview") },
                .popup(.cursorType, .lazy { _ in [.item(resource("Settings.Cursor Type.box"), tag: 0)] }),
            ]),
        ]
    }

    func settingsDidChange(_ settings: Set<SettingReference>, context: PageContext) {
        changes.append(settings)
    }
}

private final class GlobalPage: SettingsPage {
    static let identifier = "general.startup"
    static let title = resource("Settings.General.Startup")
    static let scope = SettingReference.Scope.global
    func define() -> [SettingsNode] { [] }
}

private final class SloppyPage: SettingsPage {
    static let identifier = "sloppy"
    static let title: LocalizedStringResource = "Sloppy title"
    static let scope = SettingReference.Scope.global
    private var calls = 0

    func define() -> [SettingsNode] {
        calls += 1
        return [
            .section("Bare literal", [
                .row(resource("Settings.Ok.label"), .checkbox("Another bare literal", .blinkingCursor)),
                .comboBox(ProfileKey<String>.badgeText, suggestions: .fixed([.item(verbatim: "fine", value: "a"),
                                                                            .item("Bare suggestion", value: "b")])),
                .popup(.cursorType, .lazy { _ in [.item("Bare lazy item", tag: 0)] }),
            ]).hiddenFromActions(),
        ] + (calls > 1 ? [.label(resource("Settings.Changing"))] : [])
    }
}

final class SettingsPageTests: XCTestCase {
    func testHooksHaveDefaultsAndDerivedContentHook() {
        let page = CursorPage()
        let context = FakeSettingsConditionContext()
        page.pageWillAppear(context: context)
        page.commitPendingEdits(context: context)
        page.profileDidChange(context: context)
        page.pageWillDisappear(context: context)
        let blink = SettingReference(ProfileKey<Bool>.blinkingCursor)
        page.settingsDidChange([blink], context: context)
        XCTAssertEqual(page.changes, [[blink]])
    }

    func testCallbacksReachThePageContext() throws {
        let context = FakeSettingsConditionContext()
        let checkbox = try XCTUnwrap(CursorPage().define().bindingVisits.first?.node)
        checkbox.onChange?(context)
        XCTAssertEqual(context.revealed, ["preview"])
    }

    func testCategoriesHoldPageTypes() {
        let tree = SettingsCategory.category("profiles", resource("Settings.Profiles"), profileScoped: true, [
            .category("profiles.text", resource("Settings.Profiles.Text"), [.page(CursorPage.self)]),
        ])
        let pages = tree.pages
        XCTAssertEqual(pages.count, 1)
        XCTAssertTrue(pages.first?.page == CursorPage.self)
        XCTAssertEqual(pages.first?.identifierPath, ["profiles", "profiles.text", "profiles.text.cursor"])
        XCTAssertEqual(pages.first?.titlePath.map(\.key),
                       ["Settings.Profiles", "Settings.Profiles.Text", "Settings.Profiles.Text.Cursor"])
        XCTAssertEqual(pages.first?.isProfileScoped, true, "Inherited from an outer category")
        XCTAssertEqual(tree.allPlaces.map(\.identifier), ["profiles", "profiles.text", "profiles.text.cursor"])
        XCTAssertFalse(CursorPage() === CursorPage(), "Each host makes its own page")
    }

    func testLocationKnowsItsOwnPlace() throws {
        let terminal = SettingsCondition.profileType(.terminal)
        let tree = SettingsCategory.category("profiles", resource("Settings.Profiles"), profileScoped: true, [
            .page(GlobalPage.self, icon: .plus).visible(when: !.editingCurrentSession),
            .page(CursorPage.self).visible(when: terminal),
        ]).visible(when: .editingTmuxSession)
        let pages = tree.pages
        XCTAssertEqual(pages.map { $0.page.identifier }, ["general.startup", "profiles.text.cursor"], "In order")
        XCTAssertEqual(pages.first?.icon, .plus)
        let cursor = try XCTUnwrap(pages.last)
        XCTAssertEqual(cursor.identifierPath, ["profiles", "profiles.text.cursor"])
        let visible = try XCTUnwrap(cursor.visibleCondition)
        let context = FakeSettingsConditionContext()
        context.isEditingTmuxSession = true
        XCTAssertTrue(visible.evaluate(in: context))
        context.profileType = .browser
        XCTAssertFalse(visible.evaluate(in: context), "The page's own condition applies")
        context.profileType = .terminal
        context.isEditingTmuxSession = false
        XCTAssertFalse(visible.evaluate(in: context), "So does its category's")

        let topLevel = SettingsCategory.page(CursorPage.self)
        XCTAssertEqual(topLevel.pages.first?.identifierPath, ["profiles.text.cursor"])
        XCTAssertNil(topLevel.pages.first?.visibleCondition)
    }

    func testValidationReportsDuplicateNodeIdentifiersOncePerPage() {
        final class PageA: SettingsPage {
            static let identifier = "a"
            static let title = resource("Settings.A")
            static let scope = SettingReference.Scope.global
            func define() -> [SettingsNode] {
                [.button(resource("Settings.A.go"), id: "go") { _ in },
                 .button(resource("Settings.A.again"), id: "go") { _ in }]
            }
        }
        final class PageB: SettingsPage {
            static let identifier = "b"
            static let title = resource("Settings.B")
            static let scope = SettingReference.Scope.global
            func define() -> [SettingsNode] { [.button(resource("Settings.B.go"), id: "go") { _ in }] }
        }
        let tree: [SettingsCategory] = [.page(PageA.self), .page(PageB.self),
                                        .category("again", resource("Settings.Again"), [.page(PageA.self)])]
        XCTAssertEqual(SettingsPageValidation.problems(in: tree), [
            "a: used by more than one place",
            "a: node identifier go is used more than once",
            "b: node identifier go is also used by a",
        ])
    }

    func testDefineStabilityNoticesChangedConditionsAndItems() {
        final class Flaky: SettingsPage {
            static let identifier = "flaky"
            static let title = resource("Settings.Flaky")
            static let scope = SettingReference.Scope.profile
            var calls = 0
            func define() -> [SettingsNode] {
                calls += 1
                let tag = calls
                return [.checkbox(resource("Settings.Flaky.blink"), .blinkingCursor)
                            .enabled(when: tag == 1 ? .editingTmuxSession : .editingCurrentSession),
                        .popup(.cursorType, [.item(resource("Settings.Flaky.box"), tag: tag)])]
            }
        }
        XCTAssertEqual(SettingsPageValidation.problems(in: Flaky.self),
                       ["flaky: define() returned a different tree the second time"])
    }

    func testValidationAcceptsAGoodTree() {
        let tree: [SettingsCategory] = [
            .category("profiles", resource("Settings.Profiles"), profileScoped: true, [.page(CursorPage.self)]),
            .page(GlobalPage.self),
        ]
        XCTAssertEqual(SettingsPageValidation.problems(in: tree, context: FakeSettingsConditionContext()), [])
    }

    func testValidationReportsTreeProblems() {
        let tree: [SettingsCategory] = [
            .category("profiles", "Bare category", profileScoped: true, [.page(GlobalPage.self)]),
            .category("general.startup", resource("Settings.Dup"), []),
            SettingsCategory(identifier: "classic", title: "Bare placeholder", content: .classic(.pane(.advanced))),
        ]
        XCTAssertEqual(Set(SettingsPageValidation.problems(in: tree)), [
            "general.startup: used by more than one place",
            "profiles: the string “Bare category” needs a key starting with Settings.",
            "general.startup: a global page in a profile-scoped category",
            "general.startup: a category with nothing in it",
            "classic: the string “Bare placeholder” needs a key starting with Settings.",
        ])
    }

    func testValidationReportsPageProblems() {
        let problems = SettingsPageValidation.problems(in: SloppyPage.self, context: FakeSettingsConditionContext())
        let prefix = "needs a key starting with Settings."
        XCTAssertEqual(Set(problems), [
            "sloppy: Bare literal: hiddenFromActions belong on a control, not here",
            "sloppy: define() returned a different tree the second time",
            "sloppy: the string “Sloppy title” \(prefix)",
            "sloppy: the string “Bare literal” \(prefix)",
            "sloppy: the string “Another bare literal” \(prefix)",
            "sloppy: the string “Bare suggestion” \(prefix)",
            "sloppy: the string “Bare lazy item” \(prefix)",
        ])
        XCTAssertFalse(SettingsPageValidation.problems(in: SloppyPage.self).contains { $0.contains("Bare lazy item") },
                       "Lazy items are built only when given a context")
    }
}
