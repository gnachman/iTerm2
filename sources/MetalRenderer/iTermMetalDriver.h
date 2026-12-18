#import "VT100GridTypes.h"

#import "iTerm2SharedARC-Swift.h"
#import "iTermASCIITexture.h"
#import "iTermCursor.h"
#import "iTermImageRenderer.h"
#import "iTermIndicatorRenderer.h"
#import "iTermLineStyleMarkRenderer.h"
#import "iTermMarkRenderer.h"
#import "iTermMetalDebugInfo.h"
#import "iTermMetalGlyphKey.h"
#import "iTermTextRenderer.h"
#import "iTermTextRendererTransientState.h"

@import MetalKit;
@class iTermBidiDisplayInfo;
@class iTermColumnGeometry;
@class iTermNaturalWidthCursorBox;
@class iTermKittyImageDraw;
@class iTermKittyImageRun;
@class iTermTerminalButton;
@class iTermMetalView;
@class PTYFontInfo;

NS_ASSUME_NONNULL_BEGIN

@interface iTermMetalCursorInfo : NSObject
@property (nonatomic) BOOL cursorVisible;
@property (nonatomic) VT100GridCoord coord;
@property (nonatomic) ITermCursorType type;
@property (nonatomic, strong) NSColor *cursorColor;
@property (nonatomic) BOOL doubleWidth;
@property (nonatomic) BOOL cursorShadow;
// Pixel offset for smooth cursor animation (applied in addition to coord-based position)
@property (nonatomic) CGPoint pixelOffset;
// pixelOffset.x expressed in cells. Nonzero only while a smooth slide is in
// progress.
@property (nonatomic) CGFloat columnOffset;
// YES while a smooth-slide animation is sliding the cursor between cells.
// While set, a box cursor may straddle two columns, so the character
// inversion is crossfaded per column by coverage rather than applied flat
// to coord.x (see enumerateBoxCoverageInRowOfWidth:block:).
@property (nonatomic) BOOL slideAnimationInProgress;
// Opacity in [0, 1] for smooth blink fading. 1 means fully opaque (the default).
// The character drawn over a box cursor is crossfaded toward the normal text
// color as this approaches 0 (see iTermMetalPerFrameState).
@property (nonatomic) CGFloat fadeAlpha;

// Block cursors care about drawing the character overtop the cursor in a
// different color than the character would normally be. If this is set, the
// text color will be changed to that of the `textColor` property.
@property (nonatomic) BOOL shouldDrawText;
@property (nonatomic) vector_float4 textColor;

// Set when the per-frame state recolored the columns under a filled box
// cursor. The text renderer then draws glyphs in those columns in their normal
// colors (see recordNormalTextColor:forColumn:) and draws the pixels inside
// the cursor box in `boxTextColor`, so a glyph that extends past its cell (like
// a ligature) takes the cursor color only inside the box. Issue 13203.
@property (nonatomic) BOOL recolorsText;
// Text color inside the cursor box, crossfaded for smooth blink.
@property (nonatomic) vector_float4 boxTextColor;
// The first column whose normal color was recorded, and how many contiguous
// columns were recorded (at most iTermBoxCursorMaxColumns).
@property (nonatomic, readonly) int normalTextColorsFirstColumn;
@property (nonatomic, readonly) int normalTextColorsCount;
@property (nonatomic, readonly) const vector_float4 *normalTextColors;
// The background colors of the same columns before the driver mixed them toward the cursor's
// color, in the same order. A column whose background was not recorded is transparent black.
@property (nonatomic, readonly) const vector_float4 *normalBackgroundColors;

// This is a "frame" cursor, as seen when the view does not have focus.
@property (nonatomic) BOOL frameOnly;
@property (nonatomic) BOOL copyMode;
@property (nonatomic) BOOL password;
@property (nonatomic) BOOL copyModeCursorSelecting;
// Whether the character in the copy-mode cursor's cell is double width, which makes the cursor
// twice as wide.
@property (nonatomic) BOOL copyModeCursorDoubleWidth;
@property (nonatomic) VT100GridCoord copyModeCursorCoord;
@property (nonatomic) vector_float4 backgroundColor;
// YES when the HDR-cursor hint applies (profile KEY_HDR_CURSOR + display headroom
// + dark background): the cursor is drawn as a bright HDR white, and its character
// is bold while that white, at the fade alpha, is brighter than white. Computed once
// in the glue so the cursor renderer and the bold path agree.
@property (nonatomic) BOOL useHDRWhite;
// The profile's requested peak HDR brightness (KEY_HDR_CURSOR_BRIGHTNESS).
@property (nonatomic) CGFloat hdrBrightness;

