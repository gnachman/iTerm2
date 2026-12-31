//
//  DirectedGraphTests.swift
//  iTerm2
//
//  Ported from the legacy iTermDirectedGraphTest.m. Exercises cycle detection.
//

import XCTest
@testable import iTerm2SharedARC

final class DirectedGraphTests: XCTestCase {
    private func containsCycle<T>(_ graph: iTermDirectedGraph<T>) -> Bool {
        return iTermDirectedGraphCycleDetector(directedGraph: graph).containsCycle()
    }

    func testEmptyGraphHasNoCycle() {
        let graph = iTermDirectedGraph<String>()
        XCTAssertFalse(containsCycle(graph))
    }

    func testLinkedListHasNoCycle() {
        let graph = iTermDirectedGraph<String>()
        graph.addEdge(from: "a", to: "b")
        graph.addEdge(from: "b", to: "c")
        graph.addEdge(from: "c", to: "d")
        XCTAssertFalse(containsCycle(graph))
    }

    func testForestOfLinkedListsHasNoCycle() {
        let graph = iTermDirectedGraph<String>()
        graph.addEdge(from: "a", to: "b")
        graph.addEdge(from: "b", to: "c")
        graph.addEdge(from: "c", to: "d")

        graph.addEdge(from: "A", to: "B")
        graph.addEdge(from: "B", to: "C")
        graph.addEdge(from: "C", to: "D")
        XCTAssertFalse(containsCycle(graph))
    }

    func testRingHasCycle() {
        let graph = iTermDirectedGraph<String>()
        graph.addEdge(from: "a", to: "b")
        graph.addEdge(from: "b", to: "c")
        graph.addEdge(from: "c", to: "d")
        graph.addEdge(from: "d", to: "a")
        XCTAssertTrue(containsCycle(graph))
    }

    func testBigGraphWithCrossLinksHasCycle() {
        let graph = iTermDirectedGraph<Int>()
        for i in 0..<1000 {
            graph.addEdge(from: i, to: i + 1)
        }
        for i in 2000..<3000 {
            graph.addEdge(from: i, to: i + 1)
        }
        // 0->1->...->500->501->...->600->601->...->700->701->...
        //          \                ^                |
        //           \                \_______________)______
        //            \                               |      \
        //             \                              V       \
        //              ->2500->2501->...->2600->...->2800->...->2900->...
        graph.addEdge(from: 500, to: 2500)
        graph.addEdge(from: 2900, to: 600)
        graph.addEdge(from: 700, to: 2800)

        XCTAssertTrue(containsCycle(graph))
    }

    func testEdgesAndVertexesAreRecorded() {
        let graph = iTermDirectedGraph<String>()
        graph.addEdge(from: "a", to: "b")
        graph.addEdge(from: "a", to: "c")

        XCTAssertEqual(graph.vertexes, ["a", "b", "c"])
        XCTAssertEqual(graph.edges["a"], ["b", "c"])
        XCTAssertNil(graph.edges["b"])
    }

    func testNewGraphIsEmpty() {
        let graph = iTermDirectedGraph<String>()
        XCTAssertTrue(graph.vertexes.isEmpty)
        XCTAssertTrue(graph.edges.isEmpty)
    }

    func testDestinationOnlyVertexIsAVertexWithoutEdges() {
        let graph = iTermDirectedGraph<String>()
        graph.addEdge(from: "a", to: "b")
        XCTAssertEqual(graph.vertexes, ["a", "b"])
        XCTAssertEqual(graph.edges.count, 1)
        XCTAssertNil(graph.edges["b"])
    }

    func testSuccessorsOfOneVertexAccumulateWithoutDuplicates() {
        let graph = iTermDirectedGraph<String>()
        graph.addEdge(from: "a", to: "b")
        graph.addEdge(from: "a", to: "c")
        graph.addEdge(from: "a", to: "b")
        XCTAssertEqual(graph.edges["a"], ["b", "c"])
    }

    // Vertexes that are objects are compared with isEqual:, so two distinct but equal objects
    // are one vertex.
    func testEqualObjectsAreOneVertex() {
        let graph = iTermDirectedGraph<NSString>()
        let first = NSMutableString(string: "a")
        let second = NSMutableString(string: "a")
        XCTAssertFalse(first === second)
        graph.addEdge(from: first, to: NSString(string: "b"))
        graph.addEdge(from: second, to: NSString(string: "c"))
        XCTAssertEqual(graph.vertexes.count, 3)
        XCTAssertEqual(graph.edges.count, 1)
    }

    func testSelfLoopHasCycle() {
        let graph = iTermDirectedGraph<String>()
        graph.addEdge(from: "a", to: "a")
        XCTAssertTrue(containsCycle(graph))
    }

    func testDiamondHasNoCycle() {
        let graph = iTermDirectedGraph<String>()
        graph.addEdge(from: "a", to: "b")
        graph.addEdge(from: "a", to: "c")
        graph.addEdge(from: "b", to: "d")
        graph.addEdge(from: "c", to: "d")
        XCTAssertFalse(containsCycle(graph))
    }

    // The detector reads the graph each time it is asked, so an edge added after the detector
    // was made counts, and asking again gives the answer for the graph as it is then.
    func testDetectorReadsTheGraphAsItIsWhenAsked() {
        let graph = iTermDirectedGraph<String>()
        graph.addEdge(from: "a", to: "b")
        let detector = iTermDirectedGraphCycleDetector(directedGraph: graph)
        XCTAssertFalse(detector.containsCycle())
        graph.addEdge(from: "b", to: "a")
        XCTAssertTrue(detector.containsCycle())
        XCTAssertTrue(detector.containsCycle())
    }

    // The detector holds its graph strongly, so the graph outlives every other reference to it.
    func testDetectorKeepsItsGraphAlive() {
        weak var weakGraph: iTermDirectedGraph<String>?
        var detector: iTermDirectedGraphCycleDetector<String>?
        autoreleasepool {
            let graph = iTermDirectedGraph<String>()
            graph.addEdge(from: "a", to: "b")
            graph.addEdge(from: "b", to: "a")
            weakGraph = graph
            detector = iTermDirectedGraphCycleDetector(directedGraph: graph)
        }
        XCTAssertNotNil(weakGraph)
        XCTAssertEqual(detector?.containsCycle(), true)
        detector = nil
        XCTAssertNil(weakGraph)
    }
}
