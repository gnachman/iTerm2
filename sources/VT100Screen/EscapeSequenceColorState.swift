//
//  EscapeSequenceColorState.swift
//  iTerm2SharedARC
//
//  Lets the mutation thread handle the common color escape sequences (OSC 4 for the 16 ANSI
//  colors, OSC 10, 11, 12, 17 and 19, the matching resets, and OSC 1337;SetColors with a concrete
//  color) without pausing token execution. Pausing for every one made programs that change colors
//  often, such as tmux switching cursor colors between panes, very slow. Issue 13305.
//
//  The main thread owns the session's profile and the colors remembered for resets
//  (-[PTYSession screenSetColor:profileKey:] and friends). It gives the mutation thread a snapshot
//  of what those escape sequences need. The mutation thread then changes the snapshot and its
//  color map itself, and sends the main thread an operation that makes the same change to the
//  profile and the remembered colors. Operations run in order with other side effects, so the main
//  thread's state catches up before anything reads it.
//
//  Whenever the main thread changes the profile or the remembered colors on its own (Edit
//  Session, a profile switch, a palette binding, a color preset), it calls -invalidate. Until the
//  main thread installs a new snapshot, escape sequences take the old paused path, which installs
//  one when it finishes. Anything this file doesn't handle the way the main thread would (palette
//  bound colors, the tab and underline colors, a reset while a preset has changed the separate
//  light and dark colors setting) takes the paused path too.
//

import AppKit

private let separateColorsKey = KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE

// The colors this file handles, by base profile key. Escape sequences that change other colors
// take the paused path.
private let ansiBaseKeys: [String] = (0..<16).map { String(format: KEYTEMPLATE_ANSI_X_COLOR, $0) }
private let handledBaseKeys: Set<String> = Set([
    KEY_FOREGROUND_COLOR,
    KEY_BACKGROUND_COLOR,
    KEY_BOLD_COLOR,
    KEY_SELECTION_COLOR,
    KEY_SELECTED_TEXT_COLOR,
    KEY_CURSOR_COLOR,
    KEY_CURSOR_TEXT_COLOR,
] + ansiBaseKeys)

private func variantKeys(forBaseKey baseKey: String) -> [String] {
    return iTermProfilePreferences.colorVariantKeys(forBaseKey: baseKey)
}

// The keys COLORFGBG is computed from, other than the separate light and dark colors setting that
// picks their variants. An operation doesn't change that setting as this class sees it: a reset
// restores it only when it equals this class's value (see -operationResetting(baseKey:profileKey:
// dark:)), and a set doesn't write it. The main thread's value can differ, so
// -[PTYSession screenApplyEscapeSequenceColorOperation:] compares it before and after itself.
private let colorFgBgKeys: Set<String> = Set(([KEY_FOREGROUND_COLOR, KEY_BACKGROUND_COLOR] + ansiBaseKeys)
    .flatMap { variantKeys(forBaseKey: $0) })

// Every variant key of every handled color.
private let handledVariantKeys: [String] = handledBaseKeys.flatMap { variantKeys(forBaseKey: $0) }

// The default value for each variant key of a handled color. Defaults don't change, so these are
// looked up once.
private let handledDefaultValues: [String: Any] = {
    var result = [String: Any]()
    for key in handledVariantKeys {
        result[key] = iTermProfilePreferences.defaultObject(forKey: key)
    }
    return result
}()

// The separate light and dark colors setting when a profile lacks it.
private let separateColorsDefault: Bool =
    (iTermProfilePreferences.defaultObject(forKey: separateColorsKey) as? NSNumber)?.boolValue ?? false

// The keys a snapshot copies from the session profile.
private let snapshotProfileKeys: [String] = handledVariantKeys + [separateColorsKey]

