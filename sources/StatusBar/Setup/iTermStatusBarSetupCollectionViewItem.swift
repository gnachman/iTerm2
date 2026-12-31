//
//  iTermStatusBarSetupCollectionViewItem.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/29/18.
//

import AppKit

// One status bar component as shown in the status bar setup panel, both in
// the palette of available components (with a line of detail under its
// title) and in the layout being edited (with the detail hidden). The view
// comes from iTermStatusBarSetupCollectionViewItem.xib, whose File's Owner
// is the item. The collection views make items from the registered class
// with no nib name, so the nib is found by the class's runtime name, which
// therefore stays the bare class name.
@objc(iTermStatusBarSetupCollectionViewItem)
class iTermStatusBarSetupCollectionViewItem: NSCollectionViewItem {
    // The nib connects these outlets by their Objective-C names, which begin
    // with an underscore. They are strong, so the views stay alive while the
    // item holds them.
    //
    // The box around the title, which is the item's text field.
    @IBOutlet @objc(_box) private var box: NSBox?
    // Shown behind the box while the item is selected or highlighted.
    @IBOutlet @objc(_selectionView) private var selectionView: NSVisualEffectView?
    // The rounded container of the selection view.
    @IBOutlet @objc(_vevContainer) private var vevContainer: NSView?
    // The box's content view, which holds the title.
    @IBOutlet @objc(_boxContent) private var boxContent: NSView?
    // The line of detail under the box.
    @IBOutlet @objc(_description) private var detailLabel: NSTextField?

    // The margins between the box and its text field, measured from the
    // nib's layout in awakeFromNib.
    private var textFieldInsets = NSEdgeInsets()
    // Where the nib places the box and the detail label vertically.
    private var boxMinY: CGFloat = 0
    private var descriptionMinY: CGFloat = 0

    // A line of detail shown under the title. Setting nil once the view is
    // loaded is a programming error and stops the app, because a text field
    // cannot show a nil string.
    @objc var detailText: String? {
        didSet {
            guard let detailLabel else {
                return
            }
            guard let detailText else {
                it_fatalError("detailText was set to nil after the view loaded")
            }
            detailLabel.stringValue = detailText
        }
    }

    // Hides the detail label. An item whose detail is hidden shows its
    // selection and highlight with the selection view.
    @objc var hideDetail = false

    @objc var backgroundColor: NSColor? {
        didSet {
            updateFillColor()
        }
    }

    override func awakeFromNib() {
        super.awakeFromNib()
        view.wantsLayer = true
        view.autoresizesSubviews = false
        textField?.superview?.autoresizesSubviews = false

        let textFieldFrame = textField?.frame ?? .zero
        let boxHeight = box?.frame.size.height ?? 0
        // The box has a content view inset by 1 point on every side, hence
        // the subtraction of 1.
        textFieldInsets.left = textFieldFrame.origin.x - 1
        textFieldInsets.right = textFieldInsets.left
        textFieldInsets.top = (boxHeight - textFieldFrame.size.height) / 2 - 1
        textFieldInsets.bottom = textFieldInsets.top
        boxMinY = box?.frame.origin.y ?? 0
        descriptionMinY = detailLabel?.frame.origin.y ?? 0
        selectionView?.isHidden = true
        vevContainer?.wantsLayer = true
        vevContainer?.layer?.cornerRadius = 4.0
        vevContainer?.layer?.masksToBounds = true
        updateFillColor()
    }

    // Lays out the title, its box and the detail label to fit their text,
    // and sizes the item's view to hold them.
    @objc func sizeToFit() {
        let view = self.view

        detailLabel?.isHidden = hideDetail

        var textFieldFrame = textField?.frame ?? .zero
        textFieldFrame.size = textField?.fittingSize ?? .zero
        textField?.frame = view.retinaRoundRect(textFieldFrame)

        var descriptionFrame = detailLabel?.frame ?? .zero
        descriptionFrame.size = detailLabel?.fittingSize ?? .zero
        detailLabel?.frame = view.retinaRoundRect(descriptionFrame)

        let descriptionWidth = hideDetail ? 0 : (detailLabel?.frame.size.width ?? 0)
        let textFieldSize = NSSize(width: max(textFieldFrame.size.width, descriptionWidth),
                                   height: textFieldFrame.size.height)

        let totalWidth = textFieldSize.width + textFieldInsets.left + textFieldInsets.right

        let boxMinY = hideDetail ? 0 : self.boxMinY
        view.frame = view.retinaRoundRect(NSRect(x: view.frame.origin.x,
                                                 y: view.frame.origin.y,
                                                 width: totalWidth,
                                                 height: boxMinY + (box?.frame.size.height ?? 0)))

        let boxWidth = textFieldFrame.size.width + textFieldInsets.left + textFieldInsets.right
        box?.frame = view.retinaRoundRect(NSRect(x: ((totalWidth - boxWidth) / 2).rounded(),
                                                  y: boxMinY,
                                                  width: boxWidth,
                                                  height: textFieldSize.height + textFieldInsets.top + textFieldInsets.bottom))
        textField?.frame = view.retinaRoundRect(NSRect(x: textFieldInsets.left,
                                                       y: textFieldInsets.bottom,
                                                       width: textFieldSize.width,
                                                       height: textFieldSize.height))
        let boxFrame = box?.frame ?? .zero
        vevContainer?.frame = NSRect(x: 0,
                                      y: boxFrame.origin.y,
                                      width: view.bounds.size.width,
                                      height: boxFrame.size.height)
        selectionView?.frame = vevContainer?.bounds ?? .zero

        if !hideDetail {
            detailLabel?.frame = view.retinaRoundRect(NSRect(x: textFieldInsets.left,
                                                              y: descriptionMinY,
                                                              width: textFieldSize.width,
                                                              height: detailLabel?.frame.size.height ?? 0))
        }
    }

    override var isSelected: Bool {
        didSet {
            updateFillColor()
        }
    }

    override var highlightState: NSCollectionViewItem.HighlightState {
        didSet {
            updateFillColor()
        }
    }

    // Shows the selection view while the item is selected or highlighted.
    // Only an item whose detail is hidden uses the selection view.
    private func updateFillColor() {
        guard hideDetail else {
            return
        }
        if isSelected {
            selectionView?.isHidden = false
            return
        }
        switch highlightState {
        case .none:
            selectionView?.isHidden = true
        case .asDropTarget, .forSelection, .forDeselection:
            selectionView?.isHidden = false
        @unknown default:
            break
        }
    }
}
