//
//  iTermDirectedGraph.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 23/02/19.
//

import Foundation

// SWIFT-MIGRATION-GENERIC: iTermDirectedGraph<T>
// Swift cannot give Objective-C a generic class, so a vertex is typed AnyObject, and the
// collections of vertexes are typed with AnyHashable keys and elements. Once no Objective-C uses
// the class, it becomes generic again, with these members of its Objective-C declaration taking
// the type parameter T:
//   @interface iTermDirectedGraph<T> : NSObject
//   @property (nonatomic, readonly) NSSet<T> *vertexes;
//   @property (nonatomic, readonly) NSDictionary<T, NSMutableSet *> *edges;
//   - (void)addEdgeFrom:(T)fromVertex to:(T)toVertex;
//
// A directed graph whose vertexes are objects compared with -isEqual: and -hash. The graph has
// only the vertexes that some edge starts or ends at.
@objc(iTermDirectedGraph)
class iTermDirectedGraph: NSObject {
    // The vertexes and edges are kept in Foundation collections so that vertexes are compared
    // with -isEqual: exactly as the objects define it. A Swift collection would convert a string
    // or a number to a Swift value and compare it by Swift's rules instead.
    fileprivate let vertexStorage = NSMutableSet()

    // Maps each vertex that some edge starts at to the set of vertexes its edges end at.
    fileprivate let edgeStorage = NSMutableDictionary()

    // Every vertex of the graph. Each read gives a copy, so a later edge does not change it.
    @objc var vertexes: Set<AnyHashable> {
        // Every element is an object, and every object converts to AnyHashable, so this
        // conversion always succeeds.
        return (vertexStorage as? Set<AnyHashable>) ?? []
    }

    // Maps each vertex that some edge starts at to the vertexes its edges end at. A vertex with
    // no edge starting at it has no entry. The dictionary is a copy, but each set in it is the
    // graph's own and changes when an edge is added.
    @objc var edges: [AnyHashable: NSMutableSet] {
        // Every key is an object and every value is an NSMutableSet, so this conversion always
        // succeeds.
        return (edgeStorage as? [AnyHashable: NSMutableSet]) ?? [:]
    }

    // Adds both vertexes and an edge from the first to the second. Adding an edge that is
    // already present changes nothing.
    @objc(addEdgeFrom:to:)
    func addEdge(from fromVertex: AnyObject, to toVertex: AnyObject) {
        vertexStorage.add(fromVertex)
        vertexStorage.add(toVertex)
        edgeStorage.addObject(toVertex, toMutableSetWithKey: fromVertex)
    }
}

// Decides whether a directed graph contains a cycle. It holds its graph strongly and reads it
// afresh each time it is asked, so the answer reflects edges added since it was made.
@objc(iTermDirectedGraphCycleDetector)
class iTermDirectedGraphCycleDetector: NSObject {
    private let graph: iTermDirectedGraph

    // The vertexes no search has reached yet.
    private var unexploredVertexes = NSMutableSet()

    // The vertexes on the path from where the current search began to the vertex it is at now.
    // Reaching one of them again means the graph has a cycle.
    private var currentVertexes = NSMutableSet()

    @objc(initWithDirectedGraph:)
    init(directedGraph: iTermDirectedGraph) {
        graph = directedGraph
        super.init()
    }

    // Whether any vertex can reach itself by following edges.
    @objc func containsCycle() -> Bool {
        // The copy is mutable because searches remove from it each vertex they reach.
        unexploredVertexes = NSMutableSet(set: graph.vertexStorage)
        currentVertexes = NSMutableSet()

        while unexploredVertexes.count > 0 {
            if searchForCycleBeginningAnywhere() {
                return true
            }
            // A search that finds no cycle leaves the path it followed empty.
            it_assert(currentVertexes.count == 0, "Path not empty after a search with no cycle")
        }
        return false
    }

    // Searches for a cycle from any vertex no search has reached yet. The caller makes sure
    // that one exists.
    @objc private func searchForCycleBeginningAnywhere() -> Bool {
        guard let start = unexploredVertexes.anyObject() else {
            it_fatalError("No unexplored vertex to search from")
        }
        return search(from: start as AnyObject)
    }

    // Follows every edge from `current` depth first, and returns whether it reaches a vertex
    // that is already on the current path.
    @objc(searchFrom:)
    private func search(from current: AnyObject) -> Bool {
        if currentVertexes.contains(current) {
            return true
        }
        currentVertexes.add(current)
        unexploredVertexes.remove(current)
        if let children = graph.edgeStorage[current] as? NSMutableSet {
            for child in children {
                if search(from: child as AnyObject) {
                    return true
                }
            }
        }
        currentVertexes.remove(current)
        return false
    }
}

extension NSMutableDictionary {
    // Adds `object` to the mutable set stored under `key`, first storing a new empty set there
    // when the key has none.
    @objc(addObject:toMutableSetWithKey:)
    fileprivate func addObject(_ object: Any, toMutableSetWithKey key: Any) {
        let existing = self[key] as? NSMutableSet
        let set = existing ?? NSMutableSet()
        if existing == nil {
            self[key] = set
        }
        set.add(object)
    }
}
