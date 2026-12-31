//
//  iTermDirectedGraph.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 23/02/19.
//

import Foundation

// A directed graph whose vertexes are compared with their Hashable conformance. For a vertex that
// is an NSObject, that is its -isEqual: and -hash. The graph has only the vertexes that some edge
// starts or ends at.
final class iTermDirectedGraph<T: Hashable> {
    // Every vertex of the graph.
    private(set) var vertexes = Set<T>()

    // Maps each vertex that some edge starts at to the set of vertexes its edges end at. A vertex
    // with no edge starting at it has no entry.
    private(set) var edges = [T: Set<T>]()

    // Adds both vertexes and an edge from the first to the second. Adding an edge that is already
    // present changes nothing.
    func addEdge(from fromVertex: T, to toVertex: T) {
        vertexes.insert(fromVertex)
        vertexes.insert(toVertex)
        edges[fromVertex, default: []].insert(toVertex)
    }
}

// Decides whether a directed graph contains a cycle. It holds its graph strongly and reads it
// afresh each time it is asked, so the answer reflects edges added since it was made.
final class iTermDirectedGraphCycleDetector<T: Hashable> {
    private let graph: iTermDirectedGraph<T>

    // The vertexes no search has reached yet.
    private var unexploredVertexes = Set<T>()

    // The vertexes on the path from where the current search began to the vertex it is at now.
    // Reaching one of them again means the graph has a cycle.
    private var currentVertexes = Set<T>()

    init(directedGraph: iTermDirectedGraph<T>) {
        graph = directedGraph
    }

    // Whether any vertex can reach itself by following edges.
    func containsCycle() -> Bool {
        // Searches remove from this copy each vertex they reach.
        unexploredVertexes = graph.vertexes
        currentVertexes = []

        while !unexploredVertexes.isEmpty {
            if searchForCycleBeginningAnywhere() {
                return true
            }
            // A search that finds no cycle leaves the path it followed empty.
            it_assert(currentVertexes.isEmpty, "Path not empty after a search with no cycle")
        }
        return false
    }

    // Searches for a cycle from any vertex no search has reached yet. The caller makes sure that
    // one exists.
    private func searchForCycleBeginningAnywhere() -> Bool {
        guard let start = unexploredVertexes.first else {
            it_fatalError("No unexplored vertex to search from")
        }
        return search(from: start)
    }

    // Follows every edge from `current` depth first, and returns whether it reaches a vertex that
    // is already on the current path. The recursion is as deep as the longest path it follows.
    private func search(from current: T) -> Bool {
        if currentVertexes.contains(current) {
            return true
        }
        currentVertexes.insert(current)
        unexploredVertexes.remove(current)
        for child in graph.edges[current] ?? [] {
            if search(from: child) {
                return true
            }
        }
        currentVertexes.remove(current)
        return false
    }
}
