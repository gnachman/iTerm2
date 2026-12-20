//
//  SettingsNode.swift
//  iTerm2
//
//  A Settings page described as data (docs/settings-rewrite.md, “Declarative tree”). A page's
//  define() returns a tree of nodes built with the static functions below:
//
//    [
//        .section("Cursor", [
//            .checkbox("Use HDR cursor when available", .hdrCursor)
//                .help("…")
//                .refinedBy([
//                    .row("Brightness:", .slider(.hdrCursorBrightness, range: 0...16)),
//                ]),
//        ]),
//    ]
//
//  The tree says what the settings are, not how they're laid out: a renderer decides that. Other
//  code (search, the setting picker, bulk copy, tests) reads the tree without building any views.
//  Modifiers go on the control they describe, not on the row around it.
//

import AppKit

/// Text in a Settings page: localized, or verbatim for values that come from data (a font name),
/// or computed when shown, for text that can't be made when the page is defined (one that names
/// another place in Settings, whose path comes from the pages' definitions).
enum SettingsText {
    case localized(LocalizedStringResource)
    case verbatim(String)
    case computed(() -> String)

    var string: String {
        switch self {
        case .localized(let resource):
            return String(localized: resource)
        case .verbatim(let string):
            return string
        case .computed(let text):
            return text()
        }
    }
}

/// What a control edits.
enum SettingsBinding {
    /// A setting stored under one key.
    case setting(SettingReference)
    /// A value that isn't stored under one key, such as one computed from several settings.
    /// `id` names it for search and tests. Read and write settings through the context, so a
    /// profile value comes from the profile being edited.
    case synthetic(id: String, get: (SettingsNodeContext) -> Any?, set: (SettingsNodeContext, Any?) -> Void)

    var reference: SettingReference? {
        if case .setting(let reference) = self {
            return reference
        }
        return nil
    }

    /// A stable name: the setting's key, or the synthetic value's id.
    var identifier: String {
        switch self {
        case .setting(let reference):
            return reference.description
        case .synthetic(let id, _, _):
            return id
        }
    }
}

/// What callbacks in a page get, so they don't need to capture the page. The page host provides
/// one (a PageContext). Use it on the main thread. Settings are read and written through it so
/// that profile values come from, and go to, the profile being edited (which, for Edit Current
/// Session, is in the sessions model, not the shared one), with the usual side effects.
protocol SettingsNodeContext: AnyObject, SettingsConditionContext {
    /// The window showing the page, for sheets and warnings (use iTermWarning, not NSAlert).
    var window: NSWindow? { get }

    /// Stores a setting's value: a global setting, or the profile being edited's. Nil removes it.
    func set(_ value: Any?, for setting: SettingReference)

    /// Stores several profile settings at once, so the profile is saved (and everything
    /// following it updated) once, never half changed. A nil value removes the setting.
    func setProfileSettings(_ values: [SettingReference: Any?])

    /// The setting as stored: for a setting with light and dark variants (appearanceVariants)
    /// in a profile with separate light and dark colors, the variant being edited (“Foreground
    /// Color (Dark)”); otherwise the setting itself. value(of:) and set(_:for:) take the setting
    /// itself and resolve it.
    func storedSetting(_ setting: SettingReference) -> SettingReference

    /// Whether every setting reads as its default, to find what a synthetic control shows with
    /// nothing changed. A getter mustn't take that for what the user chose.
    var readsDefaults: Bool { get }
}

extension SettingsNodeContext {
    func storedSetting(_ setting: SettingReference) -> SettingReference { setting }

    var readsDefaults: Bool { false }

    /// For contexts with nowhere to save several settings at once (tests' fakes).
    func setProfileSettings(_ values: [SettingReference: Any?]) {
        for (setting, value) in values {
            set(value, for: setting)
        }
    }
}

/// Which of a setting's light and dark variants a page edits.
enum SettingsAppearanceVariant {
    case light
    case dark

    /// The variant for the app's current appearance.
    static var current: Self { NSApp.effectiveAppearance.it_isDark ? .dark : .light }
}

/// The modifier key whose press makes a row's title bold.
enum SettingsModifierKey {
    /// Pressed while the modifier flags contain all of these.
    case flags(NSEvent.ModifierFlags)
    /// The fn key. Other keys' events carry the function flag too (arrow keys, and every key
    /// while fn is held), so this follows only fn's own flags-changed events.
    case function
}

/// Help for a setting or section, shown in a popover.
struct SettingsHelp {
    enum Content {
        /// Markdown.
        case text(LocalizedStringResource)
        /// A Markdown file in the app bundle, named without its extension.
        case markdownResource(String)
    }

    var content: Content
    /// A page with more information, linked from the popover.
    var learnMore: URL?
}

enum SettingsHelpText {
    /// Help as Markdown, with a link to learn more at the end.
    static func markdown(for help: SettingsHelp) -> String? {
        var text: String
        switch help.content {
        case .text(let resource):
            text = String(localized: resource)
        case .markdownResource(let name):
            guard let url = Bundle(for: SettingsHelpBundleMarker.self).url(forResource: name, withExtension: "md"),
                  let contents = try? String(contentsOf: url, encoding: .utf8) else {
                return nil
            }
            text = contents
        }
        if let learnMore = help.learnMore {
            let label = String(localized: "Settings.Window.LearnMore",
                               defaultValue: "Learn More",
                               comment: "Link at the end of a setting's help to a page with more information")
            text += "\n\n[\(label)](\(learnMore.absoluteString))"
        }
        return text
    }
}

/// Finds the bundle help files are in.
private final class SettingsHelpBundleMarker {}

/// An item in a popup.
struct SettingsPopupItem {
    enum Value: Equatable {
        /// For popups that store the selected item's tag.
        case tag(Int)
        /// For popups that store the selected item's represented string.
        case string(String)
    }

    enum Kind {
        case value(title: SettingsText, value: Value)
        case separator
        /// An item that does something instead of choosing a value, such as “Other…”.
        case action(title: SettingsText, perform: (SettingsNodeContext) -> Void)
    }

    var kind: Kind
    /// Shown on hovering over the item: on its radio button, when the popup is radio buttons.
    var toolTip: SettingsText?

    /// This item with a tooltip.
    func toolTip(_ text: LocalizedStringResource) -> Self {
        var copy = self
        copy.toolTip = .localized(text)
        return copy
    }

    static func item(_ title: LocalizedStringResource, tag: Int) -> Self {
        Self(kind: .value(title: .localized(title), value: .tag(tag)))
    }

    static func item(verbatim title: String, tag: Int) -> Self {
        Self(kind: .value(title: .verbatim(title), value: .tag(tag)))
    }

    static func item(_ title: LocalizedStringResource, value: String) -> Self {
        Self(kind: .value(title: .localized(title), value: .string(value)))
    }

    static func item(verbatim title: String, value: String) -> Self {
        Self(kind: .value(title: .verbatim(title), value: .string(value)))
    }

    static var separator: Self { Self(kind: .separator) }

