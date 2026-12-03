//
//  iTermWindowSizeView.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/4/19.
//

import AppKit

// An overlay that shows a size in columns and rows, with an optional detail
// line below it, on a visual effect view. Setting the size resizes the
// overlay to fit its labels and keeps it centered where it was.
@objc(iTermWindowSizeView)
class iTermWindowSizeView: NSView {
    private static let margin: CGFloat = 12

    @objc let detail: String?
    private let vev: NSVisualEffectView
    private let label: NSTextField
    private let detailLabel: NSTextField?

    @objc(initWithDetail:)
    init(detail: String?) {
        self.detail = detail
        vev = NSVisualEffectView(frame: .zero)
        label = NSTextField.newLabelStyled()
        if detail != nil {
            let detailLabel = NSTextField.newLabelStyled()
            detailLabel.font = NSFont.systemFont(ofSize: 14)
            detailLabel.alignment = .center
            detailLabel.alphaValue = 0.75
            self.detailLabel = detailLabel
        } else {
            detailLabel = nil
        }
        super.init(frame: .zero)

        vev.material = .hudWindow
        vev.blendingMode = .behindWindow
        vev.wantsLayer = true
        addSubview(vev)

        label.font = NSFont.systemFont(ofSize: 22)
        label.alignment = .center
        vev.addSubview(label)

        if let detailLabel {
            vev.addSubview(detailLabel)
        }
    }

    @available(*, unavailable)
    @objc init() {
        it_fatalError("init() is not supported")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) is not supported")
    }

    @objc(setWindowSize:)
    func setWindowSize(_ size: VT100GridSize) {
        // This text is two numbers and a symbol, so it is not localized.
        label.stringValue = "\(size.width) \u{2A09} \(size.height)"
        label.sizeToFit()

        if let detail, let detailLabel {
            detailLabel.stringValue = detail
            detailLabel.sizeToFit()
        }

        layoutSelf()
    }

    @objc(layoutSelf)
    private func layoutSelf() {
        let margin = Self.margin
        let center = NSPoint(x: frame.midX, y: frame.midY)
        let width = max(label.frame.size.width, detailLabel?.frame.size.width ?? 0)
        var height = label.frame.size.height + margin * 2
        if let detailLabel {
            height += margin + detailLabel.frame.size.height
        }
        let size = NSSize(width: width + margin * 2,
                          height: height + margin * 2)
        frame = NSRect(x: center.x - size.width / 2,
                       y: center.y - size.height / 2,
                       width: size.width,
                       height: size.height)
        layoutSubviews()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutSubviews()
    }

    @objc(layoutSubviews)
    private func layoutSubviews() {
        let margin = Self.margin
        let bounds = self.bounds
        vev.frame = bounds

        // When the bounds are narrower or shorter than two margins, the
        // inset rectangle would have a negative size. NSInsetRect
        // standardizes it, moving the origin to the far edge and making the
        // size positive, so the labels still get finite frames.
        // CGRect.insetBy would return the null rectangle, whose origin is
        // infinite.
        var frame = NSInsetRect(bounds, margin, margin)
        if let detailLabel {
            frame.size.height = detailLabel.frame.size.height
            detailLabel.frame = frame
            frame.origin.y += detailLabel.frame.size.height + margin
            frame.size.height = label.frame.size.height
            label.frame = frame
        } else {
            frame.size.height = label.frame.size.height
            frame.origin.y = retinaRound((bounds.height - frame.height) / 2.0)
            label.frame = frame
        }
    }
}
