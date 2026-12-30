//
//  iTermTextDrawingHelper.h
//  iTerm2
//
//  Created by George Nachman on 3/9/15.
//
//

#import <Foundation/Foundation.h>
#import "ITAddressBookMgr.h"
#import "iTermColorMap.h"
#import "iTermCursor.h"
#import "iTermTextDrawingHelperDelegate.h"
#import "iTermTimestampDrawHelper.h"
#import "ScreenChar.h"
#import "VT100GraphicRendition.h"
#import "VT100GridTypes.h"

@class iTermAttributedStringBuilder;
@class iTermBoxedBackgroundColorRun;
@class iTermButtonPillInfo;
@class iTermColorMap;
@class iTermColumnGeometry;
@class iTermExternalAttribute;
@class iTermExternalAttributeIndex;
@class iTermFontTable;
@protocol iTermExternalAttributeIndexReading;
@class iTermFindOnPageHelper;
@class iTermKittyImageDraw;
@class iTermKittyLineSet;
@class iTermOffscreenCommandLine;
@class iTermRectArray;
@class iTermSelection;
@class iTermTextExtractor;
@protocol FontProviderProtocol;
@class PTYFontInfo;
@class ScreenCharArray;
@protocol VT100ScreenMarkReading;

typedef NS_ENUM(NSUInteger, iTermMarkIndicatorType) {
    iTermMarkIndicatorTypeSuccess,
    iTermMarkIndicatorTypeError,
    iTermMarkIndicatorTypeOther,

    iTermMarkIndicatorTypeFoldedSuccess,
    iTermMarkIndicatorTypeFoldedError,
    iTermMarkIndicatorTypeFoldedOther
};

typedef struct {
    BOOL valid;
    NSPoint translation;
    NSRect destRect;
    NSRect sourceRect;
} iTermKittyPlaceholderDrawInstructions;

iTermKittyPlaceholderDrawInstructions iTermKittyPlaceholderDrawInstructionsCreate(iTermKittyImageDraw *draw,
                                                                                  NSSize cellSize,
                                                                                  VT100GridCoord sourceCoord,
                                                                                  VT100GridCoord destCoord,
                                                                                  NSPoint point,
                                                                                  unsigned int imageID,
                                                                                  unsigned int placementID,
                                                                                  CGFloat virtualOffset);
// sourceFrame is the part of the image the placement shows, in points with the origin at the
// bottom. Invalid when the cell falls entirely in the letterbox padding around the image.
iTermKittyPlaceholderDrawInstructions iTermKittyPlaceholderDrawInstructionsCreateForSourceFrame(NSRect sourceFrame,
                                                                                                VT100GridSize placementSize,
                                                                                                NSSize cellSize,
                                                                                                VT100GridCoord sourceCoord,
                                                                                                NSPoint point,
                                                                                                CGFloat virtualOffset);
// sourceCoord and point identify the top-left cell of a rectangular span.
iTermKittyPlaceholderDrawInstructions iTermKittyPlaceholderDrawInstructionsForSpan(NSRect sourceFrame,
                                                                                   VT100GridSize placementSize,
                                                                                   NSSize cellSize,
                                                                                   VT100GridCoord sourceCoord,
                                                                                   VT100GridSize span,
                                                                                   NSPoint point,
                                                                                   CGFloat virtualOffset);

// Finds the runs of kitty Unicode placeholder cells in one line, as kitty's
// screen_render_line_graphics does. Start a scanner for each line and pass it the line's
// placeholder cells from left to right; other cells need not be passed, because a cell that is
// not in the column after the previous placeholder cell always starts a new run.
typedef struct {
    // The column of the previous placeholder cell, or -1 when there is none.
    int previousColumn;
    // The previous cell's image id without its most significant byte and its placement id, and
    // the image row, image column and most significant byte that it resolved to.
    unsigned int previousImageIDLowBits;
    unsigned int previousPlacementID;
    int previousImageRow;
    int previousImageColumn;
    int previousImageMSB;
} iTermKittyPlaceholderScanner;

