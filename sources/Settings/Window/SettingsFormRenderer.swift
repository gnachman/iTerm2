//
//  SettingsFormRenderer.swift
//  iTerm2
//
//  Makes the views for a Settings page in the new Settings window (docs/settings-rewrite.md,
//  “Window and navigation”). Pages are laid out as a grouped form, like System Settings: groups
//  of rows in rounded boxes, each row with its title on the leading side and its control on the
//  trailing side, and a group's title above its box.
//
//  How the tree maps to the form:
//  - A section is a titled group.
//  - A row of checkboxes (“Focus: [ ] … [ ] …”) is a group titled by the row's label, with a row
//    per checkbox. Any other row is one row: its label, then its controls. Labels lose their
//    colons.
//  - Controls not in a section or row share an untitled group with their neighbors.
//  - Refinements follow the control they refine, inset.
//
//  The renderer supports only what converted pages use so far, and stops on anything else so the
//  next conversion knows what to add.
//

import AppKit
import Carbon
import ColorPicker

/// The views made for a page, and what keeps them up to date.
final class SettingsForm {
    let view: NSView
    fileprivate(set) var items = [SettingsFormItem]()
    fileprivate var groups = [SettingsFormGroup]()

    fileprivate init(view: NSView) {
        self.view = view
    }

    /// Everything the form's values, enabled states and visibility depend on.
    var dependencies: SettingsConditionDependencies {
        var result = SettingsConditionDependencies()
        for item in items {
            if let condition = item.visit.enabledCondition {
                result.formUnion(condition.dependencies)
            }
            if let condition = item.visit.visibleCondition {
                result.formUnion(condition.dependencies)
            }
            if let condition = item.visit.node.titleHighlightCondition {
                result.formUnion(condition.dependencies)
            }
            if let setting = item.visit.node.setting {
                result.settings.insert(setting)
            }
            // What a custom view shows.
            result.settings.formUnion(item.visit.node.additionalEdits)
            // What a number field's range is read from.
            result.formUnion(item.visit.node.rangeDependencies)
            // What a synthetic binding's value is read from.
            result.formUnion(item.visit.node.valueDependencies)
        }
        return result
    }

    /// Shows each control's current value and enabled state, and shows or hides each row.
    func refresh(in context: SettingsNodeContext) {
        for item in items {
            item.refresh(in: context)
        }
        for group in groups {
            group.update()
        }
    }

    /// The control for a setting.
    func control(for setting: SettingReference) -> NSView? {
        items.first { $0.visit.node.setting == setting }?.control
    }

    /// The title of a setting's control, if it has one of its own.
    func title(for setting: SettingReference) -> NSTextField? {
        items.first { $0.visit.node.setting == setting }?.title
    }

    /// The control for a node with an identifier (a button) or a synthetic binding.
    func control(forNodeIdentifier identifier: String) -> NSView? {
        items.first {
            $0.visit.node.identifier == identifier || $0.visit.node.binding?.identifier == identifier
        }?.control
    }

    /// The bar showing that `control`'s setting isn't at its default, if it's been shown.
    func nonDefaultIndicator(for control: NSView) -> NSView? {
        items.first { $0.control === control }?.nonDefaultIndicator
    }

    /// The button whose popover holds `view`, if it's in one.
    func popoverButton(containing view: NSView) -> SettingsFormPopoverButton? {
        items.lazy.compactMap { $0.control as? SettingsFormPopoverButton }.first {
            view.isDescendant(of: $0.popoverContent)
        }
    }
}

/// Owns a row title's subscriptions to modifier key and app activation changes, ending them
/// when it's freed with its item.
final class SettingsFormModifierSubscription: NSObject {
    var observers = [NSObjectProtocol]()

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }
}

/// One control in the form, with the title that goes with it.
final class SettingsFormItem {
    let visit: SettingsNodeVisit
    let control: NSView
    /// The control's own title (a checkbox's), dimmed when it's disabled. A row's title shared by
    /// several controls belongs to the row instead.
    fileprivate var title: NSTextField?
    /// The title's color when enabled.
    fileprivate var enabledTitleColor = NSColor.labelColor
    /// What hides when the control isn't visible: its row's contents, or the control alone if it
    /// shares a row.
    fileprivate var hideable = [NSView]()
    fileprivate var showValue: ((Any?) -> Void)?
    /// Views that go with the control, after it (a text field's stepper): enabled, hidden and
    /// placed with it.
    fileprivate(set) var companions = [NSView]()
    /// Secondary text that goes with the control (a slider's end labels), dimmed when it's
    /// disabled.
    fileprivate var secondaryLabels = [NSTextField]()
    /// Owns the subscription that makes the title bold while a modifier key is pressed.
    fileprivate var modifierSubscription: SettingsFormModifierSubscription?
    /// The bar before the control saying its setting isn't at its default, made when first shown.
    fileprivate private(set) var nonDefaultIndicator: SettingsFormNonDefaultIndicator?
    private(set) var isVisible = true
    private(set) var isEnabled = true

    fileprivate init(visit: SettingsNodeVisit, control: NSView, companions: [NSView] = []) {
        self.visit = visit
        self.control = control
        self.companions = companions
        hideable = [control] + companions
    }

    /// The value the control edits, as it is now (with its default if it isn't set).
    fileprivate func value(in context: SettingsNodeContext) -> Any? {
        switch visit.node.binding {
        case .setting(let setting)?:
            return context.value(of: setting)
        case .synthetic(_, let get, _)?:
            return get(context)
        case nil:
            return nil
        }
    }

    fileprivate func refresh(in context: SettingsNodeContext) {
        isEnabled = visit.enabledCondition?.evaluate(in: context) ?? true
        if let showValue, visit.node.binding != nil {
            if !isEnabled, let disabledValue = visit.node.disabledValue {
                // What it means while disabled; the stored value is kept.
                showValue(disabledValue)
            } else {
                showValue(value(in: context))
            }
        }
        for view in [control] + companions {
            (view as? NSControl)?.isEnabled = isEnabled
        }
        if let custom = control as? SettingsFormCustomView {
            custom.refresh(in: context, enabled: isEnabled)
        }
        if !isEnabled {
            title?.textColor = .disabledControlTextColor
        } else if visit.node.titleHighlightCondition?.evaluate(in: context) == true {
            title?.textColor = .it_blue()
        } else {
            title?.textColor = enabledTitleColor
        }
        for label in secondaryLabels {
            label.textColor = isEnabled ? .secondaryLabelColor : .disabledControlTextColor
        }
        isVisible = visit.visibleCondition?.evaluate(in: context) ?? true
        // Hidden views take no clicks or focus. A row that keeps its space hides its contents,
        // not itself, so it stays the same height (SettingsFormRow).
        for view in hideable {
            view.isHidden = !isVisible
        }
        // As the classic window's indicator, it's hidden while the control is disabled.
        showNonDefaultIndicator(isVisible && isEnabled
                                && iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues)
                                && !hasDefaultValue(in: context))
    }

    /// Shows or hides the bar before the control, at the same distance from every kind of
    /// control's edge (its alignment rect's, which leaves out a focus ring or bezel shadow).
    private func showNonDefaultIndicator(_ shown: Bool) {
        if shown, nonDefaultIndicator == nil, let superview = control.superview {
            let bar = SettingsFormNonDefaultIndicator()
            superview.addSubview(bar)
            NSLayoutConstraint.activate([
                bar.widthAnchor.constraint(equalToConstant: SettingsFormNonDefaultIndicator.width),
                bar.trailingAnchor.constraint(equalTo: control.leadingAnchor,
                                              constant: -SettingsFormNonDefaultIndicator.gap),
                bar.topAnchor.constraint(equalTo: control.topAnchor),
                bar.bottomAnchor.constraint(equalTo: control.bottomAnchor),
            ])
            nonDefaultIndicator = bar
        }
        nonDefaultIndicator?.isHidden = !shown
    }
}

/// The bar before a control whose setting isn't at its default, when “Show indicators for
/// non-default values” is on. It's placed by constraints to the control alone, so it takes no
/// space in the layout.
final class SettingsFormNonDefaultIndicator: NSView {
    static let width = CGFloat(2)
    /// The space between the bar and the control.
    static let gap = CGFloat(6)

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.set()
        dirtyRect.intersection(bounds).fill()
    }
}

extension SettingsFormItem {
    /// Whether the setting has its default value, for the indicator of changed settings (as the
    /// classic window shows): the node's own idea of it, or whether the stored value (if any) is
    /// the default. Synthetic values without their own idea always count as default.
    fileprivate func hasDefaultValue(in context: SettingsNodeContext) -> Bool {
        if let hasDefaultValue = visit.node.hasDefaultValue {
            return hasDefaultValue(context)
        }
        if case .synthetic(_, let get, _)? = visit.node.binding {
            // What it would show with every setting it reads at its default.
            return Self.isEqual(get(context), get(SettingsDefaultsContext(base: context)))
        }
        guard case .setting(let setting)? = visit.node.binding,
              let stored = context.storedValue(of: setting) else {
            return true
        }
        return SettingsDefaultValues.isDefault(stored, for: setting.name, scope: setting.scope)
    }

    private static func isEqual(_ lhs: Any?, _ rhs: Any?) -> Bool {
        (lhs as? NSObject)?.isEqual(rhs) ?? (rhs == nil)
    }
}

/// What counts as a setting's default for the non-default indicator, as the classic window
/// decides it.
enum SettingsDefaultValues {
    /// What a new profile starts with (issue 11998): some settings it turns on are off in the
    /// defaults table, and a new profile shouldn't look changed.
    private static let newProfile: [String: Any] = {
        guard let url = Bundle(for: iTermProfilePreferences.self).url(forResource: "DefaultBookmark", withExtension: "plist"),
              let dictionary = NSDictionary(contentsOf: url) as? [String: Any] else {
            DLog("No DefaultBookmark.plist")
            return [:]
        }
        return dictionary
    }()

    static func defaultValue(for key: String, scope: SettingReference.Scope) -> Any? {
        switch scope {
        case .global:
            iTermPreferences.defaultObject(forKey: key)
        case .profile:
            newProfile[key] ?? iTermProfilePreferences.defaultObject(forKey: key)
        }
    }

    /// Numbers within a small epsilon are equal, or colors that should match wouldn't.
    static func isDefault(_ value: Any?, for key: String, scope: SettingReference.Scope) -> Bool {
        NSObject.object(defaultValue(for: key, scope: scope) as? NSObject,
                        isNullablyEqualTo: value as? NSObject,
                        epsilon: 0.001)
    }
}

/// Reads every setting as its default and stores nothing, for what a synthetic control would
/// show with nothing changed. Everything else is the context's.
private final class SettingsDefaultsContext: SettingsNodeContext {
    private let base: SettingsNodeContext

    init(base: SettingsNodeContext) {
        self.base = base
    }

    var window: NSWindow? { base.window }
    var profileType: ProfileType? { base.profileType }
    var isEditingCurrentSession: Bool { base.isEditingCurrentSession }
    var isEditingTmuxSession: Bool { base.isEditingTmuxSession }
    var readsDefaults: Bool { true }

    func value(of setting: SettingReference) -> Any? {
        SettingsDefaultValues.defaultValue(for: base.storedSetting(setting).name, scope: setting.scope)
    }

    func storedValue(of setting: SettingReference) -> Any? {
        nil
    }

    func isTrue(_ state: SettingsStateID) -> Bool {
        base.isTrue(state)
    }

    func set(_ value: Any?, for setting: SettingReference) {
        DLog("Ignoring a store of \(setting.name) while finding a synthetic control's default")
    }

    func storedSetting(_ setting: SettingReference) -> SettingReference {
        base.storedSetting(setting)
    }
}

/// A group's title and box. The group is hidden when all of its rows are.
private final class SettingsFormGroup {
    let container: NSView
    /// The stack of rows in the group's box.
    var rowsStack: NSStackView?
    /// The rows' trailing edge at the box's, until a view beside them takes the end of the box.
    var rowsTrailing: NSLayoutConstraint?
    /// The rows' bottom at the box's, unless rows go below them (belowBeside).
    var rowsHug: NSLayoutConstraint?
    /// No lines between rows, but above the first row below a view beside them.
    var hidesRowSeparators = false
    /// The index in `rows` of the first row below a view beside them, if any.
    var firstRowBelowBeside: Int?
    var rows = [SettingsFormRow]()
    var separators = [NSView]()
    /// Controls that stretch (text fields for strings and the like) in rows with a title: they
    /// start at the same place, after the widest of those titles.
    var aligned = [(control: NSView, title: NSTextField, rowView: NSView, indent: CGFloat)]()
    /// Controls at the end of their rows (pop-ups, buttons on rows of their own): they're made
    /// as wide as the widest, so their leading edges line up too.
    var widthMatched = [NSView]()
    /// Pop-ups on titled rows of their own. In a group with stretching controls they line up with
    /// those instead (starting after the widest title), so the group's controls share a leading edge.
    var popupRows = [(control: NSView, title: NSTextField, rowView: NSView, indent: CGFloat)]()

    init(container: NSView) {
        self.container = container
    }

