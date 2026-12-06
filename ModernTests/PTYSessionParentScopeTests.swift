//
//  PTYSessionParentScopeTests.swift
//  ModernTests
//
//  A session made from another (a new tab, split, or floating pane) can read
//  its parent's variables as parentSession.*. Linking it must not change what
//  the parent saves: if the parent's variables took ownership of the global
//  variables and the grandparent's, each session's saved arrangement would
//  hold a copy of every ancestor, and restorable state would grow with each
//  generation of new sessions.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionParentScopeTests: XCTestCase {
    func testChildReadsThroughToAncestors() {
        let grandparent = PTYSession(synthetic: false)!
        let parent = PTYSession(synthetic: false)!
        parent.setParentScope(grandparent.genericScope)
        let child = PTYSession(synthetic: false)!
        child.setParentScope(parent.genericScope)

        grandparent.genericScope.setValue("grandparent", forVariableNamed: "user.marker")

        XCTAssertEqual(child.genericScope.value(forVariableName: "parentSession.parentSession.user.marker") as? String,
                       "grandparent")
    }

    func testParentArrangementOmitsAncestorsAndGlobals() {
        let grandparent = PTYSession(synthetic: false)!
        let parent = PTYSession(synthetic: false)!
        parent.setParentScope(grandparent.genericScope)
        let child = PTYSession(synthetic: false)!
        child.setParentScope(parent.genericScope)

        let keys = parent.encodableArrangementVariables().keys.compactMap { $0 as? String }
        XCTAssertEqual(keys.filter { $0.hasPrefix("parentSession.") }, [],
                       "The parent must not save its own parent's variables")
        XCTAssertEqual(keys.filter { $0.hasPrefix("iterm2.") }, [],
                       "The parent must not save the global variables")
    }
}
