//
//  DirectedGraphTests.swift
//  iTerm2
//
//  Ported from the legacy iTermDirectedGraphTest.m. Exercises cycle detection.
//

import XCTest
@testable import iTerm2SharedARC

final class DirectedGraphTests: XCTestCase {
    // The graph types its vertexes AnyObject, so the tests add NSString or NSNumber
    // vertexes explicitly.
    private func makeGraph() -> iTermDirectedGraph {  // SWIFT-MIGRATION-GENERIC: iTermDirectedGraph<AnyObject>
        return iTermDirectedGraph()  // SWIFT-MIGRATION-GENERIC: iTermDirectedGraph<AnyObject>
    }

    private func addEdge(_ graph: iTermDirectedGraph, from: String, to: String) {  // SWIFT-MIGRATION-GENERIC: iTermDirectedGraph<AnyObject>
        graph.addEdge(from: from as NSString, to: to as NSString)
    }

    private func addEdge(_ graph: iTermDirectedGraph, from: Int, to: Int) {  // SWIFT-MIGRATION-GENERIC: iTermDirectedGraph<AnyObject>
        graph.addEdge(from: NSNumber(value: from), to: NSNumber(value: to))
    }

    private func containsCycle(_ graph: iTermDirectedGraph) -> Bool {  // SWIFT-MIGRATION-GENERIC: iTermDirectedGraph<AnyObject>
        return iTermDirectedGraphCycleDetector(directedGraph: graph).containsCycle()
    }

    func testEmptyGraphHasNoCycle() {
        let graph = makeGraph()
        XCTAssertFalse(containsCycle(graph))
    }

    func testLinkedListHasNoCycle() {
        let graph = makeGraph()
        addEdge(graph, from: "a", to: "b")
        addEdge(graph, from: "b", to: "c")
        addEdge(graph, from: "c", to: "d")
        XCTAssertFalse(containsCycle(graph))
    }

    func testForestOfLinkedListsHasNoCycle() {
        let graph = makeGraph()
        addEdge(graph, from: "a", to: "b")
        addEdge(graph, from: "b", to: "c")
        addEdge(graph, from: "c", to: "d")

        addEdge(graph, from: "A", to: "B")
        addEdge(graph, from: "B", to: "C")
        addEdge(graph, from: "C", to: "D")
        XCTAssertFalse(containsCycle(graph))
    }

    func testRingHasCycle() {
        let graph = makeGraph()
        addEdge(graph, from: "a", to: "b")
        addEdge(graph, from: "b", to: "c")
        addEdge(graph, from: "c", to: "d")
        addEdge(graph, from: "d", to: "a")
        XCTAssertTrue(containsCycle(graph))
    }

    func testBigGraphWithCrossLinksHasCycle() {
        let graph = makeGraph()
        for i in 0..<1000 {
            addEdge(graph, from: i, to: i + 1)
        }
        for i in 2000..<3000 {
            addEdge(graph, from: i, to: i + 1)
        }
        // 0->1->...->500->501->...->600->601->...->700->701->...
        //          \                ^                |
        //           \                \_______________)______
        //            \                               |      \
        //             \                              V       \
        //              ->2500->2501->...->2600->...->2800->...->2900->...
        addEdge(graph, from: 500, to: 2500)
        addEdge(graph, from: 2900, to: 600)
        addEdge(graph, from: 700, to: 2800)

        XCTAssertTrue(containsCycle(graph))
    }

    func testEdgesAndVertexesAreRecorded() {
        let graph = makeGraph()
        addEdge(graph, from: "a", to: "b")
        addEdge(graph, from: "a", to: "c")

        let vertexes = Set(graph.vertexes.compactMap { $0 as? String })
        XCTAssertEqual(vertexes, Set(["a", "b", "c"]))

        let successorsOfA = Set((graph.edges["a"]?.allObjects ?? []).compactMap { $0 as? String })
        XCTAssertEqual(successorsOfA, Set(["b", "c"]))
        XCTAssertNil(graph.edges["b"])
    }

