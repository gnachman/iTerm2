// -*- mode:objc -*-
/*
 **  SessionView.h
 **
 **  Copyright (c) 2010
 **
 **  Author: George Nachman
 **
 **  Project: iTerm2
 **
 **  Description: This view contains a session's scrollview.
 **
 **  This program is free software; you can redistribute it and/or modify
 **  it under the terms of the GNU General Public License as published by
 **  the Free Software Foundation; either version 2 of the License, or
 **  (at your option) any later version.
 **
 **  This program is distributed in the hope that it will be useful,
 **  but WITHOUT ANY WARRANTY; without even the implied warranty of
 **  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 **  GNU General Public License for more details.
 **
 **  You should have received a copy of the GNU General Public License
 **  along with this program; if not, write to the Free Software
 **  Foundation, Inc., 675 Mass Ave, Cambridge, MA 02139, USA.
 */

#import <Cocoa/Cocoa.h>
#import "iTermFindDriver.h"
#import "PTYScrollView.h"
#import "PTYSession.h"
#import "SessionTitleView.h"
#import "SplitSelectionView.h"
#import "VT100ScreenProgress.h"

@class iTermAnnouncementViewController;
@class iTermBrowserViewController;
@class iTermCodeReviewPromptView;
@class iTermDiffWaitingPromptView;
@class iTermFindDriver;
@class iTermImageWrapper;
@class iTermIncrementalMinimapView;
@class iTermLegacyView;
@class iTermMTKView;
@class iTermMetalDriver;
@protocol iTermBrowserViewControllerDelegate;
@protocol iTermMetalDriverDataSource;
@protocol PSMPUAFontProvider;
@protocol iTermSearchResultsMinimapViewDelegate;
@class iTermSearchResultsMinimapView;
@class iTermSessionBackgroundColorView;
@class iTermSessionToolbarItem;
@class PTYSession;
@class iTermSessionNoteModel;
@class SplitSelectionView;
@class SessionTitleView;
@class WKWebViewConfiguration;

NS_ASSUME_NONNULL_BEGIN

extern NSString *const SessionViewWasSelectedForInspectionNotification;

@protocol iTermLegacyViewDelegate<NSObject>
- (void)legacyView:(iTermLegacyView *)legacyView drawRect:(NSRect)dirtyRect;
@end

@protocol iTermSessionViewDelegate<iTermFindDriverDelegate, iTermLegacyViewDelegate, NSObject>

// Mouse entered the view.
- (void)sessionViewMouseEntered:(NSEvent *)event;

// Mouse exited the view.
- (void)sessionViewMouseExited:(NSEvent *)event;

// Mouse moved within the view.
- (void)sessionViewMouseMoved:(NSEvent *)event;

// The view focus follows mouse focuses when the pane has no preferred overlay.
- (NSView * _Nullable)sessionViewFocusFollowsMouseMainResponder;

// Focus follows mouse is focusing this pane without its terminal getting a becomeFirstResponder
// call: either the view is already first responder, or it is an overlay such as the composer.
// Make this the active session. This may make the terminal first responder.
- (void)sessionViewFocusFollowsMouseActivateSession;

// Focus follows mouse started or stopped stealing key focus for this pane.
- (void)sessionViewFocusFollowsMouseStolenKeyFocusDidChange;

// Right mouse button depressed.
- (void)sessionViewRightMouseDown:(NSEvent *)event;

// Should [super mouseDown:] be invoked from mouseDown:?
- (BOOL)sessionViewShouldForwardMouseDownToSuper:(NSEvent *)event;

// Informs the delegate of a change to the dimming amount.
- (void)sessionViewDimmingAmountDidChange:(CGFloat)newDimmingAmount;

// Is this this view part of a visible tab?
- (BOOL)sessionViewIsVisible;

// Drag entered this view.
- (NSDragOperation)sessionViewDraggingEntered:(id<NSDraggingInfo>)sender;
- (void)sessionViewDraggingExited:(id<NSDraggingInfo>)sender;

// Would the current drop target split this view?
- (BOOL)sessionViewShouldSplitSelectionAfterDragUpdate:(id<NSDraggingInfo>)sender;

