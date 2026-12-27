//
//  TmuxZoomedFloatPlacementTests.swift
//  ModernTests
//
//  Layouts captured from tmux next-3.9 (with tmux PR 5668, zoomed and floating panes) for a
//  control client that opted in with `refresh-client -f new-layouts`: two tiled panes %0 and %1 and
//  floats.
//

import XCTest
@testable import iTerm2SharedARC

final class TmuxZoomedFloatPlacementTests: XCTestCase {
    private var parser: TmuxLayoutParser { TmuxLayoutParser.sharedInstance() }

    /// resize-pane -Z -t %0.
    private let tileZoomed = #"{"V":2,"L":{"t":"h","w":120,"h":40,"x":0,"y":0,"c":[{"t":"p","w":60,"h":40,"x":0,"y":0,"a":true,"i":0,"Z":0,"o":1,"I":"%0"},{"t":"p","w":59,"h":40,"x":61,"y":0,"l":1,"i":1,"I":"%1"},{"t":"p","w":28,"h":8,"x":11,"y":6,"l":0,"i":2,"z":0,"I":"%2"}]}}"#
    private let tileZoomedVisible = #"{"V":2,"L":{"t":"p","w":120,"h":40,"x":0,"y":0,"a":true,"i":0,"Z":0,"o":1,"I":"%0"}}"#

    /// resize-pane -Z -t %2, then select-pane -t %3, where %3 was made with new-pane -A to stay
    /// in front. tmux raises the zoomed float, but keeps %3 in front of it.
    private let floatZoomed = #"{"V":2,"L":{"t":"h","w":120,"h":40,"x":0,"y":0,"c":[{"t":"p","w":60,"h":40,"x":0,"y":0,"l":1,"i":0,"I":"%0"},{"t":"p","w":28,"h":8,"x":41,"y":9,"a":true,"i":3,"z":0,"I":"%3"},{"t":"p","w":28,"h":8,"x":11,"y":6,"l":0,"i":2,"z":1,"Z":1,"o":0,"I":"%2"},{"t":"p","w":59,"h":40,"x":61,"y":0,"l":2,"i":1,"I":"%1"}]}}"#
    private let floatZoomedVisible = #"{"V":2,"L":{"t":"v","w":120,"h":40,"x":0,"y":0,"c":[{"t":"p","w":120,"h":40,"x":0,"y":0,"l":0,"i":2,"Z":1,"o":0,"I":"%2"},{"t":"p","w":28,"h":8,"x":41,"y":9,"a":true,"i":3,"z":0,"I":"%3"}]}}"#

    private func tree(_ layout: String) -> NSMutableDictionary {
        guard let tree = parser.parsedLayout(from: layout) else {
            XCTFail("Did not parse \(layout)")
            return NSMutableDictionary()
        }
        return tree
    }

    private func children(_ node: NSDictionary) -> [NSDictionary] {
        return node[kLayoutDictChildrenKey as Any] as? [NSDictionary] ?? []
    }

    private func panes(_ nodes: Any?) -> [Int32] {
        return (nodes as? [NSDictionary] ?? []).compactMap { ($0[kLayoutDictWindowPaneKey as Any] as? NSNumber)?.int32Value }
    }

    func testZoomedTiledPaneIsNotAZoomedFloat() {
        XCTAssertNil(TmuxZoomedFloat.placementTree(visibleParseTree: tree(tileZoomedVisible),
                                                   parseTree: tree(tileZoomed)))
    }

    func testNothingZoomedWithoutAVisibleLayout() {
        XCTAssertNil(TmuxZoomedFloat.placementTree(visibleParseTree: nil, parseTree: tree(floatZoomed)))
    }

    func testZoomedFloatIsPlacedBehindTheFloatsOverIt() {
        guard let placement = TmuxZoomedFloat.placementTree(visibleParseTree: tree(floatZoomedVisible),
                                                            parseTree: tree(floatZoomed)) else {
            XCTFail("The zoomed float was not found")
            return
        }
        XCTAssertEqual(panes(placement[kLayoutDictFloatingPanesKey as Any]), [2, 3], "back to front")
        let tiled = children(placement)
        XCTAssertEqual(tiled.count, 2, "the full layout's tiled panes, to place it by")
        XCTAssertEqual(tiled.map { ($0[kLayoutDictWindowPaneKey as Any] as? NSNumber)?.int32Value }, [0, 1])
        let zoomed = (placement[kLayoutDictFloatingPanesKey as Any] as? [NSDictionary])?.first
        XCTAssertEqual((zoomed?[kLayoutDictWidthKey as Any] as? NSString)?.intValue, 120)
        XCTAssertEqual((zoomed?[kLayoutDictHeightKey as Any] as? NSString)?.intValue, 40)
        XCTAssertEqual((zoomed?[kLayoutDictXOffsetKey as Any] as? NSString)?.intValue, 0)
        XCTAssertEqual((zoomed?[kLayoutDictYOffsetKey as Any] as? NSString)?.intValue, 0)
    }
}
