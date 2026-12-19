//
//  JobsPanelController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/19/26.
//

import AppKit

/// A resizable panel that shows a job tree, for when the Jobs tool in the
/// toolbelt is too narrow to read. It is a child window of the terminal window
/// whose toolbelt opened it, so it stays above that window and hides, moves,
/// and changes spaces with it (e.g. when a hotkey window is dismissed). Its
/// owner keeps the tree's pid and process info provider current through
/// `willRefresh`.
class JobsPanelController: NSWindowController, NSWindowDelegate {
    let jobTreeViewController: iTermJobTreeViewController

    /// Called when the user closes the panel.
    var didClose: (() -> Void)?

    init(pid: pid_t,
         processInfoProvider: ProcessInfoProvider,
         font: NSFont,
         willRefresh: @escaping (iTermJobTreeViewController) -> Void) {
        jobTreeViewController = iTermJobTreeViewController(processID: pid,
                                                           processInfoProvider: processInfoProvider)
        jobTreeViewController.willRefresh = willRefresh
        jobTreeViewController.font = font

        let contentRect = NSRect(x: 0, y: 0, width: 480, height: 360)
        let panel = NSPanel(contentRect: contentRect,
                            styleMask: [.titled, .closable, .resizable, .utilityWindow],
                            backing: .buffered,
                            defer: true)
        // Same title as the Jobs tool in the toolbelt.
        panel.title = String(localized: "Toolbelt.Tool.Jobs",
                             defaultValue: "Jobs",
                             comment: "Name of the Jobs toolbelt tool")
        // As a child window it stays above its parent. It should not float
        // above other windows or vanish while its parent is still showing.
        panel.isFloatingPanel = false
        panel.level = .normal
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 240, height: 120)
        // Host the tree's view the way the toolbelt does, as a subview that is
        // laid out by hand, so it fills the panel as it resizes.
        let container = JobsPanelContentView(frame: contentRect,
                                             jobTreeViewController: jobTreeViewController)
        panel.contentView = container
        super.init(window: panel)
        panel.delegate = self
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Shows the panel as a child of `parentWindow`. The first time, it is
    /// centered on `parentWindow`.
    func show(over parentWindow: NSWindow?) {
        guard let window else {
            return
        }
        if let parentWindow, window.parent !== parentWindow {
            if !window.isVisible {
                var frame = window.frame
                frame.origin = NSPoint(x: parentWindow.frame.midX - frame.width / 2,
                                       y: parentWindow.frame.midY - frame.height / 2)
                window.setFrame(frame, display: false)
            }
            window.parent?.removeChildWindow(window)
            parentWindow.addChildWindow(window, ordered: .above)
        }
        showWindow(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let window, let parent = window.parent {
            parent.removeChildWindow(window)
        }
        // Let -[NSWindow close] finish before the owner releases this controller
        // and its panel.
        guard let didClose else {
            return
        }
        DispatchQueue.main.async {
            didClose()
        }
    }
}

/// The panel's content view. It keeps the job tree's view filling its bounds.
private class JobsPanelContentView: NSView {
    private let jobTreeViewController: iTermJobTreeViewController

    init(frame: NSRect, jobTreeViewController: iTermJobTreeViewController) {
        self.jobTreeViewController = jobTreeViewController
        super.init(frame: frame)
        addSubview(jobTreeViewController.view)
        relayout()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        relayout()
    }

    private func relayout() {
        jobTreeViewController.view.frame = bounds
        jobTreeViewController.sizeOutlineViewToFit()
    }
}