// Called while the cursor's row is built, with its natural-width geometry (nil
// when it has none) and its full-width cells. The cursor then covers what's
// drawn in its columns rather than its cells, as in the legacy renderer.
- (void)setColumnGeometry:(nullable iTermColumnGeometry *)columnGeometry
                     line:(const screen_char_t *)line
                    width:(int)width;
// Where the cursor is drawn on a row with a column geometry; nil otherwise.
@property (nonatomic, readonly, nullable) iTermNaturalWidthCursorBox *columnBox;
// How far the cursor is drawn from its grid position, in points, and its width
// in cells. Without a geometry these are 0 and 1 or 2 for a double-width
// character.
@property (nonatomic, readonly) CGFloat columnShift;
@property (nonatomic, readonly) CGFloat widthInCells;
// How far the cursor's column is from its grid position, in points. A cursor of
// fixed size (the vertical bar and the password key) goes there instead of in
// the box, which can reach left of the column.
@property (nonatomic, readonly) CGFloat columnLeftShift;
// How far the copy mode cursor is drawn from its grid position, in points. Set
// while its row is built.
@property (nonatomic) CGFloat copyModeColumnShift;
// Pixels per point.
@property (nonatomic) CGFloat scale;
// What to add to the cursor's grid position when drawing it, in pixels:
// pixelOffset plus columnShift.
@property (nonatomic, readonly) CGPoint drawingPixelOffset;
// pixelOffset plus columnLeftShift.
@property (nonatomic, readonly) CGPoint columnPixelOffset;
// The same for the copy mode cursor, which doesn't slide.
@property (nonatomic, readonly) CGPoint copyModeDrawingPixelOffset;

// Calls `block` for each column in [0, width) that the box cursor currently
// overlaps, with the fraction of that column it covers in (0, 1]. Takes
// columnOffset and the column geometry into account but not fadeAlpha. At rest
// this is exactly the cursor's columns with coverage 1.
- (void)enumerateBoxCoverageInRowOfWidth:(int)width
                                   block:(void (^ NS_NOESCAPE)(int x, CGFloat coverage))block;

// Records the text color of column `x` before the box cursor recolored it.
// Columns must be recorded left to right and contiguously, as
// enumerateBoxCoverageInRowOfWidth:block: visits them.
- (void)recordNormalTextColor:(vector_float4)color forColumn:(int)x;

// Records the background color of column `x`, one of the columns whose normal text color was
// recorded, before the driver mixes it toward the cursor's color. Other columns are ignored.
- (void)recordNormalBackgroundColor:(vector_float4)color forColumn:(int)x;
@end

@interface iTermMetalIMEInfo : NSObject

@property (nonatomic) VT100GridCoord cursorCoord;
@property (nonatomic) VT100GridCoordRange markedRange;
@property (nonatomic, strong) NSColor *cursorColor;
// How far the cursor's column is from its grid position on a natural-width row,
// in points. Set while its row is built.
@property (nonatomic) CGFloat columnShift;

- (void)setRangeStart:(VT100GridCoord)start;
- (void)setRangeEnd:(VT100GridCoord)end;

@end