// Perform a drag into this view.
- (BOOL)sessionViewPerformDragOperation:(id<NSDraggingInfo>)sender;
// Places the session being dragged as a float in this view's tab. Returns whether it was placed.
- (BOOL)sessionViewPlaceFloatingPaneAtWindowPoint:(NSPoint)point;

// Gives the title to show in the per-pane title bar.
- (nullable NSString *)sessionViewTitle;

// Size of one cell of text.
- (NSSize)sessionViewCellSize;

// Rows, columns in session.
- (VT100GridSize)sessionViewGridSize;

// Is this session's text view the first responder?
- (BOOL)sessionViewTerminalIsFirstResponder;
- (BOOL)sessionViewShouldDimOnlyText;
- (nullable NSColor *)sessionViewBackgroundColor;

// Gives the tab color for this session.
- (nullable NSColor *)sessionViewTabColor;

// Do two or more panes in this session's tab have different (non-nil) tab colors?
- (BOOL)sessionViewTabHasMultipleDistinctTabColors;

// Active pane border settings for browser sessions.
- (BOOL)sessionViewUseActivePaneBorder;
- (nullable NSColor *)sessionViewActivePaneBorderColor;
- (BOOL)sessionViewIsActiveSession;
- (BOOL)sessionViewIsInTraditionalFullScreen;

// Gives the hamburger menu.
- (nullable NSMenu *)sessionViewContextMenu;

// Close this session, optionally confirming with the user.
- (void)sessionViewConfirmAndClose;

// Start dragging this session.
- (void)sessionViewBeginDrag;

// How tall does the scrollview's document view need to be?
- (CGFloat)sessionViewDesiredHeightOfDocumentView;

// Should we update the sizes of our subviews when we resize?
- (BOOL)sessionViewShouldUpdateSubviewsFramesAutomatically;

// Returns the accepted size.
- (NSSize)sessionViewScrollViewWillResize:(NSSize)proposedSize;
- (void)sessionViewScrollViewDidResize;

// User double clicked on title view.
- (void)sessionViewDoubleClickOnTitleBar;

// Make the textview the first responder
- (void)sessionViewBecomeFirstResponder;

// Current window changed.
- (void)sessionViewDidChangeWindow;

// Announcement shown, changed, or removed.
- (void)sessionViewAnnouncementDidChange:(SessionView *)sessionView;

- (void)sessionViewUserScrollDidChange:(BOOL)userScroll;

- (void)sessionViewDidChangeHoverURLVisible:(BOOL)visible;
- (void)sessionViewNeedsMetalFrameUpdate;

// Please stop using metal and then start again.
- (void)sessionViewRecreateMetalView;

- (nullable iTermStatusBarViewController *)sessionViewStatusBarViewController;

- (iTermVariableScope *)sessionViewScope;

- (BOOL)sessionViewUseSeparateStatusBarsPerPane;
- (CGFloat)sessionViewTransparencyAlpha;
- (NSRect)sessionViewFrameForLegacyView;
- (void)sessionViewDidChangeEffectiveAppearance;
- (BOOL)sessionViewCaresAboutMouseMovement;

- (NSRect)sessionViewOffscreenCommandLineFrameForView:(NSView *)view;
- (void)sessionViewUpdateComposerFrame;
- (NSDictionary *)sessionViewStatusBarAdvancedConfigurationDictionary;
- (CGFloat)desiredRightExtra;
- (void)sessionViewWillDraw;
- (BOOL)sessionViewIsLocked;
- (void)sessionViewToggleLock;
- (id<PSMPUAFontProvider>)sessionViewPUAFontProvider;
@end

typedef NS_ENUM(NSUInteger, iTermSessionViewFindDriver) {
    iTermSessionViewFindDriverDropDown,  // There is no status bar
    iTermSessionViewFindDriverTemporaryStatusBar,  // The find component will be added to the status bar while it's in use
    iTermSessionViewFindDriverPermanentStatusBar  // The find component is always in the status bar
};

@interface SessionView : NSView <SessionTitleViewDelegate>
// Unique per-process id of view, used for ordering them in PTYTab.
@property(nonatomic, assign) int viewId;

