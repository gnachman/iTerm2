//
//  SplitSelectionView.swift
//  iTerm2
//
//  Created by George Nachman on 8/26/11.
//

import AppKit

/// The overlay drawn over a session while the user picks a pane: the destination of Move Pane,
/// the pane to swap with, or a pane for the session picker. It exists only while that choice is
/// being made. In the move modes it highlights the half of the pane nearest the pointer, in the
/// other modes the whole pane, and a click tells its delegate the session and the chosen half.
@objc(SplitSelectionView)
class SplitSelectionView: NSView {
    private var modeStorage = SplitSelectionViewMode.sourceMove

    /// The half the pointer chose, or no half.
    private var currentHalf = SplitSessionHalf.noHalf

    /// Covers the whole view. A view made with init(frame:) has none, and none is added later.
    private var trackingArea: NSTrackingArea?

    /// Held strongly: the view keeps its delegate alive for as long as it exists.
    private var delegate: SplitSelectionViewDelegate?

    /// The session the view is drawn over, which is reported to the delegate on a click.
    private weak var session: PTYSession?

    /// What the view is for, which decides what it draws and whether it chooses halves.
    @objc var mode: SplitSelectionViewMode {
        modeStorage
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        modeStorage = .targetMove
        alphaValue = 0.9
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    /// `frame` is the frame of the view in its superview, normally the session view's bounds.
    /// `session` is the session the view is drawn over. The delegate is told when the user
    /// clicks.
    @objc(initWithMode:withFrame:session:delegate:)
    convenience init(mode: SplitSelectionViewMode,
                     withFrame frame: NSRect,
                     session: PTYSession?,
                     delegate: SplitSelectionViewDelegate?) {
        self.init(frame: frame)
        modeStorage = mode
        self.session = session
        self.delegate = delegate
        createTrackingArea()
    }

    @objc(_createTrackingArea)
    private func createTrackingArea() {
        let area = NSTrackingArea(rect: NSRect(origin: .zero, size: frame.size),
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp],
                                  owner: self,
                                  userInfo: nil)
        trackingArea = area
        addTrackingArea(area)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let trackingArea {
            removeTrackingArea(trackingArea)
            self.trackingArea = nil
            createTrackingArea()
        }
    }

    // MARK: - Drawing