    static func action(_ title: LocalizedStringResource, perform: @escaping (SettingsNodeContext) -> Void) -> Self {
        Self(kind: .action(title: .localized(title), perform: perform))
    }

    var value: Value? {
        if case .value(_, let value) = kind {
            return value
        }
        return nil
    }
}

/// A popup's items: fixed, or built when the popup is first shown (for long or data-dependent
/// lists, such as encodings) and again whenever one of `rebuildOn` is posted.
enum SettingsPopupItems {
    case fixed([SettingsPopupItem])
    case lazy(rebuildOn: [Notification.Name], build: (SettingsNodeContext) -> [SettingsPopupItem])

    static func lazy(_ build: @escaping (SettingsNodeContext) -> [SettingsPopupItem]) -> Self {
        .lazy(rebuildOn: [], build: build)
    }
}

/// How a popup shows its choices.
enum SettingsPopupStyle {
    case menu
    case segmented
    case radioButtons
}

/// What a text field edits.
enum SettingsTextFieldFormat: Equatable {
    case string(secure: Bool, multiline: Bool)
    case integer(ClosedRange<Int>, unsigned: Bool)
    case double(ClosedRange<Double>)
}

/// A condition for being enabled, and why the control is disabled when it fails.
struct SettingsEnabledCondition {
    var condition: SettingsCondition
    var reason: LocalizedStringResource?
}

/// A handle to a control, filled in when the page is built, for the few places page code needs
/// the control itself.
final class ControlRef<Control: NSView> {
    private(set) weak var control: Control?

    init() {}
}

/// A ControlRef without its control type, so nodes can hold any of them.
protocol AnyControlRef: AnyObject {
    func setView(_ view: NSView)
}

extension ControlRef: AnyControlRef {
    func setView(_ view: NSView) {
        control = view as? Control
    }
}

/// One node in a Settings page.
struct SettingsNode {
    indirect enum Kind {
        /// A titled group of nodes.
        case section(title: SettingsText?, children: [SettingsNode])
        /// A group of nodes with no presentation of its own, for conditions and modifiers that
        /// apply to all of them.
        case group([SettingsNode])
        /// A label beside one or more controls (such as a field and its units).
        case row(label: SettingsText, controls: [SettingsNode])
        case checkbox(title: SettingsText, binding: SettingsBinding, inverted: Bool)
        /// Stores the selected item's tag (`storesTags`) or its string.
        case popup(binding: SettingsBinding, items: SettingsPopupItems, storesTags: Bool, style: SettingsPopupStyle)
        case slider(binding: SettingsBinding, range: ClosedRange<Double>)
        case textField(binding: SettingsBinding, format: SettingsTextFieldFormat, placeholder: SettingsText?)
        /// A text field with suggestions.
        case comboBox(binding: SettingsBinding, suggestions: SettingsPopupItems)
        case tokenField(binding: SettingsBinding)
        case colorWell(binding: SettingsBinding)
        case label(SettingsText)
        /// A button that isn't a setting, such as one that opens a sheet of its own.
        case button(title: SettingsText, action: (SettingsNodeContext) -> Void)
        /// A button that shows more settings in a popover.
        case popover(buttonTitle: SettingsText, children: [SettingsNode])
        /// A button that shows more settings in a sheet.
        case sheet(buttonTitle: SettingsText, children: [SettingsNode])
        /// A view the renderer doesn't know how to make. Say what it edits with edits(_:) so search
        /// and bulk copy know about it. It must size itself with Auto Layout and work at any
        /// reasonable width.
        case custom(make: (SettingsNodeContext) -> NSView)
    }

    /// Settings that refine another: shown below it and inset, and by default enabled only when
    /// it's on.
    struct Refinement {
        /// When the refinements are enabled. Nil means the refined checkbox is on.
        var condition: SettingsCondition?
        /// The type of value the condition tests, to check it against the refined setting.
        var conditionValueType: Any.Type?
        var children: [SettingsNode]
        /// Shown just after the refined checkbox's title, in its row, rather than in rows of
        /// their own below it.
        var inline = false
    }

    var kind: Kind
    var help: SettingsHelp?
    var enabledConditions = [SettingsEnabledCondition]()
    var visibleCondition: SettingsCondition?
    /// When the control's title is shown highlighted, as the classic window shows a modifier
    /// key that's remapped (titleHighlighted(when:)).
    var titleHighlightCondition: SettingsCondition?
    var refinements = [Refinement]()
    /// Shown beside a section's rows, at the right of its box (see beside(_:)).
    var beside = [SettingsNode]()
    /// Rows under both a section's rows and the view beside them, as wide as its box (see
    /// belowBeside(_:)).
    var belowBeside = [SettingsNode]()
    /// Not disabled along with the control it refines (nor are the nodes inside it): neither the
    /// refined checkbox being off nor the refined control's own conditions disable it.
    var independent = false
    var hiddenFromActions = false
    /// What VoiceOver and the setting pickers call the control, where its title needs its
    /// surroundings (two checkboxes titled “Apps can change this”).
    var accessibilityName: SettingsText?
    /// An inverted checkbox's name said the way its setting is stored (“Disable printing” for
    /// “Sessions may initiate printing”), for pickers that set the stored value.
    var uninvertedName: SettingsText?
    /// The control's row title is bold while this modifier key is pressed, as the classic window
    /// shows which key a row is for.
    var titleBoldWhilePressed: SettingsModifierKey?
    var alphaAllowed = false
    var keepsSpaceWhenHidden = false
    var excludedFromBulkCopy = false
    /// A text field with a stepper beside it.
    var hasStepper = false
    /// A slider whose value shows as a percentage (×100), whatever its range.
    var showsPercentage = false
    /// A note that belongs to the row above: no divider between them.
    var attachedToPreviousRow = false
    /// A button whose action can't be undone (erasing everything): its title is red.
    var destructive = false
    /// Inset as a refinement is, under what it goes with (a heading on its own line).
    var indented = false
    /// A label in the color of a title rather than a note's: a heading for the rows under it.
    var prominent = false
    /// At the top level, on the page itself rather than in a box (a link to another page).
    var unboxed = false
    /// A section with no lines between its rows (a grid, such as the ANSI colors), except above
    /// the rows below a view beside them.
    var hidesRowSeparators = false
    /// An inline refinement at the end of its row, lined up with other rows' controls, rather
    /// than just after the title it goes with.
    var placedAtRowEnd = false
    /// What a slider's ends mean, shown under them (“Opaque” and “Transparent”).
    var sliderLabels: (minimum: LocalizedStringResource, maximum: LocalizedStringResource)?
    /// A custom view that takes the height the page has to spare (a hosted editor with a list),
    /// and at least this much.
    var fillsHeight: CGFloat?
    /// The setting has light and dark variants (“Name (Light)”, “Name (Dark)”).
    var appearanceVariants = false
    /// A popup whose stored value may not be among its items (it shows the value anyway).
    var allowsUnlistedValue = false
    /// A text field that stores its value when editing ends rather than as the user types.
    var updatesWhenEditingEnds = false
    /// What to show while disabled instead of the stored value.
    var disabledValue: Any?
    /// The name search and the setting picker use, if not the control's title or row label.
    var displayName: SettingsText?
    var unsearchable = false
    /// A segmented control on a titled row of its own that's as wide as the widest of its group's
    /// pop-ups and others like it, its segments sharing the width evenly, so their edges line up.
    var matchesPopupWidths = false
    /// More words that find this control's search document, as the classic window's tooltips and
    /// labels around a control did.
    var searchKeywords = [SettingsText]()
    /// Search documents this node adds besides its control's (a button's or custom view's, as
    /// the classic window's panes added with addViewToSearchIndex:).
    var searchDocuments = [SettingsSearchDocumentSpec]()
    /// Settings this node edits besides its binding (what a custom view or a button's sheet
    /// changes), so search and bulk copy know about them.
    var additionalEdits = [SettingReference]()
    /// For an integer text field whose range depends on other settings: the range, read again
    /// whenever one of `rangeDependencies` changes.
    var dynamicIntegerRange: ((SettingsNodeContext) -> ClosedRange<Int>)?
    var rangeDependencies = SettingsConditionDependencies()
    /// What a synthetic binding's `get` reads, so the control shows a change made elsewhere:
    /// global settings it reads through the context, and notifications posted when a store
    /// outside Settings (secure user defaults, a class of its own) changes. Profile settings
    /// needn't be listed: a profile page reads everything again when its profile changes.
    var valueDependencies = SettingsConditionDependencies()
    /// Whether the setting shows as having its default value (for the indicator of changed
    /// settings), when that isn't simply whether the stored value equals the default.
    var hasDefaultValue: ((SettingsNodeContext) -> Bool)?
    var toolTip: SettingsText?
    /// A stable name for a node with no setting (a button, a custom view), for search and tests.
    var identifier: String?
    /// A group whose buttons share one row (buttons(_:)).
    var sideBySide = false
    /// The names of this control's outlets in the classic window's nib (XIB mode only): the
    /// control, its label, and its help button.
    var xibOutlet: String?
    var xibLabelOutlet: String?
    var xibHelpButton: String?
    /// A text field's stepper's outlet (XIB mode only).
    var xibStepperOutlet: String?
    var controlRef: AnyControlRef?
    /// Called before a change is stored, with the new value. Return false to keep the old value.
    var willChange: ((SettingsNodeContext, Any?) -> Bool)?
    /// Called after the user changes this setting.
    var onChange: ((SettingsNodeContext) -> Void)?
    /// Called when the control is first made.
    var onBuild: ((NSView, SettingsNodeContext) -> Void)?
    /// Called when a number outside the range was entered, with that number.
    var onClamp: ((Int, SettingsNodeContext) -> Void)?

