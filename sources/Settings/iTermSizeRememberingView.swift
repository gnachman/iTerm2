//
//  iTermSizeRememberingView.swift
//  iTerm2
//
//  Created by George Nachman on 6/23/14.
//

import AppKit

/// Told when an iTermSizeRememberingView's effective appearance changes, so
/// that a settings pane can redraw what depends on light or dark mode.
@objc(iTermSizeRememberingViewDelegate)
protocol iTermSizeRememberingViewDelegate: NSObjectProtocol {
    @objc(sizeRememberingView:effectiveAppearanceDidChange:)
    func sizeRememberingView(_ sender: iTermSizeRememberingView?,
                             effectiveAppearanceDidChange effectiveAppearance: NSAppearance?)
}

/// The root view of a pane of the classic Settings window. It remembers the
/// size the pane was designed at, so that the window can be resized to fit the
/// pane again after another pane changed its size.
@objc(iTermSizeRememberingView)
class iTermSizeRememberingView: NSView {
    /// The size to return to in `resetToOriginalSize()`. `init(frame:)` sets
    /// it to the initial frame's size; the Settings nibs make their custom
    /// views with `init(frame:)` too. A view decoded with `init(coder:)` starts
    /// at zero and takes its frame's size in `awakeFromNib()`, unless something
    /// set it first. Setting it does not resize the view.
    @objc var originalSize = NSSize.zero

    /// Told when the view's effective appearance changes.
    @objc weak var delegate: iTermSizeRememberingViewDelegate?

    override init(frame frameRect: NSRect) {
        originalSize = frameRect.size
        super.init(frame: frameRect)
        if #available(macOS 26, *) {
            prefersCompactControlSizeMetrics = true
        }
    }

    // A decoded view keeps the default control metrics, because only
    // `init(frame:)` asks for compact ones.
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func awakeFromNib() {
        super.awakeFromNib()
        // Only a size of exactly zero by zero means that nothing recorded one.
        if originalSize == .zero {
            originalSize = frame.size
        }
    }

    /// Gives the view its original size, keeping its origin.
    @objc func resetToOriginalSize() {
        setFrameSize(originalSize)
    }

    override func viewDidChangeEffectiveAppearance() {
        delegate?.sizeRememberingView(self, effectiveAppearanceDidChange: effectiveAppearance)
    }
}

/// The root view of the Profiles > General pane, named in the Settings
/// window's nib. It behaves exactly like its superclass.
@objc(iTermPrefsProfilesGeneralView)
class iTermPrefsProfilesGeneralView: iTermSizeRememberingView {
}
