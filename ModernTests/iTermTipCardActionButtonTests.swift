//
//  iTermTipCardActionButtonTests.swift
//  iTerm2 ModernTests
//
//  iTermTipCardActionButton is one of the buttons at the bottom of the tip-of-the-day card. It
//  draws a divider along its top edge and, when it is not the first button in its row, along its
//  left edge; shows an optional icon, a title and a right-aligned shortcut; grows a highlight
//  circle from the mouse on a press; reports a click to its target through its action selector;
//  and collapses to zero height when the card hides it. These tests drive it the way
//  iTermTipCardViewController and iTermTipWindowController do, through its Objective-C interface.
//

import XCTest
@testable import iTerm2SharedARC

// Records each call of the action that the tip card sets on its buttons, which the button sends
// by selector name.
private final class ActionRecorder: NSObject {
    var senders: [AnyObject] = []

    @objc(buttonPressed:)
    func buttonPressed(_ sender: AnyObject) {
        senders.append(sender)
    }
}

@MainActor
final class iTermTipCardActionButtonTests: XCTestCase {
    private let standardHeight: CGFloat = 34
    private let textFieldLeft: CGFloat = 42

    // MARK: - Helpers

    private func makeButton(width: CGFloat = 200, height: CGFloat = 34) -> iTermTipCardActionButton {
        return iTermTipCardActionButton(frame: NSRect(x: 0, y: 0, width: width, height: height))
    }

    private func subview(of button: NSView, className: String) throws -> NSView {
        return try XCTUnwrap(button.subviews.first { NSStringFromClass(type(of: $0)) == className },
                             "no subview of class \(className)")
    }

    private func topDivider(_ button: NSView) throws -> SolidColorView {
        let view = try subview(of: button, className: "iTermTipCardActionButtonTopDividerView")
        return try XCTUnwrap(view as? SolidColorView)
    }

    private func leftDivider(_ button: NSView) throws -> SolidColorView {
        let view = try subview(of: button, className: "iTermTipCardActionButtonLeftDividerView")
        return try XCTUnwrap(view as? SolidColorView)
    }

    private func textField(_ button: NSView) throws -> NSTextField {
        return try XCTUnwrap(button.subviews.compactMap { $0 as? NSTextField }.first)
    }

    private func highlightLayer(_ button: NSView) throws -> CAShapeLayer {
        let sublayers = try XCTUnwrap(button.layer?.sublayers)
        return try XCTUnwrap(sublayers.compactMap { $0 as? CAShapeLayer }.first)
    }

    // The icon layer is the only sublayer that is neither the highlight circle nor the backing
    // layer of a subview (whose delegate is its view).
    private func iconLayer(_ button: NSView) -> CALayer? {
        return button.layer?.sublayers?.first { !($0 is CAShapeLayer) && $0.delegate == nil }
    }

    private func makeIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { rect in
            NSColor.black.set()
            rect.fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private func mouseEvent(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.mouseEvent(with: type,
                                                location: point,
                                                modifierFlags: [],
                                                timestamp: 0,
                                                windowNumber: 0,
                                                context: nil,
                                                eventNumber: 0,
                                                clickCount: 1,
                                                pressure: 1))
    }

    // The scale of the highlight circle at the end of its animation. The product and the first
    // sum are one fused multiply-add on arm64, as the compiled Objective-C computed it.
    private func expectedHighlightScale(_ bounds: NSRect) -> CGFloat {
        let width = bounds.size.width
        let height = bounds.size.height
#if arch(arm64)
        return (height.addingProduct(width, width) + height).squareRoot() * 3
#else
        return (width * width + height + height).squareRoot() * 3
#endif
    }

    private func expectedHighlightTransform(_ bounds: NSRect) -> CATransform3D {
        let scale = expectedHighlightScale(bounds)
        return CATransform3DConcat(CATransform3DMakeTranslation(-0.5, -0.5, 0),
                                   CATransform3DMakeScale(scale, scale, 1))
    }

    private func cgColor(_ color: NSColor, in appearance: NSAppearance) -> CGColor {
        var result = color.cgColor
        appearance.performAsCurrentDrawingAppearance {
            result = color.cgColor
        }
        return result
    }

