//
//  iTermStatusBarSnippetMenuComponentTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarSnippetMenuComponent, the status
//  bar component labeled “Send Snippet…” that opens a menu of the user's
//  snippets when clicked. Its class name is saved in profiles (a status bar
//  layout names each component's class), so the tests load it by that name as
//  well as making it directly. They pin the texts and icon shown in the setup
//  UI, the label, how clicks are handled, when the component counts as empty,
//  the menu it opens and the “Edit Snippets…” item's message to the delegate.
//
//  Nothing is put on screen. While a test clicks the component, NSMenu's
//  -popUpMenuPositioningItem:atLocation:inView: is replaced by an
//  implementation that records its arguments and returns at once, and the
//  original is put back afterwards.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// One call of NSMenu's -popUpMenuPositioningItem:atLocation:inView: as the
// replacement recorded it.
private struct SnippetMenuPopUpCall {
    var menu: NSMenu
    var item: NSMenuItem?
    var location: NSPoint
    var view: NSView?
}

private final class SnippetMenuPopUpRecorder {
    var calls = [SnippetMenuPopUpCall]()
}

// A stand-in for the component's delegate. It answers only the messages the
// component sends in these tests: the text color the text component asks for
// when its delegate is set, and the request to edit snippets.
private final class SnippetMenuTestDelegate: NSObject {
    var editRequests = [AnyObject]()

    @objc(statusBarComponentDefaultTextColor)
    func statusBarComponentDefaultTextColor() -> NSColor? {
        return nil
    }

    @objc(statusBarComponentEditSnippets:)
    func statusBarComponentEditSnippets(_ component: AnyObject) {
        editRequests.append(component)
    }
}

final class iTermStatusBarSnippetMenuComponentTests: XCTestCase {
    private let unitClassName = "iTermStatusBarSnippetMenuComponent"
    private let label = "Send Snippet…"

    private func makeComponent() -> iTermStatusBarSnippetMenuComponent {
        return iTermStatusBarSnippetMenuComponent(configuration: [.knobValues: [String: Any]()], scope: nil)
    }

    // Runs body while NSMenu's pop-up method is replaced by a recorder, and
    // puts the original back.
    private func recordingPopUps(_ body: (SnippetMenuPopUpRecorder) throws -> Void) throws {
        let recorder = SnippetMenuPopUpRecorder()
        let selector = #selector(NSMenu.popUp(positioning:at:in:))
        let method = try XCTUnwrap(class_getInstanceMethod(NSMenu.self, selector))
        let popUp: @convention(block) (NSMenu, NSMenuItem?, NSPoint, NSView?) -> Bool = { menu, item, location, view in
            recorder.calls.append(SnippetMenuPopUpCall(menu: menu, item: item, location: location, view: view))
            return false
        }
        let popUpIMP = imp_implementationWithBlock(popUp)
        let original = method_setImplementation(method, popUpIMP)
        defer {
            method_setImplementation(method, original)
            imp_removeBlock(popUpIMP)
        }
        try body(recorder)
    }

    // The titles of the menu that the snippets menu controller builds on its
    // own, which the component's menu begins with.
    private func snippetsMenuTitles() -> [String] {
        let menu = NSMenu()
        let controller = iTermSnippetsMenuController()
        controller.menu = menu
        return menu.items.map(\.title)
    }

