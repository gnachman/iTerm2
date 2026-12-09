//
//  SplitSelectionView.m
//  iTerm2
//
//  Created by George Nachman on 8/26/11.
//

#import "SplitSelectionView.h"
#import "iTermAdvancedSettingsModel.h"
#import "NSColor+iTerm.h"
#import "iTerm2SharedARC-Swift.h"

static CGFloat SplitHalfDistanceFromEdge(SplitSessionHalf half, NSSize size, NSPoint point) {
    switch (half) {
        case kWestHalf:
            return point.x;
        case kEastHalf:
            return size.width - point.x;
        case kSouthHalf:
            return point.y;
        case kNorthHalf:
            return size.height - point.y;
        case kNoHalf:
        case kFullPane:
            return INFINITY;
    }
    return INFINITY;
}

@interface SplitSelectionView ()

- (void)_createTrackingArea;

@end

@implementation SplitSelectionView {
    SplitSessionHalf half_;
    NSTrackingArea *trackingArea_;
    id<SplitSelectionViewDelegate> delegate_;  // weak
    __weak PTYSession *session_;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        half_ = kNoHalf;
        _mode = SplitSelectionViewModeTargetMove;
        [self setAlphaValue:0.9];
    }
    return self;
}

- (instancetype)initWithMode:(SplitSelectionViewMode)mode
                   withFrame:(NSRect)frame
                     session:(PTYSession *)session
                    delegate:(id<SplitSelectionViewDelegate>)delegate {
    self = [self initWithFrame:frame];
    if (self) {
        _mode = mode;
        session_ = session;
        delegate_ = delegate;
        [self _createTrackingArea];
    }
    return self;
}

- (void)_createTrackingArea
{
    NSRect frame = self.frame;
    trackingArea_ = [[NSTrackingArea alloc] initWithRect:NSMakeRect(0, 0, frame.size.width, frame.size.height)
                                                 options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveInActiveApp
                                                  owner:self
                                                   userInfo:nil];
    [self addTrackingArea:trackingArea_];
}

- (void)setFrameSize:(NSSize)newSize
{
    [super setFrameSize:newSize];
    if (trackingArea_) {
        [self removeTrackingArea:trackingArea_];
        trackingArea_ = nil;
        [self _createTrackingArea];
    }
}

- (void)_showMessage:(NSString *)message inRect:(NSRect)frame
{
    [[NSColor whiteColor] set];
    NSMutableParagraphStyle *pStyle = [[NSMutableParagraphStyle alloc] init];
    [pStyle setParagraphStyle:[NSParagraphStyle defaultParagraphStyle]];
    [pStyle setAlignment:NSTextAlignmentCenter];

    CGFloat fontSize = 25;
    NSMutableAttributedString* attributedString;
    NSRect rect;
    do {
        fontSize--;
        NSDictionary* attrs =
            [NSDictionary dictionaryWithObjectsAndKeys:
                [NSFont systemFontOfSize:fontSize], NSFontAttributeName,
                [NSColor whiteColor], NSForegroundColorAttributeName,
                pStyle, NSParagraphStyleAttributeName,
                nil];
        attributedString = [[NSMutableAttributedString alloc] initWithString:message
                                                                  attributes:attrs];
        rect = NSMakeRect(frame.origin.x,
                          frame.origin.y + frame.size.height * 2.0 / 3.0,
                          frame.size.width,
                          attributedString.size.height);
        if (fontSize < 8) {
            break;
        }
    } while ([attributedString size].width > frame.size.width ||
             [attributedString size].height > frame.size.height ||
             rect.size.height + rect.origin.y > frame.origin.y + frame.size.height);


    NSShadow *theShadow = [[NSShadow  alloc] init];
    [theShadow setShadowOffset:NSMakeSize(0, 0)];
    [theShadow setShadowBlurRadius:4.0];
    [theShadow setShadowColor:[NSColor blackColor]];
    [theShadow set];
    [attributedString drawWithRect:rect
                           options:0];
}

