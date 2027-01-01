//
//  iTermWindowShortcutLabelTitlebarAccessoryViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermWindowShortcutLabelTitlebarAccessoryViewController,
//  the title bar accessory that shows a window's switching shortcut (such as
//  ⌥⌘3) at the right of the title bar. A terminal window creates it from
//  iTermWindowShortcutAccessoryView.xib, sets its ordinal (the window
//  number), its title bar style and whether its window is main. It also has
//  three class methods: the modifier keys of the window-switching setting as
//  text, the label's text for a window number, and the title bar style for a
//  window type.
//
//  The label is reached through the view's subviews and through the nib's
//  outlet name, `_label`. The window-switching setting is changed only in
//  the test host's own defaults suite and restored after each test. No test
//  puts the view in a window.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermWindowShortcutLabelTitlebarAccessoryViewControllerTests: XCTestCase {
    private typealias Controller = iTermWindowShortcutLabelTitlebarAccessoryViewController

    private let key = kPreferenceKeySwitchWindowModifier
    // What the test host's defaults held for the key before the test, or nil
    // when the key was not set there.
    private var savedValue: Any?

    override func setUp() {
        super.setUp()
        savedValue = persistentValue()
    }

    override func tearDown() {
        // Passing nil removes the key, which restores its default.
        iTermPreferences.setObject(savedValue, forKey: key)
        super.tearDown()
    }

    // MARK: - Helpers

    // Reads the key from the persistent domain only, so that a default value
    // is not mistaken for one that was written.
    private func persistentValue() -> Any? {
        let domain = iTermUserDefaults.customSuiteName() ?? Bundle.main.bundleIdentifier ?? ""
        return iTermUserDefaults.userDefaults().persistentDomain(forName: domain)?[key]
    }

    private func setModifier(_ tag: iTermPreferencesModifierTag) {
        iTermPreferences.setInt(tag.rawValue, forKey: key)
    }

    // Makes a controller the way a terminal window does, from the nib, without
    // loading its view.
    private func makeController() -> Controller {
        return Controller(nibName: "iTermWindowShortcutAccessoryView",
                          bundle: Bundle(for: Controller.self))
    }

    // The label, found as the view's only text field. This loads the view.
    private func label(_ controller: Controller) throws -> NSTextField {
        let fields = controller.view.subviews.compactMap { $0 as? NSTextField }
        XCTAssertEqual(fields.count, 1, "The view holds one text field")
        return try XCTUnwrap(fields.first)
    }

    private func string(forOrdinal ordinal: Int32) -> (String?, Bool) {
        // Start from the value the method must not leave behind, so that a
        // method that forgets to set it is caught.
        var deemphasized = ObjCBool(ordinal == 0)
        // SWIFT-MIGRATION-UNSAFE(system): +stringForOrdinal:deemphasized: returns its second result through a BOOL * out parameter.
        let result = Controller.string(forOrdinal: ordinal, deemphasized: &deemphasized)
        return (result, deemphasized.boolValue)
    }

    // MARK: - The nib

    func testNibLoadsWithThisClassAsFilesOwnerAndSetsBothOutlets() throws {
        // The xib names the class by this string as its File's Owner.
        let named: AnyClass? = NSClassFromString("iTermWindowShortcutLabelTitlebarAccessoryViewController")
        XCTAssertTrue(named === Controller.self)

        let controller = makeController()
        XCTAssertFalse(controller.isViewLoaded)
        let view = controller.view
        XCTAssertTrue(controller.isViewLoaded)
        let outlet = try XCTUnwrap(controller.value(forKey: "_label") as? NSTextField,
                                   "The nib sets the _label outlet")
        XCTAssertTrue(outlet.superview === view, "The outlet is the text field in the view")
        XCTAssertTrue(try label(controller) === outlet)
        // The xib connects no actions: the label neither sends one nor has a target.
        XCTAssertNil(outlet.action)
        XCTAssertNil(outlet.target)
    }

    func testAwakeFromNibPutsTheAccessoryAtTheRight() {
        let controller = makeController()
        _ = controller.view
        XCTAssertEqual(controller.layoutAttribute, .right)
    }

    func testAwakeFromNibMovesTheLabelUpAndNarrowsIt() throws {
        let controller = makeController()
        // The xib places the label at (0, 3), 62 by 17.
        XCTAssertEqual(try label(controller).frame, NSRect(x: 0, y: 7, width: 56, height: 17))
    }

    func testAwakeFromNibSetsTheTitleBarFont() throws {
        let controller = makeController()
        XCTAssertEqual(try label(controller).font,
                       NSFont.titleBarFont(ofSize: NSFont.systemFontSize))
    }

    // The label is not retained by the controller's outlet: the view, its
    // superview, is what keeps it alive, and taking it out of the view frees
    // it while the controller lives on.
    func testTheViewNotTheControllerKeepsTheLabelAlive() throws {
        let controller = makeController()
        weak var weakLabel: NSTextField?
        try autoreleasepool {
            weakLabel = try label(controller)
        }
        autoreleasepool {
            XCTAssertNotNil(weakLabel, "The view keeps the label alive")
            XCTAssertTrue(weakLabel?.superview === controller.view)
        }
        autoreleasepool {
            weakLabel?.removeFromSuperview()
        }
        XCTAssertNil(weakLabel, "Nothing but the view held the label")
        XCTAssertTrue(controller.view.subviews.isEmpty)
    }

    // MARK: - +modifiersString

    func testModifiersStringForEachSetting() {
        setModifier(.preferenceModifierTagNone)
        XCTAssertNil(Controller.modifiersString())

        setModifier(.preferencesModifierTagEitherCommand)
        XCTAssertEqual(Controller.modifiersString(), "⌘")

        setModifier(.preferencesModifierTagEitherOption)
        XCTAssertEqual(Controller.modifiersString(), "⌥")

        setModifier(.preferencesModifierTagCommandAndOption)
        XCTAssertEqual(Controller.modifiersString(), "⌥⌘")

        setModifier(.preferencesModifierTagLegacyRightControl)
        XCTAssertEqual(Controller.modifiersString(), "^")

        // Every other tag, which the settings do not offer for switching
        // windows, gives an empty string rather than nil.
        for tag: iTermPreferencesModifierTag in [.preferencesModifierTagLeftOption,
                                                 .preferencesModifierTagRightOption,
                                                 .preferencesModifierTagLeftCommand,
                                                 .preferencesModifierTagRightCommand,
                                                 .preferenceModifierTagFunction,
                                                 .preferencesModifierTagLeftControl,
                                                 .preferencesModifierTagRightControl] {
            setModifier(tag)
            XCTAssertEqual(Controller.modifiersString(), "", "tag \(tag.rawValue)")
        }

        // With the key unset, the default is command and option together.
        iTermPreferences.setObject(nil, forKey: key)
        XCTAssertEqual(Controller.modifiersString(), "⌥⌘")
    }

    // MARK: - +stringForOrdinal:deemphasized:

    func testStringForOrdinalZeroIsEmpty() {
        setModifier(.preferencesModifierTagCommandAndOption)
        let (text, deemphasized) = string(forOrdinal: 0)
        XCTAssertEqual(text, "")
        XCTAssertFalse(deemphasized)

        setModifier(.preferenceModifierTagNone)
        let (textWithoutModifier, deemphasizedWithoutModifier) = string(forOrdinal: 0)
        XCTAssertEqual(textWithoutModifier, "")
        XCTAssertFalse(deemphasizedWithoutModifier)
    }

    func testStringForOrdinalPrefixesTheModifiers() {
        setModifier(.preferencesModifierTagCommandAndOption)
        for (ordinal, expected) in [(Int32(1), "⌥⌘1"), (9, "⌥⌘9"), (-1, "⌥⌘-1")] {
            let (text, deemphasized) = string(forOrdinal: ordinal)
            XCTAssertEqual(text, expected)
            XCTAssertFalse(deemphasized, "ordinal \(ordinal)")
        }
        setModifier(.preferencesModifierTagEitherCommand)
        XCTAssertEqual(string(forOrdinal: 4).0, "⌘4")
    }

    func testStringForOrdinalTenAndAboveIsTheBareNumberDeemphasized() {
        setModifier(.preferencesModifierTagCommandAndOption)
        for (ordinal, expected) in [(Int32(10), "10"), (11, "11"), (123, "123"), (Int32.max, "2147483647")] {
            let (text, deemphasized) = string(forOrdinal: ordinal)
            XCTAssertEqual(text, expected)
            XCTAssertTrue(deemphasized, "ordinal \(ordinal)")
        }
    }

    func testStringForOrdinalWithNoModifierIsTheBareNumberDeemphasized() {
        setModifier(.preferenceModifierTagNone)
        for (ordinal, expected) in [(Int32(1), "1"), (9, "9"), (-3, "-3")] {
            let (text, deemphasized) = string(forOrdinal: ordinal)
            XCTAssertEqual(text, expected)
            XCTAssertTrue(deemphasized, "ordinal \(ordinal)")
        }
    }

    // A setting whose modifiers are the empty string, not nil, gives the bare
    // number without deemphasis.
    func testStringForOrdinalWithEmptyModifiersIsTheBareNumber() {
        setModifier(.preferencesModifierTagLeftOption)
        let (text, deemphasized) = string(forOrdinal: 3)
        XCTAssertEqual(text, "3")
        XCTAssertFalse(deemphasized)
    }

    // MARK: - +titlebarStyleForWindowType:

    func testTitlebarStyleForEachWindowType() {
        let regular: [iTermWindowType] = [.WINDOW_TYPE_NORMAL, .WINDOW_TYPE_MAXIMIZED, .WINDOW_TYPE_CENTERED]
        let compact: [iTermWindowType] = [.WINDOW_TYPE_COMPACT, .WINDOW_TYPE_COMPACT_MAXIMIZED,
                                          .WINDOW_TYPE_COMPACT_CENTERED]
        let none: [iTermWindowType] = [.WINDOW_TYPE_TRADITIONAL_FULL_SCREEN, .WINDOW_TYPE_TOP_PERCENTAGE,
                                       .WINDOW_TYPE_LION_FULL_SCREEN, .WINDOW_TYPE_BOTTOM_PERCENTAGE,
                                       .WINDOW_TYPE_LEFT_PERCENTAGE, .WINDOW_TYPE_RIGHT_PERCENTAGE,
                                       .WINDOW_TYPE_BOTTOM_CELLS, .WINDOW_TYPE_TOP_CELLS,
                                       .WINDOW_TYPE_LEFT_CELLS, .WINDOW_TYPE_RIGHT_CELLS,
                                       .WINDOW_TYPE_NO_TITLE_BAR, .WINDOW_TYPE_ACCESSORY,
                                       .WINDOW_TYPE_CENTERED_NO_TITLE_BAR]
        for type in regular {
            XCTAssertEqual(Controller.titlebarStyle(forWindowType: type.rawValue), .regular, "type \(type.rawValue)")
        }
        for type in compact {
            XCTAssertEqual(Controller.titlebarStyle(forWindowType: type.rawValue), .compact, "type \(type.rawValue)")
        }
        for type in none {
            XCTAssertEqual(Controller.titlebarStyle(forWindowType: type.rawValue), iTermTitlebarStyle.none,
                           "type \(type.rawValue)")
        }
        // Values that name no window type, including the retired 3.
        for value: Int32 in [3, -1, 20, Int32.max] {
            XCTAssertEqual(Controller.titlebarStyle(forWindowType: value), iTermTitlebarStyle.none, "value \(value)")
        }
    }

    // MARK: - ordinal and the label

    func testSettingTheOrdinalPutsTheShortcutInTheLabel() throws {
        setModifier(.preferencesModifierTagCommandAndOption)
        let controller = makeController()
        _ = controller.view
        controller.ordinal = 4
        XCTAssertEqual(controller.ordinal, 4)
        XCTAssertEqual(try label(controller).stringValue, "⌥⌘4")

        controller.ordinal = 0
        XCTAssertEqual(controller.ordinal, 0)
        XCTAssertEqual(try label(controller).stringValue, "")
    }

    // Setting the ordinal before anything loads the view loads it, so the
    // label has the text once the view is shown.
    func testSettingTheOrdinalLoadsTheView() throws {
        setModifier(.preferencesModifierTagEitherCommand)
        let controller = makeController()
        controller.ordinal = 2
        XCTAssertTrue(controller.isViewLoaded)
        XCTAssertEqual(try label(controller).stringValue, "⌘2")
    }

    func testPlainShortcutReplacesTheXibText() throws {
        setModifier(.preferencesModifierTagEitherOption)
        let controller = makeController()
        XCTAssertEqual(try label(controller).stringValue, "Label", "The xib's placeholder text")
        controller.ordinal = 7
        XCTAssertEqual(try label(controller).stringValue, "⌥7")
    }

    // A deemphasized number is light gray, right aligned, in the label's font.
    func testDeemphasizedNumberIsLightGrayAndRightAligned() throws {
        setModifier(.preferencesModifierTagCommandAndOption)
        let controller = makeController()
        controller.ordinal = 12
        let field = try label(controller)
        let attributed = field.attributedStringValue
        XCTAssertEqual(attributed.string, "12")
        let attributes = attributed.attributes(at: 0, effectiveRange: nil)
        XCTAssertEqual(attributes[.foregroundColor] as? NSColor, NSColor.lightGray)
        let paragraph = try XCTUnwrap(attributes[.paragraphStyle] as? NSParagraphStyle)
        XCTAssertEqual(paragraph.alignment, .right)
        XCTAssertEqual(attributes[.font] as? NSFont, NSFont.titleBarFont(ofSize: NSFont.systemFontSize))
    }

    // The label follows a change to the setting when the notification that
    // the settings post for it arrives, without a new ordinal.
    func testModifierChangeNotificationUpdatesTheLabel() throws {
        setModifier(.preferencesModifierTagEitherCommand)
        let controller = makeController()
        controller.ordinal = 2
        XCTAssertEqual(try label(controller).stringValue, "⌘2")

        setModifier(.preferencesModifierTagEitherOption)
        XCTAssertEqual(try label(controller).stringValue, "⌘2", "Nothing changes before the notification")
        NotificationCenter.default.post(name: NSNotification.Name("kPSMModifierChangedNotification"), object: nil)
        XCTAssertEqual(try label(controller).stringValue, "⌥2")
    }

    // MARK: - viewDidLayout

    // The label sits 21 points below the top of the view, and 3 more in a
    // regular title bar on macOS 26 and later, whatever the view's height.
    func testLayoutPlacesTheLabelFromTheTop() throws {
        let controller = makeController()
        let field = try label(controller)
        let styles: [iTermTitlebarStyle] = [.regular, .compact, .minimal, .none]
        for height in [CGFloat(22), 28, 40] {
            for style in styles {
                controller.titlebarStyle = style
                XCTAssertEqual(controller.titlebarStyle, style)
                controller.view.setFrameSize(NSSize(width: 65, height: height))
                controller.viewDidLayout()
                var offset = CGFloat(21)
                if #available(macOS 26, *), style == .regular {
                    offset += 3
                }
                XCTAssertEqual(field.frame, NSRect(x: 0, y: height - offset, width: 56, height: 17),
                               "height \(height), style \(style.rawValue)")
            }
        }
    }

    // MARK: - isMain and the text color

    func testIsMainSetsTheTextColorAndDimsOnADarkAppearance() throws {
        let controller = makeController()
        let field = try label(controller)

        controller.view.appearance = NSAppearance(named: .darkAqua)
        field.textColor = .red
        controller.isMain = true
        XCTAssertTrue(controller.isMain)
        XCTAssertEqual(field.textColor, NSColor.windowFrameTextColor)
        XCTAssertEqual(controller.view.alphaValue, 0.5)

        controller.view.appearance = NSAppearance(named: .aqua)
        field.textColor = .red
        controller.isMain = false
        XCTAssertFalse(controller.isMain)
        XCTAssertEqual(field.textColor, NSColor.windowFrameTextColor)
        XCTAssertEqual(controller.view.alphaValue, 1.0)

        controller.view.appearance = NSAppearance(named: .darkAqua)
        controller.isMain = false
        XCTAssertEqual(controller.view.alphaValue, 0.5)
    }

    // MARK: - The title bar accessory protocol

    func testDoesNotNeedTheFullScreenMinimumHeight() throws {
        let controller = makeController()
        let accessory = try XCTUnwrap(controller as? iTermTitleBarAccessoryViewController)
        XCTAssertFalse(accessory.needsFullScreenMinHeight)
    }
}