    init(_ kind: Kind) {
        self.kind = kind
    }

    /// What this control edits, if anything.
    var binding: SettingsBinding? {
        switch kind {
        case .checkbox(_, let binding, _), .popup(let binding, _, _, _), .slider(let binding, _),
                .textField(let binding, _, _), .comboBox(let binding, _), .tokenField(let binding),
                .colorWell(let binding):
            return binding
        case .section, .group, .row, .label, .button, .popover, .sheet, .custom:
            return nil
        }
    }

    /// The stored setting this control edits, if any.
    var setting: SettingReference? { binding?.reference }

    /// Every stored setting this node edits itself (not counting nodes inside it): its setting
    /// and its light and dark variants, or what a custom view says it edits.
    var editedSettings: [SettingReference] {
        let own = (setting.map { [$0] } ?? []) + additionalEdits
        guard appearanceVariants else {
            return own
        }
        return own.flatMap { setting in
            [setting] + [COLORS_LIGHT_MODE_SUFFIX, COLORS_DARK_MODE_SUFFIX].map {
                SettingReference(scope: setting.scope, name: setting.name + $0)
            }
        }
    }

    /// What the node is called: its display name, a checkbox's or button's title, a section's
    /// title, a row's label.
    var title: SettingsText? {
        if let displayName {
            return displayName
        }
        switch kind {
        case .section(let title, _):
            return title
        case .row(let label, _):
            return label
        case .checkbox(let title, _, _), .button(let title, _), .popover(let title, _), .sheet(let title, _):
            return title
        case .label(let text):
            return text
        case .group, .popup, .slider, .textField, .comboBox, .tokenField, .colorWell, .custom:
            return nil
        }
    }

    /// The nodes inside this one (not counting refinements).
    var children: [SettingsNode] {
        switch kind {
        case .section(_, let children), .group(let children), .popover(_, let children), .sheet(_, let children):
            return children
        case .row(_, let controls):
            return controls
        case .checkbox, .popup, .slider, .textField, .comboBox, .tokenField, .colorWell, .label, .button, .custom:
            return []
        }
    }

    /// Every condition for being enabled, combined.
    var enabledCondition: SettingsCondition? {
        SettingsNode.all(enabledConditions.map(\.condition))
    }

    /// The type of value this control's binding holds.
    fileprivate var valueType: Any.Type? {
        switch kind {
        case .checkbox:
            return Bool.self
        case .popup(_, _, let storesTags, _):
            return storesTags ? Int.self : String.self
        case .slider:
            return Double.self
        case .textField(_, let format, _):
            switch format {
            case .string:
                return String.self
            case .integer:
                return Int.self
            case .double:
                return Double.self
            }
        case .comboBox:
            return String.self
        case .tokenField:
            return [Any].self
        case .colorWell:
            return [String: Any].self
        case .section, .group, .row, .label, .button, .popover, .sheet, .custom:
            return nil
        }
    }

    fileprivate static func all(_ conditions: [SettingsCondition]) -> SettingsCondition? {
        switch conditions.count {
        case 0:
            return nil
        case 1:
            return conditions[0]
        default:
            return .all(conditions)
        }
    }
}


// MARK: - Making nodes

extension SettingsNode {
    static func section(_ title: LocalizedStringResource, _ children: [SettingsNode]) -> Self {
        Self(.section(title: .localized(title), children: children))
    }

    static func section(_ children: [SettingsNode]) -> Self {
        Self(.section(title: nil, children: children))
    }

    static func group(_ children: [SettingsNode]) -> Self {
        Self(.group(children))
    }

    /// Buttons side by side on one row, such as Export and Import.
    static func buttons(_ children: [SettingsNode]) -> Self {
        var node = Self(.group(children))
        node.sideBySide = true
        return node
    }

    /// `children` if `condition` holds when the page is defined (a feature flag, an OS version);
    /// otherwise nothing. For a condition that can change while the page is shown, use
    /// visible(when:).
    static func only(if condition: Bool, _ children: [SettingsNode]) -> Self {
        group(condition ? children : [])
    }

    /// Shown only for terminal profiles.
    static func terminalOnly(_ children: [SettingsNode]) -> Self {
        group(children).visible(when: .profileType(.terminal))
    }

