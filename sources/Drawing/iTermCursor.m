//
//  iTermCursor.m
//  iTerm2
//
//  Created by George Nachman on 3/13/15.
//
//

#import "iTermCursor.h"
#import "DebugLogging.h"
#import "NSColor+iTerm.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermSmartCursorColor.h"
#import "iTermVirtualOffset.h"

const CGFloat iTermHDRCursorMaximumBrightness = 16.0;

// NSRectFill and NSFrameRect always use the copy operation, so the cursor's fills pass the
// context's operation explicitly. The drawing helper sets it to copy, and to source-over while a
// cursor fades with Smooth Blink.
static NSCompositingOperation iTermCursorCompositingOperation(void) {
    return [[NSGraphicsContext currentContext] compositingOperation];
}

@interface iTermUnderlineCursor : iTermCursor
@end

@interface iTermVerticalCursor : iTermCursor
@end

@interface iTermBoxCursor : iTermCursor
@end

@interface iTermCopyModeCursor : iTermCursor
@property (nonatomic) BOOL selecting;
@end

@implementation iTermCursor {
    BOOL _shouldDrawShadow;
    NSRect _shadowRect;
    BOOL _dark;
    CGFloat _virtualOffset;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _fadeAlpha = 1.0;
        _hdrComponentValue = 1.0;
    }
    return self;
}

// Push an already-drawn (~1.0 white) solid cursor rect past reference white
// using additive plusLighter passes. A drawRect: context clamps a color with
// components > 1 when it is set, but plusLighter accumulates already-written
// values in the extended backing store (the same mechanism as the Tahoe tab
// outline), so we add full-white steps until we reach hdrComponentValue. Call this
// after filling the solid rect and before drawing any glyph over it, so the
// glyph is not washed out.
- (void)applyHDRBoostToRect:(NSRect)rect virtualOffset:(CGFloat)virtualOffset {
    if (_hdrComponentValue <= 1.0) {
        return;
    }
    // Each pass adds at most 1.0 (a white source is clamped at set-time). The
    // component value is gamma encoded, so even the maximum brightness needs only
    // a few passes.
    CGFloat remaining = _hdrComponentValue - 1.0;
    while (remaining > 0) {
        const CGFloat step = MIN(1.0, remaining);
        [[NSColor colorWithWhite:step alpha:1.0] set];
        iTermRectFillUsingOperation(rect, NSCompositingOperationPlusLighter, virtualOffset);
        remaining -= step;
    }
}

+ (iTermCursor *)cursorOfType:(ITermCursorType)theType {
    switch (theType) {
        case CURSOR_UNDERLINE:
            return [[[iTermUnderlineCursor alloc] init] autorelease];

        case CURSOR_VERTICAL:
            return [[[iTermVerticalCursor alloc] init] autorelease];

        case CURSOR_BOX:
            return [[[iTermBoxCursor alloc] init] autorelease];

        default:
            return nil;
    }
}

+ (instancetype)itermCopyModeCursorInSelectionState:(BOOL)selecting {
    iTermCopyModeCursor *cursor = [[[iTermCopyModeCursor alloc] init] autorelease];
    cursor.selecting = selecting;
    return cursor;
}

- (void)drawWithRect:(NSRect)rect
         doubleWidth:(BOOL)doubleWidth
          screenChar:(screen_char_t)screenChar
     backgroundColor:(NSColor *)backgroundColor
     foregroundColor:(NSColor *)foregroundColor
               smart:(BOOL)smart
             focused:(BOOL)focused
               coord:(VT100GridCoord)coord
             outline:(BOOL)outline
       virtualOffset:(CGFloat)virtualOffset {
}

- (BOOL)isSolidRectangleWithFocused:(BOOL)focused {
    return YES;
}

- (NSRect)frameForSolidRectangle:(NSRect)rect {
    return rect;
}

- (NSRect)shadowRectForCursorRect:(NSRect)rect {
    return NSZeroRect;
}