// One placeholder cell as the scanner resolved it. The image row and column count from 0.
typedef struct {
    int imageRow;
    int imageColumn;
    unsigned int imageID;
    unsigned int placementID;
    // Whether this cell starts a new run instead of continuing the previous cell's.
    BOOL startsRun;
} iTermKittyPlaceholderCell;

// A run of placeholder cells in one line that show consecutive columns of one row of an image.
typedef struct {
    int screenColumn;
    int length;
    int imageColumn;
    int imageRow;
    unsigned int imageID;
    unsigned int placementID;
} iTermKittyPlaceholderRun;

void iTermKittyPlaceholderScannerInit(iTermKittyPlaceholderScanner *scanner);

// Resolves the placeholder cell `c` in column `column` of the line. `ea` holds its underline
// color and may be nil. Returns NO, and forgets the previous cell, when `c` is not a placeholder.
// Callers pass only cells whose `image` and `virtualPlaceholder` flags are both set, and test
// those flags themselves before calling: most cells are not placeholders, and rejecting them by
// their flags is what keeps the scan cheap, because this function looks up the cell's string.
BOOL iTermKittyPlaceholderScannerAddCell(iTermKittyPlaceholderScanner *scanner,
                                         const screen_char_t *c,
                                         iTermExternalAttribute *ea,
                                         int column,
                                         iTermKittyPlaceholderCell *cell);


BOOL CheckFindMatchAtIndex(NSData *findMatches, int index);

// Whether a spacing combining mark in the cell after `base` combines with it. Spacing marks
// get their own cell; when the base can host one, the mark is drawn together with the base
// and its own cell draws nothing. ASCII can't combine with a spacing mark, and box-drawing
// characters and images are drawn as paths or bitmaps rather than shaped text, so a mark
// after any of them is drawn on its own. The attributed string builder, the drawability
// check, and the Metal glyph keys must all agree on this or the Metal renderer shapes a
// box-drawing or image string (issue 13073).
BOOL iTermScreenCharCanHostSpacingMark(const screen_char_t *base, BOOL useNativePowerlineGlyphs);

// The smallest x position among the characters in `range`. Underlines and
// strikethroughs start here. On a bidi line positions are visual, so for a
// right-to-left run the range's first character is drawn rightmost.
CGFloat iTermLeftmostStringPosition(const CGFloat *positions, NSRange range);

// Combines adjacent background runs whose text can be drawn together when the
// text color does not depend on the background color. Runs that differ in
// `selected` or `isMatch` are normally kept apart because those change the
// text color. On a bidi or complex-script line (`shapeAcrossHighlightEdges`
// YES) they are combined too, because shaping each part separately breaks an
// Arabic word's joining or a Devanagari conjunct at a selection edge; the
// caller must then decide selection and match colors per cell. The combined
// run is marked selected (or a match) only if all its parts are. Runs beneath
// faint text are combined only if `shapeAcrossFaintEdges` is YES, for the same
// reason on the same lines: faint text is blended with its background, so the
// caller must then find each faint cell's background per cell.
NSArray<iTermBoxedBackgroundColorRun *> *iTermCombineBackgroundRunsForUnprocessedForeground(NSArray<iTermBoxedBackgroundColorRun *> *runs,
                                                                                            BOOL shapeAcrossHighlightEdges,
                                                                                            BOOL shapeAcrossFaintEdges);
NSColor *iTermTextDrawingHelperTextColorForMatch(NSColor *bgColor);

extern const CGFloat iTermOffscreenCommandLineVerticalPadding;
extern const int iTermTextDrawingHelperLineStyleMarkRightInsetCells;
extern const CGFloat iTermCursorGuideAlphaThreshold;

@interface iTermTextDrawingHelper : NSObject

// Holds the current selection, if any.
@property(nonatomic, retain) iTermSelection *selection;

// Color for the cursor guide, if any.
@property(nonatomic, retain) NSColor *cursorGuideColor;

// Image to show as badge.
@property(nonatomic, retain) NSImage *badgeImage;