@protocol iTermMetalDriverDataSourcePerFrameState<NSObject>
@property (nonatomic, readonly) NSRect adjustedDocumentVisibleRect;
@property (nonatomic, readonly) VT100GridSize gridSize;
@property (nonatomic, readonly) CGSize cellSize;
@property (nonatomic, readonly) CGSize cellSizeWithoutSpacing;
@property (nonatomic, readonly) vector_float4 defaultBackgroundColor;
@property (nonatomic, readonly) vector_float4 processedDefaultBackgroundColor;
@property (nonatomic, readonly) vector_float4 colorForHorizontalMargins;
@property (nonatomic, readonly) vector_float4 colorForVerticalMargins;
@property (nonatomic, readonly) vector_float4 processedDefaultTextColor;
@property (nonatomic, readonly) vector_float4 defaultTextColor;
@property (nonatomic, readonly) vector_float4 blockHoverColor;
@property (nonatomic, readonly) vector_float4 selectedBackgroundColor;
@property (nonatomic, readonly) iTermLineStyleMarkColors lineStyleMarkColors;
@property (nonatomic, readonly) NSColor *markSuccessColor;
@property (nonatomic, readonly) NSColor *markOtherColor;
@property (nonatomic, readonly) NSColor *markFailureColor;
@property (nonatomic, readonly, nullable) NSImage *badgeImage;
@property (nonatomic, readonly) CGRect badgeSourceRect;
@property (nonatomic, readonly) CGRect badgeDestinationRect;
@property (nonatomic, nullable, readonly) iTermMetalIMEInfo *imeInfo;
@property (nonatomic, readonly) BOOL showBroadcastStripes;
@property (nonatomic, readonly, nullable) NSColor *cursorGuideColor;
@property (nonatomic, readonly) BOOL cursorGuideEnabled;
@property (nonatomic, readonly) vector_float4 fullScreenFlashColor;
@property (nonatomic, readonly) BOOL timestampsEnabled;
@property (nonatomic, readonly) NSColor *timestampsBackgroundColor;
@property (nonatomic, readonly) NSColor *timestampsTextColor;
@property (nonatomic, readonly) long long firstVisibleAbsoluteLineNumber;
@property (nonatomic, readonly) NSEdgeInsets edgeInsets;
@property (nonatomic, readonly) BOOL hasBackgroundImage;
@property (nonatomic, readonly) CGFloat transparencyAlpha;
@property (nonatomic, readonly) CGFloat blend;
@property (nonatomic, readonly) NSEdgeInsets extraMargins;
@property (nonatomic, readonly) BOOL thinStrokesForTimestamps;
@property (nonatomic, readonly) BOOL asciiAntiAliased;
@property (nonatomic, readonly) PTYFontInfo *timestampFontInfo;
@property (nonatomic) NSTimeInterval timestampBaseline;
@property (nonatomic, readonly) NSColorSpace *colorSpace;
@property (nonatomic, readonly) BOOL haveOffscreenCommandLine;
@property (nonatomic, readonly) vector_float4 offscreenCommandLineOutlineColor;
@property (nonatomic, readonly) vector_float4 offscreenCommandLineBackgroundColor;
@property (nonatomic, readonly) VT100GridRange linesToSuppressDrawing;
@property (nonatomic, readonly) CGFloat pointsOnBottomToSuppressDrawing;
@property (nonatomic, readonly) NSArray<iTermTerminalButton *> *terminalButtons;
@property (nonatomic, readonly) BOOL hasSelectedCommand;
@property (nonatomic, readonly) VT100GridRect selectedCommandRect;
@property (nonatomic, readonly) NSRange selectedCommandRegion;  // absolute line numbers
@property (nonatomic, readonly) BOOL forceRegularBottomMargin;
@property (nonatomic, readonly) const vector_float4 *selectedCommandOutlineColors;  // array of length 2
@property (nonatomic, readonly) long long totalScrollbackOverflow;
@property (nonatomic, readonly) iTermRectArray *buttonsBackgroundRects;
@property (nonatomic, readonly) NSArray<iTermButtonPillInfo *> *buttonPillInfos;
@property (nonatomic, readonly) BOOL shouldDrawCursorGuideBelowText;
@property (nonatomic, readonly) BOOL softAlternateScreenMode;

// When a command is selected this color is drawn over other regions.
@property (nonatomic, readonly) vector_float4 shadeColor;

@property (nonatomic, readonly) NSString *statisticsString;

// Initialize sketchPtr to 0. The number of set bits estimates the unique number of color combinations.
- (void)metalGetGlyphKeysData:(iTermGlyphKeyData *)glyphKeysData
                glyphKeyCount:(out NSUInteger *)glyphKeyCountPtr
                   attributes:(iTermMetalGlyphAttributes *)attributes
                    imageRuns:(NSMutableArray<iTermMetalImageRun *> *)imageRuns
               kittyImageRuns:(NSMutableArray<iTermKittyImageRun *> *)kittyImageRuns
                   background:(iTermMetalBackgroundColorRLE *)backgrounds
                     rleCount:(int *)rleCount
                    markStyle:(out iTermMarkStyle *)markStylePtr
                   hoverState:(out BOOL *)hoverStatePtr
                lineStyleMark:(out BOOL *)lineStyleMarkPtr
      lineStyleMarkRightInset:(out int *)lineStyleMarkRightInset
                          row:(int)row
                        width:(int)width
                     bidiInfo:(nullable iTermBidiDisplayInfo *)bidiInfo
               drawableGlyphs:(int *)drawableGlyphsPtr
                         date:(out NSDate * _Nonnull * _Nonnull)date
               belongsToBlock:(out BOOL * _Nonnull)belongsToBlock
   hasUnderlineOrStrikethrough:(out BOOL * _Nonnull)hasUnderlineOrStrikethroughPtr
               columnGeometry:(out iTermColumnGeometry * _Nullable * _Nonnull)columnGeometryPtr;

- (iTermCharacterSourceDescriptor *)characterSourceDescriptorForASCIIWithGlyphSize:(CGSize)glyphSize
                                                                       asciiOffset:(CGSize)asciiOffset;

- (nullable iTermMetalCursorInfo *)metalDriverCursorInfo;