// If a modifier+digit switches panes, this is the value of digit. Used to show in title bar.
@property(nonatomic, assign) int ordinal;
@property(nonatomic, readonly, nullable) iTermAnnouncementViewController *currentAnnouncement;
@property(nonatomic, weak, nullable) id<iTermSessionViewDelegate> delegate;
@property(nonatomic, readonly, nullable) iTermSearchResultsMinimapView *searchResultsMinimap;
@property(nonatomic, readonly, nullable) iTermIncrementalMinimapView *marksMinimap;
@property(nonatomic, readonly) PTYScrollView *scrollview;
@property(nonatomic, readonly, nullable) PTYScroller *verticalScroller;
@property(nonatomic, readonly, nullable) iTermMetalDriver *driver;
@property(nonatomic, readonly, nullable) iTermMTKView *metalView;
@property(nonatomic, readonly) BOOL useMetal;

@property(nonatomic, readonly) BOOL isDropDownSearchVisible;
@property(nonatomic, weak, nullable) id<iTermFindDriverDelegate> findDriverDelegate;
@property(nonatomic, readonly) BOOL findViewIsHidden;
@property(nonatomic, readonly) BOOL findViewHasKeyboardFocus;
@property(nonatomic, readonly, nullable) iTermFindDriver *findDriver;
@property(nonatomic, readonly, nullable) iTermFindDriver *findDriverCreatingIfNeeded;
@property(nonatomic, readonly) NSSize internalDecorationSize;
// Vertical space the per-session toolbar (e.g. the workgroups toolbar) reserves at
// the top, or 0 when there is no toolbar. Parallel to -titleReservedHeight.
@property(nonatomic, readonly) CGFloat toolbarReservedHeight;
// Whether a decoration holding clickable controls (the toolbar, the title bar,
// the status bar, or a browser's navigation bar) overlaps `rect`, which is in
// window coordinates.
- (BOOL)clickableDecorationIntersectsWindowRect:(NSRect)rect;
// Clickable decorations that belong to the browser, if this is a browser session.
// Overridable for testing.
@property(nonatomic, readonly) NSArray<NSView *> *browserClickableDecorationViews;
@property(nonatomic, readonly) iTermSessionViewFindDriver findDriverType;
@property(nonatomic, weak, nullable) id<iTermSearchResultsMinimapViewDelegate> searchResultsMinimapViewDelegate;
@property(nonatomic, strong, nullable) iTermImageWrapper *image;
@property(nonatomic) iTermBackgroundImageMode imageMode;
@property(nonatomic, readonly) BOOL statusBarIsInPaneTitleBar;
@property(nonatomic, readonly) double adjustedDimmingAmount;
@property(nonatomic, readonly) iTermLegacyView *legacyView;

@property(nonatomic) CGFloat composerHeight;
@property(nonatomic, strong, nullable) NSNumber *preferredWidth;
@property(nonatomic, readonly) CGFloat desiredRightExtra;

// For macOS 10.14+ when subpixel AA is OFF, this draws the default background color. When there's
// a background image it will be translucent to effect blending. When subpixel AA is ON or the OS
// is 10.13 or earlier then this is hidden. It can't be used with subpixel AA because macOS isn't
// able to take the color it's drawing over into account when choosing the subpixel colors and it
// looks horrible.
@property(nonatomic, strong) iTermSessionBackgroundColorView *backgroundColorView;

// How far the metal view extends beyond the visible part of the viewport, such as under the title
// bar or bottom per-pane status bar.
@property(nonatomic, readonly) NSEdgeInsets extraMargins;
@property (nonatomic) CGFloat actualRightExtra;
// Monotonic time (it_timeSinceBoot) of the most recent redraw request. Bumped
// for any visual change that needs a repaint, including ones that don't change
// grid content (selection, cursor, hover). The companion live streamer polls
// this to know when to emit a new frame. PTYSession also sets it for a redraw
// that is requested now but drawn later, as when a hidden window's redraws are
// capped.
@property (nonatomic) NSTimeInterval lastRedrawRequestedAt;
// Subset of actualRightExtra that is reserved for right-gutter panel views
// (the rest is the timestamp slot, if any). Used to position timestamps at
// the inner edge of the panel area.
@property (nonatomic) CGFloat actualPanelReservation;
@property (nonatomic, readonly) BOOL isBrowser;

