//
//  PSMTabBarCell.m
//  PSMTabBarControl
//
//  Created by John Pannell on 10/13/05.
//  Copyright 2005 Positive Spin Media. All rights reserved.
//

#import "PSMTabBarCell.h"
#import "PSMTabBarControl.h"
#import "PSMTabStyle.h"
#import "PSMProgressIndicator.h"
#import "PSMTabDragAssistant.h"
#import "PSMTabGroupChipView.h"

extern void AppendPinnedDebugLogMessage(NSString *key, NSString *value, ...);

@interface PSMTabBarCell()<PSMProgressIndicatorDelegate>
- (NSView<PSMTabBarControlProtocol> *)psmTabControlView;
@end

static NSRect PSMConvertAccessibilityFrameToScreen(NSView *view, NSRect frame) {
    if (!NSIsEmptyRect(frame)) {
        NSWindow *window = view.window;
        if (window) {
            return [window convertRectToScreen:[view convertRect:frame toView:nil]];
        }
    }
    return NSZeroRect;
}

@interface PSMTabAccessibilityElementPrototype : NSAccessibilityElement
// Weak because assistive apps can keep an element after its tab closes and the cell is freed.
@property(nonatomic, weak) PSMTabBarCell *cell;
- (instancetype)initWithCell:(PSMTabBarCell *)cell role:(NSString *)role;
@end

@implementation PSMTabAccessibilityElementPrototype

- (instancetype)initWithCell:(PSMTabBarCell *)cell role:(NSString *)role {
    self = [super init];
    if (self) {
        self.accessibilityRole = role;
        self.cell = cell;
    }
    return self;
}

- (id)accessibilityHitTest:(NSPoint)point {
        for (id child in self.accessibilityChildren) {
        if (NSPointInRect(point, [child accessibilityFrame])) {
                return [child accessibilityHitTest:point];
        }
    }
    return self;
}

@end

@interface PSMTabAccessibilityElement : PSMTabAccessibilityElementPrototype<NSAccessibilityRadioButton>
@end

@implementation PSMTabAccessibilityElement

- (id)accessibilityParent {
    return self.cell.psmTabControlView;
}

- (id)accessibilityValue {
    return @(([self.cell tabState] & PSMTab_SelectedMask) == PSMTab_SelectedMask);
}

- (NSString *)accessibilityLabel {
    NSString *label = [self.cell stringValue];
    if ([label length] > 0) {
        return label;
    }
    return @"(Untitled Tab)";   // not localized as of now
}

- (NSRect)accessibilityFrame {
    PSMTabBarCell *cell = self.cell;
    return PSMConvertAccessibilityFrameToScreen(cell.psmTabControlView, cell.frame);
}

- (BOOL)accessibilityPerformPress {
    PSMTabBarCell *cell = self.cell;
    [cell.psmTabControlView tabClick:cell];
    return YES; // we don't actually know if -tabClick: succeeded, but for now, let's pretend it did
}

@end

@interface PSMTabCloseButtonAccessibilityElement : PSMTabAccessibilityElementPrototype<NSAccessibilityButton>
@end

@implementation PSMTabCloseButtonAccessibilityElement

- (id)accessibilityParent {
    return self.cell.element;
}

- (NSString *)accessibilityLabel {
    return @"Close Tab";        // not localized as of now
}

- (NSRect)accessibilityFrame {
    PSMTabBarCell *cell = self.cell;
    // The cell is nil once its tab closed. Its control view was then nil too, so no style was
    // asked and the conversion gave NSZeroRect. The style's parameter is nonnull.
    if (!cell) {
        return NSZeroRect;
    }
    NSView<PSMTabBarControlProtocol> *controlView = cell.psmTabControlView;
    return PSMConvertAccessibilityFrameToScreen(controlView, [[controlView style] closeButtonRectForTabCell:cell]);
}

- (BOOL)accessibilityPerformPress {
    PSMTabBarCell *cell = self.cell;
    [cell.psmTabControlView closeTabClick:cell button:0];
    return YES; // we don't actually know if -closeTabClick:button: succeeded, but for now, let's pretend it did
}

@end


// A timer that does not keep a strong reference to its target. The target
// should invoke -invalidate from its -dealloc method and release the timer to
// avoid getting called posthumously.
@interface PSMWeakTimer : NSObject
@property(nonatomic, weak) id target;
@property(nonatomic, assign) SEL selector;

