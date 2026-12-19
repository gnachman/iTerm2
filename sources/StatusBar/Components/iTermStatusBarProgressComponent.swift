//
//  iTermStatusBarProgressComponent.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/26/18.
//

import AppKit

// Receives the user's choices made in a progress component's view.
@objc(iTermStatusBarProgressComponentDelegate)
protocol iTermStatusBarProgressComponentDelegate: NSObjectProtocol {
    func statusBarProgressComponentDidCancel()
    func statusBarProgressComponentDidSetKeystrokePassthrough(_ on: Bool)
}

// A status bar component that shows the progress of a paste. The paste view
// manager puts it in the status bar's temporary right slot. Its view belongs
// to a mini PasteViewController, made the first time the status bar asks for
// the view. Status bar layouts save component class names, so the runtime
// name must not change.
@objc(iTermStatusBarProgressComponent)
class iTermStatusBarProgressComponent: iTermStatusBarBaseComponent {
    // The paste context and buffer length are handed to the view controller
    // when the view is made; later changes do not reach it.
    @objc var pasteContext: PasteContext?
    @objc var bufferLength: Int32 = 0
    @objc weak var progressDelegate: iTermStatusBarProgressComponentDelegate?

    private var viewController: PasteViewController?

    // The remaining length is kept by the view controller. Before the view
    // is made it reads 0, and a value set then is lost.
    @objc var remainingLength: Int32 {
        get {
            return viewController?.remainingLength ?? 0
        }
        set {
            viewController?.remainingLength = newValue
        }
    }

    override func statusBarComponentMinimumWidth() -> CGFloat {
        return 125
    }

    // Sets the width and a height of 18 and keeps the view's origin.
    override func statusBarComponentSizeView(_ view: NSView, toFitWidth width: CGFloat) {
        it_assert(view === viewController?.view, "Asked to size a view that is not the progress component's own")
        var rect = view.frame
        rect.size.width = width
        rect.size.height = 18
        view.frame = rect
    }

    override func statusBarComponentPreferredWidth() -> CGFloat {
        return 200
    }

    override func statusBarComponentCanStretch() -> Bool {
        return true
    }

    // MARK: - iTermStatusBarComponent

    override func statusBarComponentIcon() -> NSImage? {
        return NSImage.it_cacheableImageNamed("StatusBarIconPaste", for: type(of: self))
    }

    override func statusBarComponentShortDescription() -> String {
        return String(localized: "StatusBarProgress.ShortDescription",
                      defaultValue: "Progress Indicator",
                      comment: "Name of a status bar component")
    }

    // The component is never offered in the status bar setup, so it has no
    // detailed description; asking for one raises.
    override func statusBarComponentDetailedDescription() -> String {
        doesNotRecognizeSelector(#selector(statusBarComponentDetailedDescription))
        return String(localized: "StatusBarProgress.DetailedDescription",
                      defaultValue: "Generic progress indicator",
                      comment: "Description of the “Progress Indicator” status bar component")
    }

    override func statusBarComponentKnobs() -> [iTermStatusBarComponentKnob] {
        return []
    }

    // The component is never offered in the status bar setup, so it has no
    // exemplar; asking for one raises.
    override func statusBarComponentExemplar(withBackgroundColor backgroundColor: NSColor,
                                             textColor: NSColor) -> Any {
        doesNotRecognizeSelector(#selector(statusBarComponentExemplar(withBackgroundColor:textColor:)))
        return "[=== ]"
    }

    override func statusBarComponentView() -> NSView {
        if let viewController {
            return viewController.view
        }
        // PasteViewController.h has no nullability annotations, so Swift
        // imports its initializer as one that can return nil. It loads its
        // nib before returning, and a nib that fails to load raises, so it
        // never returns nil.
        guard let newViewController = PasteViewController(context: pasteContext,
                                                          length: bufferLength,
                                                          mini: true) else {
            it_fatalError("PasteViewController could not be made")
        }
        newViewController.delegate = self
        viewController = newViewController
        return newViewController.view
    }

    override func statusBarDefaultTextColorDidChange() {
        viewController?.updateLabelColor()
    }

    // Shows or hides the control in the view that sends keystrokes to the
    // terminal. Before the view is made this does nothing.
    @objc(setWaitingForPrompt:)
    func setWaitingForPrompt(_ waitingForPrompt: Bool) {
        viewController?.setWaitingForPrompt(waitingForPrompt)
    }

    // Shows the “typing is queued” hint, which points at the control that
    // sends keystrokes to the terminal. Before the view is made this does
    // nothing.
    @objc(showKeystrokeQueuedHint)
    func showKeystrokeQueuedHint() {
        viewController?.showKeystrokeQueuedHint()
    }
}

// MARK: - PasteViewControllerDelegate

extension iTermStatusBarProgressComponent: PasteViewControllerDelegate {
    func pasteViewControllerDidCancel() {
        progressDelegate?.statusBarProgressComponentDidCancel()
    }

    func pasteViewControllerDidSetKeystrokePassthrough(_ on: Bool) {
        progressDelegate?.statusBarProgressComponentDidSetKeystrokePassthrough(on)
    }
}
