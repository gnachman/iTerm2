//
//  iTermStatusBarActionComponent.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/22/19.
//

import AppKit

// The key, in a component's knob values, of the action a custom action
// button performs. Profiles save the action under this key.
private let iTermStatusBarActionKey = "action"

// A status bar component (“Custom Action”) showing a button that performs a
// user-configured action, like a key binding. The button's title is the
// action's title, evaluated as an interpolated string. Profiles save its
// class name in status bar layouts, so the runtime name must not change.
@objc(iTermStatusBarActionComponent)
class iTermStatusBarActionComponent: iTermStatusBarTextComponent {
    // The evaluated title, or nil before the first evaluation.
    private var value: String?

    // Evaluates the action's title. It is made the first time a delegate is
    // set and kept for the life of the component.
    private var swiftyString: iTermSwiftyString?

    // Runs of horizontal whitespace, which separate the words of the title.
    private static let wordSeparator: NSRegularExpression = {
        do {
            return try NSRegularExpression(pattern: #"\h+"#)
        } catch {
            it_fatalError("The word separator pattern does not compile: \(error)")
        }
    }()

    // Each variant is the title up to the end of one of its words, shortest
    // first. A title that begins with whitespace also has an empty variant
    // for the empty word before it. Offsets are UTF-16 code units, so a
    // separator is found even where it forms one character with the mark
    // after it.
    override var stringVariants: [String]? {
        guard let value else {
            return []
        }
        let text = value as NSString
        var words = [NSRange]()
        var start = 0
        for match in Self.wordSeparator.matches(in: value, range: NSRange(location: 0, length: text.length)) {
            words.append(NSRange(location: start, length: match.range.location - start))
            start = NSMaxRange(match.range)
        }
        if start != text.length {
            words.append(NSRange(location: start, length: text.length - start))
        }
        // Trailing whitespace ends no word. A title of nothing but whitespace
        // leaves a single empty word, which is dropped too.
        while let last = words.last, last.length == 0 {
            words.removeLast()
        }
        return words.map { text.substring(to: NSMaxRange($0)) }
    }

    @objc(setStringValue:)
    private func setStringValue(_ newValue: String?) {
        value = newValue
        updateTextFieldIfNeeded()
    }

    override func statusBarComponentKnobs() -> [iTermStatusBarComponentKnob] {
        let actionKnob = iTermStatusBarComponentKnob(
            labelText: String(localized: "StatusBarAction.ActionKnobLabel",
                              defaultValue: "Action",
                              comment: "Label for the action knob in the custom action status bar component"),
            type: .action,
            placeholder: nil,
            defaultValue: nil,
            key: iTermStatusBarActionKey)
        return [actionKnob] + super.statusBarComponentKnobs()
    }

    // The saved action, or nil when none is configured. Knob values or an
    // action that are not dictionaries count as no action.
    private var actionDictionary: [AnyHashable: Any]? {
        let knobValues = configuration[.knobValues] as? [AnyHashable: Any]
        return knobValues?[iTermStatusBarActionKey] as? [AnyHashable: Any]
    }

    // The configured action. It is nil when none is configured and when the
    // saved action is malformed.
    private var action: iTermAction? {
        guard let actionDictionary else {
            return nil
        }
        return iTermAction(dictionary: actionDictionary)
    }

    // Starts evaluating the action's title, or, once evaluation has
    // started, gives the evaluator the current title. The evaluator calls
    // back with each new value. When evaluation fails the error is logged to
    // the scripting console and a ladybug with the error is shown instead;
    // the evaluator then calls back again with that replacement as the
    // value.
    private func updateTitleInButton() {
        if let swiftyString {
            swiftyString.swiftyString = action?.title ?? ""
            return
        }
        let expression = action?.title ?? ""
        swiftyString = iTermSwiftyString(string: expression,
                                         scope: scope,
                                         sideEffectsAllowed: false,
                                         observer: { [weak self] newValue, error in
            if let error {
                iTermScriptHistoryEntry.global().addOutput(
                    "Error while evaluating \(expression) in status bar action button: \(error as NSError)",
                    completion: {})
                return "🐞 \(error.localizedDescription)"
            }
            self?.setStringValue(newValue as? String)
            return newValue
        })
    }

    override func statusBarComponentShortDescription() -> String {
        return String(localized: "StatusBarAction.CustomAction",
                      defaultValue: "Custom Action",
                      comment: "Name of the custom action status bar component")
    }

    override func statusBarComponentCanStretch() -> Bool {
        return true
    }

    override func statusBarComponentDetailedDescription() -> String {
        return String(localized: "StatusBarAction.DetailedDescription",
                      defaultValue: "Adds a button that performs a user-configurable action, similar to a key binding.",
                      comment: "Detailed description of the custom action status bar component")
    }

    // The action's title, unevaluated, or the component's name when no
    // action is configured or the action is malformed.
    override func statusBarComponentExemplar(withBackgroundColor backgroundColor: NSColor,
                                             textColor: NSColor) -> Any {
        let title = (actionDictionary?.isEmpty ?? true) ? nil : action?.title
        return title ?? statusBarComponentShortDescription()
    }

    // Setting the delegate evaluates the title, because the title can be
    // shown once the component has a delegate.
    override weak var delegate: iTermStatusBarComponentDelegate? {
        didSet {
            updateTitleInButton()
        }
    }

    override func statusBarComponentIcon() -> NSImage? {
        return NSImage.it_cacheableImageNamed("StatusBarIconAction", for: type(of: self))
    }

    // The title is not offered for copying.
    override func statusBarComponentCopyableString() -> String? {
        return nil
    }

    override func statusBarComponentHandlesClicks() -> Bool {
        return true
    }

    // A button is never empty, even with an empty title.
    override func statusBarComponentIsEmpty() -> Bool {
        return false
    }

    // A click asks the delegate to perform the configured action. An empty
    // saved action is still performed, as an action with empty values.
    override func statusBarComponentDidClick(with view: NSView) {
        guard let action else {
            return
        }
        delegate?.statusBarComponentPerform(action)
    }
}

// A status bar component labeled “Perform Action…”. Clicking it opens a menu
// of the user's actions, followed by an item that opens the actions editor.
// Profiles save its class name in status bar layouts, so the runtime name
// must not change.
@objc(iTermStatusBarActionMenuComponent)
class iTermStatusBarActionMenuComponent: iTermStatusBarTextComponent {
    // The label is not offered for copying.
    override func statusBarComponentCopyableString() -> String? {
        return nil
    }

