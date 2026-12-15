//
//  iTermGraphTableTransformer.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/28/20.
//

import Foundation

// Converts the rows of the graph database's Node table into a tree of graph records.
//
// Each row is an array of seven items: key, identifier, parent row ID, row ID, data, generation,
// and whether the row's data is stored separately as large data. The root is the one row whose
// parent is 0 and whose key is empty.
@objc(iTermGraphTableTransformer)
class iTermGraphTableTransformer: NSObject {
    @objc let nodeRows: [Any]

    // The database that loaded the rows. Records whose data is stored as large data load it from
    // here when their pod is first read.
    private weak var database: iTermGraphDatabase?

    // The tree, once it has been built successfully. A failed attempt is not remembered, so each
    // read of `root` tries again.
    private var record: iTermEncoderGraphRecord?

    private var lastErrorStorage: NSError?

    // The error that made the most recent attempt to build the tree fail. A missing root is not
    // an error and leaves this unchanged.
    @objc var lastError: NSError? {
        lastErrorStorage
    }

    // The tree described by the rows, or nil if the rows are malformed or have no root.
    @objc var root: iTermEncoderGraphRecord? {
        if record == nil {
            record = transform()
        }
        return record
    }

    // `database` is used for lazy loading of large data.
    @objc(initWithNodeRows:database:)
    init(nodeRows: [Any], database: iTermGraphDatabase?) {
        self.nodeRows = nodeRows
        self.database = database
        super.init()
    }

    // Records made by a transformer without a database cannot load large data.
    @objc(initWithNodeRows:)
    convenience init(nodeRows: [Any]) {
        self.init(nodeRows: nodeRows, database: nil)
    }
}

private extension iTermGraphTableTransformer {
    // One row of the Node table, with the IDs of the rows whose parent it is.
    final class Node {
        let key: String
        let identifier: String
        let parent: NSNumber
        let rowid: NSNumber
        let data: NSData
        let generation: Int
        let hasLargeData: Bool
        var children = [NSNumber]()

        init(key: String,
             identifier: String,
             parent: NSNumber,
             rowid: NSNumber,
             data: NSData,
             generation: Int,
             hasLargeData: Bool) {
            self.key = key
            self.identifier = identifier
            self.parent = parent
            self.rowid = rowid
            self.data = data
            self.generation = generation
            self.hasLargeData = hasLargeData
        }
    }

    static let errorDomain = "com.iterm2.graph-transformer"

    func fail(_ description: String) {
        lastErrorStorage = NSError(domain: Self.errorDomain,
                                   code: 1,
                                   userInfo: [NSLocalizedDescriptionKey: description])
    }

    // Returns the nodes keyed by row ID, and the root's row ID if there is a root, or nil if a row
    // is malformed or there are two roots.
    //
    // The nodes are kept in an NSMutableDictionary because the order in which it enumerates its
    // keys decides the order of each node's children. A Swift dictionary orders its keys by a hash
    // seeded differently in each process.
    func makeNodes() -> (nodes: NSMutableDictionary, rootNodeID: NSNumber?)? {
        let nodes = NSMutableDictionary()
        var rootNodeID: NSNumber?
        for item in nodeRows {
            guard let row = item as? NSArray else {
                it_fatalError("A node row is not an array: \(type(of: item))")
            }
            if row.count != 7 {
                RLog("Wrong number of items in row: \(row)")
                let format = NSLocalizedString("GraphTableTransformer.WrongNumberOfItems",
                                               tableName: nil,
                                               bundle: .main,
                                               value: "Wrong number of items in row: %@",
                                               comment: "Error when a restored-state row has the wrong number of items. %@ is the row.")
                fail(String(format: format, row))
                return nil
            }
            guard let key = row[0] as? String,
                  let identifier = row[1] as? String,
                  let parent = row[2] as? NSNumber else {
                RLog("Bad row: \(row)")
                let format = NSLocalizedString("GraphTableTransformer.BadRow",
                                               tableName: nil,
                                               bundle: .main,
                                               value: "Bad row: %@",
                                               comment: "Error when a restored-state row is malformed. %@ is the row.")
                fail(String(format: format, row))
                return nil
            }
            guard let rowid = row[3] as? NSNumber else {
                it_fatalError("A node row has no row ID")
            }
            // A row whose data is stored as large data has no data here; its pod is loaded later.
            let data = row[4] as? NSData ?? NSData()
            let generation = (row[5] as? NSNumber)?.intValue ?? 0
            let hasLargeData = (row[6] as? NSNumber)?.boolValue ?? false

            if parent.intValue == 0 && key.isEmpty {
                if rootNodeID != nil {
                    RLog("Two roots found")
                    fail(NSLocalizedString("GraphTableTransformer.TwoRootsFound",
                                           tableName: nil,
                                           bundle: .main,
                                           value: "Two roots found",
                                           comment: "Error when the restored-state graph has two root nodes."))
                    return nil
                }
                rootNodeID = rowid
            }
            // A later row with the same row ID replaces an earlier one.
            nodes[rowid] = Node(key: key,
                                identifier: identifier,
                                parent: parent,
                                rowid: rowid,
                                data: data,
                                generation: generation,
                                hasLargeData: hasLargeData)
        }
        return (nodes, rootNodeID)
    }

