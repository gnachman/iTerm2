//
//  FontChangeLayoutMemory.swift
//  iTerm2SharedARC
//
//  Remembers how a tab was laid out for each combination of its panes' fonts, so that changing a
//  pane's font and then changing it back (⌘+ then ⌘-, or switching profiles back and forth) puts
//  the window and its panes back where they were. Refitting the window to the panes' grids can't
//  do that by itself: a pane can lose a row or column to rounding or to the edge of the screen,
//  and a lost row is never given back, so each round trip would leave the window a little smaller
//  (or, before that was fixed, a little bigger).
//
//  Memories are kept only while nothing but font changes has resized the window. Anything else
//  that does (the user resizing it, a program asking for a new size) forgets them, because the
//  size the window has now is the one to keep. Only the window's size is compared: a profile
//  switch that adds or removes a status bar relays out the panes inside the window between font
//  changes, and that must not count. The cost is that a divider moved since the last font change
//  goes back to where it was when the fonts return to ones remembered before the move. Adding,
//  removing or moving a pane changes the signature, which records the shape of the split tree, so
//  old memories don't apply to the new arrangement. Memories are per tab but the window is shared:
//  a font round trip in another tab that leaves the window the same size keeps them, though it
//  may have shifted this tab's panes, which the next font change here then takes as its layout.
//

import AppKit

struct FontChangeLayout: Equatable, CustomStringConvertible {
    var windowSize: NSSize
    /// Frames of the views in the tab's split tree, root first, in depth-first order.
    var viewFrames: [NSRect]

    /// The size of the tab's root view, to fit the window to before restoring the layout.
    var rootSize: NSSize {
        return viewFrames.first?.size ?? .zero
    }

    var description: String {
        return "<FontChangeLayout window=\(windowSize) frames=\(viewFrames)>"
    }
}

@objc(iTermFontChangeLayoutMemory)
final class FontChangeLayoutMemory: NSObject {
    /// More than this many distinct font combinations means something unusual is going on, such
    /// as a script cycling fonts. Start over rather than grow without bound.
    static let capacity = 32

    /// Layouts keyed by a signature of the split tree's shape and each pane's font.
    private var layouts = [String: FontChangeLayout]()

    /// The window's size after the last font change. The memories are good only while the window
    /// still has this size.
    private var expectedWindowSize: NSSize?

    var isEmpty: Bool {
        return layouts.isEmpty
    }

    /// Call before a pane's font changes, with the fonts and layout as they are before the change.
    func willChangeFont(signature: String, layout: FontChangeLayout) {
        if let expectedWindowSize, expectedWindowSize != layout.windowSize {
            DLog("Window resized since the last font change. Forget remembered layouts. expected=\(expectedWindowSize) actual=\(layout)")
            reset()
        }
        // Replace any older memory for these fonts: the layout now is the one to come back to, as
        // when the user moved a divider since.
        if layouts[signature] == nil && layouts.count >= Self.capacity {
            DLog("Too many remembered layouts. Start over.")
            layouts.removeAll()
        }
        DLog("Remember \(layout) for \(signature)")
        layouts[signature] = layout
        expectedWindowSize = layout.windowSize
    }

    /// The layout the tab had the last time its panes had these fonts, if it's still good.
    func layout(signature: String) -> FontChangeLayout? {
        guard expectedWindowSize != nil else {
            return nil
        }
        return layouts[signature]
    }

    /// Call after the window has been fit to the tab following a font change.
    func didFit(layout: FontChangeLayout) {
        guard !layouts.isEmpty else {
            return
        }
        expectedWindowSize = layout.windowSize
    }

    func reset() {
        layouts.removeAll()
        expectedWindowSize = nil
    }
}

extension PTYTab {
    /// Whether a change to the session's font refits the window. A float keeps its grid and changes
    /// its own frame; the window doesn't change for it.
    private func fontChangeAdjustsWindow(session: PTYSession) -> Bool {
        return (!sessionIsFloating(session) &&
                !(parentWindow?.anyFullScreen() ?? false) &&
                iTermPreferences.bool(forKey: kPreferenceKeyAdjustWindowForFontSizeChange))
    }

    /// The tab's layout can be remembered for a font change only when the change will refit the
    /// window to this tab, and right away. A tmux window's size is up to tmux.
    private func canRememberLayoutForFontChange(session: PTYSession) -> Bool {
        return !deferFontChanges && !isTmuxTab && fontChangeAdjustsWindow(session: session)
    }

    /// A float's font changes don't touch the window or the split tree, so they don't affect the
    /// remembered layouts. Any other font change that doesn't refit the window spoils them.
    private func forgetFontChangeLayouts(session: PTYSession) {
        if !sessionIsFloating(session) {
            fontChangeLayoutMemory.reset()
        }
    }

    /// Call just before a session's font changes.
    @objc(rememberLayoutBeforeFontChangeOfSession:)
    func rememberLayoutBeforeFontChange(session: PTYSession) {
        guard canRememberLayoutForFontChange(session: session) else {
            forgetFontChangeLayouts(session: session)
            return
        }
        fontChangeLayoutMemory.willChangeFont(signature: fontChangeLayoutSignature,
                                              layout: currentFontChangeLayout)
    }