    /// Starts the stretching controls just after the widest of their rows' titles, so they line
    /// up and are as wide as the row allows.
    func alignStretchingControls() {
        guard !aligned.isEmpty else {
            return
        }
        aligned += popupRows
        let lined = Set(popupRows.map { ObjectIdentifier($0.control) })
        widthMatched.removeAll { lined.contains(ObjectIdentifier($0)) }
        let titleGap: CGFloat = 12
        let widest = aligned.map { $0.indent + ceil($0.title.cell?.cellSize.width ?? $0.title.fittingSize.width) }.max() ?? 0
        let offset = 10 + widest + titleGap
        for entry in aligned {
            (entry.control as? SettingsFormTextField)?.naturalWidth?.isActive = false
            (entry.control as? SettingsFormSlider)?.naturalWidth?.isActive = false
            (entry.control as? SettingsFormTokenField)?.naturalWidth?.isActive = false
            (entry.control as? SettingsFormComboBox)?.naturalWidth?.isActive = false
            // Below the trailing stack's own hugging (just under defaultLow), so a control with an
            // intrinsic width (a pop-up) takes the row's spare room too, as a text field does.
            entry.control.setContentHuggingPriority(.init(200), for: .horizontal)
            // Not required, so a very long title wraps rather than squeezing the control away.
            let leading: NSLayoutConstraint
            if entry.control is SettingsFormSlider {
                // A slider stops growing at its widest, and stays at the row's end (with its
                // field) rather than at the column's start. Short of its widest, it starts at the
                // column like the rest.
                leading = entry.control.leadingAnchor.constraint(greaterThanOrEqualTo: entry.rowView.leadingAnchor,
                                                                 constant: offset)
                let widest = entry.control.widthAnchor.constraint(equalToConstant: SettingsFormRenderer.maximumSliderWidth)
                // Above its hugging, below what keeps the row in the page.
                widest.priority = .init(300)
                widest.isActive = true
            } else {
                leading = entry.control.leadingAnchor.constraint(equalTo: entry.rowView.leadingAnchor, constant: offset)
            }
            leading.priority = .init(999)
            leading.isActive = true
        }
    }

    /// Makes the controls at the ends of rows as wide as the widest of them.
    func matchWidths() {
        guard let first = widthMatched.first, widthMatched.count > 1 else {
            return
        }
        for control in widthMatched.dropFirst() {
            control.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true
        }
    }

    func update() {
        var anyShown = false
        for (index, row) in rows.enumerated() {
            row.update()
            // A separator above every row that takes space, but the first and notes about the
            // row above.
            separators[index].isHidden = row.view.isHidden || !anyShown || row.attachedToPrevious
                || (hidesRowSeparators && index != firstRowBelowBeside)
            anyShown = anyShown || !row.view.isHidden
        }
        container.isHidden = !rows.contains { $0.hasVisibleItems }
        // In a group with controls at the ends of its rows, every title stops a little short of
        // the row's end, so they all wrap at the same place. In a group with none, titles can
        // use the whole row.
        let hasTrailingControls = rows.contains { !$0.view.isHidden && $0.view.hasTrailingControls }
        let gap = hasTrailingControls ? SettingsFormRowView.titleTrailingGap : 0
        for row in rows where row.view.titleTrailingGap?.constant != gap {
            row.view.titleTrailingGap?.constant = gap
        }
    }
}

/// A row in a group's box.
private final class SettingsFormRow {
    let view: SettingsFormRowView
    var items = [SettingsFormItem]()
    /// A title shared by several controls. It dims with the first one that edits something.
    var sharedTitle: NSTextField?
    /// A note about the row above: no divider between them.
    var attachedToPrevious = false

    init(view: SettingsFormRowView) {
        self.view = view
    }

    var hasVisibleItems: Bool { items.isEmpty || items.contains { $0.isVisible } }

    func update() {
        // The row collapses when nothing in it is visible, unless it keeps its space (then its
        // items hide only their contents).
        let keepsSpace = items.contains { $0.visit.node.keepsSpaceWhenHidden }
        view.isHidden = !hasVisibleItems && !keepsSpace
        if let sharedTitle {
            let leader = items.first { $0.visit.node.binding != nil } ?? items.first
            sharedTitle.textColor = (leader?.isEnabled ?? true) ? .labelColor : .disabledControlTextColor
            sharedTitle.isHidden = !hasVisibleItems
        }
    }
}

/// Builds a SettingsForm from a page's nodes.
struct SettingsFormRenderer {
    /// Between the color wells of a row of them.
    static let colorWellSpacing: CGFloat = 8

    /// How far refinements are inset from what they refine.
    static let refinementIndent: CGFloat = 20
    /// A text field for a string.
    static let stringFieldWidth: CGFloat = 320
    /// However wide its row, a slider is no wider than this.
    static let maximumSliderWidth: CGFloat = 200
    /// The least a stretching control is squeezed to by a long title.
    static let minimumStretchedWidth: CGFloat = 120

    /// The fill of a group's box: a little darker than the window in light mode and a little
    /// lighter in dark mode.
    static let groupFillColor = NSColor(name: "SettingsFormGroupFill") { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark ? NSColor(white: 1, alpha: 0.05) : NSColor(white: 0, alpha: 0.035)
    }

    /// The border of a group's box: none, except with Increase Contrast, where the shade alone is
    /// too faint to see (as in System Settings).
    static let groupBorderColor = NSColor(name: "SettingsFormGroupBorder") { appearance in
        // Windows get a high-contrast appearance when Increase Contrast is turned on, so this
        // is resolved again then.
        let highContrast: [NSAppearance.Name] = [.accessibilityHighContrastAqua,
                                                 .accessibilityHighContrastDarkAqua]
        let match = appearance.bestMatch(from: [.aqua, .darkAqua] + highContrast)
        let increaseContrast = highContrast.contains { $0 == match } ||
            NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        return groupBorderColor(increaseContrast: increaseContrast)
    }

    static func groupBorderColor(increaseContrast: Bool) -> NSColor {
        increaseContrast ? .separatorColor : .clear
    }

    let context: SettingsNodeContext

    func render(_ nodes: [SettingsNode]) -> SettingsForm {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        let form = SettingsForm(view: stack)

        // Visits, keyed by the node's position, so rows get their nodes' full conditions.
        var visits = [SettingsNodeVisit]()
        nodes.walk { visits.append($0) }
        var builder = Builder(context: context, form: form, visits: visits)
        builder.build(nodes, into: stack)
        form.groups.forEach {
            $0.alignStretchingControls()
            $0.matchWidths()
        }
        // Every node must have been built; one left over would be silently missing.
        it_assert(builder.nextVisit == visits.count,
                  "Built \(builder.nextVisit) of \(visits.count) nodes; the rest aren't supported in the new Settings window yet")
        return form
    }

    /// The whole number in what was typed in a number field, kept in `range` (which has no
    /// negative numbers). Anything but digits is ignored, and an empty field means 0. `rewrite`
    /// says the field should show `value` instead of what was typed: something was ignored, or
    /// the number was over the range. A number under the range may be on its way to one in it
    /// (“1” on the way to 15 when the least is 10), so it's left as typed; the field shows the
    /// stored number when editing ends.
    static func integer(in text: String, range: ClosedRange<Int>) -> (value: Int, rewrite: Bool) {
        it_assert(range.lowerBound >= 0, "Negative ranges aren't supported")
        let digits = text.filter { $0.isASCII && $0.isNumber }
        let ignored = digits.count != text.count
        guard let number = digits.isEmpty ? 0 : Int(digits) else {
            // Too many digits.
            return (range.upperBound, true)
        }
        let clamped = min(max(number, range.lowerBound), range.upperBound)
        return (clamped, !text.isEmpty && (ignored || number > range.upperBound))
    }

    /// A setting's default value, if it has one.
    static func defaultValue(of setting: SettingReference) -> Any? {
        switch setting.scope {
        case .global:
            return iTermPreferences.keyHasDefaultValue(setting.name) ? iTermPreferences.defaultObject(forKey: setting.name) : nil
        case .profile:
            return iTermProfilePreferences.keyHasDefaultValue(setting.name) ? iTermProfilePreferences.defaultObject(forKey: setting.name) : nil
        }
    }

    /// How a field's default is named in the menu item that resets to it: the text or number, or
    /// “Empty Default”. Nil for a default a text field doesn't hold.
    static func resetTitleValue(_ value: Any) -> String? {
        if let string = value as? String {
            return string.isEmpty
                ? String(localized: "Settings.Form.EmptyDefault",
                         defaultValue: "Empty Default",
                         comment: "Name of an empty default value in the menu item “Reset to …” of a Settings text field")
                : string
        }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return decimalText(number.doubleValue)
        }
        return nil
    }

    /// A decimal number as a field shows it and sliderValue(in:) reads it: digits and a decimal
    /// point, never an exponent or grouping, with up to six decimal places.
    static func decimalText(_ value: Double) -> String {
        decimalFormatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private static let decimalFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 6
        return formatter
    }()

    /// The value typed in a slider's field, or nil if it isn't a number (digits with at most one
    /// decimal point, no sign) in range. A percentage is typed as 0–100 for 0–1.
    static func sliderValue(in text: String, range: ClosedRange<Double>, percentage: Bool) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              trimmed.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." }),
              trimmed.filter({ $0 == "." }).count <= 1,
              let typed = Double(trimmed) else {
            return nil
        }
        let value = percentage ? typed / 100 : typed
        return range.contains(value) ? value : nil
    }

    /// A row label without its colon: in a grouped form, row and group titles have none
    /// (“Focus:” is the group “Focus”).
    static func withoutColon(_ label: String) -> String {
        var result = label
        for suffix in [":", "："] where result.hasSuffix(suffix) {
            result.removeLast(suffix.count)
        }
        // French and others put a space (often non-breaking) before the colon.
        while let last = result.unicodeScalars.last, CharacterSet.whitespaces.contains(last) {
            result.unicodeScalars.removeLast()
        }
        return result
    }
}

private struct Builder {
    let context: SettingsNodeContext
    let form: SettingsForm
    /// Every node's visit, in walk order. Consumed in the same order as nodes are built.
    let visits: [SettingsNodeVisit]
    fileprivate(set) var nextVisit = 0
    /// The untitled group that loose controls are being added to, if any.
    var openGroup: SettingsFormGroup?

    init(context: SettingsNodeContext, form: SettingsForm, visits: [SettingsNodeVisit]) {
        self.context = context
        self.form = form
        self.visits = visits
    }

    /// The visit for `node`, which must be the next one in walk order. Nodes are built in the
    /// order walk() visits them: a node, the nodes inside it, then its refinements.
    private mutating func visit(for node: SettingsNode) -> SettingsNodeVisit {
        it_assert(nextVisit < visits.count, "Ran out of visits")
        let visit = visits[nextVisit]
        nextVisit += 1
        it_assert(Self.kindName(visit.node) == Self.kindName(node) &&
                  visit.node.binding?.identifier == node.binding?.identifier &&
                  visit.node.identifier == node.identifier &&
                  visit.node.title?.string == node.title?.string,
                  "Built \(Self.name(of: node)) out of walk order")
        return visit
    }

    mutating func build(_ nodes: [SettingsNode], into stack: NSStackView) {
        for node in nodes {
            buildTopLevel(node, into: stack)
        }
    }