    // Adds each node's row ID to its parent's children, in the order in which `nodes` enumerates
    // its keys. Returns false if a node other than the root names a parent that is not in
    // `nodes`.
    func attachChildrenToParents(_ nodes: NSMutableDictionary, ignoringRootRowID rootRowID: NSNumber) -> Bool {
        for case let (nodeID as NSNumber, node as Node) in nodes {
            if nodeID == rootRowID {
                continue
            }
            guard let parent = nodes[node.parent] as? Node else {
                RLog("Dangling parent pointer \(node.parent) from \(nodeID)")
                let format = NSLocalizedString("GraphTableTransformer.DanglingParentPointer",
                                               tableName: nil,
                                               bundle: .main,
                                               value: "Dangling parent pointer %1$@ from %2$@",
                                               comment: "Error when a restored-state node references a missing parent. First %@ is the parent id, second is the node id.")
                fail(String(format: format, node.parent, nodeID))
                return false
            }
            parent.children.append(nodeID)
        }
        return true
    }

    func transform() -> iTermEncoderGraphRecord? {
        guard let made = makeNodes() else {
            RLog("nodes: returned nil")
            return nil
        }
        let nodes = made.nodes
        guard let rootNodeID = made.rootNodeID else {
            RLog("No root found")
            return nil
        }
        if !attachChildrenToParents(nodes, ignoringRootRowID: rootNodeID) {
            RLog("Failed to attach children to parents")
            return nil
        }
        return makeGraphRecord(nodeID: rootNodeID, nodes: nodes)
    }

    func makeGraphRecord(nodeID: NSNumber, nodes: NSMutableDictionary) -> iTermEncoderGraphRecord {
        guard let node = nodes[nodeID] as? Node else {
            it_fatalError("No node for row ID \(nodeID)")
        }
        let childRecords = node.children.map { makeGraphRecord(nodeID: $0, nodes: nodes) }

        // The pod of a node with large data stays nil here and is loaded from the database when
        // it is first read.
        var pod: Any?
        if !node.hasLargeData {
            if node.data.length > 0 {
                // The object is passed on exactly as the unarchiver made it, so the record's pod
                // keeps the unarchived dictionary's key order. A failure leaves the pod nil.
                do {
                    pod = try node.data.it_unarchivedObjectOfBasicClasses()
                } catch {
                    DLog("Failed to unarchive data for node with key \(node.key) rowid \(node.rowid): \(error)")
                }
            } else {
                pod = NSDictionary()
            }
        }

        DLog("key=\(node.key) id=\(node.identifier) rowid=\(node.rowid) gen=\(node.generation) hasLarge=\(node.hasLargeData) children=\(node.children) pod=\((pod as? NSObject)?.tastefulDescription() ?? "nil")")

        return iTermEncoderGraphRecord.withPODs(pod,
                                                graphs: childRecords,
                                                generation: node.generation,
                                                key: node.key,
                                                identifier: node.identifier,
                                                rowid: node.rowid,
                                                hasLargeData: node.hasLargeData,
                                                database: database)
    }
}
