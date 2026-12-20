#import "SessionView.h"
#import "DebugLogging.h"
#import "FutureMethods.h"
#import "iTermTexture.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermCursor.h"
#import "iTermAnnouncementViewController.h"
#import "iTermBackgroundColorView.h"
#import "iTermDropDownFindViewController.h"
#import "iTermFindDriver.h"
#import "iTermFindPasteboard.h"
#import "iTermGenericStatusBarContainer.h"
#import "iTermImageView.h"
#import "iTermIntervalTreeObserver.h"
#import "iTermMetalClipView.h"
#import "iTermMetalDeviceProvider.h"
#import "iTermMetalDriver.h"
#import "iTermMetalRenderer.h"
#import "iTermPreferences.h"
#import "iTermSearchResultsMinimapView.h"
#import "iTermStatusBarContainerView.h"
#import "iTermStatusBarLayout.h"
#import "iTermStatusBarSearchFieldComponent.h"
#import "iTermStatusBarViewController.h"
#import "iTermTheme.h"
#import "NSAppearance+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSDate+iTerm.h"
#import "NSTimer+iTerm.h"
#import "NSView+iTerm.h"
#import "NSView+RecursiveDescription.h"
#import "MovePaneController.h"
#import "PSMMinimalTabStyle.h"
#import "PSMTabDragAssistant.h"
#import "PTYScrollView.h"
#import "PTYSession.h"
#import "PTYTab.h"
#import "PTYTextView.h"
#import "PTYWindow.h"
#import "ProfilesColorsPreferencesViewController.h"
#import "SessionTitleView.h"
#import "SplitSelectionView.h"

#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>

static int nextViewId;

static const CGFloat iTermGetSessionViewTitleHeight(void) {
    return iTermGetStatusBarHeight() + 1;
}

static const CGFloat iTermGetSessionViewToolbarHeight(void) {
    return 40;
}

// Last time any window was resized TODO(georgen):it would be better to track per window.
static NSDate* lastResizeDate_;

NSString *const SessionViewWasSelectedForInspectionNotification = @"SessionViewWasSelectedForInspectionNotification";


@interface iTermHoverContainerView : NSView
@property (nonatomic, copy) NSString *url;
@end

@implementation iTermHoverContainerView {
    NSVisualEffectView *_vev;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        const CGFloat radius = 4;
        _vev = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
        _vev.wantsLayer = YES;
        _vev.blendingMode = NSVisualEffectBlendingModeWithinWindow;
        _vev.material = NSVisualEffectMaterialSheet;
        _vev.state = NSVisualEffectStateActive;
        _vev.layer.cornerRadius = radius;
        _vev.layer.borderWidth = 1;
        _vev.layer.borderColor = [[self desiredBorderColor] CGColor];
        [self addSubview:_vev positioned:NSWindowBelow relativeTo:self.subviews.firstObject];
        _vev.autoresizingMask = (NSViewWidthSizable | NSViewHeightSizable);
        self.autoresizesSubviews = YES;
    }
    return self;
}

- (void)viewDidChangeEffectiveAppearance {
    _vev.layer.borderColor = [[self desiredBorderColor] CGColor];
}

- (NSColor *)desiredBorderColor {
    if ([self.effectiveAppearance it_isDark]) {
        return [NSColor colorWithWhite:0.9 alpha:0.25];
    } else {
        return [NSColor colorWithWhite:0 alpha:0.25];
    }
}

- (void)drawRect:(NSRect)dirtyRect {
}

@end

@interface SessionView () <
    iTermAnnouncementDelegate,
    iTermFindDriverDelegate,
    iTermGenericStatusBarContainer,
    iTermLegacyViewDelegate,
    iTermSearchResultsMinimapViewDelegate,
    iTermSessionNoteViewDelegate,
    NSDraggingSource,
    PTYScrollerDelegate,
    SplitSelectionViewDelegate>
@property(nonatomic, strong) PTYScrollView *scrollview;
@end

@implementation SessionView {
    // The pane drag over this view will place a float rather than split this view.
    BOOL _dragPlacesFloatingPane;
    // A tab drag entered while locked to its tab bar, so it was refused. It is let
    // in once it unlocks.
    BOOL _tabDragEntryDeferred;
    // Whether the pointer is over a part of this view that nothing covers, as far as entered, exited
    // and moved events tell. Tracking areas ignore floating panes, so crossing a float's edge inside
    // this view's tracking area produces no event of its own.
    BOOL _pointerIsOverUncoveredPart;
    NSMutableArray *_announcements;
    BOOL _inDealloc;
    iTermAnnouncementViewController *_currentAnnouncement;

    BOOL _dim;
    BOOL _backgroundDimmed;

    // Saved size for unmaximizing.
    NSSize _savedSize;

    // When moving a pane, a view is put over all sessions to help the user
    // choose how to split the destination.
    SplitSelectionView *_splitSelectionView;

    BOOL _showTitle;
    BOOL _showBottomStatusBar;
    SessionTitleView *_title;

    iTermHoverContainerView *_hoverURLView;
    NSTextField *_hoverURLTextField;
    NSRect _urlAnchorFrame;

    BOOL _useMetal;
    iTermHDREngager *_hdrEngager;
    iTermMetalClipView *_metalClipView;
    iTermDropDownFindViewController *_dropDownFindViewController;
    iTermFindDriver *_dropDownFindDriver;
    iTermFindDriver *_permanentStatusBarFindDriver;
    iTermFindDriver *_temporaryStatusBarFindDriver;
    iTermGenericStatusBarContainer *_genericStatusBarContainer;
    iTermImageView *_imageView;
    NSColor *_terminalBackgroundColor;

    // For macOS 10.14+ when subpixel AA is turned on and the scroller style is legacy, this draws
    // some blended default background color under the vertical scroller. In all other conditions
    // its frame is 0x0.
    iTermScrollerBackgroundColorView *_legacyScrollerBackgroundView;
    iTermUnobtrusiveMessage *_unobtrusiveMessage;
    iTermUploadIndicator *_uploadIndicator;
    iTermStatusBarFilterComponent *_temporaryFilterComponent;
    iTermCursorSmearView *_smearView;
    NSInteger _contentViewIndex;  // for metal or legacy view - whatever draws terminal content goes at this index.
    iTermSelectSessionButton *_sessionSelectorButton;

    // Don't dim while color settings is open.
    int _colorsSettingsVisible;

    iTermProgressBarView *_progressBar;

    // Border view for active pane indication (used for browser sessions)
    iTermActivePaneBorderView *_activePaneBorderView;

    iTermSessionNoteView *_sessionNoteView;
    // Bounds size in effect the last time the session note was positioned. Used
    // to shift the note so it keeps its distance from the top-right corner as
    // the session resizes.
    NSSize _lastSessionNoteBoundsSize;
    iTermSessionToolbarView *_toolbarView;
    __weak iTermCodeReviewPromptView *_codeReviewPromptOverlay;
    __weak iTermDiffWaitingPromptView *_diffWaitingPromptOverlay;

    iTermRightGutterController *_rightGutterController;
}

+ (double)titleHeight {
    return iTermGetSessionViewTitleHeight();
}

+ (CGFloat)toolbarHeight {
    return iTermGetSessionViewToolbarHeight();
}

+ (void)initialize {
    if (self == [SessionView self]) {
        lastResizeDate_ = [NSDate date];
    }
}

+ (void)windowDidResize {
    lastResizeDate_ = [NSDate date];
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self registerForDraggedTypes:@[ iTermMovePaneDragType, @"com.iterm2.psm.controlitem" ]];
        lastResizeDate_ = [NSDate date];
        _showInlineProgressBar = YES;
        _announcements = [[NSMutableArray alloc] init];

        _imageView = [[iTermImageView alloc] init];
        _imageView.hidden = YES;
        _imageView.frame = NSMakeRect(0, 0, frame.size.width, frame.size.height);
        _imageView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:_imageView];

        _backgroundColorView = [[iTermSessionBackgroundColorView alloc] init];
        _backgroundColorView.layer = [[CALayer alloc] init];
        _backgroundColorView.wantsLayer = YES;
        _backgroundColorView.frame = NSMakeRect(0, 0, frame.size.width, frame.size.height);
        _backgroundColorView.layer.actions = @{@"backgroundColor": [NSNull null]};
        [self addSubview:_backgroundColorView];

        // --- Subsequent views appear overtop terminal contents ---
        _contentViewIndex = self.subviews.count;

        _legacyScrollerBackgroundView = [[iTermScrollerBackgroundColorView alloc] init];
        _legacyScrollerBackgroundView.layer = [[CALayer alloc] init];
        _legacyScrollerBackgroundView.wantsLayer = YES;
        _legacyScrollerBackgroundView.frame = NSMakeRect(0, 0, 0, 0);
        _legacyScrollerBackgroundView.layer.actions = @{@"backgroundColor": [NSNull null]};
        _legacyScrollerBackgroundView.hidden = YES;
        [self addSubview:_legacyScrollerBackgroundView];

        _smearView = [[iTermCursorSmearView alloc] init];
        [self addSubview:_smearView];

        // Set up find view
        _dropDownFindViewController = [self newDropDownFindView];
        _dropDownFindDriver = [[iTermFindDriver alloc] initWithViewController:_dropDownFindViewController
                                                         filterViewController:_dropDownFindViewController];

        // Assign a globally unique view ID.
        _viewId = nextViewId++;

        // Allocate a scrollview
        NSRect aRect = self.frame;
        _scrollview = [[PTYScrollView alloc] initWithFrame:NSMakeRect(0,
                                                                      0,
                                                                      aRect.size.width,
                                                                      aRect.size.height)
                                       hasVerticalScroller:NO];
        self.verticalScroller.ptyScrollerDelegate = self;
        [_scrollview setAutoresizingMask:(NSViewWidthSizable | NSViewHeightSizable)];

        _metalClipView = [[iTermMetalClipView alloc] initWithFrame:_scrollview.contentView.frame];
        _metalClipView.metalView = _metalView;
        _scrollview.contentView = _metalClipView;
        _scrollview.drawsBackground = NO;

        // assign the main view
        [self addSubviewBelowFindView:_scrollview];

        if ([iTermAdvancedSettingsModel showLocationsInScrollbar]) {
            _searchResultsMinimap = [[iTermSearchResultsMinimapView alloc] init];
            _searchResultsMinimap.delegate = self;
            [self addSubviewBelowFindView:_searchResultsMinimap];
            iTermTuple<NSColor *, NSColor *> *(^tuple)(NSColor *) = ^iTermTuple<NSColor *, NSColor *> *(NSColor *color) {
                NSColor *saturated = [NSColor colorWithHue:color.hueComponent
                                                saturation:1
                                                brightness:1
                                                     alpha:1];
                return [iTermTuple tupleWithObject:saturated
                                         andObject:[saturated colorDimmedBy:0.2 towardsGrayLevel:1]];
            };
            // This order must match the iTermIntervalTreeObjectType enum.
            NSArray<iTermTuple<NSColor *, NSColor *> *> *colors = @[
                // Blue mark
                tuple([iTermTextDrawingHelper successMarkColor]),

                 // Yellow mark
                [iTermTuple tupleWithObject:[iTermTextDrawingHelper otherMarkColor]
                                  andObject:[[iTermTextDrawingHelper otherMarkColor] colorDimmedBy:0.2 towardsGrayLevel:1]],

                // Red mark
                tuple([iTermTextDrawingHelper errorMarkColor]),

                // Manually created mark or prompt without code
                [iTermTuple tupleWithObject:[NSColor colorWithWhite:0.5 alpha:1]
                                  andObject:[NSColor colorWithWhite:0.7 alpha:1]],

                // Annotation
                tuple([NSColor it_colorInDefaultColorSpaceWithRed:1 green:1 blue:0 alpha:1]),
            ];
            _marksMinimap = [[iTermIncrementalMinimapView alloc] initWithColors:colors];
            [self addSubviewBelowFindView:_marksMinimap];
        }

        [self installLegacyView];
        [self installHDREngager];

#if ENABLE_LOW_POWER_GPU_DETECTION
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(preferredMetalDeviceDidChange:)
                                                     name:iTermMetalDeviceProviderPreferredDeviceDidChangeNotification
                                                   object:nil];
#endif
        _rightGutterController = [[iTermRightGutterController alloc] initWithSessionView:self];
        [self updateSessionSelectorButton];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(scrollerStyleDidChange:)
                                                     name:@"NSPreferredScrollerStyleDidChangeNotification"
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(sessionSelectorStatusDidChange:)
                                                     name:iTermSessionSelector.statusDidChange
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(colorPreferencesDidDisappear:)
                                                     name:iTermColorPreferencesDidDisappear
                                                   object:nil];
         [[NSNotificationCenter defaultCenter] addObserver:self
                                                  selector:@selector(colorPreferencesDidAppear:)
                                                      name:iTermColorPreferencesDidAppear
                                                    object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(windowKeyStatusDidChange:)
                                                     name:NSWindowDidBecomeKeyNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(windowKeyStatusDidChange:)
                                                     name:NSWindowDidResignKeyNotification
                                                   object:nil];

    }
    return self;
}

- (void)viewWillDraw {
    [self.delegate sessionViewWillDraw];
    [super viewWillDraw];
}

- (void)moveToolbarTo:(SessionView *)other {
    RLog(@"moveToolbarTo: from %p (frame=%@) to %p (frame=%@)",
         self, NSStringFromRect(self.frame),
         other, NSStringFromRect(other.frame));
    [other->_toolbarView removeFromSuperview];
    other->_toolbarView = _toolbarView;
    [other addSubviewBelowFindView:_toolbarView];
    _toolbarView = nil;
    // Both views' reserved-height calculations just changed, so re-run layout
    // to reposition scrollview/browser content and the toolbar itself.
    [self updateLayout];
    [other updateLayout];
}

- (void)layoutContentsForNewlyActiveSession {
    // Called right after a peer swap puts this view on screen. The destination
    // SessionView's frame often didn't change size during the swap, so
    // -resizeSubviewsWithOldSize: didn't fire, and updatePaneTitles'
    // setToolbarItems: path returns changedToolbar==NO (the toolbar was moved,
    // not added or removed). Force a layout so browser / scrollview frames
    // reflect this view's current toolbar state.
    RLog(@"layoutContentsForNewlyActiveSession on %p frame=%@ toolbar=%p scrollview.frame=%@",
         self, NSStringFromRect(self.frame), _toolbarView,
         NSStringFromRect([self scrollview].frame));
    [self updateLayout];
    DLog(@"layoutContentsForNewlyActiveSession AFTER on %p scrollview.frame=%@",
         self, NSStringFromRect([self scrollview].frame));
}

- (BOOL)setToolbarItems:(NSArray<iTermSessionToolbarItem *> *)toolbarItems {
    const BOOL hadToolbar = (_toolbarView != nil);
    const BOOL shouldHaveToolbar = (toolbarItems.count > 0);
    const BOOL presenceChanged = (hadToolbar != shouldHaveToolbar);
    DLog(@"setToolbarItems on %p: hadToolbar=%d shouldHave=%d presenceChanged=%d items=%@",
         self, hadToolbar, shouldHaveToolbar, presenceChanged, @(toolbarItems.count));
    if (!shouldHaveToolbar) {
        if (_toolbarView) {
            [_toolbarView removeFromSuperview];
            _toolbarView = nil;
        }
    } else if (_toolbarView) {
        [_toolbarView setItems:toolbarItems];
    } else {
        _toolbarView = [[iTermSessionToolbarView alloc] initWithItems:toolbarItems];
        [_toolbarView setTransparencyAlpha:[self.delegate sessionViewTransparencyAlpha]];
        [self addSubviewBelowFindView:_toolbarView];
    }
    if (presenceChanged) {
        // Otherwise nothing changes size, since the toolbar lays out its own items. A needless
        // layout would briefly turn off the GPU renderer (see updateMetalViewFrame), and this gets
        // called whenever the session's profile changes. Issue 13281.
        [self updateLayout];
    }
    return presenceChanged;
}

- (CGFloat)toolbarReservedHeight {
    return _toolbarView ? iTermGetSessionViewToolbarHeight() : 0;
}

- (CGFloat)titleReservedHeight {
    return _showTitle ? iTermGetSessionViewTitleHeight() : 0;
}

- (BOOL)clickableDecorationIntersectsWindowRect:(NSRect)rect {
    NSMutableArray<NSView *> *decorations = [NSMutableArray array];
    if (_toolbarView) {
        [decorations addObject:_toolbarView];
    }
    if (_showTitle && _title) {
        [decorations addObject:_title];
    }
    if (_showBottomStatusBar && _genericStatusBarContainer) {
        [decorations addObject:_genericStatusBarContainer];
    }
    [decorations addObjectsFromArray:self.browserClickableDecorationViews];
    return [decorations anyWithBlock:^BOOL(NSView *view) {
        if (!view.window || view.isHiddenOrHasHiddenAncestor) {
            return NO;
        }
        return NSIntersectsRect([view convertRect:view.bounds toView:nil], rect);
    }];
}

