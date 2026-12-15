//
//  iTermShape.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/6/25.
//

import Foundation

enum Segment {
    var description: String {
        switch self {
            case .moveTo(let p):
            return "moveTo(\(p.x),\(p.y))"
        case .lineTo(let p):
            return "lineTo(\(p.x),\(p.y))"
        case .curveTo(destination: let d, control1: let c1, control2: let c2):
            return "curveTo(\(d.x),\(d.y); \(c1.x),\(c1.y); \(c2.x),\(c2.y))"
        }
    }

    case moveTo(NSPoint)
    case lineTo(NSPoint)
    case curveTo(destination: NSPoint, control1: NSPoint, control2: NSPoint)
}

// This is like NSBezierPath, but you can use it without crying. The CG APIs make it much easier to
// draw shapes with vertices where you'd expect them.
@objc(iTermShapeBuilder)
class ShapeBuilder: NSObject {
    private struct LineDash {
        var dashPattern: [CGFloat]
        var phase: CGFloat
    }
    private var segments = [Segment]()
    private var lineDash: LineDash?
    @objc var lineWidth = 1.0
    @objc var endcap = CGLineCap.square
    @objc var enableEndcap = true

    override var description: String {
        "lineWidth=\(lineWidth)\n" +
        segments.map { "  " + $0.description }.joined(separator: "\n")
    }

    @objc
    func moveTo(_ point: NSPoint) {
        segments.append(.moveTo(point))
    }

    @objc
    func lineTo(_ point: NSPoint) {
        segments.append(.lineTo(point))
    }

    @objc
    func curve(to destination: NSPoint, control1: NSPoint, control2: NSPoint) {
        segments.append(.curveTo(destination: destination, control1: control1, control2: control2))
    }

    @objc(setLineDash:count:phase:)
    func setLineDash(_ dashPattern: UnsafePointer<CGFloat>, count: Int, phase: CGFloat) {
        let buffer = UnsafeBufferPointer(start: dashPattern, count: count)
        lineDash = LineDash(dashPattern: Array(buffer), phase: phase)
    }

    @objc(addRect:)
    func add(rect: NSRect) {
        moveTo(rect.minXmaxY)
        lineTo(rect.maxXmaxY)
        lineTo(rect.maxXminY)
        lineTo(rect.minXminY)
        lineTo(rect.minXmaxY)
    }

    @objc
    func addPath(to ctx: CGContext) {
        guard !segments.isEmpty else {
            return
        }
        ctx.beginPath()
        for segment in segments {
            switch segment {
            case .moveTo(let p):
                ctx.move(to: p)
            case .lineTo(let p):
                ctx.addLine(to: p)
            case .curveTo(destination: let d, control1: let c1, control2: let c2):
                ctx.addCurve(to: d, control1: c1, control2: c2)
            }
        }
    }

    @objc(strokeInContext:color:)
    func stroke(in ctx: CGContext, color: CGColor) {
        // For axis-aligned lines, fill pixel-aligned rects instead of stroking to avoid
        // anti-aliased smearing across pixel boundaries.
        if let lineDash {
            if let line = singleHorizontalLine() {
                ctx.setFillColor(color)
                fillDashes(lineDash, along: line, in: ctx)
                return
            }
        } else if let rects = axisAlignedRects() {
            ctx.setFillColor(color)
            for rect in rects {
                ctx.fill(pixelAlignedRect(rect, in: ctx))
            }
            return
        }

        addPath(to: ctx)
        if let lineDash {
            ctx.setLineDash(phase: lineDash.phase, lengths: lineDash.dashPattern)
        }
        ctx.setStrokeColor(color)
        ctx.setLineWidth(lineWidth)
        if enableEndcap {
            ctx.setLineCap(endcap)
        }
        ctx.strokePath()
        if lineDash != nil {
            // Restore the solid pattern so we don't leak the dash into later
            // strokes on this shared context. Box-drawing glyphs stroke without
            // setting their own dash and would otherwise render dashed. See #12907.
            ctx.setLineDash(phase: 0, lengths: [])
        }
    }

