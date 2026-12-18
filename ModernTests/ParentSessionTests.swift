//
//  ParentSessionTests.swift
//  ModernTests
//
//  A session made from another (a new tab, split, or floating pane) can read
//  its parent's variables as parentSession.*. parentSession is computed from
//  the parent's stableID when read, so no session owns or saves another
//  session's variables, and references through it are notified when the
//  parent closes, comes back, or is restored later.
//

import XCTest
@testable import iTerm2SharedARC

final class ParentSessionTests: XCTestCase {
    private var sessions = [String: PTYSession]()
    private var savedLookup: ((String) -> PTYSession?)!

    override func setUp() {
        super.setUp()
        savedLookup = ParentSessionLink.sessionLookup
        // These sessions aren't in any window, so iTermController can't find them.
        ParentSessionLink.sessionLookup = { [unowned self] stableID in
            self.sessions[stableID]
        }
        ParentSessionRemapper.instance.reset()
    }

    override func tearDown() {
        ParentSessionLink.sessionLookup = savedLookup
        ParentSessionRemapper.instance.reset()
        sessions.removeAll()
        super.tearDown()
    }

    private func makeSession(registered: Bool = true) -> PTYSession {
        let session = PTYSession(synthetic: false)!
        if registered {
            sessions[session.stableID] = session
        }
        return session
    }

    private func watch(_ path: String, in session: PTYSession, onChange: @escaping () -> Void) -> iTermVariableReference<AnyObject> {
        let ref = iTermVariableReference<AnyObject>(path: path, vendor: session.genericScope)
        ref.onChangeBlock = onChange
        return ref
    }

    private func postSessionsMayHaveBecomeFindable(_ sessions: [PTYSession]) {
        NotificationCenter.default.post(name: .PTYSessionsMayHaveBecomeFindable,
                                        object: nil,
                                        userInfo: [PTYSessionsMayHaveBecomeFindableSessionsKey: sessions])
    }

    // MARK: - Reading

    func testChildReadsParentAndGrandparent() {
        let grandparent = makeSession()
        let parent = makeSession()
        parent.setParent(grandparent)
        let child = makeSession()
        child.setParent(parent)

        grandparent.genericScope.setValue("grandparent", forVariableNamed: "user.marker")
        parent.genericScope.setValue("parent", forVariableNamed: "user.marker")

        XCTAssertEqual(child.genericScope.value(forVariableName: "parentSession.user.marker") as? String,
                       "parent")
        XCTAssertEqual(child.genericScope.value(forVariableName: "parentSession.parentSession.user.marker") as? String,
                       "grandparent")
        XCTAssertEqual(child.parentSessionStableID, parent.stableID)
    }

    func testParentDoesNotChangeWhenChildIsCreated() {
        let parent = makeSession()
        let before = Set(parent.variables.allNames)
        let child = makeSession()
        child.setParent(parent)
        XCTAssertEqual(Set(parent.variables.allNames), before)
    }

    // MARK: - Saving

    func testArrangementVariablesOmitAncestorsAndGlobals() {
        let grandparent = makeSession()
        let parent = makeSession()
        parent.setParent(grandparent)
        let child = makeSession()
        child.setParent(parent)
        grandparent.genericScope.setValue("x", forVariableNamed: "user.marker")

        for session in [parent, child] {
            let keys = session.encodableArrangementVariables().keys.compactMap { $0 as? String }
            XCTAssertEqual(keys.filter { $0.hasPrefix("parentSession") }, [],
                           "A session must not save another session's variables")
            XCTAssertEqual(keys.filter { $0.hasPrefix("iterm2.") }, [],
                           "A session must not save the global variables")
        }
    }

    // MARK: - Notifications

    func testReferenceFiresWhenParentValueChanges() {
        let parent = makeSession()
        let child = makeSession()
        child.setParent(parent)

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        parent.genericScope.setValue("one", forVariableNamed: "user.marker")

        XCTAssertGreaterThan(count, 0)
        XCTAssertEqual(ref.value as? String, "one")
    }