    /// Shown only for browser profiles.
    static func browserOnly(_ children: [SettingsNode]) -> Self {
        group(children).visible(when: .profileType(.browser))
    }

    /// Shown only when editing a shared profile, not in the Edit Session panel (which edits one
    /// session's own copy). Replaces the XIB's iTermSharedProfileEnclosure.
    static func sharedProfileOnly(_ children: [SettingsNode]) -> Self {
        group(children).visible(when: !.editingCurrentSession)
    }

    static func row(_ label: LocalizedStringResource, _ control: SettingsNode) -> Self {
        Self(.row(label: .localized(label), controls: [control]))
    }

    static func row(_ label: LocalizedStringResource, _ controls: [SettingsNode]) -> Self {
        Self(.row(label: .localized(label), controls: controls))
    }

    static func checkbox(_ title: LocalizedStringResource, _ key: GlobalKey<Bool>, inverted: Bool = false) -> Self {
        Self(.checkbox(title: .localized(title), binding: .setting(SettingReference(key)), inverted: inverted))
    }

    static func checkbox(_ title: LocalizedStringResource, _ key: ProfileKey<Bool>, inverted: Bool = false) -> Self {
        Self(.checkbox(title: .localized(title), binding: .setting(SettingReference(key)), inverted: inverted))
    }

    static func checkbox(_ title: LocalizedStringResource, synthetic id: String,
                         get: @escaping (SettingsNodeContext) -> Bool,
                         set: @escaping (SettingsNodeContext, Bool) -> Void) -> Self {
        Self(.checkbox(title: .localized(title),
                       binding: .synthetic(id: id, get: { get($0) }, set: { set($0, ($1 as? Bool) ?? false) }),
                       inverted: false))
    }

    /// A popup that stores the selected item's tag.
    static func popup(_ key: GlobalKey<Int>, _ items: [SettingsPopupItem], style: SettingsPopupStyle = .menu) -> Self {
        popup(key, .fixed(items), style: style)
    }

    static func popup(_ key: ProfileKey<Int>, _ items: [SettingsPopupItem], style: SettingsPopupStyle = .menu) -> Self {
        popup(key, .fixed(items), style: style)
    }

    static func popup(_ key: GlobalKey<Int>, _ items: SettingsPopupItems, style: SettingsPopupStyle = .menu) -> Self {
        Self(.popup(binding: .setting(SettingReference(key)), items: items, storesTags: true, style: style))
    }

    static func popup(_ key: ProfileKey<Int>, _ items: SettingsPopupItems, style: SettingsPopupStyle = .menu) -> Self {
        Self(.popup(binding: .setting(SettingReference(key)), items: items, storesTags: true, style: style))
    }

    /// A popup that stores the selected item's string.
    static func popup(_ key: GlobalKey<String>, _ items: [SettingsPopupItem], style: SettingsPopupStyle = .menu) -> Self {
        popup(key, .fixed(items), style: style)
    }

    static func popup(_ key: ProfileKey<String>, _ items: [SettingsPopupItem], style: SettingsPopupStyle = .menu) -> Self {
        popup(key, .fixed(items), style: style)
    }

    static func popup(_ key: GlobalKey<String>, _ items: SettingsPopupItems, style: SettingsPopupStyle = .menu) -> Self {
        Self(.popup(binding: .setting(SettingReference(key)), items: items, storesTags: false, style: style))
    }

    static func popup(_ key: ProfileKey<String>, _ items: SettingsPopupItems, style: SettingsPopupStyle = .menu) -> Self {
        Self(.popup(binding: .setting(SettingReference(key)), items: items, storesTags: false, style: style))
    }

    /// A popup whose selected tag isn't stored under one key.
    static func popup(synthetic id: String, _ items: SettingsPopupItems, style: SettingsPopupStyle = .menu,
                      get: @escaping (SettingsNodeContext) -> Int,
                      set: @escaping (SettingsNodeContext, Int) -> Void) -> Self {
        Self(.popup(binding: .synthetic(id: id, get: { get($0) }, set: { set($0, ($1 as? Int) ?? 0) }),
                    items: items, storesTags: true, style: style))
    }

    /// A popup of items with string values (`SettingsPopupItem.item(_:value:)`), such as
    /// identifiers, which stay right if the list changes while the menu is shown, unlike tags
    /// that are indexes into it.
    static func popup(synthetic id: String, _ items: SettingsPopupItems, style: SettingsPopupStyle = .menu,
                      getString: @escaping (SettingsNodeContext) -> String?,
                      setString: @escaping (SettingsNodeContext, String) -> Void) -> Self {
        Self(.popup(binding: .synthetic(id: id, get: { getString($0) }, set: { context, value in
            guard let string = value as? String else {
                return
            }
            setString(context, string)
        }), items: items, storesTags: false, style: style))
    }

    /// A slider over a value that isn't stored under one key, such as one computed from a setting.
    static func slider(synthetic id: String, range: ClosedRange<Double>,
                       get: @escaping (SettingsNodeContext) -> Double,
                       set: @escaping (SettingsNodeContext, Double) -> Void) -> Self {
        Self(.slider(binding: .synthetic(id: id,
                                         get: { get($0) },
                                         set: { set($0, SettingsValueConversion.convert($1, to: Double.self) ?? range.lowerBound) }),
                     range: range))
    }

    static func slider(_ key: GlobalKey<Double>, range: ClosedRange<Double>) -> Self {
        Self(.slider(binding: .setting(SettingReference(key)), range: range))
    }

    static func slider(_ key: ProfileKey<Double>, range: ClosedRange<Double>) -> Self {
        Self(.slider(binding: .setting(SettingReference(key)), range: range))
    }

    static func textField(_ key: GlobalKey<String>, placeholder: LocalizedStringResource? = nil,
                          secure: Bool = false, multiline: Bool = false) -> Self {
        Self(.textField(binding: .setting(SettingReference(key)), format: .string(secure: secure, multiline: multiline),
                        placeholder: placeholder.map { .localized($0) }))
    }

    static func textField(_ key: ProfileKey<String>, placeholder: LocalizedStringResource? = nil,
                          secure: Bool = false, multiline: Bool = false) -> Self {
        Self(.textField(binding: .setting(SettingReference(key)), format: .string(secure: secure, multiline: multiline),
                        placeholder: placeholder.map { .localized($0) }))
    }

    /// A text field whose string isn't stored under one key (such as a tab's title).
    static func textField(synthetic id: String, placeholder: LocalizedStringResource? = nil,
                          get: @escaping (SettingsNodeContext) -> String,
                          set: @escaping (SettingsNodeContext, String) -> Void) -> Self {
        Self(.textField(binding: .synthetic(id: id, get: { get($0) }, set: { set($0, ($1 as? String) ?? "") }),
                        format: .string(secure: false, multiline: false),
                        placeholder: placeholder.map { .localized($0) }))
    }

    static func textField(_ key: GlobalKey<Int>, range: ClosedRange<Int>, unsigned: Bool = false,
                          placeholder: LocalizedStringResource? = nil) -> Self {
        Self(.textField(binding: .setting(SettingReference(key)), format: .integer(range, unsigned: unsigned),
                        placeholder: placeholder.map { .localized($0) }))
    }