- (instancetype)initWithTimeInterval:(NSTimeInterval)timeInterval
                              target:(id)target
                            selector:(SEL)selector
                             repeats:(BOOL)repeats;
- (void)invalidate;

@end

@implementation PSMWeakTimer {
    NSTimer *_timer;
    BOOL _repeats;
}

- (instancetype)initWithTimeInterval:(NSTimeInterval)timeInterval
                              target:(id)target
                            selector:(SEL)selector
                             repeats:(BOOL)repeats {
    self = [super init];
    if (self) {
        _target = target;
        _selector = selector;
        _repeats = repeats;
        _timer = [NSTimer scheduledTimerWithTimeInterval:timeInterval
                                                  target:self
                                                selector:@selector(timerDidFire:)
                                                userInfo:nil
                                                 repeats:repeats];
    }
    return self;
}

- (void)invalidate {
    [_timer invalidate];
    _timer = nil;
}

- (void)timerDidFire:(NSTimer *)timer {
    IMP imp = [_target methodForSelector:_selector];
    if (imp) {
        void (*func)(id, SEL, id) = (void *)imp;
        func(_target, _selector, timer);
    }
    if (!_repeats) {
        _timer = nil;
    }
}

@end

@implementation PSMTabBarCell  {
    NSSize _stringSize;
    PSMProgressIndicator *_indicator;
    NSTimeInterval _highlightChangeTime;
    PSMWeakTimer *_delayedStringValueTimer;  // For bug 3957
    BOOL _hasIcon;
    BOOL _highlighted;
    NSAccessibilityElement *_element;
    NSMutableArray<PSMCachedTitle *> *_titleCache;
    NSMutableArray<PSMCachedTitle *> *_subtitleCache;
    NSTrackingArea *_cellTrackingArea;
    NSTrackingArea *_closeButtonTrackingArea;
    // The views the tracking areas above were added to. Remembering these
    // avoids searching view.trackingAreas, which copies an array and made
    // relayout quadratic in the number of tabs.
    __weak NSView *_cellTrackingAreaView;
    __weak NSView *_closeButtonTrackingAreaView;
}

#pragma mark - Creation/Destruction

- (id)initWithControlView:(PSMTabBarControl *)controlView {
    self = [super init];
    if (self) {
        [self setControlView:controlView];
        _indicator = [[PSMProgressIndicator alloc] initWithFrame:NSMakeRect(0,
                                                                            0,
                                                                            kPSMTabBarIndicatorWidth,
                                                                            kPSMTabBarIndicatorWidth)];
        _indicator.delegate = self;
        [_indicator setAutoresizingMask:NSViewMinYMargin];
        _indicator.light = controlView.style.useLightControls;
        _hasCloseButton = YES;
        _modifierString = [@"" copy];
        _truncationStyle = NSLineBreakByTruncatingTail;
        [self setUpAccessibilityElement];
    }
    return self;
}

- (id)initPlaceholderWithFrame:(NSRect)frame
                      expanded:(BOOL)value
                 inControlView:(PSMTabBarControl *)controlView {
    self = [super init];
    if (self) {
        [self setControlView:controlView];
        _isPlaceholder = YES;
        if (!value) {
            if ([controlView orientation] == PSMTabBarHorizontalOrientation) {
                frame.size.width = 0;
            } else {
                frame.size.height = 0;
            }
        }
        [self setFrame:frame];
        _closeButtonOver = NO;
        _closeButtonPressed = NO;
        _indicator = nil;
        _hasCloseButton = YES;
        _count = 0;
        _tabColor = nil;
        _modifierString = [@"" copy];
        _truncationStyle = NSLineBreakByTruncatingTail;
        if (value) {
            [self setCurrentStep:(kPSMTabDragAnimationSteps - 1)];
        } else {
            [self setCurrentStep:0];
        }
        [self setUpAccessibilityElement];
    }
    return self;
}

- (void)dealloc {
    [_delayedStringValueTimer invalidate];
}

- (BOOL)isInTabGroup:(NSString *)groupID {
    if (groupID.length == 0) {
        return NO;
    }
    return [self.tabGroupIdentifier isEqualToString:groupID] ||
           [self.tabGroupParentIdentifier isEqualToString:groupID];
}

