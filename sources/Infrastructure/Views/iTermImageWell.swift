//
//  iTermImageWell.swift
//  iTerm2
//
//  Created by George Nachman on 12/17/14.
//

import AppKit

@objc(iTermImageWellDelegate)
protocol iTermImageWellDelegate: NSObjectProtocol {
    @objc(imageWellDidClick:)
    func imageWellDidClick(_ imageWell: iTermImageWell)

    @objc(imageWellDidPerformDropOperation:filename:)
    func imageWellDidPerformDropOperation(_ imageWell: iTermImageWell, filename: String)
}

/// An image view that shows a picture its delegate stored for a file: a click asks the delegate
/// to choose a file, and a dropped image file (or a folder, when `acceptsFolders` is set) is
/// reported to the delegate by path instead of being shown as dropped. When it wakes from a nib
/// it registers for file drops and shows an overlay inviting a click.
@objc(iTermImageWell)
class iTermImageWell: NSImageView {
    @IBOutlet @objc weak var delegate: iTermImageWellDelegate?

    /// When true, dropping a folder is accepted and the delegate is told the folder's path.
    /// NSImageView accepts only image files, so without this a folder drop is refused.
    @objc var acceptsFolders = false

    /// The blurred background behind the overlay label, made in awakeFromNib; nil for a well made in code.
    private var effectView: NSVisualEffectView?
    /// The overlay text inviting a click, made in awakeFromNib; nil for a well made in code.
    private var overlayLabel: NSTextField?

    override func awakeFromNib() {
        super.awakeFromNib()
        registerForDraggedTypes(registeredDraggedTypes + [.fileURL])
        wantsLayer = true
        layer?.borderColor = NSColor.white.cgColor
        layer?.borderWidth = 2.0
        layer?.cornerRadius = 6.0

        let effectView = NSVisualEffectView(frame: .zero)
        effectView.material = .hudWindow
        effectView.blendingMode = .withinWindow
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 4.0
        addSubview(effectView)
        self.effectView = effectView

        let overlayLabel = NSTextField(frame: .zero)
        overlayLabel.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        overlayLabel.textColor = .textColor
        overlayLabel.alignment = .center
        overlayLabel.drawsBackground = false
        overlayLabel.isBordered = false
        overlayLabel.isEditable = false
        overlayLabel.isSelectable = false
        addSubview(overlayLabel)
        self.overlayLabel = overlayLabel

        updateOverlayText()
    }

    override func layout() {
        super.layout()

        let paddingX: CGFloat = 4.0
        let paddingY: CGFloat = 4.0
        let textSize = overlayLabel?.fittingSize ?? .zero
        let bounds = self.bounds
        let labelFrame = NSRect(x: (bounds.width - textSize.width) / 2,
                                y: (bounds.height - textSize.height) / 2,
                                width: textSize.width,
                                height: textSize.height)
        let effectFrame = NSRect(x: labelFrame.origin.x - paddingX,
                                 y: labelFrame.origin.y - paddingY,
                                 width: labelFrame.size.width + 2 * paddingX,
                                 height: labelFrame.size.height + 2 * paddingY)

        overlayLabel?.frame = labelFrame
        effectView?.frame = effectFrame

        let tooNarrow = bounds.size.width < 250
        overlayLabel?.isHidden = tooNarrow
        effectView?.isHidden = tooNarrow
    }

    /// Setting the image also updates the overlay's invitation to set or change it.
    override var image: NSImage? {
        get {
            return super.image
        }
        set {
            super.image = newValue
            updateOverlayText()
        }
    }

    private func updateOverlayText() {
        if image == nil {
            overlayLabel?.stringValue = NSLocalizedString("ImageWell.NoImageSelected",
                                                          tableName: nil,
                                                          bundle: .main,
                                                          value: "No Image Selected\u{2009}\u{2014}\u{2009}Click to set",
                                                          comment: "Image well overlay when no image is set")
        } else {
            overlayLabel?.stringValue = NSLocalizedString("ImageWell.ClickToChange",
                                                          tableName: nil,
                                                          bundle: .main,
                                                          value: "Click to change",
                                                          comment: "Image well overlay when an image is set")
        }
        needsLayout = true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if acceptsFolders && draggedFolderURL(sender) != nil {
            return .copy
        }
        if !hasFileURL(sender) {
            // Image data alone (or a file promise) would change the picture with no file for the
            // delegate to store.
            return []
        }
        return super.draggingEntered(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if acceptsFolders && draggedFolderURL(sender) != nil {
            return true
        }
        if !hasFileURL(sender) {
            return false
        }
        return super.prepareForDragOperation(sender)
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        // NSImageView would show the dropped image here, after the delegate has shown what it
        // stored for it (fitted to the window, say). The delegate shows what is dropped, so the
        // picture is left as the delegate made it.
    }

    /// Pasteboard reading options that read file URLs and skip every other kind of URL.
    private static var fileURLsOnly: [NSPasteboard.ReadingOptionKey: Any] {
        return [.urlReadingFileURLsOnly: true]
    }

    private func hasFileURL(_ draggingInfo: NSDraggingInfo) -> Bool {
        return draggingInfo.draggingPasteboard.canReadObject(forClasses: [NSURL.self],
                                                             options: Self.fileURLsOnly)
    }

    // MARK: - Editing

    // The picture shows what the delegate stored, so it is not edited in place: an editable image
    // view would otherwise clear or replace it with no file for the delegate to store.

    @objc(delete:)
    func delete(_ sender: Any?) {
    }

    @objc(cut:)
    func cut(_ sender: Any?) {
    }

    @objc(paste:)
    func paste(_ sender: Any?) {
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else {
            return false
        }
        if action == #selector(delete(_:)) || action == #selector(cut(_:)) || action == #selector(paste(_:)) {
            return false
        }
        return responds(to: action)
    }

    override func performDragOperation(_ draggingInfo: NSDraggingInfo) -> Bool {
        if acceptsFolders, let folderURL = draggedFolderURL(draggingInfo) {
            // A file URL always has a path, so the delegate is always told.
            if let path = folderURL.path {
                delegate?.imageWellDidPerformDropOperation(self, filename: path)
            }
            return true
        }

        if !super.performDragOperation(draggingInfo) {
            return false
        }

        // Read the dropped files as file URLs, which is how the drag pasteboard carries them.
        let urls = draggingInfo.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                               options: Self.fileURLsOnly) as? [NSURL]
        let filename = urls?.first?.path
        DLog("Dropped \(filename ?? "(null)")")
        if let filename {
            delegate?.imageWellDidPerformDropOperation(self, filename: filename)
        }
        return true
    }

    private func draggedFolderURL(_ draggingInfo: NSDraggingInfo) -> NSURL? {
        let urls = draggingInfo.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                               options: Self.fileURLsOnly) as? [NSURL] ?? []
        return urls.first { url in
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?[.isDirectoryKey] as? NSNumber
            return isDirectory?.boolValue ?? false
        }
    }

    // Without an override of mouseDown:, mouseUp: is never called.
    override func mouseDown(with event: NSEvent) {
    }

    override func mouseUp(with event: NSEvent) {
        if event.clickCount == 1 {
            delegate?.imageWellDidClick(self)
        }
    }

    override var clipsToBounds: Bool {
        get {
            return true
        }
        set {
            super.clipsToBounds = newValue
        }
    }
}
