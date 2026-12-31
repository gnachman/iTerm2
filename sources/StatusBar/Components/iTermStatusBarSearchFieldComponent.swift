//
//  iTermStatusBarSearchFieldComponent.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/1/18.
//

import AppKit

// A status bar component that shows a small search field (“Search Tool”) for
// finding text in the terminal. Profiles save its class name in status bar
// layouts, so the runtime name must not change.
@objc(iTermStatusBarSearchFieldComponent)
class iTermStatusBarSearchFieldComponent: iTermStatusBarBaseComponent {
    // A knob taking a boolean. When it is true the search field has a close
    // button. The find command sets it when it shows the search field in a
    // status bar that has none of its own.
    @objc(isTemporaryKey) static let isTemporaryKey = "search: temporary"

    // Made the first time something asks for the search view controller.
    private var viewController: iTermMiniSearchFieldViewController?

    override func statusBarComponentMinimumWidth() -> CGFloat {
        return 125
    }

    override func statusBarComponentSizeView(_ view: NSView, toFitWidth width: CGFloat) {
        it_assert(view === viewController?.view)
        viewController?.size(toFit: NSSize(width: width, height: view.frame.size.height))
    }

    override func statusBarComponentPreferredWidth() -> CGFloat {
        return 200
    }

    override func statusBarComponentCanStretch() -> Bool {
        return true
    }

    // MARK: - iTermStatusBarComponent

    override func statusBarComponentShortDescription() -> String {
        return String(localized: "StatusBarSearch.ShortDescription",
                      defaultValue: "Search Tool",
                      comment: "Name of a status bar component")
    }

    override func statusBarComponentDetailedDescription() -> String {
        return String(localized: "StatusBarSearch.DetailedDescription",
                      defaultValue: "Search tool to find text in the terminal window.",
                      comment: "Description of the “Search Tool” status bar component")
    }

    override func statusBarComponentKnobs() -> [iTermStatusBarComponentKnob] {
        return [
            iTermStatusBarComponentKnob(labelText: String(localized: "StatusBarKnob.Color",
                                                          defaultValue: "Color",
                                                          comment: "Label for a status bar component setting: the component’s color"),
                                        type: .color,
                                        placeholder: nil,
                                        defaultValue: nil,
                                        key: iTermStatusBarSharedTextColorKey)
        ]
    }

    override func statusBarComponentExemplar(withBackgroundColor backgroundColor: NSColor,
                                             textColor: NSColor) -> Any {
        return String(localized: "StatusBarSearch.Exemplar",
                      defaultValue: "🔎 Search",
                      comment: "Sample appearance of the “Search Tool” status bar component")
    }

    // The view belongs to whatever search view controller
    // statusBarComponentSearchViewController() returns, so a subclass that
    // returns its own controller supplies the view too.
    override func statusBarComponentView() -> NSView {
        updateForTerminalBackgroundColor()
        guard let view = statusBarComponentSearchViewController()?.view else {
            it_fatalError("The search field component has no search view controller")
        }
        return view
    }

    override func statusBarTerminalBackgroundColorDidChange() {
        updateForTerminalBackgroundColor()
    }

    // With the minimal tab style the search field matches the terminal's
    // background. Otherwise it takes an appearance of its own only when the
    // status bar's background and the appearance around it disagree about
    // being dark.
    @objc private func updateForTerminalBackgroundColor() {
        guard let view = statusBarComponentSearchViewController()?.view else {
            return
        }
        let tabStyle = iTermPreferencesTabStyle(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle))
        let backgroundColor = delegate?.statusBarComponentEffectiveBackgroundColor(self)
        let backgroundIsDark = backgroundColor?.isDark ?? false
        if tabStyle == .TAB_STYLE_MINIMAL {
            if delegate?.statusBarComponentTerminalBackgroundColorIsDark(self) ?? false {
                view.appearance = NSAppearance(named: .darkAqua)
            } else {
                view.appearance = NSAppearance(named: .aqua)
            }
        } else if backgroundColor != nil,
                  backgroundIsDark != (view.superview?.effectiveAppearance.it_isDark ?? false) {
            view.appearance = NSAppearance(named: backgroundIsDark ? .darkAqua : .aqua)
        } else {
            view.appearance = nil
        }
    }

    // The search view controller, made on first use. Its close button is
    // shown only for a temporary search field, and it uses the layout's font
    // when the layout has one.
    private var searchViewController: iTermMiniSearchFieldViewController {
        if let viewController {
            return viewController
        }
        let made = iTermMiniSearchFieldViewController(nibName: "iTermMiniSearchFieldViewController",
                                                      bundle: Bundle(for: type(of: self)))
        viewController = made
        made.canClose = Self.isTemporary(configuration[.knobValues])
        if let font = advancedConfiguration.font {
            made.setFont(font)
        }
        return made
    }

    // Reads the temporary knob from the knob values. Like -[NSNumber
    // boolValue] and -[NSString boolValue], a nonzero number and a string
    // such as “YES” or “1” are true. Anything else, including knob values
    // that are not a dictionary, is false.
    private static func isTemporary(_ knobValues: Any?) -> Bool {
        switch (knobValues as? NSDictionary)?[isTemporaryKey] {
        case let number as NSNumber:
            return number.boolValue
        case let string as NSString:
            return string.boolValue
        default:
            return false
        }
    }

    override func statusBarComponentSearchViewController() -> (NSViewController & iTermFindViewController)? {
        return searchViewController
    }

    override func statusBarComponentVerticalOffset() -> CGFloat {
        return 0
    }

    // Tints the search field with the text color. A search view controller
    // that has not been made yet is not made here.
    override func statusBarComponentUpdateColors() {
        if let color = statusBarTextColor() ?? delegate?.statusBarComponentDefaultTextColor() {
            viewController?.tintColor = color
        }
    }

    // The color knob when it holds a color, then the layout's default text
    // color, then the delegate's.
    override func statusBarTextColor() -> NSColor? {
        let knobValues = configuration[.knobValues] as? NSDictionary
        let colorDictionary = knobValues?[iTermStatusBarSharedTextColorKey] as? NSDictionary
        if let color: NSColor = colorDictionary?.colorValue() {
            return color
        }
        return defaultTextColor ?? delegate?.statusBarComponentDefaultTextColor()
    }
}