    private mutating func buildTopLevel(_ node: SettingsNode, into stack: NSStackView) {
        checkSupported(node)
        switch node.kind {
        case .section(let title, let children):
            _ = visit(for: node)
            openGroup = nil
            let group = makeGroup(title: title?.string, in: stack, help: node.help)
            group.hidesRowSeparators = node.hidesRowSeparators
            for child in children {
                addRows(for: child, to: group)
            }
            var besideViews = [NSView]()
            for view in node.beside {
                besideViews.append(addBeside(view, to: group))
            }
            if !node.belowBeside.isEmpty {
                addBelowBeside(node.belowBeside, besideViews: besideViews, to: group)
            }
            openGroup = nil
        case .group(let children):
            _ = visit(for: node)
            for child in children {
                buildTopLevel(child, into: stack)
            }
        case .row(let label, let controls) where !controls.isEmpty && controls.allSatisfy(\.isCheckbox):
            let rowVisit = visit(for: node)
            openGroup = nil
            let group = makeGroup(title: SettingsFormRenderer.withoutColon(label.string), in: stack)
            group.container.toolTip = rowVisit.node.toolTip?.string
            for control in controls {
                addRows(for: control, to: group)
            }
            openGroup = nil
        case .custom where node.unboxed:
            // On the page, lined up with the sections' headers.
            openGroup = nil
            let item = makeItem(for: node, accessibilityLabel: nil)
            let holder = NSView()
            holder.translatesAutoresizingMaskIntoConstraints = false
            item.control.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(item.control)
            NSLayoutConstraint.activate([
                item.control.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
                item.control.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor, constant: -10),
                item.control.topAnchor.constraint(equalTo: holder.topAnchor),
                item.control.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            ])
            stack.addArrangedSubview(holder)
            holder.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            item.hideable = [holder]
        default:
            if openGroup == nil {
                openGroup = makeGroup(title: nil, in: stack)
            }
            addRows(for: node, to: openGroup!)
        }
    }

    /// Adds the row (or rows, with refinements) for a node inside a group.
    private mutating func addRows(for node: SettingsNode, to group: SettingsFormGroup, indent: CGFloat = 0) {
        checkSupported(node)
        let indent = node.indented ? indent + SettingsFormRenderer.refinementIndent : indent
        switch node.kind {
        case .group(let children) where node.sideBySide:
            // One row of buttons, lined up with checkboxes.
            _ = visit(for: node)
            let row = addRow(to: group, title: nil, indent: indent)
            for child in children {
                checkSupported(child)
                guard case .button = child.kind else {
                    it_fatalError("\(Self.name(of: child)): only buttons can be side by side")
                }
                let item = makeItem(for: child, accessibilityLabel: nil)
                row.items.append(item)
                addTrailing(item, to: row)
            }
            row.view.trailing?.leadingAnchor.constraint(equalTo: row.view.leadingAnchor, constant: 10 + indent).isActive = true
            for item in row.items {
                item.hideable = [item.control]
            }
        case .group(let children):
            _ = visit(for: node)
            for child in children {
                addRows(for: child, to: group, indent: indent)
            }
        case .row(let label, let controls) where !controls.isEmpty && controls.allSatisfy(\.isColorWellControl):
            // Like a checkbox: the wells lead and the title follows, rather than the title at one
            // end of the row and the wells across a wide gap at the other.
            let rowVisit = visit(for: node)
            let titleString = SettingsFormRenderer.withoutColon(label.string)
            let title = makeTitle(titleString, toolTip: rowVisit.node.toolTip?.string)
            var built = [SettingsFormItem]()
            for (index, control) in controls.enumerated() {
                checkSupported(control)
                built.append(makeItem(for: control, accessibilityLabel: index == 0 ? titleString : nil))
            }
            let wells: NSView
            if built.count == 1 {
                wells = built[0].control
            } else {
                let stack = NSStackView(views: built.map(\.control))
                stack.orientation = .horizontal
                stack.spacing = SettingsFormRenderer.colorWellSpacing
                stack.translatesAutoresizingMaskIntoConstraints = false
                wells = stack
            }
            let row = addRow(to: group, title: title, leading: wells, centersLeading: true, indent: indent)
            row.items += built
            if built.count == 1 {
                built[0].title = title
                built[0].hideable = row.view.subviews
                if let key = built[0].visit.node.titleBoldWhilePressed {
                    boldTitle(title, of: built[0], whilePressed: key)
                }
            } else {
                row.sharedTitle = title
            }
            for control in controls {
                addRefinements(of: control, to: group, indent: indent)
            }
        case .row(let label, let controls):
            let rowVisit = visit(for: node)
            let titleString = SettingsFormRenderer.withoutColon(label.string)
            let title = makeTitle(titleString, toolTip: rowVisit.node.toolTip?.string)
            let row = addRow(to: group, title: title, indent: indent)
            // A row of checkboxes is a group of its own, at the top level only (buildTopLevel). A
            // checkbox can follow the row's control, titled in place (Lines [1000] ☐ Unlimited).
            if controls.first?.isCheckbox == true {
                it_fatalError("\(titleString): a checkbox leading a row inside a section or refinement isn't supported in the new Settings window yet")
            }
            // A button names itself, so only a control that edits something takes the row's title.
            let leader = controls.firstIndex { $0.binding != nil }
            var built = [SettingsFormItem]()
            for (index, control) in controls.enumerated() {
                checkSupported(control)
                // VoiceOver names the row's main control by the row's title.
                let item = makeItem(for: control, accessibilityLabel: index == leader ? titleString : nil)
                if case .checkbox(let checkboxTitle, _, _) = control.kind, let button = item.control as? NSButton {
                    // Beside the row's control, a checkbox carries its own title.
                    button.title = checkboxTitle.string
                    button.setAccessibilityLabel(checkboxTitle.string)
                }
                row.items.append(item)
                built.append(item)
                addTrailing(item, to: row)
                addRefinements(of: control, to: group, indent: indent)
            }
            if built.count == 1 {
                built[0].title = title
                built[0].hideable = row.view.subviews
                if let key = built[0].visit.node.titleBoldWhilePressed {
                    boldTitle(title, of: built[0], whilePressed: key)
                }
            } else {
                row.sharedTitle = title
            }
            // A help button after the title takes room the title's column must leave for it.
            var helpWidth: CGFloat = 0
            if let help = rowVisit.node.help ?? built.lazy.compactMap({ $0.visit.node.help }).first {
                helpWidth = addHelpButton(help, after: title, in: row, title: titleString)
            }
            if let stretching = built.first(where: { Self.stretches($0) }) {
                group.aligned.append((control: stretching.control, title: title, rowView: row.view,
                                      indent: indent + helpWidth))
            }
            for item in built {
                if let labels = item.visit.node.sliderLabels {
                    addSliderLabels(labels, to: item, in: row, title: title)
                }
            }
            alignTitle(title, withFirstLineOf: built[leader ?? 0].control, in: row)
            if built.count == 1, !Self.stretches(built[0]) {
                if built[0].control is SettingsFormPopUpButton {
                    group.widthMatched.append(built[0].control)
                    group.popupRows.append((control: built[0].control, title: title, rowView: row.view, indent: indent))
                } else if let segmented = built[0].control as? SettingsFormSegmentedControl,
                          built[0].visit.node.matchesPopupWidths {
                    // Lined up as a pop-up is. Any room beyond its labels' goes to every segment alike.
                    segmented.segmentDistribution = .fillEqually
                    group.widthMatched.append(segmented)
                    group.popupRows.append((control: segmented, title: title, rowView: row.view, indent: indent))
                } else if let matching = built[0].control as? SettingsFormWidthMatchingView {
                    group.widthMatched += matching.widthMatchedControls
                }
            }
        case .checkbox(let title, _, _):
            let item = makeItem(for: node, accessibilityLabel: title.string)
            // The box leads and its title follows, as in any Mac checkbox. Clicking the title
            // clicks the box. The title wraps, which an NSButton's own title doesn't do well.
            let label = SettingsFormCheckboxTitle(wrappingLabelWithString: title.string)
            label.isSelectable = false
            label.toolTip = node.toolTip?.string
            label.checkbox = item.control as? NSButton
            // VoiceOver reads the title as the box's label.
            label.setAccessibilityElement(false)
            item.title = label
            let row = addRow(to: group, title: label, leading: item.control, indent: indent)
            row.items.append(item)
            if let help = node.help {
                it_assert(!node.refinements.contains { $0.inline },
                          "\(Self.name(of: node)): help and an inline refinement on one checkbox aren't supported yet")
                addHelpButton(help, after: label, in: row, title: title.string)
            }
            for refinement in node.refinements {
                if refinement.inline {
                    for child in refinement.children {
                        // A control that edits something takes the checkbox's title; a button
                        // or popover names itself.
                        addInline(child, after: label, in: row,
                                  accessibilityLabel: child.binding != nil ? title.string : nil)
                    }
                } else {
                    for child in refinement.children {
                        addRows(for: child, to: group, indent: indent + SettingsFormRenderer.refinementIndent)
                    }
                }
            }
            item.hideable = row.view.subviews
        case .label(let text):
            let nodeVisit = visit(for: node)
            let label = NSTextField(wrappingLabelWithString: text.string)
            label.isSelectable = false
            label.textColor = .secondaryLabelColor
            label.toolTip = node.toolTip?.string
            let row = addRow(to: group, title: label, indent: indent)
            row.attachedToPrevious = node.attachedToPreviousRow
            let item = SettingsFormItem(visit: nodeVisit, control: label)
            item.title = label
            if node.prominent {
                label.textColor = .labelColor
            }
            item.enabledTitleColor = node.prominent ? .labelColor : .secondaryLabelColor
            item.hideable = row.view.subviews
            row.items.append(item)
            form.items.append(item)
        default:
            let item = makeItem(for: node, accessibilityLabel: nil)
            let row = addRow(to: group, title: nil, indent: indent)
            row.attachedToPrevious = node.attachedToPreviousRow
            row.items.append(item)
            addTrailing(item, to: row)
            if let trailing = row.view.trailing {
                if case .custom = node.kind {
                    // A custom view on a row of its own takes the row's width.
                    trailing.leadingAnchor.constraint(equalTo: row.view.leadingAnchor, constant: 10 + indent).isActive = true
                    if item.control is SettingsFormStretchingView {
                        // All of it, not just as much as its content wants (a wrapping label's
                        // one-line width would stop it short, and a view whose height follows its
                        // width would shrink with the row's pull to be short).
                        item.control.setContentHuggingPriority(.init(1), for: .horizontal)
                        item.control.trailingAnchor.constraint(equalTo: trailing.trailingAnchor).isActive = true
                    }
                } else if item.control is SettingsFormRadioGroup || item.control is NSSegmentedControl {
                    // Untitled radio buttons and segmented controls line up with checkboxes,
                    // under their section's header.
                    trailing.leadingAnchor.constraint(equalTo: row.view.leadingAnchor, constant: 10 + indent).isActive = true
                } else if Self.stretches(item) {
                    // So does a text field with no title (one a checkbox turns on), starting at
                    // its indent like a dependent checkbox.
                    (item.control as? SettingsFormTextField)?.naturalWidth?.isActive = false
                    (item.control as? SettingsFormTokenField)?.naturalWidth?.isActive = false
                    (item.control as? SettingsFormSlider)?.naturalWidth?.isActive = false
                    trailing.leadingAnchor.constraint(equalTo: row.view.leadingAnchor, constant: 10 + indent).isActive = true
                } else if case .button = node.kind {
                    group.widthMatched.append(item.control)
                }
            }
            item.hideable = row.view.subviews
            addRefinements(of: node, to: group, indent: indent)
        }
    }

    /// A ? button that shows `help` in a popover, as the classic window's help buttons do.
    /// Without a title, VoiceOver calls it Help, as it does any help button.
    private func makeHelpButton(_ help: SettingsHelp, title: String?) -> NSButton {
        let button = SettingsFormHelpButton()
        if let title {
            button.setAccessibilityLabel(String(localized: "Settings.Window.HelpFor",
                                                defaultValue: "Help for \(title)",
                                                comment: "VoiceOver name of a help button. The argument is the setting's or section's title."))
        }
        button.onAction = { [weak context, weak button] in
            guard let context, let button else {
                return
            }
            (context as? PageContext)?.showHelp(help, from: button)
        }
        return button
    }

    /// Puts a help button just after a title in its row. Returns the room it takes after the
    /// title.
    @discardableResult
    private func addHelpButton(_ help: SettingsHelp, after title: NSTextField, in row: SettingsFormRow,
                               title string: String) -> CGFloat {
        let button = makeHelpButton(help, title: string)
        row.view.addSubview(button)
        // The title is as wide as its text, so the button follows it closely.
        title.setContentHuggingPriority(.required, for: .horizontal)
        var constraints = [
            button.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 4),
            button.centerYAnchor.constraint(equalTo: title.centerYAnchor),
        ]
        if let trailing = row.view.trailing {
            constraints.append(button.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -8))
        }
        NSLayoutConstraint.activate(constraints)
        // Shown and hidden with the row's first control.
        row.items.first?.hideable.append(button)
        return 4 + ceil(button.fittingSize.width)
    }

    /// Keeps a row's title beside its control's first line, at the top of a row the control makes
    /// tall (an expanded text field, a custom view of several lines), as System Settings does.
    /// In a row of the usual height this is where centering puts it anyway.
    private func alignTitle(_ title: NSTextField, withFirstLineOf control: NSView, in row: SettingsFormRow) {
        let constraint: NSLayoutConstraint
        if control is SettingsFormTextField || control is SettingsFormTokenField {
            constraint = title.firstBaselineAnchor.constraint(equalTo: control.firstBaselineAnchor)
        } else if let lines = control as? SettingsFormFirstLineView {
            constraint = title.centerYAnchor.constraint(equalTo: lines.firstLineView.centerYAnchor)
        } else {
            return
        }
        placeTitle(with: constraint, in: row)
    }

    /// Places a row's title with `constraint` instead of centering it in the row, which would
    /// otherwise make the row grow to keep both.
    private func placeTitle(with constraint: NSLayoutConstraint, in row: SettingsFormRow) {
        row.view.titleCentered?.isActive = false
        constraint.priority = .defaultHigh
        constraint.isActive = true
    }

    /// Says what a slider's ends mean, in small text under them. The row's title stays beside the
    /// slider.
    private func addSliderLabels(_ labels: (minimum: LocalizedStringResource, maximum: LocalizedStringResource),
                                 to item: SettingsFormItem, in row: SettingsFormRow, title: NSTextField) {
        guard let trailing = row.view.trailing else {
            it_fatalError("Not a form row")
        }
        let slider = item.control
        let views = [labels.minimum, labels.maximum].map { text in
            let label = NSTextField(labelWithString: String(localized: text))
            label.font = .systemFont(ofSize: NSFont.systemFontSize(for: .mini))
            label.textColor = .secondaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            row.view.addSubview(label)
            return label
        }
        let (minimum, maximum) = (views[0], views[1])
        let height = ceil(minimum.fittingSize.height)
        // Room under the controls for the labels.
        trailing.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: height, right: 0)
        // Near the row's top rather than centered with the labels, so they add little height.
        row.view.trailingCentered?.isActive = false
        row.view.trailingTop?.isActive = false
        trailing.topAnchor.constraint(equalTo: row.view.topAnchor, constant: 6).isActive = true
        placeTitle(with: title.centerYAnchor.constraint(equalTo: slider.centerYAnchor), in: row)
        NSLayoutConstraint.activate([
            minimum.leadingAnchor.constraint(equalTo: slider.leadingAnchor),
            maximum.trailingAnchor.constraint(equalTo: slider.trailingAnchor),
            maximum.leadingAnchor.constraint(greaterThanOrEqualTo: minimum.trailingAnchor, constant: 8),
            minimum.topAnchor.constraint(equalTo: slider.bottomAnchor),
            maximum.topAnchor.constraint(equalTo: slider.bottomAnchor),
            row.view.bottomAnchor.constraint(greaterThanOrEqualTo: minimum.bottomAnchor, constant: 3),
        ])
        item.secondaryLabels += views
        item.hideable += views
    }

    /// Puts a control just after a checkbox's title, in the checkbox's row.
    private mutating func addInline(_ node: SettingsNode, after title: NSTextField, in row: SettingsFormRow,
                                    accessibilityLabel: String?) {
        checkSupported(node)
        let item = makeItem(for: node, accessibilityLabel: accessibilityLabel)
        let control = item.control
        control.translatesAutoresizingMaskIntoConstraints = false
        if node.placedAtRowEnd, let trailing = row.view.trailing {
            // With the controls at the ends of the rows around it.
            trailing.addArrangedSubview(control)
            row.items.append(item)
            item.hideable = [control]
            return
        }
        row.view.addSubview(control)
        // The title is as wide as its text, so the control follows it closely.
        title.setContentHuggingPriority(.required, for: .horizontal)
        var constraints = [
            control.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 8),
            control.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            control.topAnchor.constraint(greaterThanOrEqualTo: row.view.topAnchor, constant: 5),
            control.bottomAnchor.constraint(lessThanOrEqualTo: row.view.bottomAnchor, constant: -5),
        ]
        if let trailing = row.view.trailing {
            constraints.append(control.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -12))
        }
        NSLayoutConstraint.activate(constraints)
        row.items.append(item)
        item.hideable = [control]
    }

    /// Adds rows under a group's rows and the views beside them, as wide as the box.
    private mutating func addBelowBeside(_ nodes: [SettingsNode], besideViews: [NSView], to group: SettingsFormGroup) {
        guard let rows = group.rowsStack, let content = rows.superview else {
            it_fatalError("A group has no box")
        }
        let below = NSStackView()
        below.orientation = .vertical
        below.alignment = .leading
        below.spacing = 0
        below.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(below)
        group.rowsHug?.isActive = false
        var constraints = [
            below.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            below.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            below.topAnchor.constraint(greaterThanOrEqualTo: rows.bottomAnchor),
            below.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ]
        let snug = below.topAnchor.constraint(equalTo: rows.bottomAnchor)
        snug.priority = .defaultLow
        constraints.append(snug)
        for view in besideViews {
            constraints.append(below.topAnchor.constraint(greaterThanOrEqualTo: view.bottomAnchor, constant: 10))
        }
        NSLayoutConstraint.activate(constraints)
        // Rows are added to the group's stack: these, to this one.
        group.firstRowBelowBeside = group.rows.count
        group.rowsStack = below
        for node in nodes {
            addRows(for: node, to: group)
        }
        group.rowsStack = rows
    }

    /// Puts a custom view at the right of a group's box, beside its rows, which then end before it.
    @discardableResult
    private mutating func addBeside(_ node: SettingsNode, to group: SettingsFormGroup) -> NSView {
        checkSupported(node)
        let item = makeItem(for: node, accessibilityLabel: nil)
        guard let rows = group.rowsStack, let content = rows.superview else {
            it_fatalError("\(Self.name(of: node)): a group has no box")
        }
        let view = item.control
        view.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(view)
        group.rowsTrailing?.isActive = false
        let centered = view.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        centered.priority = .defaultHigh
        NSLayoutConstraint.activate([
            rows.trailingAnchor.constraint(equalTo: view.leadingAnchor, constant: -4),
            view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            // Centered beside the rows, or setting the box's height if it's taller. (Not
            // required: rows below it, belowBeside, keep it above them.)
            centered,
            view.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: 10),
            view.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -10),
        ])
        item.hideable = [view]
        return view
    }

    /// Whether an item's control stretches to line up with others in its group.
    private static func stretches(_ item: SettingsFormItem) -> Bool {
        switch item.visit.node.kind {
        case .textField(_, .string, _), .slider, .tokenField, .comboBox:
            return true
        default:
            break
        }
        return item.control is SettingsFormStretchingView
    }

    private mutating func addRefinements(of node: SettingsNode, to group: SettingsFormGroup, indent: CGFloat) {
        for refinement in node.refinements {
            for child in refinement.children {
                addRows(for: child, to: group, indent: indent + SettingsFormRenderer.refinementIndent)
            }
        }
    }

    // MARK: - Controls

    /// Makes the control for a node that edits something or does something, and its item.
    private mutating func makeItem(for node: SettingsNode, accessibilityLabel: String?) -> SettingsFormItem {
        let nodeVisit = visit(for: node)
        let item: SettingsFormItem
        switch node.kind {
        case .checkbox(_, _, let inverted):
            let toggle = SettingsFormCheckbox()
            let checkboxItem = SettingsFormItem(visit: nodeVisit, control: toggle)
            checkboxItem.showValue = { [weak toggle] value in
                guard let toggle else {
                    return
                }
                let on = SettingsValueConversion.convert(value, to: Bool.self) == true
                toggle.state = (on != inverted) ? .on : .off
            }
            // Weak, since the context owns the view that owns the control that owns this.
            toggle.onAction = { [weak context, weak form, weak checkboxItem, weak toggle] in
                guard let context, let checkboxItem, let toggle else {
                    return
                }
                Self.store(toggle.state == .on ? !inverted : inverted, for: checkboxItem, form: form, context: context)
            }
            item = checkboxItem
        case .popup(_, let items, let storesTags, .menu):
            let popup = SettingsFormPopUpButton()
            popup.controlSize = .regular
            switch items {
            case .fixed(let items):
                popup.setItems(items)
            case .lazy(_, let build):
                popup.setItems(build(context))
            }
            let popupItem = SettingsFormItem(visit: nodeVisit, control: popup)
            if case .lazy(let names, let build) = items {
                // Built again when what it lists changes (such as the displays), keeping the
                // selection.
                popup.rebuild(on: names) { [weak context, weak popupItem, weak popup] in
                    guard let context, let popupItem, let popup else {
                        return
                    }
                    DLog("Rebuild the items of \(Self.name(of: popupItem.visit.node))")
                    popup.setItems(build(context))
                    popupItem.refresh(in: context)
                }
            }
            popupItem.showValue = { [weak popup] value in
                guard let popup else {
                    return
                }
                let index: Int
                if storesTags {
                    let tag = SettingsValueConversion.convert(value, to: Int.self)
                    index = popup.itemArray.firstIndex { !$0.isSeparatorItem && $0.tag == tag } ?? -1
                } else {
                    let string = SettingsValueConversion.convert(value, to: String.self)
                    index = popup.itemArray.firstIndex { ($0.representedObject as? String) == string } ?? -1
                }
                popup.selectItem(at: index)
            }
            popup.onAction = { [weak context, weak form, weak popupItem, weak popup] in
                guard let context, let popupItem, let selected = popup?.selectedItem else {
                    return
                }
                let value: Any? = storesTags ? selected.tag : selected.representedObject
                Self.store(value, for: popupItem, form: form, context: context)
            }
            item = popupItem
        case .slider(_, let range):
            item = makeSlider(visit: nodeVisit, range: range, percentage: node.showsPercentage,
                              accessibilityLabel: accessibilityLabel)
        case .textField(_, .integer(let range, _), _):
            item = makeIntegerField(node: node, visit: nodeVisit, range: range,
                                    accessibilityLabel: accessibilityLabel)
        case .textField(_, .double(let range), _):
            item = makeDoubleField(visit: nodeVisit, range: range, accessibilityLabel: accessibilityLabel)
        case .popup(_, .fixed(let items), _, .segmented):
            item = makeSegmentedControl(visit: nodeVisit, items: items)
        case .popup(_, .fixed(let items), _, .radioButtons):
            item = makeRadioGroup(visit: nodeVisit, items: items)
        case .popover(let title, let children):
            item = makePopoverButton(visit: nodeVisit, title: title.string, children: children)
        case .tokenField:
            item = makeTokenField(visit: nodeVisit, accessibilityLabel: accessibilityLabel)
        case .textField(_, .string, let placeholder):
            item = makeStringField(visit: nodeVisit, placeholder: placeholder?.string)
        case .comboBox(_, let suggestions):
            item = makeComboBox(visit: nodeVisit, suggestions: suggestions, accessibilityLabel: accessibilityLabel)
        case .colorWell(let binding):
            item = makeColorWell(node: node, visit: nodeVisit, binding: binding)
        case .custom(let make):
            let view = make(context)
            let customItem = SettingsFormItem(visit: nodeVisit, control: view)
            item = customItem
        case .button(let title, let action):
            let button = SettingsFormButton(title: title.string)
            button.bezelStyle = .rounded
            if node.destructive {
                // A push button's title isn't tinted by contentTintColor: color the title itself.
                // System red adapts to light and dark mode.
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                button.attributedTitle = NSAttributedString(string: title.string, attributes: [
                    .foregroundColor: NSColor.systemRed,
                    .font: button.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize),
                    .paragraphStyle: paragraph,
                ])
                button.hasDestructiveAction = true
            }
            button.onAction = { [weak context, weak form] in
                guard let context else {
                    return
                }
                action(context)
                // The action may have changed settings, such as a synthetic value's.
                form?.refresh(in: context)
            }
            item = SettingsFormItem(visit: nodeVisit, control: button)
        default:
            it_fatalError("\(Self.name(of: node)): \(node.kind) isn't supported in the new Settings window yet")
        }
        if let bindable = item.control as? (NSView & ExpressionBindableView),
           case .setting(let setting)? = node.binding, setting.scope == .profile {
            bindExpression(of: bindable, to: setting, item: item)
        }
        item.control.toolTip = node.toolTip?.string
        if let name = node.accessibilityName?.string ?? accessibilityLabel {
            item.control.setAccessibilityLabel(name)
        }
        item.control.setAccessibilityIdentifier(node.binding?.identifier ?? node.identifier)
        node.controlRef?.setView(item.control)
        node.onBuild?(item.control, context)
        form.items.append(item)
        return item
    }

    /// A color well for a profile color. It stores as the user drags in its picker, keeps the
    /// color's color space, and shows and edits the color's expression binding (in the profile's
    /// bindings, under the color's stored name, so a light or dark variant has its own).
    private func makeColorWell(node: SettingsNode, visit: SettingsNodeVisit, binding: SettingsBinding) -> SettingsFormItem {
        guard case .setting(let setting) = binding else {
            it_fatalError("\(Self.name(of: node)): only color wells for stored settings are supported")
        }
        let well = SettingsFormColorWell(frame: NSRect(x: 0, y: 0, width: 44, height: 22),
                                         colorSpace: NSColorSpace.it_default())
        well.alphaAllowed = node.alphaAllowed
        well.isContinuous = true
        well.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            well.widthAnchor.constraint(equalToConstant: 44),
            well.heightAnchor.constraint(equalToConstant: 22),
        ])
        // As in the classic window: the popover closing could otherwise leave a search field
        // remembering a first responder that's gone.
        well.willClosePopover = { [weak well] in
            well?.window?.makeFirstResponder(nil)
        }
        let item = SettingsFormItem(visit: visit, control: well)
        let bindingsSetting = SettingReference(scope: .profile, name: KEY_BINDINGS)
        item.showValue = { [weak well] value in
            // Empty when the color has no value (as an optional color, such as the tab color, in
            // a mode that doesn't set it).
            well?.color = (value as? NSDictionary)?.colorValue()
        }
        well.onAction = { [weak context, weak form, weak item, weak well] in
            guard let context, let item, let well, let color = well.color else {
                return
            }
            Self.store(color.dictionaryValuePreservingColorSpace, for: item, form: form, context: context)
            Self.clearPaletteBinding(of: setting, bindings: bindingsSetting, context: context)
        }
        return item
    }

    /// Shows and edits the expression a profile setting is bound to (in the profile's bindings,
    /// under the setting's stored name, so a light or dark variant has its own), for a control
    /// that can show one.
    private func bindExpression(of view: NSView & ExpressionBindableView, to setting: SettingReference,
                                item: SettingsFormItem) {
        view.typeHelp = iTermProfilePreferences.typeHelp(forKey: setting.name)
        let bindingsSetting = SettingReference(scope: .profile, name: KEY_BINDINGS)
        let showValue = item.showValue
        item.showValue = { [weak view, weak context] value in
            showValue?(value)
            guard let view, let context else {
                return
            }
            let bindings = context.value(of: bindingsSetting) as? NSDictionary
            view.expression = iTermProfilePreferences.expression(forBindingValue: bindings?[context.storedSetting(setting).name])
        }
        view.bindingDidChange = { [weak context, weak form, weak item] expression in
            guard let context else {
                return
            }
            var bindings = (context.value(of: bindingsSetting) as? [AnyHashable: Any]) ?? [:]
            // A palette binding covers the color and its light and dark variants; a binding the
            // user writes for one of them replaces it, rather than leaving the others behind.
            let stored = context.storedSetting(setting).name
            if iTermProfilePreferences.keyIsColor(stored) {
                bindings = iTermProfilePreferences.bindings(bindings,
                                                            byRemovingPaletteBindingsForBaseKey: iTermProfilePreferences.baseColorKey(forKey: stored))
            }
            bindings[stored] = expression
            DLog("Bind \(stored) to \(expression ?? "nothing")")
            context.set(bindings, for: bindingsSetting)
            if let form {
                form.refresh(in: context)
            } else {
                item?.refresh(in: context)
            }
        }
    }

    /// A color chosen in a well replaces a palette's binding of it (which would otherwise
    /// change it back). A binding the user wrote is left alone.
    private static func clearPaletteBinding(of setting: SettingReference, bindings bindingsSetting: SettingReference,
                                            context: SettingsNodeContext) {
        guard let bindings = context.value(of: bindingsSetting) as? [AnyHashable: Any], !bindings.isEmpty else {
            return
        }
        let base = iTermProfilePreferences.baseColorKey(forKey: context.storedSetting(setting).name)
        let updated = iTermProfilePreferences.bindings(bindings, byRemovingPaletteBindingsForBaseKey: base)
        if !(updated as NSDictionary).isEqual(to: bindings) {
            DLog("Clear the palette binding of \(base)")
            context.set(updated, for: bindingsSetting)
        }
    }

    /// A segmented control choosing one of a few values, stored as the chosen segment's tag.
    private func makeSegmentedControl(visit: SettingsNodeVisit, items: [SettingsPopupItem]) -> SettingsFormItem {
        let values = items.compactMap { item -> (String, Int)? in
            guard case .value(let title, .tag(let tag)) = item.kind else {
                return nil
            }
            return (title.string, tag)
        }
        let control = SettingsFormSegmentedControl(labels: values.map(\.0),
                                                   trackingMode: .selectOne,
                                                   target: nil,
                                                   action: nil)
        control.translatesAutoresizingMaskIntoConstraints = false
        for (index, value) in values.enumerated() {
            control.setTag(value.1, forSegment: index)
        }
        let item = SettingsFormItem(visit: visit, control: control)
        item.showValue = { [weak control] value in
            guard let control else {
                return
            }
            let tag = SettingsValueConversion.convert(value, to: Int.self)
            control.selectedSegment = values.firstIndex { $0.1 == tag } ?? -1
        }
        control.onAction = { [weak context, weak form, weak item, weak control] in
            guard let context, let item, let control, control.selectedSegment >= 0 else {
                return
            }
            Self.store(control.tag(forSegment: control.selectedSegment), for: item, form: form, context: context)
        }
        return item
    }

    /// One radio button per item, stacked, storing the chosen one's tag.
    private func makeRadioGroup(visit: SettingsNodeVisit, items: [SettingsPopupItem]) -> SettingsFormItem {
        let values = items.compactMap { item -> (title: String, tag: Int, toolTip: String?)? in
            guard case .value(let title, .tag(let tag)) = item.kind else {
                return nil
            }
            return (title.string, tag, item.toolTip?.string)
        }
        let group = SettingsFormRadioGroup(choices: values)
        let item = SettingsFormItem(visit: visit, control: group)
        item.showValue = { [weak group] value in
            group?.select(tag: SettingsValueConversion.convert(value, to: Int.self))
        }
        group.onChoice = { [weak context, weak form, weak item] tag in
            guard let context, let item else {
                return
            }
            Self.store(tag, for: item, form: form, context: context)
        }
        return item
    }

    /// A button that shows the node's children in a popover. They're built here, as part of the
    /// form, so they refresh and follow their conditions like any other control.
    private mutating func makePopoverButton(visit: SettingsNodeVisit, title: String,
                                            children: [SettingsNode]) -> SettingsFormItem {
        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 20
        content.translatesAutoresizingMaskIntoConstraints = false
        let enclosingGroup = openGroup
        openGroup = nil
        build(children, into: content)
        openGroup = enclosingGroup
        let button = SettingsFormPopoverButton(title: title, content: content)
        button.bezelStyle = .rounded
        // What it shows may have changed with nothing to say so (a paired phone's status).
        button.willShow = { [weak context, weak form] in
            guard let context else {
                return
            }
            form?.refresh(in: context)
        }
        return SettingsFormItem(visit: visit, control: button)
    }

    /// A field of tokens, stored as an array of strings (without surrounding spaces) as they
    /// change. A page can offer completions through onBuild (SettingsFormTokenField.completions).
    private func makeTokenField(visit: SettingsNodeVisit, accessibilityLabel: String?) -> SettingsFormItem {
        let field = SettingsFormTokenField()
        field.translatesAutoresizingMaskIntoConstraints = false
        field.naturalWidth = field.widthAnchor.constraint(equalToConstant: SettingsFormRenderer.stringFieldWidth)
        field.naturalWidth?.isActive = true
        if let accessibilityLabel {
            field.setAccessibilityLabel(accessibilityLabel)
        }
        let item = SettingsFormItem(visit: visit, control: field)
        // Nothing (or NSNull) is no tokens.
        func tokens(_ value: Any?) -> [String] {
            (value as? [Any])?.compactMap { $0 as? String } ?? []
        }
        item.showValue = { [weak field] value in
            guard let field else {
                return
            }
            let tokens = tokens(value)
            // Leave what's being typed alone.
            if field.currentEditor() != nil, field.tokens == tokens {
                return
            }
            if field.tokens != tokens {
                field.objectValue = tokens
            }
        }
        field.onChange = { [weak context, weak form, weak item, weak field] in
            guard let context, let item, let field else {
                return
            }
            // Editing ends with a change too, after the field's action stored it, and focusing
            // the field then leaving it is a change with nothing changed.
            guard field.tokens != tokens(item.value(in: context)) else {
                return
            }
            Self.store(field.tokens, for: item, form: form, context: context)
        }
        return item
    }

    /// A field for a decimal number in `range`. What's typed is stored when it's a number in
    /// range; when editing ends, the field shows the number stored.
    private func makeDoubleField(visit: SettingsNodeVisit, range: ClosedRange<Double>,
                                 accessibilityLabel: String?) -> SettingsFormItem {
        let field = SettingsFormTextField()
        field.alignment = .right
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 56).isActive = true
        if let accessibilityLabel {
            field.setAccessibilityLabel(accessibilityLabel)
        }
        let fieldItem = SettingsFormItem(visit: visit, control: field)
        fieldItem.showValue = { [weak field] value in
            guard let field else {
                return
            }
            let number = SettingsValueConversion.convert(value, to: Double.self) ?? range.lowerBound
            let string = SettingsFormRenderer.decimalText(number)
            defer {
                field.lastShownValue = string
            }
            // Leave what the user is typing alone (it may not be a number in range yet), unless
            // the value was changed elsewhere.
            if field.isBeingEdited, !field.isEndingEditing,
               field.isStoringTypedText || string == field.lastShownValue {
                return
            }
            field.stringValue = string
        }
        field.onTextChange = { [weak context, weak form, weak fieldItem, weak field] in
            guard let context, let fieldItem, let field else {
                return
            }
            let typed = field.stringValue.trimmingCharacters(in: .whitespaces)
            if let value = SettingsFormRenderer.sliderValue(in: typed, range: range, percentage: false) {
                // Stores and shows it again, which must leave what's typed alone.
                field.isStoringTypedText = true
                defer {
                    field.isStoringTypedText = false
                }
                Self.store(value, for: fieldItem, form: form, context: context)
            } else if let over = Double(typed), over > range.upperBound {
                // Too big: the most it can be, as an integer field does.
                field.stringValue = SettingsFormRenderer.decimalText(range.upperBound)
                Self.store(range.upperBound, for: fieldItem, form: form, context: context)
            }
            // Anything else isn't a number in range (yet).
        }
        field.onEndEditing = { [weak context, weak fieldItem] in
            guard let context, let fieldItem else {
                return
            }
            fieldItem.refresh(in: context)
        }
        offerReset(on: field, offer: field.resetOffer, item: fieldItem)
        return fieldItem
    }

    /// A field for a whole number, with a stepper if the node has one. What's typed is stored as
    /// it's typed, kept in range: anything but digits is dropped, and a number out of range
    /// becomes the nearest one in it (in the field too). An empty field stores the nearest
    /// number to 0 but stays empty until editing ends.
    private func makeIntegerField(node: SettingsNode, visit: SettingsNodeVisit, range: ClosedRange<Int>,
                                  accessibilityLabel: String?) -> SettingsFormItem {
        let field = SettingsFormTextField()
        field.alignment = .right
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 56).isActive = true
        var companions = [NSView]()
        var stepper: SettingsFormStepper?
        if node.hasStepper {
            let made = SettingsFormStepper()
            made.minValue = Double(range.lowerBound)
            made.maxValue = Double(range.upperBound)
            made.increment = 1
            made.valueWraps = false
            // VoiceOver names it as it does the field: by the row's title.
            if let accessibilityLabel {
                made.setAccessibilityLabel(accessibilityLabel)
            }
            stepper = made
            companions.append(made)
        }
        let fieldItem = SettingsFormItem(visit: visit, control: field, companions: companions)
        // A range that depends on other settings is read again each time it's needed.
        let dynamicRange = node.dynamicIntegerRange
        let currentRange: () -> ClosedRange<Int> = { [weak context] in
            guard let dynamicRange, let context else {
                return range
            }
            return dynamicRange(context)
        }
        let onClamp = node.onClamp
        // Stored when editing ends, not as it's typed (scrollback lines: typing 5000 mustn't
        // pass through 5, which would drop open sessions' history).
        let storesWhenEditingEnds = node.updatesWhenEditingEnds
        fieldItem.showValue = { [weak field, weak stepper] value in
            guard let field else {
                return
            }
            if storesWhenEditingEnds, field.isBeingEdited, !field.isEndingEditing {
                // What's typed isn't stored yet; leave it.
                return
            }
            let range = currentRange()
            stepper?.minValue = Double(range.lowerBound)
            stepper?.maxValue = Double(range.upperBound)
            if let text = value as? String, text.isEmpty {
                // Nothing to show (whenDisabled(showValue: ""), as for unlimited scrollback).
                field.stringValue = ""
                return
            }
            let number = SettingsValueConversion.convert(value, to: Int.self) ?? range.lowerBound
            stepper?.integerValue = number
            // Leave what the user is typing alone if it already says this.
            if field.isBeingEdited, !field.isEndingEditing,
               SettingsFormRenderer.integer(in: field.stringValue, range: range).value == number {
                return
            }
            field.stringValue = String(number)
        }
        field.onTextChange = { [weak context, weak form, weak fieldItem, weak field] in
            guard let context, let fieldItem, let field else {
                return
            }
            let range = currentRange()
            let typed = Int(String(field.stringValue.filter(\.isNumber)))
            let parsed = SettingsFormRenderer.integer(in: field.stringValue, range: range)
            if parsed.rewrite {
                field.stringValue = String(parsed.value)
                // Over the range: say why it was lowered (onClamp).
                if let typed, typed > range.upperBound {
                    onClamp?(typed, context)
                }
            }
            if storesWhenEditingEnds {
                return
            }
            Self.store(parsed.value, for: fieldItem, form: form, context: context)
        }
        field.onEndEditing = { [weak context, weak form, weak fieldItem, weak field] in
            // The field shows the number stored, written plainly (an empty field, “007”, or a
            // number under the range typed on the way to another).
            guard let context, let fieldItem else {
                return
            }
            if storesWhenEditingEnds, let field {
                let value = SettingsFormRenderer.integer(in: field.stringValue, range: currentRange()).value
                let stored = fieldItem.visit.node.setting.flatMap {
                    SettingsValueConversion.convert(context.value(of: $0), to: Int.self)
                }
                if value != stored {
                    Self.store(value, for: fieldItem, form: form, context: context)
                }
            }
            fieldItem.refresh(in: context)
        }
        stepper?.onAction = { [weak context, weak form, weak fieldItem, weak stepper] in
            guard let context, let fieldItem, let stepper else {
                return
            }
            Self.store(stepper.integerValue, for: fieldItem, form: form, context: context)
        }
        offerReset(on: field, offer: field.resetOffer, item: fieldItem)
        return fieldItem
    }

    /// A text field with suggestions to choose from (a terminal type). What's typed is stored as
    /// it's typed, as in a text field.
    private func makeComboBox(visit: SettingsNodeVisit, suggestions: SettingsPopupItems,
                              accessibilityLabel: String?) -> SettingsFormItem {
        let box = SettingsFormComboBox()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.completes = false
        box.usesDataSource = false
        let items: [SettingsPopupItem]
        switch suggestions {
        case .fixed(let fixed):
            items = fixed
        case .lazy(_, let build):
            items = build(context)
        }
        for item in items {
            switch item.kind {
            case .value(_, .string(let string)):
                box.addItem(withObjectValue: string)
            case .value(let title, .tag):
                box.addItem(withObjectValue: title.string)
            case .separator, .action:
                break
            }
        }
        box.numberOfVisibleItems = min(max(items.count, 1), 10)
        if let accessibilityLabel {
            box.setAccessibilityLabel(accessibilityLabel)
        }
        box.naturalWidth = box.widthAnchor.constraint(equalToConstant: SettingsFormRenderer.stringFieldWidth)
        box.naturalWidth?.isActive = true
        box.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let item = SettingsFormItem(visit: visit, control: box)
        offerReset(on: box, offer: box.resetOffer, item: item)
        item.showValue = { [weak box] value in
            guard let box, box.currentEditor() == nil else {
                return
            }
            box.stringValue = SettingsValueConversion.convert(value, to: String.self) ?? ""
        }
        box.onChange = { [weak context, weak form, weak item, weak box] in
            guard let context, let item, let box else {
                return
            }
            Self.store(box.stringValue, for: item, form: form, context: context)
        }
        return item
    }

    /// A field for a string, stored as it's typed.
    private func makeStringField(visit: SettingsNodeVisit, placeholder: String?) -> SettingsFormItem {
        let field = SettingsFormTextField()
        field.placeholderString = placeholder
        // Taller as its text gets longer.
        field.growsWithContent = true
        field.translatesAutoresizingMaskIntoConstraints = false
        // Its width when it isn't lined up with others (SettingsFormGroup.alignStretchingControls).
        field.naturalWidth = field.widthAnchor.constraint(equalToConstant: SettingsFormRenderer.stringFieldWidth)
        field.naturalWidth?.isActive = true
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: SettingsFormRenderer.minimumStretchedWidth).isActive = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let fieldItem = SettingsFormItem(visit: visit, control: field)
        fieldItem.showValue = { [weak field] value in
            guard let field else {
                return
            }
            let string = SettingsValueConversion.convert(value, to: String.self) ?? ""
            defer {
                field.lastShownValue = string
            }
            // Leave what the user is typing alone (what's stored may be shown differently, as a
            // tmux session's name is), unless it was changed elsewhere (turning off what it's
            // for may remove it).
            if field.isBeingEdited, !field.isEndingEditing,
               field.isStoringTypedText || string == field.lastShownValue {
                return
            }
            field.stringValue = string
        }
        field.onTextChange = { [weak context, weak form, weak fieldItem, weak field] in
            guard let context, let fieldItem, let field else {
                return
            }
            // Stores and shows it again, which must leave what's typed alone.
            field.isStoringTypedText = true
            defer {
                field.isStoringTypedText = false
            }
            Self.store(field.stringValue, for: fieldItem, form: form, context: context)
        }
        field.onEndEditing = { [weak context, weak fieldItem] in
            guard let context, let fieldItem else {
                return
            }
            fieldItem.refresh(in: context)
        }
        offerReset(on: field, offer: field.resetOffer, item: fieldItem)
        return fieldItem
    }

    /// A slider with a field and a stepper beside it, as in the classic window (iTermSlider). A
    /// range within 0–1 is shown as a percentage in the field. What's typed is stored once it's
    /// a number in range; anything else is left alone until editing ends, when the field shows
    /// the stored value again.
    private func makeSlider(visit: SettingsNodeVisit, range: ClosedRange<Double>, percentage showsPercentage: Bool,
                            accessibilityLabel: String?) -> SettingsFormItem {
        let percentage = showsPercentage || (range.lowerBound >= 0 && range.upperBound <= 1)
        let slider = SettingsFormSlider()
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.isContinuous = true
        slider.translatesAutoresizingMaskIntoConstraints = false
        // Until it lines up with the others in its group (alignStretchingControls).
        slider.naturalWidth = slider.widthAnchor.constraint(equalToConstant: 160)
        slider.naturalWidth?.isActive = true
        // However wide the row, so its ends stay near each other and its field.
        slider.widthAnchor.constraint(lessThanOrEqualToConstant: SettingsFormRenderer.maximumSliderWidth).isActive = true
        let field = SettingsFormTextField()
        field.alignment = .right
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let stepper = SettingsFormStepper()
        stepper.minValue = range.lowerBound
        stepper.maxValue = range.upperBound
        stepper.increment = percentage ? 0.01 : 1
        stepper.valueWraps = false
        if let accessibilityLabel {
            field.setAccessibilityLabel(accessibilityLabel)
            stepper.setAccessibilityLabel(accessibilityLabel)
        }
        let sliderItem = SettingsFormItem(visit: visit, control: slider, companions: [field, stepper])
        func text(for value: Double) -> String {
            String(Int((percentage ? value * 100 : value).rounded()))
        }
        sliderItem.showValue = { [weak slider, weak field, weak stepper] value in
            guard let slider, let field, let stepper else {
                return
            }
            let number = SettingsValueConversion.convert(value, to: Double.self) ?? range.lowerBound
            slider.doubleValue = number
            stepper.doubleValue = number
            let string = text(for: number)
            defer {
                field.lastShownValue = string
            }
            // Leave what the user is typing alone (it may not be a number in range yet), unless
            // the value was changed elsewhere (by the slider or stepper, say).
            if field.isBeingEdited, !field.isEndingEditing,
               field.isStoringTypedText || string == field.lastShownValue {
                return
            }
            field.stringValue = string
        }
        slider.onAction = { [weak context, weak form, weak sliderItem, weak slider] in
            guard let context, let sliderItem, let slider else {
                return
            }
            // A slider shown as a percentage stores whole percentages, as its field shows.
            let value = showsPercentage ? (slider.doubleValue * 100).rounded() / 100 : slider.doubleValue
            Self.store(value, for: sliderItem, form: form, context: context)
        }
        stepper.onAction = { [weak context, weak form, weak sliderItem, weak stepper] in
            guard let context, let sliderItem, let stepper else {
                return
            }
            Self.store(stepper.doubleValue, for: sliderItem, form: form, context: context)
        }
        field.onTextChange = { [weak context, weak form, weak sliderItem, weak field] in
            guard let context, let sliderItem, let field,
                  let value = SettingsFormRenderer.sliderValue(in: field.stringValue, range: range, percentage: percentage) else {
                // Not a number in range (yet).
                return
            }
            // Stores and shows it again, which must leave what's typed alone.
            field.isStoringTypedText = true
            defer {
                field.isStoringTypedText = false
            }
            Self.store(value, for: sliderItem, form: form, context: context)
        }
        field.onEndEditing = { [weak context, weak sliderItem] in
            guard let context, let sliderItem else {
                return
            }
            sliderItem.refresh(in: context)
        }
        return sliderItem
    }

    /// Makes a row's title bold while its modifier key is pressed. A key released while
    /// another app is active isn't seen, so the title is regular while iTerm2 isn't active. On
    /// becoming active again it shows the keys held then, except fn's: only fn's own events say
    /// whether it's pressed, so its title stays regular until the next one.
    private func boldTitle(_ title: NSTextField, of item: SettingsFormItem,
                           whilePressed key: SettingsModifierKey) {
        let regular = title.font ?? .systemFont(ofSize: NSFont.systemFontSize)
        let bold = NSFontManager.shared.convert(regular, toHaveTrait: .boldFontMask)
        let show = { [weak title] (pressed: Bool) in
            title?.font = pressed ? bold : regular
        }
        // Shows the current state where the flags tell it.
        let showCurrent = {
            if case .flags(let flags) = key {
                show(NSEvent.modifierFlags.contains(flags))
            }
        }
        showCurrent()
        let subscription = SettingsFormModifierSubscription()
        iTermFlagsChangedNotification.subscribe(subscription) { notification in
            let event = notification.event
            switch key {
            case .flags(let flags):
                show(event.modifierFlags.contains(flags))
            case .function:
                // As iTermApplication tracks fn.
                if event.keyCode == UInt16(kVK_Function) {
                    show(event.modifierFlags.contains(.function))
                }
            }
        }
        subscription.observers = [
            NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                   object: nil, queue: .main) { _ in
                show(false)
            },
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                   object: nil, queue: .main) { _ in
                showCurrent()
            },
        ]
        item.modifierSubscription = subscription
    }

    /// A right-click on a field holding a stored setting offers to reset it to its default when
    /// it holds something else, as the classic window does.
    private func offerReset(on field: NSTextField, offer: SettingsFormResetOffer, item: SettingsFormItem) {
        guard case .setting(let setting)? = item.visit.node.binding else {
            return
        }
        offer.make = { [weak context, weak form, weak item, weak field] in
            guard let context, let item, let field,
                  let value = SettingsFormRenderer.defaultValue(of: setting),
                  let shown = SettingsFormRenderer.resetTitleValue(value) else {
                return nil
            }
            if let current = context.value(of: setting) as? NSObject, current.isEqual(value) {
                return nil
            }
            let title = String(localized: "Settings.Form.ResetToDefault",
                               defaultValue: "Reset to \(shown)",
                               comment: "Menu item in a Settings text field’s context menu that sets it to its default; the parameter is the default value, or “Empty Default”")
            return (title, { [weak context, weak form, weak item, weak field] in
                guard let context, let item else {
                    return
                }
                DLog("Reset \(setting.name) to its default")
                field?.abortEditing()
                Self.store(value, for: item, form: form, context: context)
            })
        }
    }

    /// Stores a value the user chose, with the node's hooks around it, then refreshes the form
    /// (a synthetic value, or a condition, may depend on what changed in ways the page host
    /// doesn't watch).
    private static func store(_ value: Any?, for item: SettingsFormItem, form: SettingsForm?,
                              context: SettingsNodeContext) {
        let node = item.visit.node
        defer {
            if let form {
                form.refresh(in: context)
            } else {
                item.refresh(in: context)
            }
        }
        if let willChange = node.willChange, !willChange(context, value) {
            return
        }
        switch node.binding {
        case .setting(let setting)?:
            context.set(value, for: setting)
        case .synthetic(_, _, let set)?:
            set(context, value)
        case nil:
            break
        }
        node.onChange?(context)
    }

    // MARK: - Layout

    private func makeGroup(title: String?, in stack: NSStackView, help: SettingsHelp? = nil) -> SettingsFormGroup {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 6
        container.translatesAutoresizingMaskIntoConstraints = false
        if let title {
            let header = NSTextField(labelWithString: title)
            header.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            header.lineBreakMode = .byWordWrapping
            header.maximumNumberOfLines = 0
            if let help {
                // The header and its help button, side by side.
                let line = NSStackView(views: [header, makeHelpButton(help, title: title)])
                line.orientation = .horizontal
                line.alignment = .centerY
                line.spacing = 4
                container.addArrangedSubview(line)
                line.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor).isActive = true
            } else {
                container.addArrangedSubview(header)
                header.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor).isActive = true
            }
        } else if let help {
            // No title to put it after: at the trailing end, above the box.
            let line = NSStackView()
            line.orientation = .horizontal
            line.addView(makeHelpButton(help, title: nil), in: .trailing)
            container.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        }
        let box = NSBox()
        box.boxType = .custom
        // Like System Settings, a box stands out from the window by its shade, not a border
        // (except with Increase Contrast).
        box.cornerRadius = 10
        box.borderWidth = 1
        box.borderColor = SettingsFormRenderer.groupBorderColor
        box.fillColor = SettingsFormRenderer.groupFillColor
        box.titlePosition = .noTitle
        box.contentViewMargins = .zero
        box.translatesAutoresizingMaskIntoConstraints = false
        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 0
        rows.translatesAutoresizingMaskIntoConstraints = false
        box.contentView = NSView()
        box.contentView!.addSubview(rows)
        let rowsTrailing = rows.trailingAnchor.constraint(equalTo: box.contentView!.trailingAnchor)
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: box.contentView!.leadingAnchor),
            rowsTrailing,
            rows.topAnchor.constraint(equalTo: box.contentView!.topAnchor),
            // The box is as tall as its rows, or as a view beside them that's taller.
            rows.bottomAnchor.constraint(lessThanOrEqualTo: box.contentView!.bottomAnchor),
        ])
        let hug = rows.bottomAnchor.constraint(equalTo: box.contentView!.bottomAnchor)
        hug.priority = .init(749)
        hug.isActive = true
        container.addArrangedSubview(box)
        box.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        stack.addArrangedSubview(container)
        container.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let group = SettingsFormGroup(container: container)
        group.rowsStack = rows
        group.rowsTrailing = rowsTrailing
        group.rowsHug = hug
        form.groups.append(group)
        return group
    }

    /// Adds a row to a group's box. `title` (if any) goes on the leading side; controls are added
    /// to its trailing side with addTrailing.
    /// `leading` (a checkbox) goes before the title.
    /// `leading` is a checkbox lined up with the title's first line, or with `centersLeading`, a
    /// view with no text of its own (color wells) centered beside the title.
    private func addRow(to group: SettingsFormGroup, title: NSView?, leading: NSView? = nil,
                        centersLeading: Bool = false, indent: CGFloat) -> SettingsFormRow {
        guard let rows = group.rowsStack else {
            it_fatalError("Group has no box")
        }
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        rows.addArrangedSubview(separator)
        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: rows.leadingAnchor, constant: 10),
            separator.trailingAnchor.constraint(equalTo: rows.trailingAnchor, constant: -10),
        ])
        group.separators.append(separator)

        let rowView = SettingsFormRowView()
        rowView.translatesAutoresizingMaskIntoConstraints = false
        let trailing = NSStackView()
        trailing.orientation = .horizontal
        trailing.spacing = 8
        trailing.translatesAutoresizingMaskIntoConstraints = false
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
        rowView.addSubview(trailing)
        rowView.trailing = trailing
        let trailingTop = trailing.topAnchor.constraint(greaterThanOrEqualTo: rowView.topAnchor, constant: 7)
        rowView.trailingTop = trailingTop
        let trailingCentered = trailing.centerYAnchor.constraint(equalTo: rowView.centerYAnchor)
        rowView.trailingCentered = trailingCentered
        var constraints = [
            trailing.trailingAnchor.constraint(equalTo: rowView.trailingAnchor, constant: -10),
            trailingCentered,
            trailingTop,
            rowView.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
        ]
        // As short as its contents allow.
        let compact = rowView.heightAnchor.constraint(equalToConstant: 0)
        compact.priority = .defaultLow
        constraints.append(compact)
        if let title {
            title.translatesAutoresizingMaskIntoConstraints = false
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            title.setContentHuggingPriority(.defaultLow, for: .horizontal)
            rowView.addSubview(title)
            // Centered beside the controls, unless it wraps to more lines than they're tall.
            // The extra margin titles keep in a group with trailing controls. SettingsFormGroup.update()
            // drops it in a group with none.
            let titleTrailingGap = title.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor,
                                                                   constant: SettingsFormRowView.titleTrailingGap)
            rowView.titleTrailingGap = titleTrailingGap
            let centered = title.centerYAnchor.constraint(equalTo: rowView.centerYAnchor)
            centered.priority = .defaultHigh
            rowView.titleCentered = centered
            if let leading {
                leading.translatesAutoresizingMaskIntoConstraints = false
                leading.setContentHuggingPriority(.required, for: .horizontal)
                leading.setContentCompressionResistancePriority(.required, for: .horizontal)
                rowView.addSubview(leading)
                constraints.append(leading.leadingAnchor.constraint(equalTo: rowView.leadingAnchor, constant: 10 + indent))
                if centersLeading {
                    constraints += [
                        leading.centerYAnchor.constraint(equalTo: rowView.centerYAnchor),
                        leading.topAnchor.constraint(greaterThanOrEqualTo: rowView.topAnchor, constant: 5),
                        leading.bottomAnchor.constraint(lessThanOrEqualTo: rowView.bottomAnchor, constant: -5),
                        title.leadingAnchor.constraint(equalTo: leading.trailingAnchor, constant: 8),
                    ]
                } else {
                    constraints += [
                        // Beside the title's first line, even when it wraps.
                        leading.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
                        leading.topAnchor.constraint(greaterThanOrEqualTo: rowView.topAnchor, constant: 8),
                        // A native checkbox's gap between box and title. The box's alignment
                        // rect is narrower than what it draws, and the label's text inset makes
                        // up the rest.
                        title.leadingAnchor.constraint(equalTo: leading.trailingAnchor, constant: 6),
                    ]
                }
            } else {
                constraints.append(title.leadingAnchor.constraint(equalTo: rowView.leadingAnchor,
                                                                  constant: 10 + indent))
            }
            constraints += [
                title.topAnchor.constraint(greaterThanOrEqualTo: rowView.topAnchor, constant: 8),
                title.bottomAnchor.constraint(lessThanOrEqualTo: rowView.bottomAnchor, constant: -8),
                centered,
                titleTrailingGap,
            ]
        } else {
            constraints.append(trailing.leadingAnchor.constraint(greaterThanOrEqualTo: rowView.leadingAnchor,
                                                                 constant: 10 + indent))
        }
        NSLayoutConstraint.activate(constraints)
        rows.addArrangedSubview(rowView)
        rowView.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        let row = SettingsFormRow(view: rowView)
        group.rows.append(row)
        return row
    }

    private func addTrailing(_ item: SettingsFormItem, to row: SettingsFormRow) {
        guard let trailing = row.view.trailing else {
            it_fatalError("Not a form row")
        }
        if item.visit.node.keepsSpaceWhenHidden {
            // Hidden, it still takes its place among the row's controls.
            trailing.detachesHiddenViews = false
        }
        if (item.control as? SettingsFormTextField)?.growsWithContent == true {
            // The field grows down from the row's top, with anything beside it at its first line.
            trailing.alignment = .top
        }
        for view in [item.control] + item.companions {
            trailing.addArrangedSubview(view)
        }
    }

    private func makeTitle(_ string: String, toolTip: String?) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: string)
        label.isSelectable = false
        label.toolTip = toolTip
        return label
    }

    // MARK: - Checks

    /// The node's kind without its associated values, such as “checkbox”.
    private static func kindName(_ node: SettingsNode) -> String {
        String(String(describing: node.kind).prefix { $0 != "(" })
    }

    private static func name(of node: SettingsNode) -> String {
        node.binding?.identifier ?? node.identifier ?? node.title?.string ?? "\(node.kind)"
    }

    /// Stops on anything the renderer can't show yet, rather than silently dropping it.
    private func checkSupported(_ node: SettingsNode) {
        let name = Self.name(of: node)
        switch node.kind {
        case .section, .group, .row, .label, .button, .checkbox:
            break
        case .popup(_, .fixed(let items), true, .segmented), .popup(_, .fixed(let items), true, .radioButtons):
            for item in items {
                if case .value = item.kind {
                } else {
                    it_fatalError("\(name): only values in segmented controls and radio buttons are supported in the new Settings window")
                }
            }
        case .popover:
            break
        case .tokenField(let binding):
            if case .synthetic = binding {
                it_fatalError("\(name): synthetic token fields aren't supported in the new Settings window yet")
            }
        case .textField(_, .double, nil):
            if case .synthetic? = node.binding {
                it_fatalError("\(name): synthetic number fields aren't supported in the new Settings window yet")
            }
        case .popup(_, .fixed(let items), _, .menu):
            for item in items {
                if case .action = item.kind {
                    it_fatalError("\(name): action items in popups aren't supported in the new Settings window yet")
                }
            }
        case .popup(_, .lazy, _, .menu):
            // Action items are caught when the items are built.
            break
        case .comboBox(let binding, _):
            if case .synthetic = binding {
                it_fatalError("\(name): synthetic combo boxes aren't supported in the new Settings window yet")
            }
        case .textField(_, .integer(let range, unsigned: false), nil):
            if range.lowerBound < 0 {
                it_fatalError("\(name): negative ranges aren't supported in the new Settings window yet")
            }
            if node.updatesWhenEditingEnds, node.setting == nil {
                it_fatalError("\(name): updatesWhenEditingEnds needs a stored setting in the new Settings window")
            }
            if case .synthetic? = node.binding {
                it_fatalError("\(name): synthetic number fields aren't supported in the new Settings window yet")
            }
        case .slider:
            break
        case .textField(_, .string(secure: false, multiline: false), _):
            if node.updatesWhenEditingEnds {
                it_fatalError("\(name): updatesWhenEditingEnds isn't supported in the new Settings window yet")
            }
        case .custom:
            break
        case .colorWell(let binding) where binding.reference?.scope != .profile:
            it_fatalError("\(name): only color wells for profile settings are supported in the new Settings window")
        case .colorWell:
            break
        case .popup, .sheet, .textField:
            it_fatalError("\(name): \(node.kind) isn't supported in the new Settings window yet")
        }
        var unsupported = [String]()
        if node.allowsUnlistedValue { unsupported.append("allowsUnlistedValue") }
        if node.binding == nil, node.onChange != nil { unsupported.append("onChange on a node that edits nothing") }
        if node.enabledConditions.contains(where: { $0.reason != nil }) { unsupported.append("enabled(when:because:)") }
        if case .section = node.kind, node.toolTip != nil { unsupported.append("toolTip on a section") }
        switch node.kind {
        case .section, .group, .row:
            if node.keepsSpaceWhenHidden { unsupported.append("keepsSpaceWhenHidden on a row, section or group") }
        default:
            break
        }
        if !node.refinements.isEmpty, node.binding == nil { unsupported.append("refinedBy on a node that edits nothing") }
        it_assert(unsupported.isEmpty,
                  "\(name): \(unsupported.joined(separator: ", ")) not supported in the new Settings window yet")
    }
}

