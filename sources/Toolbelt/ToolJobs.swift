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
        jobTreeViewController.willRefresh = { [weak self] _ in
            self?.updateJobs()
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
        guard let delegate = toolWrapper()?.delegate?.delegate else {
            return
        }
        // Each setter refreshes the tree only when its value changed.
        let pid = delegate.toolbeltCurrentShellProcessId()
        let provider: ProcessInfoProvider? = delegate.toolbeltCurrentShellProcessInfoProvider()
        if pid != jobTreeViewController.pid || provider !== jobTreeViewController.processInfoProvider {
            DLog("Jobs tool: pid \(pid) from provider \(provider.map { "\($0)" } ?? "(null)") (has it: \(provider?.processInfo(for: pid) != nil ? 1 : 0))")
        }
        jobTreeViewController.pid = pid
        jobTreeViewController.processInfoProvider = provider
    }
}
