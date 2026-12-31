//
//  iTermScriptTemplatePickerWindowController.swift
//  iTerm2
//
//  Created by George Nachman on 4/26/18.
//

import AppKit

// The kind of Python environment a new script gets.
@objc enum iTermScriptEnvironment: Int {
    // Nothing was chosen: the picker was canceled.
    case none
    // The script uses only the iterm2 library from the shared runtime.
    case basic
    // The script gets its own Python environment, where it can install
    // other PyPI packages.
    case privateEnvironment
}

// The template a new script starts from.
@objc enum iTermScriptTemplate: Int {
    // Nothing was chosen: the picker was canceled.
    case none
    // A script that performs actions and terminates.
    case simple
    // A script that keeps running and responds to notifications.
    case daemon
}

// Told when the user clicks a selectable box.
@objc(iTermSelectableBoxDelegate)
protocol iTermSelectableBoxDelegate: NSObjectProtocol {
    func didSelectSelectableBox(_ box: iTermSelectableBox)
}

// A box that acts as one large button. While the mouse button is held down
// over it, its selection effect view highlights it. A single click tells
// the delegate that the box was selected.
@objc(iTermSelectableBox)
class iTermSelectableBox: NSBox {
    @IBOutlet weak var delegate: iTermSelectableBoxDelegate?

    // A visual effect view that fills the box and is shown only while the
    // mouse button is down over the box. The xib connects it by this name.
    @IBOutlet @objc(_selectionEffect) var selectionEffect: NSVisualEffectView?

    override func awakeFromNib() {
        selectionEffect?.material = .selection
        selectionEffect?.blendingMode = .withinWindow
        selectionEffect?.state = .active
        selectionEffect?.isHidden = true
    }

    override func mouseDown(with event: NSEvent) {
        selectionEffect?.isHidden = false
    }

    override func mouseUp(with event: NSEvent) {
        selectionEffect?.isHidden = true
        if event.clickCount == 1 {
            delegate?.didSelectSelectableBox(self)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}

// The panel that Scripts > New Python Script shows to choose how a new
// script is made. The first page offers the two environments; choosing one
// slides in the second page, which offers the two templates. Choosing a
// template or pressing Cancel stops the modal session the caller runs for
// the panel's window, and the caller then reads the two choices. Cancel
// sets both choices back to none.
//
// The controller is the File's Owner of
// iTermScriptTemplatePickerWindowController.xib and the delegate of its four
// selectable boxes.
@objc(iTermScriptTemplatePickerWindowController)
class iTermScriptTemplatePickerWindowController: NSWindowController, iTermSelectableBoxDelegate {
    // The page that offers the environments. It is in the window when the
    // nib loads.
    @IBOutlet @objc(_environmentView) var environmentView: NSView?

    // The page that offers the templates. It is a top-level object of the
    // nib, outside the window until an environment is chosen, so this
    // reference is what keeps it alive.
    @IBOutlet @objc(_templateView) var templateView: NSView?

    // The four choices. The xib connects them by these names.
    @IBOutlet @objc(_basic) var basic: iTermSelectableBox?
    @IBOutlet @objc(_pyenv) var pyenv: iTermSelectableBox?
    @IBOutlet @objc(_simple) var simple: iTermSelectableBox?
    @IBOutlet @objc(_daemon) var daemon: iTermSelectableBox?

    private var cursor: NSCursor?
    private var selectedEnvironmentStorage = iTermScriptEnvironment.none
    private var selectedTemplateStorage = iTermScriptTemplate.none

    // The environment chosen on the first page, or none.
    @objc var selectedEnvironment: iTermScriptEnvironment {
        return selectedEnvironmentStorage
    }

    // The template chosen on the second page, or none.
    @objc var selectedTemplate: iTermScriptTemplate {
        return selectedTemplateStorage
    }

    override func windowDidLoad() {
        super.windowDidLoad()
        let arrow = NSCursor.arrow
        cursor = arrow
        // Every view's bounds, in its own coordinates, becomes an arrow
        // cursor rectangle of the content view. The unannotated block
        // parameter imports as optional; the hierarchy never holds nil.
        window?.contentView?.enumerateHierarchy { [weak self] view in
            self?.window?.contentView?.addCursorRect(view?.bounds ?? .zero, cursor: arrow)
        }
        if let basic {
            basic.addTrackingRect(basic.bounds, owner: basic, userData: nil, assumeInside: false)
        }
        if let pyenv {
            pyenv.addTrackingRect(pyenv.bounds, owner: pyenv, userData: nil, assumeInside: false)
        }
    }

    // Puts the template page just right of the environment page and slides
    // both left by the environment page's width.
    @objc func showTemplateView() {
        let environmentFrame = environmentView?.frame ?? .zero
        if let templateView {
            var frame = templateView.frame
            frame.origin.x = environmentFrame.size.width
            frame.origin.y = environmentFrame.origin.y
            templateView.frame = frame
            window?.contentView?.addSubview(templateView)
        }

        NSView.it_animate(withDuration: 0.25,
                          animations: {
            if let environmentView = self.environmentView {
                var frame = environmentView.frame
                frame.origin.x -= frame.size.width
                environmentView.animator().frame = frame
            }
            if let templateView = self.templateView {
                var frame = templateView.frame
                frame.origin.x = 0
                templateView.animator().frame = frame
            }
        },
                          completion: nil)
    }

    // MARK: - Actions

    @objc func basicEnvironment(_ sender: Any?) {
        selectedEnvironmentStorage = .basic
        showTemplateView()
    }

    @objc func fullEnvironment(_ sender: Any?) {
        selectedEnvironmentStorage = .privateEnvironment
        showTemplateView()
    }

    @objc func simpleTemplate(_ sender: Any?) {
        selectedTemplateStorage = .simple
        NSApplication.shared.stopModal()
    }

    @objc func daemonTemplate(_ sender: Any?) {
        selectedTemplateStorage = .daemon
        NSApplication.shared.stopModal()
    }

    @IBAction func cancel(_ sender: Any?) {
        selectedTemplateStorage = .none
        selectedEnvironmentStorage = .none
        NSApplication.shared.stopModal()
    }

    func didSelectSelectableBox(_ box: iTermSelectableBox) {
        if box === basic {
            basicEnvironment(box)
        } else if box === pyenv {
            fullEnvironment(box)
        } else if box === simple {
            simpleTemplate(box)
        } else if box === daemon {
            daemonTemplate(box)
        }
    }
}