private extension SettingsNode {
    var isCheckbox: Bool {
        if case .checkbox = kind {
            return true
        }
        return false
    }

    var isColorWellControl: Bool {
        if case .colorWell = kind {
            return true
        }
        return false
    }
}

// MARK: - Views

/// A row in a group's box.
final class SettingsFormRowView: NSView {
    fileprivate var trailing: NSStackView?
    /// The least space above the trailing controls.
    fileprivate var trailingTop: NSLayoutConstraint?
    /// The trailing controls centered in the row.
    fileprivate var trailingCentered: NSLayoutConstraint?
    /// The title centered in the row, until it's placed beside part of its control instead.
    fileprivate var titleCentered: NSLayoutConstraint?
    /// The least space between the title and the trailing controls.
    fileprivate var titleTrailingGap: NSLayoutConstraint?
    fileprivate static let titleTrailingGap: CGFloat = -12

    /// Whether the row's trailing controls take any room: some are shown, or hidden ones keep
    /// their space.
    fileprivate var hasTrailingControls: Bool {
        guard let trailing else {
            return false
        }
        if !trailing.detachesHiddenViews && !trailing.arrangedSubviews.isEmpty {
            return true
        }
        return trailing.arrangedSubviews.contains { !$0.isHidden }
    }
}

/// Controls that call a closure, so the form needn't be an Objective-C target.
/// A checkbox (the classic window's, which can be bound to an expression) that calls a closure
/// when clicked.
final class SettingsFormCheckbox: SettingsCheckbox {
    var onAction: (() -> Void)?

