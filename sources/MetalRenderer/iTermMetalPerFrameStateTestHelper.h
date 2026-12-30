#import <Foundation/Foundation.h>
#import <simd/simd.h>

#import "VT100GridTypes.h"
#import "iTermSmartCursorColor.h"

@class PTYTextView;
@class VT100Screen;

NS_ASSUME_NONNULL_BEGIN

// Builds the per-frame state the GPU renderer builds for a frame of `textView`, offscreen and
// without a window, and reports what tests need from it, so that Swift tests can check the
// per-frame state without importing its class hierarchy. Tests only.
@interface iTermMetalPerFrameStateTestHelper : NSObject

// The text view must have a data source and be the document view of a scroll view.
- (instancetype)initWithTextView:(PTYTextView *)textView screen:(VT100Screen *)screen;

// The same for a frame of a session that draws its cursor filled in, as the focused session does,
// on a display whose potential EDR headroom is `headroom`, with a cursor fading with Smooth Blink
// at `fadeAlpha`. The text view's drawing helper must have Smooth Blink on for the alpha to be
// used. The text view's delegate is replaced while the frame is built and restored afterwards.
- (instancetype)initWithTextView:(PTYTextView *)textView
                          screen:(VT100Screen *)screen
                        headroom:(CGFloat)headroom
                       fadeAlpha:(CGFloat)fadeAlpha;

// The same for a frame whose glue has `glueDelegate`, normally the session the text view belongs
// to (a PTYSession, which is an iTermMetalGlueDelegate), so the frame gets the session's
// background image and blend as a real frame does. With nil the glue has no delegate.
- (instancetype)initWithTextView:(PTYTextView *)textView
                          screen:(VT100Screen *)screen
                    glueDelegate:(nullable id)glueDelegate;
- (instancetype)init NS_UNAVAILABLE;

// The number of visible rows the frame holds.
@property (nonatomic, readonly) NSInteger numberOfRows;

// The cursor as the driver gets it: its coordinate, with the row counted from the first
// visible row, and whether it is drawn.
@property (nonatomic, readonly) VT100GridCoord cursorCoord;
@property (nonatomic, readonly) BOOL cursorVisible;

// The text color on a filled block cursor.
@property (nonatomic, readonly) vector_float4 cursorTextColor;

// The processed background color of the cell under the cursor.
@property (nonatomic, readonly) vector_float4 cursorCellBackgroundColor;

// Whether the GPU renderer draws a background image behind the text itself.
@property (nonatomic, readonly) BOOL drawsBackgroundImage;

// The default background color the GPU renderer draws, whose alpha decides how much of what is
// behind it (a window's shared background image, or the desktop) shows through.
@property (nonatomic, readonly) vector_float4 processedDefaultBackgroundColor;

// The rect, in points, that the GPU renderer fits, fills or tiles a background image into.
@property (nonatomic, readonly) CGRect backgroundImageContainerRect;

// Whether the copy-mode cursor is drawn two cells wide.
@property (nonatomic, readonly) BOOL copyModeCursorDoubleWidth;

// The cells around the cursor that Smart Cursor Color contrasts with.
@property (nonatomic, readonly) iTermCursorNeighbors cursorNeighbors;

// Whether each glyph the frame draws in visible row `row` has thin strokes, keyed by the glyph's
// visual column.
- (NSDictionary<NSNumber *, NSNumber *> *)thinStrokesOfGlyphsInRow:(int)row;

// Whether each glyph the frame draws in visible row `row` is drawn bold, keyed by the glyph's
// visual column.
- (NSDictionary<NSNumber *, NSNumber *> *)boldnessOfGlyphsInRow:(int)row;

// The text color the frame gives the cell at visual column `column` of visible row `row`, after
// any box cursor on the cell has changed it.
- (vector_float4)foregroundColorInRow:(int)row visualColumn:(int)column;

@end

NS_ASSUME_NONNULL_END
