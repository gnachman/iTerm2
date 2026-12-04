//
//  EmbeddedPanelLayout.swift
//  iTerm2
//
//  Lays out a classic list-and-detail panel (made for a sheet) moved into a page of the new
//  Settings window: the list across the top with its controls just under it, a divider, and the
//  selected item's detail below. The sheet showed the list beside the detail, which a page is
//  too narrow for.
//

import AppKit

final class EmbeddedPanelLayout {
    /// From the section's edges to the list's, as in the classic panel.
    static let margin: CGFloat = 20
    private static let barGap: CGFloat = 8
    private static let separatorGap: CGFloat = 12

    private let list: NSView
    private let listHeight: CGFloat
    private let detail: NSView
    /// The detail's height: the panel's at first; a panel whose detail grows and shrinks with
    /// what it shows can change it (and then the host's height).
    var detailHeight: CGFloat
    /// The detail's own margin before its content, which lines up with the list.
    private let detailInset: CGFloat
    private let separator = NSBox()
    /// The list's controls (add, remove and so on) at their places in the panel.
    private let bar: [(view: NSView, frame: NSRect)]
    private let barBounds: NSRect
    private let originalListMinX: CGFloat

    /// `bar` is the visible controls that go under the list; the panel's other views should be
    /// hidden already. The list and detail move into `content` if they're elsewhere in it.
    init(content: NSView, list: NSView, listHeight: CGFloat, detail: NSView, detailInset: CGFloat, bar: [NSView]) {
        self.list = list
        self.listHeight = listHeight
        self.detail = detail
        self.detailHeight = detail.frame.height
        self.detailInset = detailInset
        originalListMinX = list.convert(list.bounds, to: content).minX
        for view in [list, detail] where view.superview !== content {
            view.removeFromSuperview()
            content.addSubview(view)
        }
        // Placed by frame: out of the panel's split view, nothing constrains them.
        for view in [list, detail] {
            view.translatesAutoresizingMaskIntoConstraints = true
            view.autoresizingMask = []
        }
        self.bar = bar.map { ($0, $0.frame) }
        barBounds = bar.map(\.frame).reduce(NSRect.null) { $0.union($1) }
        separator.boxType = .separator
        content.addSubview(separator)
    }

    /// The height of everything.
    var height: CGFloat {
        listHeight + Self.barGap + barBounds.height + 2 * Self.separatorGap + 1 + detailHeight
    }

    /// Places everything in `host`, whose bounds the panel's content fills.
    func layout(in host: NSView) {
        let width = host.bounds.width
        let height = host.bounds.height
        // The page's section box: the list keeps the classic margin from its edges.
        var box = host.superview
        while let candidate = box, !(candidate is NSBox) {
            box = candidate.superview
        }
        var listX: CGFloat = 0
        var listWidth = width
        if let box {
            let leftInBox = host.convert(NSPoint.zero, to: box).x
            listX = Self.margin - leftInBox
            listWidth = box.bounds.width - 2 * Self.margin
        }
        list.frame = NSRect(x: listX, y: height - listHeight, width: listWidth, height: listHeight)

        // The controls, just under the list. Those kept at the panel's right go at the list's.
        let dy = list.frame.minY - Self.barGap - barBounds.maxY
        let dx = listX - originalListMinX
        let trailing = bar.filter { $0.view.autoresizingMask.contains(.minXMargin) }
        let trailingMaxX = trailing.map(\.frame.maxX).max() ?? 0
        for (view, frame) in bar {
            let shift = view.autoresizingMask.contains(.minXMargin) ? listX + listWidth - trailingMaxX : dx
            view.frame = frame.offsetBy(dx: shift, dy: dy)
        }

        let separatorY = barBounds.minY + dy - Self.separatorGap
        separator.frame = NSRect(x: listX, y: separatorY, width: listWidth, height: 1)
        detail.frame = NSRect(x: listX - detailInset,
                              y: 0,
                              width: listWidth + 2 * detailInset,
                              height: max(0, separatorY - Self.separatorGap))
    }
}
