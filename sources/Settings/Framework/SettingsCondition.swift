//
//  SettingsCondition.swift
//  iTerm2
//
//  When a control is enabled or visible, as data (docs/settings-rewrite.md, “Conditions”). A
//  condition can be evaluated and can say exactly what it depends on, so whoever shows the
//  control can watch those things instead of relying on a hand-written list of dependencies.
//

import Foundation

/// A setting named without its value type, for dependencies and evaluation.
struct SettingReference: Hashable, CustomStringConvertible {
    enum Scope: Hashable {
        case global
        case profile
    }

    let scope: Scope
    let name: String

    init<Value>(_ key: GlobalKey<Value>) {
        scope = .global
        name = key.name
    }

    init<Value>(_ key: ProfileKey<Value>) {
        scope = .profile
        name = key.name
    }

    init(scope: Scope, name: String) {
        self.scope = scope
        self.name = name
    }

    var description: String {
        switch scope {
        case .global:
            return name
        case .profile:
            return "profile:\(name)"
        }
    }
}

/// A test on a setting's value, typed by the setting's value type.
struct SettingPredicate<Value> {
    /// For descriptions, such as “is on” or “= 2”.
    let description: String
    let test: (Value?) -> Bool
}

extension SettingPredicate where Value == Bool {
    static var isOn: Self { Self(description: "is on") { $0 == true } }
    static var isOff: Self { Self(description: "is off") { $0 != true } }
}

extension SettingPredicate where Value == Int {
    static func equals(_ value: Int) -> Self {
        Self(description: "= \(value)") { $0 == value }
    }

    static func oneOf(_ values: [Int]) -> Self {
        Self(description: "in \(values)") { $0.map(values.contains) ?? false }
    }

    static func greaterThan(_ value: Int) -> Self {
        Self(description: "> \(value)") { $0.map { $0 > value } ?? false }
    }
}

extension SettingPredicate where Value == Double {
    static func greaterThan(_ value: Double) -> Self {
        Self(description: "> \(value)") { $0.map { $0 > value } ?? false }
    }

    static func lessThan(_ value: Double) -> Self {
        Self(description: "< \(value)") { $0.map { $0 < value } ?? false }
    }
}

extension SettingPredicate where Value == String {
    static var isEmpty: Self { Self(description: "is empty") { ($0 ?? "").isEmpty } }
    static var isNotEmpty: Self { Self(description: "is not empty") { !($0 ?? "").isEmpty } }

    static func equals(_ value: String) -> Self {
        Self(description: "= “\(value)”") { $0 == value }
    }
}

/// Where a condition gets the values it tests.
protocol SettingsConditionContext {
    /// The setting's effective value: its stored value, or its default. For a profile setting,
    /// the value in the profile being shown.
    func value(of setting: SettingReference) -> Any?

    /// The value stored for the setting, or nil when its default applies (for settings whose
    /// meaning depends on whether they were ever set, such as a window's size as a percentage).
    func storedValue(of setting: SettingReference) -> Any?

    /// Whether a named state is true now.
    func isTrue(_ state: SettingsStateID) -> Bool

    /// The type of the profile being shown, if any.
    var profileType: ProfileType? { get }

    /// Whether this is the Edit Session panel, editing one session's own profile.
    var isEditingCurrentSession: Bool { get }

    /// Whether the session being edited is a tmux session.
    var isEditingTmuxSession: Bool { get }
}

/// What a condition depends on, so it can be re-evaluated when any of them changes.
struct SettingsConditionDependencies: Equatable {
    var settings = Set<SettingReference>()
    var states = Set<SettingsStateID>()
    var profileType = false
    /// Notifications that custom conditions say mean they may have changed.
    var notifications = Set<Notification.Name>()

    mutating func formUnion(_ other: SettingsConditionDependencies) {
        settings.formUnion(other.settings)
        states.formUnion(other.states)
        profileType = profileType || other.profileType
        notifications.formUnion(other.notifications)
    }
}

