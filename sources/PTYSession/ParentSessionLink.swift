//
//  ParentSessionLink.swift
//  iTerm2SharedARC
//
//  A session made from another (a new tab, split, or floating pane) can read
//  its parent's variables as parentSession.*, and its grandparent's as
//  parentSession.parentSession.*. The only thing stored is the parent's
//  stableID, which survives shell reloads and is saved in the arrangement.
//  parentSession is a computed value that looks the parent up when read, so
//  no session owns or saves another session's variables.
//
//  The link re-resolves and notifies references when the parent closes, when
//  it's revived by undoing the close, and when a session restored from an
//  arrangement takes on the parent's stableID.
//
//  During a restore those events arrive before the parent is in a tab and
//  window, where it can't be found yet. So while the parent is missing, the
//  link waits in ParentSessionWaitList and looks again when a session with the
//  parent's stableID may have become findable: its tab joins a window, its
//  window is registered, it's buried, or it's realized as a peer.
//

import Foundation

@objc(iTermParentSessionLink)
final class ParentSessionLink: NSObject {
    // Finds a live session by stableID. Tests replace it because their
    // sessions aren't in any window.
    @objc static var sessionLookup: (String) -> PTYSession? = { stableID in
        iTermController.sharedInstance()?.anySession(withStableID: stableID)
    }

    @objc var parentStableID: String {
        storedParentStableID
    }
    private var storedParentStableID: String
    private weak var child: PTYSession?
    private var computed: ComputedVariables?

    // Resolution is cached until something suggests it changed.
    private var resolved = false
    private weak var cachedParent: PTYSession?
    private var cachedParentWasFound = false

    // A session that is being closed still appears in its tab while the close
    // notification is delivered. Ignore it until it's revived.
    private weak var closingParent: PTYSession?

    @objc(initWithParentStableID:child:)
    init(parentStableID: String, child: PTYSession) {
        storedParentStableID = parentStableID
        self.child = child
        super.init()

        let computed = ComputedVariables { [weak self] in
            self?.parentVariables
        }
        self.computed = computed
        computed.install(in: child.variables, name: iTermVariableKeySessionParent)

        let center = NotificationCenter.default
        center.addObserver(self,
                           selector: #selector(sessionWillTerminate(_:)),
                           name: .iTermSessionWillTerminate,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(sessionMayHaveBecomeParent(_:)),
                           name: .PTYSessionRevived,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(sessionMayHaveBecomeParent(_:)),
                           name: .PTYSessionStableIDDidChange,
                           object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        ParentSessionWaitList.instance.remove(self, waitingFor: storedParentStableID)
    }

    // Points the link at a different parent, as when restoring an arrangement
    // gives the parent a new stableID.
    @objc(setParentStableID:)
    func setParentStableID(_ stableID: String) {
        guard stableID != parentStableID else {
            return
        }
        DLog("Parent of \(child?.description ?? "(nil)") changes from \(parentStableID) to \(stableID)")
        ParentSessionWaitList.instance.remove(self, waitingFor: storedParentStableID)
        storedParentStableID = stableID
        closingParent = nil
        reresolve()
    }

    // Removes parentSession from the child, notifying references through it.
    @objc
    func detach() {
        stopObserving()
        computed?.uninstall()
        computed = nil
        cachedParent = nil
        resolved = false
    }

    // Stops the link without touching the child's variables, which are about
    // to be freed. Uninstalling would run reference callbacks (badge, title)
    // against a session in the middle of dealloc.
    @objc
    func childWillDealloc() {
        stopObserving()
        computed = nil
        cachedParent = nil
        resolved = false
    }

    private func stopObserving() {
        NotificationCenter.default.removeObserver(self)
        ParentSessionWaitList.instance.remove(self, waitingFor: storedParentStableID)
    }

    @objc var parent: PTYSession? {
        if resolved && cachedParentWasFound && cachedParent == nil {
            // The parent was freed without being closed first.
            resolved = false
        }
        if !resolved {
            cachedParent = lookUpParent()
            cachedParentWasFound = cachedParent != nil
            resolved = true
            if cachedParent == nil && computed != nil {
                ParentSessionWaitList.instance.add(self, waitingFor: storedParentStableID)
            } else {
                ParentSessionWaitList.instance.remove(self, waitingFor: storedParentStableID)
            }
        }
        return cachedParent
    }

    private var parentVariables: iTermVariables? {
        parent?.variables
    }

    private func lookUpParent() -> PTYSession? {
        guard let candidate = Self.sessionLookup(parentStableID) else {
            return nil
        }
        if candidate === closingParent || candidate === child {
            return nil
        }
        return candidate
    }

    // Looks the parent up again and notifies references if it changed.
    private func reresolve() {
        let before = resolved ? cachedParent : nil
        let wasResolved = resolved
        resolved = false
        let after = parent
        if !wasResolved || before !== after {
            DLog("Parent of \(child?.description ?? "(nil)") is now \(after?.description ?? "(none)")")
            computed?.invalidate()
        }
    }

    @objc private func sessionWillTerminate(_ notification: Notification) {
        guard let session = notification.object as? PTYSession else {
            return
        }
        if session === child {
            return
        }
        guard resolved && session === cachedParent else {
            return
        }
        closingParent = session
        reresolve()
    }

    // Called by the wait list when a session with the parent's stableID may
    // have become findable.
    fileprivate func parentMayHaveBecomeFindable() {
        guard computed != nil, !(resolved && cachedParent != nil) else {
            return
        }
        reresolve()
    }

    @objc private func sessionMayHaveBecomeParent(_ notification: Notification) {
        guard let session = notification.object as? PTYSession else {
            return
        }
        if session === child {
            return
        }
        guard session.stableID == parentStableID || session === cachedParent else {
            return
        }
        if session === closingParent {
            closingParent = nil
        }
        reresolve()
    }
}

// Links whose parent is missing, by the stableID they're waiting for. When
// sessions may have become findable, only links waiting for one of those
// sessions look again, so a notification costs the number of sessions it
// names however many links have lost their parent for good.
final class ParentSessionWaitList: NSObject {
    static let instance = ParentSessionWaitList()