// The session's per-profile HDR-cursor setting (KEY_HDR_CURSOR). When on, the
// metal framebuffer is fp16 and EDR is engaged (via the metal view and the HDR
// engager) so the cursor can render brighter than white. Changing it while the
// metal renderer is active requires rebuilding the driver (the pixel format is
// baked into pipeline states); PTYSession does that via -bounceMetal.
@property (nonatomic) BOOL hdrCursorEnabled;

// The session's per-profile HDR-text setting (KEY_HDR_TEXT). Like
// hdrCursorEnabled it keeps EDR engaged and makes the metal framebuffer fp16, so
// changing it while the metal renderer is active also requires a driver rebuild.
// The text is only actually brightened in the focused pane; see
// iTermHDRTextGain().
@property (nonatomic) BOOL hdrTextEnabled;

// YES when either HDR feature is on. This decides the metal pixel format and
// whether the HDR engager holds EDR.
@property (nonatomic, readonly) BOOL wantsHDRFramebuffer;

@property (nonatomic) VT100ScreenProgress progress;
@property (nonatomic) BOOL enableProgressBars;
@property (nonatomic) BOOL showInlineProgressBar;
@property (nonatomic) CGFloat progressBarHeight;
@property (nonatomic, copy, nullable) NSString *progressBarColorScheme;
@property (nonatomic, readonly, nullable) SessionTitleView *title;
@property (nonatomic) NSSize savedSize;

// Returns YES if the toolbar's presence changed (meaning the session's usable
// height changed and the tab should refit).
- (BOOL)setToolbarItems:(NSArray<iTermSessionToolbarItem *> * _Nullable)toolbarItems;
- (void)moveToolbarTo:(SessionView *)other;
- (void)layoutContentsForNewlyActiveSession;
- (void)setBrowserViewController:(iTermBrowserViewController *)browserViewController
                      initialURL:(nullable NSString *)initialURL
                 restorableState:(nullable NSDictionary *)restorableState;

- (void)setTerminalBackgroundColor:(nullable NSColor *)color;

- (void)showFindUI;
- (void)createFindDriverIfNeeded;
- (void)showFilter;

- (void)findViewDidHide;
- (void)findDriverInvalidateFrame;
- (void)setUseMetal:(BOOL)useMetal dataSource:(id<iTermMetalDriverDataSource>)dataSource;;
- (void)didChangeMetalViewAlpha;
- (void)setTransparencyAlpha:(CGFloat)transparencyAlpha
                       blend:(CGFloat)blend;

+ (double)titleHeight;
+ (CGFloat)toolbarHeight;
+ (NSDate*)lastResizeDate;
+ (void)windowDidResize;

- (void)requestRedraw;
// Partial redraw for the legacy renderer. `rect` is in the legacy view's coordinate space; an
// empty rect means the whole view, as with -requestRedraw.
// The Metal path always redraws its full drawable; the rect is only honored for the legacy view.
- (void)requestRedrawInRect:(NSRect)rect;

- (void)setDimmed:(BOOL)isDimmed;
- (void)setBackgroundDimmed:(BOOL)backgroundDimmed;
- (void)updateDim;
- (void)updateColors;
- (void)updateActivePaneBorder;
- (void)saveFrameSize;
- (void)restoreFrameSize;
- (void)setSplitSelectionMode:(SplitSelectionMode)mode move:(BOOL)move session:(nullable id)session;
- (BOOL)setShowTitle:(BOOL)value adjustScrollView:(BOOL)adjustScrollView;
- (BOOL)showTitle;

- (BOOL)setShowBottomStatusBar:(BOOL)value adjustScrollView:(BOOL)adjustScrollView;
- (BOOL)showBottomStatusBar;

- (void)setTitle:(nullable NSString *)title;
// For tmux sessions, autoresizing is turned off so the title must be moved
// manually. This repositions the title view and the find view.
- (void)updateTitleFrame;

// Returns the largest possible scrollview frame size that can fit in
// this SessionView.
// It only differs from the scrollview's size for tmux tabs, for which
// autoresizing is off.
- (NSSize)maximumPossibleScrollViewContentSize;