    static func textField(_ key: ProfileKey<Int>, range: ClosedRange<Int>, unsigned: Bool = false,
                          placeholder: LocalizedStringResource? = nil) -> Self {
        Self(.textField(binding: .setting(SettingReference(key)), format: .integer(range, unsigned: unsigned),
                        placeholder: placeholder.map { .localized($0) }))
    }

    static func textField(_ key: GlobalKey<Double>, range: ClosedRange<Double>,
                          placeholder: LocalizedStringResource? = nil) -> Self {
        Self(.textField(binding: .setting(SettingReference(key)), format: .double(range),
                        placeholder: placeholder.map { .localized($0) }))
    }

    static func textField(_ key: ProfileKey<Double>, range: ClosedRange<Double>,
                          placeholder: LocalizedStringResource? = nil) -> Self {
        Self(.textField(binding: .setting(SettingReference(key)), format: .double(range),
                        placeholder: placeholder.map { .localized($0) }))
    }

    static func comboBox(_ key: ProfileKey<String>, suggestions: SettingsPopupItems) -> Self {
        Self(.comboBox(binding: .setting(SettingReference(key)), suggestions: suggestions))
    }

    static func tokenField(_ key: GlobalKey<[Any]>) -> Self {
        Self(.tokenField(binding: .setting(SettingReference(key))))
    }

    static func tokenField(_ key: ProfileKey<[Any]>) -> Self {
        Self(.tokenField(binding: .setting(SettingReference(key))))
    }

    static func colorWell(_ key: ProfileKey<[String: Any]>) -> Self {
        Self(.colorWell(binding: .setting(SettingReference(key))))
    }

    static func label(_ text: LocalizedStringResource) -> Self {
        Self(.label(.localized(text)))
    }

    static func label(verbatim text: String) -> Self {
        Self(.label(.verbatim(text)))
    }

    /// A label whose text is made when it's shown.
    static func label(computed text: @escaping () -> String) -> Self {
        Self(.label(.computed(text)))
    }

    static func button(_ title: LocalizedStringResource, id: String,
                       action: @escaping (SettingsNodeContext) -> Void) -> Self {
        var node = Self(.button(title: .localized(title), action: action))
        node.identifier = id
        return node
    }

    static func popover(_ buttonTitle: LocalizedStringResource, id: String, _ children: [SettingsNode]) -> Self {
        var node = Self(.popover(buttonTitle: .localized(buttonTitle), children: children))
        node.identifier = id
        return node
    }

    static func sheet(_ buttonTitle: LocalizedStringResource, id: String, _ children: [SettingsNode]) -> Self {
        var node = Self(.sheet(buttonTitle: .localized(buttonTitle), children: children))
        node.identifier = id
        return node
    }

    static func custom(id: String, edits: [SettingReference] = [],
                       _ make: @escaping (SettingsNodeContext) -> NSView) -> Self {
        var node = Self(.custom(make: make))
        node.identifier = id
        node.additionalEdits = edits
        return node
    }
}

// MARK: - Modifiers

extension SettingsNode {
    private func with(_ change: (inout SettingsNode) -> Void) -> Self {
        var copy = self
        change(&copy)
        return copy
    }

    func help(_ text: LocalizedStringResource, learnMore: URL? = nil) -> Self {
        with { $0.help = SettingsHelp(content: .text(text), learnMore: learnMore) }
    }

    func help(markdownResource name: String, learnMore: URL? = nil) -> Self {
        with { $0.help = SettingsHelp(content: .markdownResource(name), learnMore: learnMore) }
    }

    /// Enabled only when `condition` holds (and any other conditions given). Applies to the nodes
    /// inside this one too.
    func enabled(when condition: SettingsCondition, because reason: LocalizedStringResource? = nil) -> Self {
        with { $0.enabledConditions.append(SettingsEnabledCondition(condition: condition, reason: reason)) }
    }

    /// Shown only when `condition` holds. Applies to the nodes inside this one too.
    func visible(when condition: SettingsCondition) -> Self {
        with { $0.visibleCondition = $0.visibleCondition.map { $0 && condition } ?? condition }
    }

    /// While disabled, shows `value` instead of the stored value (which is kept).
    func whenDisabled(showValue value: Any) -> Self { with { $0.disabledValue = value } }

    /// Settings that refine this one, enabled only when `condition` holds (for example, when the
    /// refined control is a synthetic checkbox).
    func refinedBy(enabledWhen condition: SettingsCondition, _ children: [SettingsNode]) -> Self {
        with { $0.refinements.append(Refinement(condition: condition, conditionValueType: nil, children: children)) }
    }

    /// A control, button or popover button just after this checkbox's title, in its row, enabled
    /// only while the checkbox is on (such as the color a “Use custom color” checkbox turns on).
    func inlineRefinement(_ control: SettingsNode) -> Self {
        with { $0.refinements.append(Refinement(condition: nil, conditionValueType: nil, children: [control], inline: true)) }
    }

    /// An inline refinement enabled only when `condition` holds (for a synthetic checkbox, whose
    /// state isn't a stored setting).
    func inlineRefinement(_ control: SettingsNode, enabledWhen condition: SettingsCondition) -> Self {
        with { $0.refinements.append(Refinement(condition: condition, conditionValueType: nil, children: [control], inline: true)) }
    }

    /// Settings that refine this checkbox, enabled only when it's on.
    func refinedBy(_ children: [SettingsNode]) -> Self {
        with { $0.refinements.append(Refinement(condition: nil, conditionValueType: nil, children: children)) }
    }

    /// Settings that refine this one, enabled only when its value passes `predicate`.
    func refinedBy<Value>(when predicate: SettingPredicate<Value>, _ children: [SettingsNode]) -> Self {
        with { node in
            let condition = node.setting.map { reference in
                SettingsCondition.setting(reference, description: predicate.description) {
                    predicate.test(SettingsValueConversion.convert($0, to: Value.self))
                }
            }
            node.refinements.append(Refinement(condition: condition ?? .always,
                                               conditionValueType: Value.self,
                                               children: children))
        }
    }

    // Flags take a Bool (default true) so a modifier and its property can share a name.

    /// Stays enabled when the control it refines is off or disabled by conditions on that control
    /// itself, as do the nodes inside it. Conditions on a row, section or group around the refined
    /// control still apply, as do the conditions of controls it in turn refines.
    func independent(_ value: Bool = true) -> Self { with { $0.independent = value } }

    /// Not offered by actions and triggers that toggle settings.
    func hiddenFromActions(_ value: Bool = true) -> Self { with { $0.hiddenFromActions = value } }

    /// What VoiceOver and the setting pickers call the control, if not its title.
    func accessibilityName(_ name: LocalizedStringResource) -> Self { with { $0.accessibilityName = .localized(name) } }