// The paused path makes a snapshot for every escape sequence it handles, so this keeps the
// fallback colors of each original profile rather than decoding them every time. A session's
// original profile is an immutable copy that is replaced, not changed, so the same object always
// has the same colors. Profiles are compared by identity and held weakly, so a freed profile's
// entry can never match a new one. NSMapTable frees the colors of a freed profile when it next
// grows, not at once.
private final class FallbackColorCache {
    static let instance = FallbackColorCache()

    private final class Colors {
        let colors: [String: NSColor]
        init(_ colors: [String: NSColor]) {
            self.colors = colors
        }
    }

    private let lock = NSLock()
    private let table = NSMapTable<NSDictionary, Colors>(keyOptions: [.weakMemory, .objectPointerPersonality],
                                                         valueOptions: .strongMemory)

    func colors(for originalProfile: NSDictionary) -> [String: NSColor] {
        lock.lock()
        defer { lock.unlock() }
        if let cached = table.object(forKey: originalProfile) {
            return cached.colors
        }
        var colors = [String: NSColor]()
        let profile = originalProfile as? [String: Any] ?? [:]
        for key in handledVariantKeys {
            for dark in [false, true] {
                colors[EscapeSequenceColorSnapshot.fallbackKey(key, dark: dark)] =
                    iTermProfilePreferences.color(forKey: key, dark: dark, profile: profile)
            }
        }
        table.setObject(Colors(colors), forKey: originalProfile)
        return colors
    }
}

// What the mutation thread needs from the main thread's profile and remembered colors. Made on the
// main thread and not changed after.
@objc(iTermEscapeSequenceColorSnapshot)
final class EscapeSequenceColorSnapshot: NSObject {
    // The value of -[EscapeSequenceColorState generation] when this was made.
    fileprivate let generation: Int
    // The main thread only writes the profile from a side effect for a divorced session. The
    // first write divorces it, which reloads the whole profile.
    fileprivate let divorced: Bool
    // The session profile's values for every variant of every handled color, and its separate
    // light and dark colors setting. A key the profile lacks is absent.
    fileprivate let profileValues: [String: Any]
    // The color for each ANSI color's base key when the profile's value can't be decoded.
    fileprivate let ansiDefaultColors: [String: NSColor]
    // The color a reset uses when no color is remembered, by variant key and appearance: what
    // -[PTYSession resetColorWithProfileKey:fromProfile:dark:] gets from the original profile.
    // Empty when the session has no original profile.
    fileprivate let fallbackColors: [String: NSColor]
    // Handled colors with a binding on any variant. A binding writes the color itself, so these
    // take the paused path.
    fileprivate let boundBaseKeys: Set<String>
    // A copy of -[PTYSession preEscapeSequenceColors]: every remembered color, not only the
    // handled ones, because a reset restores the separate colors setting only once no color
    // remains to be reset.
    fileprivate let baselines: [String: Any]

    // The profiles are taken as NSDictionary so only the keys used here are bridged. Bridging a
    // whole profile to a Swift dictionary made the paused path several times slower.
    @objc
    init(generation: Int,
         divorced: Bool,
         profile: NSDictionary,
         originalProfile: NSDictionary?,
         baselines: [String: Any],
         ansiDefaultColor: (Int) -> NSColor) {
        self.generation = generation
        self.divorced = divorced
        var profileValues = [String: Any]()
        for key in snapshotProfileKeys {
            profileValues[key] = profile[key]
        }
        var ansiDefaultColors = [String: NSColor]()
        for (i, baseKey) in ansiBaseKeys.enumerated() {
            ansiDefaultColors[baseKey] = ansiDefaultColor(i)
        }
        self.profileValues = profileValues
        fallbackColors = originalProfile.map { FallbackColorCache.instance.colors(for: $0) } ?? [:]
        self.ansiDefaultColors = ansiDefaultColors
        let bindings = profile[KEY_BINDINGS] as? NSDictionary
        boundBaseKeys = bindings.map { bindings in
            handledBaseKeys.filter { baseKey in
                variantKeys(forBaseKey: baseKey).contains { bindings[$0] != nil }
            }
        } ?? []
        self.baselines = baselines
        super.init()
    }

