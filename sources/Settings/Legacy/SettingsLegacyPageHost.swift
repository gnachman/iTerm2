//
//  SettingsLegacyPageHost.swift
//  iTerm2
//
//  Runs a Settings page in the classic window (docs/settings-rewrite.md, “No duplication: one
//  define() drives both windows”). A classic pane view controller, still loaded from
//  PreferencePanel.xib, makes one of these per converted page. It finds the XIB control for each
//  node through the node's .xib() outlet name and binds it with defineControl:, so the page's
//  tree, not the view controller, says what each control edits, when it's enabled and what
//  happens when it changes.
//
//  Everything here goes away with the classic window. It supports only what converted pages use
//  so far and stops on anything else, so the next conversion knows what to add.
//

import AppKit

@objc(iTermSettingsLegacyPageHost)
final class SettingsLegacyPageHost: NSObject {
    private let page: SettingsPage
    private weak var container: iTermPreferencesBaseViewController?
    private var nodes = [SettingsNode]()
    private var stateObservations = [SettingsStateObservation]()

    /// The page's identifier must be in SettingsPageCatalog.
    @objc
    init(pageIdentifier: String, container: iTermPreferencesBaseViewController) {
        guard let type = SettingsPageCatalog.page(identifier: pageIdentifier) else {
            it_fatalError("No Settings page named \(pageIdentifier)")
        }
        it_assert(type.scope == .global || container is iTermProfilePreferencesBaseViewController,
                  "A page of profile settings needs a profile pane to run in")
        page = type.init()
        self.container = container
        super.init()
    }

    /// Binds every node to its XIB control. Call once, from awakeFromNib.
    @objc
    func bind() {
        it_assert(nodes.isEmpty, "bind() called twice")
        nodes = page.define()
        let problems = nodes.validate()
        it_assert(problems.isEmpty, "\(type(of: page).identifier): \(problems.joined(separator: "; "))")
        nodes.walk { visit in
            if visit.node.binding != nil {
                bind(visit)
            } else {
                checkSupported(visit.node)
            }
        }
    }

    /// Performs a button node's action, for a XIB button connected to an action on the
    /// container (buttons have no outlets to claim).
    @objc(performActionForNodeWithIdentifier:)
    func performAction(nodeIdentifier: String) {
        var found = false
        nodes.walk { visit in
            guard visit.node.identifier == nodeIdentifier, case .button(_, let action) = visit.node.kind else {
                return
            }
            found = true
            action(self)
        }
        it_assert(found, "No button node \(nodeIdentifier)")
    }

    /// Stops on anything the classic window can't do yet, rather than silently dropping it.
    /// Tooltips are fine: the XIB has its own (SettingsLegacyPageTests checks they match).
    private func checkSupported(_ node: SettingsNode) {
        let name = node.binding?.identifier ?? node.identifier ?? node.title?.string ?? "\(node.kind)"
        switch node.kind {
        case .section, .group, .row, .label, .button, .checkbox, .popup, .slider:
            break
        case .textField(_, .integer(_, unsigned: false), nil):
            if node.hasStepper, node.xibStepperOutlet == nil {
                it_fatalError("\(name): a stepper needs xib(stepper:) to run in the classic window")
            }
        case .popover, .sheet, .custom, .textField, .comboBox, .tokenField, .colorWell:
            it_fatalError("\(name): \(node.kind) isn't supported in the classic window yet")
        }
        var unsupported = [String]()
        if node.visibleCondition != nil { unsupported.append("visible(when:)") }
        if node.help != nil { unsupported.append("help") }
        if node.xibHelpButton != nil { unsupported.append("xib(helpButton:)") }
        if node.unsearchable { unsupported.append("unsearchable") }
        if node.hiddenFromActions { unsupported.append("hiddenFromActions") }
        if node.willChange != nil { unsupported.append("willChange") }
        if node.onBuild != nil { unsupported.append("onBuild") }
        if node.onClamp != nil { unsupported.append("onClamp") }
        if node.hasDefaultValue != nil { unsupported.append("hasDefaultValue") }
        if node.disabledValue != nil { unsupported.append("whenDisabled") }
        if node.appearanceVariants { unsupported.append("appearanceVariants") }
        if node.allowsUnlistedValue { unsupported.append("allowsUnlistedValue") }
        if node.updatesWhenEditingEnds { unsupported.append("updatesWhenEditingEnds") }
        if node.dynamicIntegerRange != nil { unsupported.append("range(_:dependsOn:)") }
        if node.controlRef != nil { unsupported.append("ref") }
        if !node.additionalEdits.isEmpty { unsupported.append("edits") }
        if node.binding == nil {
            // Only bound controls get enabled states and change handlers here.
            if !node.enabledConditions.isEmpty { unsupported.append("enabled(when:) on a node that edits nothing") }
            if node.onChange != nil { unsupported.append("onChange on a node that edits nothing") }
        }
        it_assert(unsupported.isEmpty,
                  "\(name): \(unsupported.joined(separator: ", ")) not supported in the classic window yet")
    }

