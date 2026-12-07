//
//  iTermMetalPerFrameState.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 11/19/18.
//

#import <Foundation/Foundation.h>
#import "iTermMetalDriver.h"
#import "iTermMetalGlyphKey.h"
#import "iTermRowRenderInputs.h"
#import "iTermTextRendererCommon.h"

NS_ASSUME_NONNULL_BEGIN

@class PTYTextView;
@class VT100Screen;
@class iTermAttributedStringBuilder;
@class iTermColorMap;
@class iTermBidiDisplayInfo;
@class iTermExternalAttribute;
@class iTermFontTable;
@class iTermImageWrapper;
@class iTermRowOutputCache;
@class iTermTextDrawingHelper;

@protocol iTermMetalPerFrameStateDelegate <NSObject>
// Screen-relative cursor location on last frame
@property (nonatomic) VT100GridCoord oldCursorScreenCoord;
// Used to remember the last time the cursor moved to avoid drawing a blinked-out
// cursor while it's moving.
@property (nonatomic) NSTimeInterval lastTimeCursorMoved;
@property (nonatomic, readonly, nullable) iTermImageWrapper *backgroundImage;
@property (nonatomic, readonly) iTermBackgroundImageMode backroundImageMode;
@property (nonatomic, readonly) CGFloat backgroundImageBlend;

// Returns a per-textview identifier for the row-build inputs, advanced only when
// the inputs differ from the previous frame (exact comparison, collision-free).
// Used to key the per-row output cache.
- (uint64_t)metalConfigGenerationForRenderInputs:(const iTermRowRenderInputs *)inputs
                                        colorMap:(nullable iTermColorMap *)colorMap
                                      colorSpace:(NSColorSpace *)colorSpace
                                       fontTable:(nullable iTermFontTable *)fontTable;

// A context large enough to rasterize DECDWL and DECDHL glyphs, created on first use and kept
// until the cell size changes. Called on the main thread only for frames with a double-width row.
- (CGContextRef _Nullable)metalPerFrameStateDoubleWidthContext;
@end

@interface iTermMetalPerFrameState : NSObject<
    iTermMetalDriverDataSourcePerFrameState,
    iTermSmartCursorColorDelegate>

@property (nonatomic, readonly) BOOL isAnimating;
@property (nonatomic, readonly) CGSize cellSize;
@property (nonatomic, readonly) CGSize cellSizeWithoutSpacing;
@property (nonatomic, readonly) CGFloat scale;

- (instancetype)initWithTextView:(PTYTextView *)textView
                          screen:(VT100Screen *)screen
                            glue:(id<iTermMetalPerFrameStateDelegate>)glue
                         context:(CGContextRef)context
         attributedStringBuilder:(iTermAttributedStringBuilder *)attributedStringBuilder
                  rowOutputCache:(nullable iTermRowOutputCache *)rowOutputCache NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// The potential EDR headroom of the display that shows `textView`, from its window's screen.
// Called while the initializer builds the frame. A subclass that builds frames without a window
// overrides it.
- (CGFloat)potentialEDRHeadroomForTextView:(PTYTextView *)textView;

// The alpha of a cursor fading with Smooth Blink in this frame. Called once, while the initializer
// builds the frame, and only when Smooth Blink is on. A subclass that needs a fixed point in the
// fade overrides it.
- (CGFloat)cursorBlinkFadeAlphaWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper;

@end

// Builds background-color RLEs for a screen line. Exposed for testing.
int iTermGetMetalBackgroundColors(iTermMetalPerFrameState *self,
                                  const screen_char_t *line,
                                  iTermMetalBackgroundColorRLE *backgroundRLE,
                                  iTermMetalGlyphAttributes *attributes,
                                  vector_float4 *unprocessedBackgroundColors,
                                  int width,
                                  NSIndexSet *_Nullable selectedIndexes,
                                  NSData *_Nullable findMatches,
                                  id<iTermColorMapReading> colorMap,
                                  iTermExternalAttributeIndex *_Nullable eaIndex,
                                  iTermBidiDisplayInfo *_Nullable bidiInfo,
                                  iTermLineAttribute lineAttribute);

// The cells drawn around the cursor that Smart Cursor Color contrasts with. `visibleCoord` is the
// cursor's logical column and its row counted from the first visible row. `visualColumn` is the
// column where the cursor is drawn. `firstVisibleScreenRow` is the screen row of the first
// visible row, which is negative while the view is scrolled back into the scrollback.
// `lineForVisibleRow` returns the cells of a visible row, from 0 to numberOfVisibleRows - 1.
// `externalAttributesForVisibleRow` returns that row's external attributes, used to give a
// neighbor with a dual-mode background its variant for the current appearance (dark when
// `darkMode` is YES). `bidiInfoForVisibleRow` returns the row's bidi information when its cells
// are reordered for display. Exposed for testing.
iTermCursorNeighbors iTermMetalCursorNeighbors(VT100GridCoord visibleCoord,
                                               int visualColumn,
                                               int firstVisibleScreenRow,
                                               VT100GridSize gridSize,
                                               int numberOfVisibleRows,
                                               BOOL darkMode,
                                               const screen_char_t *(^NS_NOESCAPE lineForVisibleRow)(int),
                                               id<iTermExternalAttributeIndexReading> _Nullable (^NS_NOESCAPE _Nullable externalAttributesForVisibleRow)(int),
                                               iTermBidiDisplayInfo * _Nullable (^NS_NOESCAPE _Nullable bidiInfoForVisibleRow)(int));

NS_ASSUME_NONNULL_END