    init() {
        super.init(frame: .zero)
        setButtonType(.switch)
        title = ""
        target = self
        action = #selector(performOnAction(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    @objc private func performOnAction(_ sender: Any?) {
        onAction?()
    }
}

/// A checkbox's title, which clicks the box when clicked. Like a native checkbox's title, the box
/// highlights while the mouse is down over it and is clicked on mouse up; dragging off cancels.
final class SettingsFormCheckboxTitle: NSTextField {
    weak var checkbox: NSButton?
    private var tracking = false

    override func mouseDown(with event: NSEvent) {
        guard let checkbox, checkbox.isEnabled else {
            super.mouseDown(with: event)
            return
        }
        tracking = true
        checkbox.highlight(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard tracking else {
            super.mouseDragged(with: event)
            return
        }
        checkbox?.highlight(isInside(event))
    }

    override func mouseUp(with event: NSEvent) {
        guard tracking else {
            super.mouseUp(with: event)
            return
        }
        tracking = false
        checkbox?.highlight(false)
        if isInside(event), let checkbox, checkbox.isEnabled {
            checkbox.performClick(nil)
        }
    }

    private func isInside(_ event: NSEvent) -> Bool {
        bounds.contains(convert(event.locationInWindow, from: nil))
    }
}

/// A text field that reports edits through closures.
/// A custom view that stretches like a text field for a string: in a row with a title, it lines
/// up with the group's other such controls and is as wide as the row allows.
protocol SettingsFormStretchingView: NSView {}

/// A view that fills a page's spare height (fillsHeight) and knows the least height it can be,
/// which may change (a list-and-detail editor's detail grows and shrinks with the selection).
protocol SettingsFormFillingView: NSView {
    var minimumFillHeight: CGFloat { get }
    /// Called when minimumFillHeight changes; the page sets it.
    var minimumFillHeightDidChange: (() -> Void)? { get set }
}

/// A custom view of several lines: its row's title goes beside the first.
protocol SettingsFormFirstLineView: NSView {
    var firstLineView: NSView { get }
}

/// A custom view whose controls at its trailing end are made as wide as the pop-ups at the ends
/// of the other rows in its group, so they line up.
protocol SettingsFormWidthMatchingView: NSView {
    var widthMatchedControls: [NSView] { get }
}

/// A custom view (SettingsNode.custom) that shows settings: the form asks it to show their values
/// whenever it refreshes.
protocol SettingsFormCustomView: NSView {
    func refresh(in context: SettingsNodeContext, enabled: Bool)
}

/// The “Reset to …” item a Settings text field or combo box puts first in its field editor's
/// context menu when it holds something other than its setting's default.
final class SettingsFormResetOffer: NSObject {
    /// The item's title and what choosing it does, or nil for no item.
    var make: (() -> (title: String, reset: () -> Void)?)?
    private var pendingReset: (() -> Void)?

