//
//  CompanionTerminalFrameSource.swift
//  iTerm2
//
//  The live frame source for a real terminal session: renders the visible grid
//  (the bottom `height` rows, i.e. the live viewport, not scrollback) via the
//  same renderer-independent offscreen CoreGraphics path the screenshot feature
//  uses. Works for sessions that are not on screen by temporarily re-attaching
//  the textview's data source, mirroring handleFetchSessionContent.
//
//  Must be used on the main thread (PTYTextView rendering is main-thread only).
//

import AppKit
import Foundation

final class CompanionTerminalFrameSource: CompanionLiveFrameSource {
    private let session: PTYSession

    init(session: PTYSession) {
        self.session = session
    }

    /// The row layouts of the last rendered screen; see CompanionFrameSource.rowLayouts.
    private(set) var rowLayouts: [CompanionRowLayout] = []
    /// Whether renderCurrentScreen works out rowLayouts. Off for a phone that does not take them.
    var computesRowLayouts = true

    /// The layouts of data source lines [firstLine, firstLine + count) whose columns are not one
    /// cell each, as an offscreen render draws them, numbered by absolute line. The textview's
    /// data source must be attached. Empty unless the naturalWidthComplexScripts setting is on,
    /// which is the only time a row is drawn that way.
    static func rowLayouts(textview: PTYTextView,
                           firstLine: Int,
                           count: Int,
                           overflow: Int64) -> [CompanionRowLayout] {
        guard iTermAdvancedSettingsModel.naturalWidthComplexScripts(), count > 0, firstLine >= 0 else {
            return []
        }
        return (firstLine..<(firstLine + count)).compactMap { line in
            guard line <= Int(Int32.max),
                  let geometry = textview.offscreenColumnGeometry(forLine: Int32(line)) else {
                return nil
            }
            return CompanionRowLayout(absLine: overflow + Int64(line), edges: geometry.edgesInCells)
        }
    }

    var columns: Int { Int(session.columns) }
    var rows: Int { Int(session.screen.height()) }
    var scale: Double { Double(session.textview?.window?.backingScaleFactor ?? 2.0) }

    /// Cell size in encoded pixels (point metrics * render scale). The rendered
    /// frame spans widthExcludingRightGutter, which includes the horizontal side
    /// margins (includeMargins:false only drops the top/bottom margin), so the grid
    /// starts leftMargin pixels in; topMargin is 0.
    var cellGeometry: CompanionCellGeometry? {
        let s = scale
        let charWidth = Double(session.textview?.charWidth ?? 0)
        let lineHeight = Double(session.textview?.lineHeight ?? 0)
        let sideMargin = Double(iTermPreferences.sideMargins())
        return CompanionCellGeometry(cellWidth: charWidth * s,
                                     cellHeight: lineHeight * s,
                                     leftMargin: sideMargin * s,
                                     topMargin: 0)
    }

    /// Absolute line of the top visible row: scrollback lines already in the
    /// buffer plus the lines that have scrolled off the top over the session.
    var liveTop: Int64 {
        Int64(session.screen.numberOfScrollbackLines()) + session.screen.totalScrollbackOverflow()
    }

    /// Oldest available absolute line and total available lines, for history layout.
    var firstAbsLine: Int64 { session.screen.totalScrollbackOverflow() }
    var totalLines: Int { Int(session.screen.numberOfLines()) }

    /// Whether the session's window can be resized to an arbitrary grid right now.
    var canResize: Bool { session.companionSessionCanResizeWindow() }

    /// Whether a full-screen app is up (the alternate screen buffer). Uses the same
    /// soft-alternate-screen signal the orchestrator reports as screen "alternate"
    /// (WorkgroupIntrospection.screenSurface), so the two stay consistent.
    var isAlternateScreen: Bool { session.screen.terminalSoftAlternateScreenMode }

    /// Whether the session reports mouse-wheel events to the program right now
    /// (profile enable-mouse-reporting + allow-mouse-wheel + a wheel-reporting mode).
    var scrollWheelReporting: Bool { session.scrollWheelReportingEnabled }

    /// Any visual change: grid content (screenContentsLastChangedAt, bumped under
    /// every renderer) OR a redraw request that does not change content, such as a
    /// selection or cursor change (lastRedrawRequestedAt), OR a change tick()
    /// found in a session that is not on screen.
    var contentLastChangedAt: TimeInterval {
        max(session.screenContentsLastChangedAt,
            session.view?.lastRedrawRequestedAt ?? 0,
            detachedContentLastChangedAt)
    }

    /// When tick() last saw the visible content of a detached session change.
    private var detachedContentLastChangedAt: TimeInterval = 0
    /// What tick() last saw in a detached session, to detect changes.
    private var lastDetachedState: DetachedState?

    /// What a detached session's stream depends on. A change to cell contents
    /// (a spinner redrawing in place, say) shows up only in the count, since
    /// the per-line generations advance only while the per-row draw cache is
    /// on. Merges do not mark the cursor moving as a change, so it is compared
    /// separately.
    private struct DetachedState: Equatable {
        var syncedContentChangeCount: UInt
        var cursorX: Int32
        var cursorY: Int32
    }

    /// A session that is not on screen (a workgroup peer that another peer is
    /// showing in place of, or a buried session) has its textview's data source
    /// and delegate detached, and the textview's refresh, which is what syncs the
    /// screen with the mutation thread and reports changes, does nothing. Without
    /// this the stream would show the content as of when the session was hidden
    /// forever, e.g. a blank screen for a Code Review peer started from the phone.
    /// So sync it here, and find changes by what the syncs brought in. Any sync
    /// counts, not just this one, since the mutation thread can request its own.
    func tick() {
        guard let textview = session.textview, textview.dataSource == nil else {
            lastDetachedState = nil
            return
        }
        // Keeps the scrollback overflow for the textview to apply when the
        // session is shown again, like -[PTYSession sync].
        _ = session.syncCheckingTriggers(.none, resetOverflow: false)
        let screen = session.screen
        let state = DetachedState(syncedContentChangeCount: screen.syncedContentChangeCount,
                                  cursorX: screen.cursorX(),
                                  cursorY: screen.cursorY())
        if state != lastDetachedState {
            lastDetachedState = state
            detachedContentLastChangedAt = NSDate.it_timeSinceBoot()
        }
    }

    func renderCurrentScreen() -> CGImage? {
        guard let textview = session.textview, textview.frame.width > 0 else {
            return nil
        }
        // The live viewport is the bottom `height` rows: [numberOfScrollbackLines,
        // numberOfScrollbackLines + height).
        let scrollback = Int(session.screen.numberOfScrollbackLines())
        let height = Int(session.screen.height())
        guard height > 0 else { return nil }
        let range = NSRange(location: scrollback, length: height)
        let background = session.processedBackgroundColor ?? .black

        // Buried/peer/parked sessions detach the data source, which would make the
        // renderer see zero lines; re-attach for the render and restore after.
        let wasDetached = textview.dataSource == nil
        if wasDetached {
            textview.dataSource = session.screen
        }
        defer {
            if wasDetached {
                textview.dataSource = nil
            }
        }

        guard let image = textview.renderImage(withLines: range,
                                               includeMargins: false,
                                               backgroundColor: background,
                                               showCursor: true,
                                               includeSelection: true,
                                               cursorFocused: true) else {
            return nil
        }
        rowLayouts = computesRowLayouts ? Self.rowLayouts(textview: textview,
                                                          firstLine: scrollback,
                                                          count: height,
                                                          overflow: session.screen.totalScrollbackOverflow()) : []
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
