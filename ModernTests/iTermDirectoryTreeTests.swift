//
//  iTermDirectoryTreeTests.swift
//  ModernTests
//
//  Characterization tests for iTermDirectoryTree, the tree of recently used
//  directories that the shell history controller keeps so that a directory
//  list can abbreviate a path component to its first character when no
//  other recorded component at the same place starts with that character.
//  The tree splits paths on "/" and drops empty components. It also splits
//  attributed paths for the directory list's display.
//
//  Everything goes through the Objective-C runtime: the class is found by
//  name, made with -init, and every member is sent by its selector, as the
//  shell history controller and the recent directory record reach them.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The tree's selectors, sent by name through AnyObject.
@objc private protocol DirectoryTreeSelectors {
    @objc(attributedComponentsInPath:)
    func attributedComponentsBySelector(path: NSAttributedString?) -> NSMutableArray?

    @objc(componentsInPath:)
    func componentsBySelector(path: NSString?) -> NSMutableArray?

    @objc(addPath:)
    func addPathBySelector(_ path: NSString?)

    @objc(removePath:)
    func removePathBySelector(_ path: NSString?)

    @objc(abbreviationSafeIndexesInPath:)
    func abbreviationSafeIndexesBySelector(path: NSString?) -> NSIndexSet
}

final class iTermDirectoryTreeTests: XCTestCase {
    private let unitClassName = "iTermDirectoryTree"

    private func treeClass() throws -> AnyClass {
        return try XCTUnwrap(NSClassFromString(unitClassName))
    }

    private func makeTree(_ paths: [String] = []) throws -> AnyObject {
        let cls = try XCTUnwrap(try treeClass() as? NSObject.Type)
        let tree: AnyObject = cls.init()
        for path in paths {
            tree.addPathBySelector?(path as NSString)
        }
        return tree
    }

    private func safeIndexes(_ tree: AnyObject, _ path: String?) throws -> [Int] {
        let indexes = try XCTUnwrap(tree.abbreviationSafeIndexesBySelector?(path: path as NSString?))
        return Array(indexes as IndexSet)
    }

    private func components(_ path: String?) throws -> NSMutableArray? {
        let cls: AnyObject = try treeClass()
        return cls.componentsBySelector?(path: path as NSString?) ?? nil
    }

    private func attributedComponents(_ path: NSAttributedString?) throws -> NSMutableArray? {
        let cls: AnyObject = try treeClass()
        return cls.attributedComponentsBySelector?(path: path) ?? nil
    }

