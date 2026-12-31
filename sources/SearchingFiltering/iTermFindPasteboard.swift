//
//  iTermFindPasteboard.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/22/20.
//

import AppKit

/// Holds the search query that iTerm2's find fields share.
///
/// When the advanced setting synchronizeQueryWithFindPasteboard is on, which
/// is its default, the query is read from and written to the system find
/// pasteboard, so other apps share it too. When the setting is off, the query
/// is a value this object keeps. Changes are announced with
/// iTermSearchQueryDidChangeNotification, which is also posted whenever a
/// window becomes key, because another app may have changed the find
/// pasteboard while iTerm2 was in the background.
@objc(iTermFindPasteboard)
class iTermFindPasteboard: NSObject {
    private static let shared = iTermFindPasteboard()

    // setStringValueIfAllowed(_:) refuses a query longer than this many
    // UTF-16 code units.
    private static let maximumLength = 10 * 1024

    // The query as last set through this object. It is what stringValue
    // returns while the find pasteboard is not synchronized.
    private var localValue: String?

    @objc static func sharedInstance() -> iTermFindPasteboard {
        shared
    }

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(windowDidBecomeKey(_:)),
                                               name: NSWindow.didBecomeKeyNotification,
                                               object: nil)
    }

    /// The query: the contents of the find pasteboard when it is
    /// synchronized, and otherwise the value kept by this object. It is the
    /// empty string when there is none.
    @objc var stringValue: String {
        it_betaAssert(Thread.isMainThread, "iTermFindPasteboard is used only on the main thread")
        guard iTermAdvancedSettingsModel.synchronizeQueryWithFindPasteboard() else {
            return localValue ?? ""
        }
        let findPasteboard = NSPasteboard(name: .find)
        guard findPasteboard.types?.contains(.string) ?? false else {
            return ""
        }
        return findPasteboard.string(forType: .string) ?? ""
    }

    /// Sets the query unless it is longer than 10,240 UTF-16 code units.
    /// Returns true only when the query was written to the find pasteboard,
    /// which happens only while the pasteboard is synchronized.
    @objc(setStringValueIfAllowed:)
    func setStringValueIfAllowed(_ stringValue: String?) -> Bool {
        it_betaAssert(Thread.isMainThread, "iTermFindPasteboard is used only on the main thread")
        DLog("Set string value to \(stringValue ?? "(null)")\n\(Thread.callStackSymbols)")

        // The length is measured in UTF-16 code units, as NSString's length is.
        if (stringValue?.utf16.count ?? 0) > Self.maximumLength {
            RLog("Refusing to set find pasteboard to a string longer than \(Self.maximumLength)")
            return false
        }
        localValue = stringValue
        guard iTermAdvancedSettingsModel.synchronizeQueryWithFindPasteboard() else {
            return false
        }
        reallySetStringValueUnconditionally(stringValue)
        return true
    }

    /// Forgets the kept query and empties the find pasteboard, whether or not
    /// it is synchronized.
    @objc func clearContents() {
        it_betaAssert(Thread.isMainThread, "iTermFindPasteboard is used only on the main thread")
        localValue = nil
        NSPasteboard(name: .find).clearContents()
    }

    /// Sets the query, of any length, and writes it to the find pasteboard
    /// when that is synchronized.
    @objc(setStringValueUnconditionally:)
    func setStringValueUnconditionally(_ stringValue: String?) {
        it_betaAssert(Thread.isMainThread, "iTermFindPasteboard is used only on the main thread")
        localValue = stringValue
        reallySetStringValueUnconditionally(stringValue)
    }

    // Replaces the contents of the find pasteboard with the string, or with
    // the empty string for nil, when the find pasteboard is synchronized.
    @objc(reallySetStringValueUnconditionally:)
    private func reallySetStringValueUnconditionally(_ stringValue: String?) {
        guard iTermAdvancedSettingsModel.synchronizeQueryWithFindPasteboard() else {
            return
        }
        let pasteboard = NSPasteboard(name: .find)
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString(stringValue ?? "", forType: .string)
    }

    /// Posts iTermSearchQueryDidChangeNotification with the sender and the
    /// flag saying whether iTerm2 itself changed the query.
    @objc(updateObservers:internallyGenerated:)
    func updateObservers(_ sender: Any?, internallyGenerated: Bool) {
        iTermSearchQueryDidChangeNotification.notification(sender: sender.map { $0 as AnyObject },
                                                          internallyGenerated: internallyGenerated).post()
    }

    /// Calls the block with each post of iTermSearchQueryDidChangeNotification
    /// for as long as the observer lives, passing the post's sender and flag
    /// and the query as it is when the post is delivered. The block is not
    /// called once this object has been freed.
    @objc(addObserver:block:)
    func addObserver(_ observer: Any,
                     block: @escaping (Any?, String, Bool) -> Void) {
        // The subscription is kept with the observer, which must be an
        // NSObject to hold it.
        guard let owner = observer as? NSObject else {
            it_fatalError("The observer of iTermFindPasteboard must be an NSObject, not \(type(of: observer))")
        }
        iTermSearchQueryDidChangeNotification.subscribe(owner) { [weak self] sender, internallyGenerated in
            guard let self else {
                return
            }
            block(sender, self.stringValue, internallyGenerated)
        }
    }

    @objc(windowDidBecomeKey:)
    private func windowDidBecomeKey(_ notification: Notification?) {
        updateObservers(nil, internallyGenerated: false)
    }
}