// Color for selection background when the view is not focused.
@property(nonatomic, retain) NSColor *unfocusedSelectionColor;

// Holds colors.
@property(nonatomic, retain) id<iTermColorMapReading> colorMap;

// Required delegate.
@property(nonatomic, assign) id<iTermTextDrawingHelperDelegate> delegate;

// Size of a cell in pixels.
@property(nonatomic, assign) NSSize cellSize;

// Size of a cell in pixels excluding extra spacing requested by the user.
@property(nonatomic, assign) NSSize cellSizeWithoutSpacing;

// Should diagonal stripes be overlain between background and text?
@property(nonatomic, assign) BOOL showStripes;

// Should ASCII characters be anti-aliased?
@property(nonatomic, assign) BOOL asciiAntiAlias;

// Should non-ASCII characters be anti-aliased?
@property(nonatomic, assign) BOOL nonAsciiAntiAlias;

// Are blinking items (cursor, text) currently visible?
@property(nonatomic, assign) BOOL blinkingItemsVisible;

// The size of the grid in cells.
@property(nonatomic, assign) VT100GridSize gridSize;

// Total number of lines available (scrollback plus screen height).
@property(nonatomic, assign) int numberOfLines;

// Location of the cursor on the screen.
@property(nonatomic, assign) VT100GridCoord cursorCoord;

// Is the cursor configured to blink?
@property(nonatomic, assign) BOOL cursorBlinking;

// The profile's HDR-cursor hint (KEY_HDR_CURSOR). A bright HDR-white cursor is
// used only when this is on, the display has headroom, and the cursor is on a
// dark background; otherwise the cursor draws normally.
@property(nonatomic) BOOL hdrCursorEnabled;

// The profile's requested peak HDR cursor brightness (KEY_HDR_CURSOR_BRIGHTNESS),
// in units of reference white. Clamped to the display's headroom when drawn.
@property(nonatomic) CGFloat hdrCursorBrightness;

// The potential extended dynamic range headroom of the display the view is on, which the HDR
// cursor may use: the largest color component value it can show.
@property(nonatomic, readonly) CGFloat potentialHDRHeadroom;

// The profile's HDR-text hint (KEY_HDR_TEXT). When on, the focused pane's text is
// drawn brighter than white on a display with EDR headroom and a dark background.
// Both renderers draw it.
@property(nonatomic) BOOL hdrTextEnabled;

// The profile's requested HDR text brightness (KEY_HDR_TEXT_BRIGHTNESS), in units
// of reference white. Clamped to the display's headroom when drawn.
@property(nonatomic) CGFloat hdrTextBrightness;

// When YES, a blinking cursor fades smoothly in and out (with dwell times at
// the extremes) instead of toggling abruptly. The durations and curves below
// are honored only when this is YES.
@property(nonatomic) BOOL cursorSmoothBlink;
@property(nonatomic) NSTimeInterval cursorBlinkFadeInDuration;
@property(nonatomic) NSTimeInterval cursorBlinkFadeOutDuration;
// 0=linear, 1=ease in, 2=ease out, 3=ease in-out (iTermCursorBlinkFadeCurve).
@property(nonatomic) NSInteger cursorBlinkFadeInCurve;
@property(nonatomic) NSInteger cursorBlinkFadeOutCurve;
// How long to hold fully visible and fully hidden between fades, in seconds.
@property(nonatomic) NSTimeInterval cursorBlinkVisibleDwell;
@property(nonatomic) NSTimeInterval cursorBlinkHiddenDwell;

// YES while the cursor is blinking and the rendering path should schedule
// another redraw (after cursorBlinkFadeTimeUntilNextFrame seconds).
@property(nonatomic, readonly) BOOL cursorBlinkFadeWantsRedraw;
// Seconds until the next smooth-blink redraw is worthwhile: 0 mid-fade, or the
// remaining dwell time while holding at an extreme.
@property(nonatomic, readonly) NSTimeInterval cursorBlinkFadeTimeUntilNextFrame;

// YES if the cursor is in its blinking state right now (configured to blink,
// window key, session active and first responder, and not recently moved).
- (BOOL)cursorBlinkConditionActive;

