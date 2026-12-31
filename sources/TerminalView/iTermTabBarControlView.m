//
//  iTermTabBarControlView.m
//  iTerm
//
//  Created by George Nachman on 5/29/14.
//
//

#import "iTermTabBarControlView.h"

#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermPreferences.h"
#import "DebugLogging.h"
#import "NSObject+iTerm.h"
#import "NSView+iTerm.h"
#import "NSWindow+iTerm.h"
#import "PTYTab.h"
#import "SessionView.h"

@interface NSView (Private2)
- (NSRect)_opaqueRectForWindowMoveWhenInTitlebar;
@end

typedef NS_ENUM(NSInteger, iTermTabBarFlashState) {
    kFlashOff,
    kFlashHolding,  // Regular delay
    kFlashExtending,  // Staying on because cmd pressed
    kFlashFadingOut,
};

@interface iTermTabBarControlView ()
@property(nonatomic, assign) iTermTabBarFlashState flashState;
@end

@implementation iTermTabBarControlView {
    iTermDelayedPerform *_flashDelayedPerform;  // weak
    BOOL _useTahoeStyleTabs;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        [self setTabsHaveCloseButtons:[iTermPreferences boolForKey:kPreferenceKeyTabsHaveCloseButton]];
        self.minimumTabDragDistance = [iTermAdvancedSettingsModel minimumTabDragDistance];
        // This used to depend on job but it's too difficult to do now that different sessions might
        // have different title formats.
        self.ignoreTrailingParentheticalsForSmartTruncation = YES;
        _useTahoeStyleTabs = [iTermAdvancedSettingsModel useTahoeStyleTabs];
        if (@available(macOS 26, *)) {
            if (![iTermAdvancedSettingsModel useSequoiaStyleTabs]) {
                self.height =  PSMTahoeTabStyle.horizontalTabBarHeight;
            } else {
                self.height = [iTermAdvancedSettingsModel defaultTabBarHeight];
            }
        } else {
            self.height = [iTermAdvancedSettingsModel defaultTabBarHeight];
        }
        self.showAddTabButton = ![iTermAdvancedSettingsModel removeAddTabButton];
        self.selectsTabsOnMouseDown = [iTermAdvancedSettingsModel selectsTabsOnMouseDown];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(advancedSettingsDidChange:)
                                                     name:iTermAdvancedSettingsDidChange
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [super dealloc];
}

- (void)setCmdPressed:(BOOL)cmdPressed {
    if (cmdPressed == _cmdPressed) {
        return;
    }
    _cmdPressed = cmdPressed;
    DLog(@"Set cmdPressed=%d", (int)cmdPressed);
    switch (self.flashState) {
        case kFlashOff:
            break;

        case kFlashHolding:
            break;

        case kFlashExtending:
            if (!cmdPressed) {
                [self setFlashing:NO];
            }
            break;

        case kFlashFadingOut:
            break;
    }
}

- (BOOL)flashing {
    return self.flashState != kFlashOff;
}

- (void)cancelFadeOut {
    // Cancel fade out so a new timer can be started below, in case we were already holding or
    // fading in.
    DLog(@"Cancel fade out %@", _flashDelayedPerform);
    _flashDelayedPerform.canceled = YES;
    _flashDelayedPerform = nil;
}

- (void)setAlphaValue:(CGFloat)alphaValue animated:(BOOL)animated {
    DLog(@"setAlphaValue:%@ animated:%@ (was %@) for %@\n%@",
         @(alphaValue),
         @(animated),
         @(self.alphaValue),
         self,
         [NSThread callStackSymbols]);
    if ([self.superview conformsToProtocol:@protocol(iTermTabBarControlViewContainer)]) {
        if (animated) {
            self.superview.animator.alphaValue = alphaValue;
        } else {
            self.superview.alphaValue = alphaValue;
        }
        [super setAlphaValue:1.0];
    } else {
        if (animated) {
            NSView *animator = self.animator;
            animator.alphaValue = alphaValue;
        } else {
            [self setAlphaValue:alphaValue];
        }
    }
}

- (void)setHidden:(BOOL)hidden {
    DLog(@"setHidden:%@ (was %@) for %@\n%@",
         @(hidden),
         @(self.isHidden),
         self,
         [NSThread callStackSymbols]);
    if (!hidden || [self.itermTabBarDelegate iTermTabBarShouldHideBacking]) {
        if ([self.superview conformsToProtocol:@protocol(iTermTabBarControlViewContainer)]) {
            id<iTermTabBarControlViewContainer> container = (id<iTermTabBarControlViewContainer>)self.superview;
            [container tabBarControlViewWillHide:hidden];
        }
    }
    [super setHidden:hidden];
}