- (BOOL)continuesRunOfTabGroup:(NSString *)groupID {
    if (self.isTabGroupChip) {
        return groupID.length > 0 && [self.tabGroupParentIdentifier isEqualToString:groupID];
    }
    return [self isInTabGroup:groupID];
}

- (BOOL)isCollapsedByTabGroup:(NSString *)groupID {
    if (groupID.length > 0 && [self.tabGroupParentIdentifier isEqualToString:groupID]) {
        return self.isTabGroupParentCollapsed;
    }
    return self.isCollapsedHidden;
}

- (NSArray<NSString *> *)tabGroupPath {
    NSString *gid = self.tabGroupIdentifier;
    if (gid.length == 0) {
        return @[];
    }
    NSString *parent = self.tabGroupParentIdentifier;
    return parent.length > 0 ? @[ parent, gid ] : @[ gid ];
}

- (NSString *)description {
    id identifier = nil;
    if ([self.representedObject respondsToSelector:@selector(identifier)]) {
        identifier = [self.representedObject identifier];
    }
    return [NSString stringWithFormat:@"<%@: %p representedObject=%@ identifier=%@ objectCount=%@>",
            NSStringFromClass([self class]),
            self,
            self.representedObject,
            identifier,
            @(self.count)];
}

// we don't want this to be the first responder in the chain
- (BOOL)acceptsFirstResponder {
  return NO;
}

#pragma mark - Accessors

- (PSMCachedTitle *)cachedTitle {
    if (!_titleCache) {
        _titleCache = [[NSMutableArray alloc] init];
    }
    return [self cachedTitleUsingStorage:_titleCache
                                  inputs:[self cachedTitleInputs]];
}

- (PSMCachedTitle *)cachedSubtitle {
    PSMCachedTitleInputs *inputs = [self cachedSubtitleInputs];
    if (!inputs) {
        return nil;
    }
    if (!_subtitleCache) {
        _subtitleCache = [[NSMutableArray alloc] init];
    }
    return [self cachedTitleUsingStorage:_subtitleCache
                                  inputs:inputs];
}

- (PSMCachedTitle *)cachedTitleUsingStorage:(NSMutableArray<PSMCachedTitle *> *)cache
                                     inputs:(PSMCachedTitleInputs *)inputs {
    NSInteger index = [cache indexOfObjectPassingTest:^BOOL(PSMCachedTitle * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        return [obj.inputs isEqual:inputs];
    }];
    if (index != NSNotFound) {
        PSMCachedTitle *title = cache[index];
        if (index > 0) {
            [cache removeObjectAtIndex:index];
            [cache insertObject:title atIndex:0];
        }
        return title;
    }
    PSMCachedTitle *title = [[PSMCachedTitle alloc] initWith:inputs];
    [cache insertObject:title atIndex:0];
    while (cache.count > 2) {
        [cache removeLastObject];
    }
    return title;
}

- (BOOL)closeButtonVisible {
    return !_isCloseButtonSuppressed || [self highlightAmount] > 0;
}

- (NSView<PSMTabBarControlProtocol> *)psmTabControlView {
    return (NSView<PSMTabBarControlProtocol> *)[self controlView];
}

- (float)width {
    return _frame.size.width;
}

- (void)setStringValue:(NSString *)aString {
    // Always split a \n-bearing label into title + subtitleString. Styles
    // that don't support multi-line labels recompose them inline when
    // building cached title inputs, so the cell's state stays valid across
    // style/height changes (e.g., Compact → Minimal at runtime).
    const NSRange newlineRange = [aString rangeOfString:@"\n"];
    NSString *title = aString;
    NSString *subtitle = nil;
    if (newlineRange.location != NSNotFound) {
        title = [aString substringToIndex:newlineRange.location];
        subtitle = [aString substringFromIndex:NSMaxRange(newlineRange)];
    }
    // The label is bound to the tab's label, which programs that update their title often set
    // to the same value again. Nothing changes then, so don't schedule a redraw.
    //
    // Skipping -updateStringValue: leaves _stringSize as it was, which is fine: nothing reads
    // it except -encodeWithCoder: (-stringSize has no callers). Tab widths come from the
    // style's -desiredWidthOfTabCell:, which measures the title itself. PSMYosemiteTabStyle and
    // its subclasses remeasure whenever the attributed string differs, font included, and
    // PSMTahoeTabStyle uses -cachedTitle, keyed on font size and its other inputs. So a font,
    // style or height change never needs the label to be set again.
    //
    // Compare with the object value, not -stringValue, which is @"" for a cell that was never
    // set: the first empty label must still be applied.
    if ([title isEqual:[super objectValue]] &&
        (subtitle == self.subtitleString || [subtitle isEqualToString:self.subtitleString])) {
        return;
    }
    [self reallySetStringValue:title];
    [self setSubtitleString:subtitle];
}