    private func encoding(_ method: Method?) -> String? {
        guard let method, let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    // MARK: - The runtime interface

    func testClassAndSelectors() throws {
        let cls: AnyClass = try treeClass()
        XCTAssertTrue(cls.superclass() === NSObject.self)
        let expectedInstance = [
            "init": "@16@0:8",
            "addPath:": "v24@0:8@16",
            "removePath:": "v24@0:8@16",
            "abbreviationSafeIndexesInPath:": "@24@0:8@16",
        ]
        for (name, types) in expectedInstance {
            XCTAssertEqual(encoding(class_getInstanceMethod(cls, NSSelectorFromString(name))), types, name)
        }
        let expectedClass = [
            "attributedComponentsInPath:": "@24@0:8@16",
            "componentsInPath:": "@24@0:8@16",
        ]
        for (name, types) in expectedClass {
            XCTAssertEqual(encoding(class_getClassMethod(cls, NSSelectorFromString(name))), types, name)
        }
    }

    // MARK: - Splitting paths

    func testComponentsDropEmptyParts() throws {
        XCTAssertEqual(try components("/a//b/") as? [String], ["a", "b"])
        XCTAssertEqual(try components("a/b") as? [String], ["a", "b"])
        XCTAssertEqual(try components("") as? [String], [])
        XCTAssertEqual(try components("///") as? [String], [])
        XCTAssertNil(try components(nil))
    }

    // A "/" followed by a zero-width joiner forms one Swift Character, but
    // the split is by UTF-16 code units, so it still separates components.
    func testComponentsSplitAtASlashThatBeginsALargerCharacter() throws {
        let path = "/x/\u{200D}y"
        XCTAssertEqual(try components(path) as? [String], ["x", "\u{200D}y"])
        XCTAssertEqual(try attributedComponents(NSAttributedString(string: path))?.count, 2)
        XCTAssertEqual(try safeIndexes(try makeTree(), path), [0, 1])
    }

    func testAttributedComponentsDropEmptyPartsAndKeepAttributes() throws {
        let key = NSAttributedString.Key("iTermDirectoryTreeTests")
        let path = NSMutableAttributedString(string: "//usr/")
        path.append(NSAttributedString(string: "bin", attributes: [key: 7]))
        path.append(NSAttributedString(string: "//"))
        let result = try XCTUnwrap(try attributedComponents(path))
        result.add(NSAttributedString(string: "mutable"))
        let parts = try XCTUnwrap(result as? [NSAttributedString])
        XCTAssertEqual(parts.map(\.string), ["usr", "bin", "mutable"])
        XCTAssertEqual(parts[1].attribute(key, at: 0, effectiveRange: nil) as? Int, 7)
        XCTAssertNil(parts[0].attribute(key, at: 0, effectiveRange: nil))
    }

    func testAttributedComponentsOfEmptyAndNilPaths() throws {
        XCTAssertEqual(try attributedComponents(NSAttributedString(string: ""))?.count, 0)
        XCTAssertEqual(try attributedComponents(NSAttributedString(string: "/"))?.count, 0)
        XCTAssertNil(try attributedComponents(nil))
    }

    // MARK: - Abbreviation-safe indexes

    func testEveryComponentIsSafeInAnEmptyTree() throws {
        let tree = try makeTree()
        XCTAssertEqual(try safeIndexes(tree, "/a/b/c"), [0, 1, 2])
        XCTAssertEqual(try safeIndexes(tree, ""), [])
        XCTAssertEqual(try safeIndexes(tree, nil), [])
    }

    func testAComponentSharingItsFirstCharacterIsNotSafe() throws {
        let tree = try makeTree(["/abc/def", "/abd/xyz"])
        XCTAssertEqual(try safeIndexes(tree, "/abc/def"), [1])
        XCTAssertEqual(try safeIndexes(tree, "/abd/xyz"), [1])
        XCTAssertEqual(try safeIndexes(tree, "/b/abc"), [0, 1])
    }

    // Below a component the tree does not hold, there are no siblings, so
    // every later component is safe.
    func testComponentsBelowAnUnknownComponentAreSafe() throws {
        let tree = try makeTree(["/abc/def", "/abd/dog"])
        XCTAssertEqual(try safeIndexes(tree, "/zzz/def"), [0, 1])
        XCTAssertEqual(try safeIndexes(tree, "/abc/dog"), [1])
    }

    func testAddingAPathTwiceAddsNoSibling() throws {
        let tree = try makeTree(["/abc", "/abc", "abc/"])
        XCTAssertEqual(try safeIndexes(tree, "/abc"), [0])
        XCTAssertEqual(try safeIndexes(tree, "/axe"), [0])
    }

    func testEmptyAndNilPathsAddNothing() throws {
        let tree = try makeTree(["", "/", "//"])
        tree.addPathBySelector?(nil)
        tree.addPathBySelector?("/a1" as NSString)
        XCTAssertEqual(try safeIndexes(tree, "/a2"), [0])
    }

    // The first character compared is the first UTF-16 code unit, so two
    // components that start with different emoji sharing a high surrogate
    // count as starting with the same character.
    func testTheFirstCharacterIsAUTF16CodeUnit() throws {
        let tree = try makeTree(["/\u{1F389}a", "/\u{1F38A}b"])
        XCTAssertEqual(try safeIndexes(tree, "/\u{1F389}a"), [])
        let other = try makeTree(["/\u{1F389}a", "/\u{1F600}b"])
        XCTAssertEqual(try safeIndexes(other, "/\u{1F389}a"), [0])
    }

    // Components are dictionary keys compared as NSStrings, so a precomposed
    // and a decomposed accented letter are different components with
    // separate children.
    func testComponentsAreComparedByCodeUnits() throws {
        let tree = try makeTree(["/\u{E9}/xa", "/e\u{301}/xb"])
        XCTAssertTrue(try safeIndexes(tree, "/\u{E9}/xc").contains(1))
        XCTAssertTrue(try safeIndexes(tree, "/e\u{301}/xc").contains(1))
        let merged = try makeTree(["/\u{E9}/xa", "/\u{E9}/xb"])
        XCTAssertFalse(try safeIndexes(merged, "/\u{E9}/xc").contains(1))
    }

    // MARK: - Removing paths

    func testRemovingTheOnlyPathBelowAComponentRemovesTheComponent() throws {
        let tree = try makeTree(["/x/y"])
        tree.removePathBySelector?("/x/y" as NSString)
        tree.addPathBySelector?("/xa/q" as NSString)
        XCTAssertEqual(try safeIndexes(tree, "/xa/q"), [0, 1])
    }

    // Removal does not visit the node for the last component, so a path of
    // one component is never removed.
    func testRemovingAOneComponentPathLeavesIt() throws {
        let tree = try makeTree(["/x"])
        tree.removePathBySelector?("/x" as NSString)
        tree.addPathBySelector?("/xb" as NSString)
        XCTAssertEqual(try safeIndexes(tree, "/xb"), [])
    }

    // The last component's node is not visited, so it stays under a parent
    // that survives, beside a sibling that starts with the same character.
    func testRemovingLeavesTheLastComponentUnderASurvivingParent() throws {
        let tree = try makeTree(["/a/b", "/a/c", "/a/bq"])
        tree.removePathBySelector?("/a/b" as NSString)
        XCTAssertEqual(try safeIndexes(tree, "/a/bz"), [0])
    }

    func testRemovingEmptyAndNilPathsChangesNothing() throws {
        let tree = try makeTree(["/x/y"])
        tree.removePathBySelector?("" as NSString)
        tree.removePathBySelector?("///" as NSString)
        tree.removePathBySelector?(nil)
        tree.addPathBySelector?("/xa/q" as NSString)
        XCTAssertEqual(try safeIndexes(tree, "/xa/q"), [1])
    }
}