    func testNewGraphIsEmpty() {
        let graph = makeGraph()
        XCTAssertTrue(graph.vertexes.isEmpty)
        XCTAssertTrue(graph.edges.isEmpty)
    }

    func testDestinationOnlyVertexIsAVertexWithoutEdges() {
        let graph = makeGraph()
        addEdge(graph, from: "a", to: "b")
        XCTAssertEqual(Set(graph.vertexes.compactMap { $0 as? String }), Set(["a", "b"]))
        XCTAssertEqual(graph.edges.count, 1)
        XCTAssertNil(graph.edges["b"])
    }

    func testSuccessorsOfOneVertexAccumulateWithoutDuplicates() {
        let graph = makeGraph()
        addEdge(graph, from: "a", to: "b")
        addEdge(graph, from: "a", to: "c")
        addEdge(graph, from: "a", to: "b")
        let successors = graph.edges["a"]
        XCTAssertEqual(successors?.count, 2)
        XCTAssertEqual(Set((successors?.allObjects ?? []).compactMap { $0 as? String }), Set(["b", "c"]))
    }

    // Vertexes are compared with isEqual:, so two distinct but equal objects are one vertex.
    func testEqualObjectsAreOneVertex() {
        let graph = makeGraph()
        let first = NSMutableString(string: "a")
        let second = NSMutableString(string: "a")
        XCTAssertFalse(first === second)
        graph.addEdge(from: first, to: NSString(string: "b"))
        graph.addEdge(from: second, to: NSString(string: "c"))
        XCTAssertEqual(graph.vertexes.count, 3)
        XCTAssertEqual(graph.edges.count, 1)
    }

    // Swift sees the collections as bridged Swift values, typed as below.
    func testSwiftSeesBridgedCollectionTypes() {
        let graph = makeGraph()
        addEdge(graph, from: 1, to: 2)
        let vertexes: Set<AnyHashable> = graph.vertexes
        let edges: [AnyHashable: NSMutableSet] = graph.edges
        XCTAssertEqual(vertexes, Set([AnyHashable(NSNumber(value: 1)), AnyHashable(NSNumber(value: 2))]))
        XCTAssertEqual(edges[AnyHashable(NSNumber(value: 1))]?.allObjects as? [NSNumber], [NSNumber(value: 2)])
    }

    func testSelfLoopHasCycle() {
        let graph = makeGraph()
        addEdge(graph, from: "a", to: "a")
        XCTAssertTrue(containsCycle(graph))
    }

    func testDiamondHasNoCycle() {
        let graph = makeGraph()
        addEdge(graph, from: "a", to: "b")
        addEdge(graph, from: "a", to: "c")
        addEdge(graph, from: "b", to: "d")
        addEdge(graph, from: "c", to: "d")
        XCTAssertFalse(containsCycle(graph))
    }

    // The detector reads the graph each time it is asked, so an edge added after the detector
    // was made counts, and asking again gives the answer for the graph as it is then.
    func testDetectorReadsTheGraphAsItIsWhenAsked() {
        let graph = makeGraph()
        addEdge(graph, from: "a", to: "b")
        let detector = iTermDirectedGraphCycleDetector(directedGraph: graph)
        XCTAssertFalse(detector.containsCycle())
        addEdge(graph, from: "b", to: "a")
        XCTAssertTrue(detector.containsCycle())
        XCTAssertTrue(detector.containsCycle())
    }

    // The detector holds its graph strongly, so the graph outlives every other reference to it.
    func testDetectorKeepsItsGraphAlive() {
        weak var weakGraph: iTermDirectedGraph?  // SWIFT-MIGRATION-GENERIC: iTermDirectedGraph<AnyObject>
        var detector: iTermDirectedGraphCycleDetector?
        autoreleasepool {
            let graph = makeGraph()
            addEdge(graph, from: "a", to: "b")
            addEdge(graph, from: "b", to: "a")
            weakGraph = graph
            detector = iTermDirectedGraphCycleDetector(directedGraph: graph)
        }
        XCTAssertNotNil(weakGraph)
        XCTAssertEqual(detector?.containsCycle(), true)
        detector = nil
        XCTAssertNil(weakGraph)
    }
}
