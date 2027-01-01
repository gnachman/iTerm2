//
//  EventMonitorView.swift
//  iTerm
//
//  Created by George Nachman on 11/9/11.
//  Copyright (c) 2011 George Nachman. All rights reserved.
//
//  Passes clicks and taps in a view to PointerPrefsController to set the button or gesture, the
//  number of clicks, and the modifiers.

import AppKit

// The strip in the pointer binding edit panel (PointerBindingsEditor.xib) that the user clicks,
// taps or presses to choose the button or gesture of a binding. The nib creates it and connects
// both outlets.
@objc(EventMonitorView)
class EventMonitorView: NSView {
    // Weak because the controller keeps this view (in its edit panel).
    @IBOutlet weak var pointerPrefs_: PointerPrefsController?
    @IBOutlet var label_: NSTextField?

    private var numTouches: Int32 = 0
    private var threeFingerTapGestureRecognizer: ThreeFingerTapGestureRecognizer?
    private var maximumStage = 0

    override func awakeFromNib() {
        allowedTouchTypes = .indirect
        wantsRestingTouches = true
        threeFingerTapGestureRecognizer = ThreeFingerTapGestureRecognizer(target: self,
                                                                          selector: #selector(threeFingerTap(_:)))
    }

    deinit {
        // The recognizer keeps an unretained pointer to this view and may outlive it.
        threeFingerTapGestureRecognizer?.disconnectTarget()
    }

    override func touchesBegan(with event: NSEvent) {
        numTouches = it_narrow(event.touches(matching: [.began, .stationary], in: self).count, to: Int32.self)
        threeFingerTapGestureRecognizer?.touchesBegan(with: event)
        DLog("EventMonitorView touchesBeganWithEvent:\(event); numTouches=\(numTouches)")
    }

    override func touchesEnded(with event: NSEvent) {
        numTouches = it_narrow(event.touches(matching: .stationary, in: self).count, to: Int32.self)
        threeFingerTapGestureRecognizer?.touchesEnded(with: event)
        DLog("EventMonitorView touchesEndedWithEvent:\(event); numTouches=\(numTouches)")
    }

    override func touchesCancelled(with event: NSEvent) {
        numTouches = 0
        threeFingerTapGestureRecognizer?.touchesCancelled(with: event)
        DLog("EventMonitorView touchesCancelledWithEvent:\(event); numTouches=\(numTouches)")
    }

    private func showNotSupported() {
        label_?.stringValue = String(localized: "EventMonitorView.CannotCustomize",
                                     defaultValue: "You can't customize that button",
                                     comment: "Shown when the user tries to customize a button that cannot be customized")
        let prompt = String(localized: "EventMonitorView.ClickToSetInputFields",
                            defaultValue: "Click or Tap Here to Set Input Fields",
                            comment: "Prompt inviting the user to click or tap to configure input fields")
        // A delayed perform runs only in the run loop's default mode, so the prompt does not come
        // back while a menu or a mouse drag is tracking.
        label_?.perform(#selector(setter: NSTextField.stringValue), with: prompt, afterDelay: 1)
    }

    override func mouseUp(with event: NSEvent) {
        if threeFingerTapGestureRecognizer?.mouseUp(event) == true {
            DLog("Three finger trap gesture recognizer cancels mouseUp")
            return
        }

        DLog("EventMonitorView mouseUp:\(event)")
        if numTouches == 3 {
            pointerPrefs_?.setGesture(kThreeFingerClickGesture, modifiers: Self.modifierMask(of: event))
        } else if maximumStage < 2 {
            showNotSupported()
        }
        maximumStage = 0
    }

    override func mouseDown(with event: NSEvent) {
        if threeFingerTapGestureRecognizer?.mouseDown(event) == true {
            DLog("Three finger trap gesture recognizer cancels mouseDown")
            return
        }
        super.mouseDown(with: event)
    }

    override func pressureChange(with event: NSEvent) {
        maximumStage = max(maximumStage, event.stage)
        if event.stage == 2 {
            pointerPrefs_?.setGesture(kForceTouchSingleClick, modifiers: Self.modifierMask(of: event))
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if threeFingerTapGestureRecognizer?.rightMouseDown(event) == true {
            DLog("Three finger trap gesture recognizer cancels rightMouseDown")
            return
        }
        super.rightMouseDown(with: event)
    }

    override func rightMouseUp(with event: NSEvent) {
        if threeFingerTapGestureRecognizer?.rightMouseUp(event) == true {
            DLog("Three finger trap gesture recognizer cancels rightMouseUp")
            return
        }

        DLog("EventMonitorView rightMouseUp:\(event)")
        pointerPrefs_?.setButtonNumber(1,
                                       clickCount: it_narrow(event.clickCount, to: Int32.self),
                                       modifiers: Self.modifierMask(of: event))
        // The event goes on to the next responder as a left mouse down.
        super.mouseDown(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        DLog("EventMonitorView otherMouseDown:\(event)")
        pointerPrefs_?.setButtonNumber(it_narrow(event.buttonNumber, to: Int32.self),
                                       clickCount: it_narrow(event.clickCount, to: Int32.self),
                                       modifiers: Self.modifierMask(of: event))
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        // The fill and the frame below use the copy operation, which replaces the pixels they
        // cover instead of blending with them. The separator color is translucent, so blending
        // would make the edge a mix of the separator color and the fill.
        NSColor.controlBackgroundColor.set()
        bounds.fill(using: .copy)
        NSColor.separatorColor.set()
        NSRect(origin: .zero, size: frame.size).frame(withWidth: 1, using: .copy)

        super.draw(dirtyRect)
    }

    // Performed by the gesture recognizer, by selector, when it sees a three-finger tap.
    @objc(threeFingerTap:)
    func threeFingerTap(_ event: NSEvent?) {
        pointerPrefs_?.setGesture(kThreeFingerClickGesture, modifiers: event.map(Self.modifierMask) ?? 0)
    }

    // The controller takes modifier flags as a signed 32-bit int. Every modifier flag AppKit
    // defines is below bit 31, so the mask fits.
    private static func modifierMask(of event: NSEvent) -> Int32 {
        return it_narrow(event.it_modifierFlags.rawValue, to: Int32.self)
    }
}
