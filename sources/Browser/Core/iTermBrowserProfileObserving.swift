//
//  iTermBrowserProfileObserving.swift
//  iTerm2
//
//  How a browser session reads the profile settings that belong to it alone
//  (zoom, triggers, Instant Replay) and hears when they change.
//

import Foundation

// What the browser classes need from the object that tells them about their
// session's profile: the current value of a key, and a callback for each
// observed key that is called with the old and new values when the value
// changes. Callbacks are delivered on the main actor.
@MainActor
protocol iTermBrowserProfileObserving: AnyObject {
    func value(_ key: String) -> [[AnyHashable: Any]]?
    func value(_ key: String) -> [String]?
    func value(_ key: String) -> String?
    func value(_ key: String) -> Double
    func value(_ key: String) -> Bool

    func observeDouble(key: String, closure: @MainActor @escaping (Double, Double) -> ())
    func observeBool(key: String, closure: @MainActor @escaping (Bool, Bool) -> ())
    func observeString(key: String, closure: @MainActor @escaping (String?, String?) -> ())
    func observeStringArray(key: String, closure: @MainActor @escaping ([String]?, [String]?) -> ())
    func observeDictionary(key: String,
                           closure: @MainActor @escaping ([AnyHashable: Any]?, [AnyHashable: Any]?) -> ())
}

// iTermProfilePreferenceObserver, which observes the profile with a given GUID in a given
// model, has the same methods. Tests give one to browser classes.
extension iTermProfilePreferenceObserver: iTermBrowserProfileObserving {}

// Observes the profile of one session, whichever profile that is. A session's
// profile can be replaced by an edit for that session alone, an edit to the
// shared profile it follows, or a switch to a different profile, and the
// replacement can have a different GUID and live in a different model. This
// observer therefore reads the session's own copy of its profile instead of
// looking a profile up by GUID, and the session tells it when that copy may
// have been replaced, by calling profileMayHaveChanged(for:).
@MainActor
final class iTermSessionProfileObserver: NSObject, iTermBrowserProfileObserving {
    nonisolated private static let profileMayHaveChangedNotification =
        Notification.Name("iTermSessionProfileObserverProfileMayHaveChanged")

    // Returns the session's current profile, or nil once the session is gone.
    private let currentProfile: () -> [AnyHashable: Any]?
    // The last profile currentProfile returned. It is read after the session
    // is gone, so that an object that outlives the session keeps the settings
    // the session last had instead of falling back to every key's default.
    private var lastKnownProfile: [AnyHashable: Any]?
    private var closures = [String: (NSObject?, NSObject?) -> ()]()
    private var lastValue = [String: NSObject]()

    // `sender` is the object whose profileMayHaveChanged(for:) calls this
    // observer hears, normally the session. It is not retained.
    init(changesFrom sender: AnyObject, currentProfile: @escaping () -> [AnyHashable: Any]?) {
        self.currentProfile = currentProfile
        super.init()
        lastKnownProfile = currentProfile()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(senderProfileMayHaveChanged(_:)),
                                               name: Self.profileMayHaveChangedNotification,
                                               object: sender)
    }

    // Tells every observer created with `sender` that the profile it reads
    // may have been replaced. Each observer compares the value of every
    // observed key with the value it last reported and calls the key's
    // callback for each one that differs. Calling this when nothing changed
    // is harmless.
    nonisolated static func profileMayHaveChanged(for sender: AnyObject) {
        NotificationCenter.default.post(name: profileMayHaveChangedNotification, object: sender)
    }

    func observeDouble(key: String, closure: @MainActor @escaping (Double, Double) -> ()) {
        observe(key: key) { (old: Double?, new: Double?) in
            closure(old ?? 0.0, new ?? 0.0)
        }
    }

    func observeBool(key: String, closure: @MainActor @escaping (Bool, Bool) -> ()) {
        observe(key: key) { (old: Bool?, new: Bool?) in
            closure(old ?? false, new ?? false)
        }
    }

    func observeString(key: String, closure: @MainActor @escaping (String?, String?) -> ()) {
        observe(key: key, closure: closure)
    }

    func observeStringArray(key: String, closure: @MainActor @escaping ([String]?, [String]?) -> ()) {
        observe(key: key, closure: closure)
    }

    func observeDictionary(key: String,
                           closure: @MainActor @escaping ([AnyHashable: Any]?, [AnyHashable: Any]?) -> ()) {
        observe(key: key, closure: closure)
    }

    func value(_ key: String) -> [[AnyHashable: Any]]? {
        return iTermProfilePreferences.object(forKey: key, inProfile: observedProfile) as? [[AnyHashable: Any]]
    }

    func value(_ key: String) -> [String]? {
        return iTermProfilePreferences.object(forKey: key, inProfile: observedProfile) as? [String]
    }

    func value(_ key: String) -> String? {
        return iTermProfilePreferences.string(forKey: key, inProfile: observedProfile)
    }

    func value(_ key: String) -> Double {
        return iTermProfilePreferences.double(forKey: key, inProfile: observedProfile)
    }

    func value(_ key: String) -> Bool {
        return iTermProfilePreferences.bool(forKey: key, inProfile: observedProfile)
    }
}

private extension iTermSessionProfileObserver {
    // The profile the accessors read: the session's current profile, or the
    // last one it had if the session is gone. It is nil only if the session
    // never had a profile, and iTermProfilePreferences then gives each key's
    // default.
    var observedProfile: [AnyHashable: Any]? {
        if let profile = currentProfile() {
            lastKnownProfile = profile
            return profile
        }
        return lastKnownProfile
    }

    func value(for key: String) -> NSObject? {
        return iTermProfilePreferences.object(forKey: key, inProfile: observedProfile) as? NSObject
    }

    // Registers a callback for `key`, replacing any earlier one, and records
    // the key's current value as the last one reported. The callback gets
    // values of the wrong type as nil and runs in a new task on the main actor.
    func observe<T>(key: String, closure: @MainActor @escaping (T?, T?) -> ()) {
        lastValue[key] = value(for: key)
        closures[key] = { oldValue, newValue in
            let oldTyped = oldValue as? T
            let newTyped = newValue as? T
            Task { @MainActor in
                closure(oldTyped, newTyped)
            }
        }
    }

    @objc
    func senderProfileMayHaveChanged(_ notification: Notification) {
        for (key, closure) in closures {
            let newValue = value(for: key)
            let oldValue = lastValue[key]
            if !NSObject.object(oldValue, isEqualTo: newValue) {
                closure(oldValue, newValue)
                lastValue[key] = newValue
            }
        }
    }
}