    /// Call after a session's font changed, to refit the window to the tab if it should be.
    @objc(adjustWindowForFontChangeOfSession:adjustWindow:)
    func adjustWindowForFontChange(session: PTYSession, adjustWindow: Bool) {
        guard adjustWindow && fontChangeAdjustsWindow(session: session) else {
            forgetFontChangeLayouts(session: session)
            return
        }
        // When the fonts return to ones the tab has had since the window was last resized some
        // other way, restore the layout it had then. Refitting can't make a round trip exact by
        // itself: a pane can lose a row or column to rounding or to the edge of the screen and
        // never get it back.
        let memory: FontChangeLayoutMemory = fontChangeLayoutMemory
        let canRemember = canRememberLayoutForFontChange(session: session)
        if canRemember,
           let remembered = memory.layout(signature: fontChangeLayoutSignature) {
            if restore(fontChangeLayout: remembered) {
                memory.didFit(layout: currentFontChangeLayout)
                return
            }
            // Don't keep trying a layout the window can't have any more.
            memory.reset()
        }
        // Lock the session whose font changed, as a session-initiated resize does, so the window
        // fits it and the other panes keep their size. Otherwise a pane that gained a row or
        // column when the window grew keeps it after the font changes back, and the window
        // ratchets.
        let previouslyLockedSession = lockedSession
        lockedSession = session
        parentWindow?.fitWindow(to: self)
        lockedSession = previouslyLockedSession
        if canRemember {
            memory.didFit(layout: currentFontChangeLayout)
        } else {
            memory.reset()
        }
    }

    /// The views of the split tree, root first, in depth-first order.
    private var splitTreeViews: [NSView] {
        var result = [NSView]()
        func visit(_ view: NSView) {
            result.append(view)
            if let splitView = view as? NSSplitView {
                splitView.subviews.forEach { visit($0) }
            }
        }
        visit(rootView)
        return result
    }

    /// Identifies the shape of the split tree, its panes, their cell sizes (which change with their
    /// fonts), and whether each shows a status bar or title bar, which take space from its grid.
    /// Panes side by side give V(a;b) and stacked panes H(a;b).
    var fontChangeLayoutSignature: String {
        func describe(_ view: NSView) -> String {
            if let splitView = view as? NSSplitView {
                let children = splitView.subviews.map { describe($0) }.joined(separator: ";")
                return (splitView.isVertical ? "V(" : "H(") + children + ")"
            }
            guard let sessionView = view as? SessionView,
                  let session = self.session(for: sessionView) else {
                return "?"
            }
            let textView = session.textview
            let statusBar = session.statusBarViewController != nil ? " status" : ""
            let title = sessionView.showTitle() ? " title" : ""
            return "\(session.guid) \(textView?.charWidth ?? 0)x\(textView?.lineHeight ?? 0)\(statusBar)\(title)"
        }
        return describe(rootView)
    }

    private var currentFontChangeLayout: FontChangeLayout {
        return FontChangeLayout(windowSize: realParentWindow()?.window?.frame.size ?? .zero,
                                viewFrames: splitTreeViews.map { $0.frame })
    }

    /// Fits the window to the tab at its size in `layout`, gives each pane its frame from then,
    /// and fits each pane's grid to it. Returns false without changing anything if the window
    /// can't have its old size again (because the screen changed, for example) or the tree no
    /// longer matches.
    private func restore(fontChangeLayout layout: FontChangeLayout) -> Bool {
        let views = splitTreeViews
        guard views.count == layout.viewFrames.count,
              let windowController = realParentWindow(),
              windowController.frameFittingWindow(toTabSize: layout.rootSize).size == layout.windowSize else {
            DLog("Can't restore \(layout)")
            return false
        }
        DLog("Restore \(layout)")
        _ = windowController.fitWindow(toTabSize: layout.rootSize)
        guard rootView.frame.size == layout.rootSize,
              windowController.window?.frame.size == layout.windowSize else {
            DLog("Restoring the window's size failed. root=\(rootView.frame) window=\(String(describing: windowController.window?.frame))")
            return false
        }
        for (view, frame) in zip(views, layout.viewFrames).dropFirst() {
            view.frame = frame
        }
        for view in views {
            guard let sessionView = view as? SessionView,
                  let session = self.session(for: sessionView),
                  !session.ignoreResizeNotifications else {
                continue
            }
            fitSession(toCurrentViewSize: session)
        }
        return true
    }
}

extension PTYSession {
    @objc(fontTableIsCurrent:horizontalSpacing:verticalSpacing:)
    func fontTableIsCurrent(_ fontTable: FontTable,
                            horizontalSpacing: CGFloat,
                            verticalSpacing: CGFloat) -> Bool {
        guard let textview else {
            return false
        }
        return (textview.fontTable.isEqual(fontTable) &&
                textview.horizontalSpacing == horizontalSpacing &&
                textview.verticalSpacing == verticalSpacing)
    }
}