- (NSArray<NSView *> *)browserClickableDecorationViews {
    return _browserViewController.clickableDecorationViews ?: @[];
}

- (void)updateToolbarFrame {
    if (!_toolbarView) {
        return;
    }
    const CGFloat titleHeight = _showTitle ? iTermGetSessionViewTitleHeight() : 0;
    const CGFloat toolbarHeight = iTermGetSessionViewToolbarHeight();
    _toolbarView.frame = NSMakeRect(0,
                                    self.bounds.size.height - titleHeight - toolbarHeight,
                                    self.bounds.size.width,
                                    toolbarHeight);
}

- (void)setBrowserViewController:(iTermBrowserViewController *)browserViewController
                      initialURL:(NSString *)initialURL
                 restorableState:(NSDictionary *)restorableState {
    _browserViewController = browserViewController;

    // Set initial frame to avoid constraint conflicts
    CGFloat titleHeight = _showTitle ? _title.frame.size.height : 0;
    CGFloat toolbarHeight = [self toolbarReservedHeight];
    CGFloat reservedSpaceOnBottom = _showBottomStatusBar ? iTermGetStatusBarHeight() : 0;
    NSRect initialFrame = NSMakeRect(0,
                                     reservedSpaceOnBottom,
                                     self.frame.size.width,
                                     self.frame.size.height - titleHeight - toolbarHeight - reservedSpaceOnBottom);
    _browserViewController.view.frame = initialFrame;

    // This magic incantation prevents auto layout from virally eating everything in the window preventing it from resizing.
    // I am so unbelievably lucky that this works. It seems like the only real fix is to make *everything* use auto layout
    // and I would sooner die.
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __typeof(self) strongSelf = weakSelf;
        [strongSelf finishInstallingBrowserWithInitialURL:initialURL
                                          restorableState:restorableState];
    });
}

- (void)finishInstallingBrowserWithInitialURL:(NSString *)initialURL
                              restorableState:(NSDictionary *)restorableState {
    [self it_insertSubview:_browserViewController.view atIndex:_contentViewIndex + 1];

    // Hide terminal views when in browser mode
    [self setTerminalViewsHidden:YES];

    [self updateLayout];

    [_browserViewController loadRestorableState:restorableState orURL:initialURL];

    NSResponder *prev = self.nextResponder;
    [self setMainResponder:_browserViewController];
    _browserViewController.nextResponder = prev;
    [self.window makeFirstResponder:_browserViewController];
}

- (BOOL)isBrowser {
    return _browserViewController != nil;
}

- (void)setTerminalViewsHidden:(BOOL)hidden {
    _scrollview.hidden = hidden;
    _scrollview.documentView.hidden = YES;
    if (_metalView) {
        _metalView.hidden = hidden;
    }
    if (_legacyView) {
        _legacyView.hidden = hidden;
    }
    _imageView.hidden = hidden;
    if (_legacyScrollerBackgroundView) {
        _legacyScrollerBackgroundView.hidden = hidden;
    }
    if (_backgroundColorView) {
        _backgroundColorView.hidden = hidden;
    }
    if (_smearView) {
        _smearView.hidden = hidden;
    }
    if (_searchResultsMinimap) {
        _searchResultsMinimap.hidden = hidden;
    }
    if (_marksMinimap) {
        _marksMinimap.hidden = hidden;
    }
}

- (void)setImage:(iTermImageWrapper *)image {
    _imageView.image = image;
    [self updateImageAndBackgroundViewVisibility];
}

- (iTermImageWrapper *)image {
    if (_imageView.hidden) {
        return nil;
    }
    return _imageView.image;
}

- (void)setImageMode:(iTermBackgroundImageMode)imageMode {
    _imageMode = imageMode;
    _imageView.contentMode = imageMode;
}

- (void)setTerminalBackgroundColor:(NSColor *)color {
    if ([NSObject object:_terminalBackgroundColor isEqualToObject:color]) {
        return;
    }
    _terminalBackgroundColor = color;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    _imageView.backgroundColor = color;
    _legacyScrollerBackgroundView.backgroundColor = color;
    _backgroundColorView.backgroundColor = color;

    DLog(@"setTerminalBackgroundColor:%@ %@\n%@", color, self.delegate, [NSThread callStackSymbols]);
    if (color && _metalView.alphaValue < 1) {
        DLog(@"setTerminalBackgroundColor: Set background color view hidden=%@ because metalview is not opaque", @(!iTermTextIsMonochrome()));
        _backgroundColorView.hidden = !iTermTextIsMonochrome();
        _legacyScrollerBackgroundView.hidden = iTermTextIsMonochrome();
    } else {
        DLog(@"setTerminalBackgroundColor: Set background color view hidden=YES because bg color (%@) is nil or metalView.alphaValue (%@) == 1",
             color, @(_metalView.alphaValue));
        _backgroundColorView.hidden = YES;
        _legacyScrollerBackgroundView.hidden = YES;
    }
    [self setNeedsDisplay:YES];
    [CATransaction commit];
    [self updateMinimapAlpha];
    _progressBar.darkMode = color.isDark;
    _progressBar.profileBackgroundColor = color;
}

- (void)setTransparencyAlpha:(CGFloat)transparencyAlpha
                       blend:(CGFloat)blend {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _backgroundColorView.transparency = 1 - transparencyAlpha;
    _backgroundColorView.blend = blend;
    if (![iTermPreferences perPaneBackgroundImage]) {
        // This is unfortunate but because I can't use an imageview behind everything when
        // subpixel AA is enabled, I have to draw *something* behind the legacy scrollers.
        // NSImageView is not equipped to do the job.
        _legacyScrollerBackgroundView.transparency = 0;
        _legacyScrollerBackgroundView.blend = 0;
    } else {
        _legacyScrollerBackgroundView.transparency = 1 - transparencyAlpha;
        _legacyScrollerBackgroundView.blend = blend;
    }
    _imageView.transparency = 1 - transparencyAlpha;
    _imageView.blend = blend;
    [_toolbarView setTransparencyAlpha:transparencyAlpha];
    [CATransaction commit];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _inDealloc = YES;
    if (self.verticalScroller.ptyScrollerDelegate == self) {
        self.verticalScroller.ptyScrollerDelegate = nil;
    }
    [_title removeFromSuperview];
    [self unregisterDraggedTypes];
    [_currentAnnouncement dismiss];
    while (self.trackingAreas.count) {
        [self removeTrackingArea:self.trackingAreas[0]];
    }
    _metalView.delegate = nil;
}

- (iTermDropDownFindViewController *)newDropDownFindView {
    NSString *nibName;
    if ([iTermAdvancedSettingsModel useOldStyleDropDownViews]) {
        nibName = @"FindView";
    } else {
        nibName = @"MinimalFindView";
    }

    iTermDropDownFindViewController *dropDownViewController =
        [[iTermDropDownFindViewController alloc] initWithNibName:nibName
                                                          bundle:[NSBundle bundleForClass:self.class]];
    [[dropDownViewController view] setHidden:YES];
    [super addSubview:dropDownViewController.view];
    [self updateDropDownFrame:dropDownViewController];
    return dropDownViewController;
}

- (void)findDriverInvalidateFrame {
    [self updateDropDownFrame:_dropDownFindViewController];
}

- (void)updateDropDownFrame:(iTermDropDownFindViewController *)dropDownViewController {
    NSRect aRect = [self frame];
    NSSize size = [dropDownViewController desiredSize];
    const NSPoint origin = NSMakePoint(aRect.size.width - size.width - 30,
                                       aRect.size.height - size.height);
    [dropDownViewController setOffsetFromTopRightOfSuperview:NSMakeSize(30, 0)];
    [dropDownViewController.view setFrame:NSMakeRect(origin.x, origin.y, size.width, size.height)];
    [dropDownViewController layoutSubviews];
}

- (BOOL)isDropDownSearchVisible {
    return _findDriverType == iTermSessionViewFindDriverDropDown && _dropDownFindDriver.isVisible;
}

- (void)takeFindDriverFrom:(SessionView *)donorView delegate:(id<iTermFindDriverDelegate>)delegate {
    RLog(@"Take find driver from %@, give it to %@ with delegate %@", donorView, self, delegate);
    if (_dropDownFindDriver.viewController.isViewLoaded) {
        [_dropDownFindDriver.viewController.view removeFromSuperview];
    }

    _findDriverType = donorView->_findDriverType;

    _dropDownFindViewController = donorView->_dropDownFindViewController;
    donorView->_dropDownFindViewController = nil;

    _dropDownFindDriver = donorView->_dropDownFindDriver;
    _temporaryStatusBarFindDriver = donorView->_temporaryStatusBarFindDriver;
    _permanentStatusBarFindDriver = donorView->_permanentStatusBarFindDriver;

    donorView->_dropDownFindDriver = nil;
    donorView->_temporaryStatusBarFindDriver = nil;
    donorView->_permanentStatusBarFindDriver = nil;

    [self setFindDriverDelegate:delegate];

    if (_dropDownFindDriver.viewController.isViewLoaded) {
        [self addSubview:_dropDownFindDriver.viewController.view];
    }
    [self updateFindDriver];
    [self updateFindViewFrame];
}

- (void)setFindDriverDelegate:(id<iTermFindDriverDelegate>)delegate {
    _dropDownFindDriver.delegate = delegate;
    _temporaryStatusBarFindDriver.delegate = delegate;
    _permanentStatusBarFindDriver.delegate = delegate;
}

- (id<iTermFindDriverDelegate>)findDriverDelegate {
    return _dropDownFindDriver.delegate;
}

- (BOOL)findViewHasKeyboardFocus {
    switch (_findDriverType) {
        case iTermSessionViewFindDriverDropDown:
            return !_dropDownFindDriver.isVisible;
        case iTermSessionViewFindDriverPermanentStatusBar:
            return NO;
        case iTermSessionViewFindDriverTemporaryStatusBar:
            return !_temporaryStatusBarFindDriver.isVisible;
    }
    assert(false);
    return YES;
}

- (BOOL)findViewIsHidden {
    switch (_findDriverType) {
        case iTermSessionViewFindDriverDropDown:
            return !_dropDownFindDriver.isVisible;
        case iTermSessionViewFindDriverPermanentStatusBar:
            return NO;
        case iTermSessionViewFindDriverTemporaryStatusBar:
            return self.delegate.sessionViewStatusBarViewController.temporaryLeftComponent == nil;
    }
    assert(false);
    return YES;
}

- (iTermFindDriver *)findDriver {
    switch (_findDriverType) {
        case iTermSessionViewFindDriverDropDown:
            return _dropDownFindDriver;
        case iTermSessionViewFindDriverPermanentStatusBar:
            return _permanentStatusBarFindDriver;
        case iTermSessionViewFindDriverTemporaryStatusBar:
            return _temporaryStatusBarFindDriver;
    }
    assert(false);
    return nil;
}

- (iTermFindDriver *)findDriverCreatingIfNeeded {
    switch (_findDriverType) {
        case iTermSessionViewFindDriverDropDown:
        case iTermSessionViewFindDriverPermanentStatusBar:
            break;
        case iTermSessionViewFindDriverTemporaryStatusBar:
            if (!_temporaryStatusBarFindDriver) {
                [self loadTemporaryStatusBarFindDriverWithStatusBarViewController:[self.delegate sessionViewStatusBarViewController]];
            }
    }
    return self.findDriver;
}

- (NSSize)internalDecorationSize {
    NSSize size = NSZeroSize;
    if (_showTitle) {
        size.height += _title.frame.size.height;
    }
    size.height += [self toolbarReservedHeight];
    if (_showBottomStatusBar) {
        size.height += iTermGetStatusBarHeight();
    }
    return size;
}

- (void)loadTemporaryStatusBarFindDriverWithStatusBarViewController:(iTermStatusBarViewController *)statusBarViewController {
    NSString *query = [[iTermFindPasteboard sharedInstance] stringValue] ?: @"";
    _findDriverType = iTermSessionViewFindDriverTemporaryStatusBar;
    NSDictionary *knobs = @{ iTermStatusBarPriorityKey: @(INFINITY),
                             iTermStatusBarSearchComponentIsTemporaryKey: @YES };
    NSDictionary *configuration = @{ iTermStatusBarComponentConfigurationKeyKnobValues: knobs};
    iTermStatusBarSearchFieldComponent *component =
    [[iTermStatusBarSearchFieldComponent alloc] initWithConfiguration:configuration
                                                                scope:self.delegate.sessionViewScope];
    _temporaryStatusBarFindDriver = [[iTermFindDriver alloc] initWithViewController:component.statusBarComponentSearchViewController
                                                               filterViewController:statusBarViewController.filterViewController];
    _temporaryStatusBarFindDriver.delegate = _dropDownFindDriver.delegate;
    _temporaryStatusBarFindDriver.findString = query;
    component.statusBarComponentSearchViewController.driver = _temporaryStatusBarFindDriver;
    statusBarViewController.temporaryLeftComponent = component;
    [_temporaryStatusBarFindDriver open];
}

- (iTermStatusBarFilterComponent *)temporaryFilterComponent {
    if (_temporaryFilterComponent) {
        return _temporaryFilterComponent;
    }
    NSDictionary *knobs = @{ iTermStatusBarPriorityKey: @(INFINITY),
                             iTermStatusBarFilterComponent.isTemporaryKey: @YES };
    NSDictionary *configuration = @{ iTermStatusBarComponentConfigurationKeyKnobValues: knobs,
                                     iTermStatusBarComponentConfigurationKeyLayoutAdvancedConfigurationDictionaryValue: self.delegate.sessionViewStatusBarAdvancedConfigurationDictionary ?: @{}};
    iTermStatusBarFilterComponent *component =
    [[iTermStatusBarFilterComponent alloc] initWithConfiguration:configuration
                                                           scope:self.delegate.sessionViewScope];
    return component;
}

- (void)showFilter {
    DLog(@"showFilter");
    iTermStatusBarViewController *statusBarViewController = self.delegate.sessionViewStatusBarViewController;
    if (statusBarViewController) {
        iTermStatusBarFilterComponent *filterComponent = (iTermStatusBarFilterComponent *)[statusBarViewController.visibleComponents it_objectPassingTest:^BOOL(id<iTermStatusBarComponent> candidate, NSUInteger index, BOOL *stop) {
            return [candidate isKindOfClass:[iTermStatusBarFilterComponent class]];
        }];
        if (!filterComponent) {
            filterComponent = self.temporaryFilterComponent;
            statusBarViewController.temporaryRightComponent = filterComponent;
        }
        [filterComponent focus];
    } else {
        [self showFindUI];
        [self.findDriver setFilterHidden:NO];
    }
}

- (void)createFindDriverIfNeeded {
    switch (self.findDriverType) {
        case iTermSessionViewFindDriverDropDown:
            if (_dropDownFindDriver) {
                return;
            }
            _dropDownFindDriver = [[iTermFindDriver alloc] initWithViewController:_dropDownFindViewController
                                                             filterViewController:_dropDownFindViewController];
            break;
        case iTermSessionViewFindDriverPermanentStatusBar: {
            if (_permanentStatusBarFindDriver) {
                return;
            }
            iTermStatusBarViewController *statusBarViewController = [self.delegate sessionViewStatusBarViewController];
            if (!statusBarViewController) {
                RLog(@"No status bar VC from %@", self.delegate);
                return;
            }
            _permanentStatusBarFindDriver = [[iTermFindDriver alloc] initWithViewController:statusBarViewController.searchViewController
                                                                       filterViewController:statusBarViewController.filterViewController];
            _permanentStatusBarFindDriver.delegate = self.findDriverDelegate;
            break;
        }
        case iTermSessionViewFindDriverTemporaryStatusBar:
            if (_temporaryStatusBarFindDriver) {
                return;
            }
            iTermStatusBarViewController *statusBarViewController = [self.delegate sessionViewStatusBarViewController];
            if (!statusBarViewController) {
                RLog(@"No status bar VC from %@", self.delegate);
                return;
            }
            _temporaryStatusBarFindDriver = [[iTermFindDriver alloc] initWithViewController:statusBarViewController.temporaryLeftComponent.statusBarComponentSearchViewController
                                                                       filterViewController:statusBarViewController.filterViewController];
            _temporaryStatusBarFindDriver.delegate = _dropDownFindDriver.delegate;
            break;
    }
}