    /// Makes the control's row title bold while `key` is pressed.
    func titleBold(whilePressed key: SettingsModifierKey) -> Self {
        with { $0.titleBoldWhilePressed = key }
    }

    /// An inverted checkbox's name said the way its setting is stored, which the Set Profile
    /// Setting trigger shows (it sets the stored value) and search finds it by.
    func uninvertedName(_ name: LocalizedStringResource) -> Self {
        with {
            $0.uninvertedName = .localized(name)
            $0.searchKeywords.append(.localized(name))
        }
    }

    /// A custom view shown beside a section's rows, at the right of its box, as tall as it needs
    /// (the rows take the rest of the width).
    func beside(_ view: SettingsNode) -> Self { with { $0.beside.append(view) } }

    /// Rows at the bottom of a section with a view beside its rows: under both, as wide as the
    /// box (a long checkbox that would be squeezed beside the view).
    func belowBeside(_ nodes: [SettingsNode]) -> Self { with { $0.belowBeside += nodes } }

    /// A color well that lets the user choose an alpha value.
    func alphaAllowed(_ value: Bool = true) -> Self { with { $0.alphaAllowed = value } }

    /// Keeps its space when hidden, rather than letting what's below move up.
    func keepsSpaceWhenHidden(_ value: Bool = true) -> Self { with { $0.keepsSpaceWhenHidden = value } }

    /// Not copied by Bulk Copy from Selected Profile.
    func excludedFromBulkCopy(_ value: Bool = true) -> Self { with { $0.excludedFromBulkCopy = value } }

    /// A custom view as tall as the window allows (the page's other content shown too), and at
    /// least `minimum`: below that the page scrolls. At most one per page. The view must not
    /// constrain its own height.
    func fillsHeight(minimum: CGFloat = 320) -> Self { with { $0.fillsHeight = minimum } }

    /// A slider whose number shows as a percentage of its value (1.25 as 125), as one in 0…1 does.
    func showsPercentage(_ value: Bool = true) -> Self { with { $0.showsPercentage = value } }

    /// No divider between this row and the row above it, which it goes with (a note, or a text
    /// field that a checkbox above turns on).
    func attachedToPreviousRow(_ value: Bool = true) -> Self { with { $0.attachedToPreviousRow = value } }

    /// A button whose action can't be undone, shown with a red title.
    func destructive(_ value: Bool = true) -> Self { with { $0.destructive = value } }

    /// Inset under the row above, as a refinement is (such as radio buttons under a prominent
    /// label that names them).
    func indented(_ value: Bool = true) -> Self { with { $0.indented = value } }

    /// A label shown as a title, not a note: it names the rows under it.
    func prominent(_ value: Bool = true) -> Self { with { $0.prominent = value } }

    /// A top-level custom view on the page itself, not in a box.
    func unboxed(_ value: Bool = true) -> Self { with { $0.unboxed = value } }

    /// No lines between a section's rows, as in a grid (rows below a view beside them keep
    /// theirs).
    func hidesRowSeparators(_ value: Bool = true) -> Self { with { $0.hidesRowSeparators = value } }

    /// An inline refinement at the end of its row, lined up with the controls of the rows around
    /// it, rather than just after its checkbox's title.
    func placedAtRowEnd(_ value: Bool = true) -> Self { with { $0.placedAtRowEnd = value } }

    /// Says what a slider's ends mean, under them. Most sliders want this, unless their meaning
    /// is obvious from the title.
    func sliderLabels(_ minimum: LocalizedStringResource, _ maximum: LocalizedStringResource) -> Self {
        with { $0.sliderLabels = (minimum, maximum) }
    }

    /// A numeric text field with a stepper beside it.
    func stepper(_ value: Bool = true) -> Self { with { $0.hasStepper = value } }

    /// The setting has light and dark variants (“Name (Light)”, “Name (Dark)”).
    func appearanceVariants(_ value: Bool = true) -> Self { with { $0.appearanceVariants = value } }

    /// The stored value may not be among the popup's items.
    func allowsUnlistedValue(_ value: Bool = true) -> Self { with { $0.allowsUnlistedValue = value } }

    /// Stores the value when editing ends rather than as the user types.
    func updatesWhenEditingEnds(_ value: Bool = true) -> Self { with { $0.updatesWhenEditingEnds = value } }

    /// The name search and the setting picker use.
    func displayName(_ name: LocalizedStringResource) -> Self { with { $0.displayName = .localized(name) } }

    /// Not found by searching Settings.
    func unsearchable(_ value: Bool = true) -> Self { with { $0.unsearchable = value } }

    /// Makes a segmented control as wide as its group's pop-ups (see `matchesPopupWidths`).
    func matchesPopupWidths(_ value: Bool = true) -> Self { with { $0.matchesPopupWidths = value } }

    /// More words that find this control in search.
    func searchKeywords(_ keywords: [LocalizedStringResource]) -> Self {
        with { $0.searchKeywords += keywords.map { .localized($0) } }
    }

    /// More words that find this control in search, worked out when the search index is made
    /// (such as the installed sounds' names).
    func searchKeywords(computed keywords: @escaping () -> String) -> Self {
        with { $0.searchKeywords.append(.computed(keywords)) }
    }

    /// More words that find this control in search, the same in every language (such as the
    /// names of URL schemes).
    func searchKeywords(verbatim keywords: [String]) -> Self {
        with { $0.searchKeywords += keywords.map { .verbatim($0) } }
    }

    /// Adds a search document for this node (a button or custom view), found by its name and
    /// keywords. `identifier` is what search results name it by; it defaults to the node's.
    /// `verbatimKeywords` are the same in every language (as the classic window's were).
    func searchDocument(_ displayName: LocalizedStringResource,
                        identifier: String? = nil,
                        keywords: [LocalizedStringResource] = [],
                        verbatimKeywords: [String] = []) -> Self {
        with {
            guard let id = identifier ?? $0.identifier ?? $0.binding?.identifier else {
                it_fatalError("A search document for a node with no identifier needs one")
            }
            $0.searchDocuments.append(SettingsSearchDocumentSpec(displayName: .localized(displayName),
                                                                 identifier: id,
                                                                 keywordPhrases: keywords.map { .localized($0) } + verbatimKeywords.map { .verbatim($0) },
                                                                 nodeIdentifier: nil))
        }
    }

    /// Settings this node edits besides its binding, such as what a button's sheet changes.
    func edits(_ settings: [SettingReference]) -> Self { with { $0.additionalEdits += settings } }

    /// What a synthetic binding's `get` reads besides profile settings: global settings read
    /// through the context, and notifications posted when something else it reads changes.
    func reads(_ settings: Set<SettingReference> = [], changes: [Notification.Name] = []) -> Self {
        with {
            $0.valueDependencies.settings.formUnion(settings)
            $0.valueDependencies.notifications.formUnion(changes)
        }
    }

    /// An integer text field whose range depends on other settings: `range` is read again
    /// whenever any of `dependsOn` changes.
    func range(_ range: @escaping (SettingsNodeContext) -> ClosedRange<Int>,
               dependsOn: SettingsConditionDependencies) -> Self {
        with {
            $0.dynamicIntegerRange = range
            $0.rangeDependencies = dependsOn
        }
    }