    /// Puts the item first in `menu`, if there's one to offer.
    func addItem(to menu: NSMenu) -> NSMenu {
        guard let offer = make?() else {
            return menu
        }
        pendingReset = offer.reset
        let item = NSMenuItem(title: offer.title, action: #selector(chosen(_:)), keyEquivalent: "")
        item.target = self
        menu.insertItem(item, at: 0)
        menu.insertItem(.separator(), at: 1)
        return menu
    }

    @objc private func chosen(_ sender: Any?) {
        let reset = pendingReset
        pendingReset = nil
        reset?()
    }
}

final class SettingsFormTextField: NSTextField, NSTextFieldDelegate {
    var onTextChange: (() -> Void)?
    let resetOffer = SettingsFormResetOffer()
    /// For a page (through SettingsNode.onBuild): editing is ending, before the field shows the
    /// stored value again.
    var willEndEditing: (() -> Void)?
    var onEndEditing: (() -> Void)?
    /// For a string: its width unless it's lined up with others.
    fileprivate(set) var naturalWidth: NSLayoutConstraint?

    init() {
        super.init(frame: .zero)
        delegate = self
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    // MARK: Resetting to the default

    /// The field editor's context menu (it asks the field, its delegate), with “Reset to …”
    /// first when the field holds something other than its default. The selector is spelled
    /// out: the field doesn't adopt NSTextViewDelegate, so Swift wouldn't name it as AppKit asks.
    @objc(textView:menu:forEvent:atIndex:)
    func textView(_ textView: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        resetOffer.addItem(to: menu)
    }

    // MARK: Growing with its text

    /// Wraps its text and grows to fit it, from one line to `maximumLines` (then it scrolls).
    var growsWithContent = false {
        didSet {
            usesSingleLineMode = !growsWithContent
            cell?.wraps = growsWithContent
            cell?.isScrollable = !growsWithContent
            cell?.truncatesLastVisibleLine = growsWithContent
            lineBreakMode = growsWithContent ? .byWordWrapping : .byTruncatingTail
            invalidateIntrinsicContentSize()
        }
    }
    static let maximumLines = 10
    private var measuredWidth: CGFloat = 0

    override var intrinsicContentSize: NSSize {
        guard growsWithContent, let cell = cell?.copy() as? NSCell else {
            return super.intrinsicContentSize
        }
        cell.stringValue = "X"
        let huge = CGFloat.greatestFiniteMagnitude
        let oneLine = ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: huge, height: huge)).height)
        guard bounds.width > 0 else {
            return NSSize(width: NSView.noIntrinsicMetric, height: oneLine)
        }
        // Exactly that many lines as the field editor lays them out, which is a little shorter
        // than the cell does: measured from the cell, ten of the editor's lines left part of an
        // eleventh showing while editing.
        cell.stringValue = "X\nX"
        let cellLine = ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: huge, height: huge)).height) - oneLine
        let font = self.font ?? .systemFont(ofSize: NSFont.systemFontSize)
        let editorLine = (window?.fieldEditor(true, for: self) as? NSTextView)?.layoutManager?.defaultLineHeight(for: font)
            ?? cellLine
        let tallest = floor(oneLine - cellLine + editorLine * CGFloat(Self.maximumLines))
        // While editing, what's typed so far.
        cell.stringValue = currentEditor()?.string ?? stringValue
        let fits = ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: bounds.width, height: huge)).height)
        return NSSize(width: NSView.noIntrinsicMetric, height: min(tallest, max(oneLine, fits)))
    }

    override var stringValue: String {
        didSet {
            if growsWithContent {
                invalidateIntrinsicContentSize()
            }
        }
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        if growsWithContent {
            invalidateIntrinsicContentSize()
            // Once it has its new height, keep the insertion point in view (a paste of many lines
            // otherwise leaves it scrolled to the middle).
            DispatchQueue.main.async { [weak self] in
                guard let editor = self?.currentEditor() as? NSTextView else {
                    return
                }
                self?.superview?.layoutSubtreeIfNeeded()
                editor.scrollRangeToVisible(editor.selectedRange())
            }
        }
    }

    override func layout() {
        super.layout()
        // Wraps differently at another width.
        if growsWithContent, abs(bounds.width - measuredWidth) >= 0.5 {
            measuredWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }

    /// For a string: what it last showed as stored, and whether what's typed is being stored
    /// now (so a change to what's stored while it's edited can be told from its own).
    fileprivate var lastShownValue: String?
    fileprivate var isStoringTypedText = false

    /// Whether the user is editing it now.
    var isBeingEdited: Bool { currentEditor() != nil }
    /// Set while editing ends (when it still has an editor), so it shows its value as it is.
    private(set) var isEndingEditing = false

    func controlTextDidChange(_ obj: Notification) {
        onTextChange?()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        isEndingEditing = true
        defer {
            isEndingEditing = false
        }
        willEndEditing?()
        onEndEditing?()
    }
}