    // If the path is one horizontal line without endcaps, returns the rect that stroking it
    // without dashes would fill.
    private func singleHorizontalLine() -> CGRect? {
        guard !enableEndcap,
              segments.count == 2,
              case .moveTo(let start) = segments[0],
              case .lineTo(let end) = segments[1],
              start.y == end.y else {
            return nil
        }
        return axisAlignedRects()?.first
    }

    private func fillDashes(_ lineDash: LineDash, along line: CGRect, in ctx: CGContext) {
        let pattern = lineDash.dashPattern
        let period = pattern.reduce(0, +)
        guard pattern.count == 2, period > 0 else {
            it_fatalError("Unsupported dash pattern \(pattern)")
        }
        let row = pixelAlignedRect(line, in: ctx)
        var dashes = [CGRect]()
        dashes.reserveCapacity(Int(line.width / period) + 2)
        var x = line.minX - lineDash.phase
        while x < line.maxX {
            let minX = max(x, line.minX)
            let maxX = min(x + pattern[0], line.maxX)
            x += period
            guard maxX > minX else {
                continue
            }
            let dash = CGRect(x: minX, y: line.minY, width: maxX - minX, height: line.height)
            let deviceDash = ctx.convertToDeviceSpace(dash)
            if round(deviceDash.minX) == round(deviceDash.maxX) {
                // Less than half a pixel of this dash is in the line.
                continue
            }
            let aligned = pixelAlignedRect(dash, in: ctx)
            dashes.append(CGRect(x: aligned.minX, y: row.minY, width: aligned.width, height: row.height))
        }
        // A clipping mask makes each call expensive, so fill them all at once.
        ctx.fill(dashes)
    }

    // Returns filled rects equivalent to stroking the path, or nil if any segment
    // is diagonal or curved.
    private func axisAlignedRects() -> [CGRect]? {
        var rects = [CGRect]()
        var currentPoint: NSPoint?
        let halfWidth = lineWidth / 2
        let capExtension = (enableEndcap && endcap == .square) ? halfWidth : 0

        for segment in segments {
            switch segment {
            case .moveTo(let p):
                currentPoint = p
            case .lineTo(let p):
                guard let start = currentPoint else { return nil }
                if start.x == p.x {
                    // Vertical line
                    let minY = min(start.y, p.y)
                    let maxY = max(start.y, p.y)
                    rects.append(CGRect(x: start.x - halfWidth,
                                        y: minY - capExtension,
                                        width: lineWidth,
                                        height: maxY - minY + 2 * capExtension))
                } else if start.y == p.y {
                    // Horizontal line
                    let minX = min(start.x, p.x)
                    let maxX = max(start.x, p.x)
                    rects.append(CGRect(x: minX - capExtension,
                                        y: start.y - halfWidth,
                                        width: maxX - minX + 2 * capExtension,
                                        height: lineWidth))
                } else {
                    // Diagonal — can't convert to a rect
                    return nil
                }
                currentPoint = p
            case .curveTo:
                return nil
            }
        }

        return rects.isEmpty ? nil : rects
    }

    // Snaps a rect to device-pixel boundaries, ensuring at least 1 device pixel
    // in each dimension.
    private func pixelAlignedRect(_ rect: CGRect, in ctx: CGContext) -> CGRect {
        let deviceRect = ctx.convertToDeviceSpace(rect)
        let x = round(deviceRect.origin.x)
        let y = round(deviceRect.origin.y)
        let maxX = round(deviceRect.maxX)
        let maxY = round(deviceRect.maxY)
        let aligned = CGRect(x: x, y: y,
                             width: max(1, maxX - x),
                             height: max(1, maxY - y))
        return ctx.convertToUserSpace(aligned)
    }
}

