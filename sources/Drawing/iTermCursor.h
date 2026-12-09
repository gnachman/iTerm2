#import <Cocoa/Cocoa.h>

#import "iTermSmartCursorColor.h"
#import "ScreenChar.h"

typedef NS_ENUM(NSInteger, ITermCursorType) {
    CURSOR_UNDERLINE,
    CURSOR_VERTICAL,
    CURSOR_BOX,

    CURSOR_DEFAULT = -1  // Use the default cursor type for a profile. Internally used for DECSTR.
};

@protocol iTermCursorDelegate <iTermSmartCursorColorDelegate>

- (void)cursorDrawCharacterAt:(VT100GridCoord)coord
                  doubleWidth:(BOOL)doubleWidth
                overrideColor:(NSColor*)overrideColor
                      context:(CGContextRef)ctx
              backgroundColor:(NSColor *)backgroundColor
                virtualOffset:(CGFloat)virtualOffset;

// Called by a filled block cursor after it fills `rect` with `fillColor` and applies its HDR
// boost, before anything else is drawn over it. Returns YES when the delegate filled `rect`
// again, which it does for a fading cursor over a kitty image; the cursor then applies its HDR
// boost again.
- (BOOL)cursorRefillRect:(NSRect)rect
               fillColor:(NSColor *)fillColor
           virtualOffset:(CGFloat)virtualOffset;

// Called by a filled block cursor after it fills `rect` with `fillColor` and before it draws
// the character in it, to draw what is stacked between a block cursor and the text: as in
// kitty, the kitty images with z from -1073741824 to -1, which therefore cover the block but not
// its character. `coord` and `doubleWidth` are those of the character the cursor is on.
- (void)cursorDrawContentBetweenFillAndCharacterAt:(VT100GridCoord)coord
                                       doubleWidth:(BOOL)doubleWidth
                                            inRect:(NSRect)rect
                                         fillColor:(NSColor *)fillColor
                                     virtualOffset:(CGFloat)virtualOffset;

// Called by a filled block cursor after it is completely drawn in `rect`, to draw what is
// stacked over it: as in kitty, the kitty images with z of 0 or more.
- (void)cursorDrawContentOverCursorInRect:(NSRect)rect
                            virtualOffset:(CGFloat)virtualOffset;

@end

// The maximum HDR cursor brightness, as a linear multiple of reference white (so
// 1.0 is no boost). These are the same units as NSScreen's EDR headroom. It is
// also the default for the profile's KEY_HDR_CURSOR_BRIGHTNESS, and is at least
// the potential headroom of current displays, so the default is as bright as the
// display allows. Shared by the legacy additive-boost path (iTermCursor) and the
// Metal cursor renderer so both request the same peak.
extern const CGFloat iTermHDRCursorMaximumBrightness;

@interface iTermCursor : NSObject

@property (nonatomic, assign) id<iTermCursorDelegate> delegate;

// Multiplier in [0, 1] applied to the cursor's shadow opacity so it fades in
// step with the cursor during smooth blink. The cursor body itself is faded by
// the caller via CGContextSetAlpha around -drawWithRect:. Defaults to 1.
@property (nonatomic) CGFloat fadeAlpha;

// Target component value for a solid HDR cursor in the extended (gamma-encoded)
// color space, as returned by +hdrCursorComponentValueForRequestedBrightness:headroom:
// (so 1.0 means no boost). When greater than 1, the solid fill is pushed past
// white with additive passes so it renders as HDR on an EDR display. Defaults to 1.
@property (nonatomic) CGFloat hdrComponentValue;

// When YES, a filled box cursor redraws the text under it even if its own cell
// is empty, because it covers some of a neighboring letter. Defaults to NO.
@property (nonatomic) BOOL redrawsTextOnEmptyCell;

+ (iTermCursor *)cursorOfType:(ITermCursorType)theType;
+ (instancetype)itermCopyModeCursorInSelectionState:(BOOL)selecting;

// No default implementation.
- (void)drawWithRect:(NSRect)rect
         doubleWidth:(BOOL)doubleWidth
          screenChar:(screen_char_t)screenChar
     backgroundColor:(NSColor *)backgroundColor
     foregroundColor:(NSColor *)foregroundColor
               smart:(BOOL)smart
             focused:(BOOL)focused
               coord:(VT100GridCoord)coord
             outline:(BOOL)outline
       virtualOffset:(CGFloat)virtualOffset;
- (void)drawShadow;
- (BOOL)isSolidRectangleWithFocused:(BOOL)focused;
- (NSRect)frameForSolidRectangle:(NSRect)rect;
// Where the shadow of a cursor drawn in the cell `rect` goes, or NSZeroRect for a cursor with no
// shadow.
- (NSRect)shadowRectForCursorRect:(NSRect)rect;

@end

// Shared HDR-cursor logic used by both the Metal renderer and the legacy
// (drawRect:) drawing path so the two agree on when and how to brighten the
// cursor past reference white.
@interface iTermCursor (HDR)

// YES if the cursor should render as a bright HDR white instead of its normal
// appearance. The per-profile HDR-cursor setting is a hint: it only takes effect
// when the display has real headroom and the cursor sits on a dark background (a
// bright white cursor only makes sense there). Otherwise the caller draws a normal
// cursor, so cursor boost and smart cursor color still apply. `profileEnabled` is
// the profile's KEY_HDR_CURSOR value; `headroom` is the screen's
// maximumPotentialExtendedDynamicRangeColorComponentValue.
+ (BOOL)shouldUseHDRCursorOnBackground:(NSColor *)backgroundColor
                        profileEnabled:(BOOL)profileEnabled
                     potentialHeadroom:(CGFloat)headroom;

// Given that shouldUseHDRCursorOnBackground: returned YES, whether the cursor
// block is actually filled (and so should be forced to HDR white). This is the one
// cursor-type/focus exception on top of the type-agnostic predicate above: a box
// cursor in an unfocused window is drawn as a hollow frame that keeps its profile
// color, so it is NOT forced white; underline and vertical cursors are always
// filled. Defined once so the legacy and Metal paths cannot drift on this rule.
+ (BOOL)hdrCursorForcesWhiteForType:(ITermCursorType)type focused:(BOOL)focused;

// The color component value to draw an HDR cursor with. `requested` is the
// profile's KEY_HDR_CURSOR_BRIGHTNESS and `headroom` is what the display can
// take, both linear multiples of reference white. The cursor is drawn in an
// extended sRGB-curve color space (extended sRGB or Display P3), where a
// component value is gamma encoded: 2.0 is already about 5x white. So the
// clamped linear brightness is encoded with the sRGB transfer function. Both
// renderers use this so they agree on the peak.
+ (CGFloat)hdrCursorComponentValueForRequestedBrightness:(CGFloat)requested
                                                headroom:(CGFloat)headroom;

@end