- (void)drawRect:(NSRect)dirtyRect {
    dirtyRect = NSIntersectionRect(dirtyRect, self.bounds);
    switch (_mode) {
        case SplitSelectionViewModeSourceMove:
            [self drawSourceWithMessage:NSLocalizedStringWithDefaultValue(@"SplitSelection.SelectDestination", nil, [NSBundle mainBundle], @"Select a destination pane", @"Drawn over a split pane while the user is moving it; they must click where it should go") rect:dirtyRect];
            return;
        case SplitSelectionViewModeSourceSwap:
            [self drawSourceWithMessage:NSLocalizedStringWithDefaultValue(@"SplitSelection.SelectSwap", nil, [NSBundle mainBundle], @"Select pane to swap with", @"Drawn over a split pane while the user is swapping it with another pane") rect:dirtyRect];
            return;
        case SplitSelectionViewModeTargetMove:
            [self drawTargetWithMessage:NSLocalizedStringWithDefaultValue(@"SplitSelection.ClickToMove", nil, [NSBundle mainBundle], @"Click to move source pane to this split", @"Drawn over a split pane while the user is moving another pane; clicking drops it here")];
            return;
        case SplitSelectionViewModeTargetSwap:
            [self drawTargetWithMessage:NSLocalizedStringWithDefaultValue(@"SplitSelection.ClickToSwap", nil, [NSBundle mainBundle], @"Click to swap source pane with this one", @"Drawn over a split pane while the user is swapping another pane with this one")];
            return;
        case SplitSelectionViewModeInspect:
            [self drawInspectWithMessage:NSLocalizedStringWithDefaultValue(@"SplitSelection.ClickToInspect", nil, [NSBundle mainBundle], @"Click to inspect", @"Drawn over a split pane while the user is choosing a pane to inspect") rect:dirtyRect];
            return;
        case SplitSelectionViewModeSelect:
            [self drawInspectWithMessage:NSLocalizedStringWithDefaultValue(@"SplitSelection.ClickToSelect", nil, [NSBundle mainBundle], @"Click to select", @"Drawn over a split pane while the user is choosing a pane") rect:dirtyRect];
            return;
    }
}

- (void)drawSourceWithMessage:(NSString *)message rect:(NSRect)dirtyRect {
    NSString *hexColor = [iTermAdvancedSettingsModel splitPaneSourceFillColor];
    NSColor *color = [NSColor colorFromHexString:hexColor];
    [color ?: [NSColor colorWithCalibratedRed:0 green:0.5 blue:0 alpha:1] set];
    NSRectFill(dirtyRect);
    
    NSRect highlightRect = self.frame;
    hexColor = [iTermAdvancedSettingsModel splitPaneSourceBorderColor];
    color = [NSColor colorFromHexString:hexColor];
    [color ?: [NSColor whiteColor] set];
    NSFrameRect(highlightRect);
    
    highlightRect = NSInsetRect(highlightRect, 1, 1);
    hexColor = [iTermAdvancedSettingsModel splitPaneSourceInnerBorderColor];
    color = [NSColor colorFromHexString:hexColor];
    [color ?: [NSColor blackColor] set];
    NSFrameRect(highlightRect);
    
    [self _showMessage:message inRect:self.frame];
}

- (void)drawTargetWithMessage:(NSString *)theMessage {
    NSRect highlightRect;
    NSRect clearRect;
    NSRect rect = [self frame];
    switch (half_) {
        case kNoHalf:
            highlightRect = NSZeroRect;
            clearRect = rect;
            break;

        case kSouthHalf:
            NSDivideRect([self frame], &highlightRect, &clearRect, rect.size.height / 2, NSMinYEdge);
            break;

        case kNorthHalf:
            NSDivideRect([self frame], &highlightRect, &clearRect, rect.size.height / 2, NSMaxYEdge);
            break;

        case kWestHalf:
            NSDivideRect([self frame], &highlightRect, &clearRect, rect.size.width / 2, NSMinXEdge);
            break;

        case kEastHalf:
            NSDivideRect([self frame], &highlightRect, &clearRect, rect.size.width / 2, NSMaxXEdge);
            break;

        case kFullPane:
            highlightRect = [self frame];
            clearRect = NSZeroRect;
            break;
    }

    NSString *hexColor = [iTermAdvancedSettingsModel splitPaneTargetDropFillColor];
    NSColor *color = [NSColor colorFromHexString:hexColor];
    [color ?: [NSColor colorWithCalibratedRed:0.5 green:0 blue:0 alpha:1] set];
    NSRectFill(highlightRect);

    hexColor = [iTermAdvancedSettingsModel splitPaneTargetDropBorderColor];
    color = [NSColor colorFromHexString:hexColor];
    [color ?: [NSColor whiteColor] set];
    NSFrameRect(highlightRect);

    highlightRect = NSInsetRect(highlightRect, 1, 1);
    hexColor = [iTermAdvancedSettingsModel splitPaneTargetDropInnerBorderColor];
    color = [NSColor colorFromHexString:hexColor];
    [color ?: [NSColor blackColor] set];
    NSFrameRect(highlightRect);

    if (delegate_ && half_ != kNoHalf) {
        [self _showMessage:theMessage inRect:highlightRect];
    }
}