    func testClosingParentClearsValueAndRevivingRestoresIt() {
        let parent = makeSession()
        let child = makeSession()
        child.setParent(parent)
        parent.genericScope.setValue("here", forVariableNamed: "user.marker")

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        XCTAssertEqual(ref.value as? String, "here")

        // While the close notification is delivered the parent is still findable.
        NotificationCenter.default.post(name: .iTermSessionWillTerminate, object: parent)
        XCTAssertEqual(count, 1)
        XCTAssertNil(ref.value)

        NotificationCenter.default.post(name: .PTYSessionRevived, object: parent)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(ref.value as? String, "here")

        // It's linked to the parent again, so changes are seen.
        parent.genericScope.setValue("again", forVariableNamed: "user.marker")
        XCTAssertEqual(count, 3)
        XCTAssertEqual(ref.value as? String, "again")
    }

    func testClosingGrandparentNotifiesGrandchild() {
        let grandparent = makeSession()
        let parent = makeSession()
        parent.setParent(grandparent)
        let child = makeSession()
        child.setParent(parent)
        grandparent.genericScope.setValue("old", forVariableNamed: "user.marker")

        var count = 0
        let ref = watch("parentSession.parentSession.user.marker", in: child) { count += 1 }
        XCTAssertEqual(ref.value as? String, "old")

        NotificationCenter.default.post(name: .iTermSessionWillTerminate, object: grandparent)
        XCTAssertGreaterThan(count, 0)
        XCTAssertNil(ref.value)
    }

    func testParentThatAppearsLaterIsPickedUp() {
        // As when a child is restored before its parent.
        let parent = makeSession(registered: false)
        parent.genericScope.setValue("late", forVariableNamed: "user.marker")
        let child = makeSession()
        child.setParent(parent)

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        XCTAssertNil(ref.value)

        sessions[parent.stableID] = parent
        NotificationCenter.default.post(name: .PTYSessionStableIDDidChange, object: parent)

        XCTAssertEqual(count, 1)
        XCTAssertEqual(ref.value as? String, "late")
    }

    func testParentFoundOnlyAfterNotificationIsPickedUp() {
        // In a restore, the parent's stableID changes inside
        // sessionFromArrangement:, before it's added to a tab in a window.
        let parent = makeSession(registered: false)
        parent.genericScope.setValue("restored", forVariableNamed: "user.marker")
        let child = makeSession()
        child.setParent(parent)

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        NotificationCenter.default.post(name: .PTYSessionStableIDDidChange, object: parent)
        XCTAssertNil(ref.value)
        XCTAssertEqual(count, 0)

        // Its tab joins a window later, maybe much later.
        sessions[parent.stableID] = parent
        postSessionsMayHaveBecomeFindable([parent])

        XCTAssertEqual(count, 1)
        XCTAssertEqual(ref.value as? String, "restored")
    }

    func testMissingParentIsFoundAfterSeveralUnrelatedChanges() {
        // As when other windows are restored before the parent's.
        let parent = makeSession(registered: false)
        parent.genericScope.setValue("eventually", forVariableNamed: "user.marker")
        let child = makeSession()
        child.setParent(parent)

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        postSessionsMayHaveBecomeFindable([makeSession()])
        NotificationCenter.default.post(name: .iTermSessionBuriedStateChangeTab, object: nil)
        // Its tab joined a window that isn't registered yet.
        postSessionsMayHaveBecomeFindable([parent])
        XCTAssertEqual(count, 0, "Nothing changed while the parent was still missing")
        XCTAssertNil(ref.value)

        // Then its window is registered.
        sessions[parent.stableID] = parent
        postSessionsMayHaveBecomeFindable([parent])

        XCTAssertEqual(count, 1)
        XCTAssertEqual(ref.value as? String, "eventually")
    }

    func testFoundParentIgnoresFindableNotification() {
        let parent = makeSession()
        parent.genericScope.setValue("here", forVariableNamed: "user.marker")
        let child = makeSession()
        child.setParent(parent)

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        XCTAssertEqual(ref.value as? String, "here")
        postSessionsMayHaveBecomeFindable([parent])

        XCTAssertEqual(count, 0)
    }