- (void)reallySetStringValue:(NSString *)aString {
    // This redraws through -[PSMTabBarControl updateCellInside:].
    [super setStringValue:aString];

    if (!_delayedStringValueTimer) {
        static const NSTimeInterval kStringValueSettingDelay = 0.1;
        _delayedStringValueTimer =
                [[PSMWeakTimer alloc] initWithTimeInterval:kStringValueSettingDelay
                                                    target:self
                                                  selector:@selector(updateStringValue:)
                                                   repeats:NO];
    }
}

- (void)updateStringValue:(NSTimer *)timer {
    _delayedStringValueTimer = nil;
    _stringSize = [[self cachedTitle] size];
    // need to redisplay now - binding observation was too quick.
    [self contentsDidChange];
}

// Laying out and redrawing the whole bar is slow when there are many tabs, and programs that animate
// their titles make it frequent. Don't do it for a change that shows only within this cell.
- (void)contentsDidChange {
    NSView<PSMTabBarControlProtocol> *control = [self psmTabControlView];
    if ([control layoutDependsOnContentsOfCell:self]) {
        [control update:[control automaticallyAnimates]];
    } else {
        [control redrawCell:self];
    }
}

- (NSSize)stringSize {
    return _stringSize;
}

- (PSMCachedTitleInputs *)cachedTitleInputs {
    id<PSMTabBarControlProtocol> control = [self psmTabControlView];
    id <PSMTabStyle> tabStyle = [control style];
    return [tabStyle cachedTitleInputsForTabCell:self];
}

- (PSMCachedTitleInputs *)cachedSubtitleInputs {
    id<PSMTabBarControlProtocol> control = [self psmTabControlView];
    id <PSMTabStyle> tabStyle = [control style];
    return [tabStyle cachedSubtitleInputsForTabCell:self];
}

- (void)setProgress:(PSMProgress)progress {
    if (_progress == progress) {
        return;
    }
    _progress = progress;
    [self updateIndicatorsAndRedraw];
}

- (void)setIsProcessing:(BOOL)isProcessing {
    if (_isProcessing == isProcessing) {
        return;
    }
    _isProcessing = isProcessing;
    [self updateIndicatorsAndRedraw];
}

// The tab leaves room for a visible indicator when it draws, so showing or hiding the indicator must
// redraw it. Nothing else does when the tab's size stays the same, as in a vertical bar.
- (void)updateIndicatorsAndRedraw {
    const BOOL wasHidden = self.indicator.isHidden;
    [self updateIndicators];
    if (self.indicator.isHidden != wasHidden) {
        [self contentsDidChange];
    }
}