- (void)setFrame:(NSRect)frame {
    DLog(@"setFrame:%@ (was %@) for %@\n%@",
         NSStringFromRect(frame),
         NSStringFromRect(self.frame),
         self,
         [NSThread callStackSymbols]);
    [super setFrame:frame];
}

- (void)fadeIn {
    DLog(@"fade in");
    self.flashState = kFlashHolding;
    [_itermTabBarDelegate iTermTabBarWillBeginFlash];
    [self setAlphaValue:1.0 animated:NO];
}

- (void)scheduleFadeOutAfterDelay {
    DLog(@"schedule fade out after delay");
    // Schedule a fade out. This can be canceled.
    [self retain];
    __block BOOL aborted = NO;
    _flashDelayedPerform = [NSView animateWithDuration:[iTermAdvancedSettingsModel tabFlashAnimationDuration]
                                                 delay:[iTermAdvancedSettingsModel tabAutoShowHoldTime]
                                            animations:^{
                                                if (!_cmdPressed) {
                                                    DLog(@"delayed fade out running");
                                                    self.flashState = kFlashFadingOut;
                                                    [self setAlphaValue:0 animated:YES];
                                                } else {
                                                    DLog(@"delayed fade out aborted; extending");
                                                    self.flashState = kFlashExtending;
                                                    aborted = YES;
                                                }
                                            }
                                            completion:^(BOOL finished) {
                                                if (!aborted) {
                                                    DLog(@"delayed fade out completed");
                                                    if (finished && self.flashState == kFlashFadingOut) {
                                                        self.flashState = kFlashOff;
                                                        [_itermTabBarDelegate iTermTabBarDidFinishFlash];
                                                    }
                                                }
                                                if (_flashDelayedPerform.completed) {
                                                    _flashDelayedPerform = nil;
                                                }
                                                [self release];
                                            }];
    DLog(@"Schedule dp %@", _flashDelayedPerform);
}

- (void)stopFlashInstantly {
    DLog(@"stop flashing instantly");
    // Quickly stop flash.
    [self setAlphaValue:1.0 animated:NO];
    self.flashState = kFlashOff;
    _flashDelayedPerform.canceled = YES;
    _flashDelayedPerform = nil;
    [_itermTabBarDelegate iTermTabBarDidFinishFlash];
}

- (void)fadeOut {
    DLog(@"fade out");
    // If there is a delayed perform to fade out, cancel that so we don't try to fade out twice.
    _flashDelayedPerform.canceled = YES;
    _flashDelayedPerform = nil;

    [self retain];
    [NSView it_animateWithDuration:[iTermAdvancedSettingsModel tabFlashAnimationDuration]
                        animations:^{
                         self.flashState = kFlashFadingOut;
                         [self setAlphaValue:0 animated:YES];
                     }
                        completion:^(BOOL finished) {
                         if (finished && self.flashState == kFlashFadingOut) {
                             self.flashState = kFlashOff;
                             [_itermTabBarDelegate iTermTabBarDidFinishFlash];
                         }
                         [self release];
                     }];
}

- (void)setFlashing:(BOOL)flashing {
    flashing &= [_itermTabBarDelegate iTermTabBarShouldFlashAutomatically];
    DLog(@"Set flashing to %d", (int)flashing);
    if (flashing) {
        switch (self.flashState) {
            case kFlashOff:
            case kFlashFadingOut:
                [self fadeIn];
                [self cancelFadeOut];
                [self scheduleFadeOutAfterDelay];
                break;

            case kFlashHolding:
                // Restart the timer.
                [self cancelFadeOut];
                [self scheduleFadeOutAfterDelay];
                break;

            case kFlashExtending:
                break;
        }
    } else {
        switch (self.flashState) {
            case kFlashOff:
                break;

            case kFlashHolding:
            case kFlashExtending:
                [self fadeOut];
                break;

            case kFlashFadingOut:
                [self stopFlashInstantly];
                break;
        }
    }
}

- (void)updateFlashing {
    if ([self flashing] &&
        ![_itermTabBarDelegate iTermTabBarShouldFlashAutomatically]) {
        [self setFlashing:NO];
    }
}