- (void)showFindUI {
    iTermStatusBarViewController *statusBarViewController = self.delegate.sessionViewStatusBarViewController;
    if (_findDriverType == iTermSessionViewFindDriverPermanentStatusBar) {
        statusBarViewController.mustShowSearchComponent = YES;
    } else if (self.findViewIsHidden) {
        if (statusBarViewController) {
            if (!statusBarViewController.temporaryLeftComponent) {
                [self loadTemporaryStatusBarFindDriverWithStatusBarViewController:statusBarViewController];
            }
        } else {
            _findDriverType = iTermSessionViewFindDriverDropDown;
            [_dropDownFindDriver open];
        }
    } else if (self.findDriver == nil) {
        assert(statusBarViewController);
        assert(statusBarViewController.temporaryLeftComponent);
        _temporaryStatusBarFindDriver = [[iTermFindDriver alloc] initWithViewController:statusBarViewController.temporaryLeftComponent.statusBarComponentSearchViewController
                                                                   filterViewController:statusBarViewController.filterViewController];
        _temporaryStatusBarFindDriver.delegate = _dropDownFindDriver.delegate;
        [_temporaryStatusBarFindDriver open];
    }
    [self.findDriver makeVisible];
}

- (void)findViewDidHide {
    self.delegate.sessionViewStatusBarViewController.mustShowSearchComponent = NO;
    self.delegate.sessionViewStatusBarViewController.temporaryLeftComponent = nil;
    [self.browserViewController findPanelDidHide];
}

- (BOOL)useMetal {
    return _useMetal;
}

- (void)setUseMetal:(BOOL)useMetal dataSource:(id<iTermMetalDriverDataSource>)dataSource {
    if (useMetal != _useMetal) {
        _useMetal = useMetal;
        RLog(@"setUseMetal:%@ dataSource:%@", @(useMetal), dataSource);
        if (useMetal) {
            [self installMetalViewWithDataSource:dataSource];
        } else {
            [self removeMetalView];
        }

        iTermMetalClipView *metalClipView = (iTermMetalClipView *)_scrollview.contentView;
        metalClipView.useMetal = useMetal;
        // In browser mode, always keep legacy view hidden
        _legacyView.hidden = !useMetal || self.isBrowser;
        
        [self updateLayout];
        [self setNeedsDisplay:YES];
    }
}

- (void)preferredMetalDeviceDidChange:(NSNotification *)notification {
    if (_metalView) {
        [self.delegate sessionViewRecreateMetalView];
    }
}

- (id<MTLDevice>)metalDevice {
    static id<MTLDevice> chosenDevice;
    static BOOL preferIntegrated;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        preferIntegrated = [iTermPreferences boolForKey:kPreferenceKeyPreferIntegratedGPU];
        if (preferIntegrated) {
            NSArray<id<MTLDevice>> *devices = MTLCopyAllDevices();

            id<MTLDevice> gpu = nil;

            for (id<MTLDevice> device in devices) {
                if (device.isLowPower) {
                    gpu = device;
                    break;
                }
            }

            if (!gpu) {
                gpu = MTLCreateSystemDefaultDevice();
            }
            // I'm intentionally leaking devices and gpu because I'm seeing crazy crashes where
            // metal occasionally thinks something is over-released. There's no reason to do that
            // dangerous dance here.
            chosenDevice = gpu;
        } else {
            static id<MTLDevice> device;
            static dispatch_once_t once;
            dispatch_once(&once, ^{
                device = MTLCreateSystemDefaultDevice();
            });
            chosenDevice = device;
        }
    });
    return chosenDevice;
}

- (void)installLegacyView {
    assert(!_legacyView);
    _legacyView = [[iTermLegacyView alloc] init];
    _legacyView.delegate = self;
    // Image view and background color view go under it.
    [self it_insertSubview:_legacyView atIndex:_contentViewIndex];
    _metalClipView.legacyView = _legacyView;
}

- (void)setHdrCursorEnabled:(BOOL)hdrCursorEnabled {
    _hdrCursorEnabled = hdrCursorEnabled;
    [self updateHDRState];
}

- (void)setHdrTextEnabled:(BOOL)hdrTextEnabled {
    _hdrTextEnabled = hdrTextEnabled;
    [self updateHDRState];
}

- (BOOL)wantsHDRFramebuffer {
    return _hdrCursorEnabled || _hdrTextEnabled;
}

- (void)updateHDRState {
    // The engager engages/releases EDR based on this. Its layer work is cheap and
    // can update live. Both HDR features draw in both renderers, so either one
    // keeps EDR engaged.
    _hdrEngager.enabled = self.wantsHDRFramebuffer;
    // The metal view's EDR engagement is a layer property that can update live;
    // its pixel format cannot, so a format change is handled separately by
    // rebuilding the driver (PTYSession -> bounceMetal). Keep the live part synced.
    _metalView.wantsHDR = self.wantsHDRFramebuffer;
}

- (void)installHDREngager {
    assert(!_hdrEngager);
    // An invisible 1pt view that holds EDR engaged so the HDR cursor (legacy or
    // Metal) can render above reference white. Installed for every session
    // regardless of the current setting: it creates Metal resources lazily only
    // while this session's HDR cursor is enabled and the display has headroom, and
    // releases them otherwise, so it costs nothing until the feature is used and it
    // can react live when the setting is flipped on for an existing session.
    // Keeping it also means tearing down the Metal view never drops EDR.
    _hdrEngager = [[iTermHDREngager alloc] initWithFrame:NSMakeRect(0, 0, 1, 1)];
    _hdrEngager.enabled = self.wantsHDRFramebuffer;
    [self it_insertSubview:_hdrEngager atIndex:_contentViewIndex];
}

- (void)it_insertSubview:(NSView *)subview atIndex:(NSInteger)index {
    [super it_insertSubview:subview atIndex:index];
    [self sanityCheckSubviewOrder];
}

- (void)addSubview:(NSView *)view positioned:(NSWindowOrderingMode)place relativeTo:(NSView *)otherView {
    // The superclass method is declared nonnull. AppKit ignores a nil view: the subviews do
    // not change and no -didAddSubview:, -setNeedsLayout: or -setNeedsDisplay: is sent.
    if (view) {
        [super addSubview:view positioned:place relativeTo:otherView];
    }
    [self sanityCheckSubviewOrder];
}

// What -addSubview:positioned:relativeTo: does for a nil view (see above), without passing
// it nil: only the order check.
- (void)addSubviewAllowingNil:(NSView *)view
                   positioned:(NSWindowOrderingMode)place
                   relativeTo:(NSView *)otherView {
    if (!view) {
        [self sanityCheckSubviewOrder];
        return;
    }
    [self addSubview:view positioned:place relativeTo:otherView];
}

- (void)sanityCheckSubviewOrder {
    NSInteger l = [self.subviews indexOfObjectPassingTest:^BOOL(__kindof NSView * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        return obj == _legacyView;
    }];
    NSInteger s = [self.subviews indexOfObjectPassingTest:^BOOL(__kindof NSView * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        return obj == _scrollview;
    }];
    if (l != NSNotFound && s != NSNotFound && l > s)  {
        NSString *message = [NSString stringWithFormat:@"Wrong subview order.\n%@\n%@", [self subviews], [NSThread callStackSymbols]];
#if BETA
        ITCriticalError(NO, @"%@", message);
#else
        DLog(@"%@", message);
#endif
    }
}

// Keep the active-pane border directly behind the progress bar so the border's
// top stroke does not paint over the bar. The two coincide: both hug the top
// edge and are ~2pt tall, so a border drawn on top hides the bar entirely
// (issue 12960). Both views are created lazily exactly once and neither is ever
// removed, so whichever is created second calls this to establish the order for
// good. Safe to call whenever either is (re)added: a no-op unless both exist
// and the border is currently in front of the bar.
- (void)keepActivePaneBorderBelowProgressBar {
    if (!_progressBar || !_activePaneBorderView) {
        return;
    }
    const NSUInteger progressIndex = [self.subviews indexOfObjectIdenticalTo:_progressBar];
    const NSUInteger borderIndex = [self.subviews indexOfObjectIdenticalTo:_activePaneBorderView];
    if (progressIndex == NSNotFound || borderIndex == NSNotFound) {
        return;
    }
    if (borderIndex > progressIndex) {
        [self addSubview:_activePaneBorderView positioned:NSWindowBelow relativeTo:_progressBar];
    }
}
- (void)installMetalViewWithDataSource:(id<iTermMetalDriverDataSource>)dataSource {
    if (_metalView) {
        [self removeMetalView];
    }
    // Allocate a new metal view
    _metalView = [[iTermMTKView alloc] initWithFrame:_scrollview.contentView.frame
                                              device:[self metalDevice]];
    (void)[iTermMTKView layerClass];
#if ENABLE_TRANSPARENT_METAL_WINDOWS
    if (iTermTextIsMonochrome()) {
        _metalView.layer.opaque = NO;
    } else {
        _metalView.layer.opaque = YES;
    }
#else
    _metalView.layer.opaque = YES;
#endif
    const BOOL wantsHDRFramebuffer = self.wantsHDRFramebuffer;
    _metalView.wantsHDR = wantsHDRFramebuffer;
    if (wantsHDRFramebuffer) {
        // Make the layer fp16 so the cursor and text can exceed reference white.
        // Must match the driver's framebufferPixelFormat below.
        [_metalView enableHDR];
    }
    // The metal view's color space is managed by iTermMTKView.preferredColorspace
    // (set in viewDidMoveToWindow): the screen's own color space normally, or a
    // gamut-matched extended space only when EDR is engaged.

    // Tell the clip view about it so it can ask the metalview to draw itself on scroll.
    _metalClipView.metalView = _metalView;

    // Image view and background color view go under it.
    [self it_insertSubview:_metalView atIndex:_contentViewIndex];

    // Configure and hide the metal view. It will be shown by PTYSession after it has rendered its
    // first frame. Until then it's just a solid gray rectangle.
    _metalView.paused = YES;
    _metalView.enableSetNeedsDisplay = NO;
    // In browser mode, keep metal view hidden
    _metalView.hidden = self.isBrowser;
    _metalView.alphaValue = 0;

    // Start the metal driver going. It will receive delegate calls from iTermMTKView that kick off
    // frame rendering.
    _driver = [[iTermMetalDriver alloc] initWithDevice:_metalView.device
                                framebufferPixelFormat:iTermMetalFramebufferPixelFormat(wantsHDRFramebuffer)];
    _driver.dataSource = dataSource;
    [_driver metalView:_metalView drawableSizeWillChange:_metalView.drawableSize];
    _metalView.delegate = _driver;
    [self metalViewVisibilityDidChange];
}

- (void)removeMetalView {
    // The Metal view is itself an EDR-engaged layer. Removing it can drop the
    // display out of extended range (which historically latched the screen out of
    // EDR until relaunch). We don't release EDR ourselves; instead the permanent
    // iTermHDREngager re-asserts it below. reengage is a no-op if this view is not
    // in a window yet, so it never drops EDR held by some other view.
    _metalView.delegate = nil;
    [_metalView removeFromSuperview];
    _metalView = nil;
    _driver = nil;
    _metalClipView.useMetal = NO;
    _metalClipView.metalView = nil;
    [_hdrEngager reengage];
    [self metalViewVisibilityDidChange];
}

- (void)requestRedraw {
    _lastRedrawRequestedAt = [NSDate it_timeSinceBoot];
    if (_useMetal) {
        // TODO: Would be nice to draw only the rect, but I don't see a way to do that with iTermMTKView
        // that doesn't involve doing something nutty like saving a copy of the drawable.
        [_metalView setNeedsDisplay:YES];
        [_scrollview setNeedsDisplay:YES];
    }

    // Legacy view is hidden when metal is enabled, but when temporarily disabling metal you can get
    // here while _useMetal is YES and _legacyView is also NOT hidden. Issue 9587.
    [_legacyView setNeedsDisplay:YES];
}

- (void)noteRedrawRequested {
    _lastRedrawRequestedAt = [NSDate it_timeSinceBoot];
}

- (void)requestRedrawInRect:(NSRect)rect {
    _lastRedrawRequestedAt = [NSDate it_timeSinceBoot];
    if (_useMetal) {
        [_metalView setNeedsDisplay:YES];
        [_scrollview setNeedsDisplay:YES];
    }
    [_legacyView setNeedsDisplayInRect:rect];
}

- (void)didChangeMetalViewAlpha {
    [self metalViewVisibilityDidChange];
}

- (void)metalViewVisibilityDidChange {
    [self updateImageAndBackgroundViewVisibility];
}

- (void)updateImageAndBackgroundViewVisibility {
    // In browser mode, keep terminal views hidden
    if (self.isBrowser) {
        return;
    }
    
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_metalView.alphaValue == 0) {
        _imageView.hidden = (_imageView.image == nil);
        DLog(@"updateImageAndBackgroundViewVisibility: set backgroundColorView.hidden=%@ because metalView.alphaValue=0",
             @(!iTermTextIsMonochrome()));
        _backgroundColorView.hidden = !iTermTextIsMonochrome();
        _legacyScrollerBackgroundView.hidden = iTermTextIsMonochrome();
    } else {
        _imageView.hidden = YES;
        DLog(@"updateImageAndBackgroundViewVisibility: Set backgroundColorView.hidden=YES because metalView.alphaValue (%@) != 0", @(_metalView.alphaValue));
        _backgroundColorView.hidden = YES;
        _legacyScrollerBackgroundView.hidden = YES;
    }
    [self setNeedsDisplay:YES];
    [CATransaction commit];
}

- (NSColor *)it_backgroundColorOfEnclosingTerminalIfBackgroundColorViewHidden {
    if (_backgroundColorView.isHidden) {
        return [_backgroundColorView.backgroundColor colorWithAlphaComponent:[self.delegate sessionViewTransparencyAlpha]];
    }
    return nil;
}
- (void)tabColorDidChange {
    // A sibling pane's tab color may have changed, which can flip whether this
    // tab has multiple distinct tab colors and therefore whether the title bar
    // should be tinted. Refresh both the background and text color and redraw.
    [_title updateBackgroundColor];
    [_title updateTextColor];
    [_title setNeedsDisplay:YES];
}

- (void)setNeedsDisplay:(BOOL)needsDisplay {
    [super setNeedsDisplay:needsDisplay];
    [_title updateBackgroundColor];
    if (needsDisplay) {
        [_metalView setNeedsDisplay:YES];
        [_title setNeedsDisplay:YES];
        [_genericStatusBarContainer setNeedsDisplay:YES];
    }
}