    override func statusBarComponentIcon() -> NSImage? {
        return NSImage.it_cacheableImageNamed("StatusBarIconAction", for: type(of: self))
    }

    override func statusBarComponentShortDescription() -> String {
        return String(localized: "StatusBarAction.MenuShortDescription",
                      defaultValue: "Actions Menu",
                      comment: "Short description of the actions menu status bar component")
    }

    override func statusBarComponentDetailedDescription() -> String {
        return String(localized: "StatusBarAction.MenuDetailedDescription",
                      defaultValue: "When clicked, opens a menu of actions. Actions are like custom key bindings, but without a keystroke attached.",
                      comment: "Detailed description of the actions menu status bar component")
    }

    override func statusBarComponentExemplar(withBackgroundColor backgroundColor: NSColor,
                                             textColor: NSColor) -> Any {
        return String(localized: "StatusBarAction.MenuExemplar",
                      defaultValue: "Action…",
                      comment: "Exemplar shown in the status bar component picker for the actions menu component")
    }

    override func statusBarComponentCanStretch() -> Bool {
        return true
    }

    // The label shown in the status bar. It is the same at every width.
    @objc(stringValue)
    func stringValue() -> String? {
        return String(localized: "StatusBarAction.MenuStringValue",
                      defaultValue: "Perform Action…",
                      comment: "Label shown in the status bar for the actions menu component")
    }

    override func stringValueForCurrentWidth() -> String? {
        return stringValue()
    }

    override var stringVariants: [String]? {
        return stringValue().map { [$0] }
    }

    override func statusBarComponentHandlesClicks() -> Bool {
        return true
    }

    // The component is empty when the user has no actions, whatever its
    // label says.
    override func statusBarComponentIsEmpty() -> Bool {
        return iTermActionsModel.sharedInstance().actions.isEmpty
    }

    override func statusBarComponentDidClick(with view: NSView) {
        openMenu(with: view)
    }

    override func statusBarComponentMouseDown(with view: NSView) {
        openMenu(with: view)
    }

    override func statusBarComponentHandlesMouseDown() -> Bool {
        return true
    }

    // Pops up a menu with an item for each of the user's actions, then an
    // item that opens the actions editor, with its first item at the origin
    // of the clicked view's superview. Each action's item is identified by
    // the action's identifier. If the clicked view has no superview, the
    // menu still opens, and the origin is then a point in screen
    // coordinates.
    @objc(openMenuWithView:)
    private func openMenu(with view: NSView) {
        let containingView = view.superview

        let menu = NSMenu()
        for action in iTermActionsModel.sharedInstance().actions {
            let item = NSMenuItem(title: action.title,
                                  action: #selector(performAction(_:)),
                                  keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier(String(action.identifier))
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        let item = NSMenuItem(title: String(localized: "StatusBarAction.EditActions",
                                            defaultValue: "Edit Actions…",
                                            comment: "Menu item to open the actions editor"),
                              action: #selector(editActions(_:)),
                              keyEquivalent: "")
        item.target = self
        menu.addItem(item)

        menu.popUp(positioning: menu.items.first, at: .zero, in: containingView)
    }

    // The action of an action's menu item: asks the delegate to perform the
    // action the item's identifier names. A sender that is not a menu item,
    // or an identifier that names no current action, does nothing. An item
    // with no identifier, or one that is not a number, is looked up as 0.
    @objc(performAction:)
    func performAction(_ sender: Any?) {
        guard let menuItem = sender as? NSMenuItem else {
            return
        }
        let identifier = menuItem.identifier.flatMap { Int($0.rawValue) } ?? 0
        guard let action = iTermActionsModel.sharedInstance().action(withIdentifier: identifier) else {
            return
        }
        delegate?.statusBarComponentPerform(action)
    }

    // The action of the “Edit Actions…” menu item.
    @objc(editActions:)
    func editActions(_ sender: Any?) {
        delegate?.statusBarComponentEditActions(self)
    }
}
