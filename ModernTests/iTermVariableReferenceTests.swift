//
//  iTermVariableReferenceTests.swift
//  iTerm2
//
//  Characterization tests for iTermVariableReference, which observes one
//  variable path in a vendor (normally an iTermVariableScope) and runs its
//  onChangeBlock when the value at that path changes. The tests use real
//  iTermVariables and iTermVariableScope objects. Every change of a variable
//  is delivered synchronously, so no test waits.
//

import XCTest
@testable import iTerm2SharedARC

// The Objective-C class is a lightweight generic; the app's Swift code
// spells it with AnyObject as its type argument.
private typealias Reference = iTermVariableReference<AnyObject>

final class iTermVariableReferenceTests: XCTestCase, iTermObject {
    // MARK: - iTermObject

    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    // MARK: - Helpers

    private func makeScope(context: iTermVariablesSuggestionContext = .session) -> (scope: iTermVariableScope,
                                                                                    variables: iTermVariables) {
        let variables = iTermVariables(context: context, owner: self)
        let scope = iTermVariableScope()
        scope.add(variables, toScopeNamed: nil)
        return (scope, variables)
    }

    private func makeReference(_ path: String, _ vendor: iTermVariableVendor) -> Reference {
        return Reference(path: path, vendor: vendor)
    }

    // Counts the calls of the reference's onChangeBlock.
    private final class Counter {
        var count = 0
    }

    private func count(_ ref: Reference) -> Counter {
        let counter = Counter()
        ref.onChangeBlock = { [counter] in
            counter.count += 1
        }
        return counter
    }

    // The description names the class, the address, the path and the number
    // of links the reference holds.
    private func expectedDescription(_ ref: Reference, path: String, links: Int) -> String {
        let address = String(format: "%p", ref)
        return "<iTermVariableReference: \(address) path=\(path) numlinks=\(links)>"
    }

    // MARK: - Creation

    func testInitKeepsPathVendorAndLinksToTheVariable() {
        let (scope, _) = makeScope()
        scope.setValue(1, forVariableNamed: "v")
        let ref = makeReference("v", scope)

        XCTAssertEqual(ref.path, "v")
        XCTAssertTrue((ref.vendor as AnyObject) === scope)
        XCTAssertTrue(scope.variableNamed("v", isReferencedBy: ref))
    }

    func testReferenceInScopeWithoutFramesBindsWhenAFrameIsAdded() {
        let scope = iTermVariableScope()
        let ref = makeReference("v", scope)
        let counter = count(ref)
        XCTAssertEqual(ref.description, expectedDescription(ref, path: "v", links: 0))
        XCTAssertNil(ref.value)

        // Adding a frame that already holds the variable links the waiting
        // reference and reports the value it now has.
        let variables = iTermVariables(context: .session, owner: self)
        variables.setValue(5, forVariableNamed: "v")
        scope.add(variables, toScopeNamed: nil)
        XCTAssertEqual(counter.count, 1)
        XCTAssertEqual(ref.value as? NSNumber, 5)
        XCTAssertEqual(ref.description, expectedDescription(ref, path: "v", links: 1))

        scope.setValue(6, forVariableNamed: "v")
        XCTAssertEqual(counter.count, 2)
    }

    // MARK: - Description

    func testDescription() {
        let (scope, _) = makeScope()
        scope.setValue(1, forVariableNamed: "v")
        let ref = makeReference("v", scope)
        XCTAssertEqual(ref.description, expectedDescription(ref, path: "v", links: 1))

        // Built-in functions name this class as the required type of a
        // reference argument and check arguments with isKindOfClass:, and
        // the description spells the class's runtime name.
        let runtimeClass: AnyClass? = NSClassFromString("iTermVariableReference")
        XCTAssertNotNil(runtimeClass)
        XCTAssertTrue(runtimeClass.map { ref.isKind(of: $0) } ?? false)
        XCTAssertTrue(runtimeClass === Reference.self)
    }

    // MARK: - Value

    func testValueReadsThroughTheVendor() {
        let (scope, _) = makeScope()
        scope.setValue(123, forVariableNamed: "v")
        scope.setValue("text", forVariableNamed: "s")

        XCTAssertEqual(makeReference("v", scope).value as? NSNumber, 123)
        XCTAssertEqual(makeReference("s", scope).value as? String, "text")
        XCTAssertNil(makeReference("missing", scope).value)
    }

    func testSetValueWritesThroughTheVendor() {
        let (scope, _) = makeScope()
        scope.setValue(123, forVariableNamed: "v")
        let ref = makeReference("v", scope)

        ref.value = 987 as NSNumber
        XCTAssertEqual(scope.value(forVariableName: "v") as? NSNumber, 987)

        ref.value = nil
        XCTAssertNil(scope.value(forVariableName: "v"))

        // Setting a variable that did not exist creates it.
        let other = makeReference("w", scope)
        other.value = "new" as NSString
        XCTAssertEqual(scope.value(forVariableName: "w") as? String, "new")
    }

    // MARK: - Change notification