    private func bind(_ visit: SettingsNodeVisit) {
        let node = visit.node
        let name = node.binding?.identifier ?? "?"
        checkSupported(node)
        guard let container else {
            return
        }
        guard case .setting(let setting)? = node.binding else {
            it_fatalError("\(name): synthetic bindings aren't supported in the classic window yet")
        }
        it_assert(setting.scope == type(of: page).scope, "\(name): a \(setting.scope) setting on a \(type(of: page).scope) page")
        it_assert(visit.visibleCondition == nil, "\(name): visible conditions aren't supported in the classic window yet")
        guard let outlet = node.xibOutlet else {
            it_fatalError("\(name): needs .xib(outlet) to run in the classic window")
        }
        let control = Self.outlet(named: outlet, of: container)
        let type = preferenceInfoType(node, control: control, name: name)
        // The label is dimmed with the control and highlighted by search.
        let label = node.xibLabelOutlet.map { Self.outlet(named: $0, of: container) }

        // A control with no label (a slider) is named for search by its display name.
        let info = container.defineControl(control,
                                           key: setting.name,
                                           relatedView: label,
                                           displayName: node.displayName?.string,
                                           type: type,
                                           settingChanged: nil,
                                           update: nil,
                                           searchable: true)
        if case .textField(_, .integer(let range, _), _) = node.kind {
            // The classic window reads digits only (no minus sign) into an int.
            it_assert(range.lowerBound >= 0 && range.upperBound < Int(Int32.max),
                      "\(name): the classic window supports ranges from 0 to \(Int32.max - 1)")
            info.range = NSRange(location: range.lowerBound, length: range.count)
            if let stepperOutlet = node.xibStepperOutlet {
                guard let stepper = Self.outlet(named: stepperOutlet, of: container) as? NSStepper else {
                    it_fatalError("\(name): the XIB's \(stepperOutlet) isn't a stepper")
                }
                // The page's range applies to the stepper too.
                stepper.minValue = Double(range.lowerBound)
                stepper.maxValue = Double(range.upperBound)
                container.associateStepper(stepper, withPreference: info)
            }
        }
        if let onChange = node.onChange {
            info.onChange = { [weak self] in
                guard let self else {
                    return
                }
                onChange(self)
            }
        }
        if let condition = visit.enabledCondition {
            bindEnabledState(condition, info: info, container: container)
        }
    }

    private func preferenceInfoType(_ node: SettingsNode, control: NSView, name: String) -> PreferenceInfoType {
        switch node.kind {
        case .checkbox(_, _, let inverted):
            it_assert(control is NSButton, "\(name): the XIB control isn't a button")
            return inverted ? .invertedCheckbox : .checkbox
        case .popup(_, .fixed(let items), true, .menu):
            guard let popup = control as? NSPopUpButton else {
                it_fatalError("\(name): the XIB control isn't a popup button")
            }
            let declared = items.map { item -> Int in
                guard case .value(_, .tag(let tag)) = item.kind else {
                    it_fatalError("\(name): only tag items are supported in the classic window yet")
                }
                return tag
            }
            it_assert(declared == popup.itemArray.map(\.tag),
                      "\(name): the page's items have tags \(declared), but the XIB's are \(popup.itemArray.map(\.tag))")
            return .popup
        case .slider(_, let range):
            guard let slider = control as? NSSlider else {
                it_fatalError("\(name): the XIB control isn't a slider")
            }
            it_assert(slider.minValue == range.lowerBound && slider.maxValue == range.upperBound,
                      "\(name): the page's range is \(range), but the XIB's is \(slider.minValue)...\(slider.maxValue)")
            return .slider
        case .textField(_, .integer, _):
            it_assert(control is NSTextField, "\(name): the XIB control isn't a text field")
            it_assert(node.hasStepper == (node.xibStepperOutlet != nil),
                      "\(name): a stepper needs xib(stepper:), and xib(stepper:) needs .stepper()")
            return .integerTextField
        default:
            it_fatalError("\(name): \(node.kind) isn't supported in the classic window yet")
        }
    }