- (void)drawOutlineOfRect:(NSRect)cursorRect withColor:(NSColor *)color virtualOffset:(CGFloat)virtualOffset {
    [[color colorWithAlphaComponent:0.75] set];
    NSRect rect = cursorRect;
    CGFloat frameWidth = 0.5;
    rect.origin.x -= frameWidth;
    rect.origin.y -= frameWidth;
    rect.size.width += frameWidth * 2;
    rect.size.height += frameWidth * 2;
    iTermFrameRectWithWidthUsingOperation(rect, frameWidth, NSCompositingOperationSourceOver, virtualOffset);
}

- (void)setShadowOverDarkBackground:(BOOL)dark rect:(NSRect)rect virtualOffset:(CGFloat)virtualOffset {
    _shouldDrawShadow = YES;
    _dark = dark;
    _shadowRect = rect;
    _virtualOffset = virtualOffset;
}

- (void)drawShadow {
    if (!_shouldDrawShadow) {
        return;
    }
    NSColor *shadowColor;
    if (_dark) {
        shadowColor = [NSColor colorWithWhite:1 alpha:0.5 * _fadeAlpha];
    } else {
        shadowColor = [NSColor colorWithWhite:0 alpha:0.5 * _fadeAlpha];
    }
    [shadowColor set];
    iTermRectFillUsingOperation(_shadowRect, NSCompositingOperationSourceOver, _virtualOffset);
}

@end

@implementation iTermUnderlineCursor

- (NSRect)frameForSolidRectangle:(NSRect)rect {
    const CGFloat height = [iTermAdvancedSettingsModel underlineCursorHeight];
    NSRect cursorRect = NSMakeRect(rect.origin.x,
                                   rect.origin.y + rect.size.height - height - [iTermAdvancedSettingsModel underlineCursorOffset],
                                   ceil(rect.size.width),
                                   height);
    return cursorRect;
}

- (void)drawWithRect:(NSRect)rect
         doubleWidth:(BOOL)doubleWidth
          screenChar:(screen_char_t)screenChar
     backgroundColor:(NSColor *)backgroundColor
     foregroundColor:(NSColor *)foregroundColor
               smart:(BOOL)smart
             focused:(BOOL)focused
               coord:(VT100GridCoord)coord
             outline:(BOOL)outline
       virtualOffset:(CGFloat)virtualOffset {
    NSRect cursorRect = [self frameForSolidRectangle:rect];
    if (outline) {
        [self drawOutlineOfRect:cursorRect
                      withColor:backgroundColor
                  virtualOffset:virtualOffset];
    } else {
        [backgroundColor set];
        iTermRectFillUsingOperation(cursorRect, iTermCursorCompositingOperation(), virtualOffset);
        [self applyHDRBoostToRect:cursorRect virtualOffset:virtualOffset];
        [self setShadowOverDarkBackground:backgroundColor.isDark
                                     rect:[self shadowRectForCursorRect:rect]
                            virtualOffset:virtualOffset];
    }
}

// One point high, just above the underline.
- (NSRect)shadowRectForCursorRect:(NSRect)rect {
    NSRect shadowRect = [self frameForSolidRectangle:rect];
    shadowRect.origin.y -= 1;
    shadowRect.size.height = 1;
    return shadowRect;
}

@end

@implementation iTermVerticalCursor

- (NSRect)frameForSolidRectangle:(NSRect)rect {
    return NSMakeRect(rect.origin.x, rect.origin.y, [iTermAdvancedSettingsModel verticalBarCursorWidth], rect.size.height);

}

- (void)drawWithRect:(NSRect)rect
         doubleWidth:(BOOL)doubleWidth
          screenChar:(screen_char_t)screenChar
     backgroundColor:(NSColor *)backgroundColor
     foregroundColor:(NSColor *)foregroundColor
               smart:(BOOL)smart
             focused:(BOOL)focused
               coord:(VT100GridCoord)coord
             outline:(BOOL)outline
       virtualOffset:(CGFloat)virtualOffset {
    NSRect cursorRect = [self frameForSolidRectangle:rect];
    if (outline) {
        [self drawOutlineOfRect:cursorRect withColor:backgroundColor virtualOffset:virtualOffset];
    } else {
        [backgroundColor set];
        iTermRectFillUsingOperation(cursorRect, iTermCursorCompositingOperation(), virtualOffset);
        [self applyHDRBoostToRect:cursorRect virtualOffset:virtualOffset];
        [self setShadowOverDarkBackground:backgroundColor.isDark
                                     rect:[self shadowRectForCursorRect:rect]
                            virtualOffset:virtualOffset];
    }
}