    func testOnChangeBlockFiresOnlyForItsVariable() {
        let (scope, _) = makeScope()
        scope.setValue(1, forVariableNamed: "v")
        scope.setValue(1, forVariableNamed: "w")
        let ref = makeReference("v", scope)
        let counter = count(ref)

        scope.setValue(2, forVariableNamed: "w")
        XCTAssertEqual(counter.count, 0)

        scope.setValue(2, forVariableNamed: "v")
        XCTAssertEqual(counter.count, 1)
        XCTAssertEqual(ref.value as? NSNumber, 2)

        // Setting the value it already has is not a change.
        scope.setValue(2, forVariableNamed: "v")
        XCTAssertEqual(counter.count, 1)

        // The vendor calls valueDidChange, which runs the block.
        ref.valueDidChange()
        XCTAssertEqual(counter.count, 2)
    }

    func testRemoveAllLinksStopsNotifications() {
        let (scope, _) = makeScope()
        scope.setValue(1, forVariableNamed: "v")
        let ref = makeReference("v", scope)
        let counter = count(ref)

        ref.removeAllLinks()
        XCTAssertFalse(scope.variableNamed("v", isReferencedBy: ref))
        XCTAssertEqual(ref.description, expectedDescription(ref, path: "v", links: 0))

        scope.setValue(2, forVariableNamed: "v")
        XCTAssertEqual(counter.count, 0)
    }

    func testInvalidateRelinksAndNotifies() {
        let (scope, _) = makeScope()
        scope.setValue(1, forVariableNamed: "v")
        let ref = makeReference("v", scope)
        let counter = count(ref)

        ref.invalidate()
        XCTAssertEqual(counter.count, 1)
        XCTAssertEqual(ref.description, expectedDescription(ref, path: "v", links: 1))

        // The links made again still deliver changes, once each.
        scope.setValue(2, forVariableNamed: "v")
        XCTAssertEqual(counter.count, 2)
    }

    // MARK: - Paths

    func testPathThatDoesNotExistBindsWhenTheVariableIsSet() {
        let (scope, _) = makeScope()
        let ref = makeReference("missing", scope)
        let counter = count(ref)
        XCTAssertNil(ref.value)
        XCTAssertEqual(ref.description, expectedDescription(ref, path: "missing", links: 1))

        // The first value invalidates the reference, which links it to the
        // new variable and reports the change.
        scope.setValue(3, forVariableNamed: "missing")
        XCTAssertEqual(counter.count, 1)
        XCTAssertEqual(ref.value as? NSNumber, 3)
        XCTAssertEqual(ref.description, expectedDescription(ref, path: "missing", links: 1))

        scope.setValue(4, forVariableNamed: "missing")
        XCTAssertEqual(counter.count, 2)
        XCTAssertEqual(ref.value as? NSNumber, 4)
    }

    func testNestedPathFollowsAChangeOfTheIntermediateObject() {
        let (tabScope, _) = makeScope(context: .tab)
        let (session1Scope, session1) = makeScope()
        let (session2Scope, session2) = makeScope()
        session1Scope.setValue(1, forVariableNamed: "n")
        session2Scope.setValue(2, forVariableNamed: "n")
        tabScope.setValue(session1, forVariableNamed: "currentSession")

        let ref = makeReference("currentSession.n", tabScope)
        let counter = count(ref)
        XCTAssertEqual(ref.value as? NSNumber, 1)
        // One link to the tab's variables and one to the session's.
        XCTAssertEqual(ref.description, expectedDescription(ref, path: "currentSession.n", links: 2))

        session1Scope.setValue(5, forVariableNamed: "n")
        XCTAssertEqual(counter.count, 1)
        XCTAssertEqual(ref.value as? NSNumber, 5)

        tabScope.setValue(session2, forVariableNamed: "currentSession")
        XCTAssertEqual(counter.count, 2)
        XCTAssertEqual(ref.value as? NSNumber, 2)
        XCTAssertEqual(ref.description, expectedDescription(ref, path: "currentSession.n", links: 2))

        session2Scope.setValue(7, forVariableNamed: "n")
        XCTAssertEqual(counter.count, 3)

        // The session that is no longer current no longer notifies.
        session1Scope.setValue(9, forVariableNamed: "n")
        XCTAssertEqual(counter.count, 3)

        ref.value = 11 as NSNumber
        XCTAssertEqual(session2Scope.value(forVariableName: "n") as? NSNumber, 11)
        XCTAssertEqual(session1Scope.value(forVariableName: "n") as? NSNumber, 9)
    }

    // MARK: - Lifetime

    func testReleasedReferenceIsNotKeptAliveOrNotified() {
        let (scope, _) = makeScope()
        scope.setValue(1, forVariableNamed: "v")
        let counter = Counter()
        weak var weakRef: Reference?
        autoreleasepool {
            let ref = makeReference("v", scope)
            ref.onChangeBlock = { [counter] in
                counter.count += 1
            }
            weakRef = ref
        }
        XCTAssertNil(weakRef)

        scope.setValue(2, forVariableNamed: "v")
        XCTAssertEqual(counter.count, 0)
    }

    // MARK: - Key-value coding

    func testKeyValueCoding() {
        let (scope, _) = makeScope()
        scope.setValue(123, forVariableNamed: "v")
        let ref = makeReference("v", scope)

        XCTAssertEqual(ref.value(forKey: "path") as? String, "v")
        XCTAssertEqual(ref.value(forKey: "value") as? NSNumber, 123)
        XCTAssertEqual([ref].map(\.path), ["v"])

        ref.setValue(456 as NSNumber, forKey: "value")
        XCTAssertEqual(scope.value(forVariableName: "v") as? NSNumber, 456)
    }
}