// Returns the cursor alpha in [0, 1] for the current point in the smooth-blink
// cycle. `blinking` is the value of cursorBlinkConditionActive. When
// cursorSmoothBlink is NO this returns 1. Has per-frame side effects; call once
// per frame from the active rendering path.
- (CGFloat)cursorBlinkFadeAlphaForBlinking:(BOOL)blinking;

// Should bar/underscore cursors have a shadow?
@property(nonatomic) BOOL cursorShadow;

// Hide cursor when unfocused?
@property(nonatomic) BOOL hideCursorWhenUnfocused;

// Are we in copy mode?
@property(nonatomic, assign) BOOL copyMode;
@property(nonatomic, assign) BOOL copyModeSelecting;

// Location of the copy-mode cursor
@property(nonatomic, assign) VT100GridCoord copyModeCursorCoord;

// Height of the "excess" region between the last line and the bottom of the view.
@property(nonatomic, assign) double excess;

// Total number of lines ever scrolled out of history.
@property(nonatomic, assign) long long totalScrollbackOverflow;

// Should ambiguous-width characters be treated as double-width?
@property(nonatomic, assign) BOOL ambiguousIsDoubleWidth;

// Unicode normalization form to use. In practice, I can't find a way that this is used. We
// don't normalize IME text on input unless there's a combining mark, but I don't know a case where
// adding a combining mark would change a character from narrow to ambiguous width.
@property(nonatomic, assign) iTermUnicodeNormalization normalization;

// Is a background image in use?
@property(nonatomic, assign) BOOL hasBackgroundImage;

// Number of lines of scrollback history.
@property(nonatomic, assign) int numberOfScrollbackLines;

// Should the entire screen have foreground and background swapped?
@property(nonatomic, assign) BOOL reverseVideo;

// Is this view active (receiving user input)?
@property(nonatomic, assign) BOOL textViewIsActiveSession;

// Is the textview the first responder?
@property(nonatomic, assign) BOOL textViewIsFirstResponder;

// Is "smart cursor color" on?
@property(nonatomic, assign) BOOL useSmartCursorColor;

// Is this view in the key window?
@property(nonatomic, assign) BOOL isInKeyWindow;

// Should a box cursor be drawn filled in?
@property(nonatomic, assign) BOOL shouldDrawFilledInCursor;

// Does bold text render as the bright version of a dim ansi color, and also use specified bold color?
@property(nonatomic, assign) BOOL useCustomBoldColor;

// Is this the current text view of the "front" terminal window?
// TODO: This might be the same as textViewIsActiveSession.
@property(nonatomic, assign) BOOL isFrontTextView;

// Background transparency level. Should be 1 if transparency is off for this view.
@property(nonatomic, assign) double transparencyAlpha;

// Is the cursor visible?
@property(nonatomic, assign) BOOL isCursorVisible;

// What kind of cursor to draw.
@property(nonatomic, assign) ITermCursorType cursorType;

// Amount to blend background color over background image, 0-1.
@property(nonatomic, assign) float blend;

// Should transparency not affect background colors other than the default?
@property(nonatomic, assign) BOOL transparencyAffectsOnlyDefaultBackgroundColor;

// Should the cursor guide be shown?
@property(nonatomic, assign) BOOL highlightCursorLine;

// Minimum contrast level, 0-1.
@property(nonatomic, assign) double minimumContrast;

// Should the non-ascii font be used?
@property(nonatomic, assign) BOOL useNonAsciiFont;

// Should text with the blink flag actually blink?
@property(nonatomic, assign) BOOL blinkAllowed;

// Underlined selection range (inclusive of all values), indicating clickable url.
// This is a logical range.
@property(nonatomic, assign) VT100GridAbsWindowedRange underlinedRange;

// If set, the last-modified time of each line on the screen is shown on the right side of the display.
@property(nonatomic) BOOL shouldShowTimestamps;

// If nonzero, make timestamps relative to this time in seconds since reference date.
@property(nonatomic) NSTimeInterval timestampBaseline;

