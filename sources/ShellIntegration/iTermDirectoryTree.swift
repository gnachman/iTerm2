//
//  iTermDirectoryTree.swift
//  iTerm2
//
//  Created by George Nachman on 10/11/15.
//
//

import Foundation

// A tree of recorded directory paths, one node per path component. It
// decides which components of a path can be abbreviated to their first
// UTF-16 code unit: those where at most one child at the same place in the
// tree starts with that unit, normally the component's own node. Paths are
// split on "/" and empty components are dropped.
@objc(iTermDirectoryTree)
class iTermDirectoryTree: NSObject {
    // The root has no component. Its children are the first components of
    // the recorded paths.
    private let root = iTermDirectoryTreeNode(component: nil)

    @objc override init() {
        super.init()
    }

    // Splits an attributed path on "/" and drops the empty components.
    // Returns nil for a nil path.
    @objc(attributedComponentsInPath:)
    class func attributedComponents(inPath path: NSAttributedString?) -> NSMutableArray? {
        guard let path else {
            return nil
        }
        let components = path.attributedComponents(separatedBy: "/").compactMap { $0 as? NSAttributedString }
        return NSMutableArray(array: components.filter { !$0.string.isEmpty })
    }

    // Splits a path on "/" and drops the empty components. Returns nil for a
    // nil path. The split is NSString's, by UTF-16 code units, as the
    // attributed split is: a Swift String would not split where "/" begins a
    // larger character, such as "/" followed by a zero-width joiner.
    @objc(componentsInPath:)
    private class func components(inPath path: String?) -> [String]? {
        guard let path else {
            return nil
        }
        return (path as NSString).components(separatedBy: "/").filter { !$0.isEmpty }
    }

    // Records a path: each node along it, and the root, counts one more
    // path, and missing nodes are created.
    @objc(addPath:)
    func addPath(_ path: String?) {
        guard let parts = iTermDirectoryTree.components(inPath: path), !parts.isEmpty else {
            return
        }
        var parent = root
        parent.count = it_add(parent.count, 1)
        for part in parts {
            let node: iTermDirectoryTreeNode
            if let existing = parent.children[part] as? iTermDirectoryTreeNode {
                node = existing
            } else {
                node = iTermDirectoryTreeNode.node(withComponent: part)
                parent.children[part] = node
            }
            node.count = it_add(node.count, 1)
            parent = node
        }
    }

    // Undoes a recorded path as -[iTermDirectoryTreeNode removePathWithParts:]
    // does, which leaves the node for the last component in place.
    @objc(removePath:)
    func removePath(_ path: String?) {
        guard let parts = iTermDirectoryTree.components(inPath: path), !parts.isEmpty else {
            return
        }
        root.removePath(withParts: parts)
    }

    // The indexes of the components of path that can be abbreviated: those
    // whose first UTF-16 code unit begins the component of at most one child
    // at the same place in the tree. Below a component the tree does not
    // hold there are no children, so every later component is safe.
    @objc(abbreviationSafeIndexesInPath:)
    func abbreviationSafeIndexes(inPath path: String?) -> IndexSet {
        let parts = iTermDirectoryTree.components(inPath: path) ?? []
        var node: iTermDirectoryTreeNode? = root
        var indexSet = IndexSet()
        for (i, part) in parts.enumerated() {
            // The prefix is the first UTF-16 code unit of the component, which
            // can be half of a surrogate pair. Bridging the substring to String
            // and back to NSString keeps that unpaired surrogate, so the node
            // compares the same code unit.
            let prefix = (part as NSString).substring(to: 1)
            if (node?.numberOfChildren(startingWith: prefix as NSString) ?? 0) <= 1 {
                indexSet.insert(i)
            }
            node = node?.children[part] as? iTermDirectoryTreeNode
        }
        return indexSet
    }
}
