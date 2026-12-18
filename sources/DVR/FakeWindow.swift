//
//  FakeWindow.swift
//  iTerm2
//
//  Created by George Nachman on 10/18/10.
//  Copyright 2010 George Nachman. All rights reserved.
//

import AppKit

// The window controller a tab has while one of its sessions is replaced by a
// synthetic session (instant replay or a filter). It holds the session the tab
// will show again, or none if it was made with init(). It answers questions
// about its window from a copy of the real window's state taken when it was
// made, and records the changes the session asks for (blur, a
// resize, fitting the window to the tab, the window title, closing) so that
// rejoin(_:) can apply them to a window controller afterward.
@objc(FakeWindow)
class FakeWindow: NSObject, WindowControllerInterface {
    private var session: PTYSession?

    // State copied from the real window when this object was made.
    private var isFullScreen = false
    private var isLionFullScreen = false
    private var isMiniaturized = false
    private var frame = NSRect.zero
    private var screen: NSScreen?
    // Never read; it is held so that the real window controller, which the tab
    // references only weakly, outlives the stand-in.
    private var realWindow: (NSWindowController & iTermWindowController)?
    private var shouldShowScrollbar = false

    // Changes the session has asked for, applied by rejoin(_:).
    private var hasPendingBlurChange = false
    private var pendingBlurRadius = 0.0
    private var pendingBlur = false
    private var hasPendingClose = false
    private var hasPendingFitWindowToTab = false
    private var hasPendingSizeChange = false
    private var pendingWidth: Int32 = 0
    private var pendingHeight: Int32 = 0
    private var hasPendingSetWindowTitle = false

    // An object made this way has no session and has copied nothing, so it
    // answers as a window that is not full screen, not miniaturized, and has
    // an empty frame.
    override init() {
        super.init()
    }

    @objc init(fromRealWindow aTerm: (NSWindowController & iTermWindowController)?,
         session aSession: PTYSession?) {
        if let aTerm {
            isFullScreen = aTerm.fullScreen()
            isLionFullScreen = aTerm.lionFullScreen()
            if let window = aTerm.window {
                isMiniaturized = window.isMiniaturized
                frame = window.frame
                screen = window.screen
            }
            shouldShowScrollbar = aTerm.scrollbarShouldBeVisible()
        }
        session = aSession
        realWindow = aTerm
        super.init()
    }

    // The tab calls this after adding the session back to the real window's
    // tab view. It applies the recorded changes to aTerm, unless the session
    // asked to be closed, in which case it applies none of them.
    @objc func rejoin(_ aTerm: (NSWindowController & iTermWindowController)?) {
        guard let aTerm else {
            return
        }
        if hasPendingClose {
            // TODO(georgen): We don't honor pending closes. It's not safe to close right now because
            // this may release aTerm, but aTerm may exist in the calling stack (in many places!).
            // It might work to start a timer to close it, but that would have some serious unexpected
            // side effects.
            // aTerm.close(session)
            return
        }
        if hasPendingBlurChange {
            if pendingBlur {
                aTerm.enableBlur(pendingBlurRadius)
            } else {
                aTerm.disableBlur()
            }
        }
        if hasPendingSizeChange {
            _ = aTerm.sessionInitiatedResize(session, width: pendingWidth, height: pendingHeight)
        }
        if hasPendingFitWindowToTab {
            aTerm.fitWindow(to: aTerm.tab(for: session))
        }
        if hasPendingSetWindowTitle {
            aTerm.setWindowTitle()
        }
        aTerm.updateTabColors()
    }

    // MARK: - WindowControllerInterface

    func sessionInitiatedResize(_ session: PTYSession?, width: Int32, height: Int32) -> Bool {
        hasPendingSizeChange = true
        pendingWidth = width
        pendingHeight = height
        return true
    }

    func fullScreen() -> Bool {
        return isFullScreen
    }

    func anyFullScreen() -> Bool {
        return isLionFullScreen || isFullScreen
    }

    func currentSession() -> PTYSession? {
        return session
    }

    @objc(closeSession:)
    func close(_ aSession: PTYSession?) {
        hasPendingClose = true  // TODO: This isn't right with panes.
    }

    @objc(closeTab:)
    func close(_ theTab: PTYTab?) {
        hasPendingClose = true
    }

    func nextTab(_ sender: Any?) {
    }

    func previousTab(_ sender: Any?) {
    }

    func enableBlur(_ radius: Double) {
        hasPendingBlurChange = true
        pendingBlurRadius = radius
        pendingBlur = true
    }

    func disableBlur() {
        hasPendingBlurChange = true
        pendingBlur = false
    }

    func fitWindow(to tab: PTYTab?) {
        hasPendingFitWindowToTab = true
    }

    func tabView() -> PTYTabView? {
        return nil
    }

    func setWindowTitle() {
        hasPendingSetWindowTitle = true
    }

    func currentTab() -> PTYTab? {
        return nil
    }

    func windowSetFrameTopLeftPoint(_ point: NSPoint) {
    }

    func windowSetFrame(_ frame: NSRect) {
    }

    func windowPerformMiniaturize(_ sender: Any?) {
    }

    func windowDeminiaturize(_ sender: Any?) {
    }

    func windowOrderFront(_ sender: Any?) {
    }

    func windowOrderBack(_ sender: Any?) {
    }

    func windowIsMiniaturized() -> Bool {
        return isMiniaturized
    }

    func windowFrame() -> NSRect {
        return frame
    }

    func windowScreen() -> NSScreen? {
        return screen
    }

    func scrollbarShouldBeVisible() -> Bool {
        return shouldShowScrollbar
    }

    func scrollerStyle() -> NSScroller.Style {
        return anyFullScreen() ? .overlay : NSScroller.preferredScrollerStyle
    }

    func updateTabColors() {
    }

    func movesWhenDraggedOntoSelf() -> Bool {
        return false
    }

    @objc(createDuplicateOfTab:)
    func createDuplicate(of theTab: PTYTab?) {
    }

    @objc(softCloseSession:)
    func softClose(_ aSession: PTYSession?) {
        hasPendingClose = true  // TODO: This isn't right with panes.
    }
}