// Amount to shift anti-aliased text by horizontally to simulate bold
@property(nonatomic, assign) CGFloat antiAliasedShift;

// NSTextInputClient support
@property(nonatomic, retain) NSAttributedString *markedText;

// Marked text may have a selection. This gives the range of selected characters.
@property(nonatomic, assign) NSRange inputMethodSelectedRange;

// This gives the range of marked text. Used here to determine if there is marked text.
@property(nonatomic, assign) NSRange inputMethodMarkedRange;

// This gives the number of lines added to the bottom of the frame that do
// not correspond to a line in the _dataSource. They are used solely for
// IME text.
@property(nonatomic, assign) int numberOfIMELines;

// The current time since reference date. Exposed to facilitate testing timestamps.
@property(nonatomic, assign) NSTimeInterval now;

// If set, use GMT timezone for timestamps to make tests locale-independent.
@property(nonatomic, assign) BOOL useTestingTimezone;

// Is the cursor blinking because "Find Cursor" has been activated?
@property(nonatomic, readonly) BOOL blinkingFound;

// Origin in view coordinates of the cursor. Valid only if there is marked text.
@property(nonatomic, readonly) NSPoint imeCursorLastPos;

// Where the cursor is drawn based on current cellSize and cursorCoord, assuming it is a solid rectangle.
@property(nonatomic, readonly) NSRect cursorFrameForSolidRectangle;
@property(nonatomic, readonly) NSColor *cursorColor;
@property(nonatomic, readonly) BOOL cursorIsSolidRectangle;
// Returns YES if cursor is underscore or vertical bar (not block) and cursorIsSolidRectangle is YES.
// Block cursors invert character colors so they can't use smooth slide animation.
@property(nonatomic, readonly) BOOL cursorSupportsSmoothSlide;

// Draw debug info?
@property(nonatomic, assign) BOOL debug;

// Set to YES if part of an animated image was drawn.
@property(nonatomic, assign) BOOL animated;

@property(nonatomic, assign) BOOL isRetina;
@property(nonatomic, assign) BOOL forceAntialiasingOnRetina;

// Draw mark indicators?
@property(nonatomic, assign) BOOL drawMarkIndicators;

// Derive mark indicator colors from the color theme's ANSI palette instead of
// the built-in constants?
@property(nonatomic, assign) BOOL useThemeMarkColors;

// Use light font smoothing?
@property(nonatomic, assign) iTermThinStrokesSetting thinStrokes;

// Change the cursor to indicate that a search is being performed.
@property(nonatomic, assign) BOOL showSearchingCursor;

// Should drop targets be indicated?
@property(nonatomic, assign) BOOL showDropTargets;

// Line number that is being hovered over for drop
@property(nonatomic, assign) int dropLine;

// Lazily loading images that could not be drawn. Contains unique identifiers of iTermImageInfo*s
@property(nonatomic, readonly) NSSet<NSString *> *missingImages;

// Smallest of the baseline offset for the available fonts. Is a negative number.
@property(nonatomic, assign) CGFloat baselineOffset;

// Underline offset to use. Negative.
@property(nonatomic, assign) CGFloat underlineOffset;

// Is bold text allowed? If so, then double struck text may be used when a bold version of the font
// is not available.
@property(nonatomic, assign) BOOL boldAllowed;
@property(nonatomic, assign) BOOL italicAllowed;
@property(nonatomic, strong) id<FontProviderProtocol> fontProvider;

// Version of unicode. Determines character widths.
@property(nonatomic, assign) NSInteger unicodeVersion;

// Are ligatures allowed?
@property(nonatomic, assign) BOOL asciiLigatures;
@property(nonatomic, assign) BOOL nonAsciiLigatures;

// Show the password input cursor?
@property(nonatomic) BOOL passwordInput;

@property(nonatomic) NSRect indicatorFrame;

@property(nonatomic, readonly) iTermTimestampDrawHelper *timestampDrawHelper;