- (void)updateIndicators {
    NSView<PSMTabBarControlProtocol> *control = [self psmTabControlView];
    // -syncTabProgressBars would hide the indicator of a cell with a custom progress bar anyway.
    // Deciding here keeps a progress tick from showing it only to hide it again, which would lay out
    // the whole bar each time (see -updateIndicatorsAndRedraw).
    if (![control shouldShowActivityIndicators] || [control shouldShowCustomProgressBarForTabCell:self]) {
        self.indicator.hidden = YES;
        self.indicator.animate = NO;
        return;
    }
    PSMProgress effectiveProgress = _progress;
    if (self.state == NSControlStateValueOn) {
        // For the active tab, act as though progress is stopped so we just indicate the processing
        // state.
        effectiveProgress = PSMProgressStopped;
    }
    switch (effectiveProgress) {
        case PSMProgressStopped:
            // Fall back to older behavior where the indeterminate progress bar indicates whether
            // the tab is busy "processing".
            self.indicator.hidden = !_isProcessing;
            self.indicator.animate = _isProcessing;
            [self.indicator becomeIndeterminate];
            return;
        case PSMProgressIndeterminate:
            [self.indicator becomeIndeterminate];
            self.indicator.hidden = NO;
            self.indicator.animate = YES;
            return;
        case PSMProgressError:
            self.indicator.hidden = NO;
            [self.indicator becomeDeterminateWithFraction:1.0 status: PSMStatusError animated:NO];
            return;
        case PSMProgressPausedIndeterminate:
            self.indicator.hidden = NO;
            [self.indicator becomePausedIndeterminate];
            return;
        case PSMProgressSuccessBase:
        case PSMProgressWarningBase:
        case PSMProgressErrorBase:
            break;
    }
    NSInteger percentage = 0;
    PSMStatus status = PSMStatusError;
    if (effectiveProgress >= PSMProgressSuccessBase && effectiveProgress <= PSMProgressSuccessBase + 100) {
        percentage = effectiveProgress - PSMProgressSuccessBase;
        status = PSMStatusSuccess;
    } else if (effectiveProgress >= PSMProgressErrorBase && effectiveProgress <= PSMProgressErrorBase + 100) {
        percentage = effectiveProgress - PSMProgressErrorBase;
        status = PSMStatusError;
    } else if (effectiveProgress >= PSMProgressWarningBase && effectiveProgress <= PSMProgressWarningBase + 100) {
        percentage = effectiveProgress - PSMProgressWarningBase;
        status = PSMStatusWarning;
    } else {
        self.indicator.hidden = YES;
        self.indicator.animate = NO;
        return;
    }
    [self.indicator becomeDeterminateWithFraction:((double)percentage) / 100.0
                                           status:status
                                         animated:!self.indicator.indeterminate];
    self.indicator.hidden = NO;
}

- (PSMProgressIndicator *)indicator {
    return _indicator;
}

- (void)setHasIcon:(BOOL)value {
    _hasIcon = value;
    [self contentsDidChange]; // binding notice is too fast
}

- (BOOL)hasIcon {
    BOOL hasIndicator = [self indicator] && !self.indicator.isHidden;
    return _hasIcon && !hasIndicator;
}

- (void)setCount:(int)value {
    _count = value;
    [[self psmTabControlView] update:[[self psmTabControlView] automaticallyAnimates]]; // binding notice is too fast
}

- (void)setCurrentStep:(int)value {
    if (value < 0) {
        value = 0;
    }

    if (value > (kPSMTabDragAnimationSteps - 1)) {
        value = (kPSMTabDragAnimationSteps - 1);
    }

    _currentStep = value;
}

- (BOOL)hasCloseButton {
    if (self.frame.size.width > 85) {
        return _hasCloseButton;
    }
    id control = [self controlView];
    if (![control respondsToSelector:@selector(tabView)]) {
        // Shouldn't happen.
        return _hasCloseButton;
    }
    NSTabView *tabView = [control tabView];
    if (!tabView) {
        return _hasCloseButton;
    }
    if ([tabView selectedTabViewItem] == self.representedObject) {
        return _hasCloseButton;
    }
    return NO;
}

#pragma mark - Bindings

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    // the progress indicator, label, icon, or count has changed - redraw the control view
    [[self psmTabControlView] update:[[self psmTabControlView] automaticallyAnimates]];
}

#pragma mark - Component Attributes

- (NSRect)indicatorRectForFrame:(NSRect)cellFrame {
    return [[[self psmTabControlView] style] indicatorRectForTabCell:self];
}

- (NSRect)closeButtonRectForFrame:(NSRect)cellFrame {
    return [[[self psmTabControlView] style] closeButtonRectForTabCell:self];
}

- (float)minimumWidthOfCell {
    return [[[self psmTabControlView] style] minimumWidthOfTabCell:self];
}

- (float)desiredWidthOfCell {
    return [[[self psmTabControlView] style] desiredWidthOfTabCell:self];
}

- (BOOL)isHiddenByCollapse {
    return self.isCollapsedHidden && (NSWidth(self.frame) <= 0 || NSHeight(self.frame) <= 0);
}

#pragma mark - Drawing