    func testBuryingParentFindsIt() {
        let parent = makeSession(registered: false)
        parent.genericScope.setValue("buried", forVariableNamed: "user.marker")
        let child = makeSession()
        child.setParent(parent)
        let ref = watch("parentSession.user.marker", in: child) {}
        XCTAssertNil(ref.value)

        sessions[parent.stableID] = parent
        NotificationCenter.default.post(name: .iTermSessionBuriedStateChangeTab, object: parent)

        XCTAssertEqual(ref.value as? String, "buried")
    }

    func testOrphanedLinksDoNotSearchWhenOtherSessionsBecomeFindable() {
        // As after a restart, when most saved parents closed long ago.
        let children = (0..<5).map { _ in makeSession() }
        let links = children.enumerated().map { i, child in
            ParentSessionLink(parentStableID: "gone-\(i)", child: child)
        }
        for child in children {
            XCTAssertNil(child.genericScope.value(forVariableName: "parentSession.user.marker"))
        }
        var lookups = 0
        ParentSessionLink.sessionLookup = { [unowned self] stableID in
            lookups += 1
            return self.sessions[stableID]
        }

        postSessionsMayHaveBecomeFindable(Array(sessions.values))
        NotificationCenter.default.post(name: .iTermSessionBuriedStateChangeTab, object: children[0])

        XCTAssertEqual(lookups, 0)
        links.forEach { $0.detach() }
    }

    func testWaitListHoldsOnlyLinksWithMissingParents() {
        let parent = makeSession(registered: false)
        let child = makeSession()
        let link = ParentSessionLink(parentStableID: parent.stableID, child: child)
        let waitList = ParentSessionWaitList.instance
        XCTAssertNil(child.genericScope.value(forVariableName: "parentSession.user.marker"))
        XCTAssertEqual(waitList.numberOfLinksForTesting(waitingFor: parent.stableID), 1)

        sessions[parent.stableID] = parent
        postSessionsMayHaveBecomeFindable([parent])
        XCTAssertEqual(waitList.numberOfLinksForTesting(waitingFor: parent.stableID), 0)

        NotificationCenter.default.post(name: .iTermSessionWillTerminate, object: parent)
        XCTAssertEqual(waitList.numberOfLinksForTesting(waitingFor: parent.stableID), 1)

        link.detach()
        XCTAssertEqual(waitList.numberOfLinksForTesting(waitingFor: parent.stableID), 0)
    }

    // MARK: - Teardown

    func testChildWillDeallocDoesNotNotifyReferences() {
        let parent = makeSession()
        parent.genericScope.setValue("here", forVariableNamed: "user.marker")
        let child = makeSession()
        let link = ParentSessionLink(parentStableID: parent.stableID, child: child)

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        XCTAssertEqual(ref.value as? String, "here")

        link.childWillDealloc()
        XCTAssertEqual(count, 0, "A session being freed must not reevaluate its badge or title")

        // Nor does the stopped link react to its parent closing.
        NotificationCenter.default.post(name: .iTermSessionWillTerminate, object: parent)
        XCTAssertEqual(count, 0)
    }

    func testDetachNotifiesReferences() {
        let parent = makeSession()
        parent.genericScope.setValue("here", forVariableNamed: "user.marker")
        let child = makeSession()
        let link = ParentSessionLink(parentStableID: parent.stableID, child: child)

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        XCTAssertEqual(ref.value as? String, "here")

        link.detach()
        XCTAssertGreaterThan(count, 0)
        XCTAssertNil(ref.value)
    }

    func testClosedParentIsNotFoundAgainWhenSessionsChange() {
        let parent = makeSession()
        parent.genericScope.setValue("here", forVariableNamed: "user.marker")
        let child = makeSession()
        child.setParent(parent)

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        XCTAssertEqual(ref.value as? String, "here")
        NotificationCenter.default.post(name: .iTermSessionWillTerminate, object: parent)
        XCTAssertEqual(count, 1)

        // The closing session can still be found while its window updates.
        postSessionsMayHaveBecomeFindable([parent])

        XCTAssertEqual(count, 1)
        XCTAssertNil(ref.value)
    }

