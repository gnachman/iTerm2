//
//  iTermStatusBarSetupConfigureComponentWindowController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/5/18.
//

import AppKit

// The view in iTermStatusBarSetupConfigureComponentWindowController.xib that
// holds a status bar component's knobs. The xib names this class by its
// runtime name. Its intrinsic size is the size of its first subview, which is
// the knobs' view, so that Auto Layout gives the knobs the room they ask for.
@objc(iTermStatusBarSetupConfigureComponentContainerView)
class iTermStatusBarSetupConfigureComponentContainerView: NSView {
    override var intrinsicContentSize: NSSize {
        return subviews.first?.frame.size ?? .zero
    }
}

// The sheet that configures one status bar component. It is the File's Owner
// of iTermStatusBarSetupConfigureComponentWindowController.xib. The status bar
// setup screen loads the window, hands over a view controller showing the
// component's knobs, and shows the window as a sheet; the OK and Cancel
// buttons end the sheet with the matching response.
@objc(iTermStatusBarSetupConfigureComponentWindowController)
class iTermStatusBarSetupConfigureComponentWindowController: NSWindowController {
    // The container view for the knobs. The xib connects it through key-value
    // coding under the key `_knobsView`.
    @IBOutlet var _knobsView: NSView?

    // The view controller whose view was most recently put in the container.
    private var knobsViewController: NSViewController?

    // Puts the view controller's view in the knobs container and resizes the
    // window to fit it. The window keeps its origin. Its width becomes the
    // knobs' width plus the container's left margin on both sides, unless the
    // window is already wider. Its height changes by the difference between
    // the new knobs' height and the previous knobs' height, where no previous
    // knobs count as a height of zero. A previous knobs view stays in the
    // container.
    @objc(setKnobsViewController:)
    func setKnobsView(_ viewController: NSViewController?) {
        let myFrame = window?.frame ?? .zero
        let previousKnobsHeight = knobsViewController?.view.frame.size.height ?? 0
        let decorationHeight = myFrame.size.height - previousKnobsHeight

        knobsViewController = viewController
        // AppKit takes neither a nil child view controller nor a nil subview,
        // so those two steps are skipped when there is no view controller.
        if let viewController {
            window?.contentViewController?.addChild(viewController)
        }
        let view = viewController?.view
        _knobsView?.setFrameSize(view?.frame.size ?? .zero)
        if let view {
            _knobsView?.addSubview(view)
        }
        _knobsView?.invalidateIntrinsicContentSize()

        let margin = _knobsView?.frame.minX ?? 0
        let viewFrame = view?.frame ?? .zero
        window?.setFrame(NSRect(x: myFrame.minX,
                                y: myFrame.minY,
                                width: max(viewFrame.width + margin * 2, myFrame.width),
                                height: viewFrame.height + decorationHeight),
                         display: true)
    }

    @IBAction func ok(_ sender: Any?) {
        endSheet(returnCode: .OK)
    }

    @IBAction func cancel(_ sender: Any?) {
        endSheet(returnCode: .cancel)
    }

    // Ends the sheet this controller's window is shown as. Nothing happens
    // when there is no window or the window is not a sheet.
    private func endSheet(returnCode: NSApplication.ModalResponse) {
        guard let window else {
            return
        }
        window.sheetParent?.endSheet(window, returnCode: returnCode)
    }

    override var acceptsFirstResponder: Bool {
        return true
    }

    override func becomeFirstResponder() -> Bool {
        return true
    }
}