// One point wide, just right of the bar.
- (NSRect)shadowRectForCursorRect:(NSRect)rect {
    NSRect shadowRect = [self frameForSolidRectangle:rect];
    shadowRect.origin.x += NSWidth(shadowRect);
    shadowRect.size.width = 1;
    return shadowRect;
}

@end

@implementation iTermCursor (HDR)

+ (BOOL)shouldUseHDRCursorOnBackground:(NSColor *)backgroundColor
                        profileEnabled:(BOOL)profileEnabled
                     potentialHeadroom:(CGFloat)headroom {
    if (!profileEnabled || headroom <= 1) {
        return NO;
    }
    // A bright HDR-white cursor only reads well over a dark background; on a light
    // background fall back to the normal cursor.
    return backgroundColor.isDark;
}

+ (BOOL)hdrCursorForcesWhiteForType:(ITermCursorType)type focused:(BOOL)focused {
    // An unfocused box cursor is drawn as a hollow frame that keeps its profile
    // color; every other case fills the block, which is forced to HDR white.
    return !(type == CURSOR_BOX && !focused);
}

+ (CGFloat)hdrCursorComponentValueForRequestedBrightness:(CGFloat)requested
                                                headroom:(CGFloat)headroom {
    const CGFloat linear = MAX(1.0, MIN(MIN(requested, headroom), iTermHDRCursorMaximumBrightness));
    // sRGB transfer function for linear values above 0.0031308.
    return 1.055 * pow(linear, 1.0 / 2.4) - 0.055;
}

@end

@implementation iTermCopyModeCursor

- (BOOL)isSolidRectangle {
    return NO;
}

- (NSRect)frameForSolidRectangle:(NSRect)rect {
    return NSZeroRect;
}

- (void)drawWithRect:(NSRect)rect
         doubleWidth:(BOOL)doubleWidth
          screenChar:(screen_char_t)screenChar
     backgroundColor:(NSColor *)backgroundColor
     foregroundColor:(NSColor *)foregroundColor
               smart:(BOOL)smart
             focused:(BOOL)focused
               coord:(VT100GridCoord)coord
             outline:(BOOL)outline
       virtualOffset:(CGFloat)virtualOffset {
    const CGFloat heightFraction = 1 / 3.0;
    NSRect cursorRect = NSMakeRect(rect.origin.x - rect.size.width,
                                   rect.origin.y,
                                   rect.size.width * 2,
                                   rect.size.height * heightFraction);

    const CGFloat r = self.selecting ? 2 : 1;
    NSBezierPath *path;
    path = [[[NSBezierPath alloc] init] autorelease];
    [path it_moveToPoint:NSMakePoint(NSMinX(cursorRect), NSMinY(cursorRect)) virtualOffset:virtualOffset];
    [path it_lineToPoint:NSMakePoint(NSMidX(cursorRect) - r, NSMaxY(cursorRect)) virtualOffset:virtualOffset];
    [path it_lineToPoint:NSMakePoint(NSMidX(cursorRect) - r, NSMaxY(rect)) virtualOffset:virtualOffset];
    [path it_lineToPoint:NSMakePoint(NSMidX(cursorRect) + r, NSMaxY(rect)) virtualOffset:virtualOffset];
    [path it_lineToPoint:NSMakePoint(NSMidX(cursorRect) + r, NSMaxY(cursorRect)) virtualOffset:virtualOffset];
    [path it_lineToPoint:NSMakePoint(NSMaxX(cursorRect), NSMinY(cursorRect)) virtualOffset:virtualOffset];
    [path it_lineToPoint:NSMakePoint(NSMinX(cursorRect), NSMinY(cursorRect)) virtualOffset:virtualOffset];
    if (self.selecting) {
        [[NSColor colorWithRed:0xc1 / 255.0 green:0xde / 255.0 blue:0xff / 255.0 alpha:1] set];
    } else {
        [[NSColor whiteColor] set];
    }
    [path fill];

    [[NSColor blackColor] set];
    [path stroke];
}