- (void)drawInspectWithMessage:(NSString *)message rect:(NSRect)dirtyRect {
    [[NSColor colorWithCalibratedRed:0 green:0.5 blue:0.25 alpha:1] set];
    NSRectFill(dirtyRect);
    [self _showMessage:message inRect:self.frame];
}


- (void)mouseDown:(NSEvent *)theEvent
{
    if (delegate_) {
        [delegate_ didSelectDestinationSession:session_ half:half_];
    }
}

- (void)mouseEntered:(NSEvent *)theEvent
{
    [self mouseMoved:theEvent];
}

- (void)mouseExited:(NSEvent *)theEvent
{
    half_ = kNoHalf;
    [self setNeedsDisplay:YES];
}

- (void)mouseMoved:(NSEvent *)theEvent
{
    NSPoint locationInWindow = [theEvent locationInWindow];
    if ([self locationIsCoveredByFloatingPane:locationInWindow]) {
        // Tracking areas are not occlusion-aware: a pane under a floating pane gets entered and
        // moved events while the pointer is over the float, which is the target there.
        if (half_ != kNoHalf) {
            half_ = kNoHalf;
            [self setNeedsDisplay:YES];
        }
        return;
    }
    NSPoint point = [self convertPoint:locationInWindow fromView:nil];
    [self updateAtPoint:point];
}

// Whether a click at the window location would go to a floating pane other than the one this
// picker is in, if any.
- (BOOL)locationIsCoveredByFloatingPane:(NSPoint)locationInWindow {
    NSView *contentView = self.window.contentView;
    if (!contentView) {
        return NO;
    }
    NSView *hit = [contentView hitTest:[contentView.superview convertPoint:locationInWindow fromView:nil]];
    for (NSView *view = hit; view; view = view.superview) {
        if ([view isKindOfClass:[iTermFloatingPaneView class]]) {
            return ![self isDescendantOf:view];
        }
    }
    return NO;
}

- (void)updateAtPoint:(NSPoint)point
{
    switch (_mode) {
        case SplitSelectionViewModeTargetSwap:
        case SplitSelectionViewModeSourceSwap:
        case SplitSelectionViewModeInspect:
        case SplitSelectionViewModeSelect:
            half_ = kFullPane;
            [self setNeedsDisplay:YES];
            return;

        case SplitSelectionViewModeTargetMove:
        case SplitSelectionViewModeSourceMove:
            break;
    }
    SplitSessionHalf possibilities[4];
    CGFloat scores[4];
    CGFloat distances[4];
    int numPossibilities = 0;
    if (point.x < self.frame.size.width / 2) {
        scores[numPossibilities] = point.x / self.frame.size.width;
        distances[numPossibilities] = point.x;
        possibilities[numPossibilities++] = kWestHalf;
    } else {
        scores[numPossibilities] = (self.frame.size.width - point.x) / self.frame.size.width;
        distances[numPossibilities] = self.frame.size.width - point.x;
        possibilities[numPossibilities++] = kEastHalf;
    }
    if (point.y < self.frame.size.height / 2) {
        scores[numPossibilities] = point.y / self.frame.size.height;
        distances[numPossibilities] = point.y;
        possibilities[numPossibilities++] = kSouthHalf;
    } else {
        scores[numPossibilities] = (self.frame.size.height - point.y) / self.frame.size.height;
        distances[numPossibilities] = self.frame.size.height - point.y;
        possibilities[numPossibilities++] = kNorthHalf;
    }

    CGFloat minScore = INFINITY;
    int bestIndex = 0;
    for (int i = 0; i < numPossibilities; i++) {
        if (scores[i] < minScore) {
            minScore = scores[i];
            bestIndex = i;
        }
    }

    if (half_ == possibilities[bestIndex] || minScore >= 0.4) {
        return;
    }
    // Dead zone around diagonal boundaries, with a minimum size for small panes.
    const NSSize size = self.frame.size;
    const CGFloat currentDist = SplitHalfDistanceFromEdge(half_, size, point);
    const CGFloat kHysteresisFraction = 0.05;
    const CGFloat kHysteresisMinPx = 8.0;
    const CGFloat minDim = MIN(size.width, size.height);
    const CGFloat hysteresis = MAX(kHysteresisFraction * minDim, kHysteresisMinPx);
    const BOOL switchNow = (currentDist == INFINITY || distances[bestIndex] < currentDist - hysteresis);
    if (switchNow) {
        half_ = possibilities[bestIndex];
        [self setNeedsDisplay:YES];
    }
}

- (BOOL)acceptsFirstMouse:(NSEvent *)theEvent
{
    return YES;
}

- (SplitSessionHalf)half
{
    return half_;
}

@end