    func testUnrelatedSessionClosingDoesNotNotify() {
        let parent = makeSession()
        let other = makeSession()
        let child = makeSession()
        child.setParent(parent)
        parent.genericScope.setValue("here", forVariableNamed: "user.marker")

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        NotificationCenter.default.post(name: .iTermSessionWillTerminate, object: other)

        XCTAssertEqual(count, 0)
        XCTAssertEqual(ref.value as? String, "here")
    }

    // MARK: - Restoring with new stableIDs

    func testRemapsChildRestoredBeforeParent() {
        let parent = makeSession()
        parent.genericScope.setValue("copy", forVariableNamed: "user.marker")
        let child = makeSession()
        let link = ParentSessionLink(parentStableID: "saved-parent", child: child)

        ParentSessionRemapper.instance.linkRestored(link)
        ParentSessionRemapper.instance.sessionRestored(savedStableID: "saved-parent",
                                                       currentStableID: parent.stableID)

        XCTAssertEqual(link.parentStableID, parent.stableID)
        XCTAssertEqual(child.genericScope.value(forVariableName: "parentSession.user.marker") as? String,
                       "copy")
    }

    func testRemapsChildRestoredAfterParent() {
        let parent = makeSession()
        let child = makeSession()

        ParentSessionRemapper.instance.sessionRestored(savedStableID: "saved-parent",
                                                       currentStableID: parent.stableID)
        let link = ParentSessionLink(parentStableID: "saved-parent", child: child)
        ParentSessionRemapper.instance.linkRestored(link)

        XCTAssertEqual(link.parentStableID, parent.stableID)
    }

    func testKeepsSavedIDWhenParentIsNotRestoredInSameOperation() {
        // As when duplicating a tab whose parent is in another tab.
        let original = makeSession()
        let child = makeSession()
        let link = ParentSessionLink(parentStableID: original.stableID, child: child)

        ParentSessionRemapper.instance.sessionRestored(savedStableID: "some-other-session",
                                                       currentStableID: "its-new-id")
        ParentSessionRemapper.instance.linkRestored(link)

        XCTAssertEqual(link.parentStableID, original.stableID)
    }

    func testRemapBeforeParentIsReachable() {
        // As when duplicating a tab: both sessions are remapped before the new
        // tab is in a window.
        let parent = makeSession(registered: false)
        parent.genericScope.setValue("duplicate", forVariableNamed: "user.marker")
        let child = makeSession()
        let link = ParentSessionLink(parentStableID: "saved-parent", child: child)

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        ParentSessionRemapper.instance.linkRestored(link)
        ParentSessionRemapper.instance.sessionRestored(savedStableID: "saved-parent",
                                                       currentStableID: parent.stableID)
        XCTAssertEqual(link.parentStableID, parent.stableID)
        XCTAssertNil(ref.value)

        sessions[parent.stableID] = parent
        postSessionsMayHaveBecomeFindable([parent])

        XCTAssertEqual(count, 1)
        XCTAssertEqual(ref.value as? String, "duplicate")
    }

    func testRemappingNotifiesReferences() {
        let parent = makeSession()
        parent.genericScope.setValue("found", forVariableNamed: "user.marker")
        let child = makeSession()
        let link = ParentSessionLink(parentStableID: "saved-parent", child: child)

        var count = 0
        let ref = watch("parentSession.user.marker", in: child) { count += 1 }
        XCTAssertNil(ref.value)

        ParentSessionRemapper.instance.linkRestored(link)
        ParentSessionRemapper.instance.sessionRestored(savedStableID: "saved-parent",
                                                       currentStableID: parent.stableID)

        XCTAssertEqual(count, 1)
        XCTAssertEqual(ref.value as? String, "found")
    }
}
