//
//  iTermTipCardActionButton.swift
//  iTerm2
//
//  Created by George Nachman on 6/16/15.
//
//  A button in the tip-of-the-day card.
//

import AppKit
import QuartzCore

/// Where a button is in the card's animation of buttons coming and going.
@objc(iTermTipCardActionButtonAnimationState)
enum iTermTipCardActionButtonAnimationState: Int {
    /// Staying put.
    @objc(kTipCardButtonNotAnimating) case notAnimating = 0
    /// Staged to become visible.
    @objc(kTipCardButtonAnimatingIn) case animatingIn = 1
    /// Staged to hide.
    @objc(kTipCardButtonAnimatingOut) case animatingOut = 2
    /// Moving.
    @objc(kTipCardButtonAnimatingOutCurrently) case animatingOutCurrently = 3
}

/// Draws a horizontal line half a point thick along the bottom edge of its bounds. The view is one
/// point tall and sits at the top of the flipped button, so the line runs just below the button's
/// top edge.
@objc(iTermTipCardActionButtonTopDividerView)
private class iTermTipCardActionButtonTopDividerView: SolidColorView {
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        color?.set()
        // The color may be translucent, so it is blended over what is behind it.
        NSRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: 0.5)
            .fill(using: .sourceOver)
    }
}

/// Draws a vertical divider half a point wide along the left edge of its bounds.
@objc(iTermTipCardActionButtonLeftDividerView)
private class iTermTipCardActionButtonLeftDividerView: SolidColorView {
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        color?.set()
        // The color may be translucent, so it is blended over what is behind it.
        NSRect(x: rect.origin.x, y: rect.origin.y, width: 0.5, height: rect.size.height)
            .fill(using: .sourceOver)
    }
}

/// A button in the tip-of-the-day card. It shows an optional icon, a title and a right-aligned
/// shortcut, grows a highlight circle from the pointer while pressed, and sends its action to its
/// target when the mouse goes up inside it.
@objc(iTermTipCardActionButton)
class iTermTipCardActionButton: NSControl {
    private static let standardButtonHeight: CGFloat = 34

    /// Called by the card when the button is clicked, with the card as its argument.
    @objc var block: ((Any?) -> Void)?

    /// Used by the card to lay out buttons that are coming or going.
    @objc var animationState: iTermTipCardActionButtonAnimationState = .notAnimating

    /// What the frame will be when the animation is done.
    @objc var postAnimationFrame: NSRect = .zero

    /// A collapsed button has no height. Expanding a button also unhides it.
    @objc(collapsed) var isCollapsed: Bool {
        @objc(isCollapsed) get {
            return collapsedStorage
        }
        @objc(setCollapsed:) set {
            desiredHeight = newValue ? 0 : Self.standardButtonHeight
            collapsedStorage = newValue
            if !newValue {
                isHidden = false
            }
        }
    }

    @objc var title: String? {
        didSet {
            updateTitle()
        }
    }

    @objc var shortcut: String? {
        didSet {
            updateTitle()
        }
    }

    /// A 22x22pt template image, drawn in the same color as the title.
    @objc var icon: NSImage? {
        didSet {
            let iconLayer = self.iconLayer ?? makeIconLayer()
            iconLayer.bounds = CGRect(origin: .zero, size: icon?.size ?? .zero)
            updateIconLayer()
            needsDisplay = true
        }
    }

    /// When several buttons share a row, this is the button's index in the row.
    @objc var indexInRow: Int32 = 0 {
        didSet {
            leftDivider.isHidden = (indexInRow == 0)
        }
    }

    /// When several buttons share a row, this is the number of buttons in the row.
    @objc var numberOfButtonsInRow: Int32 = 0

    /// Important buttons get really loud colors.
    @objc var important = false {
        didSet {
            updateColors()
        }
    }

