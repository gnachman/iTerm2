//
//  iTermQuickLookController.swift
//  iTerm2SharedARC
//
//  Simplifies displaying a Quick Look panel: it holds the files to show and
//  acts as the shared panel's data source and delegate.
//

import AppKit
import QuickLookUI

// QLPreviewPanel answers this message, which it does not declare publicly.
// Given any preview item, it moves the panel to appear beneath the mouse
// pointer.
@objc private protocol iTermQuickLookPanelPositioning {
    @objc(setPositionNearPreviewItem:)
    func setPositionNearPreviewItem(_ item: QLPreviewItem?)
}

@objc(iTermQuickLookController)
class iTermQuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    // The files to show, in the order they were added. It stays nil until the
    // first one is added.
    @objc private var files: [NSURL]?

    // Where the panel zooms from, in screen coordinates.
    @objc private var sourceRect = NSRect.zero

    // Hides the shared panel if it exists and is on screen, whichever
    // controller is showing it.
    @objc(dismissSharedPanel)
    static func dismissSharedPanel() {
        if QLPreviewPanel.sharedPreviewPanelIfExists()?.isVisible ?? false {
            QLPreviewPanel.shared()?.orderOut(nil)
        }
    }

    // Adds a file to the list of files to display. Call this before
    // -showWithSourceRect:controller:, not after.
    @objc(addURL:)
    func addURL(_ url: NSURL?) {
        guard let url else {
            it_fatalError("-[iTermQuickLookController addURL:] was given nil")
        }
        if files == nil {
            files = [url]
        } else {
            files?.append(url)
        }
    }

    // Opens the panel. sourceRect is in screen coordinates and is where the
    // panel opens from.
    @objc(showWithSourceRect:controller:)
    func show(withSourceRect sourceRect: NSRect, controller: AnyObject?) {
        self.sourceRect = sourceRect
        guard let panel = QLPreviewPanel.shared() else {
            return
        }
        if panel.currentController.map({ $0 as AnyObject }) === controller {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
        } else {
            panel.updateController()
        }

        // This undocumented message makes the panel appear beneath the mouse
        // pointer. The item makes no difference, and NSURL is a preview item,
        // so any URL serves.
        (panel as AnyObject).setPositionNearPreviewItem?(NSURL(string: "http://example.com/"))

        panel.makeKeyAndOrderFront(nil)
    }

    // Closes the panel if it is showing this controller's files.
    @objc(close)
    func close() {
        guard let panel = QLPreviewPanel.sharedPreviewPanelIfExists() else {
            return
        }
        if panel.isVisible && panel.delegate === self {
            panel.orderOut(nil)
        }
    }

    // Takes over the delegate and data source of the shared panel. Call this
    // only when the window this controller belongs to is already the panel's
    // controller.
    @objc(takeControl)
    func takeControl() {
        guard let panel = QLPreviewPanel.shared() else {
            return
        }
        if panel.delegate !== self || (panel.dataSource as AnyObject?) !== self {
            panel.delegate = self
            panel.dataSource = self
            panel.reloadData()
        }
    }

    // MARK: - QLPreviewPanelDataSource

    func numberOfPreviewItems(in panel: QLPreviewPanel?) -> Int {
        return files?.count ?? 0
    }

    func previewPanel(_ panel: QLPreviewPanel?, previewItemAt index: Int) -> QLPreviewItem? {
        guard let files else {
            return nil
        }
        return files[index]
    }

    // MARK: - QLPreviewPanelDelegate

    // Escape closes the panel.
    func previewPanel(_ panel: QLPreviewPanel?, handle event: NSEvent?) -> Bool {
        guard let event, event.type == .keyDown else {
            return false
        }
        // The key's characters are compared as UTF-16 code units.
        guard let characters = event.charactersIgnoringModifiers,
              characters.utf16.elementsEqual([27]) else {
            return false
        }
        close()
        return true
    }

    // The rectangle on screen from which the panel zooms.
    func previewPanel(_ panel: QLPreviewPanel?, sourceFrameOnScreenFor item: QLPreviewItem?) -> NSRect {
        return sourceRect
    }

    // The image shown during the transition into the panel: the Finder icon
    // of the item's file. The content rectangle is left as the panel set it.
    func previewPanel(_ panel: QLPreviewPanel?,
                      transitionImageFor item: QLPreviewItem?,
                      // SWIFT-MIGRATION-UNSAFE(system): QLPreviewPanelDelegate's -previewPanel:transitionImageForPreviewItem:contentRect: passes the content rectangle by pointer, so implementing the method takes one.
                      contentRect: UnsafeMutablePointer<NSRect>?) -> Any? {
        // The path is NSURL's: a URL bridged from an NSURL bridges back to
        // that same NSURL. A URL with no path, such as a mailto: URL, gets the
        // icon for the empty path, the same generic icon NSWorkspace gives
        // for a path that does not exist.
        let path = (item?.previewItemURL as NSURL?)?.path ?? ""
        return NSWorkspace.shared.icon(forFile: path)
    }

    // A window that controls the panel passes these messages on.
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel?) {
        panel?.delegate = self
        panel?.dataSource = self
        panel?.reloadData()
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel?) {
    }
}