    /// Whether the setting shows as having its default value, when that isn't simply whether its
    /// stored value equals the default.
    func hasDefaultValue(_ provider: @escaping (SettingsNodeContext) -> Bool) -> Self {
        with { $0.hasDefaultValue = provider }
    }

    func toolTip(_ text: LocalizedStringResource) -> Self { with { $0.toolTip = .localized(text) } }

    /// A tooltip whose text is made when it's shown.
    func toolTip(computed text: @escaping () -> String) -> Self { with { $0.toolTip = .computed(text) } }

    func id(_ identifier: String) -> Self { with { $0.identifier = identifier } }

    /// Shows the title of this control (its row's, when it's a row's only control) highlighted
    /// while `condition` holds, such as when it isn't what it is by default.
    func titleHighlighted(when condition: SettingsCondition) -> Self {
        with { $0.titleHighlightCondition = condition }
    }

    /// The names of this control's outlets in the classic window's nib (XIB mode only).
    func xib(_ outlet: String, label: String? = nil, helpButton: String? = nil, stepper: String? = nil) -> Self {
        with {
            $0.xibOutlet = outlet
            $0.xibLabelOutlet = label
            $0.xibHelpButton = helpButton
            $0.xibStepperOutlet = stepper
        }
    }

    func ref<Control: NSView>(_ ref: ControlRef<Control>) -> Self { with { $0.controlRef = ref } }

    /// Called before a change is stored, with the new value. Return false to keep the old value.
    func willChange(_ handler: @escaping (SettingsNodeContext, Any?) -> Bool) -> Self {
        with { $0.willChange = handler }
    }

    /// Called after the user changes this setting.
    func onChange(_ handler: @escaping (SettingsNodeContext) -> Void) -> Self { with { $0.onChange = handler } }

    /// Called when the control is first made.
    func onBuild(_ handler: @escaping (NSView, SettingsNodeContext) -> Void) -> Self { with { $0.onBuild = handler } }

    /// Called when a number outside the range was entered, with that number.
    func onClamp(_ handler: @escaping (Int, SettingsNodeContext) -> Void) -> Self { with { $0.onClamp = handler } }
}

// MARK: - Walking

/// A node in the context of its page.
struct SettingsNodeVisit {
    var node: SettingsNode
    /// Section titles, popover and sheet button titles, and refined settings' titles above this
    /// node, outermost first.
    var path: [SettingsText]
    /// The label of the row this control is in, if any.
    var rowLabel: SettingsText?
    /// The setting this node refines, if it's inside a refinement.
    var refinedSetting: SettingReference?
    /// Every condition that must hold for this node to be enabled, with reasons: its own, its
    /// ancestors', and for a refinement, the one on the setting it refines (with no reason; a
    /// renderer can say “Requires …” from refinedSetting).
    var enabledConditions: [SettingsEnabledCondition]
    /// Every condition that must hold for this node to be visible.
    var visibleCondition: SettingsCondition?

    var enabledCondition: SettingsCondition? {
        SettingsNode.all(enabledConditions.map(\.condition))
    }

    /// What the setting is called: the control's display name or title, or its row's label.
    var title: SettingsText? {
        node.title ?? rowLabel
    }
}

extension Array where Element == SettingsNode {
    /// Visits every node, including refinements and the contents of popovers and sheets, in order.
    func walk(_ visit: (SettingsNodeVisit) -> Void) {
        for node in self {
            SettingsNode.walk(node, state: SettingsNode.WalkState(), visit)
        }
    }

    /// Every control that edits something (a setting or a synthetic value).
    var bindingVisits: [SettingsNodeVisit] {
        var result = [SettingsNodeVisit]()
        walk { visit in
            if visit.node.binding != nil {
                result.append(visit)
            }
        }
        return result
    }

    /// Every stored setting edited anywhere on the page, including light and dark variants and
    /// what custom views edit.
    var editedSettings: [SettingReference] {
        var result = [SettingReference]()
        var seen = Set<SettingReference>()
        walk { visit in
            for setting in visit.node.editedSettings where seen.insert(setting).inserted {
                result.append(setting)
            }
        }
        return result
    }

    /// The settings Bulk Copy from Selected Profile copies: editedSettings, less those of nodes
    /// excluded from it.
    var bulkCopySettings: [SettingReference] {
        var excluded = Set<SettingReference>()
        walk { visit in
            if visit.node.excludedFromBulkCopy {
                excluded.formUnion(visit.node.editedSettings)
            }
        }
        return editedSettings.filter { !excluded.contains($0) }
    }

    /// Problems in how the page uses nodes and modifiers.
    func validate() -> [String] {
        var problems = [String]()
        var filling = 0
        walk {
            problems += $0.node.problems
            if $0.node.fillsHeight != nil {
                filling += 1
            }
        }
        if filling > 1 {
            problems.append("\(filling) views fill the page's height; at most one may")
        }
        return problems
    }
}

extension SettingsNode {
    fileprivate struct WalkState {
        var path = [SettingsText]()
        var rowLabel: SettingsText?
        var refinedSetting: SettingReference?
        /// Explicit conditions from this node's ancestors.
        var enabled = [SettingsEnabledCondition]()
        /// Conditions from the settings this node refines; cleared by .independent().
        var refinement = [SettingsEnabledCondition]()
        var visible: SettingsCondition?
    }

    fileprivate static func walk(_ node: SettingsNode, state: WalkState, _ visit: (SettingsNodeVisit) -> Void) {
        var state = state
        if node.independent {
            state.refinement = []
        }
        // The refined control's own conditions count as refinement conditions for its
        // refinements (so .independent() can drop them), but as ordinary ones for itself.
        let ancestorsEnabled = state.enabled
        state.enabled += node.enabledConditions
        if let condition = node.visibleCondition {
            state.visible = state.visible.map { $0 && condition } ?? condition
        }
        visit(SettingsNodeVisit(node: node,
                                path: state.path,
                                rowLabel: state.rowLabel,
                                refinedSetting: state.refinedSetting,
                                enabledConditions: state.enabled + state.refinement,
                                visibleCondition: state.visible))

        var childState = state
        childState.rowLabel = nil
        switch node.kind {
        case .section(let title?, _):
            childState.path.append(title)
        case .popover(let title, _), .sheet(let title, _):
            childState.path.append(title)
        case .row(let label, _):
            childState.rowLabel = label
        default:
            break
        }
        for child in node.children {
            walk(child, state: childState, visit)
        }
        for view in node.beside {
            walk(view, state: childState, visit)
        }
        for child in node.belowBeside {
            walk(child, state: childState, visit)
        }

        // Refinements are under the refined setting in the path, and enabled only when it allows:
        // when the refined control is enabled and, for a checkbox, checked.
        // Conditions from further up the chain of refinements become ordinary ones, so
        // .independent() drops only what comes from this control.
        var refinementState = state
        refinementState.enabled = ancestorsEnabled + state.refinement
        refinementState.refinement = node.enabledConditions
        refinementState.rowLabel = nil
        if let title = node.title ?? state.rowLabel {
            refinementState.path.append(title)
        }
        refinementState.refinedSetting = node.setting
        for refinement in node.refinements {
            var refinedState = refinementState
            if let condition = refinement.condition ?? node.checkedCondition {
                refinedState.refinement.append(SettingsEnabledCondition(condition: condition, reason: nil))
            }
            for child in refinement.children {
                walk(child, state: refinedState, visit)
            }
        }
    }

