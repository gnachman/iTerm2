//
//  iTermShellIntegrationSecondPageViewController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/22/19.
//

import Cocoa

// The shell integration installer's second page, where the user chooses
// between downloading and running the installer and the internet-free
// install. iTermShellIntegrationWindowController.xib instantiates it by its
// Objective-C name, connects its view and its delegate, and points the two
// choice buttons at its actions.
@objc(iTermShellIntegrationSecondPageViewController)
class iTermShellIntegrationSecondPageViewController: NSViewController, iTermShellIntegrationInstallerViewController {
    @IBOutlet weak var shellInstallerDelegate: iTermShellIntegrationInstallerDelegate?

    override func awakeFromNib() {
        super.awakeFromNib()
        fitChoiceButtonsToTitles()
    }

    // A translation of the two choice buttons can be wider than the English. Widen both to the
    // widest title, move the descriptions to their right over by the same amount, and widen the
    // page to make room (the window is fitted to the page when it is shown). Then widen any
    // right-aligned button, like Cancel, whose title doesn't fit, keeping its right edge.
    //
    // Frames are read through origin and size rather than CGRect's minX, maxX and width, which
    // standardize a rectangle with a negative size first, so that the arithmetic is the same as
    // NSMinX, NSMaxX and NSWidth.
    @objc func fitChoiceButtonsToTitles() {
        let view = self.view
        let buttons = view.subviews.compactMap { $0 as? NSButton }.filter {
            $0.action == #selector(downloadAndRun(_:)) || $0.action == #selector(sendShellCommands(_:))
        }
        var currentWidth: CGFloat = 0
        var neededWidth: CGFloat = 0
        var buttonsMaxX: CGFloat = 0
        for button in buttons {
            currentWidth = max(currentWidth, button.frame.size.width)
            neededWidth = max(neededWidth, ceil(button.cell?.cellSize.width ?? 0))
            buttonsMaxX = max(buttonsMaxX, button.frame.origin.x + button.frame.size.width)
        }
        let delta = neededWidth - currentWidth
        if !buttons.isEmpty && delta > 0 {
            DLog("Widen installer choice buttons by \(delta)")
            // Autoresizing moves the right-aligned buttons and widens the text at the top.
            var viewFrame = view.frame
            viewFrame.size.width += delta
            view.frame = viewFrame
            for button in buttons {
                var frame = button.frame
                frame.size.width = neededWidth
                button.frame = frame
            }
            for subview in view.subviews where subview is NSTextField && subview.frame.origin.x >= buttonsMaxX {
                var frame = subview.frame
                frame.origin.x += delta
                subview.frame = frame
            }
        }
        for subview in view.subviews {
            guard let button = subview as? NSButton,
                  button.autoresizingMask.contains(.minXMargin) else {
                continue
            }
            var frame = button.frame
            let width = ceil(button.cell?.cellSize.width ?? 0)
            if width > frame.size.width {
                frame.origin.x = frame.origin.x + frame.size.width - width
                frame.size.width = width
                button.frame = frame
            }
        }
    }

    @objc(setBusy:)
    func setBusy(_ busy: Bool) {
    }

    @IBAction func downloadAndRun(_ sender: Any?) {
        shellInstallerDelegate?.shellIntegrationInstallerConfirmDownloadAndRun()
    }

    @IBAction func sendShellCommands(_ sender: Any?) {
        shellInstallerDelegate?.shellIntegrationInstallerSendShellCommands(-1)
    }
}
