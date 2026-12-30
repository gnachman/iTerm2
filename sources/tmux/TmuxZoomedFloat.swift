//
//  TmuxZoomedFloat.swift
//  iTerm2SharedARC
//
//  tmux can zoom a floating pane. The visible layout then holds that pane alone at the window's
//  size, with no z-index, so it reads as a tiled pane. The tab has it as a float, so no tiled pane
//  is zoomed: the float covers the window in front of the tiled panes. This makes a tree for
//  placing floats from such a visible layout, by the full layout's tiled panes, with the zoomed
//  float behind the floats tmux shows in front of it.
//

import Foundation

@objc(iTermTmuxZoomedFloat)
final class TmuxZoomedFloat: NSObject {
    /// A tree for placing floats that shows the zoomed float at the window's size, or nil if the
    /// visible layout's one pane isn't a float in `parseTree`.
    @objc(placementTreeForVisibleParseTree:parseTree:)
    static func placementTree(visibleParseTree: NSDictionary?, parseTree: NSDictionary?) -> NSDictionary? {
        guard let visibleParseTree else {
            return nil
        }
        var leaves = [NSDictionary]()
        collectTiledLeaves(of: visibleParseTree, into: &leaves)
        guard leaves.count == 1, let zoomedPane = pane(of: leaves[0]) else {
            return nil
        }
        guard floats(of: parseTree).contains(where: { pane(of: $0) == zoomedPane }) else {
            return nil
        }
        // The full layout's tiled panes place the zoomed float's first cell over theirs, below
        // anything above their cells, such as their title bars.
        let result = NSMutableDictionary(dictionary: parseTree ?? visibleParseTree)
        // Back to front.
        result[kLayoutDictFloatingPanesKey] = [leaves[0]] + floats(of: visibleParseTree)
        return result
    }

    /// Like `placementTree(visibleParseTree:parseTree:)`, for a window being opened, which opens
    /// unzoomed: nil unless the window stays zoomed. The zoomed float's session is restored at its
    /// zoomed size then, and placing it by this tree keeps that size.
    @objc(placementTreeForOpeningWithVisibleParseTree:parseTree:)
    static func placementTreeForOpening(visibleParseTree: NSDictionary?, parseTree: NSDictionary?) -> NSDictionary? {
        guard let tree = placementTree(visibleParseTree: visibleParseTree, parseTree: parseTree),
              let leaf = floats(of: tree).first,
              let state = leaf[kLayoutDictStateKey as Any] as? NSDictionary,
              (state[kTmuxWindowOpenerStateZoomed as Any] as? NSNumber)?.boolValue == true else {
            return nil
        }
        return tree
    }

    /// The zoomed float's tmux pane in a tree from `placementTree(visibleParseTree:parseTree:)`.
    @objc(zoomedPaneInPlacementTree:)
    static func zoomedPane(placementTree: NSDictionary) -> Int32 {
        guard let leaf = floats(of: placementTree).first, let pane = pane(of: leaf) else {
            it_fatalError("Not a placement tree for a zoomed float: \(placementTree)")
        }
        return pane
    }

    /// The pane tmux has active among the floats of `tree`, from a JSON layout, or nil.
    @objc(activeFloatPaneInParseTree:)
    static func activeFloatPane(parseTree tree: NSDictionary?) -> NSNumber? {
        guard let leaf = floats(of: tree).first(where: { ($0[kLayoutDictActiveKey as Any] as? NSNumber)?.boolValue == true }),
              let pane = pane(of: leaf) else {
            return nil
        }
        return NSNumber(value: pane)
    }

    private static func collectTiledLeaves(of node: NSDictionary, into leaves: inout [NSDictionary]) {
        let type = (node[kLayoutDictNodeType as Any] as? NSNumber)?.intValue
        if type == LayoutNodeType.leafLayoutNode.rawValue {
            leaves.append(node)
            return
        }
        for child in node[kLayoutDictChildrenKey as Any] as? [NSDictionary] ?? [] {
            collectTiledLeaves(of: child, into: &leaves)
        }
    }

    private static func floats(of tree: NSDictionary?) -> [NSDictionary] {
        return tree?[kLayoutDictFloatingPanesKey as Any] as? [NSDictionary] ?? []
    }

    /// The v1 parser stores the pane as a number, and other code reads it with -intValue.
    private static func pane(of leaf: NSDictionary) -> Int32? {
        let value = leaf[kLayoutDictWindowPaneKey as Any]
        return (value as? NSNumber)?.int32Value ?? (value as? NSString)?.intValue
    }
}