    /// Enables the control when `condition` holds, and checks again when anything it depends on
    /// changes.
    private func bindEnabledState(_ condition: SettingsCondition,
                                  info: PreferenceInfo,
                                  container: iTermPreferencesBaseViewController) {
        info.shouldBeEnabled = { [weak self] in
            guard let self else {
                return true
            }
            return condition.evaluate(in: self)
        }
        let dependencies = condition.dependencies
        it_assert(!dependencies.profileType, "Profile type conditions need a profile page")
        for setting in dependencies.settings.sorted(by: { $0.name < $1.name }) {
            it_assert(setting.scope == .global, "\(setting): profile settings aren't supported in the classic window yet")
            info.addShouldBeEnabledDependency(onSetting: setting.name, controller: container)
        }
        if !dependencies.states.isEmpty || !dependencies.notifications.isEmpty {
            let states = SettingsStateRegistry.shared.observe(dependencies.states) { [weak container, weak info] in
                if let container, let info {
                    container.updateEnabledState(for: info)
                }
            }
            let notifications = SettingsStateObservation(notifications: dependencies.notifications) {
                [weak container, weak info] in
                if let container, let info {
                    container.updateEnabledState(for: info)
                }
            }
            stateObservations += [states, notifications]
        }
        // defineControl: set the enabled state before shouldBeEnabled existed.
        container.updateEnabledState(for: info)
    }

    /// The container's outlet: the Objective-C instance variable named with a leading underscore
    /// (cmdSelection is _cmdSelection), or a Swift container's @IBOutlet property's, which has
    /// the property's name. The ivar is read directly, not by KVC, which would call a method of
    /// the same name if there were one. A Swift outlet must be strong (a weak one's storage
    /// can't be read this way).
    private static func outlet(named name: String, of container: NSObject) -> NSView {
        var cls: AnyClass? = type(of: container)
        while let current = cls {
            if let ivar = class_getInstanceVariable(current, "_" + name) ?? class_getInstanceVariable(current, name) {
                guard let view = object_getIvar(container, ivar) as? NSView else {
                    it_fatalError("Outlet \(name) isn't connected to a view")
                }
                return view
            }
            cls = class_getSuperclass(current)
        }
        it_fatalError("\(type(of: container)) has no outlet \(name)")
    }
}

extension SettingsLegacyPageHost: PageContext {
    var window: NSWindow? { container?.view.window }

    /// The profile pane hosting a page of profile settings.
    private var profilePane: iTermProfilePreferencesBaseViewController? {
        container as? iTermProfilePreferencesBaseViewController
    }

    var profileIdentifier: String? { profilePane?.delegate?.profilePreferencesCurrentProfileGuid() }
    var profileType: ProfileType? { profilePane?.profileType }
    var isEditingCurrentSession: Bool { false }
    var isEditingTmuxSession: Bool { false }
    var editedSession: SettingsEditedSession? { nil }
    var profileModel: ProfileModel { profilePane?.profileModel() ?? ProfileModel.sharedInstance() }
    // Light and dark variants aren't supported here (see checkSupported).
    var editedAppearance: SettingsAppearanceVariant {
        get { .current }
        set { DLog("Light and dark variants aren't supported in the classic window") }
    }

    func value(of setting: SettingReference) -> Any? {
        switch setting.scope {
        case .global:
            return iTermPreferences.object(forKey: setting.name)
        case .profile:
            guard let pane = profilePane else {
                it_fatalError("\(setting): a profile setting outside a profile pane")
            }
            return iTermProfilePreferences.object(forKey: setting.name,
                                                  inProfile: pane.delegate?.profilePreferencesCurrentProfile())
        }
    }

    func storedValue(of setting: SettingReference) -> Any? {
        switch setting.scope {
        case .global:
            return iTermUserDefaults.userDefaults().object(forKey: setting.name)
        case .profile:
            return profilePane?.delegate?.profilePreferencesCurrentProfile()?[setting.name]
        }
    }

    func set(_ value: Any?, for setting: SettingReference) {
        switch setting.scope {
        case .global:
            iTermPreferences.setObject(value, forKey: setting.name)
        case .profile:
            guard let pane = profilePane else {
                it_fatalError("\(setting): a profile setting outside a profile pane")
            }
            if let value = value as? NSObject {
                pane.setObject(value, forKey: setting.name)
            } else {
                pane.setObjectsFrom([:], removingKeys: [setting.name])
            }
        }
    }

    func isTrue(_ state: SettingsStateID) -> Bool {
        SettingsStateRegistry.shared.isTrue(state)
    }

    func reveal(_ setting: SettingReference) {
        it_assert(setting.scope == .global, "\(setting): revealing profile settings isn't supported here yet")
        // In the classic window, which this page is in.
        SettingsRouter.revealSettingInClassicWindow(key: setting.name)
    }

    func reveal(nodeIdentifier: String) {
        DLog("Revealing node \(nodeIdentifier) isn't supported in the classic window")
    }

    func showHelp(_ help: SettingsHelp, from view: NSView) {
        it_fatalError("Help isn't supported in the classic window yet")
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}