    // A view inside another view, as a status bar component's view is.
    private func viewWithSuperview() -> (view: NSView, superview: NSView) {
        let superview = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 22))
        let view = NSView(frame: NSRect(x: 10, y: 0, width: 100, height: 22))
        superview.addSubview(view)
        return (view, superview)
    }

    // Checks the menu that one recorded call opened.
    private func checkMenu(_ call: SnippetMenuPopUpCall,
                           component: iTermStatusBarSnippetMenuComponent,
                           file: StaticString = #filePath,
                           line: UInt = #line) throws {
        let items = call.menu.items
        XCTAssertEqual(items.map(\.title), snippetsMenuTitles() + ["", "Edit Snippets…"], file: file, line: line)
        XCTAssertTrue(call.item === items.first, file: file, line: line)
        XCTAssertEqual(call.location, .zero, file: file, line: line)
        let separator = try XCTUnwrap(items.dropLast().last, file: file, line: line)
        XCTAssertTrue(separator.isSeparatorItem, file: file, line: line)
        let edit = try XCTUnwrap(items.last, file: file, line: line)
        XCTAssertEqual(edit.action, NSSelectorFromString("editSnippets:"), file: file, line: line)
        XCTAssertTrue(edit.target === component, file: file, line: line)
        XCTAssertEqual(edit.keyEquivalent, "", file: file, line: line)
    }

    // MARK: - The class name

    func testTheClassIsFoundByItsSavedName() throws {
        let found: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(found == iTermStatusBarSnippetMenuComponent.self)
        XCTAssertEqual(NSStringFromClass(iTermStatusBarSnippetMenuComponent.self), unitClassName)
        XCTAssertTrue(class_getSuperclass(found) == iTermStatusBarTextComponent.self)
        let checked: AnyClass = try XCTUnwrap(StatusBarComponentClass.named(unitClassName))
        XCTAssertTrue(checked == iTermStatusBarSnippetMenuComponent.self)
    }

    func testTheIdentifierNamesTheClass() {
        XCTAssertEqual(makeComponent().statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarSnippetMenuComponent")
    }

    // The base class's description names the class.
    func testTheDescriptionNamesTheClass() {
        let description = makeComponent().description
        XCTAssertTrue(description.hasPrefix("<iTermStatusBarSnippetMenuComponent: 0x"), description)
        XCTAssertTrue(description.contains(" priority="), description)
    }

    // Dragging a component in the status bar setup archives its factory,
    // which saves the class name and finds the class by that name when
    // unarchived.
    func testTheFactoryArchiveFindsItByName() throws {
        let factory = iTermStatusBarBuiltInComponentFactory(with: iTermStatusBarSnippetMenuComponent.self)
        let data = try NSKeyedArchiver.archivedData(withRootObject: factory, requiringSecureCoding: true)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        XCTAssertTrue(objects.contains { ($0 as? String) == unitClassName })

        let decoded = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(ofClass: iTermStatusBarBuiltInComponentFactory.self,
                                                                       from: data))
        XCTAssertEqual(decoded.componentDescription(), unitClassName)
        let component = decoded.newComponent(withKnobs: [:], layoutAlgorithm: .stable, scope: nil)
        XCTAssertTrue(component is iTermStatusBarSnippetMenuComponent)
    }

    // A profile's status bar layout names the class; the layout writes the
    // same name back.
    func testALayoutLoadsItByNameAndSavesTheName() throws {
        let saved: [String: Any] = [
            "components": [["class": unitClassName,
                            "configuration": ["knobs": [String: Any]()]]]
        ]
        let layout = iTermStatusBarLayout(dictionary: saved, scope: nil)
        XCTAssertEqual(layout.components.count, 1)
        XCTAssertTrue(layout.components.first is iTermStatusBarSnippetMenuComponent)

        let components = try XCTUnwrap(layout.dictionaryValue()["components"] as? [[String: Any]])
        XCTAssertEqual(components.first?["class"] as? String, unitClassName)
    }

    // MARK: - What the setup UI shows

    // The icon is the app's snippet icon, looked up for the component's class.
    func testTheIcon() throws {
        let icon = try XCTUnwrap(makeComponent().statusBarComponentIcon())
        let expected = NSImage.it_cacheableImageNamed("StatusBarIconSnippet",
                                                      for: iTermStatusBarSnippetMenuComponent.self)
        XCTAssertTrue(icon === expected)
    }

    func testTheShortDescription() {
        XCTAssertEqual(makeComponent().statusBarComponentShortDescription(), "Snippets Menu")
    }

    func testTheDetailedDescription() {
        XCTAssertEqual(makeComponent().statusBarComponentDetailedDescription(),
                       "When clicked, opens a menu of snippets. Snippets are saved text strings that can be pasted quickly.")
    }

    func testTheExemplar() {
        let exemplar = makeComponent().statusBarComponentExemplar(withBackgroundColor: .black,
                                                                  textColor: .white)
        XCTAssertEqual(exemplar as? String, "Snippet…")
    }

    func testItCanStretch() {
        XCTAssertTrue(makeComponent().statusBarComponentCanStretch())
    }

    // MARK: - The label

    // -stringValue is the component's own method, reached here by its
    // selector.
    func testTheStringValue() {
        let value = makeComponent().perform(NSSelectorFromString("stringValue"))?.takeUnretainedValue()
        XCTAssertEqual(value as? String, label)
    }

    // The label is the same whatever the width.
    func testTheStringForTheCurrentWidth() {
        XCTAssertEqual(makeComponent().stringValueForCurrentWidth(), label)
    }

    func testTheStringVariants() {
        XCTAssertEqual(makeComponent().stringVariants, [label])
    }

    // The label is not offered for copying.
    func testItHasNoCopyableString() {
        XCTAssertNil(makeComponent().statusBarComponentCopyableString())
    }

    // MARK: - Clicks

    func testItHandlesClicks() {
        XCTAssertTrue(makeComponent().statusBarComponentHandlesClicks())
    }

    func testItHandlesMouseDown() {
        XCTAssertTrue(makeComponent().statusBarComponentHandlesMouseDown())
    }

    // Empty means the user has no snippets, whatever the label says.
    func testItIsEmptyExactlyWhenThereAreNoSnippets() {
        XCTAssertEqual(makeComponent().statusBarComponentIsEmpty(),
                       iTermSnippetsModel.sharedInstance().snippets.isEmpty)
    }

    // A click opens the snippets menu, followed by a separator and an item
    // that edits snippets, positioned at its first item at the origin of the
    // view that holds the clicked view.
    func testAClickOpensTheSnippetsMenu() throws {
        let component = makeComponent()
        let (view, superview) = viewWithSuperview()
        try recordingPopUps { recorder in
            component.statusBarComponentDidClick(with: view)
            XCTAssertEqual(recorder.calls.count, 1)
            let call = try XCTUnwrap(recorder.calls.first)
            XCTAssertTrue(call.view === superview)
            try checkMenu(call, component: component)
        }
    }

    func testAMouseDownOpensTheSnippetsMenu() throws {
        let component = makeComponent()
        let (view, superview) = viewWithSuperview()
        try recordingPopUps { recorder in
            component.statusBarComponentMouseDown(with: view)
            XCTAssertEqual(recorder.calls.count, 1)
            let call = try XCTUnwrap(recorder.calls.first)
            XCTAssertTrue(call.view === superview)
            try checkMenu(call, component: component)
        }
    }

    // A view with no superview still opens the menu, in no view.
    func testAViewWithoutASuperviewOpensTheMenuInNoView() throws {
        let component = makeComponent()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        try recordingPopUps { recorder in
            component.statusBarComponentDidClick(with: view)
            XCTAssertEqual(recorder.calls.count, 1)
            let call = try XCTUnwrap(recorder.calls.first)
            XCTAssertNil(call.view)
            try checkMenu(call, component: component)
        }
    }

    // The menu a click opens holds a snippet whose tag names a folder made
    // by an earlier snippet's longer tag, in that folder's submenu after a
    // separator. The snippets model is changed through its instance variable
    // `_snippets`, which writes nothing to disk, and the original list is put
    // back afterwards.
    func testTheMenuHoldsASnippetTaggedLikeAnEarlierFolder() throws {
        let model = iTermSnippetsModel.sharedInstance()
        let saved = model.snippets as NSArray
        defer {
            model.setValue(NSMutableArray(array: saved as [AnyObject]), forKey: "_snippets")
            iTermSnippetsDidChangeNotification.fullReplacement().post()
        }
        let snippets = [("Nested", "f/g"), ("Alone", "f")].map { title, tag in
            iTermSnippet(title: title,
                         value: "value of \(title)",
                         guid: UUID().uuidString,
                         tags: [tag],
                         escaping: .none,
                         version: iTermSnippet.currentVersion())
        }
        model.setValue(NSMutableArray(array: snippets), forKey: "_snippets")
        iTermSnippetsDidChangeNotification.fullReplacement().post()

        let component = makeComponent()
        let (view, _) = viewWithSuperview()
        try recordingPopUps { recorder in
            component.statusBarComponentDidClick(with: view)
            let call = try XCTUnwrap(recorder.calls.first)
            let folder = try XCTUnwrap(call.menu.items.first { $0.title == "f" }?.submenu)
            XCTAssertEqual(folder.items.map { $0.isSeparatorItem ? "-" : $0.title }, ["g", "-", "Alone"])
            XCTAssertTrue(folder.items.last?.representedObject as? iTermSnippet === snippets[1])
        }
    }

    // MARK: - Editing snippets

    // The “Edit Snippets…” item sends -editSnippets: to the component, which
    // asks its delegate to edit snippets.
    func testEditSnippetsAsksTheDelegate() throws {
        let application: NSApplication = try XCTUnwrap(NSApp)
        let component = makeComponent()
        let delegate = SnippetMenuTestDelegate()
        component.setValue(delegate, forKey: "delegate")
        XCTAssertTrue(application.sendAction(NSSelectorFromString("editSnippets:"), to: component, from: nil))
        XCTAssertEqual(delegate.editRequests.count, 1)
        XCTAssertTrue(delegate.editRequests.first === component)
        component.setValue(nil, forKey: "delegate")
    }
}