@property(nonatomic, readonly) NSColor *defaultBackgroundColor;
@property(nonatomic, readonly) NSColor *defaultTextColor;
@property(nonatomic, readonly) NSColor *blockHoverColor;

// Does the current ascii font have ligatures? Used to determine if ASCII
// symbols (non-alphanumerics) get to use the fastpath.
@property (nonatomic, readonly) BOOL asciiLigaturesAvailable;

@property (nonatomic, readonly, class) NSColor *successMarkColor;
@property (nonatomic, readonly, class) NSColor *errorMarkColor;
@property (nonatomic, readonly, class) NSColor *otherMarkColor;

// Resolves the color for a mark type. When useThemeColors is YES and a color map
// is provided, the color is taken from the theme's ANSI palette: success uses
// blue (to match the built-in +successMarkColor), other uses yellow, and error
// uses red, so it harmonizes with the current color preset. Otherwise the
// built-in constants above are used.
+ (NSColor *)colorForMarkType:(iTermMarkIndicatorType)type
                     colorMap:(id<iTermColorMapReading>)colorMap
               useThemeColors:(BOOL)useThemeColors;
@property (nonatomic) BOOL useNativePowerlineGlyphs;
@property (nonatomic) CGFloat badgeTopMargin;
@property (nonatomic) CGFloat badgeRightMargin;

@property (nonatomic, readonly) NSColor *blockCursorFillColorRespectingSmartSelection;
@property (nonatomic) BOOL softAlternateScreenMode;
@property (nonatomic, strong) iTermOffscreenCommandLine *offscreenCommandLine;
@property (nonatomic, readonly) NSRect offscreenCommandLineFrame;
@property (nonatomic, readonly) NSColor *offscreenCommandLineBackgroundColor;
@property (nonatomic, readonly) NSColor *offscreenCommandLineOutlineColor;
@property (nonatomic) BOOL useSelectedTextColor;
@property (nonatomic, strong) iTermFontTable *fontTable;
@property (nonatomic) VT100GridRange linesToSuppress;
@property (nonatomic) CGFloat pointsOnBottomToSuppressDrawing;
// NOTE: This is a relative line range.
@property (nonatomic) NSRange selectedCommandRegion;
@property (nonatomic) BOOL selectedCommandHasLineStyleMarks;
@property (nonatomic) BOOL forceRegularBottomMargin;
@property (nonatomic, readonly) NSArray<NSColor *> *selectedCommandOutlineColors;
@property (nonatomic) NSEdgeInsets extraMargins;

// Color for shade over deselected commands
@property (nonatomic, readonly) NSColor *shadeColor;
@property (nonatomic, readonly, copy) NSArray<iTermKittyImageDraw *> *kittyImageDraws;

// Sets the kitty image draws, and the scrollback lines whose Unicode placeholders name the images
// of the screen not shown (nil when there are none), from which the placeholder index is built.
- (void)setKittyImageDraws:(NSArray<iTermKittyImageDraw *> *)kittyImageDraws
placeholderLinesOfHiddenScreen:(iTermKittyLineSet *)placeholderLinesOfHiddenScreen;
@property (nonatomic, copy) NSIndexSet *folds;
@property (nonatomic, readonly) iTermAttributedStringBuilder *attributedStringBuilder;
@property (nonatomic) CGFloat rightExtra;
// Width inside rightExtra reserved for right-gutter panels (drawn outside
// PTYTextView by the gutter controller). Timestamps right-align at the
// inner edge of this reservation rather than at PTYTextView's right edge.
@property (nonatomic) CGFloat panelReservation;
@property (nonatomic) NSRange highlightedBlockLineRange;
@property (nonatomic) VT100MarginColor marginColor;
@property (nonatomic, readonly) NSColor *colorForMargins;

+ (NSColor *)colorForMarkType:(iTermMarkIndicatorType)type;
+ (NSColor *)colorForLineStyleMark:(iTermMarkIndicatorType)type
                   backgroundColor:(NSColor *)bgColor
                          colorMap:(id<iTermColorMapReading>)colorMap
                    useThemeColors:(BOOL)useThemeColors;

