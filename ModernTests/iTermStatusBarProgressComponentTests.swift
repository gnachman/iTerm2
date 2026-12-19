//
//  iTermStatusBarProgressComponentTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarProgressComponent, the status bar
//  component that shows the progress of a paste in a session's status bar.
//  The paste view manager puts it in the status bar's temporary right slot;
//  its view is the view of a mini PasteViewController (MiniPasteView.xib),
//  made the first time the status bar asks for it.
//
//  A status bar layout names each component's class, so the tests also load
//  the component by that name. They pin the sizes and texts the status bar
//  and its setup UI read, the two methods that refuse to answer, the view and
//  what is passed to it, the remaining length, the keystroke passthrough
//  control and its hint, the label color update, and the messages the
//  component sends its progress delegate.
//
//  Nothing is put on screen: the window used for the hint is never ordered
//  in.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// A stand-in for the component's progress delegate that records each message.
private final class ProgressComponentTestDelegate: NSObject, iTermStatusBarProgressComponentDelegate {
    var cancels = 0
    var passthroughs = [Bool]()

    func statusBarProgressComponentDidCancel() {
        cancels += 1
    }

    func statusBarProgressComponentDidSetKeystrokePassthrough(_ on: Bool) {
        passthroughs.append(on)
    }
}

final class iTermStatusBarProgressComponentTests: XCTestCase {
    private let unitClassName = "iTermStatusBarProgressComponent"

    private func makeComponent() -> iTermStatusBarProgressComponent {
        return iTermStatusBarProgressComponent(configuration: [.knobValues: [String: Any]()], scope: nil)
    }