// Smallest SessionView frame that contains our contents based on the session's
// rows and columns.
- (NSSize)compactFrame;

- (void)updateScrollViewFrame;

// Layout subviews if automatic updates are allowed by the delegate.
- (void)updateLayout;
- (void)updateAnnouncementFrame;

// The frame excluding the per-pane titlebar.
- (NSRect)contentRect;

// Insets the rect by the titlebar and status bar if they are present.
- (NSRect)insetRect:(NSRect)rect flipped:(BOOL)flipped includeBottomStatusBar:(BOOL)includeBottomStatusBar;

- (void)addAnnouncement:(iTermAnnouncementViewController *)announcement;

- (void)createSplitSelectionView;
- (SplitSessionHalf)removeSplitSelectionView;

- (BOOL)setHoverURL:(nullable NSString *)url anchorFrame:(NSRect)anchorFrame;
- (BOOL)hasHoverURL;
- (void)reallyUpdateMetalViewFrame;
- (void)invalidateStatusBar;
- (void)updateFindDriver;
- (void)takeStatusBarViewFrom:(SessionView *)donor;

- (void)addSubviewBelowFindView:(nullable NSView *)aView;

// This keeps you from adding views over the find view.
- (void)addSubview:(NSView *)view NS_UNAVAILABLE;
- (void)removeMetalView;

- (void)tabColorDidChange;
- (void)didBecomeVisible;
- (void)showUnobtrusiveMessage:(NSString *)message;
- (void)showUnobtrusiveMessage:(NSString *)message duration:(NSTimeInterval)duration;
- (void)showUploadIndicatorWithFilename:(NSString *)filename onCancel:(void (^)(void))onCancel;
- (void)hideUploadIndicator;
- (void)setSuppressLegacyDrawing:(BOOL)suppressLegacyDrawing;
- (void)takeFindDriverFrom:(SessionView *)donorView delegate:(id<iTermFindDriverDelegate>)delegate;

// Sets the next responder for the dropdown find view controller so you can still use menu items
// vended by PTYTextView when it is focused.
- (void)setMainResponder:(NSResponder *)responder;
- (void)updateForAppearanceChange;
- (void)smearCursorFrom:(NSRect)from to:(NSRect)to color:(NSColor *)color;

// Whether a view other than this one (a floating pane) is in front of it at the given point.
- (BOOL)locationIsCoveredByAnotherView:(NSPoint)locationInWindow;

// Uses the Metal debug offscreen rendering path to capture a frame as an NSImage.
- (nullable NSImage *)drawMetalFrameToImage;

// Session note
- (void)showSessionNoteWithModel:(iTermSessionNoteModel *)model;
- (void)restoreSessionNoteWithModel:(iTermSessionNoteModel *)model;
- (void)setSessionNoteCollapsed:(BOOL)collapsed;
- (void)hideSessionNote;
- (void)hideSessionNoteIfEmpty;
@property(nonatomic, readonly) BOOL isSessionNoteVisible;

// Code review prompt overlay (created in a Swift extension on SessionView).
@property(nonatomic, weak, nullable) iTermCodeReviewPromptView *codeReviewPromptOverlay;

// Diff-waiting prompt overlay shown on .diff-mode workgroup peers while
// no pending change has been detected. Same lifetime/host pattern as
// codeReviewPromptOverlay above.
@property(nonatomic, weak, nullable) iTermDiffWaitingPromptView *diffWaitingPromptOverlay;

@end

@interface SessionView (CodeReviewPromptOverlay)
- (void)presentCodeReviewPromptOverlayWithDefaultPrompt:(nullable NSString *)defaultPrompt
                                                onStart:(void (^)(NSString *text))onStart;
@end

@interface SessionView (DiffWaitingPromptOverlay)
- (void)presentDiffWaitingPromptOverlayWithOnRunAnyway:(void (^)(void))onRunAnyway;
- (void)presentDiffWaitingPromptOverlayForQueuedReloadWithOnRunAnyway:(void (^)(void))onRunAnyway
                                                             onCancel:(void (^)(void))onCancel;
- (void)dismissDiffWaitingPromptOverlay;
@end

NS_ASSUME_NONNULL_END