    /// For a checkbox, the condition that it's checked.
    fileprivate var checkedCondition: SettingsCondition? {
        guard case .checkbox(_, let binding, let inverted) = kind, let setting = binding.reference else {
            return nil
        }
        let description = inverted ? "is off" : "is on"
        return .setting(setting, description: description) { value in
            let on = SettingsValueConversion.convert(value, to: Bool.self) == true
            return inverted ? !on : on
        }
    }

    fileprivate var problems: [String] {
        let name = binding?.identifier ?? identifier ?? title?.string ?? "\(kind)"
        var problems = [String]()
        for refinement in refinements {
            if binding == nil {
                problems.append("\(name): refinedBy on a node that edits nothing")
                continue
            }
            if refinement.condition == nil && checkedCondition == nil {
                problems.append("\(name): refinedBy needs refinedBy(when:) or refinedBy(enabledWhen:) here " +
                                "(only a checkbox of a stored setting implies one)")
            }
            if refinement.conditionValueType != nil, binding?.reference == nil {
                problems.append("\(name): refinedBy(when:) needs a stored setting")
            }
            if let conditionType = refinement.conditionValueType, let valueType, conditionType != valueType {
                problems.append("\(name): refinedBy condition tests \(conditionType), but the setting is \(valueType)")
            }
        }
        if alphaAllowed, !isColorWell {
            problems.append("\(name): alphaAllowed on something other than a color well")
        }
        if hasStepper, !isNumericTextField {
            problems.append("\(name): stepper on something other than a numeric text field")
        }
        if xibStepperOutlet != nil, !hasStepper {
            problems.append("\(name): xib(stepper:) on something without a stepper")
        }
        if onClamp != nil || dynamicIntegerRange != nil, !isIntegerTextField {
            problems.append("\(name): onClamp or range on something other than an integer text field")
        }
        if allowsUnlistedValue, !isPopup {
            problems.append("\(name): allowsUnlistedValue on something other than a popup")
        }
        if updatesWhenEditingEnds, !isTextField {
            problems.append("\(name): updatesWhenEditingEnds on something other than a text field")
        }
        if refinements.contains(where: \.inline) {
            if case .checkbox = kind {
            } else {
                problems.append("\(name): an inline refinement on something other than a checkbox")
            }
            for refinement in refinements where refinement.inline {
                for child in refinement.children {
                    switch child.kind {
                    case .section, .group, .row, .label, .checkbox, .sheet:
                        problems.append("\(name): an inline refinement that isn't a control, button or popover")
                    default:
                        break
                    }
                }
            }
        }
        if !beside.isEmpty {
            if case .section = kind {
            } else {
                problems.append("\(name): beside(_:) on something other than a section")
            }
            for view in beside {
                if case .custom = view.kind {
                } else {
                    problems.append("\(name): beside(_:) with something other than a custom view")
                }
            }
        }
        if fillsHeight != nil {
            if case .custom = kind {
            } else {
                problems.append("\(name): fillsHeight on something other than a custom view")
            }
        }
        if unboxed {
            if case .custom = kind {
            } else {
                problems.append("\(name): unboxed on something other than a custom view")
            }
        }
        if prominent {
            if case .label = kind {
            } else {
                problems.append("\(name): prominent on something other than a label")
            }
        }
        if !belowBeside.isEmpty {
            if case .section = kind, !beside.isEmpty {
            } else {
                problems.append("\(name): belowBeside on something other than a section with a view beside it")
            }
        }
        if destructive {
            if case .button = kind {
            } else {
                problems.append("\(name): destructive on something other than a button")
            }
        }
        if attachedToPreviousRow {
            switch kind {
            case .label, .custom, .popup(_, _, _, .radioButtons), .textField:
                break
            default:
                problems.append("\(name): attachedToPreviousRow on something other than a label, custom view, radio buttons or text field")
            }
        }
        if sliderLabels != nil {
            if case .slider = kind {
            } else {
                problems.append("\(name): sliderLabels on something other than a slider")
            }
        }
        if appearanceVariants, setting == nil, additionalEdits.isEmpty {
            problems.append("\(name): appearanceVariants on something with no stored setting")
        }
        if case .popup(_, .fixed(let items), let storesTags, _) = kind {
            for case let value? in items.map(\.value) {
                switch value {
                case .tag where !storesTags:
                    problems.append("\(name): a tag item in a popup that stores strings")
                case .string where storesTags:
                    problems.append("\(name): a string item in a popup that stores tags")
                default:
                    break
                }
            }
        }
        // Modifiers that describe a control do nothing on a node that edits nothing (a row's
        // modifiers don't reach its controls, and neither do a section's or group's).
        if binding == nil {
            let editsSettings = !additionalEdits.isEmpty
            var controlOnly = [String]()
            if hiddenFromActions { controlOnly.append("hiddenFromActions") }
            if appearanceVariants, !editsSettings { controlOnly.append("appearanceVariants") }
            if disabledValue != nil { controlOnly.append("whenDisabled") }
            if willChange != nil { controlOnly.append("willChange") }
            if onChange != nil, !editsSettings { controlOnly.append("onChange") }
            if onClamp != nil { controlOnly.append("onClamp") }
            // A custom view is a control, though what it edits may not be a setting (the leader).
            let isCustom = if case .custom = kind { true } else { false }
            if hasDefaultValue != nil, !editsSettings, !isCustom { controlOnly.append("hasDefaultValue") }
            if excludedFromBulkCopy, !editsSettings { controlOnly.append("excludedFromBulkCopy") }
            if case .row = kind, displayName != nil { controlOnly.append("displayName") }
            if !controlOnly.isEmpty {
                problems.append("\(name): \(controlOnly.joined(separator: ", ")) belong on a control, not here")
            }
        }
        return problems
    }

    private var isIntegerTextField: Bool {
        if case .textField(_, .integer, _) = kind {
            return true
        }
        return false
    }

    private var isTextField: Bool {
        switch kind {
        case .textField, .comboBox, .tokenField:
            return true
        default:
            return false
        }
    }

    private var isColorWell: Bool {
        if case .colorWell = kind {
            return true
        }
        return false
    }

    private var isNumericTextField: Bool {
        if case .textField(_, let format, _) = kind {
            switch format {
            case .integer, .double:
                return true
            case .string:
                return false
            }
        }
        return false
    }

    private var isPopup: Bool {
        if case .popup = kind {
            return true
        }
        return false
    }
}