- (void)drawWithFrame:(NSRect)cellFrame inView:(NSView *)controlView {
    if (_isPlaceholder){
        // Don't draw zero-size placeholders (they appear as thin vertical/horizontal lines)
        if (cellFrame.size.width <= 0 || cellFrame.size.height <= 0) {
            return;
        }
        [[NSColor colorWithCalibratedWhite:0 alpha:0.2] set];
        NSRectFillUsingOperation(cellFrame, NSCompositingOperationSourceAtop);
        return;
    }

    if (_isTabGroupChip) {
        PSMTabBarControl *bar = (PSMTabBarControl *)[self psmTabControlView];
        if ([bar.style respondsToSelector:@selector(usesExternalTabGroupDecoration)] &&
            [bar.style usesExternalTabGroupDecoration]) {
            // The style draws the whole group run's decoration (name capsule +
            // enclosing pill) in -drawTabBar:, so the chip cell draws nothing.
            return;
        }
        // Basic look: name/color from the control's tab-group data source.
        id<PSMTabGroup> group = [bar.tabGroupDataSource tabGroupWithIdentifier:self.tabGroupIdentifier];
        [PSMTabGroupChipView drawChipInFrame:cellFrame
                                        name:group ? group.name : @""
                                       color:group ? group.color : nil];
        return;
    }

    [[[self psmTabControlView] style] drawTabCell:self highlightAmount:[self highlightAmount]];
}

- (void)drawPostHocDecorationsOnSelectedCell:(PSMTabBarCell *)cell
                               tabBarControl:(PSMTabBarControl *)bar {
    [[[self psmTabControlView] style] drawPostHocDecorationsOnSelectedCell:cell
                                                             tabBarControl:bar];
}

- (CGFloat)highlightAmount {
    NSTimeInterval timeSinceChange = [NSDate timeIntervalSinceReferenceDate] - _highlightChangeTime;
    CGFloat amount = self.highlighted ? 1 : 0;
    if (timeSinceChange < [self highlightAnimationDuration]) {
        CGFloat alpha = timeSinceChange / [self highlightAnimationDuration];
        return amount * alpha + (1 - amount) * (1 - alpha);
    } else {
        return amount;
    }
}

#pragma mark Tracking

- (void)mouseEntered:(NSEvent *)theEvent {
    // check for which tag
    if (theEvent.trackingArea == _closeButtonTrackingArea) {
        _closeButtonOver = YES;
    }
    if (theEvent.trackingArea == _cellTrackingArea) {
        [self setHighlighted:YES];
        [[self psmTabControlView] setNeedsDisplay:NO];
    }

    // Tell the control we only need to redraw the affected tab.
    id<PSMTabStyle> style = [[self psmTabControlView] style];
    [[self psmTabControlView] setNeedsDisplayInRect:[style dirtyFrameForCell:self]];
}

- (void)mouseExited:(NSEvent *)theEvent {
    // check for which tag
    if (theEvent.trackingArea == _closeButtonTrackingArea) {
        _closeButtonOver = NO;
    }

    if (theEvent.trackingArea == _cellTrackingArea) {
        [self setHighlighted:NO];
        [[self psmTabControlView] setNeedsDisplay:NO];
    }

    // Tell the control we only need to redraw the affected tab.
    id<PSMTabStyle> style = [[self psmTabControlView] style];
    [[self psmTabControlView] setNeedsDisplayInRect:[style dirtyFrameForCell:self]];
}

- (void)removeCloseButtonTrackingRectFrom:(NSView *)view {
    [self removeTrackingArea:&_closeButtonTrackingArea
                     addedTo:&_closeButtonTrackingAreaView
                        from:view];
}

- (void)removeCellTrackingRectFrom:(NSView *)view {
    [self removeTrackingArea:&_cellTrackingArea
                     addedTo:&_cellTrackingAreaView
                        from:view];
}

- (void)removeTrackingArea:(NSTrackingArea * __strong *)areaPtr
                   addedTo:(NSView * __weak *)ownerPtr
                      from:(NSView *)view {
    NSTrackingArea *area = *areaPtr;
    if (!area) {
        return;
    }
    if (view == nil || *ownerPtr != view) {
        return;
    }
    @try {
        [view removeTrackingArea:area];
    } @catch (NSException *exception) {
    }
    *areaPtr = nil;
    *ownerPtr = nil;
}

- (void)setCellTrackingRect:(NSRect)rect
                   userData:(NSDictionary *)userData
               assumeInside:(BOOL)flag
                       view:(NSView *)view {
    const NSTrackingAreaOptions options = (NSTrackingMouseEnteredAndExited |
                                           NSTrackingActiveAlways |
                                           NSTrackingCursorUpdate);
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:rect
                                                        options:options
                                                          owner:self
                                                       userInfo:userData];
    [view addTrackingArea:area];
    _cellTrackingArea = area;
    _cellTrackingAreaView = view;
}

