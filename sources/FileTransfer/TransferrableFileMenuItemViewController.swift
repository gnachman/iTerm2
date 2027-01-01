//
//  TransferrableFileMenuItemViewController.swift
//  iTerm
//
//  Created by George Nachman on 12/23/13.
//

import AppKit

// The controller of one file transfer's item in the Downloads or Uploads menu. FileTransferManager
// makes the menu item and its submenu with this controller as the target of every action, and
// calls update whenever the transfer's state changes. The controller owns the item's view: a
// selection background with a TransferrableFileMenuItemView on top of it.
@objc(TransferrableFileMenuItemViewController)
class TransferrableFileMenuItemViewController: NSViewController, NSMenuItemValidation {
    private static let width: CGFloat = 300
    private static let height: CGFloat = 63
    // The height of the item while it shows no progress bar.
    private static let collapsedHeight: CGFloat = 51

    @objc var transferrableFile: TransferrableFile?
    @objc var stopSubItem: NSMenuItem?
    @objc var showInFinderSubItem: NSMenuItem?
    @objc var removeFromListSubItem: NSMenuItem?
    @objc var openSubItem: NSMenuItem?

    // Whether the Downloads or Uploads menu was opened for this transfer already. It is opened at
    // most once, the first time the transfer is seen transferring or failed.
    private var hasOpenedMenu = false
    // The selection background, which contentView shows while its menu item is highlighted.
    private let effectView: NSVisualEffectView
    private let contentView: TransferrableFileMenuItemView