- (void)setOrientation:(PSMTabBarOrientation)orientation {
    [super setOrientation:orientation];
    if (@available(macOS 26, *)) {
        self.style.orientation = self.orientation;
        CGFloat tabBarHeight = self.style.tabBarHeight;
        if (tabBarHeight <= 0) {
            tabBarHeight = [self.delegate tabViewDesiredTabBarHeight:self.tabView];
        }
        self.height = MAX(tabBarHeight, [self richContentHeightFloor]);
    }
    self.showAddTabButton = ![iTermAdvancedSettingsModel removeAddTabButton] && (orientation == PSMTabBarHorizontalOrientation);
}

// On macOS 26 the style dictates the bar's height in some configurations, and
// it is reapplied whenever the bar's location is set (every layout). Rich tab
// content may need it taller; the window's desired height accounts for that,
// including the insets, so it is the floor. 0 when rich content is off.
- (CGFloat)richContentHeightFloor {
    const CGFloat cellHeight = [self.itermTabBarDelegate iTermTabBarMinimumRichContentTabHeightForStyle:self.style];
    if (cellHeight <= 0) {
        return 0;
    }
    if (self.orientation == PSMTabBarVerticalOrientation) {
        // A row only needs room for the lines. The window's desired height
        // also folds in the horizontal bar's height, which a row doesn't need.
        return cellHeight;
    }
    return [self.delegate tabViewDesiredTabBarHeight:self.tabView];
}

- (void)updateHeightWithDefault:(CGFloat)defaultHeight {
    if (@available(macOS 26, *)) {
        if (self.orientation == PSMTabBarVerticalOrientation) {
            self.style.orientation = self.orientation;
            const CGFloat styleHeight = self.style.tabBarHeight;
            if (styleHeight > 0) {
                self.height = MAX(styleHeight, [self richContentHeightFloor]);
                return;
            }
        }
    }
    self.height = defaultHeight;
}

#pragma mark - Private

- (BOOL)cellAllowsTabProgressBar:(PSMTabBarCell *)cell {
    NSTabViewItem *item = (NSTabViewItem *)cell.representedObject;
    PTYTab *tab = item.identifier;
    if (![tab isKindOfClass:[PTYTab class]]) {
        return YES;
    }
    return tab.activeSession.view.enableProgressBars;
}

- (BOOL)cellShouldShowTabProgressBar:(PSMTabBarCell *)cell {
    // Not drawn in the bar (scrolled into the overflow menu OR hidden inside a
    // collapsed group) means there is nowhere to put the in-bar progress bar; the
    // inline (in-session) fallback covers those. Gating only on isInOverflowMenu
    // used to leave a horizontal collapsed member (zero frame, isInOverflowMenu==NO)
    // returning YES, instantiating a phantom zero-size progress view.
    if (self.tabView.numberOfTabViewItems <= 1 ||
        cell.isPlaceholder ||
        ![self cellIsDrawnInBar:cell] ||
        ![self cellAllowsTabProgressBar:cell]) {
        return NO;
    }
    return VT100ScreenProgressIsVisible((VT100ScreenProgress)cell.progress);
}

- (NSString *)tabProgressBarColorSchemeForCell:(PSMTabBarCell *)cell {
    NSTabViewItem *item = (NSTabViewItem *)cell.representedObject;
    PTYTab *tab = item.identifier;
    if (![tab isKindOfClass:[PTYTab class]]) {
        return iTermProgressBarColorSchemeDefault;
    }
    return tab.activeSession.view.progressBarColorScheme ?: iTermProgressBarColorSchemeDefault;
}

- (BOOL)shouldShowCustomProgressBarForTabCell:(PSMTabBarCell *)cell {
    return [self cellShouldShowTabProgressBar:cell];
}

- (NSView *)customProgressBarViewForTabCell:(PSMTabBarCell *)cell {
    iTermProgressBarView *progressBar = [[[iTermProgressBarView alloc] init] autorelease];
    progressBar.heightValue = PSMTabBarProgressBarHeight;
    return progressBar;
}

- (void)configureCustomProgressBarView:(NSView *)view forTabCell:(PSMTabBarCell *)cell {
    iTermProgressBarView *progressBar = (iTermProgressBarView *)view;
    // The gradient fills the view's full height before the clip-path mask is
    // applied. For the flush bar styles the view is the solid band plus the
    // fade below it; for the Tahoe ring it's the outset pill height, so the gradient
    // fills the ring before the mask carves out its center.
    progressBar.heightValue = MAX(PSMTabBarProgressBarHeight, NSHeight(view.frame));
    const BOOL clipped = [self.style respondsToSelector:@selector(progressBarClipPathForTabCell:)];
    progressBar.transparent = clipped;
    // A flat bar is taller than its solid band; the rest fades into the tab.
    progressBar.fadeLength = clipped ? 0 : MAX(0, NSHeight(view.frame) - PSMTabBarProgressBarHeight);
    progressBar.darkMode = self.style.useLightControls;
    progressBar.colorScheme = [self tabProgressBarColorSchemeForCell:cell];
    progressBar.state = (VT100ScreenProgress)cell.progress;
}