+ (NSRect)offscreenCommandLineFrameForVisibleRect:(NSRect)visibleRect
                                         cellSize:(NSSize)cellSize
                                         gridSize:(VT100GridSize)gridSize;

// imageSize: size of image to draw
// destinationRect: rect bounding the region of a scrollview's content view (i.e., very tall view) that's being drawn
// destinationFrameSize: size of the scrollview's content view
// visibleSize: size of visible portion of scrollview
// sourceRectPtr: filled in with source frame to draw from
//
// Returns: destination frame to draw to
+ (NSRect)rectForBadgeImageOfSize:(NSSize)imageSize
             destinationFrameSize:(NSSize)destinationFrameSize
                    sourceRectPtr:(NSRect *)sourceRectPtr
                          margins:(NSEdgeInsets)margins
                 panelReservation:(CGFloat)panelReservation
                   verticalOffset:(CGFloat)verticalOffset;

// Indicates whether the cursor should take its color from the background (if YES) or text color (if NO).
+ (BOOL)cursorUsesBackgroundColorForScreenChar:(screen_char_t)screenChar
                                wantBackground:(BOOL)wantBackgroundColor
                                  reverseVideo:(BOOL)reverseVideo;

+ (NSRect)frameForMarkContainedInRect:(NSRect)container
                             cellSize:(CGSize)cellSize
               cellSizeWithoutSpacing:(CGSize)cellSizeWithoutSpacing
                                scale:(CGFloat)scale;

+ (NSImage *)newImageWithMarkOfColor:(NSColor *)color
                                size:(CGSize)size
                              folded:(BOOL)folded;

+ (NSImage *)newImageWithMarkOfColor:(NSColor *)color
                           pixelSize:(CGSize)size
                              folded:(BOOL)folded;

// Where each column of a line is drawn, as of the last time this was configured, for converting
// between columns and positions in the view. Nil when every column is one cell wide, which is
// always the case unless complex-script words are laid out at their natural width. `line` is a
// data source line number, counting scrollback, and `width` the data source's width now. When it
// isn't the width this was configured with, the row hasn't been drawn at that width (and is a
// different length), so this gives nil. `numberOfLines` is the data source's number of lines now.
// A line at or past it gives nil, unless marked text was drawn on it.
- (iTermColumnGeometry *)naturalWidthGeometryForLineNumber:(int)line
                                                     width:(int)width
                                             numberOfLines:(int)numberOfLines;

// Like -naturalWidthGeometryForLineNumber:width:numberOfLines:, but for the data source's own line,
// as an offscreen render such as a screenshot draws it: without the sticky command line or marked
// text in place of it.
- (iTermColumnGeometry *)naturalWidthGeometryForDataSourceLineNumber:(int)line
                                                               width:(int)width
                                                       numberOfLines:(int)numberOfLines;

// Updates self.blinkingFound.
- (void)drawTextViewContentInRect:(NSRect)rect
                         rectsPtr:(const NSRect *)rectArray
                        rectCount:(NSInteger)rectCount
                    virtualOffset:(CGFloat)virtualOffset;

// If timestamps are to be shown, call this just before drawing.
- (void)createTimestampDrawingHelperWithFontInfo:(PTYFontInfo *)fontInfo;

// Draw timestamps.
- (void)drawTimestampsWithVirtualOffset:(CGFloat)virtualOffset;
- (void)drawOffscreenCommandLineWithVirtualOffset:(CGFloat)virtualOffset;

- (VT100GridCoordRange)coordRangeForRect:(NSRect)rect;

- (CGFloat)yOriginForUnderlineForFont:(NSFont *)font yOffset:(CGFloat)yOffset cellHeight:(CGFloat)cellHeight;
- (CGFloat)yOriginForStrikethroughForFont:(NSFont *)font yOffset:(CGFloat)yOffset cellHeight:(CGFloat)cellHeight;

- (CGFloat)underlineThicknessForFont:(NSFont *)font;
- (CGFloat)strikethroughThicknessForFont:(NSFont *)font;
- (NSRange)underlinedRangeOnLine:(long long)row;