// Linear brightness multiplier for this frame's text, 1 for normal text. Above 1
// only when HDR text applies (profile KEY_HDR_TEXT, focused pane, dark
// background, display headroom).
- (float)metalDriverHDRTextGain;
// The display's potential EDR headroom (>= 1). The text shader scales a color
// down as a whole so no channel goes past this, which keeps hues intact.
- (float)metalDriverHDRTextHeadroom;

- (nullable NSDictionary<NSNumber *, iTermCharacterBitmap *> *)metalImagesForGlyphKey:(iTermMetalGlyphKey *)glyphKey
                                                                          asciiOffset:(CGSize)asciiOffset
                                                                                 size:(CGSize)size
                                                                                scale:(CGFloat)scale
                                                                                emoji:(BOOL *)emoji;

// Returns the background image or nil. If there's a background image, fill in mode.
- (nullable iTermImageWrapper *)metalBackgroundImageGetMode:(nullable iTermBackgroundImageMode *)mode;

// An object that compares as equal if ascii characters produced by metalImagesForGlyph would
// produce the same bitmap.
- (id)metalASCIICreationIdentifierWithOffset:(CGSize)asciiOffset;

// Returns metrics and optional color for underlines.
- (void)metalGetUnderlineDescriptorsForASCII:(out iTermMetalUnderlineDescriptor *)ascii
                                    nonASCII:(out iTermMetalUnderlineDescriptor *)nonAscii
                               strikethrough:(out iTermMetalUnderlineDescriptor *)strikethrough;

- (void)enumerateIndicatorsInFrame:(NSRect)frame block:(void (^)(iTermIndicatorDescriptor *))block;

- (void)metalEnumerateHighlightedRows:(void (^)(vector_float3 color, NSTimeInterval age, int row))block;

- (void)setDebugString:(NSString *)debugString;

- (ScreenCharArray *)screenCharArrayForRow:(int)y;

- (CGRect)relativeFrame;
- (CGRect)containerRect;
- (nullable NSArray<iTermKittyImageDraw *> *)kittyImageDraws;

@end

@protocol iTermMetalDriverDataSource<NSObject>

- (BOOL)metalDriverShouldDrawFrame;
- (nullable id<iTermMetalDriverDataSourcePerFrameState>)metalDriverWillBeginDrawingFrame;

- (void)metalDriverDidDrawFrame:(id<iTermMetalDriverDataSourcePerFrameState>)perFrameState;

- (void)metalDidFindImages:(NSSet<NSString *> *)foundImages
             missingImages:(NSSet<NSString *> *)missingImages
             animatedLines:(NSSet<NSNumber *> *)animatedLines;  // absolute line numbers

- (void)metalDriverDidProduceDebugInfo:(NSData *)archive;

@end

// Our platform independent render class
@interface iTermMetalDriver : NSObject<iTermMetalViewDelegate>

@property (nullable, nonatomic, weak) id<iTermMetalDriverDataSource> dataSource;
@property (nonatomic, readonly) NSString *identifier;
@property (atomic) BOOL captureDebugInfoForNextFrame;

- (instancetype)init NS_UNAVAILABLE;
// framebufferPixelFormat is the format for the framebuffer, pipeline states, and
// intermediate textures (fp16 when this session's HDR cursor is enabled, else
// 8-bit). It is fixed for the driver's lifetime; SessionView rebuilds the driver
// when the setting changes. See iTermMetalFramebufferPixelFormat().
- (nullable instancetype)initWithDevice:(nonnull id<MTLDevice>)device
                    framebufferPixelFormat:(MTLPixelFormat)framebufferPixelFormat NS_DESIGNATED_INITIALIZER;

- (void)setCellSize:(CGSize)cellSize
cellSizeWithoutSpacing:(CGSize)cellSizeWithoutSpacing
          glyphSize:(CGSize)glyphSize
           gridSize:(VT100GridSize)gridSize
        asciiOffset:(CGSize)asciiOffset
              scale:(CGFloat)scale
            context:(CGContextRef)context
legacyScrollbarWidth:(unsigned int)legacyScrollbarWidth
   rightExtraPoints:(CGFloat)rightExtraPoints
panelReservationPoints:(CGFloat)panelReservationPoints;

// Draw and return immediately, calling completion block after GPU's completion
// block is called.
// enableSetNeedsDisplay should be NO.
// The arg to completion is YES on success and NO if the draw was aborted for lack of resources.
- (void)drawAsynchronouslyInView:(iTermMetalView *)view completion:(void (^)(BOOL))completion;
- (void)expireNonASCIIGlyphs;

// Draw a frame and return the rendered texture. Uses the debug/offscreen rendering path
// so the destination texture is CPU-readable. Blocks until the GPU finishes.
- (nullable id<MTLTexture>)drawAndCaptureInView:(iTermMetalView *)view;

@end

NS_ASSUME_NONNULL_END