    /// Draws the message in white with a black shadow, centered, with its baseline two thirds of
    /// the way up `frame`. The font starts at 24 points and shrinks until the text fits inside
    /// `frame`, but never below 7 points.
    @objc(_showMessage:inRect:)
    private func showMessage(_ message: String, in frame: NSRect) {
        NSColor.white.set()
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.setParagraphStyle(.default)
        paragraphStyle.alignment = .center

        var fontSize: CGFloat = 25
        var attributedString: NSAttributedString
        var rect: NSRect
        repeat {
            fontSize -= 1
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize),
                .foregroundColor: NSColor.white,
                .paragraphStyle: paragraphStyle
            ]
            attributedString = NSAttributedString(string: message, attributes: attributes)
            rect = NSRect(x: frame.origin.x,
                          y: frame.origin.y + frame.size.height * 2.0 / 3.0,
                          width: frame.size.width,
                          height: attributedString.size().height)
            if fontSize < 8 {
                break
            }
        } while attributedString.size().width > frame.size.width ||
                attributedString.size().height > frame.size.height ||
                rect.size.height + rect.origin.y > frame.origin.y + frame.size.height

        let shadow = NSShadow()
        shadow.shadowOffset = .zero
        shadow.shadowBlurRadius = 4
        shadow.shadowColor = .black
        shadow.set()
        attributedString.draw(with: rect, options: [])
    }

    override func draw(_ dirtyRect: NSRect) {
        // NSIntersectionRect gives NSZeroRect when the rectangles do not overlap, only share an
        // edge, or the dirty rect has a negative size. intersection(_:) would give CGRect.null, an
        // empty rectangle on the edge, or a standardized rectangle, and the fills below would
        // cover a different area.
        let rect = NSIntersectionRect(dirtyRect, bounds)
        switch modeStorage {
        case .sourceMove:
            drawSource(message: NSLocalizedString("SplitSelection.SelectDestination",
                                                  tableName: nil,
                                                  bundle: .main,
                                                  value: "Select a destination pane",
                                                  comment: "Drawn over a split pane while the user is moving it; they must click where it should go"),
                       rect: rect)
        case .sourceSwap:
            drawSource(message: NSLocalizedString("SplitSelection.SelectSwap",
                                                  tableName: nil,
                                                  bundle: .main,
                                                  value: "Select pane to swap with",
                                                  comment: "Drawn over a split pane while the user is swapping it with another pane"),
                       rect: rect)
        case .targetMove:
            drawTarget(message: NSLocalizedString("SplitSelection.ClickToMove",
                                                  tableName: nil,
                                                  bundle: .main,
                                                  value: "Click to move source pane to this split",
                                                  comment: "Drawn over a split pane while the user is moving another pane; clicking drops it here"))
        case .targetSwap:
            drawTarget(message: NSLocalizedString("SplitSelection.ClickToSwap",
                                                  tableName: nil,
                                                  bundle: .main,
                                                  value: "Click to swap source pane with this one",
                                                  comment: "Drawn over a split pane while the user is swapping another pane with this one"))
        case .inspect:
            drawInspect(message: NSLocalizedString("SplitSelection.ClickToInspect",
                                                   tableName: nil,
                                                   bundle: .main,
                                                   value: "Click to inspect",
                                                   comment: "Drawn over a split pane while the user is choosing a pane to inspect"),
                        rect: rect)
        case .select:
            drawInspect(message: NSLocalizedString("SplitSelection.ClickToSelect",
                                                   tableName: nil,
                                                   bundle: .main,
                                                   value: "Click to select",
                                                   comment: "Drawn over a split pane while the user is choosing a pane"),
                        rect: rect)
        @unknown default:
            break
        }
    }

    // Every color drawn here is opaque: a color from the advanced settings is parsed without
    // alpha, and the fallbacks are opaque. So fill() and frame(), which blend, leave the same
    // pixels as filling in copy mode would.

    /// The pane being moved or swapped: filled, framed in two borders, with the message.
    @objc(drawSourceWithMessage:rect:)
    private func drawSource(message: String, rect dirtyRect: NSRect) {
        let fill = NSColor(fromHexString: iTermAdvancedSettingsModel.splitPaneSourceFillColor())
        (fill ?? NSColor(calibratedRed: 0, green: 0.5, blue: 0, alpha: 1)).set()
        dirtyRect.fill()

        var highlightRect = frame
        let border = NSColor(fromHexString: iTermAdvancedSettingsModel.splitPaneSourceBorderColor())
        (border ?? .white).set()
        highlightRect.frame()

        highlightRect = NSInsetRect(highlightRect, 1, 1)
        let innerBorder = NSColor(fromHexString: iTermAdvancedSettingsModel.splitPaneSourceInnerBorderColor())
        (innerBorder ?? .black).set()
        highlightRect.frame()

        showMessage(message, in: frame)
    }

    /// A possible destination: the chosen half, or the whole pane, filled and framed in two
    /// borders, with the message when there is a delegate to act on a click.
    @objc(drawTargetWithMessage:)
    private func drawTarget(message: String) {
        var highlightRect: NSRect
        switch currentHalf {
        case .noHalf:
            highlightRect = .zero
        case .southHalf:
            highlightRect = frame.divided(atDistance: frame.size.height / 2, from: .minYEdge).slice
        case .northHalf:
            highlightRect = frame.divided(atDistance: frame.size.height / 2, from: .maxYEdge).slice
        case .westHalf:
            highlightRect = frame.divided(atDistance: frame.size.width / 2, from: .minXEdge).slice
        case .eastHalf:
            highlightRect = frame.divided(atDistance: frame.size.width / 2, from: .maxXEdge).slice
        case .fullPane:
            highlightRect = frame
        @unknown default:
            // The view sets the half itself and only ever to one of the values above.
            return
        }

        let fill = NSColor(fromHexString: iTermAdvancedSettingsModel.splitPaneTargetDropFillColor())
        (fill ?? NSColor(calibratedRed: 0.5, green: 0, blue: 0, alpha: 1)).set()
        highlightRect.fill()

        let border = NSColor(fromHexString: iTermAdvancedSettingsModel.splitPaneTargetDropBorderColor())
        (border ?? .white).set()
        highlightRect.frame()

        // NSInsetRect keeps a negative size where insetBy(dx:dy:) would give CGRect.null, which
        // would change what the inner border draws for the empty rectangle of no half.
        highlightRect = NSInsetRect(highlightRect, 1, 1)
        let innerBorder = NSColor(fromHexString: iTermAdvancedSettingsModel.splitPaneTargetDropInnerBorderColor())
        (innerBorder ?? .black).set()
        highlightRect.frame()

        if delegate != nil && currentHalf != .noHalf {
            showMessage(message, in: highlightRect)
        }
    }

    /// The session picker: the dirty rect filled, with the message.
    @objc(drawInspectWithMessage:rect:)
    private func drawInspect(message: String, rect dirtyRect: NSRect) {
        NSColor(calibratedRed: 0, green: 0.5, blue: 0.25, alpha: 1).set()
        dirtyRect.fill()
        showMessage(message, in: frame)
    }

    // MARK: - Mouse events

    override func mouseDown(with event: NSEvent) {
        delegate?.didSelectDestinationSession(session, half: currentHalf)
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        currentHalf = .noHalf
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        let locationInWindow = event.locationInWindow
        if locationIsCoveredByFloatingPane(locationInWindow) {
            // Tracking areas are not occlusion-aware: a pane under a floating pane gets entered
            // and moved events while the pointer is over the float, which is the target there.
            if currentHalf != .noHalf {
                currentHalf = .noHalf
                needsDisplay = true
            }
            return
        }
        update(at: convert(locationInWindow, from: nil))
    }

    /// Whether a click at the window location would go to a floating pane other than the one
    /// this view is in, if any.
    @objc(locationIsCoveredByFloatingPane:)
    private func locationIsCoveredByFloatingPane(_ locationInWindow: NSPoint) -> Bool {
        guard let contentView = window?.contentView else {
            return false
        }
        // A content view always has the window's frame view as its superview; without one the
        // point would be the zero point.
        let point = contentView.superview?.convert(locationInWindow, from: nil) ?? .zero
        guard let hit = contentView.hitTest(point) else {
            return false
        }
        for view in sequence(first: hit, next: { $0.superview }) where view is iTermFloatingPaneView {
            return !isDescendant(of: view)
        }
        return false
    }

    /// How far the point is from the outer edge of the half, or infinity when there is no half
    /// or the half is the whole pane.
    private static func distanceFromEdge(of half: SplitSessionHalf, size: NSSize, point: NSPoint) -> CGFloat {
        switch half {
        case .westHalf:
            return point.x
        case .eastHalf:
            return size.width - point.x
        case .southHalf:
            return point.y
        case .northHalf:
            return size.height - point.y
        case .noHalf, .fullPane:
            return .infinity
        @unknown default:
            return .infinity
        }
    }

    /// Chooses the half for the point, given in the view's coordinates, as a drag or the pointer
    /// moves. The move modes choose the half whose outer edge is nearest, measured as a fraction
    /// of the pane's width or height; the other modes always choose the whole pane.
    @objc(updateAtPoint:)
    func update(at point: NSPoint) {
        switch modeStorage {
        case .targetSwap, .sourceSwap, .inspect, .select:
            currentHalf = .fullPane
            needsDisplay = true
            return
        case .targetMove, .sourceMove:
            break
        @unknown default:
            break
        }
        let size = frame.size
        // One candidate from the left or right edge and one from the bottom or top edge, in that
        // order. The score is the distance as a fraction of the side.
        let horizontal: (half: SplitSessionHalf, score: CGFloat, distance: CGFloat)
        if point.x < size.width / 2 {
            horizontal = (.westHalf, point.x / size.width, point.x)
        } else {
            horizontal = (.eastHalf, (size.width - point.x) / size.width, size.width - point.x)
        }
        let vertical: (half: SplitSessionHalf, score: CGFloat, distance: CGFloat)
        if point.y < size.height / 2 {
            vertical = (.southHalf, point.y / size.height, point.y)
        } else {
            vertical = (.northHalf, (size.height - point.y) / size.height, size.height - point.y)
        }

        // The first candidate wins a tie, and stays chosen when no score is below infinity.
        var best = horizontal
        var minScore = CGFloat.infinity
        for candidate in [horizontal, vertical] where candidate.score < minScore {
            minScore = candidate.score
            best = candidate
        }

        if currentHalf == best.half || minScore >= 0.4 {
            return
        }
        // Dead zone around diagonal boundaries, with a minimum size for small panes.
        let currentDistance = Self.distanceFromEdge(of: currentHalf, size: size, point: point)
        let hysteresisFraction: CGFloat = 0.05
        let hysteresisMinimum: CGFloat = 8.0
        let hysteresis = max(hysteresisFraction * min(size.width, size.height), hysteresisMinimum)
        if currentDistance == .infinity || best.distance < currentDistance - hysteresis {
            currentHalf = best.half
            needsDisplay = true
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    /// The half currently chosen.
    @objc func half() -> SplitSessionHalf {
        return currentHalf
    }
}
