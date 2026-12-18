//
//  iTermPasteViewManager.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/26/18.
//

import AppKit

@objc(iTermPasteViewManagerDelegate)
protocol iTermPasteViewManagerDelegate: NSObjectProtocol {
    func pasteViewManagerDropDownPasteViewVisibilityDidChange()
    func pasteViewManagerUserDidCancel()
    func pasteViewManagerScope() -> iTermVariableScope

    // The user toggled the "send keystrokes to the terminal" control in the paste
    // indicator. When `on`, keystrokes bypass the paste queue and go to the terminal.
    func pasteViewManagerDidSetKeystrokePassthrough(_ on: Bool)
}

/// Shows the progress of a paste: as a component in the session's status bar
/// when it has one, otherwise as a view that drops down from the top of the
/// session's view.
@objc(iTermPasteViewManager)
class iTermPasteViewManager: NSObject {
    @objc var pasteContext: PasteContext?
    @objc var bufferLength: UInt = 0
    @objc weak var delegate: iTermPasteViewManagerDelegate?

    @objc var dropDownPasteViewIsVisible: Bool {
        isDropDownPasteViewVisible
    }

    @objc var remainingLength: Int32 {
        get {
            if let component {
                return component.remainingLength
            }
            return dropDownViewController?.remainingLength ?? 0
        }
        set {
            if let component {
                component.remainingLength = newValue
            } else {
                dropDownViewController?.remainingLength = newValue
            }
        }
    }

    private var isDropDownPasteViewVisible = false
    private var dropDownViewController: PasteViewController?
    private var statusBarController: iTermStatusBarViewController?
    private var component: iTermStatusBarProgressComponent?

    // statusBarController is nil for a session without a status bar; the
    // indicator then drops down in dropdownSuperview.
    @objc(startWithViewForDropdown:statusBarViewController:)
    func start(withViewForDropdown dropdownSuperview: NSView?,
               statusBarViewController statusBarController: iTermStatusBarViewController?) {
        if let statusBarController {
            showInStatusBar(statusBarController)
        } else {
            showDropDown(in: dropdownSuperview)
        }
    }

    @objc func didStop() {
        if dropDownViewController != nil {
            hideDropdown()
        } else {
            hideInStatusBar()
        }
    }

    // Show/hide the "send keystrokes to the terminal" control in whichever paste
    // indicator is currently visible.
    @objc func setWaitingForPrompt(_ waitingForPrompt: Bool) {
        // At most one of these exists, depending on how the paste is shown.
        dropDownViewController?.setWaitingForPrompt(waitingForPrompt)
        component?.setWaitingForPrompt(waitingForPrompt)
    }

    // Shows the “typing is queued” hint, which points at the control that sends
    // keystrokes to the terminal.
    @objc func showKeystrokeQueuedHint() {
        dropDownViewController?.showKeystrokeQueuedHint()
        component?.showKeystrokeQueuedHint()
    }

    @objc func temporaryRightStatusBarComponentDidBecomeAvailable() {
        guard let component else {
            return
        }
        statusBarController?.temporaryRightComponent = component
    }

    // MARK: - Status bar

    @objc(showInStatusBar:)
    private func showInStatusBar(_ statusBar: iTermStatusBarViewController) {
        let knobs = [iTermStatusBarPriorityKey: NSNumber(value: Float.infinity)]
        let configuration: [iTermStatusBarComponentConfigurationKey: Any] = [.knobValues: knobs]
        let component = iTermStatusBarProgressComponent(configuration: configuration,
                                                        scope: delegate?.pasteViewManagerScope())
        self.component = component
        component.progressDelegate = self
        if let pasteContext {
            component.pasteContext = pasteContext
        }
        component.bufferLength = it_narrow(bufferLength, to: Int32.self)

        statusBarController = statusBar
        statusBar.temporaryRightComponent = component
    }

    @objc private func hideInStatusBar() {
        statusBarController?.temporaryRightComponent = nil
        statusBarController = nil
        component = nil
    }

    // MARK: - Dropdown

    @objc private func hideDropdown() {
        dropDownViewController?.close {
            self.delegate?.pasteViewManagerDropDownPasteViewVisibilityDidChange()
        }
        dropDownViewController = nil
        isDropDownPasteViewVisible = false
    }

    @objc(showDropDownInView:)
    private func showDropDown(in superview: NSView?) {
        // PasteViewController.h has no nullability annotations, so Swift imports
        // its initializer as one that can return nil.
        let controller = PasteViewController(context: pasteContext,
                                             length: it_narrow(bufferLength, to: Int32.self),
                                             mini: false)
        dropDownViewController = controller
        if let controller {
            controller.delegate = self
            let size = controller.view.frame.size
            controller.view.frame = NSRect(x: 20,
                                           y: (superview?.frame.size.height ?? 0) - size.height,
                                           width: size.width,
                                           height: size.height)
            superview?.addSubview(controller.view)
            controller.updateFrame()
        }
        isDropDownPasteViewVisible = true
        delegate?.pasteViewManagerDropDownPasteViewVisibilityDidChange()
    }
}

// MARK: - PasteViewControllerDelegate

extension iTermPasteViewManager: PasteViewControllerDelegate {
    func pasteViewControllerDidCancel() {
        delegate?.pasteViewManagerUserDidCancel()
    }

    func pasteViewControllerDidSetKeystrokePassthrough(_ on: Bool) {
        delegate?.pasteViewManagerDidSetKeystrokePassthrough(on)
    }
}

// MARK: - iTermStatusBarProgressComponentDelegate

extension iTermPasteViewManager: iTermStatusBarProgressComponentDelegate {
    func statusBarProgressComponentDidCancel() {
        delegate?.pasteViewManagerUserDidCancel()
    }

    func statusBarProgressComponentDidSetKeystrokePassthrough(_ on: Bool) {
        delegate?.pasteViewManagerDidSetKeystrokePassthrough(on)
    }
}