    private var waiting = [String: [WeakBox<ParentSessionLink>]]()

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self,
                           selector: #selector(sessionsMayHaveBecomeFindable(_:)),
                           name: .PTYSessionsMayHaveBecomeFindable,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(buriedStateDidChange(_:)),
                           name: .iTermSessionBuriedStateChangeTab,
                           object: nil)
    }

    func add(_ link: ParentSessionLink, waitingFor stableID: String) {
        var boxes = (waiting[stableID] ?? []).filter { $0.value != nil }
        if !boxes.contains(where: { $0.value === link }) {
            boxes.append(WeakBox(link))
        }
        waiting[stableID] = boxes
    }

    func remove(_ link: ParentSessionLink, waitingFor stableID: String) {
        guard let boxes = waiting[stableID] else {
            return
        }
        let remaining = boxes.filter { $0.value != nil && $0.value !== link }
        waiting[stableID] = remaining.isEmpty ? nil : remaining
    }

    func numberOfLinksForTesting(waitingFor stableID: String) -> Int {
        (waiting[stableID] ?? []).filter { $0.value != nil }.count
    }

    private func wakeLinks(waitingFor sessions: [PTYSession]) {
        for session in sessions {
            guard let boxes = waiting[session.stableID] else {
                continue
            }
            // A link that finds its parent removes itself, so iterate a copy.
            for link in boxes.compactMap({ $0.value }) {
                link.parentMayHaveBecomeFindable()
            }
        }
    }

    @objc private func sessionsMayHaveBecomeFindable(_ notification: Notification) {
        let sessions = notification.userInfo?[PTYSessionsMayHaveBecomeFindableSessionsKey] as? [PTYSession] ?? []
        wakeLinks(waitingFor: sessions)
    }

    @objc private func buriedStateDidChange(_ notification: Notification) {
        // With no object, buried sessions went back to their tabs, which posts
        // PTYSessionsMayHaveBecomeFindable.
        guard let session = notification.object as? PTYSession else {
            return
        }
        wakeLinks(waitingFor: [session])
    }
}

// When sessions are restored from an arrangement with new stableIDs, as when
// opening a saved arrangement or duplicating a tab, a child still holds its
// parent's saved stableID. If the parent was restored in the same operation,
// point the child at the parent's new stableID. A parent outside the
// operation keeps its saved stableID, so a duplicated tab still refers to the
// session the original came from.
//
// An operation is everything restored in one pass of the main run loop, since
// restoring an arrangement creates all its sessions synchronously.
@objc(iTermParentSessionRemapper)
final class ParentSessionRemapper: NSObject {
    @objc(sharedInstance) static let instance = ParentSessionRemapper()

    private var newIDs = [String: String]()
    private var links = [WeakBox<ParentSessionLink>]()
    private var resetScheduled = false

    @objc(sessionRestoredWithSavedStableID:currentStableID:)
    func sessionRestored(savedStableID: String, currentStableID: String) {
        guard savedStableID != currentStableID else {
            return
        }
        scheduleReset()
        newIDs[savedStableID] = currentStableID
        for box in links {
            if let link = box.value, link.parentStableID == savedStableID {
                link.setParentStableID(currentStableID)
            }
        }
    }

    @objc(linkRestored:)
    func linkRestored(_ link: ParentSessionLink) {
        scheduleReset()
        if let newID = newIDs[link.parentStableID] {
            link.setParentStableID(newID)
        } else {
            links.append(WeakBox(link))
        }
    }

    private func scheduleReset() {
        guard !resetScheduled else {
            return
        }
        resetScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.reset()
        }
    }

    @objc
    func reset() {
        newIDs.removeAll()
        links.removeAll()
        resetScheduled = false
    }
}
