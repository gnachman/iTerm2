//
//  iTermTmuxLayoutBuilder.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/8/19.
//

// layout ::= checksum ',' info
// info ::= leaf-info | inner-info
// leaf-info ::= width 'x' height ',' xoff ',' yoff ',' 'wp-id'
// inner-info ::= width 'x' height ',' xoff ',' yoff childrenInfo
// childrenInfo ::= horizontal-childrenInfo | vertical-childrenInfo
// horizontal-childrenInfo ::= '[' siblings ']'
// vertical-childrenInfo ::= '{' siblings '}'
// siblings ::= info | info ',' siblings

import Foundation

// A node of the pane tree a layout string is built from. Only its two
// subclasses, a leaf for a pane and an interior node for a split, are made.
@objc(iTermTmuxLayoutBuilderNode)
class iTermTmuxLayoutBuilderNode: NSObject {
    @objc(size) fileprivate var size = VT100GridSize(width: 0, height: 0)
    @objc(offset) fileprivate var offset = VT100GridCoord(x: 0, y: 0)

    // The node's part of the layout string.
    @objc(info) fileprivate var info: String {
        doesNotRecognizeSelector(#selector(getter: iTermTmuxLayoutBuilderNode.info))
        return ""
    }

    // Computes the sizes and offsets of this node and its descendants.
    @objc(update) fileprivate func update() {
        doesNotRecognizeSelector(#selector(update))
    }

    // Recursively grows edge leaves by a row to account for pane-border-status.
    // onTopEdge and onBottomEdge say whether this node's top and bottom edges
    // are the window's.
    @objc(adjustForPaneBorderStatus:onTopEdge:onBottomEdge:)
    fileprivate func adjust(for status: iTermTmuxPaneBorderStatus,
                            onTopEdge: Bool,
                            onBottomEdge: Bool) {
        doesNotRecognizeSelector(#selector(adjust(for:onTopEdge:onBottomEdge:)))
    }
}

@objc(iTermTmuxLayoutBuilderLeafNode)
class iTermTmuxLayoutBuilderLeafNode: iTermTmuxLayoutBuilderNode {
    private let windowPane: Int32

    @objc(initWithSessionOfSize:windowPane:)
    init(sessionOf size: VT100GridSize, windowPane: Int32) {
        self.windowPane = windowPane
        super.init()
        self.size = size
    }

    @objc override convenience init() {
        self.init(sessionOf: VT100GridSize(width: 0, height: 0), windowPane: 0)
    }

    // leaf-info ::= width 'x' height ',' xoff ',' yoff ',' 'wp-id'
    @objc(info) fileprivate override var info: String {
        return "\(size.width)x\(size.height),\(offset.x),\(offset.y),\(windowPane)"
    }

    @objc(update) fileprivate override func update() {
    }

    @objc(adjustForPaneBorderStatus:onTopEdge:onBottomEdge:)
    fileprivate override func adjust(for status: iTermTmuxPaneBorderStatus,
                                     onTopEdge: Bool,
                                     onBottomEdge: Bool) {
        if status == .top && onTopEdge {
            size.height = it_add(size.height, 1)
        } else if status == .bottom && onBottomEdge {
            size.height = it_add(size.height, 1)
        }
    }
}

@objc(iTermTmuxLayoutBuilderInteriorNode)
class iTermTmuxLayoutBuilderInteriorNode: iTermTmuxLayoutBuilderNode {
    private let verticalDividers: Bool
    private var children = [iTermTmuxLayoutBuilderNode]()

    @objc(initWithVerticalDividers:)
    init(verticalDividers: Bool) {
        self.verticalDividers = verticalDividers
        super.init()
    }

    @objc(addNode:)
    func add(_ node: iTermTmuxLayoutBuilderNode) {
        children.append(node)
    }

    // inner-info ::= width 'x' height ',' xoff ',' yoff childrenInfo
    @objc(info) fileprivate override var info: String {
        return "\(size.width)x\(size.height),\(offset.x),\(offset.y)\(childrenInfo())"
    }

    // childrenInfo ::= horizontal-childrenInfo | vertical-childrenInfo
    // horizontal-childrenInfo ::= '[' siblings ']'
    // vertical-childrenInfo ::= '{' siblings '}'
    @objc(childrenInfo) private func childrenInfo() -> String {
        if verticalDividers {
            return "{\(siblings())}"
        }
        return "[\(siblings())]"
    }

    // siblings ::= info | info ',' siblings
    @objc(siblings) private func siblings() -> String {
        return children.map { $0.info }.joined(separator: ",")
    }

    @objc(updateChildren) private func updateChildren() {
        for child in children {
            child.update()
        }
    }

    @objc(updateOffsets) private func updateOffsets() {
        var offset = self.offset
        for child in children {
            child.offset = offset
            if let interior = child as? iTermTmuxLayoutBuilderInteriorNode {
                // The child placed its children before its own offset was known.
                interior.updateOffsets()
            }
            if verticalDividers {
                offset.x = it_add(offset.x, it_add(child.size.width, 1))
            } else {
                offset.y = it_add(offset.y, it_add(child.size.height, 1))
            }
        }
    }

    @objc(updateSize) private func updateSize() {
        var size = VT100GridSize(width: 0, height: 0)
        let first = children.first
        for child in children {
            // A divider precedes every child but the first. The test is by
            // identity, so if the first child is added again later, that later
            // occurrence adds no divider.
            let followsDivider = child !== first
            if verticalDividers {
                size.width = it_add(size.width, child.size.width)
                size.height = max(size.height, child.size.height)
                if followsDivider {
                    size.width = it_add(size.width, 1)
                }
            } else {
                size.width = max(size.width, child.size.width)
                size.height = it_add(size.height, child.size.height)
                if followsDivider {
                    size.height = it_add(size.height, 1)
                }
            }
        }
        self.size = size
    }

    @objc(update) fileprivate override func update() {
        updateChildren()
        updateOffsets()
        updateSize()
    }

    @objc(adjustForPaneBorderStatus:onTopEdge:onBottomEdge:)
    fileprivate override func adjust(for status: iTermTmuxPaneBorderStatus,
                                     onTopEdge: Bool,
                                     onBottomEdge: Bool) {
        for (i, child) in children.enumerated() {
            var childTopEdge = onTopEdge
            var childBottomEdge = onBottomEdge
            if !verticalDividers {
                // Stacked panes: only the first child touches the top edge and only
                // the last child touches the bottom edge. Side-by-side children
                // (vertical dividers) all inherit the parent's edges.
                childTopEdge = onTopEdge && i == 0
                childBottomEdge = onBottomEdge && i == children.count - 1
            }
            child.adjust(for: status, onTopEdge: childTopEdge, onBottomEdge: childBottomEdge)
        }
    }
}

// Builds the layout string and client size that tmux's select-layout and
// refresh-client expect for a tree of panes. With a nil root, clientSize is
// zero and asking for layoutString is a fatal error.
@objc(iTermTmuxLayoutBuilder)
class iTermTmuxLayoutBuilder: NSObject {
    private let root: iTermTmuxLayoutBuilderNode?

    @objc(initWithRootNode:)
    init(rootNode node: iTermTmuxLayoutBuilderNode?) {
        root = node
        super.init()
    }

    @objc override convenience init() {
        self.init(rootNode: nil)
    }

    // Grows the leaves on the affected window edge by one row so the layout and
    // clientSize reported to tmux include the row tmux reserves for
    // pane-border-status. This is the inverse of the inbound correction in
    // -[TmuxLayoutParser parseTree:adjustedForPaneBorderStatus:] and keeps iTerm2
    // from shrinking the window a row at a time (issue 12925). No-op when off.
    @objc(adjustForPaneBorderStatus:)
    func adjust(for status: iTermTmuxPaneBorderStatus) {
        if status == .off {
            return
        }
        root?.adjust(for: status, onTopEdge: true, onBottomEdge: true)
    }

    @objc var layoutString: String {
        root?.update()
        guard let info = info() else {
            it_fatalError("A layout string needs a root node")
        }
        return "\(checksum(forLayout: info)),\(info)"
    }

    @objc var clientSize: VT100GridSize {
        root?.update()
        return root?.size ?? VT100GridSize(width: 0, height: 0)
    }

    // info ::= leaf-info | inner-info
    @objc(info) private func info() -> String? {
        return root?.info
    }

    // tmux's layout checksum: rotate the 16-bit sum right by one bit, then add
    // the next byte of the UTF-8 encoding as a signed char. The sum wraps by
    // design.
    @objc(checksumForLayout:) private func checksum(forLayout layoutString: String) -> String {
        var csum: UInt16 = 0
        for byte in layoutString.utf8 {
            csum = (csum >> 1) &+ ((csum & 1) << 15)
            csum = csum &+ UInt16(truncatingIfNeeded: Int8(bitPattern: byte))
        }
        return String(format: "%04hx", csum)
    }
}