- (void)syncTabProgressBars {
    [super syncTabProgressBars];
    if ([_itermTabBarDelegate respondsToSelector:@selector(iTermTabBarDidUpdateProgressBars)]) {
        [_itermTabBarDelegate iTermTabBarDidUpdateProgressBars];
    }
}

- (void)advancedSettingsDidChange:(NSNotification *)notification {
    if (@available(macOS 27, *)) {
        const BOOL useTahoeStyleTabs = [iTermAdvancedSettingsModel useTahoeStyleTabs];
        if (_useTahoeStyleTabs != useTahoeStyleTabs) {
            _useTahoeStyleTabs = useTahoeStyleTabs;
            if ([self.style isKindOfClass:[PSMTahoeTabStyle class]]) {
                // The style object stays the same, but the cell margins and the
                // vertical search field’s alignment both need to be laid out again.
                [self setStyle:self.style];
            }
        }
    }
    [self syncTabProgressBars];
}

- (void)setFlashState:(iTermTabBarFlashState)flashState {
    NSArray *names = @[ @"Off", @"FadeIn", @"Holding", @"Extending", @"FadeOut" ];
    DLog(@"%@ -> %@ from\n%@", names[self.flashState], names[flashState], [NSThread callStackSymbols]);
    _flashState = flashState;
}

#pragma mark - Window Dragging

- (BOOL)mouseDownCanMoveWindow {
    return [self.itermTabBarDelegate iTermTabBarCanDragWindow] ? NO : [super mouseDownCanMoveWindow];
}

- (NSRect)_opaqueRectForWindowMoveWhenInTitlebar {
    return [self.itermTabBarDelegate iTermTabBarCanDragWindow] ? self.bounds : [super _opaqueRectForWindowMoveWhenInTitlebar];
}

- (void)mouseDown:(NSEvent *)event {
    if (![self.itermTabBarDelegate iTermTabBarCanDragWindow]) {
        [super mouseDown:event];
        return;
    }

    NSView *superview = [self superview];
    NSPoint hitLocation = [[superview superview] convertPoint:[event locationInWindow]
                                                     fromView:nil];
    NSView *hitView = [superview hitTest:hitLocation];

    NSPoint pointInView = [self convertPoint:event.locationInWindow fromView:nil];
    const BOOL handleDrag = ([self.itermTabBarDelegate iTermTabBarCanDragWindow] &&
                             ![self wantsMouseDownAtPoint:pointInView] &&
                             hitView == self &&
                             ![self.itermTabBarDelegate iTermTabBarWindowIsFullScreen]);
    if (handleDrag) {
        [self.window orderFrontRegardless];
        [self.window performWindowDragWithEvent:event];
        return;
    }
    
    [super mouseDown:event];
}

- (BOOL)clickedInCell:(NSEvent *)event {
    const NSPoint clickPoint = [self convertPoint:event.locationInWindow
                                         fromView:nil];
    NSRect cellFrame;
    PSMTabBarCell *const cell = [self cellForPoint:clickPoint
                                         cellFrame:&cellFrame];
    return cell != nil;
}

- (void)mouseUp:(NSEvent *)event {
    if (event.clickCount == 2 &&
        [self.itermTabBarDelegate iTermTabBarCanDragWindow] &&
        ![self clickedInCell:event]) {
        // The double-click is handled here rather than by hit-testing the
        // decorations painted over the strip to the tab bar's owner: taking a
        // mouse-down away from this view also takes it out of -mouseDown:
        // above, which is the only thing that drags a compact window by its
        // title bar.
        if ([self.itermTabBarDelegate respondsToSelector:@selector(iTermTabBarDoubleClickAtPointInWindow:)] &&
            [self.itermTabBarDelegate iTermTabBarDoubleClickAtPointInWindow:event.locationInWindow]) {
            return;
        }
        [self.window it_titleBarDoubleClick];
        return;
    }
    [super mouseUp:event];
}

@end