    private func render(_ view: NSView) throws -> NSBitmapImageRep {
        let width = try XCTUnwrap(Int(exactly: view.bounds.width))
        let height = try XCTUnwrap(Int(exactly: view.bounds.height))
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                 pixelsWide: width,
                                                 pixelsHigh: height,
                                                 bitsPerSample: 8,
                                                 samplesPerPixel: 4,
                                                 hasAlpha: true,
                                                 isPlanar: false,
                                                 colorSpaceName: .calibratedRGB,
                                                 bytesPerRow: 0,
                                                 bitsPerPixel: 0))
        rep.size = NSSize(width: width, height: height)
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    // The alpha of the pixel in column x and row y, where row 0 is the top row of the bitmap.
    private func alpha(_ rep: NSBitmapImageRep, x: Int, y: Int) throws -> CGFloat {
        return try XCTUnwrap(rep.colorAt(x: x, y: y)).alphaComponent
    }

    // MARK: - Setup

    func testInitBuildsDividersAndTextField() throws {
        let button = makeButton()
        XCTAssertTrue(button.wantsLayer)
        XCTAssertEqual(button.layer?.masksToBounds, true)
        XCTAssertTrue(button.isFlipped)

        let top = try topDivider(button)
        XCTAssertEqual(top.frame, NSRect(x: 0, y: 0, width: 200, height: 1))
        XCTAssertEqual(top.autoresizingMask, [.width, .maxYMargin])
        XCTAssertEqual(top.color, iTermTipCardAppearance.dividerColor)
        XCTAssertFalse(top.isHidden)

        let left = try leftDivider(button)
        XCTAssertEqual(left.frame, NSRect(x: 0, y: 0, width: 1, height: 34))
        XCTAssertEqual(left.autoresizingMask, [.height, .maxXMargin])
        XCTAssertEqual(left.color, iTermTipCardAppearance.dividerColor)
        XCTAssertTrue(left.isHidden)

        let field = try textField(button)
        XCTAssertFalse(field.isBezeled)
        XCTAssertFalse(field.drawsBackground)
        XCTAssertFalse(field.isEditable)
        XCTAssertFalse(field.isSelectable)
        XCTAssertEqual(field.font, NSFont(name: "Helvetica Neue", size: 14))
        XCTAssertEqual(field.frame.minX, textFieldLeft)

        XCTAssertEqual(button.subviews.map { NSStringFromClass(type(of: $0)) },
                       ["iTermTipCardActionButtonTopDividerView",
                        "iTermTipCardActionButtonLeftDividerView",
                        NSStringFromClass(type(of: field))])

        let highlight = try highlightLayer(button)
        XCTAssertEqual(highlight.anchorPoint, CGPoint(x: 0.5, y: 0.5))
        // The circle fills the unit square, up to rounding in the curves' end points.
        let box = try XCTUnwrap(highlight.path?.boundingBoxOfPath)
        XCTAssertEqual(box.minX, 0, accuracy: 1e-9)
        XCTAssertEqual(box.minY, 0, accuracy: 1e-9)
        XCTAssertEqual(box.maxX, 1, accuracy: 1e-9)
        XCTAssertEqual(box.maxY, 1, accuracy: 1e-9)
        XCTAssertNil(iconLayer(button))
    }

    func testAccessibilityIsAButtonWhoseValueIsTheTitle() {
        let button = makeButton()
        button.title = "Show next tip"
        XCTAssertTrue(button.isAccessibilityElement())
        XCTAssertEqual(button.accessibilityRole(), .button)
        XCTAssertEqual(button.accessibilityValue() as? String, "Show next tip")
    }

    // MARK: - Title and shortcut

    func testTitleAndShortcutAreLaidOutWithARightAlignedTab() throws {
        let button = makeButton()
        button.title = "Share"
        button.shortcut = "⌘S"
        XCTAssertEqual(button.title, "Share")
        XCTAssertEqual(button.shortcut, "⌘S")

        let field = try textField(button)
        let attributed = field.attributedStringValue
        XCTAssertEqual(attributed.string, "Share\t⌘S")
        let style = try XCTUnwrap(attributed.attribute(.paragraphStyle, at: 0, effectiveRange: nil)
                                    as? NSParagraphStyle)
        XCTAssertEqual(style.alignment, .left)
        XCTAssertEqual(style.tabStops.count, 1)
        XCTAssertEqual(style.tabStops.first?.alignment, .right)
        XCTAssertEqual(style.tabStops.first?.location, 200 - textFieldLeft - 8)

        XCTAssertEqual(field.frame.minX, textFieldLeft)
        XCTAssertEqual(field.frame.width, 200 - textFieldLeft)
        XCTAssertEqual(field.frame.minY, button.retinaRound((34 - field.frame.height) / 2))
    }

    func testTitleWithoutShortcutLeavesTheShortcutEmpty() throws {
        let button = makeButton()
        button.title = "Share"
        XCTAssertNil(button.shortcut)
        XCTAssertEqual(try textField(button).attributedStringValue.string, "Share\t")
    }

    func testShortcutWithoutTitleLeavesTheTitleEmpty() throws {
        let button = makeButton()
        button.shortcut = "⌘S"
        XCTAssertNil(button.title)
        XCTAssertEqual(try textField(button).attributedStringValue.string, "\t⌘S")
    }

    // A title made by Objective-C keeps its exact characters, decomposed accents included.
    func testTitleKeepsItsCharactersAcrossTheBridge() {
        let button = makeButton()
        let decomposed = NSString(string: "Re\u{301}sume\u{301}")
        button.setValue(decomposed, forKey: "title")
        let title = button.value(forKey: "title") as? NSString
        XCTAssertEqual(title?.length, decomposed.length)
        XCTAssertTrue(title?.isEqual(to: decomposed as String) ?? false)
        XCTAssertFalse(title?.isEqual(to: "R\u{e9}sum\u{e9}") ?? true)
    }

    func testResizingLaysOutTheTitleAgain() throws {
        let button = makeButton()
        button.title = "Share"
        button.shortcut = "⌘S"
        button.setFrameSize(NSSize(width: 300, height: 34))

        let field = try textField(button)
        XCTAssertEqual(field.frame.width, 300 - textFieldLeft)
        let style = try XCTUnwrap(field.attributedStringValue.attribute(.paragraphStyle,
                                                                        at: 0,
                                                                        effectiveRange: nil)
                                    as? NSParagraphStyle)
        XCTAssertEqual(style.tabStops.first?.location, 300 - textFieldLeft - 8)
    }

    // MARK: - Size and collapsing

    func testSizeThatFitsUsesTheStandardHeightUntilCollapsed() {
        let button = makeButton()
        XCTAssertEqual(button.sizeThatFits(NSSize(width: 123, height: 456)),
                       NSSize(width: 123, height: standardHeight))
        button.isCollapsed = true
        XCTAssertTrue(button.isCollapsed)
        XCTAssertEqual(button.sizeThatFits(NSSize(width: 123, height: 456)),
                       NSSize(width: 123, height: 0))
        button.isCollapsed = false
        XCTAssertFalse(button.isCollapsed)
        XCTAssertEqual(button.sizeThatFits(NSSize(width: 123, height: 456)),
                       NSSize(width: 123, height: standardHeight))
    }

    // The card makes its buttons with no height and sizes them to fit.
    func testSizeToFitChangesOnlyTheHeight() {
        let button = iTermTipCardActionButton(frame: NSRect(x: 7, y: 9, width: 200, height: 0))
        button.sizeToFit()
        XCTAssertEqual(button.frame, NSRect(x: 7, y: 9, width: 200, height: standardHeight))
        button.isCollapsed = true
        button.sizeToFit()
        XCTAssertEqual(button.frame, NSRect(x: 7, y: 9, width: 200, height: 0))
    }

    func testExpandingShowsAHiddenButtonButCollapsingDoesNotHideIt() {
        let button = makeButton()
        button.isCollapsed = true
        XCTAssertFalse(button.isHidden)
        button.isHidden = true
        button.isCollapsed = false
        XCTAssertFalse(button.isHidden)
    }

    // MARK: - Row position and importance

    func testLeftDividerShowsForAllButTheFirstButtonInARow() throws {
        let button = makeButton()
        let left = try leftDivider(button)
        button.indexInRow = 1
        XCTAssertEqual(button.indexInRow, 1)
        XCTAssertFalse(left.isHidden)
        button.indexInRow = 0
        XCTAssertTrue(left.isHidden)
    }

    func testImportantButtonsAreRedWithBackgroundColoredText() throws {
        let button = makeButton()
        let appearance = button.effectiveAppearance
        let field = try textField(button)
        XCTAssertFalse(button.important)
        XCTAssertEqual(field.textColor, iTermTipCardAppearance.actionColor)
        XCTAssertEqual(button.layer?.backgroundColor, cgColor(.controlBackgroundColor, in: appearance))

        button.important = true
        XCTAssertTrue(button.important)
        XCTAssertEqual(field.textColor, NSColor.controlBackgroundColor)
        XCTAssertEqual(button.layer?.backgroundColor, cgColor(.red, in: appearance))
    }

    // MARK: - Appearance

    func testHighlightColorFollowsTheAppearance() throws {
        let button = makeButton()
        let highlight = try highlightLayer(button)

        let aqua = try XCTUnwrap(NSAppearance(named: .aqua))
        button.appearance = aqua
        button.viewDidChangeEffectiveAppearance()
        XCTAssertEqual(highlight.fillColor, NSColor(calibratedWhite: 0.90, alpha: 1).cgColor)

        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        button.appearance = dark
        button.viewDidChangeEffectiveAppearance()
        XCTAssertEqual(highlight.fillColor, NSColor(calibratedWhite: 0.15, alpha: 1).cgColor)
        XCTAssertEqual(button.layer?.backgroundColor, cgColor(.controlBackgroundColor, in: dark))
    }

    func testAppearanceChangeSetsTheLayerColorsAgain() throws {
        let button = makeButton()
        let highlight = try highlightLayer(button)
        button.layer?.backgroundColor = nil
        highlight.fillColor = nil
        button.viewDidChangeEffectiveAppearance()
        XCTAssertEqual(button.layer?.backgroundColor,
                       cgColor(.controlBackgroundColor, in: button.effectiveAppearance))
        XCTAssertNotNil(highlight.fillColor)
    }

    func testUpdateLayerSetsTheLayerColorsAgain() throws {
        let button = makeButton()
        let highlight = try highlightLayer(button)
        button.layer?.backgroundColor = nil
        highlight.fillColor = nil
        button.updateLayer()
        XCTAssertEqual(button.layer?.backgroundColor,
                       cgColor(.controlBackgroundColor, in: button.effectiveAppearance))
        XCTAssertNotNil(highlight.fillColor)
    }

    // MARK: - Icon

    func testIconIsDrawnInALayerAtTheLeft() throws {
        let button = makeButton()
        let icon = makeIcon()
        button.icon = icon
        XCTAssertTrue(button.icon === icon)

        let layer = try XCTUnwrap(iconLayer(button))
        XCTAssertEqual(layer.position, CGPoint(x: 22, y: 17))
        XCTAssertEqual(layer.bounds, CGRect(x: 0, y: 0, width: 22, height: 22))
        // Without a window the icon is drawn for a 2x display.
        XCTAssertEqual(layer.contentsScale, 2)
        let contents = try XCTUnwrap(layer.contents)
        XCTAssertEqual(CFGetTypeID(contents as CFTypeRef), CGImage.typeID)
    }

    func testRemovingTheIconClearsTheLayer() throws {
        let button = makeButton()
        button.icon = makeIcon()
        let layer = try XCTUnwrap(iconLayer(button))
        button.icon = nil
        XCTAssertNil(button.icon)
        XCTAssertTrue(iconLayer(button) === layer)
        XCTAssertNil(layer.contents)
        XCTAssertEqual(layer.bounds, .zero)
    }

    func testIconIsTintedAgainWhenTheButtonBecomesImportant() throws {
        let button = makeButton()
        button.icon = makeIcon()
        let layer = try XCTUnwrap(iconLayer(button))
        layer.contents = nil
        button.important = true
        XCTAssertNotNil(layer.contents)
    }

    func testBackingChangeRedrawsTheIcon() throws {
        let button = makeButton()
        button.icon = makeIcon()
        let layer = try XCTUnwrap(iconLayer(button))
        layer.contentsScale = 1
        layer.contents = nil
        button.viewDidChangeBackingProperties()
        XCTAssertEqual(layer.contentsScale, 2)
        XCTAssertNotNil(layer.contents)
    }

    func testFlippingTheIconRotatesItHalfATurn() throws {
        let button = makeButton()
        button.icon = makeIcon()
        let layer = try XCTUnwrap(iconLayer(button))
        button.setIconFlipped(true)
        XCTAssertTrue(CATransform3DEqualToTransform(layer.transform,
                                                    CATransform3DMakeRotation(.pi, 0, 0, 1)))
        button.setIconFlipped(false)
        XCTAssertTrue(CATransform3DEqualToTransform(layer.transform, CATransform3DIdentity))
    }

    // MARK: - Dividers

    // Each divider fills a half-point strip along one edge, blended over what is behind it.
    func testTopDividerDrawsAlongItsBottomEdgeInUnflippedCoordinates() throws {
        let divider = try topDivider(makeButton())
        divider.color = .red
        divider.frame = NSRect(x: 0, y: 0, width: 4, height: 4)
        let rep = try render(divider)
        XCTAssertGreaterThan(try alpha(rep, x: 1, y: 3), 0.25)
        XCTAssertLessThan(try alpha(rep, x: 1, y: 3), 0.75)
        XCTAssertEqual(try alpha(rep, x: 1, y: 0), 0)
        XCTAssertEqual(try alpha(rep, x: 1, y: 2), 0)
    }

    func testLeftDividerDrawsAlongItsLeftEdge() throws {
        let divider = try leftDivider(makeButton())
        // The first button in a row hides its left divider, so show it to draw it.
        divider.isHidden = false
        divider.color = .red
        divider.frame = NSRect(x: 0, y: 0, width: 4, height: 4)
        let rep = try render(divider)
        XCTAssertGreaterThan(try alpha(rep, x: 0, y: 1), 0.25)
        XCTAssertLessThan(try alpha(rep, x: 0, y: 1), 0.75)
        XCTAssertEqual(try alpha(rep, x: 1, y: 1), 0)
        XCTAssertEqual(try alpha(rep, x: 3, y: 1), 0)
    }

    // MARK: - Mouse

    func testMouseDownGrowsTheHighlightFromThePointer() throws {
        // This width makes the fused and the unfused highlight scale differ.
        let button = makeButton(width: 127.87)
        let highlight = try highlightLayer(button)
        let location = NSPoint(x: 50, y: 10)
        button.mouseDown(with: try mouseEvent(.leftMouseDown, at: location))

        XCTAssertEqual(highlight.position, button.convert(location, from: nil))
        XCTAssertEqual(highlight.opacity, 1)
        XCTAssertTrue(CATransform3DEqualToTransform(highlight.transform, CATransform3DIdentity))

        let animation = try XCTUnwrap(highlight.animation(forKey: "transform") as? CABasicAnimation)
        XCTAssertEqual(animation.keyPath, "transform")
        XCTAssertEqual(animation.duration, 0.3)
        XCTAssertEqual(animation.timingFunction, CAMediaTimingFunction(name: .easeIn))
        XCTAssertFalse(animation.isRemovedOnCompletion)
        XCTAssertEqual(animation.fillMode, .forwards)
        let from = try XCTUnwrap(animation.fromValue as? NSValue)
        XCTAssertTrue(CATransform3DEqualToTransform(from.caTransform3DValue, CATransform3DIdentity))
        let to = try XCTUnwrap(animation.toValue as? NSValue)
        let expected = expectedHighlightTransform(button.bounds)
        XCTAssertTrue(CATransform3DEqualToTransform(to.caTransform3DValue, expected),
                      "\(to.caTransform3DValue) != \(expected)")
        XCTAssertEqual(to.caTransform3DValue.m11, expected.m11)
    }

    func testMouseDownOnADisabledButtonDoesNothing() throws {
        let button = makeButton()
        let highlight = try highlightLayer(button)
        button.isEnabled = false
        button.mouseDown(with: try mouseEvent(.leftMouseDown, at: NSPoint(x: 50, y: 10)))
        XCTAssertNil(highlight.animation(forKey: "transform"))
        XCTAssertEqual(highlight.position, .zero)
    }

    func testMouseDraggedKeepsTheHighlightInsideTheButton() throws {
        let button = makeButton()
        let highlight = try highlightLayer(button)

        let inside = NSPoint(x: 50, y: 10)
        button.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: inside))
        XCTAssertEqual(highlight.position, button.convert(inside, from: nil))

        button.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: NSPoint(x: 500, y: 10)))
        XCTAssertEqual(highlight.position.x, 200)

        button.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: NSPoint(x: -50, y: 10)))
        XCTAssertEqual(highlight.position.x, 0)

        let far = NSPoint(x: 50, y: 500)
        let converted = button.convert(far, from: nil)
        button.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: far))
        XCTAssertEqual(highlight.position.y, max(min(34, converted.y), 0))
        XCTAssertTrue(highlight.position.y == 0 || highlight.position.y == 34)
    }

    func testMouseUpFadesTheHighlightAndSendsTheAction() throws {
        let button = makeButton(width: 127.87)
        let recorder = ActionRecorder()
        button.target = recorder
        button.action = NSSelectorFromString("buttonPressed:")
        let highlight = try highlightLayer(button)

        let location = NSPoint(x: 50, y: 10)
        button.mouseDown(with: try mouseEvent(.leftMouseDown, at: location))
        button.mouseUp(with: try mouseEvent(.leftMouseUp, at: location))

        XCTAssertEqual(highlight.opacity, 0)
        let expected = expectedHighlightTransform(button.bounds)
        XCTAssertTrue(CATransform3DEqualToTransform(highlight.transform, expected))
        XCTAssertEqual(highlight.transform.m11, expected.m11)
        XCTAssertEqual(recorder.senders.count, 1)
        XCTAssertTrue(recorder.senders.first === button)
    }

    func testMouseUpOutsideTheButtonSendsNothing() throws {
        let button = makeButton()
        let recorder = ActionRecorder()
        button.target = recorder
        button.action = NSSelectorFromString("buttonPressed:")
        button.mouseUp(with: try mouseEvent(.leftMouseUp, at: NSPoint(x: 500, y: 10)))
        XCTAssertTrue(recorder.senders.isEmpty)
        XCTAssertEqual(try highlightLayer(button).opacity, 0)
    }

    func testMouseUpOnADisabledButtonSendsNothing() throws {
        let button = makeButton()
        let recorder = ActionRecorder()
        button.target = recorder
        button.action = NSSelectorFromString("buttonPressed:")
        button.isEnabled = false
        XCTAssertFalse(button.isEnabled)
        button.mouseUp(with: try mouseEvent(.leftMouseUp, at: NSPoint(x: 50, y: 10)))
        XCTAssertTrue(recorder.senders.isEmpty)
        XCTAssertEqual(try highlightLayer(button).opacity, 0)
    }

    // The tip window clears the target and action of a card that is leaving.
    func testMouseUpWithoutATargetOrActionSendsNothing() throws {
        let button = makeButton()
        let recorder = ActionRecorder()
        button.action = NSSelectorFromString("buttonPressed:")
        button.mouseUp(with: try mouseEvent(.leftMouseUp, at: NSPoint(x: 50, y: 10)))
        button.target = recorder
        button.action = nil
        button.mouseUp(with: try mouseEvent(.leftMouseUp, at: NSPoint(x: 50, y: 10)))
        XCTAssertTrue(recorder.senders.isEmpty)
        XCTAssertEqual(try highlightLayer(button).opacity, 0)
    }

    func testAccessibilityPressSendsTheAction() {
        let button = makeButton()
        let recorder = ActionRecorder()
        button.target = recorder
        button.action = NSSelectorFromString("buttonPressed:")
        XCTAssertTrue(button.accessibilityPerformPress())
        XCTAssertEqual(recorder.senders.count, 1)
        XCTAssertTrue(recorder.senders.first === button)
    }

    func testAccessibilityPressWithoutATargetDoesNothing() {
        let button = makeButton()
        button.action = NSSelectorFromString("buttonPressed:")
        XCTAssertTrue(button.accessibilityPerformPress())
    }
}