- (void)addSubviewBelowFindView:(NSView *)aView {
    if ([aView isKindOfClass:[PTYScrollView class]]) {
        NSIndexSet *indexes = [self.subviews indexesOfObjectsPassingTest:^BOOL(__kindof NSView * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            return [obj isKindOfClass:[iTermMTKView class]] || obj == _legacyView;
        }];
        if (indexes.count) {
            // Insert scrollview after metal view and legacy view
            const NSUInteger i = [indexes lastIndex];
            [self addSubview:aView positioned:NSWindowAbove relativeTo:self.subviews[i]];
            return;
        }
    }
    if ([aView isKindOfClass:[iTermMTKView class]]) {
        NSInteger i = [self.subviews indexOfObjectPassingTest:^BOOL(__kindof NSView * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            return [obj isKindOfClass:[PTYScrollView class]];
        }];
        if (i != NSNotFound) {
            // Insert metal view before scroll view
            [self addSubview:aView positioned:NSWindowBelow relativeTo:self.subviews[i]];
            return;
        }
    }
    // The floating session note should always render above every other view
    // added via this method (the toolbar, right gutter panels such as
    // clippings, their dividers, etc.). Those may be (re-)added after the note,
    // so without explicit ordering they would land on top of it.
    // aView is nil when a toolbar that was already moved away is moved again. AppKit ignores
    // a nil view in both of the calls below, which are declared nonnull.
    if (aView != _sessionNoteView && _sessionNoteView && [self.subviews containsObject:_sessionNoteView]) {
        [self addSubviewAllowingNil:aView positioned:NSWindowBelow relativeTo:_sessionNoteView];
        return;
    }
    if (_dropDownFindViewController.view && [self.subviews containsObject:_dropDownFindViewController.view]) {
        [self addSubviewAllowingNil:aView positioned:NSWindowBelow relativeTo:[_dropDownFindViewController view]];
    } else if (aView) {
        [super addSubview:aView];
    }
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldBoundsSize {
    [self updateLayout];
    [self updateTrackingAreas];
}

- (NSRect)frameForLegacyScroller {
    if (!_scrollview.isLegacyScroller) {
        return NSZeroRect;
    }
    return [_scrollview.verticalScroller convertRect:_scrollview.verticalScroller.bounds
                                              toView:self];
}

- (void)colorPreferencesDidDisappear:(NSNotification *)notification {
    _colorsSettingsVisible -= 1;
    DLog(@"_colorsSettingsVisible <- %@", @(_colorsSettingsVisible));
    [self updateDim];
}

- (void)colorPreferencesDidAppear:(NSNotification *)notification {
    _colorsSettingsVisible += 1;
    DLog(@"_colorsSettingsVisible <- %@", @(_colorsSettingsVisible));
    [self updateDim];
}

- (void)windowKeyStatusDidChange:(NSNotification *)notification {
    if (notification.object == self.window) {
        [self updateActivePaneBorder];
    }
}

- (void)sessionSelectorStatusDidChange:(NSNotification *)notification {
    [self updateSessionSelectorButton];
}

- (void)updateSessionSelectorButton {
    NSString *reason = iTermSessionSelector.currentReason;
    const BOOL isTerminal = !self.isBrowser;
    const BOOL wanted = [iTermSessionSelector wantsSessionOfKindTerminal:isTerminal];
    if (reason != nil && _sessionSelectorButton.superview == nil && wanted) {
        [self addSessionSelectorButtonWithReason:reason];
    } else if (!wanted && _sessionSelectorButton.superview != nil) {
        [_sessionSelectorButton removeFromSuperview];
        _sessionSelectorButton = nil;
    } else if (reason != nil && _sessionSelectorButton != nil) {
        // A different request may now be on top of the stack.
        _sessionSelectorButton.title = reason;
        _sessionSelectorButton.onRevealClicked = iTermSessionSelector.currentRevealAction;
        [self updateSessionSelectorButtonFrame];
    }
}

- (void)addSessionSelectorButtonWithReason:(NSString *)reason {
    _sessionSelectorButton = [[iTermSelectSessionButton alloc] initWithTitle:reason];
    __weak __typeof(self) weakSelf = self;
    _sessionSelectorButton.onButtonClicked = ^{
        [weakSelf didSelectThisSession:nil];
    };
    _sessionSelectorButton.onRevealClicked = iTermSessionSelector.currentRevealAction;
    [self addSubview:_sessionSelectorButton];
    [self updateSessionSelectorButtonFrame];
}

- (void)updateSessionSelectorButtonFrame {
    [_sessionSelectorButton sizeToFit];
    NSRect frame = _sessionSelectorButton.frame;
    // Center over the terminal content, not over a right gutter panel such as
    // an inline AI chat (which may be the very chat asking for a session).
    // When the terminal area is too narrow for it, fall back to the full width.
    CGFloat availableWidth = self.bounds.size.width - self.actualPanelReservation;
    if (availableWidth < frame.size.width) {
        availableWidth = self.bounds.size.width;
    }
    frame.origin.x = MAX(0, (availableWidth - frame.size.width) / 2);
    frame.origin.y = (self.bounds.size.height - frame.size.height) / 2;
    _sessionSelectorButton.frame = frame;
}

- (void)didSelectThisSession:(id)sender {
    [iTermSessionSelector didSelect:(PTYSession *)self.delegate];
}

- (void)scrollerStyleDidChange:(NSNotification *)notification {
    [self updateLayout];
}

- (void)updateLayout {
    DLog(@"PTYSession begin updateLayout. delegate=%@\n%@", _delegate, [NSThread callStackSymbols]);
    DLog(@"Before:\n%@", [self iterm_recursiveDescription]);
    if ([_delegate sessionViewShouldUpdateSubviewsFramesAutomatically]) {
        DLog(@"Automatically updating subview frames");
        if (self.showTitle) {
            [self updateTitleFrame];
        } else {
            [self updateToolbarFrame];
            [self updateScrollViewFrame];
            [self updateFindViewFrame];
        }
        if (self.showBottomStatusBar) {
            [self updateBottomStatusBarFrame];
        }
        if (self.composerHeight > 0) {
            [self.delegate sessionViewUpdateComposerFrame];
        }
        if (_browserViewController) {
            [self updateBrowserViewFrame];
        }
        [self updateActivePaneBorder];
    } else {
        DLog(@"Keep everything top aligned.");
        // Don't resize anything but do keep it all top-aligned.
        if (self.showTitle) {
            NSRect aRect = [self frame];
            CGFloat maxY = aRect.size.height;

            maxY -= _title.frame.size.height;
            [_title setFrame:NSMakeRect(0,
                                        maxY,
                                        _title.frame.size.width,
                                        _title.frame.size.height)];

            NSRect frame = _scrollview.frame;
            maxY -= frame.size.height;
            frame.origin.y = maxY;
            DLog(@"Tweaking y offset of scrollview for title bar");
            _scrollview.frame = frame;
        }
        [self updateToolbarFrame];
        if (_showBottomStatusBar) {
            _genericStatusBarContainer.frame = NSMakeRect(0,
                                                          0,
                                                          self.frame.size.width,
                                                          _genericStatusBarContainer.frame.size.height);
        }
        NSRect frame = _imageView.frame;
        frame.origin.x = 0;
        frame.origin.y = self.bounds.size.height - frame.size.height;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _imageView.frame = frame;
        _backgroundColorView.frame = frame;
        _smearView.frame = frame;
        _legacyScrollerBackgroundView.frame = [self frameForLegacyScroller];
        [CATransaction commit];
        [self updateActivePaneBorder];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _imageView.frame = self.bounds;
    _backgroundColorView.frame = self.bounds;
    _smearView.frame = self.bounds;
    _legacyScrollerBackgroundView.frame = [self frameForLegacyScroller];
    {
        CGFloat progressBarY = self.bounds.size.height - _progressBar.desiredHeight;
        if (_showTitle) {
            progressBarY -= iTermGetSessionViewTitleHeight();
        }
        progressBarY -= [self toolbarReservedHeight];
        _progressBar.frame = NSMakeRect(0,
                                        progressBarY,
                                        self.bounds.size.width,
                                        _progressBar.desiredHeight);
    }
    [CATransaction commit];

    if (_hoverURLView) {
        [_hoverURLTextField sizeToFit];

        const CGFloat horizontalPadding = 8;
        const CGFloat verticalPadding = 4;

        NSArray<NSValue *> *proposedFrames = [self framesForURLPreviewWithPadding:NSMakeSize(horizontalPadding, verticalPadding)];
        NSValue *bestFrameValue = [proposedFrames maxWithBlock:^NSComparisonResult(NSValue *obj1, NSValue *obj2) {
            const NSRect lhs = obj1.rectValue;
            const NSRect rhs = obj2.rectValue;

            const NSRect leftIntersection = NSIntersectionRect(lhs, self->_urlAnchorFrame);
            const NSRect rightIntersection = NSIntersectionRect(rhs, self->_urlAnchorFrame);

            const CGFloat leftArea = leftIntersection.size.width * leftIntersection.size.height;
            const CGFloat rightArea = rightIntersection.size.width * rightIntersection.size.height;
            DLog(@"SessionView: while searching for best frame, comparing %@ (area=%@) to %@ (area=%@)", NSStringFromRect(lhs), @(leftArea), NSStringFromRect(rhs), @(rightArea));
            return [@(rightArea) compare: @(leftArea)];
        }];
        DLog(@"SessionView: Selected %@", NSStringFromRect(bestFrameValue.rectValue));
        _hoverURLView.frame = bestFrameValue.rectValue;

        NSRect frame = _hoverURLTextField.frame;
        frame.origin = NSMakePoint(horizontalPadding, verticalPadding);
        _hoverURLTextField.frame = frame;
    }
    [self updateAnnouncementFrame];
    [self updateSessionSelectorButtonFrame];

    if (_useMetal) {
        [self updateMetalViewFrame];
    }
    [self updateUploadIndicatorFrame];
    [self updateSessionNoteFrame];
    [self updateCodeReviewPromptOverlayFrame];
    [self updateDiffWaitingPromptOverlayFrame];
    [_rightGutterController layoutPanels];
    DLog(@"After:\n%@", [self iterm_recursiveDescription]);
}

- (void)updateCodeReviewPromptOverlayFrame {
    // The overlay's frameProvider closure reads scrollview.frame and
    // actualPanelReservation, but its frameDidChangeNotification observer
    // fires only when the SessionView itself resizes. Toolbar/title
    // changes resize the scrollview without changing the SessionView's
    // own frame, so we re-poke the overlay here.
    [_codeReviewPromptOverlay sessionViewLayoutDidChange];
}

- (void)updateDiffWaitingPromptOverlayFrame {
    // Same rationale as updateCodeReviewPromptOverlayFrame.
    [_diffWaitingPromptOverlay sessionViewLayoutDidChange];
}

- (void)updateUploadIndicatorFrame {
    if (!_uploadIndicator) {
        return;
    }
    NSRect frame = _uploadIndicator.frame;
    frame.origin.x = 20;
    frame.origin.y = self.bounds.size.height - frame.size.height - 20;
    _uploadIndicator.frame = frame;
}

- (NSArray<NSValue *> *)framesForURLPreviewWithPadding:(NSSize)padding {
    NSRect frame = _hoverURLTextField.bounds;
    frame.size.width += padding.width * 2;
    frame.size.height += padding.height * 2;

    const CGFloat minX = 4;
    const CGFloat minY = 4;
    const CGFloat maxX = NSWidth(self.bounds) - NSWidth(frame) - 4;
    const CGFloat maxY = NSHeight(self.bounds) - NSHeight(frame) - 4;
    DLog(@"SessionView: Proposing frames with minX=%@, minY=%@, maxX=%@, maxY=%@, width=%@, height=%@",
          @(minX), @(minY), @(maxX), @(maxY), @(frame.size.width), @(frame.size.height));
    return @[
        [NSValue valueWithRect:NSMakeRect(minX, minY, frame.size.width, frame.size.height)],
        [NSValue valueWithRect:NSMakeRect(maxX, minY, frame.size.width, frame.size.height)],
        [NSValue valueWithRect:NSMakeRect(minX, maxY, frame.size.width, frame.size.height)],
        [NSValue valueWithRect:NSMakeRect(maxX, maxY, frame.size.width, frame.size.height)],
    ];
}

- (void)updateLegacyViewFrame {
    NSRect rect = NSZeroRect;
    rect.origin.y = self.showBottomStatusBar ? iTermGetStatusBarHeight() : 0;
    rect.size.width = NSWidth(_scrollview.documentVisibleRect);
    rect.size.height = NSHeight(_scrollview.documentVisibleRect);
    _legacyView.frame = rect;
}

- (void)didBecomeVisible {
    [[self.delegate sessionViewStatusBarViewController] updateColors];
}

- (void)updateMetalViewFrame {
    DLog(@"update metalView frame");
    // The metal view looks awful while resizing because it insists on scaling
    // its contents. Just switch off the metal renderer until it catches up.
    [_delegate sessionViewNeedsMetalFrameUpdate];
}

- (void)reallyUpdateMetalViewFrame {
    _metalView.frame = self.bounds;
    [_driver metalView:_metalView drawableSizeWillChange:_metalView.drawableSize];
}

- (NSRect)frameByInsettingForMetal:(NSRect)frame {
    return frame;
}

- (void)setDelegate:(id<iTermSessionViewDelegate>)delegate {
    _delegate = delegate;
    [_delegate sessionViewDimmingAmountDidChange:[self adjustedDimmingAmount]];
    [self updateLayout];
}

- (void)setMainResponder:(NSResponder *)responder {
    _dropDownFindViewController.nextResponder = responder;
}

- (void)_dimShadeToDimmingAmount:(float)newDimmingAmount {
    [_delegate sessionViewDimmingAmountDidChange:newDimmingAmount];
}

- (double)dimmedDimmingAmount {
    return [iTermPreferences splitPaneDimmingAmount];
}

- (double)adjustedDimmingAmount {
    DLog(@"_colorsSettingsVisible=%d", _colorsSettingsVisible);
    if (_colorsSettingsVisible > 0) {
        return 0;
    }
    int x = 0;
    if (_dim) {
        x++;
    }
    if (_backgroundDimmed) {
        x++;
    }
    double scale[] = { 0, 1.0, 1.5 };
    double amount = scale[x] * [self dimmedDimmingAmount];
    // Cap amount within reasonable bounds. Before 1.1, dimming amount was only changed by
    // twiddling the prefs file so it could have all kinds of crazy values.
    amount = MIN(0.9, amount);
    amount = MAX(0, amount);

    return amount;
}

- (void)updateDim {
    double amount = [self adjustedDimmingAmount];

    [self _dimShadeToDimmingAmount:amount];
    [_title setDimmingAmount:amount];
    _browserViewController.dimming = amount;
    iTermStatusBarViewController *statusBar = self.delegate.sessionViewStatusBarViewController;
    [statusBar updateColors];
}

- (void)updateColors {
    [_title updateTextColor];
}

- (void)setDimmed:(BOOL)isDimmed {
    if (isDimmed == _dim) {
        return;
    }
    if ([_delegate sessionViewIsVisible]) {
        _dim = isDimmed;
        [self updateDim];
    } else {
        _dim = isDimmed;
    }
}

- (void)setBackgroundDimmed:(BOOL)backgroundDimmed {
    BOOL orig = _backgroundDimmed;
    if ([iTermPreferences dimBackgroundWindows]) {
        _backgroundDimmed = backgroundDimmed;
    } else {
        _backgroundDimmed = NO;
    }
    if (_backgroundDimmed != orig) {
        [self updateDim];
        [self setNeedsDisplay:YES];
    }
}

static const NSInteger SessionViewNumberOfTrackingAreas = 3;

typedef struct {
    NSRect rect;
    NSTrackingAreaOptions options;
} iTermTrackingAreaSpec;

- (NSRect)leftMarginTrackingRect {
    return NSMakeRect(0, 0, [iTermPreferences sideMargins], self.bounds.size.height);
}

// specs points at space for SessionViewNumberOfTrackingAreas values.
- (void)getDesiredTrackingRectFrames:(iTermTrackingAreaSpec *)specs {
    NSTrackingAreaOptions trackingOptions;
    trackingOptions = (NSTrackingMouseEnteredAndExited |
                       NSTrackingActiveAlways |
                       NSTrackingEnabledDuringMouseDrag);
    if ([self.delegate sessionViewCaresAboutMouseMovement] ||
        [self tabHasVisibleFloatingPanes] ||
        [[iTermPaneFocusFollowsMouse shared] wantsPointerMovementFor:self]) {
        // With floats in the tab, movement is how crossing a float's edge is noticed. Focus follows
        // mouse needs movement to notice the pointer moving onto a panel.
        DLog(@"Track mouse moved events");
        trackingOptions |= NSTrackingMouseMoved;
    } else {
        DLog(@"Do not track mouse moved events");
    }
    const iTermTrackingAreaSpec value[SessionViewNumberOfTrackingAreas] = {
        {
            .rect = self.bounds,
            .options = trackingOptions
        },
        {
            .rect = [self offscreenCommandLineFrame],
            .options = NSTrackingActiveInActiveApp | NSTrackingMouseEnteredAndExited
        },
        // This one is because command marks and fold buttons are in the left margin.
        {
            .rect = [self leftMarginTrackingRect],
            .options = NSTrackingActiveInActiveApp | NSTrackingMouseMoved
        }
    };
    memmove(specs, value, sizeof(value));
}

- (CGFloat)desiredRightExtra {
    return _delegate.desiredRightExtra;
}

// It's very expensive for PTYTextView to own its own tracking events because its frame changes
// constantly, plus it can miss mouse exit events and spurious mouse enter events (issue 3345).
// I believe it also caused hangs (issue 3974).
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if ([self window] && [self shouldUpdateTrackingAreas]) {
        while (self.trackingAreas.count) {
            [self removeTrackingArea:self.trackingAreas[0]];
        }

        iTermTrackingAreaSpec specs[SessionViewNumberOfTrackingAreas];
        [self getDesiredTrackingRectFrames:specs];

        DLog(@"Create tracking areas");
        for (NSInteger i = 0; i < SessionViewNumberOfTrackingAreas; i++) {
            NSTrackingArea *trackingArea = [[NSTrackingArea alloc] initWithRect:specs[i].rect
                                                                        options:specs[i].options
                                                                          owner:self
                                                                       userInfo:nil];
            [self addTrackingArea:trackingArea];
        }
    }
}

- (BOOL)shouldUpdateTrackingAreas {
    iTermTrackingAreaSpec specs[SessionViewNumberOfTrackingAreas];
    if (self.trackingAreas.count != SessionViewNumberOfTrackingAreas) {
        DLog(@"Must initialize tracking areas");
        return YES;
    }
    [self getDesiredTrackingRectFrames:specs];
    for (NSInteger i = 0; i < SessionViewNumberOfTrackingAreas; i++) {
        NSTrackingArea *area = self.trackingAreas[i];
        if (!NSEqualRects(area.rect, specs[i].rect)) {
            DLog(@"Found unequal rect");
            return YES;
        }
        if (area.options != specs[i].options) {
            DLog(@"Found unequal options");
            return YES;
        }
    }
    DLog(@"Existing tracking areas are just fine");
    return NO;
}

- (NSRect)offscreenCommandLineFrame {
    return [self.delegate sessionViewOffscreenCommandLineFrameForView:self];
}

#pragma mark - Floating pane occlusion

// Tracking areas are not occlusion-aware: a pane under a floating pane gets entered and moved
// events while the pointer is over the float. Only matters while the tab shows a float.
- (BOOL)tabHasVisibleFloatingPanes {
    for (NSView *view = self.superview; view; view = view.superview) {
        if ([view isKindOfClass:[iTermFlexibleView class]]) {
            for (NSView *subview in view.subviews) {
                if ([subview isKindOfClass:[iTermFloatingPaneView class]] && !subview.isHidden) {
                    return YES;
                }
            }
            return NO;
        }
    }
    return NO;
}

// The view at a window location, as a click there would find it.
- (NSView *)viewHitAtLocationInWindow:(NSPoint)locationInWindow {
    NSView *contentView = self.window.contentView;
    return [contentView hitTest:[contentView.superview convertPoint:locationInWindow fromView:nil]];
}

- (BOOL)locationIsCoveredByAnotherView:(NSPoint)locationInWindow {
    if (![self tabHasVisibleFloatingPanes]) {
        return NO;
    }
    NSView *hit = [self viewHitAtLocationInWindow:locationInWindow];
    iTermFloatingPaneView *hitFloat = [iTermFloatingPaneView castFrom:hit];
    if ([hitFloat resizeBandContainsWindowPoint:locationInWindow]) {
        // A float's resize band, even this float's own where it lies over its content.
        return YES;
    }
    // Otherwise a view that contains this one, such as its float's outline or a split view's
    // divider, does not cover it.
    return hit != nil && ![hit isDescendantOf:self] && ![self isDescendantOf:hit];
}

- (SessionView *)sessionViewAtLocationInWindow:(NSPoint)locationInWindow {
    for (NSView *view = [self viewHitAtLocationInWindow:locationInWindow]; view; view = view.superview) {
        if ([view isKindOfClass:[SessionView class]]) {
            return (SessionView *)view;
        }
    }
    return nil;
}

- (void)mouseEntered:(NSEvent *)theEvent {
    DLog(@"mouseEntered %@", self);
    [[iTermPaneFocusFollowsMouse shared] pointerMoved];
    if ([self locationIsCoveredByAnotherView:theEvent.locationInWindow]) {
        DLog(@"Ignore mouseEntered: the pointer is over a view that covers this one");
        _pointerIsOverUncoveredPart = NO;
        return;
    }
    _pointerIsOverUncoveredPart = YES;
    DLog(@"enter %@", theEvent.trackingArea);
    [_delegate sessionViewMouseEntered:theEvent];
}

- (void)mouseExited:(NSEvent *)theEvent {
    DLog(@"mouseExited %@", self);
    [[iTermPaneFocusFollowsMouse shared] pointerMoved];
    _pointerIsOverUncoveredPart = NO;
    DLog(@"exit %@", theEvent.trackingArea);
    [_delegate sessionViewMouseExited:theEvent];
    [self enterSessionViewUnderPointerAfterExit:theEvent];
}

// Leaving a float onto the pane beneath it: that pane never sees an entered event, because the
// pointer was inside its tracking area all along. Tell it now.
- (void)enterSessionViewUnderPointerAfterExit:(NSEvent *)theEvent {
    if (![self tabHasVisibleFloatingPanes]) {
        return;
    }
    SessionView *under = [self sessionViewAtLocationInWindow:theEvent.locationInWindow];
    if (under && under != self) {
        DLog(@"Pointer left %@ onto %@", self, under);
        [under.delegate sessionViewMouseEntered:theEvent];
    }
}

- (void)mouseMoved:(NSEvent *)theEvent {
    DLog(@"Mouse moved %@", self);
    iTermPaneFocusFollowsMouse *focusFollowsMouse = [iTermPaneFocusFollowsMouse shared];
    if ([self tabHasVisibleFloatingPanes] || [focusFollowsMouse wantsPointerMovementFor:self]) {
        // Crossing a float's edge or moving onto a panel happens without entered events.
        [focusFollowsMouse pointerMoved];
    }
    if ([self locationIsCoveredByAnotherView:theEvent.locationInWindow]) {
        // Don't underline URLs, change the cursor, or report motion for a covered spot.
        _pointerIsOverUncoveredPart = NO;
        return;
    }
    if (!_pointerIsOverUncoveredPart && [self tabHasVisibleFloatingPanes]) {
        // The pointer came out from under a float, or in past a float's resize band, without
        // leaving this view's tracking area. That is entering this view.
        DLog(@"Pointer moved onto an uncovered part of %@", self);
        _pointerIsOverUncoveredPart = YES;
        [_delegate sessionViewMouseEntered:theEvent];
    }
    if (![self.delegate sessionViewCaresAboutMouseMovement] &&
        ![self tabHasVisibleFloatingPanes] &&
        !NSPointInRect([self convertPoint:theEvent.locationInWindow fromView:nil], [self leftMarginTrackingRect])) {
        // The whole-pane tracking area reports this movement only for focus follows mouse.
        return;
    }
    [_delegate sessionViewMouseMoved:theEvent];
}

- (void)rightMouseDown:(NSEvent*)event {
    if (!_splitSelectionView) {
        static int inme;
        if (inme) {
            // Avoid infinite recursion. Not quite sure why this happens, but a call
            // to -[PTYTextView rightMouseDown:] will sometimes (after a
            // few steps through the OS) bring you back here. It happens when randomly touching
            // a bunch of fingers on the trackpad.
            return;
        }
        ++inme;
        [_delegate sessionViewRightMouseDown:event];
        --inme;
    }
}


- (void)mouseDown:(NSEvent*)event {
    static int inme;
    if (inme) {
        // Avoid infinite recursion. Not quite sure why this happens, but a call
        // to [_title mouseDown:] or [super mouseDown:] will sometimes (after a
        // few steps through the OS) bring you back here. It only happens
        // consistently when dragging the pane title bar, but it happens inconsistently
        // with clicks in the title bar too.
        return;
    }
    ++inme;
    // A click on the very top of the screen while in full screen mode may not be
    // in any subview!
    NSPoint p = [NSEvent mouseLocation];
    NSPoint pointInSessionView;
    NSRect windowRect = [self.window convertRectFromScreen:NSMakeRect(p.x, p.y, 0, 0)];
    pointInSessionView = [self convertRect:windowRect fromView:nil].origin;
    DLog(@"Point in screen coords=%@, point in window coords=%@, point in session view=%@",
         NSStringFromPoint(p),
         NSStringFromPoint(windowRect.origin),
         NSStringFromPoint(pointInSessionView));
    if (_title && NSPointInRect(pointInSessionView, [_title frame])) {
        [_title mouseDown:event];
        --inme;
        return;
    }
    if (_splitSelectionView) {
        [_splitSelectionView mouseDown:event];
    } else if (NSPointInRect(pointInSessionView, [[self scrollview] frame]) &&
               [_delegate sessionViewShouldForwardMouseDownToSuper:event]) {
        [super mouseDown:event];
    }
    --inme;
}

- (void)setFrameSize:(NSSize)frameSize {
    [self updateAnnouncementFrame];
    [super setFrameSize:frameSize];
    NSView *findView = _dropDownFindViewController.view;
    if (frameSize.width < 340) {
        [findView setFrameSize:NSMakeSize(MAX(150, frameSize.width - 50),
                                          [findView frame].size.height)];
    } else {
        [findView setFrameSize:NSMakeSize(290,
                                          [findView frame].size.height)];
    }
    [self updateFindViewFrame];
}

+ (NSDate *)lastResizeDate {
    return lastResizeDate_;
}

// This is called as part of the live resizing protocol when you let up the mouse button.
- (void)viewDidEndLiveResize {
    lastResizeDate_ = [NSDate date];
}

- (void)saveFrameSize {
    _savedSize = [self frame].size;
}

- (void)restoreFrameSize {
    [self setFrameSize:_savedSize];
}

- (void)createSplitSelectionViewWithMode:(SplitSelectionViewMode)mode session:(id)session {
    id<SplitSelectionViewDelegate> delegate;
    switch (mode) {
        case SplitSelectionViewModeTargetSwap:
        case SplitSelectionViewModeTargetMove:
        case SplitSelectionViewModeSourceSwap:
        case SplitSelectionViewModeSourceMove:
            delegate = [MovePaneController sharedInstance];
            break;
        case SplitSelectionViewModeInspect:
        case SplitSelectionViewModeSelect:
            delegate = self;
            break;
    }
    _splitSelectionView = [[SplitSelectionView alloc] initWithMode:mode
                                                         withFrame:NSMakeRect(0,
                                                                              0,
                                                                              [self frame].size.width,
                                                                              [self frame].size.height)
                                                           session:session
                                                          delegate:delegate];
    _splitSelectionView.wantsLayer = [iTermPreferences boolForKey:kPreferenceKeyUseMetal];
    [_splitSelectionView setFrameOrigin:NSMakePoint(0, 0)];
    [_splitSelectionView setAutoresizingMask:NSViewWidthSizable|NSViewHeightSizable];
    [self addSubviewBelowFindView:_splitSelectionView];
}

- (void)setSplitSelectionMode:(SplitSelectionMode)mode move:(BOOL)move session:(id)session {
    switch (mode) {
        case kSplitSelectionModeOn:
            if (_splitSelectionView) {
                return;
            }
            if (move) {
                [self createSplitSelectionViewWithMode:SplitSelectionViewModeTargetMove session:session];
            } else {
                [self createSplitSelectionViewWithMode:SplitSelectionViewModeTargetSwap session:session];
            }
            break;

        case kSplitSelectionModeOff:
            [_splitSelectionView removeFromSuperview];
            _splitSelectionView = nil;
            break;

        case kSplitSelectionModeCancel:
            if (move) {
                [self createSplitSelectionViewWithMode:SplitSelectionViewModeSourceMove session:session];
            } else {
                [self createSplitSelectionViewWithMode:SplitSelectionViewModeSourceSwap session:session];
            }
            break;

        case kSplitSelectionModeInspect:
            [self createSplitSelectionViewWithMode:SplitSelectionViewModeInspect session:session];
            break;

        case kSplitSelectionModeSelect:
            [self createSplitSelectionViewWithMode:SplitSelectionViewModeSelect session:session];
            break;
    }
}

- (NSColor *)backgroundColorForDecorativeSubviews {
    return [[iTermTheme sharedInstance] backgroundColorForDecorativeSubviewsInSessionWithTabColor:self.tabColor
                                                                              effectiveAppearance:self.effectiveAppearance
                                                                           sessionBackgroundColor:[_delegate sessionViewBackgroundColor]
                                                                                 isFirstResponder:[_delegate sessionViewTerminalIsFirstResponder]
                                                                                      dimOnlyText:[_delegate sessionViewShouldDimOnlyText]
                                                                            adjustedDimmingAmount:[self adjustedDimmingAmount]
                                                                                transparencyAlpha:[self.delegate sessionViewTransparencyAlpha]
                                                                  tabHasMultipleDistinctTabColors:[_delegate sessionViewTabHasMultipleDistinctTabColors]];
}

- (NSEdgeInsets)extraMargins {
    NSEdgeInsets insets = NSEdgeInsetsZero;
    if (_showTitle) {
        insets.top = iTermGetSessionViewTitleHeight();
    }
    insets.top += [self toolbarReservedHeight];
    if (self.showBottomStatusBar) {
        insets.bottom = iTermGetStatusBarHeight();
    }
    return insets;
}

- (NSRect)insetRect:(NSRect)rect flipped:(BOOL)flipped includeBottomStatusBar:(BOOL)includeBottomStatusBar {
    CGFloat topInset = self.extraMargins.top;
    CGFloat bottomInset = 0;

    // Most callers don't inset for per-pane status bars because not all panes
    // might have status bars and this function is used to compute the window's
    // inset.
    if (includeBottomStatusBar) {
        bottomInset = self.extraMargins.bottom;
    }
    if (flipped) {
        CGFloat temp;
        temp = topInset;
        topInset = bottomInset;
        bottomInset = temp;
    }
    NSRect frame = rect;
    frame.origin.y += bottomInset;
    frame.size.height -= (topInset + bottomInset);
    return frame;
}

- (NSRect)contentRect {
    return [self insetRect:self.frame
                   flipped:NO
    includeBottomStatusBar:![iTermPreferences boolForKey:kPreferenceKeySeparateStatusBarsPerPane]];
}

- (void)createSplitSelectionView {
    NSRect frame = self.frame;
    _splitSelectionView = [[SplitSelectionView alloc] initWithFrame:NSMakeRect(0,
                                                                               0,
                                                                               frame.size.width,
                                                                               frame.size.height)];
    _splitSelectionView.wantsLayer = [iTermPreferences boolForKey:kPreferenceKeyUseMetal];
    [self addSubviewBelowFindView:_splitSelectionView];
    [[self window] orderFront:nil];
}

- (SplitSessionHalf)removeSplitSelectionView {
    SplitSessionHalf half = [_splitSelectionView half];
    [_splitSelectionView removeFromSuperview];
    _splitSelectionView = nil;
    return half;
}

- (BOOL)hasHoverURL {
    return _hoverURLView != nil;
}

- (BOOL)setHoverURL:(NSString *)url anchorFrame:(NSRect)anchorFrame {
    if ([NSObject object:url isEqualToObject:_hoverURLView.url]) {
        if (!NSEqualRects(anchorFrame, _urlAnchorFrame)) {
            _urlAnchorFrame = anchorFrame;
            [self updateLayout];
        }
        return NO;
    }
    _urlAnchorFrame = anchorFrame;
    if (_hoverURLView == nil) {
        _hoverURLView = [[iTermHoverContainerView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        _hoverURLView.url = url;
        _hoverURLTextField = [[NSTextField alloc] initWithFrame:_hoverURLView.bounds];
        [_hoverURLTextField setDrawsBackground:NO];
        [_hoverURLTextField setBordered:NO];
        [_hoverURLTextField setEditable:NO];
        [_hoverURLTextField setSelectable:NO];
        [_hoverURLTextField setStringValue:url];
        [_hoverURLTextField setAlignment:NSTextAlignmentLeft];
        [_hoverURLTextField setAutoresizingMask:NSViewWidthSizable];
        [_hoverURLTextField setTextColor:[NSColor textColor]];
        _hoverURLTextField.autoresizingMask = NSViewNotSizable;
        [_hoverURLView addSubview:_hoverURLTextField];
        _hoverURLView.frame = _hoverURLTextField.bounds;
        [super addSubview:_hoverURLView];
        [_delegate sessionViewDidChangeHoverURLVisible:YES];
    } else if (url == nil) {
        [_hoverURLView removeFromSuperview];
        _hoverURLView = nil;
        _hoverURLTextField = nil;
        [_delegate sessionViewDidChangeHoverURLVisible:NO];
    } else {
        // _hoverurlView != nil && url != nil
        _hoverURLView.url = url;
        [_hoverURLTextField setStringValue:url];
    }

    [self updateLayout];
    return YES;
}

- (void)viewDidMoveToWindow {
    [_delegate sessionViewDidChangeWindow];
}

- (PTYScroller *)verticalScroller {
    return [PTYScroller castFrom:self.scrollview.verticalScroller];
}

- (void)setSuppressLegacyDrawing:(BOOL)suppressLegacyDrawing {
    // In browser mode, always keep legacy view hidden
    _legacyView.hidden = suppressLegacyDrawing || self.isBrowser;
}

- (void)smearCursorFrom:(NSRect)from to:(NSRect)to color:(NSColor *)color {
    [_smearView beginAnimationWithStart:from end:to color:color];
}

#pragma mark NSDraggingSource protocol

- (void)draggingSession:(NSDraggingSession *)session movedToPoint:(NSPoint)screenPoint {
    [[NSCursor closedHandCursor] set];
    [[MovePaneController sharedInstance] dragDidMove];
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    const BOOL isLocal = (context == NSDraggingContextWithinApplication);
    return (isLocal ? NSDragOperationMove : NSDragOperationNone);
}

- (BOOL)ignoreModifierKeysForDraggingSession:(NSDraggingSession *)session {
    return YES;
}

- (void)draggingSession:(NSDraggingSession *)session
           endedAtPoint:(NSPoint)aPoint
              operation:(NSDragOperation)operation {
    if (![[MovePaneController sharedInstance] dragFailed]) {
        [[MovePaneController sharedInstance] dropInSession:nil half:kNoHalf atPoint:aPoint];
    }
}

#pragma mark NSDraggingDestination protocol

// Dropping a whole tab group or several selected tabs onto a session pane has
// no sensible meaning (it would split off just one of the tabs), so refuse it.
// A single-tab drop is still fine. Such drags carry a marker on their
// pasteboard.
- (BOOL)draggingIsMultiTab:(id<NSDraggingInfo>)sender {
    return [[sender draggingPasteboard] availableTypeFromArray:@[ PSMTabDragIsGroupPasteboardType,
                                                                  PSMTabDragIsSelectionPasteboardType ]] != nil;
}

// A tab drag still locked to its tab bar can only reorder, so it must not split
// this pane.
- (BOOL)draggingIsLockedTab:(id<NSDraggingInfo>)sender {
    return [[sender draggingPasteboard] availableTypeFromArray:@[ @"com.iterm2.psm.controlitem" ]] != nil &&
           [[PSMTabDragAssistant sharedDragAssistant] dragIsLockedToSourceTabBar];
}

- (BOOL)isInFloatingPane {
    for (NSView *view = self.superview; view; view = view.superview) {
        if ([view isKindOfClass:[iTermFloatingPaneView class]]) {
            return YES;
        }
    }
    return NO;
}

// A pane drag that should end with the session floating where it is dropped, instead of split
// halves.
- (BOOL)dragPlacesFloatingPane:(id<NSDraggingInfo>)sender {
    if (![[sender draggingPasteboard] availableTypeFromArray:@[ iTermMovePaneDragType ]]) {
        return NO;
    }
    return [[MovePaneController sharedInstance] dropPlacesFloatingPaneOverFloat:[self isInFloatingPane]];
}

- (NSDragOperation)draggingEntered:(id < NSDraggingInfo >)sender {
    if ([self draggingIsMultiTab:sender]) {
        return NSDragOperationNone;
    }
    if ([self draggingIsLockedTab:sender]) {
        _tabDragEntryDeferred = YES;
        return NSDragOperationNone;
    }
    _dragPlacesFloatingPane = [self dragPlacesFloatingPane:sender];
    if (_dragPlacesFloatingPane) {
        return NSDragOperationMove;
    }
    if ([self isInFloatingPane]) {
        // A float holds one session, so it is never split by a drop.
        return NSDragOperationNone;
    }
    return [_delegate sessionViewDraggingEntered:sender];
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    if (_tabDragEntryDeferred) {
        // It was never let in, so there is nothing to exit.
        _tabDragEntryDeferred = NO;
        return;
    }
    [_delegate sessionViewDraggingExited:sender];
    [_splitSelectionView removeFromSuperview];
    _splitSelectionView = nil;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    if ([self draggingIsMultiTab:sender]) {
        return NSDragOperationNone;
    }
    if (_tabDragEntryDeferred) {
        if ([self draggingIsLockedTab:sender]) {
            return NSDragOperationNone;
        }
        _tabDragEntryDeferred = NO;
        return [self draggingEntered:sender];
    }
    // Pressing or releasing Control mid-drag switches between placing a float and docking it.
    const BOOL placesFloatingPane = [self dragPlacesFloatingPane:sender];
    if (placesFloatingPane != _dragPlacesFloatingPane) {
        _dragPlacesFloatingPane = placesFloatingPane;
        if (placesFloatingPane) {
            [_delegate sessionViewDraggingExited:sender];
            [_splitSelectionView removeFromSuperview];
            _splitSelectionView = nil;
        } else if (![self isInFloatingPane] &&
                   [_delegate sessionViewDraggingEntered:sender] == NSDragOperationNone) {
            return NSDragOperationNone;
        }
    }
    if (placesFloatingPane) {
        return NSDragOperationMove;
    }
    if ([self isInFloatingPane]) {
        return NSDragOperationNone;
    }
    if ([_delegate sessionViewShouldSplitSelectionAfterDragUpdate:sender]) {
        // draggingUpdated:'s draggingLocation can be stale during tab drags (see PSMTabDragAssistant).
        const NSPoint mouseLocationInWindow = [self.window convertPointFromScreen:[NSEvent mouseLocation]];
        const NSPoint point = [self convertPoint:mouseLocationInWindow fromView:nil];
        const NSRect bounds = self.bounds;
        [_splitSelectionView updateAtPoint:NSMakePoint(MIN(MAX(point.x, NSMinX(bounds)), NSMaxX(bounds)),
                                                       MIN(MAX(point.y, NSMinY(bounds)), NSMaxY(bounds)))];
    }
    return NSDragOperationMove;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    RLog(@"performDragOperation: %@", sender);
    if ([self draggingIsMultiTab:sender] || [self draggingIsLockedTab:sender]) {
        return NO;
    }
    if ([self dragPlacesFloatingPane:sender]) {
        const BOOL placed = [_delegate sessionViewPlaceFloatingPaneAtWindowPoint:[sender draggingLocation]];
        [_delegate sessionViewDraggingExited:sender];
        return placed;
    }
    if ([self isInFloatingPane]) {
        return NO;
    }
    BOOL result = [_delegate sessionViewPerformDragOperation:sender];
    [_delegate sessionViewDraggingExited:sender];
    return result;
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    return ![self draggingIsMultiTab:sender] && ![self draggingIsLockedTab:sender];
}

- (BOOL)wantsPeriodicDraggingUpdates {
    return YES;
}

- (BOOL)showTitle {
    return _showTitle;
}

- (BOOL)setShowTitle:(BOOL)value adjustScrollView:(BOOL)adjustScrollView {
    if (value == _showTitle) {
        return NO;
    }
    _showTitle = value;
    PTYScrollView *scrollView = [self scrollview];
    NSRect frame = [scrollView frame];
    if (_showTitle) {
        RLog(@"Adjust frame to make make room for title bar");
        frame.size.height -= iTermGetSessionViewTitleHeight();
        _title = [[SessionTitleView alloc] initWithFrame:NSMakeRect(0,
                                                                    self.frame.size.height - iTermGetSessionViewTitleHeight(),
                                                                    self.frame.size.width,
                                                                    iTermGetSessionViewTitleHeight())];
        [self invalidateStatusBar];
        if (adjustScrollView) {
            [_title setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
        }
        _title.delegate = self;
        _title.puaFontProvider = [_delegate sessionViewPUAFontProvider];
        [_title setDimmingAmount:[self adjustedDimmingAmount]];
        [_title updateLockButton];
        [self addSubviewBelowFindView:_title];
    } else {
        RLog(@"Adjust frame to eliminate title bar");
        frame.size.height += iTermGetSessionViewTitleHeight();
        [_title removeFromSuperview];
        _title = nil;
    }
    if (adjustScrollView) {
        DLog(@"Tweaking scrollview for titlebar");
        [scrollView setFrame:frame];
    } else {
        [self updateTitleFrame];
    }
    [self setTitle:[_delegate sessionViewTitle]];
    [self updateScrollViewFrame];
    [self invalidateStatusBar];
    [self updateAnnouncementFrame];
    [self updateLayout];
    return YES;
}

- (void)setProgress:(VT100ScreenProgress)progress {
    if (progress == _progress) {
        return;
    }
    _progress = progress;
    [self updateProgressBar];
}

- (void)updateProgressBar {
    if (!_progressBar) {
        _progressBar = [[iTermProgressBarView alloc] init];
        _progressBar.darkMode = _terminalBackgroundColor.isDark;
        _progressBar.profileBackgroundColor = _terminalBackgroundColor;
        _progressBar.heightValue = _progressBarHeight;
        _progressBar.colorScheme = _progressBarColorScheme;
        [self addSubviewBelowFindView:_progressBar];
        [self keepActivePaneBorderBelowProgressBar];
        [self updateLayout];
    }
    _progressBar.heightValue = _progressBarHeight;
    _progressBar.colorScheme = _progressBarColorScheme;
    _progressBar.state = _progress;
    switch (_progress) {
        case VT100ScreenProgressStopped:
            _progressBar.hidden = YES;
            break;
        case VT100ScreenProgressError:
            _progressBar.hidden = NO;
            break;
        case VT100ScreenProgressIndeterminate:
        case VT100ScreenProgressPausedIndeterminate:
            _progressBar.hidden = NO;
            break;
        case VT100ScreenProgressSuccessBase:
        case VT100ScreenProgressErrorBase:
        case VT100ScreenProgressWarningBase:
            break;
    }
    if (_progress >= VT100ScreenProgressSuccessBase && _progress <= VT100ScreenProgressSuccessBase + 100) {
        const int percentage = _progress - VT100ScreenProgressSuccessBase;
        if (percentage >= 0 && percentage <= 100) {
            _progressBar.hidden = NO;
        } else {
            _progressBar.hidden = YES;
        }
    }
    if (_progress >= VT100ScreenProgressErrorBase && _progress <= VT100ScreenProgressErrorBase + 100) {
        const int percentage = _progress - VT100ScreenProgressErrorBase;
        if (percentage >= 0 && percentage <= 100) {
            _progressBar.hidden = NO;
        } else {
            _progressBar.hidden = YES;
        }
    }
    if (_progress >= VT100ScreenProgressWarningBase && _progress <= VT100ScreenProgressWarningBase + 100) {
        const int percentage = _progress - VT100ScreenProgressWarningBase;
        if (percentage >= 0 && percentage <= 100) {
            _progressBar.hidden = NO;
        } else {
            _progressBar.hidden = YES;
        }
    }
    if (!self.enableProgressBars || !self.showInlineProgressBar) {
        _progressBar.hidden = YES;
    }
}

- (void)setEnableProgressBars:(BOOL)enableProgressBars {
    _enableProgressBars = enableProgressBars;
    [self updateProgressBar];
}

- (void)setShowInlineProgressBar:(BOOL)showInlineProgressBar {
    DLog(@"setShowInlineProgressBar:%d (was %d) enableProgressBars=%d progress=%d",
         showInlineProgressBar, _showInlineProgressBar, _enableProgressBars, (int)_progress);
    _showInlineProgressBar = showInlineProgressBar;
    [self updateProgressBar];
}

- (void)setProgressBarHeight:(CGFloat)progressBarHeight {
    if (progressBarHeight == _progressBarHeight) {
        // Avoid a needless layout, which would briefly turn off the GPU renderer (see
        // updateMetalViewFrame). This gets called whenever the whole profile is reloaded.
        return;
    }
    _progressBarHeight = progressBarHeight;
    if (_progressBar) {
        _progressBar.heightValue = progressBarHeight;
        [self updateLayout];
    }
}

- (void)setProgressBarColorScheme:(NSString *)progressBarColorScheme {
    _progressBarColorScheme = [progressBarColorScheme copy];
    if (_progressBar) {
        _progressBar.colorScheme = progressBarColorScheme;
        [_progressBar setNeedsDisplay:YES];
    }
}

- (BOOL)statusBarIsInPaneTitleBar {
    return _title.statusBarViewController != nil;
}

- (BOOL)showBottomStatusBar {
    return _showBottomStatusBar;
}

- (BOOL)setShowBottomStatusBar:(BOOL)value adjustScrollView:(BOOL)adjustScrollView {
    if (value == _showBottomStatusBar) {
        return NO;
    }
    _showBottomStatusBar = value;
    
    PTYScrollView *scrollView = [self scrollview];
    NSRect frame = [scrollView frame];
    if (_showBottomStatusBar) {
        RLog(@"Adjust frame to make room for status bar");
        iTermStatusBarViewController *statusBar = self.delegate.sessionViewStatusBarViewController;
        _title.statusBarViewController = nil;
        frame.size.height -= iTermGetStatusBarHeight();
        _genericStatusBarContainer = [[iTermGenericStatusBarContainer alloc] initWithFrame:NSMakeRect(0,
                                                                                                      0,
                                                                                                      self.frame.size.width,
                                                                                                      iTermGetStatusBarHeight())];
        _genericStatusBarContainer.statusBarViewController = statusBar;
        _genericStatusBarContainer.delegate = self;
        [self invalidateStatusBar];
        if (adjustScrollView) {
            [_genericStatusBarContainer setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
        }
        [self addSubviewBelowFindView:_genericStatusBarContainer];
    } else {
        RLog(@"Adjust frame to eliminate status bar");
        [_genericStatusBarContainer removeFromSuperview];
        _genericStatusBarContainer = nil;
        frame.size.height += iTermGetStatusBarHeight();
    }
    if (adjustScrollView) {
        [scrollView setFrame:frame];
    } else {
        [self updateBottomStatusBarFrame];
    }
    [self updateScrollViewFrame];
    [self invalidateStatusBar];
    // The browser view and the overlays that cover the scrollview also have to make room.
    [self updateLayout];
    return YES;
}

- (void)invalidateStatusBar {
    iTermStatusBarViewController *newVC = nil;
    if ([_delegate sessionViewUseSeparateStatusBarsPerPane]) {
        newVC = [self.delegate sessionViewStatusBarViewController];
    }
    switch ((iTermStatusBarPosition)[iTermPreferences unsignedIntegerForKey:kPreferenceKeyStatusBarPosition]) {
        case iTermStatusBarPositionTop:
            if (newVC != _title.statusBarViewController) {
                _title.statusBarViewController = newVC;
            }
            break;
            
        case iTermStatusBarPositionBottom:
            if (newVC != _genericStatusBarContainer.statusBarViewController) {
                _genericStatusBarContainer.statusBarViewController = newVC;
            }
            break;
    }
    [self updateFindDriver];
}

- (void)updateFindDriver {
    iTermStatusBarViewController *statusBarViewController = [self.delegate sessionViewStatusBarViewController];
    DLog(@"updateFindDriver: statusBarVC=%@, searchVC=%@, filterVC=%@, temporaryLeft=%@",
         statusBarViewController,
         statusBarViewController.searchViewController,
         statusBarViewController.filterViewController,
         statusBarViewController.temporaryLeftComponent);
    if (statusBarViewController.searchViewController && statusBarViewController.temporaryLeftComponent == nil) {
        _findDriverType = iTermSessionViewFindDriverPermanentStatusBar;
        // Only recreate the driver if it doesn't exist or if the view controllers have changed
        BOOL needsRecreate = (!_permanentStatusBarFindDriver ||
                              _permanentStatusBarFindDriver.viewController != statusBarViewController.searchViewController ||
                              _permanentStatusBarFindDriver.filterViewController != statusBarViewController.filterViewController);
        DLog(@"updateFindDriver: permanent status bar type. existing driver=%@, needsRecreate=%@",
             _permanentStatusBarFindDriver,
             @(needsRecreate));
        if (needsRecreate) {
            DLog(@"updateFindDriver: Creating new permanent driver (old=%@, mode=%@)",
                 _permanentStatusBarFindDriver,
                 @(_permanentStatusBarFindDriver.filterMode));
            _permanentStatusBarFindDriver = [[iTermFindDriver alloc] initWithViewController:statusBarViewController.searchViewController
                                                                       filterViewController:statusBarViewController.filterViewController];
            _permanentStatusBarFindDriver.delegate = self.findDriverDelegate;
            DLog(@"updateFindDriver: Created new permanent driver %@ with mode=%@",
                 _permanentStatusBarFindDriver,
                 @(_permanentStatusBarFindDriver.filterMode));
        } else {
            DLog(@"updateFindDriver: Keeping existing permanent driver %@ with mode=%@",
                 _permanentStatusBarFindDriver,
                 @(_permanentStatusBarFindDriver.filterMode));
        }
    } else if (statusBarViewController) {
        DLog(@"updateFindDriver: Setting type to temporary status bar");
        _findDriverType = iTermSessionViewFindDriverTemporaryStatusBar;
    } else {
        DLog(@"updateFindDriver: Setting type to dropdown");
        _findDriverType = iTermSessionViewFindDriverDropDown;
    }
    // Ensure the driver is created, especially important for synthetic sessions
    [self createFindDriverIfNeeded];
}

- (void)takeStatusBarViewFrom:(SessionView *)donor {
    _genericStatusBarContainer.statusBarViewController = donor->_genericStatusBarContainer.statusBarViewController;
    donor->_genericStatusBarContainer.statusBarViewController = nil;
}

- (void)setOrdinal:(int)ordinal {
    _ordinal = ordinal;
    _title.ordinal = ordinal;
}

- (NSSize)compactFrame {
    NSSize cellSize = [_delegate sessionViewCellSize];
    VT100GridSize gridSize = [_delegate sessionViewGridSize];
    DLog(@"Compute smallest frame that contains a grid of size %@ with cell size %@",
         VT100GridSizeDescription(gridSize), NSStringFromSize(cellSize));

    NSSize dim = NSMakeSize(gridSize.width, gridSize.height);
    NSSize innerSize = NSMakeSize(cellSize.width * dim.width + [iTermPreferences sideMargins] * 2,
                                  cellSize.height * dim.height + [iTermPreferences topBottomMargins] * 2);
    const BOOL hasScrollbar = [[self scrollview] hasVerticalScroller];
    NSSize size =
        [PTYScrollView frameSizeForContentSize:innerSize
                       horizontalScrollerClass:nil
                         verticalScrollerClass:(hasScrollbar ? [PTYScroller class] : nil)
                                    borderType:NSNoBorder
                                   controlSize:NSControlSizeRegular
                                 scrollerStyle:[[self scrollview] scrollerStyle]
                                    rightExtra:_delegate.desiredRightExtra];

    if (_showTitle) {
        size.height += iTermGetSessionViewTitleHeight();
    }
    size.height += [self toolbarReservedHeight];
    if (_showBottomStatusBar) {
        size.height += iTermGetStatusBarHeight();
    }
    DLog(@"Smallest such frame is %@", NSStringFromSize(size));
    return size;
}

- (NSSize)maximumPossibleScrollViewContentSize {
    NSSize size = self.frame.size;
    DLog(@"maximumPossibleScrollViewContentSize. size=%@", [NSValue valueWithSize:size]);
    if (_showTitle) {
        size.height -= iTermGetSessionViewTitleHeight();
        DLog(@"maximumPossibleScrollViewContentSize: sub title height. size=%@", [NSValue valueWithSize:size]);
    }
    size.height -= [self toolbarReservedHeight];
    if (_showBottomStatusBar) {
        size.height -= iTermGetStatusBarHeight();
        DLog(@"maximumPossibleScrollViewContentSize: sub bottom status bar height. size=%@", NSStringFromSize(size));
    }
    DLog(@"maximumPossibleScrollViewContentSize: size=%@", NSStringFromSize(size));
    Class verticalScrollerClass = [[[self scrollview] verticalScroller] class];
    if (![[self scrollview] hasVerticalScroller]) {
        verticalScrollerClass = nil;
    }
    NSSize contentSize =
        [PTYScrollView contentSizeForFrameSize:size
                       horizontalScrollerClass:nil
                         verticalScrollerClass:verticalScrollerClass
                                    borderType:[[self scrollview] borderType]
                                   controlSize:NSControlSizeRegular
                                 scrollerStyle:[[[self scrollview] verticalScroller] scrollerStyle]
                                    rightExtra:_delegate.desiredRightExtra];
    DLog(@"contentSize=%@", NSStringFromSize(contentSize));
    return contentSize;
}

- (void)updateTitleFrame {
    DLog(@"Update title frame");
    NSRect aRect = [self frame];
    if (_showTitle) {
        [_title setFrame:NSMakeRect(0,
                                    aRect.size.height - iTermGetSessionViewTitleHeight(),
                                    aRect.size.width,
                                    iTermGetSessionViewTitleHeight())];
        NSViewController *viewController = [self.delegate sessionViewStatusBarViewController];

        [[viewController view] setNeedsLayout:YES];
    }
    [self updateToolbarFrame];
    [self updateScrollViewFrame];
    [self updateFindViewFrame];
}

- (void)updateBottomStatusBarFrame {
    NSRect aRect = [self frame];
    if (_showBottomStatusBar) {
        _genericStatusBarContainer.frame = NSMakeRect(0,
                                               0,
                                               aRect.size.width,
                                               iTermGetStatusBarHeight());
        
        [_genericStatusBarContainer.statusBarViewController.view setNeedsLayout:YES];
    }
    [self updateScrollViewFrame];
    [self updateFindViewFrame];
}

- (void)updateFindViewFrame {
    DLog(@"update findview frame");
    [_dropDownFindViewController setOffsetFromTopRightOfSuperview:NSMakeSize(30, 0)];
}

- (void)updateScrollViewFrame {
    DLog(@"update scrollview frame");
    CGFloat titleHeight = _showTitle ? _title.frame.size.height : 0;
    CGFloat toolbarHeight = [self toolbarReservedHeight];
    CGFloat reservedSpaceOnBottom = _showBottomStatusBar ? iTermGetStatusBarHeight() : 0;
    NSSize proposedSize = NSMakeSize(self.frame.size.width,
                                     self.frame.size.height - titleHeight - toolbarHeight - reservedSpaceOnBottom);
    NSSize size = [_delegate sessionViewScrollViewWillResize:proposedSize];
    NSRect rect = NSMakeRect(0,
                             reservedSpaceOnBottom + proposedSize.height - size.height,
                             size.width,
                             size.height);
    DLog(@"updateScrollViewFrame on %p: selfFrame=%@ toolbarView=%p toolbarH=%.1f titleH=%.1f -> scrollview rect=%@ (prevRect=%@)",
         self, NSStringFromRect(self.frame), _toolbarView, toolbarHeight, titleHeight,
         NSStringFromRect(rect), NSStringFromRect([self scrollview].frame));
    DLog(@"titleHeight=%@ bottomStatusBarHeight=%@ proposedSize=%@ size=%@ rect=%@",
         @(titleHeight), @(reservedSpaceOnBottom), NSStringFromSize(proposedSize), NSStringFromSize(size),
         NSStringFromRect(rect));
    [self scrollview].frame = rect;
    DLog(@"Scrollview frame is now %@", NSStringFromRect(self.scrollview.frame));
    rect.origin = NSZeroPoint;
    rect.size.width = _scrollview.contentSize.width;
    rect.size.height = [_delegate sessionViewDesiredHeightOfDocumentView];
    [_scrollview.documentView setFrame:rect];
    if (_useMetal) {
        [self updateMetalViewFrame];
    }
    [self updateLegacyViewFrame];
    [self updateMinimapFrameAnimated:NO];
    [_rightGutterController layoutPanels];
    [_delegate sessionViewScrollViewDidResize];
    DLog(@"Returning");
}

- (void)updateBrowserViewFrame {
    if (!_browserViewController) {
        return;
    }

    // Browser view should cover the entire content area, similar to how scrollview is positioned
    CGFloat titleHeight = _showTitle ? _title.frame.size.height : 0;
    CGFloat toolbarHeight = [self toolbarReservedHeight];
    CGFloat reservedSpaceOnBottom = _showBottomStatusBar ? iTermGetStatusBarHeight() : 0;

    NSRect browserFrame = NSMakeRect(0,
                                     reservedSpaceOnBottom,
                                     self.frame.size.width,
                                     self.frame.size.height - titleHeight - toolbarHeight - reservedSpaceOnBottom);

    _browserViewController.view.frame = browserFrame;
}

typedef NS_OPTIONS(NSUInteger, iTermCornerFlags) {
    iTermCornerFlagTopLeft = 1 << 0,
    iTermCornerFlagTopRight = 1 << 1,
    iTermCornerFlagBottomLeft = 1 << 2,
    iTermCornerFlagBottomRight = 1 << 3
};

- (iTermCornerFlags)cornersAtWindowEdge {
    // Tolerance for edge comparison (accounts for antialiasing, fractional points)
    const CGFloat kEdgeTolerance = 2.0;

    if (!self.window) {
        return 0;
    }

    // Get the border view's frame (scrollview or browser view) in window coordinates
    NSRect borderFrame = self.isBrowser ? _browserViewController.view.frame : _scrollview.frame;
    NSRect frameInWindow = [self convertRect:borderFrame toView:nil];

    // Get window content bounds
    NSRect windowBounds = self.window.contentView.bounds;

    // Check which edges of the border frame align with window content edges
    BOOL atLeft = NSMinX(frameInWindow) <= NSMinX(windowBounds) + kEdgeTolerance;
    BOOL atRight = NSMaxX(frameInWindow) >= NSMaxX(windowBounds) - kEdgeTolerance;
    BOOL atBottom = NSMinY(frameInWindow) <= NSMinY(windowBounds) + kEdgeTolerance;

    // For top corners, check if we're at the very top of the window frame (not just content view).
    // If there's a title bar, our view's top will be below the window's top, so top corners
    // should be square since they don't touch the window's rounded corners.
    BOOL atTopOfWindow = NSMaxY(frameInWindow) >= self.window.frame.size.height - kEdgeTolerance;

    iTermCornerFlags flags = 0;
    if (atTopOfWindow && atLeft) {
        flags |= iTermCornerFlagTopLeft; 
    }
    if (atTopOfWindow && atRight) {
        flags |= iTermCornerFlagTopRight; 
    }
    if (atBottom && atLeft) {
        flags |= iTermCornerFlagBottomLeft; 
    }
    if (atBottom && atRight) {
        flags |= iTermCornerFlagBottomRight; 
    }

    return flags;
}

- (CGFloat)windowCornerRadiusForActiveBorder {
    if (!self.window) {
        // A background tab's views aren't in a window.
        return 0;
    }
    // Traditional fullscreen windows have square corners
    if ([_delegate sessionViewIsInTraditionalFullScreen]) {
        return 0;
    }

    NSNumber *cached = [iTermWindowCornerRadiusDetector cachedCornerRadiusFor:self.window];
    if (cached) {
        // The detected radius is the outside corner radius of the window.
        // The border path is drawn inset by borderWidth/2, so we need to
        // reduce the radius accordingly to follow the inside curve.
        const CGFloat borderWidth = 2.0;
        CGFloat outsideRadius = cached.doubleValue;
        CGFloat result = MAX(0, outsideRadius - borderWidth / 2.0);
        DLog(@"windowCornerRadiusForActiveBorder: cached=%.2f adjusted=%.2f window=%d", outsideRadius, result, (int)self.window.windowNumber);
        return result;
    }

    DLog(@"windowCornerRadiusForActiveBorder: no cache, triggering detection for window %d", (int)self.window.windowNumber);
    // Trigger async detection. macOS allows apps to capture their own windows
    // without screen recording permission.
    __weak __typeof(self) weakSelf = self;
    [iTermWindowCornerRadiusDetector detectCornerRadiusFor:self.window
                                                completion:^(CGFloat radius, BOOL success) {
        DLog(@"windowCornerRadiusForActiveBorder: detection completed radius=%.2f success=%d window=%d", radius, success, (int)weakSelf.window.windowNumber);
        if (success) {
            [weakSelf updateActivePaneBorder];
        }
    }];
    return 0; // Fallback to square corners until detection completes
}

- (void)updateActivePaneBorder {
    const BOOL isActiveSession = [_delegate sessionViewIsActiveSession];
    const BOOL shouldShow = ([_delegate sessionViewUseActivePaneBorder] && isActiveSession);

    DLog(@"updateActivePaneBorder: isActiveSession=%d shouldShow=%d window=%d", isActiveSession, shouldShow, (int)self.window.windowNumber);

    if (!shouldShow) {
        _activePaneBorderView.hidden = YES;
        return;
    }

    if (!_activePaneBorderView) {
        _activePaneBorderView = [[iTermActivePaneBorderView alloc] initWithFrame:self.bounds];
        [self addSubview:_activePaneBorderView positioned:NSWindowAbove relativeTo:nil];
        [self keepActivePaneBorderBelowProgressBar];
    }

    NSColor *borderColor = [_delegate sessionViewActivePaneBorderColor];
    // Use 50% alpha when window is not key
    if (!self.window.isKeyWindow) {
        borderColor = [borderColor colorWithAlphaComponent:borderColor.alphaComponent * 0.5];
    }
    _activePaneBorderView.borderColor = borderColor;

    // Use the appropriate content frame based on session type
    if (self.isBrowser) {
        _activePaneBorderView.frame = _browserViewController.view.frame;
    } else {
        _activePaneBorderView.frame = _scrollview.frame;
    }

    // Get corner radius and which corners should be rounded
    const CGFloat radius = [self windowCornerRadiusForActiveBorder];
    const iTermCornerFlags corners = [self cornersAtWindowEdge];

    DLog(@"updateActivePaneBorder: radius=%.2f corners=%lu (TL=%d TR=%d BL=%d BR=%d) window=%d",
          radius, (unsigned long)corners,
          (corners & iTermCornerFlagTopLeft) != 0,
          (corners & iTermCornerFlagTopRight) != 0,
          (corners & iTermCornerFlagBottomLeft) != 0,
          (corners & iTermCornerFlagBottomRight) != 0,
          (int)self.window.windowNumber);

    [_activePaneBorderView setCornerRadius:radius
                                   topLeft:(corners & iTermCornerFlagTopLeft) != 0
                                  topRight:(corners & iTermCornerFlagTopRight) != 0
                                bottomLeft:(corners & iTermCornerFlagBottomLeft) != 0
                               bottomRight:(corners & iTermCornerFlagBottomRight) != 0];

    _activePaneBorderView.hidden = NO;
}

- (void)updateMinimapFrameAnimated:(BOOL)animated {
    if (![iTermAdvancedSettingsModel showLocationsInScrollbar]) {
        return;
    }
    // In browser mode, minimaps should stay hidden
    if (self.isBrowser) {
        return;
    }
    NSRect frame = [self convertRect:_scrollview.verticalScroller.bounds
                            fromView:_scrollview.verticalScroller];
    PTYScroller *scroller = [PTYScroller castFrom:self.scrollview.verticalScroller];
    if (scroller.ptyScrollerState == PTYScrollerStateOverlayVisibleNarrow) {
        frame.size.width = 11;
        frame.origin.x += 5;
    }
    frame = NSInsetRect(frame, 0, 2);
    if ([[NSApp effectiveAppearance] it_isDark]) {
        // Avoid overlapping the border on the right. It looks ugly
        // when the window's dark because the part that overlaps the
        // border is extra bright.
        frame.size.width -= 1;
    }
    if (animated) {
        [NSView it_animateWithDuration:5.0 / 60.0
                            animations:^{
            [[NSAnimationContext currentContext] setTimingFunction:[CAMediaTimingFunction functionWithName:@"easeOut"]];
            _searchResultsMinimap.animator.frame = frame;
            _marksMinimap.animator.frame = frame;
        }
                            completion:nil];
    } else {
        _searchResultsMinimap.frame = frame;
        _marksMinimap.frame = frame;
    }
}

- (void)setTitle:(NSString *)title {
    if (!title) {
        title = @"";
    }
    _title.title = title;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@:%p frame:%@ size:%@>", [self class], self,
            [NSValue valueWithRect:[self frame]], VT100GridSizeDescription([_delegate sessionViewGridSize])];
}

#pragma mark SessionTitleViewDelegate

- (NSColor *)tabColor {
    return [_delegate sessionViewTabColor];
}

- (NSMenu *)menu {
    return [_delegate sessionViewContextMenu];
}

- (void)close {
    [_delegate sessionViewConfirmAndClose];
}

- (void)beginDrag {
    [_delegate sessionViewBeginDrag];
}

- (void)doubleClickOnTitleView {
    [_delegate sessionViewDoubleClickOnTitleBar];
}

- (void)sessionTitleViewBecomeFirstResponder {
    [_delegate sessionViewBecomeFirstResponder];
}

- (NSColor *)sessionTitleViewBackgroundColor {
    if (!_showBottomStatusBar && _title.statusBarViewController) {
        NSColor *color = _title.statusBarViewController.layout.advancedConfiguration.backgroundColor;
        if (color) {
            return color;
        }
    }
    return [self backgroundColorForDecorativeSubviews];
}

- (BOOL)sessionTitleViewIsLocked {
    return [_delegate sessionViewIsLocked];
}

- (void)sessionTitleViewToggleLock {
    [_delegate sessionViewToggleLock];
}

- (void)addAnnouncement:(iTermAnnouncementViewController *)announcement {
    RLog(@"Add announcement %@ to %@", RLogRedact(announcement.title, [NSString stringWithFormat:@"[%@ characters]", @(announcement.title.length)]), self.delegate);
    [_announcements addObject:announcement];
    announcement.delegate = self;
    if (!_currentAnnouncement) {
        [self showNextAnnouncement];
    }
}

- (void)updateAnnouncementFrame {
    // Set the width. Reserve space on the right for any visible gutter
    // panels (e.g. clippings) so the announcement doesn't intersect them.
    NSRect rect = _currentAnnouncement.view.frame;
    rect.size.width = MAX(0, self.frame.size.width - self.actualPanelReservation);
    _currentAnnouncement.view.frame = rect;

    // Make it change its height
    [(iTermAnnouncementView *)_currentAnnouncement.view sizeToFit];

    // Fix the origin so the announcement sits below any title strip and
    // toolbar. Both reserve their slot at the top of the SessionView; if we
    // skip either the announcement runs into them.
    rect = _currentAnnouncement.view.frame;
    rect.origin.y = self.frame.size.height - _currentAnnouncement.view.frame.size.height - [self toolbarReservedHeight] - [self titleReservedHeight];
    _currentAnnouncement.view.frame = rect;
}

- (iTermAnnouncementViewController *)nextAnnouncement {
    iTermAnnouncementViewController *possibleAnnouncement = nil;
    while (_announcements.count) {
        possibleAnnouncement = _announcements[0];
        [_announcements removeObjectAtIndex:0];
        if (possibleAnnouncement.shouldBecomeVisible) {
            return possibleAnnouncement;
        }
    }
    return nil;
}

- (void)showNextAnnouncement {
    _currentAnnouncement = nil;
    if (_announcements.count) {
        iTermAnnouncementViewController *possibleAnnouncement = [self nextAnnouncement];
        if (!possibleAnnouncement) {
            return;
        }
        _currentAnnouncement = possibleAnnouncement;
        [self updateAnnouncementFrame];

        // Animate in. The announcement sits below any title strip and
        // toolbar — both reserve their slot at the top of the SessionView,
        // so we subtract both heights here too.
        NSRect finalRect = NSMakeRect(0,
                                      self.frame.size.height - _currentAnnouncement.view.frame.size.height - [self toolbarReservedHeight] - [self titleReservedHeight],
                                      MAX(0, self.frame.size.width - self.actualPanelReservation),
                                      _currentAnnouncement.view.frame.size.height);

        NSRect initialRect = finalRect;
        initialRect.origin.y += finalRect.size.height;
        _currentAnnouncement.view.frame = initialRect;

        [_currentAnnouncement.view.animator setFrame:finalRect];

        _currentAnnouncement.view.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
        [_currentAnnouncement didBecomeVisible];
        // Order the announcement below the toolbar so the slide-in/out
        // animation passes behind it instead of painting over it.
        if (_toolbarView && [self.subviews containsObject:_toolbarView]) {
            [self addSubview:_currentAnnouncement.view positioned:NSWindowBelow relativeTo:_toolbarView];
        } else {
            [self addSubviewBelowFindView:_currentAnnouncement.view];
        }
    }
    [self.delegate sessionViewAnnouncementDidChange:self];
}

#pragma mark - iTermAnnouncementDelegate

- (void)announcementWillDismiss:(iTermAnnouncementViewController *)announcement {
    [_announcements removeObject:announcement];
    if (announcement == _currentAnnouncement) {
        NSRect rect = announcement.view.frame;
        rect.origin.y += rect.size.height;
        [NSView it_animateWithDuration:0.25
                            animations:^{
                             [announcement.view.animator setFrame:rect];
                         }
                            completion:^(BOOL finished) {
                             [announcement.view removeFromSuperview];
                         }];

        if (!_inDealloc) {
            [self performSelector:@selector(showNextAnnouncement)
                       withObject:nil
                       afterDelay:[[NSAnimationContext currentContext] duration]];
        }
    }
}

#pragma mark - PTYScrollerDelegate

- (void)ptyScrollerFrameDidChange {
    [self updateMinimapFrameAnimated:NO];
}

- (void)userScrollDidChange:(BOOL)userScroll {
    [self.delegate sessionViewUserScrollDidChange:userScroll];
}

- (void)viewDidChangeEffectiveAppearance {
    [self updateForAppearanceChange];
}

- (void)updateForAppearanceChange {
    [self updateMinimapAlpha];
    [self.delegate sessionViewDidChangeEffectiveAppearance];
}

- (void)updateMinimapAlpha {
    if (![iTermAdvancedSettingsModel showLocationsInScrollbar]) {
        return;
    }
    PTYScroller *scroller = [PTYScroller castFrom:self.scrollview.verticalScroller];
    if (scroller) {
        [self ptyScrollerDidTransitionToState:scroller.ptyScrollerState];
    }
}

- (void)ptyScrollerDidTransitionToState:(PTYScrollerState)state {
    if (![iTermAdvancedSettingsModel showLocationsInScrollbar]) {
        return;
    }
    const CGFloat maxAlpha = _scrollview.verticalScroller.effectiveAppearance.it_isDark ? 0.5 : 0.75;
    switch (state) {
        case PTYScrollerStateLegacy:
            _searchResultsMinimap.alphaValue = maxAlpha;
            _marksMinimap.alphaValue = maxAlpha;
            [self updateMinimapFrameAnimated:YES];
            break;
        case PTYScrollerStateOverlayHidden: {
            [NSView it_animateWithDuration:5.0 / 60
                                animations:^{
                [[NSAnimationContext currentContext] setTimingFunction:[CAMediaTimingFunction functionWithName:@"easeOut"]];
                _searchResultsMinimap.animator.alphaValue = 0;
                _marksMinimap.animator.alphaValue = 0;
            }
                                completion:nil];
            break;
        }
        case PTYScrollerStateOverlayVisibleWide:
        case PTYScrollerStateOverlayVisibleNarrow: {
            _searchResultsMinimap.alphaValue = maxAlpha;
            _marksMinimap.alphaValue = maxAlpha;
            [self updateMinimapFrameAnimated:YES];
            break;
        }
    }
}

#pragma mark - iTermFindDriverDelegate

- (BOOL)canSearch {
    return [self.delegate canSearch];
}

- (void)resetFindCursor {
    [self.delegate resetFindCursor];
}

- (BOOL)findInProgress {
    return [self.delegate findInProgress];
}

- (BOOL)continueFind:(double *)progress range:(NSRange *)rangePtr {
    return [self.delegate continueFind:progress range:rangePtr];
}

- (BOOL)growSelectionLeft {
    return [self.delegate growSelectionLeft];
}

- (void)growSelectionRight {
    [self.delegate growSelectionRight];
}

- (NSString *)selectedText {
    return [self.delegate selectedText];
}

- (NSString *)unpaddedSelectedText {
    return [self.delegate unpaddedSelectedText];
}

- (void)copySelection {
    [self.delegate copySelection];
}

- (void)pasteString:(NSString *)string {
    [self.delegate pasteString:string];
}

- (void)findViewControllerMakeDocumentFirstResponder {
    [self.delegate findViewControllerMakeDocumentFirstResponder];
}

- (void)findViewControllerClearSearch {
    DLog(@"begin delegate=%@", self.delegate);
    [self.delegate findViewControllerClearSearch];
    self.delegate.sessionViewStatusBarViewController.temporaryLeftComponent = nil;
}

- (void)findString:(NSString *)aString
  forwardDirection:(BOOL)direction
              mode:(iTermFindMode)mode
        withOffset:(int)offset
scrollToFirstResult:(BOOL)scrollToFirstResult
             force:(BOOL)force
extendResultsAcrossSoftBoundaries:(BOOL)extendResultsAcrossSoftBoundaries {
    DLog(@"begin self=%@ aString=%@", self, aString);
    [self.delegate findString:aString
             forwardDirection:direction
                         mode:mode
                   withOffset:offset
          scrollToFirstResult:scrollToFirstResult
                        force:NO
  extendResultsAcrossSoftBoundaries:extendResultsAcrossSoftBoundaries];
}

- (BOOL)findDriverBottomUpValidateMenuItem:(NSMenuItem *)menuItem {
    return [self.delegate findDriverBottomUpValidateMenuItem:menuItem];
}

- (iTermSearchEngine *)findDriverSearchEngine {
    return [self.delegate findDriverSearchEngine];
}

- (void)findDriverBottomUpPerformFindPanelAction:(id)sender {
    [self.delegate findDriverBottomUpPerformFindPanelAction:sender];
}

- (void)findDriverFilterVisibilityDidChange:(BOOL)visible {
    [self.delegate findDriverFilterVisibilityDidChange:visible];
}

- (void)findDriverSetFilter:(NSString *)filter withSideEffects:(BOOL)withSideEffects {
    [self.delegate findDriverSetFilter:filter withSideEffects:withSideEffects];
}

- (void)findViewControllerVisibilityDidChange:(id<iTermFindViewController>)sender {
    [self.delegate findViewControllerVisibilityDidChange:sender];
}

- (void)findViewControllerDidCeaseToBeMandatory:(id<iTermFindViewController>)sender {
    [self.delegate findViewControllerDidCeaseToBeMandatory:sender];
}

- (NSInteger)findDriverCurrentIndex {
    return [self.delegate findDriverCurrentIndex];
}

- (NSInteger)findDriverNumberOfSearchResults {
    return [self.delegate findDriverNumberOfSearchResults];
}

- (BOOL)findDriverEnterInFindPanelPerformsForwardSearch {
    return [self.delegate findDriverEnterInFindPanelPerformsForwardSearch];
}

- (void)showUnobtrusiveMessage:(NSString *)message {
    [self showUnobtrusiveMessage:message duration:1];
}

- (void)showUnobtrusiveMessage:(NSString *)message duration:(NSTimeInterval)duration {
    if (_unobtrusiveMessage) {
        return;
    }
    _unobtrusiveMessage = [[iTermUnobtrusiveMessage alloc] initWithMessage:message];
    _unobtrusiveMessage.duration = duration;
    [self addSubviewBelowFindView:_unobtrusiveMessage];
    [_unobtrusiveMessage animateFromTopRightWithCompletion:^{
        [self->_unobtrusiveMessage removeFromSuperview];
        self->_unobtrusiveMessage = nil;
    }];
}

- (void)showUploadIndicatorWithFilename:(NSString *)filename onCancel:(void (^)(void))onCancel {
    if (_uploadIndicator) {
        return;
    }
    _uploadIndicator = [[iTermUploadIndicator alloc] initWithFilename:filename onCancel:onCancel];
    [_uploadIndicator animateInFromTopLeftIn:self];
}

- (void)hideUploadIndicator {
    if (!_uploadIndicator) {
        return;
    }
    iTermUploadIndicator *indicator = _uploadIndicator;
    _uploadIndicator = nil;
    [indicator animateOutWithCompletion:^{}];
}

#pragma mark - iTermGenericStatusBarContainer

- (NSColor *)genericStatusBarContainerBackgroundColor {
    return [self backgroundColorForDecorativeSubviews];
}

- (id<PaneFocusFollowsMousePane>)genericStatusBarContainerFocusFollowsMousePane {
    return self;
}

#pragma mark - SplitSelectionViewDelegate

- (void)didSelectDestinationSession:(PTYSession *)session half:(SplitSessionHalf)half {
    [[NSNotificationCenter defaultCenter] postNotificationName:SessionViewWasSelectedForInspectionNotification object:self];
}

#pragma mark - iTermSearchResultsMinimapViewDelegate

- (NSIndexSet *)searchResultsMinimapViewLocations:(iTermSearchResultsMinimapView *)view {
    return [self.searchResultsMinimapViewDelegate searchResultsMinimapViewLocations:view];
}

- (NSRange)searchResultsMinimapViewRangeOfVisibleLines:(iTermSearchResultsMinimapView *)view {
    return [self.searchResultsMinimapViewDelegate searchResultsMinimapViewRangeOfVisibleLines:view];
}

#pragma mark - iTermLegacyViewDelegate

- (void)legacyView:(iTermLegacyView *)legacyView drawRect:(NSRect)dirtyRect {
    [self.delegate legacyView:legacyView drawRect:dirtyRect];
}

// Returns a CGImage from the Metal offscreen texture. Caller must CGImageRelease.
- (CGImageRef)newCGImageFromMetalCapture {
    id<MTLTexture> texture = [_driver drawAndCaptureInView:_metalView];
    if (!texture) {
        return NULL;
    }
    NSUInteger width = texture.width;
    NSUInteger height = texture.height;
    NSUInteger bytesPerRow = width * 4;
    NSMutableData *storage = [NSMutableData dataWithLength:bytesPerRow * height];
    [texture getBytes:storage.mutableBytes
          bytesPerRow:bytesPerRow
           fromRegion:MTLRegionMake2D(0, 0, width, height)
          mipmapLevel:0];

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(
        storage.mutableBytes, width, height, 8, bytesPerRow, colorSpace,
        (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(colorSpace);
    if (!ctx) {
        return NULL;
    }
    CGImageRef cgImage = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return cgImage;
}

- (NSImage *)drawMetalFrameToImage {
    CGImageRef cgImage = [self newCGImageFromMetalCapture];
    if (!cgImage) {
        return nil;
    }
    NSImage *image = [[NSImage alloc] initWithCGImage:cgImage
                                                 size:NSMakeSize(CGImageGetWidth(cgImage) / 2.0,
                                                                 CGImageGetHeight(cgImage) / 2.0)];
    CGImageRelease(cgImage);
    return image;
}

#pragma mark - Session Note

- (void)showSessionNoteWithModel:(iTermSessionNoteModel *)model {
    [self ensureSessionNoteViewWithModel:model];
    // User-initiated: uncollapse and focus.
    if (model.isCollapsed) {
        _sessionNoteView.isCollapsed = NO;
    }
    [_sessionNoteView focus];
}

- (void)restoreSessionNoteWithModel:(iTermSessionNoteModel *)model {
    // Restore-only: preserve collapsed state, don't steal focus.
    [self ensureSessionNoteViewWithModel:model];
}

- (void)setSessionNoteCollapsed:(BOOL)collapsed {
    _sessionNoteView.isCollapsed = collapsed;
}

- (void)ensureSessionNoteViewWithModel:(iTermSessionNoteModel *)model {
    // Mirror visibility into the model so it can be saved in an arrangement. This is the one place a
    // note view gets created, and the hide paths below are the only places one gets destroyed.
    model.isVisible = YES;
    if (_sessionNoteView) {
        return;
    }
    NSRect noteFrame = model.noteFrame;
    if (NSIsEmptyRect(noteFrame)) {
        // Default to top-right, away from the prompt area.
        CGFloat w = 280, h = 180;
        CGFloat x = self.bounds.size.width - w - 20;
        CGFloat y = self.bounds.size.height - h - 20;
        noteFrame = NSMakeRect(MAX(20, x), MAX(20, y), w, h);
    }
    _sessionNoteView = [[iTermSessionNoteView alloc] initWithFrame:noteFrame model:model];
    _sessionNoteView.delegate = self;
    _lastSessionNoteBoundsSize = self.bounds.size;
    [self addSubviewBelowFindView:_sessionNoteView];

    NSFont *font = [self sessionNoteFont];
    if (font) {
        [_sessionNoteView updateFont:font];
    }
}

- (void)hideSessionNoteIfEmpty {
    if (_sessionNoteView && !_sessionNoteView.hasContent) {
        // This runs when the emptied note loses focus, which is already on its way to wherever
        // the user put it, so unlike -hideSessionNote it must not move focus.
        _sessionNoteView.model.isVisible = NO;
        [_sessionNoteView removeFromSuperview];
        _sessionNoteView = nil;
    }
}

- (void)hideSessionNote {
    if (!_sessionNoteView) {
        return;
    }
    _sessionNoteView.model.isVisible = NO;
    [_sessionNoteView syncModelFrame];

    // Removing the note while it has keyboard focus would leave the window with no first
    // responder, silently dropping keystrokes until the user clicks somewhere. Give focus back to
    // the terminal, as collapsing a focused note does.
    NSResponder *firstResponder = self.window.firstResponder;
    iTermSessionNoteView *noteView = _sessionNoteView;
    const BOOL noteHadFocus = ([firstResponder isKindOfClass:[NSView class]] &&
                               [(NSView *)firstResponder isDescendantOf:noteView]);
    // Clear the ivar first: removing a focused text view ends editing, which can call back into
    // -hideSessionNoteIfEmpty.
    _sessionNoteView = nil;
    [noteView removeFromSuperview];
    if (noteHadFocus) {
        DLog(@"Session note had keyboard focus when hidden; returning it to the session");
        [self.delegate sessionViewBecomeFirstResponder];
    }
}

- (BOOL)isSessionNoteVisible {
    return _sessionNoteView != nil;
}

- (void)updateSessionNoteFrame {
    if (!_sessionNoteView) {
        return;
    }
    NSRect noteFrame = _sessionNoteView.frame;
    NSRect bounds = self.bounds;
    // Shift the note's origin by however much the bounds grew or shrank so that
    // it keeps its distance from the top-right corner rather than the bottom-left.
    // This is a non-flipped view (bottom-left origin, y increases upward), so the
    // top-right corner is at (width, height): growing either dimension moves that
    // corner away from the origin, and we move the note by the same delta to follow it.
    const CGFloat dx = bounds.size.width - _lastSessionNoteBoundsSize.width;
    const CGFloat dy = bounds.size.height - _lastSessionNoteBoundsSize.height;
    const CGFloat shiftedX = noteFrame.origin.x + dx;
    const CGFloat shiftedY = noteFrame.origin.y + dy;
    _lastSessionNoteBoundsSize = bounds.size;

    CGFloat w = MIN(noteFrame.size.width, bounds.size.width);
    CGFloat h = MIN(noteFrame.size.height, bounds.size.height);
    CGFloat x = MAX(0, MIN(shiftedX, bounds.size.width - w));
    CGFloat y = MAX(0, MIN(shiftedY, bounds.size.height - h));
    NSRect clamped = NSMakeRect(x, y, w, h);
    if (!NSEqualRects(noteFrame, clamped)) {
        [_sessionNoteView setFrame:clamped];
    }
}

#pragma mark - iTermSessionNoteViewDelegate

- (void)sessionNoteViewTextDidChange:(iTermSessionNoteView *)view {
    // Model is updated by the view.
}

- (void)sessionNoteViewDidBecomeEmpty:(iTermSessionNoteView *)view {
    [self hideSessionNoteIfEmpty];
}

- (void)sessionNoteViewDidUpdateFrame:(iTermSessionNoteView *)view {
    // Model frame is updated by the view.
}

- (void)sessionNoteViewDidCollapseWithKeyboardFocus:(iTermSessionNoteView *)view {
    [self.delegate sessionViewBecomeFirstResponder];
}

- (NSFont *)sessionNoteFont {
    PTYSession *session = (PTYSession *)self.delegate;
    if ([session respondsToSelector:@selector(textview)]) {
        return session.textview.fontTable.asciiFont.font;
    }
    return [NSFont systemFontOfSize:[NSFont systemFontSize]];
}

@end