/// A small round ? button, like the classic window's help buttons.
final class SettingsFormHelpButton: NSButton {
    var onAction: (() -> Void)?

    init() {
        super.init(frame: .zero)
        bezelStyle = .helpButton
        title = ""
        controlSize = .small
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        target = self
        action = #selector(clicked(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    @objc private func clicked(_ sender: Any?) {
        onAction?()
    }
}

/// A combo box that calls a closure when its text changes, by typing or choosing a suggestion.
final class SettingsFormComboBox: NSComboBox, NSComboBoxDelegate {
    var onChange: (() -> Void)?
    let resetOffer = SettingsFormResetOffer()

    /// The field editor's context menu, with “Reset to …” first, as a text field's.
    @objc(textView:menu:forEvent:atIndex:)
    func textView(_ textView: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        resetOffer.addItem(to: menu)
    }
    /// Its width until it stretches to line up with the others in its group.
    fileprivate(set) var naturalWidth: NSLayoutConstraint?

    init() {
        super.init(frame: .zero)
        delegate = self
        // Sent when editing ends.
        target = self
        action = #selector(chose(_:))
    }

    /// A suggestion is stored when it's chosen (Return or a click), as the list closes, not as
    /// the list is browsed with the arrow keys. Escape chooses nothing.
    func comboBoxWillDismiss(_ notification: Notification) {
        let event = NSApp.currentEvent
        if event?.type == .keyDown, event?.keyCode == 53 {
            return
        }
        guard indexOfSelectedItem >= 0, let chosen = objectValueOfSelectedItem as? String else {
            return
        }
        stringValue = chosen
        onChange?()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func controlTextDidChange(_ obj: Notification) {
        onChange?()
    }

    @objc private func chose(_ sender: Any?) {
        onChange?()
    }
}

/// A color well (the classic window's, which can be bound to an expression) that calls a closure
/// when its color changes.
final class SettingsFormColorWell: SettingsColorWell {
    var onAction: (() -> Void)?

