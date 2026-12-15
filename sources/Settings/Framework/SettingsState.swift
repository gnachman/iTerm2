//
//  SettingsState.swift
//  iTerm2
//
//  Named things other than settings that decide whether a control is enabled or visible, such as
//  whether the app is in the Dock or whether accessibility access is granted
//  (docs/settings-rewrite.md, “Conditions”). Each is defined once, with how to read it and how to
//  learn that it changed, and any page can use it in a condition.
//

import Foundation

/// The name of a state that conditions can test.
struct SettingsStateID: Hashable, CustomStringConvertible {
    let name: String

    init(_ name: String) {
        self.name = name
    }

    var description: String { name }
}

/// How to read a state and how to learn that it changed.
struct SettingsStateSource {
    let id: SettingsStateID
    let read: () -> Bool
    /// Posted (on the default notification center) when the state may have changed.
    let changes: [Notification.Name]
}

/// The states conditions can test. Use it on the main thread. Register a state before anything
/// observes it: an observation looks up its states' notifications when it's made.
final class SettingsStateRegistry {
    static let shared = SettingsStateRegistry()

    private var sources = [SettingsStateID: SettingsStateSource]()

    /// Adds or replaces a state.
    func register(_ source: SettingsStateSource) {
        sources[source.id] = source
    }

    func source(for id: SettingsStateID) -> SettingsStateSource? {
        sources[id]
    }

    /// The state's current value. A state that isn't registered is false.
    func isTrue(_ id: SettingsStateID) -> Bool {
        guard let source = sources[id] else {
            DLog("Unregistered settings state \(id) is false")
            return false
        }
        return source.read()
    }

    /// Calls `handler` on the main queue when any of `states` may have changed, until the returned
    /// observation is released or invalidated.
    func observe(_ states: Set<SettingsStateID>, handler: @escaping () -> Void) -> SettingsStateObservation {
        for id in states where sources[id] == nil {
            DLog("Observing unregistered settings state \(id); it will never change")
        }
        let names = Set(states.compactMap { sources[$0] }.flatMap(\.changes))
        return SettingsStateObservation(notifications: names, handler: handler)
    }
}

/// Observes notifications until released or invalidated.
final class SettingsStateObservation {
    private var tokens: [NSObjectProtocol]

    init(notifications: Set<Notification.Name>, handler: @escaping () -> Void) {
        tokens = notifications.sorted { $0.rawValue < $1.rawValue }.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                handler()
            }
        }
    }

    func invalidate() {
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
        }
        tokens = []
    }

    deinit {
        invalidate()
    }
}