    @objc(initWithTransferrableFile:)
    init(transferrableFile: TransferrableFile?) {
        self.transferrableFile = transferrableFile
        let effectView = NSVisualEffectView(frame: NSRect(x: 5,
                                                          y: 0,
                                                          width: Self.width - 10,
                                                          height: Self.height))
        effectView.material = .selection
        effectView.wantsLayer = true
        effectView.blendingMode = .behindWindow
        effectView.isEmphasized = true
        effectView.layer?.cornerRadius = 4
        effectView.layer?.masksToBounds = true
        effectView.state = .active
        effectView.autoresizingMask = [.width, .height]
        self.effectView = effectView
        contentView = TransferrableFileMenuItemView(frame: NSRect(x: 0,
                                                                 y: 0,
                                                                 width: Self.width,
                                                                 height: Self.height),
                                                    effectView: effectView)
        contentView.autoresizingMask = [.width, .height]
        super.init(nibName: nil, bundle: nil)
        view.autoresizesSubviews = true
        view.addSubview(effectView)
        view.addSubview(contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) is not supported")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let action = menuItem.action
        if action == #selector(itemSelected(_:)) {
            return true
        }
        let status = transferrableFile?.status ?? .unstarted
        if action == #selector(stop(_:)) {
            return status == .starting || status == .transferring
        }
        if action == #selector(showInFinder(_:)) {
            guard let path = transferrableFile?.localPath(), Self.fileURL(path: path) != nil else {
                return false
            }
            return status == .finishedSuccessfully
        }
        if action == #selector(removeFromList(_:)) {
            return (status == .finishedSuccessfully ||
                    status == .finishedWithError ||
                    status == .cancelled)
        }
        if action == #selector(open(_:)) {
            return status == .finishedSuccessfully
        }
        if action == #selector(getInfo(_:)) {
            return true
        }
        return false
    }

    // NSURL makes no file URL from some paths, such as an empty one or one containing a NUL
    // character, although Swift imports its initializer as one that cannot fail. Keeping the
    // result in an optional lets that nil be seen.
    private static func fileURL(path: String) -> NSURL? {
        let url: NSURL? = NSURL(fileURLWithPath: path)
        return url
    }

    private func showMenu() {
        guard let transferrableFile else {
            return
        }
        if transferrableFile.suppressesAutomaticMenu {
            DLog("Automatic menu suppressed")
            return
        }
        if !hasOpenedMenu {
            if transferrableFile.isDownloading() {
                FileTransferManager.sharedInstance()?.openDownloadsMenu()
            } else {
                FileTransferManager.sharedInstance()?.openUploadsMenu()
            }
            hasOpenedMenu = true
        }
    }

    @objc func update() {
        let view = contentView
        view.filename = transferrableFile?.shortName()
        view.subheading = transferrableFile?.subheading()
        let fileSize = transferrableFile?.fileSize ?? 0
        view.size = numericCast(fileSize)
        if fileSize > 0 {
            let bytesTransferred = transferrableFile?.bytesTransferred ?? 0
            view.progressIndicator?.fraction = Double(bytesTransferred) / Double(fileSize)
            view.progressIndicator?.needsDisplay = true
        }
        view.bytesTransferred = it_narrow(transferrableFile?.bytesTransferred ?? 0, to: Int64.self)
        switch transferrableFile?.status ?? .unstarted {
        case .unstarted, .starting:
            view.statusMessage = NSLocalizedString("TransferrableFileMenu.Starting",
                                                   tableName: nil,
                                                   bundle: .main,
                                                   value: "Starting…",
                                                   comment: "Status message shown while a transfer is starting")
            collapse()

        case .transferring:
            expand()
            view.progressIndicator?.isHidden = fileSize < 0
            if transferrableFile?.isDownloading() ?? false {
                view.statusMessage = NSLocalizedString("TransferrableFileMenu.Downloading",
                                                       tableName: nil,
                                                       bundle: .main,
                                                       value: "Downloading…",
                                                       comment: "Status message shown while a file is downloading")
            } else {
                view.statusMessage = NSLocalizedString("TransferrableFileMenu.Uploading",
                                                       tableName: nil,
                                                       bundle: .main,
                                                       value: "Uploading…",
                                                       comment: "Status message shown while a file is uploading")
            }
            showMenu()

        case .finishedSuccessfully:
            collapse()
            if let note = transferrableFile?.completionNote, !note.isEmpty {
                // Such as a folder download that left out files it couldn't read (F-721).
                // Get Info shows the note itself.
                view.statusMessage = NSLocalizedString("TransferrableFileMenu.FinishedIncomplete",
                                                       tableName: nil,
                                                       bundle: .main,
                                                       value: "Finished, with some items left out",
                                                       comment: "Status text for a folder download that finished but left out files or folders it could not read")
            } else {
                view.statusMessage = NSLocalizedString("TransferrableFileMenu.Finished",
                                                       tableName: nil,
                                                       bundle: .main,
                                                       value: "Finished",
                                                       comment: "Status text for a transfer that finished successfully")
            }

        case .finishedWithError:
            collapse()
            view.statusMessage = NSLocalizedString("TransferrableFileMenu.MessageFailed",
                                                   tableName: nil,
                                                   bundle: .main,
                                                   value: "Failed",
                                                   comment: "Status message shown for a failed transfer")
            showMenu()

        case .cancelling:
            expand()
            view.statusMessage = NSLocalizedString("TransferrableFileMenu.MessageCancelling",
                                                   tableName: nil,
                                                   bundle: .main,
                                                   value: "Cancelling…",
                                                   comment: "Status message shown while a transfer is being cancelled")

        case .cancelled:
            collapse()
            view.statusMessage = NSLocalizedString("TransferrableFileMenu.MessageCancelled",
                                                   tableName: nil,
                                                   bundle: .main,
                                                   value: "Cancelled",
                                                   comment: "Status message shown for a cancelled transfer")

        @unknown default:
            // A status this controller does not know leaves the status message as it was.
            break
        }
        view.needsDisplay = true
    }

    private func collapse() {
        contentView.progressIndicator?.isHidden = true
        view.frame = NSRect(x: 0, y: 0, width: view.frame.width, height: Self.collapsedHeight)
    }

    private func expand() {
        contentView.progressIndicator?.isHidden = false
        view.frame = NSRect(x: 0, y: 0, width: view.frame.width, height: Self.height)
    }

    // The action of the transfer's own menu item. Selecting the item does nothing but log.
    @objc(itemSelected:)
    func itemSelected(_ sender: Any?) {
        NSLog("Click")
    }

    @objc(stop:)
    func stop(_ sender: Any?) {
        transferrableFile?.stop()
    }

    @objc(showInFinder:)
    func showInFinder(_ sender: Any?) {
        guard let path = transferrableFile?.localPath() else {
            DLog("No local path to show in Finder")
            return
        }
        if let url = Self.fileURL(path: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url as URL])
        }
    }

    @objc(removeFromList:)
    func removeFromList(_ sender: Any?) {
        FileTransferManager.sharedInstance()?.removeItem(self)
    }

    @objc(open:)
    func open(_ sender: Any?) {
        guard let path = transferrableFile?.localPath() else {
            DLog("No local path to open")
            return
        }
        if let url = Self.fileURL(path: path) {
            NSWorkspace.shared.open(url as URL)
        }
    }

    // The status line of the Get Info summary. It describes the transfer's current status.
    private func stringForStatus() -> String {
        switch transferrableFile?.status ?? .unstarted {
        case .unstarted:
            return NSLocalizedString("TransferrableFileMenu.StatusUnstarted",
                                     tableName: nil,
                                     bundle: .main,
                                     value: "Unstarted",
                                     comment: "Status text for a transfer that has not started")
        case .starting:
            return NSLocalizedString("TransferrableFileMenu.StatusStarting",
                                     tableName: nil,
                                     bundle: .main,
                                     value: "Starting",
                                     comment: "Status text for a transfer that is starting")
        case .transferring:
            return NSLocalizedString("TransferrableFileMenu.StatusTransferring",
                                     tableName: nil,
                                     bundle: .main,
                                     value: "Transferring",
                                     comment: "Status text for a transfer that is in progress")
        case .finishedSuccessfully:
            if let note = transferrableFile?.completionNote, !note.isEmpty {
                return String(format: NSLocalizedString("TransferrableFileMenu.FinishedWithNote",
                                                        tableName: nil,
                                                        bundle: .main,
                                                        value: "Finished. %@",
                                                        comment: "Status text for a transfer that finished but has something to report, such as files left out of a folder download; %@ is a complete sentence describing it"),
                              note)
            }
            return NSLocalizedString("TransferrableFileMenu.Finished",
                                     tableName: nil,
                                     bundle: .main,
                                     value: "Finished",
                                     comment: "Status text for a transfer that finished successfully")
        case .finishedWithError:
            // A %@ given nil prints “(null)”, which is what the summary shows for a failure with no
            // error text.
            return String(format: NSLocalizedString("TransferrableFileMenu.FailedWithError",
                                                    tableName: nil,
                                                    bundle: .main,
                                                    value: "Failed with error “%@”",
                                                    comment: "Status text for a failed transfer; %@ is the error message"),
                          transferrableFile?.error() ?? "(null)")
        case .cancelling:
            return NSLocalizedString("TransferrableFileMenu.WaitingToCancel",
                                     tableName: nil,
                                     bundle: .main,
                                     value: "Waiting to cancel",
                                     comment: "Status text for a transfer that is waiting to be canceled")
        case .cancelled:
            return NSLocalizedString("TransferrableFileMenu.Canceled",
                                     tableName: nil,
                                     bundle: .main,
                                     value: "Canceled by user",
                                     comment: "Status text for a transfer that was canceled by the user")
        @unknown default:
            return ""
        }
    }

    @objc(getInfo:)
    func getInfo(_ sender: Any?) {
        var extra = ""
        if let destination = transferrableFile?.destination() {
            extra = String(format: NSLocalizedString("TransferrableFileMenu.Destination",
                                                     tableName: nil,
                                                     bundle: .main,
                                                     value: "\nDestination: %@",
                                                     comment: "Line in the transfer summary showing the destination; %@ is the path"),
                           destination)
        } else if let localPath = transferrableFile?.localPath() {
            extra = String(format: NSLocalizedString("TransferrableFileMenu.LocalPath",
                                                     tableName: nil,
                                                     bundle: .main,
                                                     value: "\nLocal path: %@",
                                                     comment: "Line in the transfer summary showing the local path; %@ is the path"),
                           localPath)
        }
        // A %@ given nil prints “(null)”, which is what the summary shows for a transfer with no
        // display name.
        let text = String(format: NSLocalizedString("TransferrableFileMenu.InfoText",
                                                    tableName: nil,
                                                    bundle: .main,
                                                    value: "%1$@\n\nStatus: %2$@%3$@",
                                                    comment: "Body of the file transfer summary; first %@ is the display name, second %@ is the status, third %@ is extra path info"),
                          transferrableFile?.displayName() ?? "(null)",
                          stringForStatus(),
                          extra)
        iTermWarning.show(withTitle: text,
                          actions: [iTermLocalizedOK()],
                          accessory: nil,
                          identifier: nil,
                          silenceable: .kiTermWarningTypePersistent,
                          heading: NSLocalizedString("TransferrableFileMenu.SummaryTitle",
                                                     tableName: nil,
                                                     bundle: .main,
                                                     value: "File Transfer Summary",
                                                     comment: "Title of the dialog summarizing a file transfer"),
                          window: nil)
    }

    @objc func timeSinceLastStatusChange() -> TimeInterval {
        return Date.timeIntervalSinceReferenceDate - (transferrableFile?.timeOfLastStatusChange() ?? 0)
    }
}