/// When a control is enabled or visible. A missing value (which a context shouldn't normally
/// return, since it applies defaults) counts as off or empty, and fails numeric and equality
/// tests.
indirect enum SettingsCondition {
    /// A test on a setting's value. Make one with `setting(_:_:)`, not directly.
    case setting(SettingReference, description: String, test: (Any?) -> Bool)
    /// A named state (see SettingsStateRegistry).
    case state(SettingsStateID)
    /// The profile being shown is of one of these types. When no profile is shown, this and its
    /// direct negation are both true, so neither hides anything. That holds only for those two
    /// forms, so keep a profile-type test at the top level of a condition, not inside a negated
    /// group.
    case profileType(ProfileType)
    /// The Edit Session panel is showing the page. This and editingTmuxSession are fixed for a
    /// host and a profile, so they have no dependencies: hosts evaluate them again when the page
    /// is shown and when the profile changes.
    case editingCurrentSession
    /// The session being edited is a tmux session.
    case editingTmuxSession
    /// Anything else. It must be re-evaluated after any of the `changes` notifications or a change
    /// to any setting in `reads` (list every setting `evaluate` reads through the context).
    case custom(name: String, changes: [Notification.Name] = [], reads: Set<SettingReference> = [],
                evaluate: (SettingsConditionContext) -> Bool)
    case all([SettingsCondition])
    case any([SettingsCondition])
    case not(SettingsCondition)
    case always

    static func setting<Value>(_ key: GlobalKey<Value>, _ predicate: SettingPredicate<Value>) -> Self {
        .setting(SettingReference(key), description: predicate.description) {
            predicate.test(SettingsValueConversion.convert($0, to: Value.self))
        }
    }

    static func setting<Value>(_ key: ProfileKey<Value>, _ predicate: SettingPredicate<Value>) -> Self {
        .setting(SettingReference(key), description: predicate.description) {
            predicate.test(SettingsValueConversion.convert($0, to: Value.self))
        }
    }

    func evaluate(in context: SettingsConditionContext) -> Bool {
        switch self {
        case .setting(let reference, _, let test):
            return test(context.value(of: reference))
        case .state(let id):
            return context.isTrue(id)
        case .profileType(let types):
            guard let profileType = context.profileType else {
                return true
            }
            return !types.intersection(profileType).isEmpty
        case .editingCurrentSession:
            return context.isEditingCurrentSession
        case .editingTmuxSession:
            return context.isEditingTmuxSession
        case .custom(_, _, _, let evaluate):
            return evaluate(context)
        case .all(let conditions):
            return conditions.allSatisfy { $0.evaluate(in: context) }
        case .any(let conditions):
            return conditions.contains { $0.evaluate(in: context) }
        case .not(let condition):
            if case .profileType = condition, context.profileType == nil {
                return true
            }
            return !condition.evaluate(in: context)
        case .always:
            return true
        }
    }

    var dependencies: SettingsConditionDependencies {
        var result = SettingsConditionDependencies()
        switch self {
        case .setting(let reference, _, _):
            result.settings.insert(reference)
        case .state(let id):
            result.states.insert(id)
        case .profileType:
            result.profileType = true
        case .custom(_, let changes, let reads, _):
            result.notifications.formUnion(changes)
            result.settings.formUnion(reads)
        case .editingCurrentSession, .editingTmuxSession:
            break
        case .all(let conditions), .any(let conditions):
            for condition in conditions {
                result.formUnion(condition.dependencies)
            }
        case .not(let condition):
            result = condition.dependencies
        case .always:
            break
        }
        return result
    }

    /// `a && b && c` makes one .all of three conditions rather than nesting.
    static func && (lhs: Self, rhs: Self) -> Self { .all(lhs.allTerms + rhs.allTerms) }
    /// `a || b || c` makes one .any of three conditions rather than nesting.
    static func || (lhs: Self, rhs: Self) -> Self { .any(lhs.anyTerms + rhs.anyTerms) }
    static prefix func ! (condition: Self) -> Self { .not(condition) }

    private var allTerms: [Self] {
        if case .all(let terms) = self {
            return terms
        }
        return [self]
    }

    private var anyTerms: [Self] {
        if case .any(let terms) = self {
            return terms
        }
        return [self]
    }
}

extension SettingsCondition: CustomStringConvertible {
    var description: String {
        switch self {
        case .setting(let reference, let description, _):
            return "\(reference) \(description)"
        case .state(let id):
            return id.name
        case .profileType(let types):
            var names = [String]()
            if types.contains(.terminal) {
                names.append("terminal")
            }
            if types.contains(.browser) {
                names.append("browser")
            }
            return "profile type " + names.joined(separator: " or ")
        case .editingCurrentSession:
            return "editing current session"
        case .editingTmuxSession:
            return "editing tmux session"
        case .custom(let name, _, _, _):
            return name
        case .all(let conditions):
            return "(" + conditions.map(\.description).joined(separator: " and ") + ")"
        case .any(let conditions):
            return "(" + conditions.map(\.description).joined(separator: " or ") + ")"
        case .not(let condition):
            return "not \(condition)"
        case .always:
            return "always"
        }
    }
}

extension SettingsCondition {
    /// Whether this can hold only while editing a session (Edit Session): it requires
    /// .editingCurrentSession.
    var requiresEditingCurrentSession: Bool {
        switch self {
        case .editingCurrentSession:
            return true
        case .all(let conditions):
            return conditions.contains { $0.requiresEditingCurrentSession }
        case .any(let conditions):
            return !conditions.isEmpty && conditions.allSatisfy { $0.requiresEditingCurrentSession }
        default:
            return false
        }
    }

    /// Whether this can't hold while editing a session (Edit Session), whatever the settings
    /// are: it requires not editing one.
    var excludesEditingCurrentSession: Bool {
        switch self {
        case .not(.editingCurrentSession):
            return true
        case .all(let conditions):
            return conditions.contains { $0.excludesEditingCurrentSession }
        case .any(let conditions):
            return !conditions.isEmpty && conditions.allSatisfy { $0.excludesEditingCurrentSession }
        default:
            return false
        }
    }
}

/// Converts a stored setting value (an NSNumber, NSString, ...) to a key's value type. A number
/// stored for an Int key is truncated. A string stored for a Bool, Int or Double key (as a dynamic
/// profile's JSON can have) is read as the classic window and the terminal read it, with
/// boolValue, integerValue or doubleValue.
enum SettingsValueConversion {
    static func convert<Value>(_ value: Any?, to type: Value.Type) -> Value? {
        guard let value else {
            return nil
        }
        if Value.self == Bool.self {
            return ((value as? NSNumber)?.boolValue ?? (value as? NSString)?.boolValue) as? Value
        }
        if Value.self == Int.self {
            return ((value as? NSNumber)?.intValue ?? (value as? NSString)?.integerValue) as? Value
        }
        if Value.self == Double.self {
            return ((value as? NSNumber)?.doubleValue ?? (value as? NSString)?.doubleValue) as? Value
        }
        return value as? Value
    }
}