@end

@implementation iTermBoxCursor {
    iTermSmartCursorColor *_smartCursorColor;
}

- (void)dealloc {
    [_smartCursorColor release];
    [super dealloc];
}

- (BOOL)isSolidRectangleWithFocused:(BOOL)focused {
    return focused;
}

- (void)drawWithRect:(NSRect)rect
         doubleWidth:(BOOL)doubleWidth
          screenChar:(screen_char_t)screenChar
     backgroundColor:(NSColor *)backgroundColor
     foregroundColor:(NSColor *)foregroundColor
               smart:(BOOL)smart
             focused:(BOOL)focused
               coord:(VT100GridCoord)coord
             outline:(BOOL)outline
       virtualOffset:(CGFloat)virtualOffset {
    assert(!outline);

    // Draw the colored box/frame
    if (smart) {
        if (_smartCursorColor == nil) {
            _smartCursorColor = [[iTermSmartCursorColor alloc] init];
        }
        _smartCursorColor.delegate = self.delegate;
        backgroundColor = [_smartCursorColor backgroundColorForCharacter:screenChar];
    }
    [backgroundColor set];
    const BOOL frameOnly = !focused;
    if (frameOnly) {
        iTermFrameRectWithWidthUsingOperation(rect, 1, iTermCursorCompositingOperation(), virtualOffset);
        return;
    } else {
        iTermRectFillUsingOperation(rect, iTermCursorCompositingOperation(), virtualOffset);
        [self applyHDRBoostToRect:rect virtualOffset:virtualOffset];
    }
    if ([self.delegate cursorRefillRect:rect fillColor:backgroundColor virtualOffset:virtualOffset]) {
        [self applyHDRBoostToRect:rect virtualOffset:virtualOffset];
    }

    [self.delegate cursorDrawContentBetweenFillAndCharacterAt:coord
                                                  doubleWidth:doubleWidth
                                                       inRect:rect
                                                    fillColor:backgroundColor
                                                virtualOffset:virtualOffset];

    // Draw the character over the cursor. While an HDR cursor, at its Smooth
    // Blink alpha, is brighter than white, the delegate draws this character
    // bold so it stays legible over the bright block (see
    // iTermTextDrawingHelper and iTermHDRCursorBoldCharacter). This is done
    // for an empty cell too, because the delegate draws the whole line clipped to
    // the cell, so the part of a neighbor's glyph that reaches into the cell is
    // drawn over the fill in the cursor's text color.
    CGContextRef ctx = (CGContextRef)[[NSGraphicsContext currentContext] CGContext];
    if (smart && focused) {
        [self drawSmartCursorCharacter:screenChar
                           doubleWidth:doubleWidth
                       backgroundColor:backgroundColor
                                   ctx:ctx
                                 coord:coord
                         virtualOffset:virtualOffset];
    } else {
        // Non-smart
        [self.delegate cursorDrawCharacterAt:coord
                                 doubleWidth:doubleWidth
                               overrideColor:foregroundColor
                                     context:ctx
                             backgroundColor:backgroundColor
                               virtualOffset:virtualOffset];
    }
    [self.delegate cursorDrawContentOverCursorInRect:rect virtualOffset:virtualOffset];
}

- (void)drawSmartCursorCharacter:(screen_char_t)screenChar
                     doubleWidth:(BOOL)doubleWidth
                 backgroundColor:(NSColor *)backgroundColor
                             ctx:(CGContextRef)ctx
                           coord:(VT100GridCoord)coord
                   virtualOffset:(CGFloat)virtualOffset {
    NSColor *regularTextColor = [self.delegate cursorColorForCharacter:screenChar
                                                        wantBackground:YES
                                                                 muted:NO];
    NSColor *overrideColor = [_smartCursorColor textColorForCharacter:screenChar
                                                     regularTextColor:regularTextColor
                                                 smartBackgroundColor:backgroundColor];
    [self.delegate cursorDrawCharacterAt:coord
                             doubleWidth:doubleWidth
                           overrideColor:overrideColor
                                 context:ctx
                         backgroundColor:nil
                           virtualOffset:virtualOffset];

}

@end