- (void)updateCachedMetrics;
- (NSArray<iTermTerminalButton *> *)updateButtonFrames;
- (iTermRectArray *)buttonsBackgroundRects;
- (NSArray<iTermButtonPillInfo *> *)buttonPillInfos;
- (NSRange)rangeOfVisibleRows;
- (VT100GridCoord)coordinateByTransformingScreenCoordinateForRTL:(VT100GridCoord)nominal;
// copyModeCursorCoord is logical. This is where it is drawn: the same line,
// with the column mapped through the line's bidi table.
- (VT100GridCoord)visualCopyModeCursorCoord;
// Whether the copy-mode cursor is drawn two cells wide: whether the character stored in its
// cell, at its logical column, is double width.
- (BOOL)copyModeCursorIsDoubleWidth;
- (void)didFinishSetup;

// Configure cached metrics for offscreen rendering without calling delegate methods.
// Use this when rendering to an offscreen bitmap where the delegate's geometry is different.
- (void)configureForOffscreenRenderingWithFrame:(NSRect)frame
                                    visibleRect:(NSRect)visibleRect;
- (void)configureForOffscreenRenderingWithFrame:(NSRect)frame
                                    visibleRect:(NSRect)visibleRect
                                   boundingRect:(NSRect)boundingRect;

@end

// Exposed for tests: the legacy renderer asks for this color, the one the text pass draws the
// character under the cursor in, only while a block cursor fades with Smooth Blink, so a test can
// tell whether a frame takes that path.
@interface iTermTextDrawingHelper (Testing)
- (NSColor *)displayedTextColorOfCursorCell;

// Whether text in `foregroundColor` over `backgroundColor` is drawn with thin strokes under the
// helper's thin strokes setting. Exposed so a test can check the decision the text pass makes.
- (BOOL)useThinStrokesAgainstBackgroundColor:(NSColor *)backgroundColor
                             foregroundColor:(CGColorRef)foregroundColor;

// The cells around the cursor that Smart Cursor Color contrasts with.
- (iTermCursorNeighbors)cursorNeighbors;
@end

NS_INLINE BOOL iTermTextDrawingHelperIsCharacterDrawable(const screen_char_t *const c,
                                                         const screen_char_t *const predecessor,
                                                         BOOL isStringifiable,
                                                         BOOL blinkingItemsVisible,
                                                         BOOL blinkAllowed,
                                                         BOOL preferSpeedToFullLigatureSupport,
                                                         BOOL isURL,
                                                         BOOL useNativePowerlineGlyphs) {
    const unichar code = c->code;
    if (c->image) {
        return YES;
    }
    if (c->invisible) {
        return NO;
    }
    if (!c->complexChar) {
        if ((code >= ITERM2_PRIVATE_BEGIN && code <= ITERM2_PRIVATE_END) ||
            code < ' ') {
            return NO;
        } else if (preferSpeedToFullLigatureSupport &&
                   code == ' ' &&
                   !c->underline &&
                   !c->strikethrough &&
                   !isURL) {
            return NO;
        }
    } else if (predecessor && ComplexCharCodeIsSpacingCombiningMark(c->code)) {
        if (iTermScreenCharCanHostSpacingMark(predecessor, useNativePowerlineGlyphs)) {
            // The predecessor draws this spacing combining mark, so its own cell draws nothing.
            return NO;
        }
    }
    if (blinkingItemsVisible || !(blinkAllowed && c->blink)) {
        // This char is either not blinking or during the "on" cycle of the
        // blink. It should be drawn.

        if (c->complexChar) {
            // TODO: Not all composed/surrogate pair grapheme clusters are drawable
            return isStringifiable;
        } else {
            // Non-complex char
            // TODO: There are other spaces in unicode that should be supported.
            return (code != 0 &&
                    code != '\t' &&
                    !(code >= ITERM2_PRIVATE_BEGIN && code <= ITERM2_PRIVATE_END));

        }
    } else {
        // Character hidden because of blinking.
        return NO;
    }
}
