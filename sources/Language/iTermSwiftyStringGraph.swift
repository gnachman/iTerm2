//
//  iTermSwiftyStringGraph.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 23/02/19.
//

import Foundation

/// The dependencies between variables whose values are computed from interpolated strings, such
/// as a session's auto name and badge, a tab's title and a window's title, used to find out
/// whether those strings depend on each other in a cycle.
///
/// A vertex is an `iTermVariableDesignator`: the frame of variables that holds a variable and the
/// variable's name within that frame. The same variable reached through two scopes is therefore
/// one vertex. An edge runs from a variable to a variable whose value is computed from it.
@objc(iTermSwiftyStringGraph)
class iTermSwiftyStringGraph: NSObject {
    /// The graph's vertexes are the designators of the variables, typed `AnyObject` by the graph.
    private let graph: iTermDirectedGraph =  // SWIFT-MIGRATION-GENERIC: iTermDirectedGraph<iTermVariableDesignator>
        iTermDirectedGraph()  // SWIFT-MIGRATION-GENERIC: iTermDirectedGraph<iTermVariableDesignator>

    /// Nothing assigns this property, so it is always nil.
    @objc let scope: iTermVariableScope? = nil

    /// Adds the edges that the value of `swiftyString`, stored at `evaluationPath`, depends on.
    ///
    /// When `formatPath` is given, the variable that holds the string's format is an input, and
    /// both paths are looked up in `scope`. Each variable the string refers to is an input too; a
    /// reference is looked up in the string's own scope and the evaluation path in `scope`. When
    /// the string is nil, only the format edge is added. When the scope is nil, no path can be
    /// looked up, so no edge is added at all.
    @objc(addSwiftyString:withFormatPath:evaluationPath:scope:)
    func add(_ swiftyString: iTermSwiftyString?,
             withFormatPath formatPath: String?,
             evaluationPath: String,
             scope: iTermVariableScope?) {
        if let formatPath {
            addEdge(from: scope?.designator(forPath: formatPath),
                    to: scope?.designator(forPath: evaluationPath))
        }
        guard let swiftyString else {
            return
        }
        for ref in swiftyString.refs {
            addEdge(from: swiftyString.scope?.designator(forPath: ref.path),
                    to: scope?.designator(forPath: evaluationPath))
        }
    }

    /// Whether any variable depends, directly or through others, on itself. Each call examines
    /// the graph as it is now.
    @objc func containsCycle() -> Bool {
        return iTermDirectedGraphCycleDetector(directedGraph: graph).containsCycle()
    }

    /// Adds an edge from the variable at `fromPath` to the variable at `toPath`, both looked up
    /// in `scope`.
    @objc(addEdgeFromPath:toPath:scope:)
    func addEdge(fromPath: String, toPath: String, scope: iTermVariableScope?) {
        addEdge(from: scope?.designator(forPath: fromPath),
                to: scope?.designator(forPath: toPath))
    }

    /// Adds an edge between two variables, or nothing when either could not be designated.
    private func addEdge(from source: iTermVariableDesignator?, to dest: iTermVariableDesignator?) {
        guard let source, let dest else {
            return
        }
        graph.addEdge(from: source, to: dest)
    }
}