    fileprivate static func fallbackKey(_ key: String, dark: Bool) -> String {
        return key + (dark ? "\tdark" : "\tlight")
    }
}

// A change the mutation thread made, for the main thread to make to the session's profile and
// remembered colors. See -[PTYSession screenApplyEscapeSequenceColorOperation:].
@objc(iTermEscapeSequenceColorOperation)
final class EscapeSequenceColorOperation: NSObject {
    // Profile values to write. NSNull removes the key.
    @objc let profileValues: [String: Any]
    // Keys whose current values to remember for a later reset, each only if none is remembered
    // for it yet. The main thread takes the values from its own profile, which matters when it
    // changed the profile after the mutation thread's snapshot was made.
    @objc let baselineKeysToAdd: [String]
    // Remembered colors that a reset used up.
    @objc let baselineKeysToRemove: [String]

    init(profileValues: [String: Any], baselineKeysToAdd: [String] = [], baselineKeysToRemove: [String] = []) {
        self.profileValues = profileValues
        self.baselineKeysToAdd = baselineKeysToAdd
        self.baselineKeysToRemove = baselineKeysToRemove
        super.init()
    }

    // Whether this changes anything COLORFGBG depends on: the foreground, background or ANSI
    // colors. See -[PTYSession updateColorFgBgVariableFromProfile:]. Recomputing it is slow, and
    // the colors programs change most often, such as tmux's cursor colors, don't affect it.
    @objc var affectsColorFgBg: Bool {
        return profileValues.keys.contains { colorFgBgKeys.contains($0) }
    }

    // True if there's nothing to change: a reset that found no color to restore.
    @objc var isEmpty: Bool {
        return profileValues.isEmpty && baselineKeysToAdd.isEmpty && baselineKeysToRemove.isEmpty
    }

    override var description: String {
        return "<EscapeSequenceColorOperation values=\(profileValues) add=\(baselineKeysToAdd) remove=\(baselineKeysToRemove)>"
    }
}

// Owned by VT100ScreenMutableState. -invalidate, -generation and the pending operation count may be
// used on any thread. Everything else is for the mutation thread only, or for the main thread while
// it's joined.
@objc(iTermEscapeSequenceColorState)
final class EscapeSequenceColorState: NSObject {
    private let lock = NSLock()
    private var _generation = 0
    // For each color map key, the base key and how many of its operations wait for the main thread.
    private var _pendingColors = [Int32: (baseKey: String, count: Int)]()
    private var _pendingOperations = 0
    private var _droppedOperations = false

    private var snapshot: EscapeSequenceColorSnapshot?
    // The snapshot's profile values and remembered colors, with the changes made since.
    private var profile = [String: Any]()
    private var baselines = [String: Any]()

    // Main thread: the profile or remembered colors changed, so the snapshot is out of date.
    @objc func invalidate() {
        lock.lock()
        _generation += 1
        lock.unlock()
    }

    @objc var generation: Int {
        lock.lock()
        defer { lock.unlock() }
        return _generation
    }