- (void)setCloseButtonTrackingRect:(NSRect)rect
                          userData:(NSDictionary *)userData
                      assumeInside:(BOOL)flag
                              view:(NSView *)view {
    const NSTrackingAreaOptions options = (NSTrackingMouseEnteredAndExited |
                                           NSTrackingActiveAlways |
                                           NSTrackingCursorUpdate);
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:rect
                                                        options:options
                                                          owner:self
                                                       userInfo:userData];
    [view addTrackingArea:area];
    _closeButtonTrackingArea = area;
    _closeButtonTrackingAreaView = view;
}

- (void)moveCloseButtonTrackingRectTo:(NSRect)rect
                               inView:(NSView *)view
                        mouseLocation:(NSPoint)mouseLocation {
    if (!_closeButtonTrackingArea || NSEqualRects(_closeButtonTrackingArea.rect, rect)) {
        return;
    }
    NSDictionary *userInfo = _closeButtonTrackingArea.userInfo;
    [self removeCloseButtonTrackingRectFrom:view];
    [self setCloseButtonTrackingRect:rect userData:userInfo assumeInside:NO view:view];
    const BOOL over = NSMouseInRect(mouseLocation, rect, view.isFlipped);
    if (over != self.closeButtonOver) {
        self.closeButtonOver = over;
    }
}

#pragma mark - Drag Support

- (NSImage *)dragImage {
    NSRect cellFrame =
        [[[self psmTabControlView] style] dragRectForTabCell:self
                                                 orientation:[[self psmTabControlView] orientation]];

    NSBitmapImageRep *rep;
    rep = [self.psmTabControlView bitmapImageRepForCachingDisplayInRect:cellFrame];
    [self.psmTabControlView cacheDisplayInRect:cellFrame toBitmapImageRep:rep];
    NSImage *image = [[NSImage alloc] initWithSize:[rep size]];
    [image addRepresentation:rep];
    NSImage *returnImage = [[NSImage alloc] initWithSize:[rep size]];
    [returnImage lockFocus];
    [[NSColor windowBackgroundColor] set];
    NSRectFill(NSMakeRect(0, 0, returnImage.size.width, returnImage.size.height));
    [image drawAtPoint:NSZeroPoint
              fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver
              fraction:1.0];
    [returnImage unlockFocus];
    if (![[self indicator] isHidden]) {
        // TODO: This image is missing!
        NSImage *piImage = [[NSImage alloc] initByReferencingFile:[[PSMTabBarControl bundle] pathForImageResource:@"pi"]];
        [returnImage lockFocus];
        NSPoint indicatorPoint = self.indicator.frame.origin;
        [piImage drawAtPoint:indicatorPoint
                    fromRect:NSZeroRect
                   operation:NSCompositingOperationSourceOver
                    fraction:1.0];
        [returnImage unlockFocus];
    }
    return returnImage;
}

#pragma mark - NSCoding

- (void)encodeWithCoder:(NSCoder *)aCoder {
    [super encodeWithCoder:aCoder];
    if ([aCoder allowsKeyedCoding]) {
        [aCoder encodeRect:_frame forKey:@"frame"];
        [aCoder encodeSize:_stringSize forKey:@"stringSize"];
        [aCoder encodeInt:_currentStep forKey:@"currentStep"];
        [aCoder encodeBool:_isPlaceholder forKey:@"isPlaceholder"];
        [aCoder encodeInt:_tabState forKey:@"tabState"];
        [aCoder encodeBool:_closeButtonOver forKey:@"closeButtonOver"];
        [aCoder encodeBool:_closeButtonPressed forKey:@"closeButtonPressed"];
        [aCoder encodeObject:_indicator forKey:@"indicator"];
        [aCoder encodeBool:_isInOverflowMenu forKey:@"isInOverflowMenu"];
        [aCoder encodeBool:_hasCloseButton forKey:@"hasCloseButton"];
        [aCoder encodeBool:_isCloseButtonSuppressed forKey:@"isCloseButtonSuppressed"];
        [aCoder encodeBool:_hasIcon forKey:@"hasIcon"];
        [aCoder encodeInt:_count forKey:@"count"];
    }
}

