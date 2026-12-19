//
//  ToolJobs.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/6/11.
//

import AppKit
import UniformTypeIdentifiers

/// The toolbelt's Jobs tool: a job tree that fills the tool. It starts on
/// pid 1 and the shared process cache, and takes the shell's pid and process
/// info provider from the toolbelt's delegate whenever the toolbelt refreshes
/// the tool and before each periodic refresh of the tree.
@objc(ToolJobs)
class ToolJobs: NSView, ToolbeltTool, NSComboBoxDelegate, NSTableViewDelegate, NSTableViewDataSource {
    private let jobTreeViewController: iTermJobTreeViewController
    // Nothing assigns this list, so it is always nil.
    private var processInfos: [iTermProcessInfo]?
    private var hasShutDown = false
    private var panelController: JobsPanelController?
    private var hostWindowObserver: NSObjectProtocol?
    @objc private var killable = false

    override init(frame: NSRect) {
        jobTreeViewController = iTermJobTreeViewController(processID: 1,
                                                           processInfoProvider: iTermProcessCacheSharedProvider())
        super.init(frame: frame)
        jobTreeViewController.animateChanges = false
        // The toolbelt provides its own background, so suppress the visual
        // effect view (set before -font, which loads the view).
        jobTreeViewController.useVisualEffectView = false
        // Space is at a premium in the toolbelt: anchor the 22pt-tall controls
        // flush to the bottom with 6pt above them and none below.
        jobTreeViewController.toolbarHeight = 28
        jobTreeViewController.controlsBottomMargin = 0
        jobTreeViewController.font = NSFont.it_toolbelt()
        // The session's root pid and provider can change without the toolbelt hearing of it, as
        // a tmux pane on an SSH Integration host's do when its connection starts framing or
        // recovers. Follow them. QA finding F-612.
        jobTreeViewController.willRefresh = { [weak self] treeController in
            self?.update(treeController)
        }
        jobTreeViewController.popOut = { [weak self] _ in
            self?.showPanel()
        }
        addSubview(jobTreeViewController.view)
        relayout()
    }

    // The toolbelt makes only dynamic tools with this initializer, and
    // isDynamic() says that this tool is not one, so nothing calls it.
    required init(frame: NSRect, url: URL?, identifier: String?) {
        it_fatalError("init(frame:url:identifier:) is only for dynamic tools")
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    class func isDynamic() -> Bool {
        return false
    }

    class var supportedProfileTypes: ProfileType {
        return .terminal
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        relayout()
    }

    @objc func relayout() {
        jobTreeViewController.view.frame = bounds
        jobTreeViewController.sizeOutlineViewToFit()
    }

    @objc func shutdown() {
        hasShutDown = true
        closePanel()
    }

    deinit {
        if let hostWindowObserver {
            NotificationCenter.default.removeObserver(hostWindowObserver)
        }
        closePanel()
    }

    // The panel follows this window's session, so it goes away with the window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let hostWindowObserver {
            NotificationCenter.default.removeObserver(hostWindowObserver)
            self.hostWindowObserver = nil
        }
        guard let window else {
            return
        }
        hostWindowObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                                    object: window,
                                                                    queue: nil) { [weak self] _ in
            self?.closePanel()
        }
    }

    private func closePanel() {
        let controller = panelController
        panelController = nil
        controller?.didClose = nil
        controller?.close()
    }

    /// Shows the job tree in a resizable floating panel that follows this
    /// tool's session.
    private func showPanel() {
        if let panelController {
            panelController.show(over: window)
            return
        }
        let provider: ProcessInfoProvider = jobTreeViewController.processInfoProvider ?? iTermProcessCacheSharedProvider()
        let controller = JobsPanelController(pid: jobTreeViewController.pid,
                                             processInfoProvider: provider,
                                             font: NSFont.it_toolbelt(),
                                             willRefresh: { [weak self] treeController in
            self?.update(treeController)
        })
        controller.didClose = { [weak self, weak controller] in
            if let self, self.panelController === controller {
                self.panelController = nil
            }
        }
        panelController = controller
        controller.show(over: window)
    }

    @objc private func fixCursor() {
        if !hasShutDown {
            toolWrapper()?.delegate?.delegate?.toolbeltUpdateMouseCursor()
        }
    }

    override var isFlipped: Bool {
        return true
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        let pid = processInfos?[row].processID ?? 0
        item.setString(String(pid), forType: NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier))
        return item
    }

    func minimumHeight() -> CGFloat {
        return 76
    }

    @objc func updateJobs() {
        update(jobTreeViewController)
        if let panelController {
            update(panelController.jobTreeViewController)
        }
    }

    private func update(_ controller: iTermJobTreeViewController) {
        guard let delegate = toolWrapper()?.delegate?.delegate else {
            return
        }
        // Each setter refreshes the tree only when its value changed.
        let pid = delegate.toolbeltCurrentShellProcessId()
        let provider: ProcessInfoProvider? = delegate.toolbeltCurrentShellProcessInfoProvider()
        if pid != controller.pid || provider !== controller.processInfoProvider {
            DLog("Jobs tool: pid \(pid) from provider \(provider.map { "\($0)" } ?? "(null)") (has it: \(provider?.processInfo(for: pid) != nil ? 1 : 0))")
        }
        controller.pid = pid
        controller.processInfoProvider = provider
    }
}