    override init(frame frameRect: NSRect, colorSpace: NSColorSpace) {
        super.init(frame: frameRect, colorSpace: colorSpace)
        target = self
        action = #selector(performOnAction(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Faded while disabled, as other disabled controls look (the well itself doesn't change).
    override var isEnabled: Bool {
        didSet {
            alphaValue = isEnabled ? 1 : 0.5
        }
    }

    @objc private func performOnAction(_ sender: Any?) {
        onAction?()
    }
}

final class SettingsFormSlider: NSSlider {
    var onAction: (() -> Void)?
    /// Its width until it stretches to line up with the others in its group.
    fileprivate(set) var naturalWidth: NSLayoutConstraint?

    init() {
        super.init(frame: .zero)
        target = self
        action = #selector(performOnAction(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    @objc private func performOnAction(_ sender: Any?) {
        onAction?()
    }
}

final class SettingsFormStepper: NSStepper {
    var onAction: (() -> Void)?

    init() {
        super.init(frame: .zero)
        target = self
        action = #selector(performOnAction(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    @objc private func performOnAction(_ sender: Any?) {
        onAction?()
    }
}

final class SettingsFormPopUpButton: NSPopUpButton {
    var onAction: (() -> Void)?
    private var rebuildObservers = [NSObjectProtocol]()

    init() {
        super.init(frame: .zero, pullsDown: false)
        target = self
        action = #selector(performOnAction(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    deinit {
        for observer in rebuildObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Replaces the menu's items.
    func setItems(_ items: [SettingsPopupItem]) {
        removeAllItems()
        for entry in items {
            switch entry.kind {
            case .value(let title, let value):
                // Not addItem(withTitle:), which removes an item with the same title first. Values
                // may share a title (as input sources often do).
                let menuItem = NSMenuItem(title: title.string, action: nil, keyEquivalent: "")
                menu?.addItem(menuItem)
                switch value {
                case .tag(let tag):
                    menuItem.tag = tag
                case .string(let string):
                    menuItem.representedObject = string
                }
            case .separator:
                let separator = NSMenuItem.separator()
                // Not tag 0, which may be a value's tag.
                separator.tag = Int.min
                menu?.addItem(separator)
            case .action:
                it_fatalError("Action items in popups aren't supported in the new Settings window yet")
            }
        }
    }

    /// Calls `rebuild` whenever one of `names` is posted.
    func rebuild(on names: [Notification.Name], _ rebuild: @escaping () -> Void) {
        for name in names {
            rebuildObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil,
                                                                           queue: .main) { _ in
                rebuild()
            })
        }
    }

    @objc private func performOnAction(_ sender: Any?) {
        onAction?()
    }
}

/// A token field that calls a closure as its tokens change, and offers completions.
final class SettingsFormTokenField: NSTokenField, NSTokenFieldDelegate {
    var onChange: (() -> Void)?
    /// Words to complete, filtered by what's been typed.
    var completions: (() -> [String])?
    fileprivate(set) var naturalWidth: NSLayoutConstraint?

    init() {
        super.init(frame: .zero)
        delegate = self
        isEditable = true
        isSelectable = true
        cell?.isScrollable = true
        // Stored when a token is finished or editing ends, not with each keystroke (a partly
        // typed tag isn't a tag).
        target = self
        action = #selector(tokensDidChange(_:))
    }

    @objc private func tokensDidChange(_ sender: Any?) {
        onChange?()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// The tokens, without surrounding spaces, leaving out empty ones.
    var tokens: [String] {
        ((objectValue as? [Any]) ?? []).compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onChange?()
    }

    func tokenField(_ tokenField: NSTokenField, completionsForSubstring substring: String,
                    indexOfToken tokenIndex: Int, indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?) -> [Any]? {
        (completions?() ?? []).filter { $0.hasPrefix(substring) }
    }

    func tokenField(_ tokenField: NSTokenField, shouldAdd tokens: [Any], at index: Int) -> [Any] {
        // A token was just finished: store it.
        DispatchQueue.main.async { [weak self] in
            self?.onChange?()
        }
        return tokens
    }

    func tokenField(_ tokenField: NSTokenField, representedObjectForEditing editingString: String) -> Any? {
        editingString.trimmingCharacters(in: .whitespaces)
    }
}

/// Radio buttons, one per choice, stacked; the row's title goes beside the first.
final class SettingsFormRadioGroup: NSStackView, SettingsFormCustomView, SettingsFormFirstLineView {
    var onChoice: ((Int) -> Void)?
    private let buttons: [NSButton]

    init(choices: [(title: String, tag: Int, toolTip: String?)]) {
        buttons = choices.map { choice in
            let button = NSButton(radioButtonWithTitle: choice.title, target: nil, action: nil)
            button.tag = choice.tag
            button.toolTip = choice.toolTip
            return button
        }
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        translatesAutoresizingMaskIntoConstraints = false
        // One radio group to VoiceOver, named by the row's title.
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        for button in buttons {
            button.target = self
            button.action = #selector(choose(_:))
            addArrangedSubview(button)
        }
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    var firstLineView: NSView { buttons.first ?? self }

    /// The radio buttons, for tests and accessibility.
    var radioButtons: [NSButton] { buttons }

    func select(tag: Int?) {
        for button in buttons {
            button.state = button.tag == tag ? .on : .off
        }
    }

    @objc private func choose(_ sender: NSButton) {
        select(tag: sender.tag)
        onChoice?(sender.tag)
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        for button in buttons {
            button.isEnabled = enabled
        }
    }
}

/// A segmented control that calls a closure when a segment is chosen.
final class SettingsFormSegmentedControl: NSSegmentedControl {
    var onAction: (() -> Void)?

    convenience init(labels: [String], trackingMode: NSSegmentedControl.SwitchTracking, target: Any?, action: Selector?) {
        self.init(frame: .zero)
        segmentCount = labels.count
        for (index, label) in labels.enumerated() {
            setLabel(label, forSegment: index)
        }
        self.trackingMode = trackingMode
        self.target = self
        self.action = #selector(performOnAction(_:))
    }

    @objc private func performOnAction(_ sender: Any?) {
        onAction?()
    }
}

/// A button that shows a form (part of the page's) in a popover, and hides it when clicked again.
final class SettingsFormPopoverButton: NSButton, NSPopoverDelegate {
    private let content: NSView
    private var popover: NSPopover?

    init(title: String, content: NSView) {
        self.content = content
        super.init(frame: .zero)
        content.widthAnchor.constraint(equalToConstant: 360).isActive = true
        self.title = title
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(toggle(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Called just before the popover shows, to bring its contents up to date.
    var willShow: (() -> Void)?

    /// Test hook: whether the popover is showing.
    var isShowingPopover: Bool { popover?.isShown ?? false }

    /// Test hook: the form in the popover.
    var popoverContent: NSView { content }

    @objc private func toggle(_ sender: Any?) {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        showPopover()
    }

    /// Shows the popover, if it isn't already, as for a search result in it.
    func showPopover() {
        if let popover, popover.isShown {
            return
        }
        willShow?()
        let container = NSView()
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
        ])
        let controller = NSViewController()
        controller.view = container
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.delegate = self
        self.popover = popover
        DLog("Show the popover of \(title)")
        popover.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
    }

    func popoverDidClose(_ notification: Notification) {
        // A popover closed earlier can finish closing after a new one is showing; leave the new
        // one and its content alone.
        guard let closed = notification.object as? NSPopover, closed === popover else {
            DLog("A replaced popover of \(title) closed")
            return
        }
        // The form's views stay with the page; only the popover goes.
        content.removeFromSuperview()
        popover = nil
    }

    /// Test hook: whether a popover is showing or still closing.
    var hasPopover: Bool { popover != nil }
}

final class SettingsFormButton: NSButton {
    var onAction: (() -> Void)?

    init(title: String) {
        super.init(frame: .zero)
        self.title = title
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(performOnAction(_:))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    @objc private func performOnAction(_ sender: Any?) {
        onAction?()
    }
}