- (id)initWithCoder:(NSCoder *)aDecoder {
    self = [super initWithCoder:aDecoder];
    if (self) {
        if ([aDecoder allowsKeyedCoding]) {
            _frame = [aDecoder decodeRectForKey:@"frame"];
            NSLog(@"decoding cell");
            _stringSize = [aDecoder decodeSizeForKey:@"stringSize"];
            _currentStep = [aDecoder decodeIntForKey:@"currentStep"];
            _isPlaceholder = [aDecoder decodeBoolForKey:@"isPlaceholder"];
            _tabState = [aDecoder decodeIntForKey:@"tabState"];
            _closeButtonOver = [aDecoder decodeBoolForKey:@"closeButtonOver"];
            _closeButtonPressed = [aDecoder decodeBoolForKey:@"closeButtonPressed"];
            _indicator = [aDecoder decodeObjectForKey:@"indicator"];
            _isInOverflowMenu = [aDecoder decodeBoolForKey:@"isInOverflowMenu"];
            _hasCloseButton = [aDecoder decodeBoolForKey:@"hasCloseButton"];
            _isCloseButtonSuppressed = [aDecoder decodeBoolForKey:@"isCloseButtonSuppressed"];
            _hasIcon = [aDecoder decodeBoolForKey:@"hasIcon"];
            _count = [aDecoder decodeIntForKey:@"count"];
        }
    }
    return self;
}

#pragma mark - Accessibility

- (void)setUpAccessibilityElement {
    if (!_element) {
        _element = [[PSMTabAccessibilityElement alloc] initWithCell:self role:NSAccessibilityRadioButtonRole];
        if (_element) {
            PSMTabCloseButtonAccessibilityElement *closeButtonElement = [[PSMTabCloseButtonAccessibilityElement alloc] initWithCell:self role:NSAccessibilityButtonRole];
            if (closeButtonElement) {
                _element.accessibilityChildren = @[ closeButtonElement ];
            }
        }
    }
}

#pragma mark - iTerm2 Additions

- (void)updateForStyle {
    _indicator.light = [self psmTabControlView].style.useLightControls;
}

- (void)updateHighlight {
    if (self.isHighlighted) {
        NSPoint mouseLocationInScreenCoords = [NSEvent mouseLocation];
        NSRect rectInScreenCoords;
        rectInScreenCoords.origin = mouseLocationInScreenCoords;
        rectInScreenCoords.size = NSZeroSize;
        NSPoint mouseLocationInWindowCoords = [self.controlView.window convertRectFromScreen:rectInScreenCoords].origin;
        NSPoint mouseLocationInViewCoords = [self.controlView convertPoint:mouseLocationInWindowCoords
                                                                  fromView:nil];
        if (!NSPointInRect(mouseLocationInViewCoords, self.frame)) {
            self.highlighted = NO;
        }
    }
}

- (BOOL)isHighlighted {
    return _highlighted;
}

- (void)setHighlighted:(BOOL)highlighted {
    // Don't call -[super setHighlighted:] because it redraws the whole control.
    BOOL wasHighlighted = self.isHighlighted;
    _highlighted = highlighted;
    if (highlighted != wasHighlighted) {
        if ([self highlightAnimationDuration] > 0) {
            _highlightChangeTime = [NSDate timeIntervalSinceReferenceDate];
            [NSTimer scheduledTimerWithTimeInterval:1 / 60.0
                                             target:self
                                           selector:@selector(redrawHighlight:)
                                           userInfo:self.controlView
                                            repeats:YES];
        } else {
            [self.controlView setNeedsDisplayInRect:self.frame];
        }
    }
}

- (CGFloat)highlightAnimationDuration {
    if ([(PSMTabBarControl *)self.controlView orientation] == PSMTabBarHorizontalOrientation) {
        return 0.2;
    } else {
        return 0;
    }
}

- (void)redrawHighlight:(NSTimer *)timer {
    [self.controlView setNeedsDisplayInRect:self.frame];
    if ([NSDate timeIntervalSinceReferenceDate] - _highlightChangeTime > [self highlightAnimationDuration]) {
        [timer invalidate];
    }
}

#pragma mark - PSMProgressIndicatorDelegate

- (void)progressIndicatorNeedsUpdate {
    return [(PSMTabBarControl *)self.controlView progressIndicatorNeedsUpdate];
}

@end