    private var collapsedStorage = false
    private var desiredHeight: CGFloat
    private let leftDivider: iTermTipCardActionButtonLeftDividerView
    private var iconLayer: CALayer?
    private let highlightLayer = CAShapeLayer()
    private let textField = NSTextField(frame: NSRect(x: 42, y: 5, width: 200, height: 17))

    private static var highlightColor: NSColor {
        return NSColor.it_dynamicColor(forLightMode: NSColor(calibratedWhite: 0.90, alpha: 1),
                                       darkMode: NSColor(calibratedWhite: 0.15, alpha: 1))
    }

    override init(frame frameRect: NSRect) {
        desiredHeight = Self.standardButtonHeight
        leftDivider = iTermTipCardActionButtonLeftDividerView(
            frame: NSRect(x: 0, y: 0, width: 1, height: frameRect.size.height))
        super.init(frame: frameRect)

        wantsLayer = true
        _ = makeBackingLayer()
        layer?.masksToBounds = true

        let divider = iTermTipCardActionButtonTopDividerView(
            frame: NSRect(x: 0, y: 0, width: frameRect.size.width, height: 1))
        divider.autoresizingMask = [.width, .maxYMargin]
        divider.color = iTermTipCardAppearance.dividerColor
        addSubview(divider)

        leftDivider.autoresizingMask = [.height, .maxXMargin]
        leftDivider.color = iTermTipCardAppearance.dividerColor
        leftDivider.isHidden = true
        addSubview(leftDivider)

        let path = NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: 1, height: 1))
        highlightLayer.path = path.iterm_CGPath()
        highlightLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer?.addSublayer(highlightLayer)

        textField.isBezeled = false
        textField.drawsBackground = false
        textField.isEditable = false
        textField.isSelectable = false
        textField.font = NSFont(name: "Helvetica Neue", size: 14)
        addSubview(textField)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        it_fatalError("iTermTipCardActionButton is not loaded from a nib or an archive")
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool {
        return true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .button
    }

    override func accessibilityPerformPress() -> Bool {
        if let target = target as? NSObject, let action {
            target.it_performNonObjectReturning(action, with: self)
        }
        return true
    }

    override func accessibilityValue() -> Any? {
        return title
    }

    // MARK: - Appearance

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateIconLayer()
    }

    override func updateLayer() {
        super.updateLayer()
        updateColors()
    }

    private var foregroundColor: NSColor {
        return important ? .controlBackgroundColor : iTermTipCardAppearance.actionColor
    }

    // Layers hold colors that do not change with the appearance, so they must be set again when
    // the appearance changes.
    private func updateColors() {
        textField.textColor = foregroundColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let backgroundColor: NSColor = self.important ? .red : .controlBackgroundColor
            self.layer?.backgroundColor = backgroundColor.cgColor
            self.highlightLayer.fillColor = Self.highlightColor.cgColor
        }
        updateIconLayer()
    }

    private func updateIconLayer() {
        guard let iconLayer else {
            return
        }
        guard let icon else {
            iconLayer.contents = nil
            return
        }
        let scale = window?.backingScaleFactor ?? 2
        iconLayer.contentsScale = scale
        iconLayer.contents = iTermTipCardAppearance.tintedIcon(icon,
                                                               color: foregroundColor,
                                                               appearance: effectiveAppearance,
                                                               scale: scale)
    }

    // The icon is assumed to be 22x22 points. Its layer is centered beside the title.
    private func makeIconLayer() -> CALayer {
        let iconLayer = CALayer()
        iconLayer.position = CGPoint(x: 22, y: 17)
        layer?.addSublayer(iconLayer)
        self.iconLayer = iconLayer
        return iconLayer
    }

    /// Rotates the icon half a turn when `isFlipped` is true and back when it is false. The change
    /// is animated.
    @objc(setIconFlipped:)
    func setIconFlipped(_ isFlipped: Bool) {
        iconLayer?.transform = CATransform3DMakeRotation(isFlipped ? .pi : 0, 0, 0, 1)
    }

    // MARK: - Layout

    private func updateTitle() {
        let width = bounds.width - textField.frame.minX
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .left

        // A tab stop all the way at the right edge of the field is ignored, so it is put 8 points
        // short of the edge.
        let tab = NSTextTab(textAlignment: .right, location: width - 8, options: [:])
        paragraphStyle.tabStops = [tab]
        let string = "\(title ?? "")\t\(shortcut ?? "")"
        textField.attributedStringValue = NSAttributedString(
            string: string,
            attributes: [.paragraphStyle: paragraphStyle])
        textField.sizeToFit()
        var rect = textField.frame
        rect.size.width = width
        rect.origin.y = retinaRound(((textField.superview?.frame.height ?? 0) - rect.height) / 2.0)
        textField.frame = rect
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateTitle()
    }

    override func sizeThatFits(_ size: NSSize) -> NSSize {
        return NSSize(width: size.width, height: desiredHeight)
    }

    override func sizeToFit() {
        var rect = frame
        rect.size.height = desiredHeight
        frame = rect
    }

    override var isFlipped: Bool {
        return true
    }

    // MARK: - Mouse

    // Keeps the highlight circle centered on the pointer during a drag, within the bounds.
    override func mouseDragged(with event: NSEvent) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var position = convert(event.locationInWindow, from: nil)
        let bounds = self.bounds
        position.x = max(min(bounds.maxX, position.x), 0)
        position.y = max(min(bounds.maxY, position.y), 0)
        highlightLayer.position = position
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else {
            return
        }
        // Start from a known state, with the change made at once rather than animated.
        highlightLayer.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlightLayer.position = convert(event.locationInWindow, from: nil)
        highlightLayer.opacity = 1.0
        highlightLayer.transform = CATransform3DIdentity
        CATransaction.commit()

        // Scale the highlight circle up until it fills the button.
        CATransaction.begin()
        CATransaction.setAnimationDuration(1)

        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        animation.toValue = NSValue(caTransform3D: highlightTransform)
        animation.duration = 0.3
        animation.timingFunction = CAMediaTimingFunction(name: .easeIn)
        animation.isRemovedOnCompletion = false
        animation.fillMode = .forwards
        highlightLayer.add(animation, forKey: "transform")
        CATransaction.commit()
    }

    // The transform of the fully grown highlight circle: moved so that it is centered on its
    // position, then scaled up.
    private var highlightTransform: CATransform3D {
        let scale = desiredHighlightScale
        return CATransform3DConcat(CATransform3DMakeTranslation(-0.5, -0.5, 0),
                                   CATransform3DMakeScale(scale, scale, 1))
    }

    // The scale that grows the unit highlight circle large enough to cover the button.
    private var desiredHighlightScale: CGFloat {
        let width = bounds.size.width
        let height = bounds.size.height
#if arch(arm64)
        // Each architecture keeps the rounding this scale has always had: on arm64 the product
        // and the first sum are one fused multiply-add, rounded once; elsewhere each operation is
        // rounded on its own.
        return (height.addingProduct(width, width) + height).squareRoot() * 3
#else
        return (width * width + height + height).squareRoot() * 3
#endif
    }

    override func mouseUp(with event: NSEvent) {
        // Committing the transaction below can run completion handlers that release this
        // button's owner, which would otherwise free the button while this method still runs.
        defer {
            withExtendedLifetime(self) {}
        }

        // Scale the highlight up further while fading it out.
        CATransaction.begin()
        CATransaction.setAnimationDuration(1)
        highlightLayer.opacity = 0
        highlightLayer.transform = highlightTransform
        CATransaction.commit()

        needsDisplay = true

        // Report a click when the mouse went up inside the button.
        if isEnabled && bounds.contains(convert(event.locationInWindow, from: nil)) {
            if let target = target as? NSObject, let action {
                target.it_performNonObjectReturning(action, with: self)
            }
        }
    }
}