    private func makePasteContext() throws -> NSObject {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("PasteContext"))
        return try XCTUnwrap(cls as? NSObject.Type).init()
    }

    // The view controller that owns a component's view. NSViewController
    // makes itself the next responder of its view.
    private func controller(of view: NSView,
                            file: StaticString = #filePath,
                            line: UInt = #line) throws -> PasteViewController {
        return try XCTUnwrap(view.nextResponder as? PasteViewController, file: file, line: line)
    }

    private func progressIndicator(in view: NSView,
                                   file: StaticString = #filePath,
                                   line: UInt = #line) throws -> NSProgressIndicator {
        let indicators = view.subviews.compactMap { $0 as? NSProgressIndicator }
        XCTAssertEqual(indicators.count, 1, file: file, line: line)
        return try XCTUnwrap(indicators.first, file: file, line: line)
    }

    private func label(in view: NSView,
                       file: StaticString = #filePath,
                       line: UInt = #line) throws -> NSTextField {
        let labels = view.subviews.compactMap { $0 as? NSTextField }
        XCTAssertEqual(labels.count, 1, file: file, line: line)
        return try XCTUnwrap(labels.first, file: file, line: line)
    }

    // The button in the view whose action is the named selector.
    private func button(in view: NSView,
                        action: String,
                        file: StaticString = #filePath,
                        line: UInt = #line) throws -> NSButton {
        let buttons = view.subviews.compactMap { $0 as? NSButton }.filter {
            $0.action == NSSelectorFromString(action)
        }
        XCTAssertEqual(buttons.count, 1, file: file, line: line)
        return try XCTUnwrap(buttons.first, file: file, line: line)
    }

    // Sends a button's action to its target, as a click would.
    private func press(_ button: NSButton, file: StaticString = #filePath, line: UInt = #line) throws {
        let action = try XCTUnwrap(button.action, file: file, line: line)
        let application = try XCTUnwrap(NSApp, file: file, line: line)
        XCTAssertTrue(application.sendAction(action, to: button.target, from: button), file: file, line: line)
    }

    // MARK: - The class name

    func testTheClassIsFoundByItsSavedName() throws {
        let found: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(found == iTermStatusBarProgressComponent.self)
        XCTAssertEqual(NSStringFromClass(iTermStatusBarProgressComponent.self), unitClassName)
        XCTAssertTrue(class_getSuperclass(found) == iTermStatusBarBaseComponent.self)
        let checked: AnyClass = try XCTUnwrap(StatusBarComponentClass.named(unitClassName))
        XCTAssertTrue(checked == iTermStatusBarProgressComponent.self)
    }

    func testTheIdentifierNamesTheClass() {
        XCTAssertEqual(makeComponent().statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarProgressComponent")
    }

    // The base class's description names the class.
    func testTheDescriptionNamesTheClass() {
        let description = makeComponent().description
        XCTAssertTrue(description.hasPrefix("<iTermStatusBarProgressComponent: 0x"), description)
        XCTAssertTrue(description.contains(" priority="), description)
    }

    // Dragging a component in the status bar setup archives its factory,
    // which saves the class name and finds the class by that name when
    // unarchived.
    func testTheFactoryArchiveFindsItByName() throws {
        let factory = iTermStatusBarBuiltInComponentFactory(with: iTermStatusBarProgressComponent.self)
        let data = try NSKeyedArchiver.archivedData(withRootObject: factory, requiringSecureCoding: true)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        XCTAssertTrue(objects.contains { ($0 as? String) == unitClassName })

        let decoded = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(ofClass: iTermStatusBarBuiltInComponentFactory.self,
                                                                       from: data))
        XCTAssertEqual(decoded.componentDescription(), unitClassName)
        let component = decoded.newComponent(withKnobs: [:], layoutAlgorithm: .stable, scope: nil)
        XCTAssertTrue(component is iTermStatusBarProgressComponent)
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
        XCTAssertTrue(layout.components.first is iTermStatusBarProgressComponent)

        let components = try XCTUnwrap(layout.dictionaryValue()["components"] as? [[String: Any]])
        XCTAssertEqual(components.first?["class"] as? String, unitClassName)
    }

    // The delegate protocol keeps its runtime name, inherits NSObject's
    // protocol, and requires its two methods with these encodings.
    func testTheDelegateProtocolKeepsItsName() throws {
        let proto = try XCTUnwrap(NSProtocolFromString("iTermStatusBarProgressComponentDelegate"))
        XCTAssertTrue(protocol_conformsToProtocol(proto, NSObjectProtocol.self))
        XCTAssertTrue(class_conformsToProtocol(ProgressComponentTestDelegate.self, proto))
        let cancel = protocol_getMethodDescription(proto,
                                                   NSSelectorFromString("statusBarProgressComponentDidCancel"),
                                                   true,
                                                   true)
        XCTAssertNotNil(cancel.name)
        XCTAssertEqual(cancel.types.map { String(cString: $0) }, "v16@0:8")
        let passthrough = protocol_getMethodDescription(proto,
                                                        NSSelectorFromString("statusBarProgressComponentDidSetKeystrokePassthrough:"),
                                                        true,
                                                        true)
        XCTAssertNotNil(passthrough.name)
        XCTAssertEqual(passthrough.types.map { String(cString: $0) }, "v20@0:8B16")
    }

    // MARK: - What the status bar and its setup UI read

    func testTheMinimumWidth() {
        XCTAssertEqual(makeComponent().statusBarComponentMinimumWidth(), 125)
    }

    func testThePreferredWidth() {
        XCTAssertEqual(makeComponent().statusBarComponentPreferredWidth(), 200)
    }

    func testItCanStretch() {
        XCTAssertTrue(makeComponent().statusBarComponentCanStretch())
    }

    // The icon is the app's paste icon, looked up for the component's class.
    func testTheIcon() throws {
        let icon = try XCTUnwrap(makeComponent().statusBarComponentIcon())
        let expected = NSImage.it_cacheableImageNamed("StatusBarIconPaste",
                                                      for: iTermStatusBarProgressComponent.self)
        XCTAssertTrue(icon === expected)
    }

    func testTheShortDescription() {
        XCTAssertEqual(makeComponent().statusBarComponentShortDescription(), "Progress Indicator")
    }

    // The component is not offered in the setup UI, and asking for its
    // detailed description raises an unrecognized selector exception.
    func testTheDetailedDescriptionRaises() {
        let component = makeComponent()
        do {
            _ = try ObjCTry { component.statusBarComponentDetailedDescription() }
            XCTFail("No exception was raised")
        } catch {
            let error = error as NSError
            XCTAssertEqual(error.domain, NSExceptionName.invalidArgumentException.rawValue)
            XCTAssertTrue(error.localizedFailureReason?.contains("-[iTermStatusBarProgressComponent statusBarComponentDetailedDescription]: unrecognized selector") ?? false,
                          error.localizedFailureReason ?? "no reason")
        }
    }

    // Asking for the exemplar raises an unrecognized selector exception too.
    func testTheExemplarRaises() {
        let component = makeComponent()
        do {
            _ = try ObjCTry { component.statusBarComponentExemplar(withBackgroundColor: .black, textColor: .white) }
            XCTFail("No exception was raised")
        } catch {
            let error = error as NSError
            XCTAssertEqual(error.domain, NSExceptionName.invalidArgumentException.rawValue)
            XCTAssertTrue(error.localizedFailureReason?.contains("-[iTermStatusBarProgressComponent statusBarComponentExemplarWithBackgroundColor:textColor:]: unrecognized selector") ?? false,
                          error.localizedFailureReason ?? "no reason")
        }
    }

    // The component has no knobs, not even the base class's priority knob.
    func testItHasNoKnobs() {
        XCTAssertTrue(makeComponent().statusBarComponentKnobs().isEmpty)
    }

    // MARK: - The properties

    func testANewComponentHasNoContextLengthOrDelegate() {
        let component = makeComponent()
        XCTAssertNil(component.value(forKey: "pasteContext"))
        XCTAssertEqual(component.bufferLength, 0)
        XCTAssertNil(component.progressDelegate)
    }

    func testThePropertiesKeepWhatIsSet() throws {
        let component = makeComponent()
        let context = try makePasteContext()
        component.setValue(context, forKey: "pasteContext")
        XCTAssertTrue(component.value(forKey: "pasteContext") as AnyObject === context)
        component.bufferLength = Int32.max
        XCTAssertEqual(component.bufferLength, Int32.max)
        component.bufferLength = Int32.min
        XCTAssertEqual(component.bufferLength, Int32.min)
        let delegate = ProgressComponentTestDelegate()
        component.progressDelegate = delegate
        XCTAssertTrue(component.progressDelegate === delegate)
    }

    // The component does not keep its progress delegate alive.
    func testTheProgressDelegateIsWeak() {
        let component = makeComponent()
        autoreleasepool {
            let delegate = ProgressComponentTestDelegate()
            component.progressDelegate = delegate
            XCTAssertNotNil(component.progressDelegate)
        }
        XCTAssertNil(component.progressDelegate)
    }

    // MARK: - The view

    // The view is made once, from the mini paste view, with the paste context
    // and buffer length the component had then, and the component as the
    // view controller's delegate.
    func testTheViewIsMadeOnceFromTheMiniPasteView() throws {
        let component = makeComponent()
        let context = try makePasteContext()
        component.setValue(context, forKey: "pasteContext")
        component.bufferLength = 300
        let view = component.statusBarComponentView()
        XCTAssertTrue(component.statusBarComponentView() === view)
        XCTAssertEqual(view.frame.size, NSSize(width: 334, height: 18))

        let controller = try controller(of: view)
        XCTAssertTrue(controller.mini)
        XCTAssertTrue(controller.delegate === component)
        XCTAssertTrue(controller.value(forKey: "pasteContext_") as AnyObject === context)
        XCTAssertEqual(controller.remainingLength, 300)
        XCTAssertEqual(component.remainingLength, 300)

        // Changes after the view is made do not reach it.
        component.bufferLength = 7
        XCTAssertEqual(component.remainingLength, 300)
    }

    // Sizing the view sets its width and a height of 18 and keeps its origin.
    func testSizingTheViewSetsItsWidthAndAHeightOf18() {
        let component = makeComponent()
        let view = component.statusBarComponentView()
        view.frame = NSRect(x: 3, y: 4, width: 50, height: 60)
        component.statusBarComponentSizeView(view, toFitWidth: 150)
        XCTAssertEqual(view.frame, NSRect(x: 3, y: 4, width: 150, height: 18))
    }

    // MARK: - The remaining length

    // Before the view is made there is nothing to hold the remaining length:
    // it reads 0 and a value set is lost.
    func testTheRemainingLengthIsZeroAndIgnoredBeforeTheViewIsMade() {
        let component = makeComponent()
        component.bufferLength = 100
        XCTAssertEqual(component.remainingLength, 0)
        component.remainingLength = 40
        XCTAssertEqual(component.remainingLength, 0)
    }

    // The remaining length goes to the view controller, whose progress bar
    // shows the part of the buffer already sent.
    func testTheRemainingLengthReachesTheProgressBar() throws {
        let component = makeComponent()
        component.bufferLength = 200
        let view = component.statusBarComponentView()
        component.remainingLength = 50
        XCTAssertEqual(component.remainingLength, 50)
        XCTAssertEqual(try controller(of: view).remainingLength, 50)
        XCTAssertEqual(try progressIndicator(in: view).doubleValue, 0.75, accuracy: 1e-9)
    }

    // MARK: - The keystroke passthrough control

    // Waiting for a prompt shows the control that sends keystrokes to the
    // terminal; it is hidden otherwise. Before the view is made the message
    // does nothing.
    func testWaitingForPromptShowsThePassthroughButton() throws {
        let component = makeComponent()
        component.setWaitingForPrompt(true)
        let view = component.statusBarComponentView()
        let passthrough = try button(in: view, action: "toggleKeystrokePassthrough:")
        XCTAssertTrue(passthrough.isHidden)
        component.setWaitingForPrompt(true)
        XCTAssertFalse(passthrough.isHidden)
        component.setWaitingForPrompt(false)
        XCTAssertTrue(passthrough.isHidden)
    }

    // The “typing is queued” hint appears in the window's content view while
    // the passthrough control is shown.
    func testTheKeystrokeQueuedHintAppearsInTheWindow() throws {
        let component = makeComponent()
        component.showKeystrokeQueuedHint()
        let view = component.statusBarComponentView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        let content = try XCTUnwrap(window.contentView)
        content.addSubview(view)
        component.setWaitingForPrompt(true)
        XCTAssertFalse(content.subviews.contains { $0 is PasteQueuedHintView })

        component.showKeystrokeQueuedHint()
        XCTAssertEqual(content.subviews.filter { $0 is PasteQueuedHintView }.count, 1)

        // Hiding the control cancels the hint's timer.
        component.setWaitingForPrompt(false)
        view.removeFromSuperview()
    }

    // MARK: - The label color

    // A change of the default text color updates the view controller's
    // colors: a bright label gets a dark progress bar and a dark label a light
    // one. Before the view is made the message does nothing.
    func testTheDefaultTextColorChangeUpdatesTheProgressBar() throws {
        let component = makeComponent()
        component.statusBarDefaultTextColorDidChange()
        let view = component.statusBarComponentView()
        let indicator = try progressIndicator(in: view)
        let text = try label(in: view)
        XCTAssertNil(indicator.appearance)

        text.textColor = .white
        component.statusBarDefaultTextColorDidChange()
        XCTAssertEqual(indicator.appearance?.name, .darkAqua)

        text.textColor = .black
        component.statusBarDefaultTextColorDidChange()
        XCTAssertEqual(indicator.appearance?.name, .aqua)
    }

    // MARK: - Messages to the progress delegate

    // The view's Cancel button reaches the component, which tells its
    // progress delegate.
    func testCancelTellsTheProgressDelegate() throws {
        let protocolName = "PasteViewControllerDelegate"
        let pasteViewControllerDelegate = try XCTUnwrap(NSProtocolFromString(protocolName))
        XCTAssertTrue(class_conformsToProtocol(iTermStatusBarProgressComponent.self, pasteViewControllerDelegate))

        let component = makeComponent()
        let delegate = ProgressComponentTestDelegate()
        component.progressDelegate = delegate
        let view = component.statusBarComponentView()
        try press(try button(in: view, action: "cancel:"))
        XCTAssertEqual(delegate.cancels, 1)
        XCTAssertEqual(delegate.passthroughs, [])
    }

    // The passthrough control's state reaches the progress delegate.
    func testThePassthroughButtonTellsTheProgressDelegate() throws {
        let component = makeComponent()
        let delegate = ProgressComponentTestDelegate()
        component.progressDelegate = delegate
        let view = component.statusBarComponentView()
        component.setWaitingForPrompt(true)
        let passthrough = try button(in: view, action: "toggleKeystrokePassthrough:")
        passthrough.state = .on
        try press(passthrough)
        passthrough.state = .off
        try press(passthrough)
        XCTAssertEqual(delegate.passthroughs, [true, false])
        XCTAssertEqual(delegate.cancels, 0)
    }
}