    // Operations the mutation thread made that the main thread hasn't applied yet. Until they are,
    // the main thread's profile lacks their changes.
    @objc var hasPendingOperations: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _pendingOperations > 0
    }

    private var pendingOperationCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _pendingOperations
    }

    // How many operations may wait for the main thread before an escape sequence takes the paused
    // path, which lets the main thread catch up. This keeps a program that changes colors
    // continuously from queueing side effects faster than the main thread applies them.
    @objc static let maxPendingOperations = 64

    // Mutation thread, when it queues an operation for the main thread.
    @objc(operationWasQueuedForBaseKey:colorMapKey:)
    func operationWasQueued(baseKey: String, colorMapKey: Int32) {
        lock.lock()
        _pendingOperations += 1
        _pendingColors[colorMapKey] = (baseKey, (_pendingColors[colorMapKey]?.count ?? 0) + 1)
        lock.unlock()
    }

    // Main thread, when a queued operation's side effect runs. `applied` is false if there was no
    // delegate to apply it to: when a session closes, the parser can handle an escape sequence
    // after the screen loses its delegate and before its terminal is disabled. Then the color map
    // has the operation's color and the profile doesn't.
    @objc(operationDidRunForColorMapKey:applied:)
    func operationDidRun(colorMapKey: Int32, applied: Bool) {
        lock.lock()
        _pendingOperations -= 1
        if let pending = _pendingColors[colorMapKey] {
            _pendingColors[colorMapKey] = pending.count > 1 ? (pending.baseKey, pending.count - 1) : nil
        }
        if !applied {
            _droppedOperations = true
        }
        lock.unlock()
    }

    // Mutation thread, or the main thread while joined, right after the main thread loaded colors
    // from its profile into the color map. The profile lacks the colors of operations that haven't
    // reached it yet, so the color map just lost them. Calls `body` with each such color as this
    // has it, to put back. The operation will put the same color in the profile.
    @objc(enumeratePendingColorsDark:block:)
    func enumeratePendingColors(dark: Bool, _ body: (Int32, NSColor) -> Void) {
        lock.lock()
        let pending = _pendingColors
        lock.unlock()
        for (colorMapKey, value) in pending {
            if let color = color(baseKey: value.baseKey, dark: dark) {
                body(colorMapKey, color)
            }
        }
    }

    // Main thread: whether an operation was dropped since the last call. If so, this also makes
    // the snapshot out of date, because the mutation thread's copy of the profile has the change.
    @objc func takeDroppedOperations() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard _droppedOperations else {
            return false
        }
        _droppedOperations = false
        _generation += 1
        return true
    }

    @objc(installSnapshot:)
    func install(_ snapshot: EscapeSequenceColorSnapshot?) {
        DLog("Install \(String(describing: snapshot))")
        // The main thread made the snapshot from its profile, which lacks the changes of
        // operations that haven't reached it. That happens when the paused path runs while another
        // side effect runs a nested run loop, so it can't run the queued operations first. Such a
        // snapshot would be missing their changes, so go without one. A later paused escape
        // sequence installs one.
        if hasPendingOperations {
            DLog("Operations are pending. Don't install a snapshot.")
            self.snapshot = nil
            profile = [:]
            baselines = [:]
            return
        }
        self.snapshot = snapshot
        profile = snapshot?.profileValues ?? [:]
        baselines = snapshot?.baselines ?? [:]
    }

    private func usableSnapshot(baseKey: String) -> EscapeSequenceColorSnapshot? {
        guard let snapshot else {
            DLog("No snapshot")
            return nil
        }
        guard snapshot.generation == generation else {
            DLog("Snapshot is out of date")
            return nil
        }
        guard snapshot.divorced else {
            DLog("Session isn't divorced")
            return nil
        }
        guard handledBaseKeys.contains(baseKey), !snapshot.boundBaseKeys.contains(baseKey) else {
            DLog("\(baseKey) isn't handled here")
            return nil
        }
        guard pendingOperationCount < Self.maxPendingOperations else {
            DLog("Too many operations wait for the main thread")
            return nil
        }
        return snapshot
    }

    private var separateColors: Bool {
        return (profile[separateColorsKey] as? NSNumber)?.boolValue ?? separateColorsDefault
    }

    private func write(_ values: [String: Any]) {
        for (key, value) in values {
            profile[key] = value is NSNull ? nil : value
        }
    }

    // Like -[PTYSession screenSetColor:profileKey:]: writes all three variants and remembers each
    // one's old value (NSNull if the profile lacks it) unless one is remembered already. Returns
    // nil if this has to take the paused path.
    @objc(operationSettingColor:baseKey:)
    func operationSetting(color: NSColor, baseKey: String) -> EscapeSequenceColorOperation? {
        guard usableSnapshot(baseKey: baseKey) != nil else {
            return nil
        }
        let keys = variantKeys(forBaseKey: baseKey)
        var add = [String: Any]()
        for key in keys where baselines[key] == nil {
            add[key] = profile[key] ?? NSNull()
        }
        if baselines[separateColorsKey] == nil {
            add[separateColorsKey] = NSNumber(value: separateColors)
        }
        baselines.merge(add) { old, _ in old }
        let encoded = color.dictionaryValue
        let values = Dictionary(uniqueKeysWithValues: keys.map { ($0, encoded as Any) })
        write(values)
        return EscapeSequenceColorOperation(profileValues: values, baselineKeysToAdd: Array(add.keys))
    }

    // Like -[PTYSession screenResetColorWithColorMapKey:profileKey:dark:] when the separate light
    // and dark colors setting hasn't changed since the colors were remembered: puts back every
    // remembered variant, and the setting with the last of the remembered colors. With nothing
    // remembered it writes the original profile's color to `profileKey`, the variant drawn now.
    // Returns nil if this has to take the paused path.
    @objc(operationResettingColorWithBaseKey:profileKey:dark:)
    func operationResetting(baseKey: String, profileKey: String, dark: Bool) -> EscapeSequenceColorOperation? {
        guard let snapshot = usableSnapshot(baseKey: baseKey) else {
            return nil
        }
        let baselineSeparateColors = baselines[separateColorsKey] as? NSNumber
        if let baselineSeparateColors, baselineSeparateColors.boolValue != separateColors {
            DLog("A preset changed the separate colors setting")
            return nil
        }
        let remembered = variantKeys(forBaseKey: baseKey).filter { baselines[$0] != nil }
        if remembered.isEmpty {
            guard let color = snapshot.fallbackColors[EscapeSequenceColorSnapshot.fallbackKey(profileKey, dark: dark)] else {
                DLog("Nothing to reset \(profileKey) to")
                return EscapeSequenceColorOperation(profileValues: [:])
            }
            let values: [String: Any] = [profileKey: color.dictionaryValue]
            write(values)
            return EscapeSequenceColorOperation(profileValues: values)
        }
        // The operation carries the remembered values rather than having the main thread look
        // them up, because the color map already shows them. They are the main thread's unless it
        // changed a remembered color (when the shared profile changes, for example) after the
        // snapshot was made and before the operation reaches it. Then the reset restores the
        // color remembered before that change, and the profile and color map agree on it.
        var values = [String: Any]()
        var removed = remembered
        for key in remembered {
            values[key] = baselines.removeValue(forKey: key)
        }
        if let baselineSeparateColors, !baselines.keys.contains(where: { $0 != separateColorsKey }) {
            values[separateColorsKey] = baselineSeparateColors
            baselines.removeValue(forKey: separateColorsKey)
            removed.append(separateColorsKey)
        }
        write(values)
        return EscapeSequenceColorOperation(profileValues: values, baselineKeysToRemove: removed)
    }

    // Like +[ITAddressBookMgr decodeColor:], which takes a hex string too and gives red for
    // anything else.
    private static func decodeColor(_ value: Any?) -> NSColor? {
        guard let value else {
            return nil
        }
        if let dictionary = value as? NSDictionary {
            return dictionary.colorValue()
        }
        if let string = value as? String, let color = NSColor(fromHexString: string) {
            return color
        }
        return NSColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1)
    }

    // The color the main thread's profile reload would give this color (see
    // -[PTYSession loadColorsFromProfile:]) once it has made the operations so far.
    @objc(colorForBaseKey:dark:)
    func color(baseKey: String, dark: Bool) -> NSColor? {
        guard let snapshot else {
            return nil
        }
        let key = iTermAmendedColorKey2(baseKey, separateColors, dark)
        if let ansiDefault = snapshot.ansiDefaultColors[baseKey] {
            return Self.decodeColor(profile[key]) ?? ansiDefault
        }
        return ((profile[key] ?? handledDefaultValues[key]) as? NSDictionary)?.colorValue()
    }
}
