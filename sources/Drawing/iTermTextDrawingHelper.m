//
//  iTermTextDrawingHelper.m
//  iTerm2
//
//  Created by George Nachman on 3/9/15.
//
//

#import "iTermTextDrawingHelper.h"

#import "charmaps.h"
#import "CVector.h"
#import "DebugLogging.h"
#import "iTermMalloc.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermAttributedStringBuilder.h"
#import "iTermCursorBlinkFadeAnimator.h"
#import "iTermAttributedStringProxy.h"
#import "iTermBackgroundColorRun.h"
#import "iTermBoxDrawingBezierCurveFactory.h"
#import "iTermColorMap.h"
#import "iTermController.h"
#import "iTermCoreTextLineRenderingHelper.h"
#import "iTermFindCursorView.h"
#import "iTermGraphicsUtilities.h"
#import "iTermHDRText.h"
#import "iTermImageInfo.h"
#import "iTermIndicatorsHelper.h"
#import "iTermMutableAttributedStringBuilder.h"
#import "iTermPreciseTimer.h"
#import "iTermPreferences.h"
#import "iTermSelection.h"
#import "iTermTextExtractor.h"
#import "iTermTimestampDrawHelper.h"
#import "iTermVirtualOffset.h"
#import "NSArray+iTerm.h"
#import "NSCharacterSet+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSFont+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSMutableAttributedString+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSStringITerm.h"
#import "NSView+iTerm.h"
#import "PTYFontInfo.h"
#import "RegexKitLite.h"
#import "ScreenCharArray.h"
#import "VT100ScreenMark.h"
#import "VT100Terminal.h"  // TODO: Remove this dependency

#define MEDIAN(min_, mid_, max_) MAX(MIN(mid_, max_), min_)

const CGFloat iTermCursorGuideAlphaThreshold = 0.3;
static const int kBadgeMargin = 4;
const CGFloat iTermOffscreenCommandLineVerticalPadding = 8.0;

extern void CGContextSetFontSmoothingStyle(CGContextRef, int);
extern int CGContextGetFontSmoothingStyle(CGContextRef);
const int iTermTextDrawingHelperLineStyleMarkRightInsetCells = 15;

typedef struct {
    BOOL initialized;
    CGImageRef alphaMask;
} iTermUnderlineContext;

BOOL iTermScreenCharCanHostSpacingMark(const screen_char_t *base, BOOL useNativePowerlineGlyphs) {
    if (base->image) {
        return NO;
    }
    if (!base->complexChar && base->code < 128) {
        return NO;
    }
    const UTF32Char code = base->complexChar ? BaseCharacterForComplexChar(base->code) : base->code;
    NSCharacterSet *boxSet =
        [iTermBoxDrawingBezierCurveFactory boxDrawingCharactersWithBezierPathsIncludingPowerline:useNativePowerlineGlyphs];
    return ![boxSet longCharacterIsMember:code];
}

CGFloat iTermLeftmostStringPosition(const CGFloat *positions, NSRange range) {
    if (range.length == 0) {
        return positions[range.location];
    }
    CGFloat result = positions[range.location];
    for (NSUInteger i = range.location + 1; i < NSMaxRange(range); i++) {
        result = MIN(result, positions[i]);
    }
    return result;
}

BOOL CheckFindMatchAtIndex(NSData *findMatches, int index) {
    int theIndex = index / 8;
    int mask = 1 << (index & 7);
    const char *matchBytes = findMatches.bytes;
    return !!(theIndex < [findMatches length] && (matchBytes[theIndex] & mask));
}

@interface iTermTextDrawingHelper() <iTermCursorDelegate, iTermAttributedStringBuilderDelegate>
@end

enum {
    TIMER_TOTAL_DRAW_RECT,
    TIMER_CONSTRUCT_BACKGROUND_RUNS,
    TIMER_DRAW_BACKGROUND,

    TIMER_STAT_CONSTRUCTION,
    TIMER_STAT_BUILD_MUTABLE_ATTRIBUTED_STRING,
    TIMER_ATTRS_FOR_CHAR,
    TIMER_SHOULD_SEGMENT,
    TIMER_ADVANCES,
    TIMER_COMBINE_ATTRIBUTES,
    TIMER_UPDATE_BUILDER,
    TIMER_STAT_DRAW,
    TIMER_BETWEEN_CALLS_TO_DRAW_RECT,


    TIMER_STAT_MAX
};

typedef NS_ENUM(NSUInteger, iTermBackgroundDrawingMode) {
    iTermBackgroundDrawingModeDefault,
    iTermBackgroundDrawingModeOmitTransparent,
    iTermBackgroundDrawingModeOnlyTransparent,
};

static CGFloat iTermTextDrawingHelperAlphaValueForDefaultBackgroundColor(BOOL hasBackgroundImage,
                                                                         BOOL enableBlending,
                                                                         BOOL reverseVideo,
                                                                         CGFloat transparencyAlpha,
                                                                         CGFloat blend);
@implementation iTermTextDrawingHelper {
    // Finds the virtual placement that Unicode placeholder cells show. Built when
    // kittyImageDraws is set.
    iTermKittyPlaceholderDrawIndex *_kittyPlaceholderDrawIndex;
    // kittyImageDraws with the draws relative to a virtual placement put in their place for the
    // frame being drawn. Set by -drawRanges:count:origin:boundingRect:visibleLines:virtualOffset:.
    NSArray<iTermKittyImageDraw *> *_positionedKittyImageDraws;
    // The alpha the cursor being drawn fades with, or 1 when no cursor is being drawn.
    CGFloat _cursorFadeAlpha;
    // The smooth blink's alpha for the frame being drawn and whether the cursor is drawn in it,
    // decided once at the start of the frame so that the text pass and the cursor agree.
    CGFloat _frameCursorFadeAlpha;
    BOOL _frameCursorDrawn;
    // Whether the frame being drawn leaves the cursor's cell out of the text pass because a block
    // cursor fades in it with Smooth Blink and draws the character there itself, and the cell's
    // rect, which covers both cells of a double-width character.
    BOOL _cursorCellLeftOutForFade;
    NSRect _leftOutCursorCellRect;
    // The logical column of the character shown in that cell, which differs from the cursor's
    // own column on a line with right-to-left text.
    int _leftOutCursorCellLogicalColumn;
    // Set while a fading block cursor's character is to be drawn over a copy of that character
    // in its own colors, so that it is composited over it instead of replacing it.
    BOOL _cursorCharacterOverOpaqueText;
    // The background color of the cell under the cursor being drawn, processed and before
    // processing, as the text pass gets them for that cell.
    NSColor *_cursorCellBackgroundColor;
    NSColor *_cursorCellUnprocessedBackgroundColor;
    NSColor *_cursorCellProcessedBackgroundColorForText;
    // Whether the fill of the block cursor being drawn was redone for a fade over a kitty image.
    BOOL _cursorFadeRedone;
    // While drawing with marked text: where it goes, and the rows it's on, by line number, with
    // it written in. -lineAtIndex:isFirst: returns these, so the rows are drawn like any other.
    iTermMarkedTextLayout *_markedTextLayout;

    NSFont *_cachedFont;
    CGFontRef _cgFont;

    // HDR text for the current draw: the linear brightness multiplier (1 for normal
    // text) and the display's potential headroom. Set by -updateHDRTextGain.
    CGFloat _hdrTextGain;
    CGFloat _hdrTextHeadroom;
    // YES while -drawCharacterAt:... draws the character on a filled block cursor. That method
    // has already chosen the HDR text gain for the cursor's cell, so
    // -drawMultipartAttributedString:... must not reset it to 1 because the color the character
    // is drawn over (the cell's background mixed toward the cursor's fill) is light.
    BOOL _hdrTextGainDecidedForCursorCell;

    // Last position of blinking cursor
    VT100GridCoord _oldCursorPosition;

    // Used by -prepareCursorForFrame to remember the last time the cursor moved to avoid drawing a
    // blinked-out cursor while it's moving.
    NSTimeInterval _lastTimeCursorMoved;

    BOOL _blinkingFound;

    // Set while drawing an HDR cursor so its character is rendered bold, keeping
    // it legible over the much-brighter-than-white block.
    BOOL _drawBoldCursorCharacter;

    // Drives the smooth cursor blink fade. Lazily created.
    iTermCursorBlinkFadeAnimator *_blinkFadeAnimator;

    // Line attribute of the line currently being drawn. Used to apply 2x
    // scaling for double-width lines in the text drawing methods.
    iTermLineAttribute _currentLineAttribute;

    // Frame of the view we're drawing into.
    NSRect _frame;

    // The -visibleRect of the view we're drawing into.
    NSRect _visibleRectExcludingTopMargin;
    NSRect _visibleRectIncludingTopMargin;

    NSSize _scrollViewContentSize;
    NSRect _scrollViewDocumentVisibleRect;
    NSRect _offscreenBoundingRect;
    BOOL _offscreen;

    // Pattern for background stripes
    NSImage *_backgroundStripesImage;

    NSMutableSet<NSString *> *_missingImages;

    iTermPreciseTimerStats _stats[TIMER_STAT_MAX];
    CGFloat _baselineOffset;

    // The cache we're using now.
    NSMutableDictionary<iTermAttributedStringProxy *, id> *_lineRefCache;

    // The cache we'll use next time.
    NSMutableDictionary<iTermAttributedStringProxy *, id> *_replacementLineRefCache;

    BOOL _preferSpeedToFullLigatureSupport;
    BOOL _lowFiCombiningMarks;
    NSMutableDictionary<NSNumber *, NSImage *> *_cachedMarks;
    NSInteger _cachedMarksColorMapGeneration;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _hdrCursorBrightness = iTermHDRCursorMaximumBrightness;
        _hdrTextBrightness = iTermHDRTextDefaultBrightness;
        _cursorFadeAlpha = 1.0;
        iTermPreciseTimerStatsInit(&_stats[TIMER_TOTAL_DRAW_RECT], "Total drawRect");
        iTermPreciseTimerStatsInit(&_stats[TIMER_CONSTRUCT_BACKGROUND_RUNS], "Construct BG runs");
        iTermPreciseTimerStatsInit(&_stats[TIMER_DRAW_BACKGROUND], "Draw BG");

        iTermPreciseTimerStatsInit(&_stats[TIMER_STAT_CONSTRUCTION], "Construction");
        iTermPreciseTimerStatsInit(&_stats[TIMER_STAT_BUILD_MUTABLE_ATTRIBUTED_STRING], "Build attr strings");
        iTermPreciseTimerStatsInit(&_stats[TIMER_STAT_DRAW], "Drawing");

        iTermPreciseTimerStatsInit(&_stats[TIMER_ATTRS_FOR_CHAR], "Compute Attrs");
        iTermPreciseTimerStatsInit(&_stats[TIMER_SHOULD_SEGMENT], "Segment");
        iTermPreciseTimerStatsInit(&_stats[TIMER_UPDATE_BUILDER], "Update Builder");
        iTermPreciseTimerStatsInit(&_stats[TIMER_COMBINE_ATTRIBUTES], "Combine Attrs");
        iTermPreciseTimerStatsInit(&_stats[TIMER_ADVANCES], "Advances");
        iTermPreciseTimerStatsInit(&_stats[TIMER_BETWEEN_CALLS_TO_DRAW_RECT], "Between calls");

        _missingImages = [[NSMutableSet alloc] init];
        _lineRefCache = [[NSMutableDictionary alloc] init];
        _replacementLineRefCache = [[NSMutableDictionary alloc] init];
        _cachedMarks = [[NSMutableDictionary alloc] init];

        iTermAttributedStringBuilderStatsPointers pointers = {
            .attrsForChar = &_stats[TIMER_ATTRS_FOR_CHAR],
            .shouldSegment = &_stats[TIMER_SHOULD_SEGMENT],
            .buildMutableAttributedString = &_stats[TIMER_STAT_BUILD_MUTABLE_ATTRIBUTED_STRING],
            .combineAttributes = &_stats[TIMER_COMBINE_ATTRIBUTES],
            .updateBuilder = &_stats[TIMER_UPDATE_BUILDER],
            .advances = &_stats[TIMER_ADVANCES],
        };
        _attributedStringBuilder = [[iTermAttributedStringBuilder alloc] initWithStats:pointers];
        // The GPU renderer's per-frame builders get this through -copySettingsFrom:.
        _attributedStringBuilder.naturalWidthGeometryCache = [[iTermNaturalWidthGeometryCache alloc] init];
    }
    return self;
}

- (void)dealloc {
    if (_cgFont) {
        CFRelease(_cgFont);
    }
}

#pragma mark - Accessors

- (void)setUnderlinedRange:(VT100GridAbsWindowedRange)underlinedRange {
    if (VT100GridAbsWindowedRangeEquals(underlinedRange, _underlinedRange)) {
        return;
    }
    DLog(@"Update underlined range of %@ to %@", self.delegate, VT100GridAbsWindowedRangeDescription(underlinedRange));
    _underlinedRange = underlinedRange;
}

#pragma mark - Drawing: General

- (void)didFinishSetup {
    [_attributedStringBuilder setColorMap:_colorMap
                             reverseVideo:_reverseVideo
                          minimumContrast:_minimumContrast
                                    zippy:self.zippy
                  asciiLigaturesAvailable:_asciiLigaturesAvailable
                           asciiLigatures:_asciiLigatures
         preferSpeedToFullLigatureSupport:_preferSpeedToFullLigatureSupport
                      lowFiCombiningMarks:_lowFiCombiningMarks
                                 cellSize:_cellSize
                     blinkingItemsVisible:_blinkingItemsVisible
                             blinkAllowed:_blinkAllowed
                          useNonAsciiFont:_useNonAsciiFont
                           asciiAntiAlias:_asciiAntiAlias
                        nonAsciiAntiAlias:_nonAsciiAntiAlias
                                 isRetina:_isRetina
                forceAntialiasingOnRetina:_forceAntialiasingOnRetina
                              boldAllowed:_boldAllowed
                            italicAllowed:_italicAllowed
                        nonAsciiLigatures:_nonAsciiLigatures
                 useNativePowerlineGlyphs:_useNativePowerlineGlyphs
                             fontProvider:_fontProvider
                                fontTable:_fontTable
                                 delegate:self];
}

- (void)drawTextViewContentInRect:(NSRect)rect
                         rectsPtr:(const NSRect *)rectArray
                        rectCount:(NSInteger)rectCount
                    virtualOffset:(CGFloat)virtualOffset {
    DLog(@"begin drawRect:%@ in view %@", [NSValue valueWithRect:rect], _delegate);
    [self updateHDRTextGain];
    _debug = [iTermAdvancedSettingsModel showDirtyRectsInLegacyRenderer];
    if (_debug) {
        [[NSColor redColor] set];
        iTermRectFill(rect, virtualOffset);
    }
    // If there are two or more rects that need display, the OS will pass in |rect| as the smallest
    // bounding rect that contains them all. Luckily, we can get the list of the "real" dirty rects
    // and they're guaranteed to be disjoint. So draw each of them individually.
    [self startTiming];
    [self prepareMarkedText];

    if (![NSView iterm_takingSnapshot]) {
        // Issue 9352 - you have to clear the surface or else you can get artifacts. However, doing
        // so breaks taking a snapshot! FB9025520
        [[NSColor clearColor] set];
        iTermRectFillUsingOperation(rect, NSCompositingOperationCopy, virtualOffset);
    }

    const int haloWidth = 4;
    NSInteger yLimit = [self drawableLineLimit];

    VT100GridCoordRange boundingCoordRange = [self visualCoordRangeForRect:rect];
    DLog(@"BEFORE: boundingCoordRange=%@", VT100GridCoordRangeDescription(boundingCoordRange));
    NSRange visibleLines = [self rangeOfVisibleRows];

    // Start at 0 because ligatures can draw incorrectly otherwise. When a font has a ligature for
    // -> and >-, then a line like ->->-> needs to start at the beginning since drawing only a
    // suffix of it could draw a >- ligature at the start of the range being drawn. Issue 5030.
    boundingCoordRange.start.x = 0;
    boundingCoordRange.start.y = MAX(MAX(0, boundingCoordRange.start.y - 1), visibleLines.location);
    boundingCoordRange.end.x = MIN(_gridSize.width, boundingCoordRange.end.x + haloWidth);
    boundingCoordRange.end.y = MIN(yLimit, boundingCoordRange.end.y + 1);
    DLog(@"AFTER: boundingCoordRange=%@", VT100GridCoordRangeDescription(boundingCoordRange));

    int numRowsInRect = MAX(0, boundingCoordRange.end.y - boundingCoordRange.start.y);
    if (numRowsInRect == 0) {
        DLog(@"No rows in rect given bounding coord range %@", VT100GridCoordRangeDescription(boundingCoordRange));
        [self clearMarkedText];
        return;
    }
    // X ranges to draw for each line.
    NSMutableData *store = [NSMutableData dataWithLength:numRowsInRect * sizeof(NSRange)];
    NSRange *ranges = (NSRange *)store.mutableBytes;
    for (int i = 0; i < rectCount; i++) {
        VT100GridCoordRange coordRange = [self visualCoordRangeForRect:rectArray[i]];
        DLog(@"Have to draw rect %@ (%@)", NSStringFromRect(rectArray[i]), VT100GridCoordRangeDescription(coordRange));
        int coordRangeMinX = 0;
        int coordRangeMaxX = MIN(_gridSize.width, coordRange.end.x + haloWidth);

        for (int j = 0; j < numRowsInRect; j++) {
            NSRange gridRange = ranges[j];
            if (gridRange.location == 0 && gridRange.length == 0) {
                ranges[j].location = coordRangeMinX;
                ranges[j].length = coordRangeMaxX - coordRangeMinX;
            } else {
                const int min = MIN(gridRange.location, coordRangeMinX);
                const int max = MAX(gridRange.location + gridRange.length, coordRangeMaxX);
                ranges[j].location = min;
                ranges[j].length = max - min;
            }
//            NSLog(@"Set range on line %d to %@", j + boundingCoordRange.start.y, NSStringFromRange(ranges[j]));
        }
    }

    [NSGraphicsContext saveGraphicsState];
    [self drawRanges:ranges
               count:numRowsInRect
              origin:boundingCoordRange.start
        boundingRect:_offscreen ? _offscreenBoundingRect : _scrollViewDocumentVisibleRect
        visibleLines:visibleLines
       virtualOffset:virtualOffset];

    if (_selectedCommandRegion.length > 0) {
        [self drawOutlineAroundSelectedCommand:virtualOffset];
        [self drawShadeOverNonSelectedCommands:virtualOffset];
    }

    if (_showDropTargets) {
        [self drawDropTargetsWithVirtualOffset:virtualOffset];
    }
    [NSGraphicsContext restoreGraphicsState];

    [self stopTiming];

    iTermPreciseTimerPeriodicLog(@"drawRect", _stats, sizeof(_stats) / sizeof(*_stats), 5, [iTermAdvancedSettingsModel logDrawingPerformance], nil, nil);

    if (_debug) {
        NSColor *c = [NSColor colorWithCalibratedRed:(rand() % 255) / 255.0
                                               green:(rand() % 255) / 255.0
                                                blue:(rand() % 255) / 255.0
                                               alpha:1];
        [c set];
        iTermFrameRect(rect, virtualOffset);
    }

    // Release cached CTLineRefs from the last set of drawings and update them with the new ones.
    // This keeps us from having too many lines cached at once.
    _lineRefCache = _replacementLineRefCache;
    _replacementLineRefCache = [[NSMutableDictionary alloc] init];
    [self clearMarkedText];

    DLog(@"end drawRect:%@ in view %@", [NSValue valueWithRect:rect], _delegate);
}

- (NSInteger)numberOfEquivalentBackgroundColorLinesInRunArrays:(NSArray<iTermBackgroundColorRunsInLine *> *)backgroundRunArrays
                                                     fromIndex:(NSInteger)startIndex {
    NSInteger count = 1;
    iTermBackgroundColorRunsInLine *reference = backgroundRunArrays[startIndex];
    for (NSInteger i = startIndex + 1; i < backgroundRunArrays.count; i++) {
        // Rows drawn as one rectangle must also have their columns in the same places. The
        // geometry cache gives rows with the same content the same geometry object.
        if (backgroundRunArrays[i].columnGeometry != reference.columnGeometry ||
            ![backgroundRunArrays[i].array isEqualToArray:reference.array]) {
            break;
        }
        ++count;
    }
    return count;
}

static iTermColumnGeometry *iTermNaturalWidthGeometryForLine(iTermAttributedStringBuilder *builder,
                                                            const screen_char_t *line,
                                                            int width,
                                                            NSRange complexRange,
                                                            iTermBidiDisplayInfo *bidiInfo,
                                                            iTermLineAttribute lineAttribute,
                                                            id<iTermExternalAttributeIndexReading> eaIndex);

// Works out the row's complex range and natural-width geometry once, for both the background and
// text passes. `line` must be the full-width row the text pass draws.
- (void)setShapingOfRuns:(iTermBackgroundColorRunsInLine *)runs
                    line:(const screen_char_t *)line
                bidiInfo:(iTermBidiDisplayInfo *)bidiInfo
                metadata:(iTermImmutableMetadata)metadata {
    // A row with RTL text but no bidi info (bidi is off) is not reordered, so it can still be
    // laid out at natural width, as on the GPU renderer.
    runs.complexRange = bidiInfo ? NSMakeRange(NSNotFound, 0) : iTermRangeOfCellsNeedingShaping(line, _gridSize.width);
    runs.columnGeometry = iTermNaturalWidthGeometryForLine(_attributedStringBuilder,
                                                           line,
                                                           _gridSize.width,
                                                           runs.complexRange,
                                                           bidiInfo,
                                                           metadata.lineAttribute,
                                                           iTermImmutableMetadataGetExternalAttributesIndex(metadata));
}

// NOTE: This will set a clip rect on the graphics state if pointsOnBottomToSuppressDrawing is positive.
// The caller must restoreGraphicsState after this returns in that case.
- (void)drawRanges:(NSRange *)ranges
             count:(NSInteger)numRanges
            origin:(VT100GridCoord)origin
      boundingRect:(NSRect)boundingRect
      visibleLines:(NSRange)visibleLines
     virtualOffset:(CGFloat)virtualOffset {
    // Configure graphics
    [[NSGraphicsContext currentContext] setCompositingOperation:NSCompositingOperationCopy];

    _blinkingFound = NO;
    _cursorCellUnprocessedBackgroundColor = nil;
    _cursorCellProcessedBackgroundColorForText = nil;
    [self prepareCursorForFrame];

    NSMutableArray<iTermBackgroundColorRunsInLine *> *backgroundRunArrays = [NSMutableArray array];
    [self positionKittyImageDrawsForVisibleLines:visibleLines];

    for (NSInteger i = 0; i < numRanges; i++) {
        const int line = origin.y + i;
        if (line >= NSMaxRange(visibleLines)) {
            continue;
        }
        iTermPreciseTimerStatsStartTimer(&_stats[TIMER_CONSTRUCT_BACKGROUND_RUNS]);
        NSRange charRange = ranges[i];
        // We work hard to paint all the backgrounds first and then all the foregrounds. The reason this
        // is necessary is because sometimes a glyph is larger than its cell. Some fonts draw narrow-
        // width characters as full-width, some combining marks (e.g., combining enclosing circle) are
        // necessarily larger than a cell, etc. For example, see issue 3446.
        //
        // By drawing characters after backgrounds and also drawing an extra "ring" of characters just
        // outside the clipping region, we allow oversize characters to draw outside their bounds
        // without getting painted-over by a background color. Of course if a glyph extends more than
        // one full cell outside its bounds, it will still get overwritten by a background sometimes.

        // First, find all the background runs. The outer array (backgroundRunArrays) will have one
        // element per line. That element (a PTYTextViewBackgroundRunArray) contains the line number,
        // y origin, and an array of PTYTextViewBackgroundRunBox objects.
        const double y = line * _cellSize.height;
        // An array of PTYTextViewBackgroundRunArray objects (one element per line).

//        NSLog(@"Draw line %d at %f", line, y);
        NSData *matches = [_delegate drawingHelperMatchesOnLine:line];
        // Everything below reads a full row.
        NS_VALID_UNTIL_END_OF_SCOPE ScreenCharArray *paddedOffscreenCommandLine = nil;
        const screen_char_t *theLine = [self fullWidthLineAtIndex:line
                                                          storage:&paddedOffscreenCommandLine];
        NSIndexSet *selectedIndexes =
            [_selection selectedIndexesIncludingTabFillersInAbsoluteLine:line + _totalScrollbackOverflow];

        if ([self canDrawLine:line]) {
            iTermImmutableMetadata metadata = [self metadataOnLine:line];
            iTermBidiDisplayInfo *bidiInfo = metadata.rtlFound ? [self bidiInfoForLine:line] : nil;
            iTermBackgroundColorRunsInLine *runsInLine =
            [iTermBackgroundColorRunsInLine backgroundRunsInLine:theLine
                                                      lineLength:_gridSize.width
                                                sourceLineNumber:line
                                               displayLineNumber:line
                                                 selectedIndexes:selectedIndexes
                                                     withinRange:charRange
                                                         matches:matches
                                                        anyBlink:&_blinkingFound
                                                               y:y
                                                            bidi:bidiInfo
                                                         eaIndex:[self externalAttributesOnLine:line]
                                                        darkMode:_colorMap.backgroundIsDark];
            [self setShapingOfRuns:runsInLine line:theLine bidiInfo:bidiInfo metadata:metadata];
            [backgroundRunArrays addObject:runsInLine];
        } else {
            [backgroundRunArrays addObject:[iTermBackgroundColorRunsInLine defaultRunOfLength:_gridSize.width
                                                                                          row:line
                                                                                            y:y]];
        }
        iTermPreciseTimerStatsMeasureAndAccumulate(&_stats[TIMER_CONSTRUCT_BACKGROUND_RUNS]);
    }

    iTermPreciseTimerStatsStartTimer(&_stats[TIMER_DRAW_BACKGROUND]);
    // If a background image is in use, draw the whole rect at once.
    const BOOL enableBlending = !iTermTextIsMonochrome() || [NSView iterm_takingSnapshot];
    if (_hasBackgroundImage && enableBlending) {
        [self.delegate drawingHelperDrawBackgroundImageInRect:boundingRect
                                       blendDefaultBackground:NO
                                                virtualOffset:virtualOffset];
    }

    [NSGraphicsContext saveGraphicsState];
    [self clipOutSuppressedBottomIfNeeded:virtualOffset];

    // The background runs are numbered by absolute line, like the cursor's row below.
    const int cursorY = self.cursorCoord.y + _numberOfScrollbackLines;

    NSColor *cursorBackgroundColor;
    if ([self haveAnyImagesUnderText]) {
        if ([self blendManually]) {
            [self drawBackgroundRunArrays:backgroundRunArrays
                                  cursorY:-1
                              drawingMode:iTermBackgroundDrawingModeOnlyTransparent
                            virtualOffset:virtualOffset];
        }
        // Negative z-index values below INT32_MIN/2 (-1,073,741,824) will be drawn under cells with
        // non-default background colors
        // Kitty has an insane bug where it treats ansi colors that happen to have the same rgb value
        // as the default background color the same as the default background color.
        [self drawKittyImagesInLayer:iTermKittyImageLayerBelowCellBackgrounds
                       virtualOffset:virtualOffset];
        cursorBackgroundColor = [self drawBackgroundRunArrays:backgroundRunArrays
                                                      cursorY:cursorY
                                                  drawingMode:iTermBackgroundDrawingModeOmitTransparent
                                                virtualOffset:virtualOffset];
    } else {
        cursorBackgroundColor = [self drawBackgroundRunArrays:backgroundRunArrays
                                                      cursorY:cursorY
                                                  drawingMode:iTermBackgroundDrawingModeDefault
                                                virtualOffset:virtualOffset];
    }
    // Images with negative z-index values from -1,073,741,824 up are drawn under the text and over
    // the cells' background colors. Images with z-index 0, the default, or more are drawn over
    // the text further below, as in kitty.
    [self drawKittyImagesInLayer:iTermKittyImageLayerUnderText
                   virtualOffset:virtualOffset];
    // The images that kitty Unicode placeholder cells show are drawn over those images and under
    // the badge, the broadcast stripes, a cursor guide below the text, underline and bar cursors
    // and the text. A block cursor draws them again inside itself.
    [self drawKittyPlaceholderImagesForBackgroundRunArrays:backgroundRunArrays
                                             virtualOffset:virtualOffset];

    iTermPreciseTimerStatsMeasureAndAccumulate(&_stats[TIMER_DRAW_BACKGROUND]);
    [NSGraphicsContext restoreGraphicsState];

    // Draw default background color over the line under the last drawn line so the tops of
    // characters aren't visible there. If there is an IME, that could be many lines tall.
    [self drawExcessWithVirtualOffset:virtualOffset];

    [NSGraphicsContext saveGraphicsState];
    [self clipOutSuppressedBottomIfNeeded:virtualOffset];

    // Draw other background-like stuff that goes behind text.
    [self drawAccessoriesInRect:boundingRect
                  virtualOffset:virtualOffset];
    const BOOL shouldDrawCursorGuideBelowText = !self.useNativePowerlineGlyphs || _cursorGuideColor.alphaComponent > iTermCursorGuideAlphaThreshold;
    if (shouldDrawCursorGuideBelowText) {
        [self drawCursrGuideIfNeededInRect:boundingRect
                             virtualOffset:virtualOffset];
    }
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];

    // At a password prompt the key image replaces the cursor. Like a block cursor, it is drawn
    // after the text, whatever the cursor's type, and gets no outline.
    const BOOL drawCursorBeforeText = ((_cursorType == CURSOR_UNDERLINE || _cursorType == CURSOR_VERTICAL) &&
                                       !_passwordInput);
    iTermCursor *cursor = nil;
    if (drawCursorBeforeText) {
        cursor = [self drawCursor:NO
            cursorBackgroundColor:cursorBackgroundColor
                    virtualOffset:virtualOffset];
    }

    // Now iterate over the lines and paint the characters.
    if ([self textAppearanceDependsOnBackgroundColor]) {
        [self drawForegroundForBackgroundRunArrays:backgroundRunArrays
                          drawOffscreenCommandLine:NO
                                               ctx:ctx
                                     virtualOffset:virtualOffset];
    } else {
        [self drawUnprocessedForegroundForBackgroundRunArrays:backgroundRunArrays
                                     drawOffscreenCommandLine:NO
                                                          ctx:ctx
                                                virtualOffset:virtualOffset];
    }

    [NSGraphicsContext restoreGraphicsState];
    if (!_offscreen) {
        [self drawTopMarginWithVirtualOffset:virtualOffset];
    }
    [self clipOutSuppressedBottomIfNeeded:virtualOffset];

    // kitty draws the images with z of 0 or more over every cursor shape. The hollow box of an
    // unfocused window, the outline around underline and bar cursors and the cursor's shadow are
    // normally drawn last, below. When such an image reaches the cursor they are drawn here,
    // before those images, instead.
    const BOOL drawHollowBox = !drawCursorBeforeText && ![self isFocused];
    const BOOL drawOutline = drawCursorBeforeText && [iTermAdvancedSettingsModel drawOutlineAroundCursor];
    const BOOL drawCursorPartsUnderImages =
        ((drawHollowBox && [self kittyImageCoversCursorPart:iTermKittyCursorPartHollowBox]) ||
         (drawOutline && [self kittyImageCoversCursorPart:iTermKittyCursorPartOutline]) ||
         (self.cursorShadow && drawCursorBeforeText && [self kittyImageCoversCursorPart:iTermKittyCursorPartShadow]));
    if (drawCursorPartsUnderImages) {
        if (drawHollowBox) {
            cursor = [self drawCursor:NO
                cursorBackgroundColor:cursorBackgroundColor
                        virtualOffset:virtualOffset];
        }
        if (drawOutline) {
            [self drawCursor:YES
       cursorBackgroundColor:cursorBackgroundColor
               virtualOffset:virtualOffset];
        }
        if (self.cursorShadow) {
            [cursor drawShadow];
        }
    }
    [self drawKittyImagesInLayer:iTermKittyImageLayerOverText
                   virtualOffset:virtualOffset];
    [self drawMarksWithBackgroundRunArrays:backgroundRunArrays
                             virtualOffset:virtualOffset];
    [self drawBlockBoundariesInRect:boundingRect virtualOffset:virtualOffset];

    // The marked text was drawn with its rows; draw the input method's insertion point.
    [self drawInputMethodEditorCursorWithVirtualOffset:virtualOffset];
    _blinkingFound |= self.cursorBlinking;

    if (!shouldDrawCursorGuideBelowText) {
        [self drawCursrGuideIfNeededInRect:boundingRect
                             virtualOffset:virtualOffset];
    }

    if (!drawCursorPartsUnderImages) {
        if (drawOutline) {
            [self drawCursor:YES
       cursorBackgroundColor:cursorBackgroundColor
               virtualOffset:virtualOffset];
        }
        if (drawHollowBox) {
            cursor = [self drawCursor:NO
                cursorBackgroundColor:cursorBackgroundColor
                        virtualOffset:virtualOffset];
        }
    }
    if (!drawCursorBeforeText && !drawHollowBox) {
        cursor = [self drawCursor:NO
            cursorBackgroundColor:cursorBackgroundColor
                    virtualOffset:virtualOffset];
    }
    if (self.cursorShadow && !drawCursorPartsUnderImages) {
        [cursor drawShadow];
    }

    if (self.copyMode) {
        [self drawCopyModeCursorWithBackgroundColor:cursorBackgroundColor
                                      virtualOffset:virtualOffset];
    }
    [self drawButtons:virtualOffset];
    // Text drawn after this method returns, such as the offscreen command line, must not have the
    // cursor's cell clipped out.
    _cursorCellLeftOutForFade = NO;
}

- (void)clipOutSuppressedBottomIfNeeded:(CGFloat)virtualOffset {
    if (_pointsOnBottomToSuppressDrawing > 0) {
        NSRect clipRect = NSMakeRect(0,
                                     _visibleRectIncludingTopMargin.origin.y,
                                     _visibleRectIncludingTopMargin.size.width,
                                     _visibleRectIncludingTopMargin.size.height - _pointsOnBottomToSuppressDrawing + _extraMargins.bottom);
        if (_debug) {
            [[NSColor redColor] set];
            iTermFrameRect(clipRect, virtualOffset);
        }
        iTermRectClip(clipRect, virtualOffset);
    }
}

- (BOOL)textAppearanceDependsOnBackgroundColor {
    if (self.minimumContrast > 0) {
        return YES;
    }
    if (self.colorMap.mutingAmount > 0) {
        return YES;
    }
    if (self.colorMap.dimmingAmount > 0) {
        return YES;
    }
    if (self.thinStrokes == iTermThinStrokesSettingDarkBackgroundsOnly) {
        return YES;
    }
    if (self.thinStrokes == iTermThinStrokesSettingRetinaDarkBackgroundsOnly && _isRetina) {
        return YES;
    }
    return NO;
}

#pragma mark - Drawing: Background

- (NSColor *)drawBackgroundRunArrays:(NSArray<iTermBackgroundColorRunsInLine *> *)backgroundRunArrays
                             cursorY:(int)cursorY
                         drawingMode:(iTermBackgroundDrawingMode)drawingMode
                       virtualOffset:(CGFloat)virtualOffset {
    NSColor *cursorBackgroundColor = nil;
    NSColor *defaultColor = [self colorForMarginsUsingDominant:NO];
    const BOOL extend = [iTermAdvancedSettingsModel extendBackgroundColorIntoMargins] && self.softAlternateScreenMode;
    for (NSInteger i = 0; i < backgroundRunArrays.count; ) {
        iTermBackgroundColorRunsInLine *runArray = backgroundRunArrays[i];
        NSInteger rows = runArray.numberOfEquivalentRows;
        if (rows == 0) {
            rows = [self numberOfEquivalentBackgroundColorLinesInRunArrays:backgroundRunArrays fromIndex:i];
            runArray.numberOfEquivalentRows = rows;
        }
        if (cursorY >= runArray.line &&
            cursorY < runArray.line + runArray.numberOfEquivalentRows) {
            // The runs are found by screen column, which on a line with right-to-left text differs
            // from the cursor's logical column.
            const int cursorVisualColumn = [self coordinateByTransformingScreenCoordinateForRTL:self.cursorCoord].x;
            const iTermBackgroundColorRun *cursorRun = [runArray runAtVisualIndex:cursorVisualColumn] ?: runArray.lastRun;
            NSColor *color = [self unprocessedColorForBackgroundRun:cursorRun
                                                     enableBlending:NO];
            cursorBackgroundColor = [_colorMap processedBackgroundColorForBackgroundColor:color];
            if ([self needsCursorCellBackgroundColors]) {
                _cursorCellUnprocessedBackgroundColor = [self unprocessedColorForBackgroundRun:cursorRun
                                                                                enableBlending:[self blendManually]];
                _cursorCellProcessedBackgroundColorForText =
                    [_colorMap processedBackgroundColorForBackgroundColor:_cursorCellUnprocessedBackgroundColor];
            }
        }
        [self drawBackgroundForLine:runArray.line
                                atY:runArray.y
                               runs:runArray.array
                     columnGeometry:runArray.columnGeometry
                     equivalentRows:rows
                        drawingMode:drawingMode
                      virtualOffset:virtualOffset];

        for (NSInteger j = i; j < MIN(i + rows, backgroundRunArrays.count); j++) {
            iTermBoxedBackgroundColorRun *firstRun = runArray.array.firstObject;
            iTermBoxedBackgroundColorRun *lastRun = runArray.array.lastObject;
            NSColor *leftColor = (!extend || !firstRun || firstRun.isDefault) ? defaultColor : (firstRun.backgroundColor ?: defaultColor);
            NSColor *rightColor = (!extend || !lastRun || lastRun.isDefault) ? defaultColor : (lastRun.backgroundColor ?: defaultColor);
            NSArray<NSColor *> *colors = @[ leftColor, rightColor ];

            [self drawMarginsForLine:backgroundRunArrays[j].line
                                   y:backgroundRunArrays[j].y
                              colors:colors
                       virtualOffset:virtualOffset];
        }
        i += rows;
    }
    return cursorBackgroundColor;
}

- (void)drawBackgroundForLine:(int)line
                          atY:(CGFloat)yOrigin
                         runs:(NSArray<iTermBoxedBackgroundColorRun *> *)runs
               columnGeometry:(iTermColumnGeometry *)columnGeometry
               equivalentRows:(NSInteger)rows
                  drawingMode:(iTermBackgroundDrawingMode)drawingMode
                virtualOffset:(CGFloat)virtualOffset {
    BOOL pad = NO;
    NSSize padding = { 0 };
    if ([self.delegate drawingHelperShouldPadBackgrounds:&padding]) {
        pad = YES;
    }
    [self drawBackgroundForLine:line
                            atY:yOrigin
                           runs:runs
                 columnGeometry:columnGeometry
                 equivalentRows:rows
                  virtualOffset:virtualOffset
                            pad:pad
                        padding:padding
                    drawingMode:drawingMode];
}

- (BOOL)blendManually {
    return !iTermTextIsMonochrome() || [NSView iterm_takingSnapshot];
}

// columnGeometry, if not nil, gives where the row's columns are drawn (see
// iTermBackgroundColorRunsInLine.columnGeometry), so a background or selection follows its text.
- (void)drawBackgroundForLine:(int)line
                          atY:(CGFloat)yOrigin
                         runs:(NSArray<iTermBoxedBackgroundColorRun *> *)runs
               columnGeometry:(iTermColumnGeometry *)columnGeometry
               equivalentRows:(NSInteger)rows
                virtualOffset:(CGFloat)virtualOffset
                          pad:(BOOL)pad
                      padding:(NSSize)padding
                  drawingMode:(iTermBackgroundDrawingMode)bgMode {
    const BOOL enableBlending = [self blendManually];
    for (iTermBoxedBackgroundColorRun *box in runs) {
        iTermBackgroundColorRun *run = box.valuePointer;

//        NSLog(@"Paint background row %d range %@", line, NSStringFromRange(run->range));

        CGFloat left;
        CGFloat width;
        if (columnGeometry) {
            const int start = (int)run->visualRange.location;
            left = [columnGeometry xForColumn:start];
            width = [columnGeometry xForColumn:start + (int)run->visualRange.length] - left;
        } else {
            left = run->visualRange.location * _cellSize.width;
            width = run->visualRange.length * _cellSize.width;
        }
        NSRect rect = NSMakeRect(floor([iTermPreferences sideMargins] + left),
                                 yOrigin,
                                 ceil(width),
                                 _cellSize.height * rows);
        // If subpixel AA is enabled, then we want to draw the default background color directly.
        // Otherwise, we'll disable blending and make it clear. Then the background color view can
        // do the job. We have to use blending when taking a snapshot in order to not have a clear
        // background color. I'm not sure why snapshots don't work right. My theory is that macOS
        // doesn't composiste multiple views correctly.
        NSColor *color = [self unprocessedColorForBackgroundRun:run
                                                 enableBlending:enableBlending];
        // The unprocessed color is needed for minimum contrast computation for text color.
        box.unprocessedBackgroundColor = color;
        color = [_colorMap processedBackgroundColorForBackgroundColor:color];
        box.backgroundColor = color;

        if (pad) {
            if (color.alphaComponent == 0) {
                continue;
            }
            NSRect temp = rect;
            temp.origin.x -= padding.width;
            temp.origin.y -= padding.height;
            temp.size.width += padding.width * 2;
            temp.size.height += padding.height * 2;

            rect = temp;
        }
        BOOL draw = YES;
        switch (bgMode) {
            case iTermBackgroundDrawingModeDefault:
                break;
            case iTermBackgroundDrawingModeOmitTransparent:
                draw = color.alphaComponent > 0;
                break;
            case iTermBackgroundDrawingModeOnlyTransparent:
                draw = color.alphaComponent == 0;
                break;
        }
        if (draw) {
            [self drawBackgroundColor:color
                               inRect:rect
                       enableBlending:enableBlending
                        virtualOffset:virtualOffset];
        }
        if (_debug) {
            [[NSColor yellowColor] set];
            NSBezierPath *path = [NSBezierPath bezierPath];
            [path it_moveToPoint:rect.origin virtualOffset:virtualOffset];
            [path it_lineToPoint:NSMakePoint(NSMaxX(rect), NSMaxY(rect)) virtualOffset:virtualOffset];
            [path stroke];
        }
    }
}

- (void)drawBackgroundColor:(NSColor *)color
                     inRect:(NSRect)rect
             enableBlending:(BOOL)enableBlending
              virtualOffset:(CGFloat)virtualOffset {
    if (color.alphaComponent == 0 && !enableBlending) {
        return;
    }
    [color set];
    iTermRectFillUsingOperation(rect,
                                enableBlending ? NSCompositingOperationSourceOver : NSCompositingOperationCopy,
                                virtualOffset);
    if (_debug) {
        [[NSColor greenColor] set];
        iTermFrameRect(rect, virtualOffset);
    }
}

- (BOOL)lineIsInDeselectedRegion:(int)line {
    return _selectedCommandRegion.length > 0 && (line < 0 || !NSLocationInRange(line, _selectedCommandRegion));
}

- (NSColor *)unprocessedColorForBackgroundRun:(const iTermBackgroundColorRun *)run
                               enableBlending:(BOOL)enableBlending {
    NSColor *color;
    CGFloat alpha = _transparencyAlpha;
    if (run->selected) {
        color = [self selectionColorForCurrentFocus];
        if (_transparencyAffectsOnlyDefaultBackgroundColor) {
            alpha = 1;
        }
    } else if (run->isMatch) {
        color = [_colorMap colorForKey:kColorMapMatch];
    } else {
        const BOOL defaultBackground = (run->bgColor == ALTSEM_DEFAULT &&
                                        run->bgColorMode == ColorModeAlternate);
        // When set in preferences, applies alpha only to the defaultBackground
        // color, useful for keeping Powerline segments opacity(background)
        // consistent with their separator glyphs opacity(foreground).
        if (_transparencyAffectsOnlyDefaultBackgroundColor && !defaultBackground) {
            alpha = 1;
        }
        if (_reverseVideo && defaultBackground) {
            // Reverse video is only applied to default background-
            // color chars.
            color = [_delegate drawingHelperColorForCode:ALTSEM_DEFAULT
                                                   green:0
                                                    blue:0
                                               colorMode:ColorModeAlternate
                                                    bold:NO
                                                   faint:NO
                                            isBackground:NO];
        } else {
            // Use the regular background color.
            color = [_delegate drawingHelperColorForCode:run->bgColor
                                                   green:run->bgGreen
                                                    blue:run->bgBlue
                                               colorMode:run->bgColorMode
                                                    bold:NO
                                                   faint:NO
                                            isBackground:YES];
        }

        if (defaultBackground) {
            alpha = iTermTextDrawingHelperAlphaValueForDefaultBackgroundColor(_hasBackgroundImage,
                                                                              enableBlending,
                                                                              _reverseVideo,
                                                                              alpha,
                                                                              _blend);
        }
    }

    return [color colorWithAlphaComponent:alpha];
}

static CGFloat iTermTextDrawingHelperAlphaValueForDefaultBackgroundColor(BOOL hasBackgroundImage,
                                                                         BOOL enableBlending,
                                                                         BOOL reverseVideo,
                                                                         CGFloat transparencyAlpha,
                                                                         CGFloat blend) {
    // We can draw the default background color with a solid-color view under some circumstances.
    if (hasBackgroundImage) {
        if (enableBlending) {
            // Don't use the solid-color view to draw the default background color.
            return 1 - blend;
        } else {
            // Use the solid-color view to draw the default background color
            return 0;
        }
    } else if (!reverseVideo && !enableBlending) {
        // Use the solid-color view to draw the default background color
        return 0;
    }
    return transparencyAlpha;
}

- (NSRect)excessRect {
    VT100GridCoordRange drawableCoordRange = [self drawableCoordRangeForRect:_visibleRectExcludingTopMargin];
    const int line = drawableCoordRange.end.y;
    NSRect excessRect;
    if (_numberOfIMELines) {
        // Draw a default-color rectangle from below the last line of text to
        // the bottom of the frame to make sure that IME offset lines are
        // cleared when the screen is scrolled up.
        excessRect.origin.x = 0;
        excessRect.origin.y = line * _cellSize.height;
        excessRect.size.width = _scrollViewContentSize.width;
        excessRect.size.height = _frame.size.height - excessRect.origin.y;
    } else  {
        // Draw the excess bar at the bottom of the visible rect the in case
        // that some other tab has a larger font and these lines don't fit
        // evenly in the available space.
        NSRect visibleRect = _visibleRectExcludingTopMargin;
        excessRect.origin.x = 0;
        excessRect.origin.y = NSMaxY(visibleRect) - _excess;
        excessRect.size.width = _scrollViewContentSize.width;
        excessRect.size.height = _excess;
    }
    return excessRect;
}

- (void)drawExcessWithVirtualOffset:(CGFloat)virtualOffset {
    NSRect excessRect = [self excessRect];

    NSColor *color = [self colorForMarginsUsingDominant:YES];
    const BOOL enableBlending = !iTermTextIsMonochrome() || [NSView iterm_takingSnapshot];

    [self drawBackgroundColor:color inRect:excessRect enableBlending:enableBlending virtualOffset:virtualOffset];

    if (_debug) {
        [[NSColor blueColor] set];
        NSBezierPath *path = [NSBezierPath bezierPath];
        [path moveToPoint:excessRect.origin];
        [path lineToPoint:NSMakePoint(NSMaxX(excessRect), NSMaxY(excessRect))];
        [path stroke];

        iTermFrameRect(excessRect, virtualOffset);
    }

    if (_showStripes) {
        [self drawStripesInRect:excessRect virtualOffset:virtualOffset];
    }
}

- (void)drawTopMarginWithVirtualOffset:(CGFloat)virtualOffset {
    // Draw a margin at the top of the visible area.
    NSRect topMarginRect = _visibleRectExcludingTopMargin;
    topMarginRect.origin.y -= [iTermPreferences topBottomMargins];

    topMarginRect.size.height = [iTermPreferences topBottomMargins];

    NSColor *color = [self colorForMarginsUsingDominant:YES];
    const BOOL enableBlending = !iTermTextIsMonochrome() || [NSView iterm_takingSnapshot];

    [self drawBackgroundColor:color inRect:topMarginRect enableBlending:enableBlending virtualOffset:virtualOffset];

    if (_showStripes) {
        [self drawStripesInRect:topMarginRect virtualOffset:virtualOffset];
    }
}

- (NSColor *)colorForMarginsUsingDominant:(BOOL)useDominant {
    iTermBackgroundColorRun run = { 0 };
    if (_marginColor.enabled && useDominant) {
        run.bgColor = _marginColor.bgColorCode;
        run.bgBlue = _marginColor.bgBlue;
        run.bgGreen = _marginColor.bgGreen;
        run.bgColorMode = _marginColor.bgColorMode;
    }
    const BOOL enableBlending = !iTermTextIsMonochrome() || [NSView iterm_takingSnapshot];
    NSColor *color = [self unprocessedColorForBackgroundRun:&run
                                             enableBlending:enableBlending];
    color = [_colorMap processedBackgroundColorForBackgroundColor:color];
    return color;
}

- (NSRect)leftMarginRectAt:(CGFloat)y {
    return NSMakeRect(0, y, MAX(0, [iTermPreferences sideMargins]), _cellSize.height);
}

- (void)drawMarginsForLine:(int)line
                         y:(CGFloat)y
                    colors:(NSArray<NSColor *> *)colors
             virtualOffset:(CGFloat)virtualOffset {
    NSRect leftMargin = [self leftMarginRectAt:y];
    NSRect rightMargin;
    NSRect visibleRect = _visibleRectExcludingTopMargin;
    rightMargin.origin.x = _cellSize.width * _gridSize.width + [iTermPreferences sideMargins];
    rightMargin.origin.y = y;
    rightMargin.size.width = visibleRect.size.width - rightMargin.origin.x;
    rightMargin.size.height = _cellSize.height;

    // Draw background in margins
    const BOOL enableBlending = !iTermTextIsMonochrome() || [NSView iterm_takingSnapshot];
    [self drawBackgroundColor:colors[0] inRect:leftMargin enableBlending:enableBlending virtualOffset:virtualOffset];
    [self drawBackgroundColor:colors[1] inRect:rightMargin enableBlending:enableBlending virtualOffset:virtualOffset];
}

- (void)drawMarkForLine:(int)line
                      y:(CGFloat)y
          virtualOffset:(CGFloat)virtualOffset {
    NSRect leftMargin = [self leftMarginRectAt:y];

    id<iTermExternalAttributeIndexReading> eaIndex = [self externalAttributesOnLine:line];

    if (eaIndex.attributes[@0].blockIDList) {
        if ([self canDrawLine:line]) {
            // Draw block indicator. This takes precedence over other marks because we don't want a
            // fold mark drawn over a folded block.
            if (NSLocationInRange(line, _highlightedBlockLineRange)) {
                [self.blockHoverColor set];
            } else {
                [[self.delegate drawingHelperColorForCode:ALTSEM_DEFAULT
                                                    green:0
                                                     blue:0
                                                colorMode:ColorModeAlternate
                                                     bold:NO
                                                    faint:NO
                                             isBackground:NO] set];
            }
            const NSRect rect = NSMakeRect(1,
                                           y,
                                           MAX(1, leftMargin.size.width - 2),
                                           _cellSize.height);
            if ([_folds containsIndex:line]) {
                iTermFrameRect(rect, virtualOffset);
            } else {
                iTermRectFillUsingOperation(rect, NSCompositingOperationSourceOver, virtualOffset);
            }
        }
    } else {
        [self drawMarkIfNeededOnLine:line
                      leftMarginRect:leftMargin
                       virtualOffset:virtualOffset];
    }
}

- (NSArray<NSColor *> *)selectedCommandOutlineColors {
    NSColor *selectedColor = [self.delegate drawingHelperColorForCode:ALTSEM_SELECTED
                                                                green:0
                                                                 blue:0
                                                            colorMode:ColorModeAlternate
                                                                 bold:NO
                                                                faint:NO
                                                         isBackground:YES];
    if (!selectedColor) {
        selectedColor = [NSColor colorWithDisplayP3Red:0.2 green:0.2 blue:1 alpha:1];
    }
    NSColor *bg = [[self defaultBackgroundColor] colorWithAlphaComponent:1.0];
    return @[
        selectedColor,
        [selectedColor blendedWithColor:bg weight:0.25],
    ];
}

const CGFloat commandRegionOutlineThickness = 2.0;

- (NSColor *)shadeColor {
    const CGFloat alpha = [iTermAdvancedSettingsModel alphaForDeselectedCommandShade];
    if ([[self defaultBackgroundColor] isDark]) {
        return [NSColor colorWithDisplayP3Red:1 green:1 blue:1 alpha:alpha];
    }
    return [NSColor colorWithDisplayP3Red:0 green:0 blue:0 alpha:alpha];
}

- (void)drawShadeOverNonSelectedCommands:(CGFloat)virtualOffset {
    const NSRange visibleRange = [self rangeOfVisibleRows];
    const NSRange visibleSelectedRange = NSIntersectionRange(visibleRange, _selectedCommandRegion);

    NSColor *color = self.shadeColor;
    [color set];

    const CGFloat topHeight = visibleSelectedRange.location * _cellSize.height - commandRegionOutlineThickness - _scrollViewDocumentVisibleRect.origin.y;
    CGFloat y = _scrollViewDocumentVisibleRect.origin.y;

    NSRect rect = NSMakeRect(0,
                             y,
                             _scrollViewDocumentVisibleRect.size.width,
                             MAX(0, topHeight));
    y += topHeight;
    iTermRectFillUsingOperation(rect, NSCompositingOperationSourceOver, virtualOffset);

    const CGFloat selectedHeight = MAX(0, visibleSelectedRange.length * _cellSize.height + commandRegionOutlineThickness * 2);
    y += selectedHeight;

    CGFloat savedBottom = 0;
    if (_forceRegularBottomMargin) {
        savedBottom = self.excessRect.size.height;
    }
    rect = NSMakeRect(0,
                      y,
                      _scrollViewDocumentVisibleRect.size.width,
                      _scrollViewDocumentVisibleRect.size.height - topHeight - selectedHeight - savedBottom);
    iTermRectFillUsingOperation(rect, NSCompositingOperationSourceOver, virtualOffset);

    DLog(@"rect.origin.y=%@ because document origin=%@ + topHeight=%@ + selectedHeight=%@. Cell height is %@",
          @(rect.origin.y-virtualOffset), @(_scrollViewDocumentVisibleRect.origin.y-virtualOffset), @(topHeight), @(selectedHeight), @(self.cellSize.height));
}

- (void)drawOutlineAroundSelectedCommand:(CGFloat)virtualOffset {
    const CGFloat y = _selectedCommandRegion.location * _cellSize.height;

    NSRect rect = NSMakeRect(0,
                             y - commandRegionOutlineThickness,
                             _scrollViewDocumentVisibleRect.size.width,
                             _selectedCommandRegion.length * _cellSize.height + commandRegionOutlineThickness * 2);

    NSArray<NSColor *> *colors = self.selectedCommandOutlineColors;
    for (NSColor * color in colors) {
        [color set];
        iTermFrameRect(rect, virtualOffset);
        rect = NSInsetRect(rect, 1, 1);
    }
}

- (void)drawStripesInRect:(NSRect)rect
            virtualOffset:(CGFloat)virtualOffset {
    if (!_backgroundStripesImage) {
        // The image is in the bundle that holds this class. A subclass may be
        // defined in another bundle that lacks the image, so the lookup names
        // this class rather than the receiver's class.
        _backgroundStripesImage = [NSImage it_imageNamed:@"BackgroundStripes"
                                                forClass:[iTermTextDrawingHelper class]];
    }
    NSColor *color = [NSColor colorWithPatternImage:_backgroundStripesImage];
    [color set];

    [NSGraphicsContext saveGraphicsState];
    [[NSGraphicsContext currentContext] setPatternPhase:NSMakePoint([iTermPreferences sideMargins], 0)];
    iTermRectFillUsingOperation(rect, NSCompositingOperationSourceOver, virtualOffset);
    [NSGraphicsContext restoreGraphicsState];
}

#pragma mark - Drawing: Accessories

- (NSEdgeInsets)badgeMargins {
    return NSEdgeInsetsMake(self.badgeTopMargin, 0, 0, self.badgeRightMargin);
}

- (VT100GridCoordRange)safeCoordRange:(VT100GridCoordRange)range {
    const int width = _gridSize.width;
    const int height = _numberOfLines;
    return VT100GridCoordRangeMake(MEDIAN(0, range.start.x, width),
                                   MEDIAN(0, range.start.y, height),
                                   MEDIAN(0, range.end.x, width),
                                   MEDIAN(0, range.end.y, height));
}

- (void)drawAccessoriesInRect:(NSRect)bgRect virtualOffset:(CGFloat)virtualOffset {
    [self drawBadgeInRect:bgRect
                  margins:self.badgeMargins
            virtualOffset:virtualOffset];

    // Draw red stripes in the background if sending input to all sessions
    if (_showStripes) {
        [self drawStripesInRect:bgRect virtualOffset:virtualOffset];
    }
}

- (void)drawCursrGuideIfNeededInRect:(NSRect)bgRect
                       virtualOffset:(CGFloat)virtualOffset {
    const VT100GridCoordRange coordRange = [self safeCoordRange:[self coordRangeForRect:bgRect]];
    // Highlight cursor line if the cursor is on this line and it's on.
    int cursorLine = _cursorCoord.y + _numberOfScrollbackLines;
    const BOOL drawCursorGuide = (self.highlightCursorLine &&
                                  cursorLine >= coordRange.start.y &&
                                  cursorLine <= coordRange.end.y);
    if (drawCursorGuide) {
        CGFloat y = cursorLine * _cellSize.height;
        [self drawCursorGuideForColumns:NSMakeRange(coordRange.start.x,
                                                    coordRange.end.x - coordRange.start.x)
                                      y:y
                          virtualOffset:virtualOffset];
    }
}

- (void)drawCursorGuideForColumns:(NSRange)range
                                y:(CGFloat)yOrigin
                    virtualOffset:(CGFloat)virtualOffset {
    if (!_isCursorVisible) {
        return;
    }
    [_cursorGuideColor set];
    NSPoint textOrigin = NSMakePoint([iTermPreferences sideMargins] + range.location * _cellSize.width, yOrigin);
    NSRect rect = NSMakeRect(0,
                             textOrigin.y,
                             _scrollViewDocumentVisibleRect.size.width,
                             _cellSize.height);
    iTermRectFillUsingOperation(rect, NSCompositingOperationSourceOver, virtualOffset);

    rect.size.height = 1;
    iTermRectFillUsingOperation(rect, NSCompositingOperationSourceOver, virtualOffset);

    rect.origin.y += _cellSize.height - 1;
    iTermRectFillUsingOperation(rect, NSCompositingOperationSourceOver, virtualOffset);
}

- (void)drawBlockBoundariesInRect:(NSRect)bgRect virtualOffset:(CGFloat)virtualOffset {
    if (![iTermAdvancedSettingsModel showBlockBoundaries]) {
        return;
    }
    const VT100GridCoordRange coordRange = [self safeCoordRange:[self coordRangeForRect:bgRect]];

    // Use a contrasting color for the boundary line
    [[NSColor redColor] set];

    for (int line = coordRange.start.y; line <= coordRange.end.y; line++) {
        if ([self.delegate drawingHelperIsFirstLineOfBlock:line]) {
            CGFloat y = line * _cellSize.height;
            NSRect rect = NSMakeRect(0,
                                     y,
                                     _scrollViewDocumentVisibleRect.size.width,
                                     1);
            iTermRectFillUsingOperation(rect, NSCompositingOperationSourceOver, virtualOffset);
        }
    }
}

+ (NSRect)frameForMarkContainedInRect:(NSRect)container
                             cellSize:(CGSize)cellSize
               cellSizeWithoutSpacing:(CGSize)cellSizeWithoutSpacing
                                scale:(CGFloat)scale {
    const CGFloat verticalSpacing = MAX(0, scale * round((cellSize.height / scale - cellSizeWithoutSpacing.height / scale) / 2.0));
    DLog(@"verticalSpacing=%@", @(verticalSpacing));
    CGRect rect = NSMakeRect(container.origin.x,
                             container.origin.y + verticalSpacing,
                             container.size.width,
                             cellSizeWithoutSpacing.height);
    DLog(@"container=%@ rect=%@", NSStringFromRect(container), NSStringFromRect(rect));
    const CGFloat kMaxHeight = 15 * scale;
    const CGFloat kMinMargin = 3 * scale;
    const CGFloat kMargin = MAX(kMinMargin, (cellSizeWithoutSpacing.height - kMaxHeight) / 2.0);
    const CGFloat kMaxMargin = 4 * scale;
    DLog(@"kMargin=%@, kMaxMargin=%@", @(kMargin), @(kMaxMargin));

    const CGFloat overage = rect.size.width - rect.size.height + 2 * kMargin;
    DLog(@"overage=%@", @(overage));
    if (overage > 0) {
        rect.origin.x += MAX(0, overage - kMaxMargin);
        rect.size.width -= overage;
        DLog(@"Subtract overage, leaving rect of %@", NSStringFromRect(rect));
    }

    rect.origin.y += kMargin;
    rect.size.height -= kMargin;

    DLog(@"Adjust origin and height giving %@", NSStringFromRect(rect));

    // Bump the bottom up by as much as 3 points.
    rect.size.height -= MAX(3 * scale, (cellSizeWithoutSpacing.height - 15 * scale) / 2.0);
    DLog(@"Bump bottom leaving %@", NSStringFromRect(rect));
    rect.size.width = MAX(scale, rect.size.width);
    rect.size.height = MAX(scale, rect.size.height);
    DLog(@"Clamp size leaving %@", NSStringFromRect(rect));
    return rect;
}

+ (NSColor *)successMarkColor {
    return [[NSColor colorWithSRGBRed:0.53846
                                green:0.757301
                                 blue:1
                                alpha:1] colorUsingColorSpace:[NSColorSpace it_defaultColorSpace]];
}

+ (NSColor *)errorMarkColor {
    return [[NSColor colorWithSRGBRed:0.987265
                                green:0.447845
                                 blue:0.426244
                                alpha:1] colorUsingColorSpace:[NSColorSpace it_defaultColorSpace]];
}

+ (NSColor *)otherMarkColor {
    return [[NSColor colorWithSRGBRed:0.856645
                                green:0.847289
                                 blue:0.425771
                                alpha:1]  colorUsingColorSpace:[NSColorSpace it_defaultColorSpace]];
}

+ (NSImage *)newImageWithMarkOfColor:(NSColor *)color
                           pixelSize:(CGSize)pixelSize
                              folded:(BOOL)folded {
    NSSize pointSize = [NSImage pointSizeOfGeneratedImageWithPixelSize:pixelSize];
    return [self newImageWithMarkOfColor:color size:pointSize folded:folded];
}

+ (NSImage *)newImageWithMarkOfColor:(NSColor *)color
                                size:(CGSize)size
                              folded:(BOOL)folded {
    if (size.width < 1 || size.height < 1) {
        return [self newImageWithMarkOfColor:color
                                        size:CGSizeMake(MAX(1, size.width),
                                                        MAX(1, size.height))
                                      folded:folded];
    }
    NSImage *img = [NSImage imageOfSize:size drawBlock:^{
        CGRect rect = CGRectMake(0, 0, MAX(1, size.width), size.height);

        const NSPoint bottomLeft = NSMakePoint(NSMinX(rect), NSMinY(rect));
        const NSPoint midRight = NSMakePoint(NSMaxX(rect), NSMidY(rect));
        const NSPoint topLeft = NSMakePoint(NSMinX(rect), NSMaxY(rect));

        if (size.width < 2) {
            NSRect rect = NSMakeRect(0, 0, size.width, size.height);
            rect = NSInsetRect(rect, 0, rect.size.height * 0.25);
            [[color colorWithAlphaComponent:0.75] set];
            NSRectFill(rect);
        } else {
            if (folded) {
                NSBezierPath *path = [NSBezierPath bezierPath];
                [path moveToPoint:topLeft];
                [path lineToPoint:midRight];
                [path lineToPoint:bottomLeft];

                [[NSColor blackColor] set];
                [path fill];

                [color set];
                [path setLineWidth:1.0];
                [path stroke];
            } else {
                NSBezierPath *path = [NSBezierPath bezierPath];
                [path moveToPoint:topLeft];
                [path lineToPoint:midRight];
                [path lineToPoint:bottomLeft];
                [path lineToPoint:topLeft];
                [color set];
                [path fill];

                path = [NSBezierPath bezierPath];
                [path moveToPoint:NSMakePoint(bottomLeft.x, bottomLeft.y)];
                [path lineToPoint:NSMakePoint(midRight.x, midRight.y)];
                [path setLineWidth:1.0];
                [[NSColor blackColor] set];
                [path stroke];
            }
        }
    }];

    return img;
}

+ (iTermMarkIndicatorType)markIndicatorTypeForMark:(id<iTermMark>)genericMark
                                            folded:(BOOL)folded {
    id<VT100ScreenMarkReading> mark = (id<VT100ScreenMarkReading>)genericMark;
    if (mark.code == 0) {
        return folded ? iTermMarkIndicatorTypeFoldedSuccess : iTermMarkIndicatorTypeSuccess;
    }
    if ([iTermAdvancedSettingsModel showYellowMarkForJobStoppedBySignal] &&
        mark.code >= 128 && mark.code <= 128 + 32) {
        // Stopped by a signal (or an error, but we can't tell which)
        return folded ? iTermMarkIndicatorTypeFoldedOther : iTermMarkIndicatorTypeOther;
    }
    return folded ? iTermMarkIndicatorTypeFoldedError : iTermMarkIndicatorTypeError;
}

+ (NSColor *)colorForMark:(id<iTermMark>)mark {
    return [self colorForMarkType:[iTermTextDrawingHelper markIndicatorTypeForMark:mark folded:NO]];
}

+ (NSColor *)colorForMarkType:(iTermMarkIndicatorType)type {
    switch (type) {
        case iTermMarkIndicatorTypeSuccess:
        case iTermMarkIndicatorTypeFoldedSuccess:
            return [iTermTextDrawingHelper successMarkColor];
        case iTermMarkIndicatorTypeOther:
        case iTermMarkIndicatorTypeFoldedOther:
            return [iTermTextDrawingHelper otherMarkColor];
        case iTermMarkIndicatorTypeError:
        case iTermMarkIndicatorTypeFoldedError:
            return [iTermTextDrawingHelper errorMarkColor];
    }
}

+ (NSColor *)colorForMarkType:(iTermMarkIndicatorType)type
                     colorMap:(id<iTermColorMapReading>)colorMap
               useThemeColors:(BOOL)useThemeColors {
    if (!useThemeColors || colorMap == nil) {
        return [self colorForMarkType:type];
    }
    int ansiKey = kColorMapAnsiBlue;
    switch (type) {
        case iTermMarkIndicatorTypeSuccess:
        case iTermMarkIndicatorTypeFoldedSuccess:
            // Success marks are blue by convention (see +successMarkColor).
            ansiKey = kColorMapAnsiBlue;
            break;
        case iTermMarkIndicatorTypeOther:
        case iTermMarkIndicatorTypeFoldedOther:
            ansiKey = kColorMapAnsiYellow;
            break;
        case iTermMarkIndicatorTypeError:
        case iTermMarkIndicatorTypeFoldedError:
            ansiKey = kColorMapAnsiRed;
            break;
    }
    NSColor *color = [colorMap colorForKey:ansiKey];
    if (color == nil) {
        return [self colorForMarkType:type];
    }
    return [color colorUsingColorSpace:[NSColorSpace it_defaultColorSpace]];
}

- (BOOL)canDrawLine:(int)line {
    return (line < _linesToSuppress.location ||
            line >= _linesToSuppress.location + _linesToSuppress.length);
}

- (void)drawMarksWithBackgroundRunArrays:(NSArray<iTermBackgroundColorRunsInLine *> *)backgroundRunArrays
                           virtualOffset:(CGFloat)virtualOffset {
    // The cache is keyed in part by the resolved mark color, which changes with
    // the color theme (see drawMarkIfNeededOnLine:). Drop stale entries when the
    // colormap changes so live color editing can't accumulate images without bound.
    const NSInteger generation = self.colorMap.generation;
    if (generation != _cachedMarksColorMapGeneration) {
        _cachedMarksColorMapGeneration = generation;
        [_cachedMarks removeAllObjects];
    }
    for (NSInteger i = 0; i < backgroundRunArrays.count; i += 1) {
        [self drawMarkForLine:backgroundRunArrays[i].line
                            y:backgroundRunArrays[i].y
                virtualOffset:virtualOffset];
    }
}

- (void)drawMarkIfNeededOnLine:(int)line
                leftMarginRect:(NSRect)leftMargin
                 virtualOffset:(CGFloat)virtualOffset {
    if (![self canDrawLine:line]) {
        return;
    }
    id<VT100ScreenMarkReading> mark = [self.delegate drawingHelperMarkOnLine:line];
    const BOOL folded = [_folds containsIndex:line];
    BOOL shouldDrawRegularMark = folded;
    if (mark != nil && (self.drawMarkIndicators || mark.name.length > 0)) {
        if (mark.lineStyle) {
            if (_selectedCommandRegion.length > 0 && NSLocationInRange(line, _selectedCommandRegion)) {
                // Don't draw line-style mark in selected command region.
                return;
            }
            if (_selectedCommandRegion.length > 0 && line == NSMaxRange(_selectedCommandRegion) + 1) {
                // Don't draw line-style mark immediately after selected command region.
                return;
            }
            NSColor *bgColor = [self defaultBackgroundColor];
            NSColor *merged = [iTermTextDrawingHelper colorForLineStyleMark:[iTermTextDrawingHelper markIndicatorTypeForMark:mark
                                                                                                                      folded:folded]
                                                            backgroundColor:bgColor
                                                                   colorMap:self.colorMap
                                                             useThemeColors:self.useThemeMarkColors];
            [merged set];
            NSRect rect;
            rect.origin.x = 0;
            int buttonCells = iTermTextDrawingHelperLineStyleMarkRightInsetCells;
            if (!mark.hasNonEmptyCommand) {
                buttonCells = 0;
            }
            rect.size.width = leftMargin.size.width + self.cellSize.width * (self.gridSize.width - buttonCells);
            rect.size.height = 1;
            const CGFloat y = (((CGFloat)line) - 0.5) * _cellSize.height;
            rect.origin.y = round(y);
            iTermRectFill(rect, virtualOffset);
        }
        if (!mark.lineStyle || folded) {
            shouldDrawRegularMark = YES;
        }
    }

    if (shouldDrawRegularMark) {
        NSRect insetLeftMargin = leftMargin;
        insetLeftMargin.origin.x += 1;
        insetLeftMargin.size.width -= 1;
        NSRect rect = [iTermTextDrawingHelper frameForMarkContainedInRect:insetLeftMargin
                                                                 cellSize:_cellSize
                                                   cellSizeWithoutSpacing:_cellSizeWithoutSpacing
                                                                    scale:1];
        const iTermMarkIndicatorType type = [iTermTextDrawingHelper markIndicatorTypeForMark:mark
                                                                                      folded:folded];
        const BOOL useThemeColors = self.useThemeMarkColors;
        // Key by (type, useThemeColors) rather than the resolved color. Within one
        // colormap generation the color for a given pair is fixed; an actual color
        // change bumps colorMap.generation and clears the cache in
        // drawMarksWithBackgroundRunArrays:. So there are at most 12 live entries and
        // we don't have to hash an NSColor (whose -description isn't a reliable key).
        NSNumber *cacheKey = @((NSUInteger)type * 2 + (useThemeColors ? 1 : 0));
        NSImage *image = _cachedMarks[cacheKey];
        if (!image || !NSEqualSizes(image.size, rect.size)) {
            NSColor *markColor = [iTermTextDrawingHelper colorForMarkType:type
                                                                 colorMap:self.colorMap
                                                           useThemeColors:useThemeColors];
            image = [iTermTextDrawingHelper newImageWithMarkOfColor:markColor
                                                               size:rect.size
                                                             folded:folded];
            _cachedMarks[cacheKey] = image;
        }
        [image it_drawInRect:rect virtualOffset:virtualOffset];
    }
}

+ (NSColor *)colorForLineStyleMark:(iTermMarkIndicatorType)type
                   backgroundColor:(NSColor *)bgColor
                          colorMap:(id<iTermColorMapReading>)colorMap
                    useThemeColors:(BOOL)useThemeColors {
    NSColor *markColor = [iTermTextDrawingHelper colorForMarkType:type
                                                         colorMap:colorMap
                                                   useThemeColors:useThemeColors];
    NSColor *merged = [bgColor blendedWithColor:markColor weight:0.5];
    return merged;
}

// The visual column ranges where the logical ranges in `logicalRanges` (NSValues of VT100GridRange)
// are drawn on a line laid out by `bidiInfo`, in left-to-right order.
static NSArray<NSValue *> *iTermVisualRangesForLogicalRanges(NSArray<NSValue *> *logicalRanges,
                                                             iTermBidiDisplayInfo *bidiInfo,
                                                             int width) {
    NSMutableIndexSet *visualColumns = [NSMutableIndexSet indexSet];
    for (NSValue *value in logicalRanges) {
        const VT100GridRange range = [value gridRangeValue];
        for (int logical = MAX(0, range.location); logical < MIN(width, range.location + range.length); logical++) {
            [visualColumns addIndex:[bidiInfo visualForLogical:logical]];
        }
    }
    NSMutableArray<NSValue *> *visualRanges = [NSMutableArray array];
    [visualColumns enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        [visualRanges addObject:[NSValue valueWithGridRange:VT100GridRangeMake((int)range.location, (int)range.length)]];
    }];
    return visualRanges;
}

// `columnGeometry` is where the line's columns are drawn, or nil if each is one cell wide.
- (void)drawNoteRangesOnLine:(int)line
              columnGeometry:(iTermColumnGeometry *)columnGeometry
               virtualOffset:(CGFloat)virtualOffset {
    if (![self canDrawLine:line]) {
        return;
    }
    NSArray *noteRanges = [self.delegate drawingHelperCharactersWithNotesOnLine:line];
    if (noteRanges.count) {
        // Notes cover logical cells. On a bidi line they are drawn at other visual columns, and a
        // range of them may be drawn in several pieces, so underline the visual pieces.
        iTermBidiDisplayInfo *bidiInfo = [self metadataOnLine:line].rtlFound ? [self bidiInfoForLine:line] : nil;
        if (bidiInfo) {
            noteRanges = iTermVisualRangesForLogicalRanges(noteRanges, bidiInfo, _gridSize.width);
        }
        for (NSValue *value in noteRanges) {
            VT100GridRange range = [value gridRangeValue];
            CGFloat x = [iTermColumnGeometry xForColumn:range.location
                                               geometry:columnGeometry
                                              cellWidth:_cellSize.width] + [iTermPreferences sideMargins];
            CGFloat y = line * _cellSize.height;
            [[NSColor yellowColor] set];

            const CGFloat rangeWidth = [iTermColumnGeometry widthOfColumns:range.location
                                                                     count:range.length
                                                                  geometry:columnGeometry
                                                                 cellWidth:_cellSize.width];
            CGFloat maxX = MIN(_frame.size.width - [iTermPreferences sideMargins], rangeWidth + x);
            CGFloat w = maxX - x;
            iTermRectFill(NSMakeRect(x, y + _cellSize.height - 2, w, 1), virtualOffset);
        }

    }
}

- (void)createTimestampDrawingHelperWithFontInfo:(PTYFontInfo *)fontInfo {
    [self updateCachedMetrics];
    CGFloat obscured = 0;
    if (_offscreenCommandLine) {
        obscured = _cellSize.height + iTermOffscreenCommandLineVerticalPadding * 2;
    }
    _timestampDrawHelper =
        [[iTermTimestampDrawHelper alloc] initWithBackgroundColor:[self defaultBackgroundColor]
                                                        textColor:[_colorMap colorForKey:kColorMapForeground]
                                                              now:self.now
                                               useTestingTimezone:self.useTestingTimezone
                                                        rowHeight:_cellSize.height
                                        rowHeightWithoutSpacing:_cellSizeWithoutSpacing.height
                                                           retina:self.isRetina
                                                         fontInfo:fontInfo
                                                         obscured:obscured];
    _timestampDrawHelper.timestampBaseline = self.timestampBaseline;
    for (int y = _scrollViewDocumentVisibleRect.origin.y / _cellSize.height;
         y < NSMaxY(_scrollViewDocumentVisibleRect) / _cellSize.height && y < _numberOfLines;
         y++) {
        [_timestampDrawHelper setDate:[_delegate drawingHelperTimestampForLine:y] forLine:y];
    }
}

- (void)drawTimestampsWithVirtualOffset:(CGFloat)virtualOffset {
    if (!self.shouldShowTimestamps) {
        return;
    }

    [self updateCachedMetrics];

    CGContextRef ctx = (CGContextRef)[[NSGraphicsContext currentContext] CGContext];
    if (!self.isRetina) {
        CGContextSetShouldSmoothFonts(ctx, NO);
    }
    // Note: for the foreground color, we don't use the dimmed version because it looks bad on
    // nonretina displays. That's why I go to the colormap instead of using -defaultForegroundColor.
    // Shrink the frame by the panel reservation so timestamps right-align at
    // the inner edge of the right-gutter panel area instead of at the very
    // right edge of PTYTextView (which would put them behind the panels).
    NSRect timestampFrame = _frame;
    timestampFrame.size.width -= _panelReservation;
    [_timestampDrawHelper drawInContext:[NSGraphicsContext currentContext]
                                  frame:timestampFrame
                          virtualOffset:virtualOffset];
    if (!self.isRetina) {
        CGContextSetShouldSmoothFonts(ctx, YES);
    }
}

+ (NSRect)rectForBadgeImageOfSize:(NSSize)imageSize
             destinationFrameSize:(NSSize)textViewSize
                    sourceRectPtr:(NSRect *)sourceRectPtr
                          margins:(NSEdgeInsets)margins
                 panelReservation:(CGFloat)panelReservation
                   verticalOffset:(CGFloat)verticalOffset{
    if (NSEqualSizes(NSZeroSize, imageSize)) {
        return NSZeroRect;
    }
    // Shrink the available width by the panel reservation so the badge
    // right-aligns at the inner edge of the right-gutter panel area (e.g. the
    // clippings panel) instead of at the very right edge of PTYTextView, which
    // would put it behind the panel. This mirrors how timestamps and
    // indicators clear the panels.
    NSRect destination = NSMakeRect(textViewSize.width - panelReservation - imageSize.width - margins.right,
                                    kiTermIndicatorStandardHeight + margins.top + verticalOffset,
                                    imageSize.width,
                                    imageSize.height);
    NSRect source = destination;
    source.origin.x -= destination.origin.x;
    source.origin.y -= destination.origin.y;
    source.origin.y = imageSize.height - (source.origin.y + source.size.height);
    *sourceRectPtr = source;
    return destination;
}

- (NSSize)drawBadgeInRect:(NSRect)rect
                  margins:(NSEdgeInsets)margins
            virtualOffset:(CGFloat)virtualOffset {
    NSRect source = NSZeroRect;
    const NSRect intersection =
        [iTermTextDrawingHelper rectForBadgeImageOfSize:_badgeImage.size
                                   destinationFrameSize:_frame.size
                                          sourceRectPtr:&source
                                                margins:NSEdgeInsetsMake(self.badgeTopMargin, 0, 0, self.badgeRightMargin)
                                       panelReservation:self.panelReservation
                                         verticalOffset:virtualOffset];
    if (NSEqualSizes(NSZeroSize, intersection.size)) {
        return NSZeroSize;
    }
    [_badgeImage it_drawInRect:intersection
                      fromRect:source
                     operation:NSCompositingOperationSourceOver
                      fraction:1
                respectFlipped:YES
                         hints:nil
                 virtualOffset:virtualOffset];

    NSSize imageSize = _badgeImage.size;
    imageSize.width += kBadgeMargin + margins.right;

    return imageSize;
}

// Assumes that updateButtonFrames was invoked by caller first.
- (void)drawButtons:(CGFloat)virtualOffset {
    NSColor *background = [[self.delegate drawingHelperColorForCode:ALTSEM_DEFAULT green:0 blue:0 colorMode:ColorModeAlternate bold:NO faint:NO isBackground:YES] colorWithAlphaComponent:_transparencyAlpha];
    NSColor *foreground = [self.delegate drawingHelperColorForCode:ALTSEM_DEFAULT green:0 blue:0 colorMode:ColorModeAlternate bold:NO faint:NO isBackground:NO];
    NSColor *selectedColor = [self.delegate drawingHelperColorForCode:ALTSEM_SELECTED green:0 blue:0 colorMode:ColorModeAlternate bold:NO faint:NO isBackground:YES];

    // Draw pill-shaped backgrounds for button groups
    NSArray<iTermButtonPillInfo *> *pillInfos = [self buttonPillInfos];
    const CGFloat scale = self.isRetina ? 2.0 : 1.0;
    for (iTermButtonPillInfo *pillInfo in pillInfos) {
        NSImage *pillImage = [iTermPillBackgroundGenerator generatePillImageWithSize:pillInfo.rect.size
                                                                   dividerXPositions:pillInfo.dividerXPositions
                                                                     backgroundColor:background
                                                                     foregroundColor:foreground
                                                                 pressedSegmentIndex:pillInfo.pressedButtonIndex
                                                                               scale:scale];
        // Draw at 1:1 scale (the image is already scaled internally)
        // Adjust y by 2 points to align with Metal renderer
        NSRect destRect = pillInfo.rect;
        destRect.origin.y -= virtualOffset;
        destRect.origin.y -= 2;
        [pillImage drawInRect:destRect
                     fromRect:NSMakeRect(0, 0, pillImage.size.width, pillImage.size.height)
                    operation:NSCompositingOperationSourceOver
                     fraction:1.0
               respectFlipped:YES
                        hints:nil];
    }

    // Draw buttons (they now have transparent backgrounds since drawsBackground was set to false)
    for (iTermTerminalButton *button in [self.delegate drawingHelperTerminalButtons]) {
        if (![self canDrawLine:button.absCoordForDesiredFrame.y - _totalScrollbackOverflow]) {
            continue;
        }
        [button drawWithBackgroundColor:background
                        foregroundColor:foreground
                          selectedColor:selectedColor
                                  frame:button.desiredFrame
                          virtualOffset:virtualOffset];
    }
}

- (iTermRectArray *)buttonsBackgroundRects {
    // Legacy method - still used for Metal path until pill renderer is integrated
    NSMutableDictionary<NSNumber *, NSValue *> *dict = [NSMutableDictionary dictionary];
    NSArray<iTermTerminalButton *> *buttons = [self.delegate drawingHelperTerminalButtons];
    for (iTermTerminalButton *button in buttons) {
        if (!button.wantsFrame) {
            continue;
        }
        VT100GridAbsCoord absCoord = [_delegate absCoordForButton:button];
        NSValue *value = dict[@(absCoord.y)];
        if (!value) {
            value = [NSValue valueWithRect:button.desiredFrame];
        } else {
            NSRect rect = value.rectValue;
            rect = NSUnionRect(rect, button.desiredFrame);
            value = [NSValue valueWithRect:rect];
        }
        dict[@(absCoord.y)] = value;
    }
    iTermMutableRectArray *result = [[iTermMutableRectArray alloc] init];
    [dict enumerateKeysAndObjectsUsingBlock:^(NSNumber * _Nonnull key, NSValue *value, BOOL * _Nonnull stop) {
        const NSRect rect = value.rectValue;
        [result append:NSInsetRect(rect, -4, -2)];
    }];
    return result;
}

- (NSArray<iTermButtonPillInfo *> *)buttonPillInfos {
    NSArray<iTermTerminalButton *> *buttons = [self.delegate drawingHelperTerminalButtons];
    __weak __typeof(self) weakSelf = self;
    // Add an extra cell width of horizontal padding so edge buttons don't look off-center
    const CGFloat horizontalPadding = 6.0 + _cellSize.width;
    return [iTermButtonPillInfo createPillInfosFrom:buttons
                                  absCoordProvider:^VT100GridAbsCoord(iTermTerminalButton *button) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return VT100GridAbsCoordMake(-1, -1);
        }
        return [strongSelf->_delegate absCoordForButton:button];
    }
                                 horizontalPadding:horizontalPadding
                                   verticalPadding:2.0];
}

- (NSArray<iTermTerminalButton *> *)updateButtonFrames {
    const VT100GridCoordRange drawableCoordRange = [self drawableCoordRangeForRect:_visibleRectExcludingTopMargin];
    const long long minAbsY = drawableCoordRange.start.y + _totalScrollbackOverflow;
    const CGFloat margin = [iTermPreferences sideMargins];
    int floatingCount = 0;
    NSMutableDictionary<NSNumber *, NSMutableIndexSet *> *usedDict = [NSMutableDictionary dictionary];
    NSMutableArray<iTermTerminalButton *> *buttons = [NSMutableArray array];
    for (iTermTerminalButton *button in [self.delegate drawingHelperTerminalButtons]) {
        CGFloat x;
        button.enclosingSessionWidth = _gridSize.width;
        VT100GridAbsCoord absCoord = [_delegate absCoordForButton:button];
        int proposedX;
        int widthInCells = ceil([button sizeWithCellSize:_cellSize].width / self.cellSize.width) + 2;
        if (absCoord.x < 0) {
            // Floating button. Start 3 cells from right edge to leave room for pill padding.
            proposedX = self.gridSize.width - 3 - floatingCount * widthInCells;
            floatingCount += 1;
        } else {
            // Absolutely positioned button
            proposedX = absCoord.x;
        }
        long long effectiveAbsY = MAX(absCoord.y, minAbsY);
        NSMutableIndexSet *used = usedDict[@(effectiveAbsY)];
        if (!used) {
            used = [NSMutableIndexSet indexSet];
            usedDict[@(effectiveAbsY)] = used;
        }
        while (proposedX > 0 && [used intersectsIndexesInRange:NSMakeRange(proposedX, widthInCells)]) {
            proposedX -= 1;
        }
        if (proposedX >= 0) {
            x = margin + proposedX * self.cellSize.width;
            [used addIndexesInRange:NSMakeRange(proposedX, widthInCells)];
        } else {
            DLog(@"Out of space for %@", button);
            button.desiredFrame = NSZeroRect;
            continue;
        }
        button.desiredFrame = [button frameWithX:x
                                            absY:absCoord.y
                                      minAbsLine:minAbsY
                                cumulativeOffset:_totalScrollbackOverflow
                                        cellSize:_cellSize];
        [buttons addObject:button];
        DLog(@"Set desired frame of %@ to %@", button, NSStringFromRect(button.desiredFrame));
        if (_selectedCommandRegion.length > 0 && absCoord.y - self.totalScrollbackOverflow == NSMaxRange(_selectedCommandRegion)) {
            NSRect frame = button.desiredFrame;
            button.shift = 2;
            frame.origin.y += button.shift;
            button.desiredFrame = frame;
        } else {
            button.shift = 0;
        }
        absCoord.x = proposedX;
        absCoord.y = effectiveAbsY;
        button.absCoordForDesiredFrame = absCoord;
        DLog(@"Set desired frame of %@ to %@ from minAbsLine:%@ = (%@ + %@) visibleRect:%@ cumulativeOffset:%@ cellSize.height:%@",
             button,
             NSStringFromRect(button.desiredFrame),
             @(drawableCoordRange.start.y + _totalScrollbackOverflow),
             @(drawableCoordRange.start.y),
             @(_totalScrollbackOverflow),
             NSStringFromRect(_visibleRectExcludingTopMargin),
             @(_totalScrollbackOverflow),
             @(_cellSize.height));
    }
    return buttons;
}

#pragma mark - Drawing: Drop targets

- (void)drawDropTargetsWithVirtualOffset:(CGFloat)virtualOffset {
    NSColor *scrimColor;
    NSColor *borderColor;
    NSColor *labelColor;
    NSColor *outlineColor;

    if ([[self defaultBackgroundColor] isDark]) {
        outlineColor = [NSColor whiteColor];
        scrimColor = [NSColor whiteColor];
        borderColor = [NSColor lightGrayColor];
        labelColor = [NSColor blackColor];
    } else {
        outlineColor = [NSColor blackColor];
        scrimColor = [NSColor blackColor];
        borderColor = [NSColor darkGrayColor];
        labelColor = [NSColor whiteColor];
    }
    scrimColor = [scrimColor colorWithAlphaComponent:0.6];

    NSDictionary *attributes = @{ NSForegroundColorAttributeName: labelColor,
                                  NSStrokeWidthAttributeName: @-4,
                                  NSStrokeColorAttributeName: outlineColor };

    [self enumerateDropTargets:^(NSString *label, NSRange range) {
        NSRect rect = NSMakeRect(0,
                                 range.location * _cellSize.height,
                                 _scrollViewDocumentVisibleRect.size.width,
                                 _cellSize.height * range.length);

        if (NSLocationInRange(_dropLine, range)) {
            [[[NSColor selectedControlColor] colorWithAlphaComponent:0.7] set];
        } else {
            [scrimColor set];
        }
        iTermRectFillUsingOperation(rect, NSCompositingOperationSourceOver, virtualOffset);

        [borderColor set];
        iTermFrameRect(rect, virtualOffset);

        [label it_drawInRect:rect
              withAttributes:[label attributesUsingFont:[NSFont boldSystemFontOfSize:8]
                                            fittingSize:rect.size
                                             attributes:attributes]
               virtualOffset:virtualOffset];
    }];
}

- (void)enumerateDropTargets:(void (^NS_NOESCAPE)(NSString *, NSRange))block {
    NSRect rect = _scrollViewDocumentVisibleRect;
    VT100GridCoordRange coordRange = [self drawableCoordRangeForRect:rect];
    CGFloat y = coordRange.start.y * _cellSize.height;
    NSMutableArray *labels = [NSMutableArray array];
    NSMutableArray *lineRanges = [NSMutableArray array];
    int firstLine = coordRange.start.y;
    for (int line = coordRange.start.y; line <= coordRange.end.y; line++, y += _cellSize.height) {
        NSString *label = [_delegate drawingHelperLabelForDropTargetOnLine:line];
        if (!label) {
            continue;
        }
        NSString *previousLabel = labels.lastObject;
        if ([label isEqualToString:previousLabel]) {
            [labels removeLastObject];
            [lineRanges removeLastObject];
        } else {
            firstLine = line;
        }
        [labels addObject:label];
        [lineRanges addObject:[NSValue valueWithRange:NSMakeRange(firstLine, line - firstLine + 1)]];
    }
    for (NSInteger i = 0; i < labels.count; i++) {
        block(labels[i], [lineRanges[i] rangeValue]);
    }
}

#pragma mark - Drawing: Foreground

static BOOL NSRangesAdjacent(NSRange lhs, NSRange rhs) {
    if (lhs.location == NSNotFound || rhs.location == NSNotFound) {
        return NO;
    }

    return NSMaxRange(lhs) == rhs.location || NSMaxRange(rhs) == lhs.location;
}

// The geometry for drawing the row's complex-script words at their natural width, or nil to draw
// every column one cell wide. complexRange is the row's iTermRangeOfCellsNeedingShaping; callers
// compute it only for rows that iTermNaturalWidthLayoutAppliesToRow allows or that need it anyway.
static iTermColumnGeometry *iTermNaturalWidthGeometryForLine(iTermAttributedStringBuilder *builder,
                                                            const screen_char_t *line,
                                                            int width,
                                                            NSRange complexRange,
                                                            iTermBidiDisplayInfo *bidiInfo,
                                                            iTermLineAttribute lineAttribute,
                                                            id<iTermExternalAttributeIndexReading> eaIndex) {
    if (complexRange.location == NSNotFound ||
        !iTermNaturalWidthLayoutAppliesToRow([iTermAdvancedSettingsModel naturalWidthComplexScripts],
                                             bidiInfo != nil,
                                             lineAttribute)) {
        return nil;
    }
    return [builder naturalWidthGeometryForLine:line
                                          width:width
                                   complexRange:complexRange
                             externalAttributes:eaIndex];
}

NSArray<iTermBoxedBackgroundColorRun *> *iTermCombineBackgroundRunsForUnprocessedForeground(NSArray<iTermBoxedBackgroundColorRun *> *runs,
                                                                                            BOOL shapeAcrossHighlightEdges,
                                                                                            BOOL shapeAcrossFaintEdges) {
    NSMutableArray<iTermBoxedBackgroundColorRun *> *combinedRuns = [NSMutableArray array];
    iTermBackgroundColorRun previousRun = { {0} };
    BOOL havePreviousRun = NO;
    for (iTermBoxedBackgroundColorRun *run in runs) {
        if (!havePreviousRun) {
            havePreviousRun = YES;
            previousRun = *run.valuePointer;
        } else if ((shapeAcrossHighlightEdges || (run.valuePointer->selected == previousRun.selected &&
                             run.valuePointer->isMatch == previousRun.isMatch)) &&
                   (shapeAcrossFaintEdges || (!run.valuePointer->beneathFaintText &&
                                              !previousRun.beneathFaintText)) &&
                   NSRangesAdjacent(previousRun.modelRange, run.valuePointer->modelRange)) {
            // Combine with preceding run. On a bidi or complex-script line
            // this may cross a selection or find-match edge so a word is
            // shaped as a whole; the text colors are then chosen per cell.
            previousRun.visualRange = NSUnionRange(previousRun.visualRange, run.valuePointer->visualRange);
            previousRun.modelRange = NSUnionRange(previousRun.modelRange, run.valuePointer->modelRange);
            previousRun.selected = previousRun.selected && run.valuePointer->selected;
            previousRun.isMatch = previousRun.isMatch && run.valuePointer->isMatch;
            previousRun.beneathFaintText = previousRun.beneathFaintText || run.valuePointer->beneathFaintText;
        } else {
            // Allow this run to remain.
            [combinedRuns addObject:[iTermBoxedBackgroundColorRun boxedBackgroundColorRunWithValue:previousRun]];
            previousRun = *run.valuePointer;
        }
    }
    if (havePreviousRun) {
        [combinedRuns addObject:[iTermBoxedBackgroundColorRun boxedBackgroundColorRunWithValue:previousRun]];
    }
    return combinedRuns;
}

// Draw assuming no foreground color processing. Keeps glyphs together in a single background color run across different background colors.
- (void)drawUnprocessedForegroundForBackgroundRunArrays:(NSArray<iTermBackgroundColorRunsInLine *> *)backgroundRunArrays
                               drawOffscreenCommandLine:(BOOL)drawOffscreenCommandLine
                                                    ctx:(CGContextRef)ctx
                                          virtualOffset:(CGFloat)virtualOffset {
    // Combine runs on each line, except those with different values of
    // `selected` or `match`, or when faint text is present (both only outside bidi and
    // complex-script lines).
    // Those properties affect foreground color and must split ligatures up and process foreground
    // color separately.
    NSArray<iTermBackgroundColorRunsInLine *> *fakeRunArrays = [backgroundRunArrays mapWithBlock:^id(iTermBackgroundColorRunsInLine *runs) {
        // Only a line with a selection or find-match edge can combine
        // differently on a bidi or complex-script line, so skip the lookup otherwise.
        BOOL hasHighlightEdge = NO;
        for (NSUInteger i = 1; i < runs.array.count; i++) {
            const iTermBackgroundColorRun *lhs = runs.array[i - 1].valuePointer;
            const iTermBackgroundColorRun *rhs = runs.array[i].valuePointer;
            if (lhs->selected != rhs->selected || lhs->isMatch != rhs->isMatch) {
                hasHighlightEdge = YES;
                break;
            }
        }
        // Words must be shaped whole across selection and find-match edges, with the text colors
        // then decided per cell, on a bidi line, where a split severs Arabic joining, or on a line
        // with characters in a script whose shaping spans cells, where it breaks a Devanagari
        // conjunct. The row's complex range was found when its runs were built.
        // Faint text splits runs too, where faintness or the background behind faint text changes.
        BOOL hasFaintEdge = NO;
        for (NSUInteger i = 1; i < runs.array.count; i++) {
            if (runs.array[i - 1].valuePointer->beneathFaintText || runs.array[i].valuePointer->beneathFaintText) {
                hasFaintEdge = YES;
                break;
            }
        }
        const BOOL shapesAcrossCells =
            ((hasHighlightEdge || hasFaintEdge) &&
             [self canDrawLine:runs.line] &&
             (runs.complexRange.location != NSNotFound ||
              [self metadataOnLine:runs.sourceLine].rtlFound));
        NSArray<iTermBoxedBackgroundColorRun *> *combinedRuns =
            iTermCombineBackgroundRunsForUnprocessedForeground(runs.array,
                                                               shapesAcrossCells && hasHighlightEdge,
                                                               shapesAcrossCells && hasFaintEdge);

        iTermBackgroundColorRunsInLine *fakeRuns = [[iTermBackgroundColorRunsInLine alloc] init];
        fakeRuns.line = runs.line;
        fakeRuns.sourceLine = runs.sourceLine;
        fakeRuns.y = runs.y;
        fakeRuns.numberOfEquivalentRows = runs.numberOfEquivalentRows;
        fakeRuns.array = combinedRuns;
        fakeRuns.complexRange = runs.complexRange;
        fakeRuns.columnGeometry = runs.columnGeometry;
        return fakeRuns;
    }];
    [self drawForegroundForBackgroundRunArrays:fakeRunArrays
                      drawOffscreenCommandLine:drawOffscreenCommandLine
                                           ctx:ctx
                                 virtualOffset:virtualOffset];
}

// Draws
- (void)drawForegroundForBackgroundRunArrays:(NSArray<iTermBackgroundColorRunsInLine *> *)backgroundRunArrays
                    drawOffscreenCommandLine:(BOOL)drawOffscreenCommandLine
                                         ctx:(CGContextRef)ctx
                               virtualOffset:(CGFloat)virtualOffset {
    iTermBackgroundColorRunsInLine *representativeRunArray = nil;
    NSInteger count = 0;
    const int firstLine = [self rangeOfVisibleRows].location;
    const CGFloat vmargin = [iTermPreferences topBottomMargins];
    for (iTermBackgroundColorRunsInLine *runArray in backgroundRunArrays) {
        if (count == 0) {
            representativeRunArray = runArray;
            count = runArray.numberOfEquivalentRows;
        }
        count--;
        const BOOL isOffscreenCommandLine = (_offscreenCommandLine && runArray.line == firstLine);
        CGFloat y = runArray.y;
        if (isOffscreenCommandLine && !drawOffscreenCommandLine) {
            continue;
        } else if (!isOffscreenCommandLine && drawOffscreenCommandLine) {
            continue;
        } else if (isOffscreenCommandLine && drawOffscreenCommandLine) {
            y -= vmargin + 1;
        }
        [self drawForegroundForSourceLineNumber:runArray.sourceLine
                              displayLineNumber:runArray.line
                                              y:y
                                 backgroundRuns:representativeRunArray.array
                                   complexRange:runArray.complexRange
                                 columnGeometry:runArray.columnGeometry
                                        context:ctx
                                  virtualOffset:virtualOffset];
    }
}

- (void)drawForegroundForSourceLineNumber:(int)sourceLineNumber
                        displayLineNumber:(int)displayLineNumber
                                  y:(CGFloat)y
                     backgroundRuns:(NSArray<iTermBoxedBackgroundColorRun *> *)backgroundRuns
                       complexRange:(NSRange)complexRange
                     columnGeometry:(iTermColumnGeometry *)columnGeometry
                            context:(CGContextRef)ctx
                      virtualOffset:(CGFloat)virtualOffset {
    if (![self canDrawLine:displayLineNumber]) {
        return;
    }
    [self drawCharactersForDisplayLine:displayLineNumber
                            sourceLine:sourceLineNumber
                                   atY:y
                        backgroundRuns:backgroundRuns
                          complexRange:complexRange
                        columnGeometry:columnGeometry
                               context:ctx
                         virtualOffset:virtualOffset];
    if (sourceLineNumber == displayLineNumber) {
        [self drawNoteRangesOnLine:sourceLineNumber
                    columnGeometry:columnGeometry
                     virtualOffset:virtualOffset];
    }

    if (_debug) {
        NSString *s = [NSString stringWithFormat:@"%d", displayLineNumber];
        [s it_drawAtPoint:NSMakePoint(0, y)
           withAttributes:@{ NSForegroundColorAttributeName: [NSColor blackColor],
                             NSBackgroundColorAttributeName: [NSColor whiteColor],
                             NSFontAttributeName: [NSFont systemFontOfSize:8] }
            virtualOffset:virtualOffset];
    }
}

#pragma mark - Drawing: Text

// complexRange and columnGeometry are the row's, from -setShapingOfRuns:..., which lays out the
// same row this reads.
- (void)drawCharactersForDisplayLine:(int)displayLine
                          sourceLine:(int)sourceLine
                          atY:(CGFloat)y
               backgroundRuns:(NSArray<iTermBoxedBackgroundColorRun *> *)backgroundRuns
                 complexRange:(NSRange)complexRange
               columnGeometry:(iTermColumnGeometry *)columnGeometry
                      context:(CGContextRef)ctx
                virtualOffset:(CGFloat)virtualOffset {
    // Everything below reads a full row.
    NS_VALID_UNTIL_END_OF_SCOPE ScreenCharArray *paddedOffscreenCommandLine = nil;
    const screen_char_t *theLine = [self fullWidthLineAtIndex:sourceLine
                                                      storage:&paddedOffscreenCommandLine];
    iTermImmutableMetadata metadata = [self metadataOnLine:sourceLine];
    id<iTermExternalAttributeIndexReading> eaIndex = iTermImmutableMetadataGetExternalAttributesIndex(metadata);
    const BOOL rtlFound = metadata.rtlFound;
    iTermBidiDisplayInfo *bidiInfo = rtlFound ? [self bidiInfoForLine:sourceLine] : nil;
    NSData *matches = [_delegate drawingHelperMatchesOnLine:sourceLine];
    // On a bidi or complex-script line a run may span a selection or find-match
    // edge (see iTermCombineBackgroundRunsForUnprocessedForeground), so the
    // attributed string builder decides those colors per cell from these.
    NSIndexSet *selectedIndexes = nil;
    if (rtlFound || complexRange.location != NSNotFound) {
        selectedIndexes = [_selection selectedIndexesIncludingTabFillersInAbsoluteLine:sourceLine + _totalScrollbackOverflow] ?: [NSIndexSet indexSet];
    }
    if (sourceLine != displayLine) {
        matches = nil;
        if (selectedIndexes) {
            selectedIndexes = [NSIndexSet indexSet];
        }
    }
    // A block cursor fading with Smooth Blink draws the character in its cell itself, so that
    // each glyph there is drawn once.
    const BOOL leaveOutCursorCell = (_cursorCellLeftOutForFade &&
                                     displayLine == _cursorCoord.y + _numberOfScrollbackLines);
    if (leaveOutCursorCell) {
        CGContextSaveGState(ctx);
        CGContextAddRect(ctx, CGContextGetClipBoundingBox(ctx));
        CGContextAddRect(ctx, NSRectSubtractingVirtualOffset(_leftOutCursorCellRect, virtualOffset));
        CGContextEOClip(ctx);
    }
    const BOOL drawsShapedWordsWhole = (backgroundRuns.count > 1 &&
                                        [self textAppearanceDependsOnBackgroundColor] &&
                                        !iTermLineAttributeIsDoubleWidth(metadata.lineAttribute) &&
                                        (rtlFound || complexRange.location != NSNotFound));
    if (drawsShapedWordsWhole) {
        [self drawShapedWordsWholeForLine:theLine
                                 bidiInfo:bidiInfo
                       externalAttributes:eaIndex
                         sourceLineNumber:sourceLine
                        displayLineNumber:displayLine
                                      atY:y
                           backgroundRuns:backgroundRuns
                             complexRange:complexRange
                          selectedIndexes:selectedIndexes
                                  matches:matches
                                  context:ctx
                            virtualOffset:virtualOffset
                            lineAttribute:metadata.lineAttribute
                           columnGeometry:columnGeometry];
        if (leaveOutCursorCell) {
            CGContextRestoreGState(ctx);
        }
        return;
    }
    for (iTermBoxedBackgroundColorRun *box in backgroundRuns) {
        iTermBackgroundColorRun *run = box.valuePointer;
        NSPoint textOrigin = NSMakePoint([iTermPreferences sideMargins],
                                         y);
        [self constructAndDrawRunsForLine:theLine
                                 bidiInfo:bidiInfo
                       externalAttributes:eaIndex
                          sourceLineNumer:sourceLine
                        displayLineNumber:displayLine
                                  inRange:run->modelRange
                          startingAtPoint:textOrigin
                               bgselected:run->selected
                          selectedIndexes:selectedIndexes
                                  bgColor:box.unprocessedBackgroundColor
                 processedBackgroundColor:box.backgroundColor
                                 colorRun:box.valuePointer
                                  matches:matches
                           forceTextColor:nil
                                  context:ctx
                            virtualOffset:virtualOffset
                            lineAttribute:metadata.lineAttribute
                           columnGeometry:columnGeometry];
    }
    if (leaveOutCursorCell) {
        CGContextRestoreGState(ctx);
    }
}

// Splits a row's background runs into groups of consecutive runs, returned as ranges of indexes
// into `runs`. An edge between two runs in a group may fall inside text that is shaped as a unit:
// anywhere on a bidi row, where a split severs Arabic joining, and otherwise strictly inside the
// row's complex range, where a split may break a Devanagari conjunct.
static NSArray<NSValue *> *iTermGroupsOfRunsShapedTogether(NSArray<iTermBoxedBackgroundColorRun *> *runs,
                                                           NSRange complexRange,
                                                           BOOL bidi) {
    NSMutableArray<NSValue *> *groups = [NSMutableArray array];
    NSUInteger start = 0;
    for (NSUInteger i = 1; i <= runs.count; i++) {
        BOOL joinsPrevious = NO;
        if (i < runs.count) {
            const NSRange lhs = runs[i - 1].valuePointer->modelRange;
            const NSRange rhs = runs[i].valuePointer->modelRange;
            if (NSRangesAdjacent(lhs, rhs)) {
                const NSUInteger edge = MAX(lhs.location, rhs.location);
                joinsPrevious = (bidi ||
                                 (complexRange.location != NSNotFound &&
                                  edge > complexRange.location &&
                                  edge < NSMaxRange(complexRange)));
            }
        }
        if (!joinsPrevious) {
            [groups addObject:[NSValue valueWithRange:NSMakeRange(start, i - start)]];
            start = i;
        }
    }
    return groups;
}

// Draws a row's text when text colors depend on the background (see
// -textAppearanceDependsOnBackgroundColor), so each background run's text needs that run's colors.
// Drawing each run's cells by themselves would split a word that is shaped as a unit wherever a run
// edge crosses it, such as where faint text or a background color starts inside a conjunct. So
// within a group of runs that may share such a word, this draws the whole group's text once for
// each distinct appearance among its runs, with that appearance's colors, clipped to the columns
// of the cells that have it. Every column belongs to exactly one appearance, so every pixel gets
// the colors for the background beneath it, and the word keeps its shape. A group with one
// appearance (such as a right-to-left row, whose runs are about one per cell) is drawn once,
// unclipped. The group's outer edges are not clipped, so ink that overflows its cells is drawn as
// it is elsewhere.
- (void)drawShapedWordsWholeForLine:(const screen_char_t *)theLine
                           bidiInfo:(iTermBidiDisplayInfo *)bidiInfo
                 externalAttributes:(id<iTermExternalAttributeIndexReading>)eaIndex
                   sourceLineNumber:(int)sourceLineNumber
                  displayLineNumber:(int)displayLineNumber
                                atY:(CGFloat)y
                     backgroundRuns:(NSArray<iTermBoxedBackgroundColorRun *> *)backgroundRuns
                       complexRange:(NSRange)complexRange
                    selectedIndexes:(NSIndexSet *)selectedIndexes
                            matches:(NSData *)matches
                            context:(CGContextRef)ctx
                      virtualOffset:(CGFloat)virtualOffset
                      lineAttribute:(iTermLineAttribute)lineAttribute
                     columnGeometry:(iTermColumnGeometry *)columnGeometry {
    const CGFloat sideMargin = [iTermPreferences sideMargins];
    // Glyphs may reach above and below their row, so clip only horizontally.
    const CGFloat clipTop = y - virtualOffset - 2 * _cellSize.height;
    const CGFloat clipHeight = 5 * _cellSize.height;
    // Backgrounds are filled from these same floored column edges.
    CGFloat (^xForColumn)(NSUInteger) = ^CGFloat(NSUInteger column) {
        return floor(sideMargin + [iTermColumnGeometry xForColumn:(int)column
                                                         geometry:columnGeometry
                                                        cellWidth:self->_cellSize.width]);
    };
    NSArray<NSValue *> *groups = iTermGroupsOfRunsShapedTogether(backgroundRuns,
                                                                 complexRange,
                                                                 bidiInfo != nil);
    DLog(@"Row %d: %@ runs in %@ groups", displayLineNumber, @(backgroundRuns.count), @(groups.count));
    for (NSValue *value in groups) {
        const NSRange group = value.rangeValue;
        NSRange groupModelRange = backgroundRuns[group.location].valuePointer->modelRange;
        // One representative run per distinct appearance, and the visual columns of its cells.
        // A run's visualRange can't be used: on a bidi row it spans every column between its
        // cells, so runs' spans overlap.
        NSMutableArray<iTermBoxedBackgroundColorRun *> *appearances = [NSMutableArray array];
        NSMutableArray<NSMutableIndexSet *> *appearanceColumns = [NSMutableArray array];
        NSMutableIndexSet *groupColumns = [NSMutableIndexSet indexSet];
        for (NSUInteger i = group.location; i < NSMaxRange(group); i++) {
            iTermBoxedBackgroundColorRun *box = backgroundRuns[i];
            const iTermBackgroundColorRun *run = box.valuePointer;
            groupModelRange = NSUnionRange(groupModelRange, run->modelRange);
            NSUInteger appearance = [appearances indexOfObjectPassingTest:^BOOL(iTermBoxedBackgroundColorRun *other, NSUInteger idx, BOOL *stop) {
                return iTermBackgroundColorRunsEqual(other.valuePointer, run);
            }];
            if (appearance == NSNotFound) {
                appearance = appearances.count;
                [appearances addObject:box];
                [appearanceColumns addObject:[NSMutableIndexSet indexSet]];
            }
            for (NSUInteger logical = run->modelRange.location; logical < NSMaxRange(run->modelRange); logical++) {
                const NSUInteger visual = bidiInfo ? [bidiInfo visualForLogical:(int)logical] : logical;
                [appearanceColumns[appearance] addIndex:visual];
                [groupColumns addIndex:visual];
            }
        }
        const BOOL clips = appearances.count > 1;
        for (NSUInteger a = 0; a < appearances.count; a++) {
            iTermBoxedBackgroundColorRun *box = appearances[a];
            iTermBackgroundColorRun *run = box.valuePointer;
            if (clips) {
                NSMutableData *rectsData = [NSMutableData data];
                [appearanceColumns[a] enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
                    const BOOL openLeft = range.location == groupColumns.firstIndex;
                    const BOOL openRight = NSMaxRange(range) == groupColumns.lastIndex + 1;
                    const CGFloat left = openLeft ? 0 : xForColumn(range.location);
                    const CGFloat width = openRight ? CGFLOAT_MAX : xForColumn(NSMaxRange(range)) - left;
                    const CGRect rect = CGRectMake(left, clipTop, width, clipHeight);
                    [rectsData appendBytes:&rect length:sizeof(rect)];
                }];
                CGContextSaveGState(ctx);
                CGContextClipToRects(ctx, rectsData.bytes, rectsData.length / sizeof(CGRect));
            }
            [self constructAndDrawRunsForLine:theLine
                                     bidiInfo:bidiInfo
                           externalAttributes:eaIndex
                              sourceLineNumer:sourceLineNumber
                            displayLineNumber:displayLineNumber
                                      inRange:groupModelRange
                              startingAtPoint:NSMakePoint(sideMargin, y)
                                   bgselected:run->selected
                              selectedIndexes:selectedIndexes
                                      bgColor:box.unprocessedBackgroundColor
                     processedBackgroundColor:box.backgroundColor
                                     colorRun:run
                                      matches:matches
                               forceTextColor:nil
                                      context:ctx
                                virtualOffset:virtualOffset
                                lineAttribute:lineAttribute
                               columnGeometry:columnGeometry];
            if (clips) {
                CGContextRestoreGState(ctx);
            }
        }
    }
}

- (void)constructAndDrawRunsForLine:(const screen_char_t *)theLine
                           bidiInfo:(iTermBidiDisplayInfo *)bidiInfo
                 externalAttributes:(id<iTermExternalAttributeIndexReading>)eaIndex
                    sourceLineNumer:(int)sourceLineNumber
                  displayLineNumber:(int)displayLineNumber
                            inRange:(NSRange)indexRange
                    startingAtPoint:(NSPoint)initialPoint
                         bgselected:(BOOL)bgselected
                    selectedIndexes:(NSIndexSet *)selectedIndexes
                            bgColor:(NSColor *)bgColor
           processedBackgroundColor:(NSColor *)processedBackgroundColor
                           colorRun:(iTermBackgroundColorRun *)colorRun
                            matches:(NSData *)matches
                     forceTextColor:(NSColor *)forceTextColor  // optional
                            context:(CGContextRef)ctx
                      virtualOffset:(CGFloat)virtualOffset
                      lineAttribute:(iTermLineAttribute)lineAttribute
                     columnGeometry:(iTermColumnGeometry *)columnGeometry {
    CTVector(CGFloat) positions;
    CTVectorCreate(&positions, _gridSize.width);

    while (indexRange.location > 0 &&
           (ScreenCharIsDWC_RIGHT(theLine[indexRange.location]) ||
            ScreenCharIsDWL_SPACER(theLine[indexRange.location]))) {
        // Don't try to start drawing in the middle of a double-width character
        // or on a DWL_SPACER. Back up over the full sequence.
        indexRange.location -= 1;
        indexRange.length += 1;
        initialPoint.x -= _cellSize.width;
    }

    DLog(@"row %f: %@", (initialPoint.y - virtualOffset) / self.cellSize.height, ScreenCharArrayToStringDebug(theLine, _gridSize.width));

    iTermPreciseTimerStatsStartTimer(&_stats[TIMER_STAT_CONSTRUCTION]);
    NSArray<id<iTermAttributedString>> *attributedStrings =
    [_attributedStringBuilder attributedStringsForLine:theLine
                                              bidiInfo:bidiInfo
                                    externalAttributes:eaIndex
                                                 range:indexRange
                                       hasSelectedText:bgselected
                                       selectedIndexes:selectedIndexes
                                       backgroundColor:bgColor
                                        forceTextColor:forceTextColor
                                              colorRun:colorRun
                                           findMatches:matches
                                       underlinedRange:[self underlinedRangeOnLine:sourceLineNumber + _totalScrollbackOverflow]
                                             positions:&positions
                                        columnGeometry:columnGeometry];
    iTermPreciseTimerStatsMeasureAndAccumulate(&_stats[TIMER_STAT_CONSTRUCTION]);

    iTermPreciseTimerStatsStartTimer(&_stats[TIMER_STAT_DRAW]);
    NSPoint adjustedPoint = initialPoint;
    if (_offscreenCommandLine && displayLineNumber == [self rangeOfVisibleRows].location) {
        adjustedPoint.y += iTermOffscreenCommandLineVerticalPadding;
    }

    if (iTermLineAttributeIsDoubleWidth(lineAttribute)) {
        // Scale the context 2x horizontally. Halve x positions so they end up
        // correct after the scale. The scale makes each glyph 2x wider while
        // the halved positions keep them in the right cells.
        CGContextSaveGState(ctx);
        if (lineAttribute == iTermLineAttributeDoubleHeightTop ||
            lineAttribute == iTermLineAttributeDoubleHeightBottom) {
            // Clip to the row rect to prevent 2x-tall glyphs from bleeding
            // into adjacent rows. Account for virtualOffset since the actual
            // drawing position subtracts it from y.
            CGContextClipToRect(ctx, CGRectMake(0, adjustedPoint.y - virtualOffset, CGFLOAT_MAX, _cellSize.height));
        }
        CGContextScaleCTM(ctx, 2.0, 1.0);
        // Halve the x coordinate of the drawing point.
        adjustedPoint.x /= 2.0;
        // Halve all character x positions.
        for (int i = 0; i < CTVectorCount(&positions); i++) {
            CGFloat *p = CTVectorElementsFromIndex(&positions, i);
            *p /= 2.0;
        }
    }

    [self drawMultipartAttributedString:attributedStrings
                                atPoint:adjustedPoint
                                 origin:VT100GridCoordMake(indexRange.location, displayLineNumber)
                              positions:&positions
                              inContext:ctx
                        backgroundColor:processedBackgroundColor
                          virtualOffset:virtualOffset
                          lineAttribute:lineAttribute];

    if (iTermLineAttributeIsDoubleWidth(lineAttribute)) {
        CGContextRestoreGState(ctx);
    }

    CTVectorDestroy(&positions);
    iTermPreciseTimerStatsMeasureAndAccumulate(&_stats[TIMER_STAT_DRAW]);
}

- (void)drawMultipartAttributedString:(NSArray<id<iTermAttributedString>> *)attributedStrings
                              atPoint:(NSPoint)initialPoint
                               origin:(VT100GridCoord)initialOrigin
                            positions:(CTVector(CGFloat) *)positions
                            inContext:(CGContextRef)ctx
                      backgroundColor:(NSColor *)backgroundColor
                        virtualOffset:(CGFloat)virtualOffset
                        lineAttribute:(iTermLineAttribute)lineAttribute {
    _currentLineAttribute = lineAttribute;
    // HDR text only brightens text over a dark background. The default
    // background was checked in -updateHDRTextGain; this checks the run's own
    // background (a selection, reverse video, or an app-painted color), as the
    // GPU renderer does per cell.
    const CGFloat savedHDRTextGain = _hdrTextGain;
    if (_hdrTextGain > 1 && backgroundColor && !backgroundColor.isDark && !_hdrTextGainDecidedForCursorCell) {
        _hdrTextGain = 1;
    }
    const NSPoint point = initialPoint;
    VT100GridCoord origin = initialOrigin;
    NSInteger start = 0;
    for (id<iTermAttributedString> singlePartAttributedString in attributedStrings) {
        CGFloat *subpositions = CTVectorElementsFromIndex(positions, start);
        start += singlePartAttributedString.length;
        int numCellsDrawn;
        if ([singlePartAttributedString isKindOfClass:[NSAttributedString class]]) {
            numCellsDrawn = [self drawSinglePartAttributedString:(NSAttributedString *)singlePartAttributedString
                                                         atPoint:point
                                                          origin:origin
                                                       positions:subpositions
                                                       inContext:ctx
                                                 backgroundColor:backgroundColor
                                                   virtualOffset:virtualOffset];
        } else {
            NSPoint offsetPoint = point;
            offsetPoint.y -= round((_cellSize.height - _cellSizeWithoutSpacing.height) / 2.0);
            numCellsDrawn = [self drawFastPathString:(iTermCheapAttributedString *)singlePartAttributedString
                                             atPoint:offsetPoint
                                     unadjustedPoint:point
                                              origin:origin
                                           positions:subpositions
                                           inContext:ctx
                                     backgroundColor:backgroundColor
                                       virtualOffset:virtualOffset];
        }
//        [[NSColor colorWithRed:arc4random_uniform(255) / 255.0
//                         green:arc4random_uniform(255) / 255.0
//                          blue:arc4random_uniform(255) / 255.0
//                         alpha:1] set];
//        iTermFrameRect(NSMakeRect(point.x + subpositions[0], point.y, numCellsDrawn * _cellSize.width, _cellSize.height), virtualOffset);

        origin.x += numCellsDrawn;

    }
    _hdrTextGain = savedHDRTextGain;
}

- (void)drawBoxDrawingCharacter:(UTF32Char)theCharacter
                 withAttributes:(NSDictionary *)attributes
                             at:(NSPoint)pos
                  virtualOffset:(CGFloat)virtualOffset {
    NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
    [ctx saveGraphicsState];
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:pos.x yBy:pos.y - virtualOffset];
    [transform concat];

    CGColorRef color = (__bridge CGColorRef)attributes[(__bridge NSString *)kCTForegroundColorAttributeName];
    NSSize cellSize = _cellSize;
    if (_currentLineAttribute == iTermLineAttributeDoubleHeightTop ||
        _currentLineAttribute == iTermLineAttributeDoubleHeightBottom) {
        cellSize.height *= 2;
        if (_currentLineAttribute == iTermLineAttributeDoubleHeightBottom) {
            // Shift the 2x box up by one cell so the bottom half lands in the
            // clipped row. In flipped screen coords, up = negative y.
            NSAffineTransform *shift = [NSAffineTransform transform];
            [shift translateXBy:0 yBy:-_cellSize.height];
            [shift concat];
        }
    }
    [iTermBoxDrawingBezierCurveFactory drawCodeInCurrentContext:theCharacter
                                                       cellSize:cellSize
                                                          scale:self.isRetina ? 2.0 : 1.0
                                                       isPoints:YES
                                                         offset:CGPointZero
                                                          color:color
                                       useNativePowerlineGlyphs:self.useNativePowerlineGlyphs];
    // Box-drawing characters are text too, and the GPU renderer boosts them.
    // A character that can paint a pixel more than once, such as a powerline
    // glyph drawn from a PDF, is grouped into a layer the size of its cell; the
    // context is translated so the cell starts at the origin. The others skip
    // the layer, which is the expensive part of the boost.
    const CGRect groupBounds =
        [iTermBoxDrawingBezierCurveFactory drawingPaintsEachPixelOnceForCode:theCharacter]
            ? CGRectNull
            : CGRectInset(CGRectMake(0, 0, cellSize.width, cellSize.height), -2, -2);
    [self drawHDRTextBoostForColor:color
                         inContext:ctx.CGContext
                       groupBounds:groupBounds
                              draw:^(CGColorRef boostColor) {
        [iTermBoxDrawingBezierCurveFactory drawCodeInCurrentContext:theCharacter
                                                           cellSize:cellSize
                                                              scale:self.isRetina ? 2.0 : 1.0
                                                           isPoints:YES
                                                             offset:CGPointZero
                                                              color:boostColor
                                           useNativePowerlineGlyphs:self.useNativePowerlineGlyphs];
    }];
    [ctx restoreGraphicsState];
}

- (void)selectFont:(NSFont *)font inContext:(CGContextRef)ctx {
    if (font != _cachedFont) {
        _cachedFont = font;
        if (_cgFont) {
            CFRelease(_cgFont);
        }
        _cgFont = CTFontCopyGraphicsFont((__bridge CTFontRef)font, NULL);
    }
    CGContextSetFont(ctx, _cgFont);
    CGContextSetFontSize(ctx, font.pointSize);
}

- (int)setSmoothingWithContext:(CGContextRef)ctx
       savedFontSmoothingStyle:(int *)savedFontSmoothingStyle
                useThinStrokes:(BOOL)useThinStrokes
                    antialised:(BOOL)antialiased {
    return iTermSetSmoothing(ctx, savedFontSmoothingStyle, useThinStrokes, antialiased);
}

// Just like drawTextOnlyAttributedString but 2-3x faster. Uses
// CGContextShowGlyphsAtPositions instead of CTFontDrawGlyphs.
// NOTE: point is adjusted when vertical spacing is not 100% to vertically center the text box.
// unadjustedPoint gives the bottom of the line.
- (int)drawFastPathString:(iTermCheapAttributedString *)cheapString
                  atPoint:(NSPoint)point
          unadjustedPoint:(NSPoint)unadjustedPoint
                   origin:(VT100GridCoord)origin
                positions:(CGFloat *)positions
                inContext:(CGContextRef)ctx
          backgroundColor:(NSColor *)backgroundColor
            virtualOffset:(CGFloat)virtualOffset {
    if ([cheapString.attributes[iTermIsBoxDrawingAttribute] boolValue]) {
        // Special box-drawing cells don't use the font so they look prettier.
        unichar *chars = (unichar *)cheapString.characters;
        for (NSUInteger i = 0; i < cheapString.length; i++) {
            unichar c = chars[i];
            NSPoint p = NSMakePoint(unadjustedPoint.x + positions[i], unadjustedPoint.y);
            [self drawBoxDrawingCharacter:c
                           withAttributes:cheapString.attributes
                                       at:p
                            virtualOffset:virtualOffset];
        }
        [self drawOverlineForFastPathString:cheapString
                                    atPoint:point
                                  positions:positions
                              virtualOffset:virtualOffset];
        return cheapString.length;
    }
    int result = [self drawFastPathStringWithoutUnderlineOrStrikethrough:cheapString
                                                                 atPoint:point
                                                                  origin:origin
                                                               positions:positions
                                                               inContext:ctx
                                                         backgroundColor:backgroundColor
                                                                 forMask:NO
                                                           virtualOffset:virtualOffset];
    // Underlines belong on the bottom-half line for DECDHL (below the text).
    if (_currentLineAttribute != iTermLineAttributeDoubleHeightTop) {
        [self drawUnderlineOrStrikethroughForFastPathString:cheapString
                                              wantUnderline:YES
                                                    atPoint:point
                                                  positions:positions
                                            backgroundColor:backgroundColor
                                              virtualOffset:virtualOffset];
    }

    [self drawUnderlineOrStrikethroughForFastPathString:cheapString
                                          wantUnderline:NO
                                                atPoint:point
                                              positions:positions
                                        backgroundColor:backgroundColor
                                          virtualOffset:virtualOffset];
    [self drawOverlineForFastPathString:cheapString
                                atPoint:point
                              positions:positions
                          virtualOffset:virtualOffset];
    return result;
}

// point is where text is drawn: the top of the cell shifted up by half the vertical spacing.
- (void)drawOverlineForFastPathString:(iTermCheapAttributedString *)cheapString
                              atPoint:(NSPoint)point
                            positions:(CGFloat *)positions
                        virtualOffset:(CGFloat)virtualOffset {
    if (![cheapString.attributes[iTermOverlineAttribute] boolValue]) {
        return;
    }
    const NSRange range = NSMakeRange(0, cheapString.length);
    const CGFloat minX = iTermLeftmostStringPosition(positions, range);
    [self drawOverlineForAttributes:cheapString.attributes
                                 x:point.x + minX
                                 y:point.y
                             width:[cheapString.attributes[iTermUnderlineLengthAttribute] intValue] * _cellSize.width
                     virtualOffset:virtualOffset];
}

- (int)drawFastPathStringWithoutUnderlineOrStrikethrough:(iTermCheapAttributedString *)cheapString
                                                 atPoint:(NSPoint)point
                                                  origin:(VT100GridCoord)origin
                                               positions:(CGFloat *)positions
                                               inContext:(CGContextRef)ctx
                                         backgroundColor:(NSColor *)backgroundColor
                                                 forMask:(BOOL)forMask
                                           virtualOffset:(CGFloat)virtualOffset {
    if (cheapString.length == 0) {
        return 0;
    }
    NSDictionary *attributes = cheapString.attributes;
    if (attributes[iTermImageCodeAttribute]) {
        // Handle cells that are part of an image.
        VT100GridCoord originInImage = VT100GridCoordMake([attributes[iTermImageColumnAttribute] intValue],
                                                          [attributes[iTermImageLineAttribute] intValue]);
        const int displayColumn = [attributes[iTermImageDisplayColumnAttribute] intValue];
        [self drawImageWithCode:[attributes[iTermImageCodeAttribute] shortValue]
                         origin:VT100GridCoordMake(displayColumn, origin.y)
                         length:cheapString.length
                        atPoint:NSMakePoint(positions[0] + point.x, point.y)
                  originInImage:originInImage
                  virtualOffset:virtualOffset];
        return cheapString.length;
    } else if (attributes[iTermKittyPlaceholderAttribute]) {
        // A kitty Unicode placeholder cell has no glyph. Its image is drawn with the images under
        // the text.
        return cheapString.length;
    }

    CGGlyph glyphs[cheapString.length];
    NSFont *const font = cheapString.attributes[NSFontAttributeName];
    BOOL ok = CTFontGetGlyphsForCharacters((CTFontRef)font,
                                           cheapString.characters,
                                           glyphs,
                                           cheapString.length);
    if (!ok) {
        NSString *string = [NSString stringWithCharacters:cheapString.characters
                                                   length:cheapString.length];
        [self drawTextOnlyAttributedStringWithoutUnderlineOrStrikethrough:[NSAttributedString attributedStringWithString:string
                                                                                                              attributes:cheapString.attributes]
                                                                  atPoint:point
                                                                positions:positions
                                                          backgroundColor:backgroundColor
                                                          graphicsContext:[NSGraphicsContext currentContext]
                                                                  forMask:forMask
                                                            virtualOffset:virtualOffset];
        return cheapString.length;
    }
    CGColorRef const color = (__bridge CGColorRef)cheapString.attributes[(__bridge NSString *)kCTForegroundColorAttributeName];
    const BOOL fakeItalic = [cheapString.attributes[iTermFakeItalicAttribute] boolValue];
    const BOOL fakeBold = [cheapString.attributes[iTermFakeBoldAttribute] boolValue];
    const BOOL antiAlias = [cheapString.attributes[iTermAntiAliasAttribute] boolValue];

    CGContextSetShouldAntialias(ctx, antiAlias);

    const CGFloat *components = CGColorGetComponents(color);
    const BOOL useThinStrokes = [self useThinStrokesAgainstBackgroundColor:backgroundColor
                                                           foregroundColor:color];
    int savedFontSmoothingStyle = 0;
    int style = [self setSmoothingWithContext:ctx
                      savedFontSmoothingStyle:&savedFontSmoothingStyle
                               useThinStrokes:useThinStrokes
                                   antialised:antiAlias];

    size_t numCodes = cheapString.length;
    size_t length = numCodes;
    [self selectFont:font inContext:ctx];
    CGContextSetFillColorSpace(ctx, CGColorGetColorSpace(color));
    const BOOL translucent = !forMask && CGColorGetAlpha(color) < 1;
    if (translucent) {
        CGContextSetBlendMode(ctx, kCGBlendModeSourceAtop);
    }
    CGContextSetFillColor(ctx, components);
    if (forMask) {
        [self setOpaqueTextColor:color inMaskContext:ctx];
    }
    double y = point.y + _cellSize.height + _baselineOffset - virtualOffset;
    CGFloat vScale = -1.0;
    if (_currentLineAttribute == iTermLineAttributeDoubleHeightTop) {
        vScale = -2.0;
        y += _cellSize.height + _baselineOffset;  // ≈ +ascent
    } else if (_currentLineAttribute == iTermLineAttributeDoubleHeightBottom) {
        vScale = -2.0;
        y += _baselineOffset;  // ≈ -descent
    }
    const CGFloat x = point.x + positions[0];
    // Flip vertically and translate to (x, y).
    CGFloat m21 = 0.0;
    if (fakeItalic) {
        m21 = 0.2;
    }
    CGContextSetTextMatrix(ctx, CGAffineTransformMake(1.0,  0.0,
                                                      m21, vScale,
                                                      x, y));

    CGPoint points[length];
    for (int i = 0; i < length; i++) {
        points[i].x = positions[i] - positions[0];
        points[i].y = 0;
    }

    CGContextShowGlyphsAtPositions(ctx, glyphs, points, length);

    const CGAffineTransform boldTextMatrix = CGAffineTransformMake(1.0,  0.0,
                                                                   m21, vScale,
                                                                   x + (antiAlias ? _antiAliasedShift : 1),
                                                                   y);
    if (fakeBold) {
        // If anti-aliased, drawing twice at the same position makes the strokes thicker.
        // If not anti-alised, draw one pixel to the right.
        CGContextSetTextMatrix(ctx, boldTextMatrix);

        CGContextShowGlyphsAtPositions(ctx, glyphs, points, length);
    }
    if (!forMask && _hdrTextGain > 1 && !(CTFontGetSymbolicTraits((CTFontRef)font) & kCTFontTraitColorGlyphs)) {
        const CGAffineTransform textMatrix = CGAffineTransformMake(1.0,  0.0,
                                                                   m21, vScale,
                                                                   x, y);
        const CGGlyph *glyphPointer = glyphs;
        const CGPoint *pointPointer = points;
        // Fake bold draws the glyphs twice, overlapping.
        const CGRect groupBounds = fakeBold ? iTermHDRTextGlyphBounds((__bridge CTFontRef)font,
                                                                      glyphs,
                                                                      points,
                                                                      length,
                                                                      textMatrix,
                                                                      boldTextMatrix.tx - textMatrix.tx) : CGRectNull;
        [self drawHDRTextBoostForColor:color inContext:ctx groupBounds:groupBounds draw:^(CGColorRef boostColor) {
            CGContextSetTextMatrix(ctx, textMatrix);
            CGContextShowGlyphsAtPositions(ctx, glyphPointer, pointPointer, length);
            if (fakeBold) {
                CGContextSetTextMatrix(ctx, boldTextMatrix);
                CGContextShowGlyphsAtPositions(ctx, glyphPointer, pointPointer, length);
            }
        }];
    }
#if 0
    // Indicates which regions were drawn with the fastpath
    [[NSColor yellowColor] set];
    NSFrameRect(NSMakeRect(point.x + positions[0], point.y, positions[length - 1] - positions[0] + _cellSize.width, _cellSize.height));
#endif

    if (style >= 0) {
        CGContextSetFontSmoothingStyle(ctx, savedFontSmoothingStyle);
    }
    if (translucent) {
        CGContextSetBlendMode(ctx, kCGBlendModeNormal);
    }

    return length;
}

- (NSColor *)underlineColorForAttributes:(NSDictionary *)attributes {
    // First, use value in attribute if it is present.
    const BOOL hasUnderlineColor = [attributes[iTermHasUnderlineColorAttribute] boolValue];
    if (hasUnderlineColor) {
        NSArray<NSNumber *> *components = attributes[iTermUnderlineColorAttribute];
        return [self.delegate drawingHelperColorForCode:components[0].intValue
                                                  green:components[1].intValue
                                                   blue:components[2].intValue
                                              colorMode:components[3].intValue
                                                   bold:[attributes[iTermBoldAttribute] boolValue]
                                                  faint:[attributes[iTermFaintAttribute] boolValue]
                                           isBackground:NO];
    }

    // Use the optional profile setting, if any.
    NSColor *underline = [self.colorMap colorForKey:kColorMapUnderline];
    if (underline) {
        return underline;
    }

    // Fall back to text color.
    CGColorRef cgColor = (__bridge CGColorRef)attributes[(NSString *)kCTForegroundColorAttributeName];
    return [NSColor colorWithCGColor:cgColor];
}

// How wide an underline or strikethrough is, from the attributes the builder recorded, or
// `defaultCells` cells if it recorded none.
static CGFloat iTermUnderlineWidth(NSDictionary *attributes, int defaultCells, CGFloat cellWidth) {
    NSNumber *width = attributes[iTermUnderlineWidthAttribute];
    if (width) {
        return width.doubleValue;
    }
    NSNumber *cells = attributes[iTermUnderlineLengthAttribute];
    return (cells ? cells.intValue : defaultCells) * cellWidth;
}

- (void)drawUnderlineOrStrikethroughForFastPathString:(iTermCheapAttributedString *)cheapString
                                        wantUnderline:(BOOL)wantUnderline
                                              atPoint:(NSPoint)origin
                                            positions:(CGFloat *)stringPositions
                                      backgroundColor:(NSColor *)backgroundColor
                                        virtualOffset:(CGFloat)virtualOffset {
    NSDictionary *const attributes = cheapString.attributes;
    NSNumber *value = attributes[wantUnderline ? NSUnderlineStyleAttributeName : NSStrikethroughStyleAttributeName];
    NSUnderlineStyle underlineStyle = value.integerValue;
    if (underlineStyle == NSUnderlineStyleNone) {
        return;
    }

    iTermUnderlineContext storage = {
        .initialized = NO,
        .alphaMask = nil,
    };
    iTermUnderlineContext *underlineContext = &storage;

    const NSRange range = NSMakeRange(0, cheapString.length);
    const NSSize size = NSMakeSize(iTermUnderlineWidth(attributes, 0, _cellSize.width),
                                   _cellSize.height * 2);
    const CGFloat xOrigin = origin.x + iTermLeftmostStringPosition(stringPositions, range);
    const NSRect rect = NSMakeRect(xOrigin,
                                   origin.y,
                                   size.width,
                                   size.height);
    NSColor *underlineColor = [self underlineColorForAttributes:attributes];
    [self drawUnderlinedOrStruckthroughTextWithContext:underlineContext
                                         wantUnderline:wantUnderline
                                                inRect:rect
                                        underlineColor:underlineColor
                                                 style:underlineStyle
                                                  font:attributes[NSFontAttributeName]
                                         virtualOffset:virtualOffset
                                                 block:
     ^(CGContextRef ctx) {
        if (cheapString.length == 0) {
            return;
        }
        [self drawFastPathStringWithoutUnderlineOrStrikethrough:cheapString
                                                        atPoint:NSMakePoint(origin.x - xOrigin, 0)
                                                         origin:VT100GridCoordMake(-1, -1)  // only needed by images
                                                      positions:stringPositions
                                                      inContext:ctx
                                                backgroundColor:backgroundColor
                                                        forMask:YES
                                                  virtualOffset:0];
    }];

    if (underlineContext->alphaMask) {
        CGImageRelease(underlineContext->alphaMask);
    }
}

- (int)drawSinglePartAttributedString:(NSAttributedString *)attributedString
                              atPoint:(NSPoint)point
                               origin:(VT100GridCoord)origin
                            positions:(CGFloat *)positions
                            inContext:(CGContextRef)ctx
                      backgroundColor:(NSColor *)backgroundColor
                        virtualOffset:(CGFloat)virtualOffset {
    NSDictionary *attributes = [attributedString attributesAtIndex:0 effectiveRange:nil];
    NSPoint offsetPoint = point;
    offsetPoint.y -= round((_cellSize.height - _cellSizeWithoutSpacing.height) / 2.0);
    if (attributes[iTermImageCodeAttribute]) {
        // Handle cells that are part of an image.
        VT100GridCoord originInImage = VT100GridCoordMake([attributes[iTermImageColumnAttribute] intValue],
                                                          [attributes[iTermImageLineAttribute] intValue]);
        int displayColumn = [attributes[iTermImageDisplayColumnAttribute] intValue];
        [self drawImageWithCode:[attributes[iTermImageCodeAttribute] shortValue]
                         origin:VT100GridCoordMake(displayColumn, origin.y)
                         length:attributedString.length
                        atPoint:NSMakePoint(positions[0] + point.x, offsetPoint.y)
                  originInImage:originInImage
                  virtualOffset:virtualOffset];
        return attributedString.length;
    } else if (attributes[iTermKittyPlaceholderAttribute]) {
        // A kitty Unicode placeholder cell has no glyph. Its image is drawn with the images under
        // the text.
        return attributedString.length;
    } else if ([attributes[iTermIsBoxDrawingAttribute] boolValue]) {
        // Special box-drawing cells don't use the font so they look prettier.
        [attributedString.string enumerateComposedCharacters:^(NSRange range, unichar simple, NSString *complexString, BOOL *stop) {
            NSPoint p = NSMakePoint(point.x + positions[range.location], point.y);
            [self drawBoxDrawingCharacter:simple ?: [complexString it_firstCharacter]
                           withAttributes:[attributedString attributesAtIndex:range.location
                                                               effectiveRange:nil]
                                       at:p
                            virtualOffset:virtualOffset];
        }];
        [self drawOverlinesForAttributedString:attributedString
                                       atPoint:offsetPoint
                                     positions:positions
                                 virtualOffset:virtualOffset];
        return attributedString.length;
    } else if (attributedString.length > 0) {
        [self drawTextOnlyAttributedString:attributedString
                                   atPoint:offsetPoint
                                 positions:positions
                           backgroundColor:backgroundColor
                             virtualOffset:virtualOffset];
        return attributedString.length;
    } else {
        // attributedString is empty
        return 0;
    }
}

- (void)drawTextOnlyAttributedStringWithoutUnderlineOrStrikethrough:(NSAttributedString *)attributedString
                                                            atPoint:(NSPoint)origin
                                                          positions:(CGFloat *)xOriginsForCharacters
                                                    backgroundColor:(NSColor *)backgroundColor
                                                    graphicsContext:(NSGraphicsContext *)ctx
                                                            forMask:(BOOL)forMask
                                                      virtualOffset:(CGFloat)virtualOffset {
    if (attributedString.length == 0) {
        return;
    }
    NSDictionary *attributes = [attributedString attributesAtIndex:0 effectiveRange:nil];
    CGColorRef cgColor = (__bridge CGColorRef)attributes[(NSString *)kCTForegroundColorAttributeName];

    BOOL bold = [attributes[iTermBoldAttribute] boolValue];
    __block BOOL fakeBold = [attributes[iTermFakeBoldAttribute] boolValue];
    BOOL fakeItalic = [attributes[iTermFakeItalicAttribute] boolValue];
    BOOL antiAlias = [attributes[iTermAntiAliasAttribute] boolValue];

    [ctx saveGraphicsState];
    [ctx setCompositingOperation:NSCompositingOperationSourceOver];

    // We used to use -[NSAttributedString drawWithRect:options] but
    // it does a lousy job rendering multiple combining marks. This is close
    // to what WebKit does and appears to be the highest quality text
    // rendering available.

    CTLineRef lineRef;
    iTermAttributedStringProxy *proxy = [iTermAttributedStringProxy withAttributedString:attributedString];
    lineRef = (__bridge CTLineRef)_lineRefCache[proxy];
    if (lineRef == nil) {
        lineRef = CTLineCreateWithAttributedString((CFAttributedStringRef)attributedString);
        _lineRefCache[proxy] = (__bridge id)lineRef;
        CFRelease(lineRef);
    }
    _replacementLineRefCache[proxy] = (__bridge id)lineRef;

    CGContextRef cgContext = (CGContextRef) [ctx CGContext];
    CGContextSetShouldAntialias(cgContext, antiAlias);
    CGContextSetFillColorWithColor(cgContext, cgColor);
    CGContextSetStrokeColorWithColor(cgContext, cgColor);
    if (forMask) {
        [self setOpaqueTextColor:cgColor inMaskContext:cgContext];
    }

    CGFloat c = 0.0;
    if (fakeItalic) {
        c = 0.2;
    }

    BOOL useThinStrokes = [self useThinStrokesAgainstBackgroundColor:backgroundColor
                                                     foregroundColor:cgColor];
    int savedFontSmoothingStyle = 0;
    int style = [self setSmoothingWithContext:cgContext
                      savedFontSmoothingStyle:&savedFontSmoothingStyle
                               useThinStrokes:useThinStrokes
                                   antialised:antiAlias];

    CGFloat ty = origin.y + _baselineOffset + _cellSize.height - virtualOffset;
    CGFloat vScale = -1.0;
    if (_currentLineAttribute == iTermLineAttributeDoubleHeightTop) {
        // Render glyphs at 2x vertical. Shift baseline down by ascent so the
        // top of the 2x glyph aligns with the normal glyph top.
        vScale = -2.0;
        ty += _cellSize.height + _baselineOffset;  // ≈ +ascent
    } else if (_currentLineAttribute == iTermLineAttributeDoubleHeightBottom) {
        // Render glyphs at 2x vertical. Shift baseline up by descent so the
        // bottom of the 2x glyph aligns with the normal glyph bottom.
        vScale = -2.0;
        ty += _baselineOffset;  // ≈ -descent
    }
    CGAffineTransform textMatrix = CGAffineTransformMake(1.0, 0.0,
                                                         c, vScale,
                                                         origin.x, ty);
    CGContextSetTextMatrix(cgContext, textMatrix);
    const BOOL verbose = NO;  // turn this on to debug character position problems.
    if (verbose) {
        NSLog(@"Begin drawing string: %@", attributedString.string);
    }

    NSData *drawInCellIndex = attributes[iTermDrawInCellIndexAttribute];
    // The fill color the glyphs are drawn in, for the HDR text boost. A merged
    // multi-color string changes it per span below.
    __block CGColorRef currentFillColor = cgColor;
    // Does the string carry more than one foreground color? Runs that differ
    // only in color are merged into one string so Arabic shaping survives a
    // selection or SGR boundary; those need per-span fills below. The CTLine
    // can be a cached layout keyed only on string+font, so colors must come
    // from this attributed string, never from the line's run attributes.
    NSRange firstColorRange = NSMakeRange(0, attributedString.length);
    [attributedString attribute:(NSString *)kCTForegroundColorAttributeName atIndex:0 effectiveRange:&firstColorRange];
    // Colors don't matter in a mask.
    const BOOL multicolor = !forMask && NSMaxRange(firstColorRange) < attributedString.length;
    iTermCoreTextLineRenderingHelper *renderingHelper = [[iTermCoreTextLineRenderingHelper alloc] initWithLine:lineRef
                                                                                                        string:attributedString.string
                                                                                               drawInCellIndex:drawInCellIndex];
    [renderingHelper enumerateGridAlignedRunsWithColumnPositions:xOriginsForCharacters
                                                     alignToZero:NO
                                                         closure:^(CTRunRef run,
                                                                   CTFontRef runFont,
                                                                   const CGGlyph *buffer,
                                                                   const NSPoint *positions,
                                                                   const CFIndex *glyphIndexToCharacterIndex,
                                                                   size_t length,
                                                                   BOOL *stop) {
        // Emoji glyphs ignore the text matrix for scaling (they're
        // color bitmaps). For DECDHL, move the vertical 2x scale from
        // the text matrix into the CTM so emoji get scaled too.
        const BOOL isDoubleHeight = (_currentLineAttribute == iTermLineAttributeDoubleHeightTop ||
                                     _currentLineAttribute == iTermLineAttributeDoubleHeightBottom);
        NSString *fontName = isDoubleHeight ? CFBridgingRelease(CTFontCopyFamilyName(runFont)) : nil;
        const BOOL isEmojiOnDHL = isDoubleHeight &&
            ([fontName isEqualToString:@"AppleColorEmoji"] ||
             [fontName isEqualToString:@"Apple Color Emoji"]);
        if (isEmojiOnDHL) {
            // Emoji ignore the text matrix for scaling (they're color
            // bitmaps). For DECDHL, move the vertical 2x from the text
            // matrix into the CTM. Halve ty to compensate for the CTM
            // doubling it. Skip fake bold — emoji don't benefit from
            // double-striking (matching the GPU renderer).
            CGContextSaveGState(cgContext);
            CGAffineTransform tm = CGContextGetTextMatrix(cgContext);
            tm.d /= 2.0;   // -2 → -1
            tm.ty /= 2.0;  // compensate for CTM 2x
            CGContextSetTextMatrix(cgContext, tm);
            CGContextScaleCTM(cgContext, 1.0, 2.0);
            CTFontDrawGlyphs(runFont, buffer, (NSPoint *)positions, length, cgContext);
            CGContextRestoreGState(cgContext);
            CGAffineTransform restored = CGAffineTransformMake(1.0, 0.0,
                                                                c, vScale,
                                                                origin.x, ty);
            CGContextSetTextMatrix(cgContext, restored);
        } else {
            if (bold && !fakeBold) {
                CTFontSymbolicTraits traits = CTFontGetSymbolicTraits(runFont);
                fakeBold = !(traits & kCTFontTraitBold);
            }
            const BOOL doubleStrike = fakeBold && _boldAllowed;
            // Draw in same-color spans. A single-color string is one span;
            // a merged multi-color string (shaping preserved across a
            // selection boundary) sets the fill per span, reading the color
            // from the attributed string by character index.
            size_t spanStart = 0;
            while (spanStart < length) {
                size_t spanLength = length - spanStart;
                if (multicolor) {
                    NSRange colorRange = NSMakeRange(0, attributedString.length);
                    CGColorRef spanColor =
                    (__bridge CGColorRef)[attributedString attribute:(NSString *)kCTForegroundColorAttributeName
                                                             atIndex:glyphIndexToCharacterIndex[spanStart]
                                                      effectiveRange:&colorRange];
                    size_t spanEnd = spanStart + 1;
                    while (spanEnd < length &&
                           NSLocationInRange((NSUInteger)glyphIndexToCharacterIndex[spanEnd], colorRange)) {
                        spanEnd += 1;
                    }
                    spanLength = spanEnd - spanStart;
                    if (spanColor) {
                        CGContextSetFillColorWithColor(cgContext, spanColor);
                        CGContextSetStrokeColorWithColor(cgContext, spanColor);
                        currentFillColor = spanColor;
                    }
                }
                CTFontDrawGlyphs(runFont, buffer + spanStart, (NSPoint *)(positions + spanStart), spanLength, cgContext);
                if (doubleStrike) {
                    CGContextTranslateCTM(cgContext, antiAlias ? _antiAliasedShift : 1, 0);
                    CTFontDrawGlyphs(runFont, buffer + spanStart, (NSPoint *)(positions + spanStart), spanLength, cgContext);
                    CGContextTranslateCTM(cgContext, antiAlias ? -_antiAliasedShift : -1, 0);
                }
                // Color glyphs (emoji) keep their own colors, as in the GPU renderer.
                if (!forMask && _hdrTextGain > 1 && !(CTFontGetSymbolicTraits(runFont) & kCTFontTraitColorGlyphs)) {
                    const size_t boostStart = spanStart;
                    const size_t boostLength = spanLength;
                    // A double strike draws the glyphs twice, overlapping.
                    const CGRect groupBounds =
                    doubleStrike ? iTermHDRTextGlyphBounds(runFont,
                                                           buffer + boostStart,
                                                           (const CGPoint *)(positions + boostStart),
                                                           boostLength,
                                                           CGContextGetTextMatrix(cgContext),
                                                           antiAlias ? _antiAliasedShift : 1) : CGRectNull;
                    [self drawHDRTextBoostForColor:currentFillColor
                                         inContext:cgContext
                                       groupBounds:groupBounds
                                              draw:^(CGColorRef boostColor) {
                        CTFontDrawGlyphs(runFont, buffer + boostStart, (NSPoint *)(positions + boostStart), boostLength, cgContext);
                        if (doubleStrike) {
                            CGContextTranslateCTM(cgContext, antiAlias ? _antiAliasedShift : 1, 0);
                            CTFontDrawGlyphs(runFont, buffer + boostStart, (NSPoint *)(positions + boostStart), boostLength, cgContext);
                            CGContextTranslateCTM(cgContext, antiAlias ? -_antiAliasedShift : -1, 0);
                        }
                    }];
                }
                spanStart += spanLength;
            }
        }
    }];

    if (verbose) {
        NSLog(@"");
    }

    if (style >= 0) {
        CGContextSetFontSmoothingStyle(cgContext, savedFontSmoothingStyle);
    }

    [ctx restoreGraphicsState];
}

- (void)drawTextOnlyAttributedString:(NSAttributedString *)attributedString
                             atPoint:(NSPoint)origin
                           positions:(CGFloat *)stringPositions
                     backgroundColor:(NSColor *)backgroundColor
                       virtualOffset:(CGFloat)virtualOffset {
    NSGraphicsContext *graphicsContext = [NSGraphicsContext currentContext];

    [self drawTextOnlyAttributedStringWithoutUnderlineOrStrikethrough:attributedString
                                                              atPoint:origin
                                                            positions:stringPositions
                                                      backgroundColor:backgroundColor
                                                      graphicsContext:graphicsContext
                                                              forMask:NO
                                                        virtualOffset:virtualOffset];
    if (_currentLineAttribute != iTermLineAttributeDoubleHeightTop) {
        [self drawUnderlineAndStrikethroughForAttributedString:attributedString
                                                       atPoint:origin
                                                     positions:stringPositions
                                               backgroundColor:backgroundColor
                                                 wantUnderline:YES
                                                 virtualOffset:virtualOffset];
    }
    [self drawUnderlineAndStrikethroughForAttributedString:attributedString
                                                   atPoint:origin
                                                 positions:stringPositions
                                           backgroundColor:backgroundColor
                                             wantUnderline:NO
                                             virtualOffset:virtualOffset];
    [self drawOverlinesForAttributedString:attributedString
                                   atPoint:origin
                                 positions:stringPositions
                             virtualOffset:virtualOffset];
}

// origin is where text is drawn: the top of the cell shifted up by half the vertical spacing.
- (void)drawOverlinesForAttributedString:(NSAttributedString *)attributedString
                                 atPoint:(NSPoint)origin
                               positions:(CGFloat *)stringPositions
                           virtualOffset:(CGFloat)virtualOffset {
    [attributedString enumerateAttribute:iTermOverlineAttribute
                                 inRange:NSMakeRange(0, attributedString.length)
                                 options:0
                              usingBlock:^(NSNumber * _Nullable value, NSRange range, BOOL * _Nonnull stop) {
        if (!value.boolValue) {
            return;
        }
        NSDictionary *const attributes = [attributedString attributesAtIndex:range.location
                                                              effectiveRange:nil];
        const CGFloat minX = iTermLeftmostStringPosition(stringPositions, range);
        NSNumber *length = attributes[iTermUnderlineLengthAttribute];
        [self drawOverlineForAttributes:attributes
                                     x:origin.x + minX
                                     y:origin.y
                                 width:(length ? length.intValue : (int)range.length) * self->_cellSize.width
                         virtualOffset:virtualOffset];
    }];
}

// Draws SGR 53's line along the top of the text area of the cells starting at x. y is the point
// text is drawn at, which is the top of the cell shifted up by half the vertical spacing.
// Overlines are never masked by descenders, so this draws directly.
- (void)drawOverlineForAttributes:(NSDictionary *)attributes
                                x:(CGFloat)x
                                y:(CGFloat)y
                            width:(CGFloat)width
                    virtualOffset:(CGFloat)virtualOffset {
    // On a DECDHL bottom-half line the overline belongs on the top half, above the text.
    if (_currentLineAttribute == iTermLineAttributeDoubleHeightBottom || width <= 0) {
        return;
    }
    NSFont *font = attributes[NSFontAttributeName];
    CGContextRef ctx = (CGContextRef)[[NSGraphicsContext currentContext] CGContext];
    const CGFloat lineWidth = [self underlineThicknessForFont:font];
    // Text occupies the bottom cellSizeWithoutSpacing.height of the cell-sized box at y. With line
    // spacing below 100% the text is taller than the box, so clamp to the box's top, as the GPU
    // renderer does.
    const CGFloat topOfText = MAX(0, _cellSize.height - _cellSizeWithoutSpacing.height);
    // The GPU renderer's overline lands one device pixel below the top of the text (see
    // VerticalCoverage in Underline.metal), so match it.
    const CGFloat onePixel = 1.0 / (self.isRetina ? 2.0 : 1.0);
    const NSRect rect = NSRectSubtractingVirtualOffset(NSMakeRect(x, y, width, _cellSize.height),
                                                       virtualOffset);
    const CGFloat lineY = rect.origin.y + topOfText + onePixel + lineWidth / 2.0;
    void (^draw)(CGColorRef) = ^(CGColorRef color) {
        iTermShapeBuilder *shapeBuilder = [[iTermShapeBuilder alloc] init];
        shapeBuilder.enableEndcap = NO;
        [shapeBuilder moveTo:NSMakePoint(rect.origin.x, lineY)];
        [shapeBuilder lineTo:NSMakePoint(NSMaxX(rect), lineY)];
        [shapeBuilder setLineWidth:lineWidth];
        [shapeBuilder strokeInContext:ctx color:color];
    };
    CGColorRef cgColor = [self underlineColorForAttributes:attributes].CGColor;
    draw(cgColor);
    [self drawHDRTextBoostForColor:cgColor inContext:ctx groupBounds:CGRectNull draw:draw];
}

- (void)drawUnderlineAndStrikethroughForAttributedString:(NSAttributedString *)attributedString
                                                 atPoint:(NSPoint)origin
                                               positions:(CGFloat *)stringPositions
                                         backgroundColor:(NSColor *)backgroundColor
                                           wantUnderline:(BOOL)wantUnderline
                                           virtualOffset:(CGFloat)virtualOffset {
    iTermUnderlineContext storage = {
        .initialized = NO,
        .alphaMask = nil,
    };
    iTermUnderlineContext *underlineContext = &storage;

    [attributedString enumerateAttribute:wantUnderline ? NSUnderlineStyleAttributeName : NSStrikethroughStyleAttributeName
                                 inRange:NSMakeRange(0, attributedString.length)
                                 options:0
                              usingBlock:
     ^(NSNumber * _Nullable value, NSRange range, BOOL * _Nonnull stop) {
        NSUnderlineStyle underlineStyle = value.integerValue;
        if (underlineStyle == NSUnderlineStyleNone) {
            return;
        }
        NSDictionary *const attributes = [attributedString attributesAtIndex:range.location
                                                              effectiveRange:nil];
        const CGFloat minX = iTermLeftmostStringPosition(stringPositions, range);
        // Use the underline's recorded length to compute the right edge. This correctly handles
        // double-width characters, which occupy two cells per character in the attributed
        // string, and columns that aren't one cell wide.
        const CGFloat maxX = minX + iTermUnderlineWidth(attributes, (int)range.length, _cellSize.width);
        const NSSize size = NSMakeSize(maxX - minX, _cellSize.height * 2);
        const CGFloat xOrigin = origin.x + minX;
        const NSRect rect = NSMakeRect(xOrigin,
                                       origin.y,
                                       size.width,
                                       size.height);
        NSColor *underlineColor = [self underlineColorForAttributes:attributes];
        [self drawUnderlinedOrStruckthroughTextWithContext:underlineContext
                                             wantUnderline:wantUnderline
                                                    inRect:rect
                                            underlineColor:underlineColor
                                                     style:underlineStyle
                                                      font:attributes[NSFontAttributeName]
                                             virtualOffset:virtualOffset
                                                     block:
         ^(CGContextRef ctx) {
            [self drawTextOnlyAttributedStringWithoutUnderlineOrStrikethrough:attributedString
                                                                      atPoint:NSMakePoint(-minX, 0)
                                                                    positions:stringPositions
                                                              backgroundColor:backgroundColor
                                                              graphicsContext:[NSGraphicsContext currentContext]
                                                                      forMask:YES
                                                                virtualOffset:0];
        }];
    }];

    if (underlineContext->alphaMask) {
        CGImageRelease(underlineContext->alphaMask);
    }
}

// Block should draw text with origin of 0,0
- (void)drawUnderlinedOrStruckthroughTextWithContext:(iTermUnderlineContext *)underlineContext
                                       wantUnderline:(BOOL)wantUnderline
                                              inRect:(NSRect)rect
                                      underlineColor:(NSColor *)underlineColor
                                               style:(NSUnderlineStyle)underlineStyle
                                                font:(NSFont *)font
                                       virtualOffset:(CGFloat)virtualOffset
                                               block:(void (^)(CGContextRef))block {
    // On a natural-width row a segment can be narrower than a pixel (a blank whose room a wide
    // word took). There's nothing to draw, and a mask that narrow can't be created.
    if (rect.size.width * (self.isRetina ? 2.0 : 1.0) < 1) {
        return;
    }
    NSGraphicsContext *graphicsContext = [NSGraphicsContext currentContext];
    CGContextRef cgContext = (CGContextRef)[graphicsContext CGContext];
    // Strikethroughs never have gaps.
    if (!wantUnderline || [iTermAdvancedSettingsModel solidUnderlines]) {
        [self drawUnderlineOrStrikethroughOfColor:underlineColor
                                    wantUnderline:wantUnderline
                                            style:underlineStyle
                                             font:font
                                             rect:rect
                                          context:cgContext
                                    virtualOffset:virtualOffset];
        return;
    }
    if (!underlineContext->initialized) {
        // Create a mask image.
        [self initializeUnderlineContext:underlineContext
                                  ofSize:rect.size
                                   block:block];
    }

    [self drawInContext:cgContext
                 inRect:rect
              alphaMask:underlineContext->alphaMask
          virtualOffset:virtualOffset
                  block:^{
                      [self drawUnderlineOrStrikethroughOfColor:underlineColor
                                                  wantUnderline:wantUnderline
                                                          style:underlineStyle
                                                           font:font
                                                           rect:rect
                                                        context:cgContext
                                                  virtualOffset:virtualOffset];
                  }];
}

// Masks record coverage, so translucent (for example, faint) text must be drawn opaque. The color is
// otherwise kept because macOS can vary the weight of text with its color.
- (void)setOpaqueTextColor:(CGColorRef)color inMaskContext:(CGContextRef)ctx {
    CGColorRef opaque = CGColorCreateCopyWithAlpha(color, 1);
    CGContextSetFillColorWithColor(ctx, opaque);
    CGContextSetStrokeColorWithColor(ctx, opaque);
    CGColorRelease(opaque);
}

// Block draws text with an origin of 0,0. The mask leaves gaps in the underline around it.
- (void)initializeUnderlineContext:(iTermUnderlineContext *)underlineContext
                            ofSize:(NSSize)size
                             block:(void (^)(CGContextRef))block {
    underlineContext->initialized = YES;
    iTermUnderlineMask *mask = [[iTermUnderlineMask alloc] initWithSize:size
                                                                  scale:self.isRetina ? 2 : 1];
    if (!mask) {
        return;
    }
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:mask.context
                                                                                 flipped:NO]];
    block(mask.context);
    [NSGraphicsContext restoreGraphicsState];

    underlineContext->alphaMask = CGImageRetain([mask clippingImage]);
}

- (void)drawInContext:(CGContextRef)cgContext
               inRect:(NSRect)rect
            alphaMask:(CGImageRef)alphaMask
        virtualOffset:(CGFloat)virtualOffset
                block:(void (^)(void))block {
    // Mask it
    CGContextSaveGState(cgContext);
    if (alphaMask) {
        CGContextClipToMask(cgContext,
                            NSRectSubtractingVirtualOffset(rect, virtualOffset),
                            alphaMask);
    }

    block();

    // Remove mask
    CGContextRestoreGState(cgContext);
}

NSColor *iTermTextDrawingHelperTextColorForMatch(NSColor *bgColor) {
    return bgColor.isDark ? [NSColor colorWithCalibratedRed:1 green:1 blue:1 alpha:1] : [NSColor colorWithCalibratedRed:0 green:0 blue:0 alpha:1];
}

static unsigned int VT100TerminalColorValueToKittyImageNumber(VT100TerminalColorValue colorValue,
                                                              int msb) {
    unsigned int shiftedMSB = ((unsigned int)msb) << 24;

    if (colorValue.mode == ColorModeNormal) {
        return shiftedMSB | (unsigned int)colorValue.red;
    }

    if (colorValue.mode == ColorMode24bit) {
        return (shiftedMSB |
                (((unsigned int)colorValue.red) << 16) |
                (((unsigned int)colorValue.green) << 8) |
                (((unsigned int)colorValue.blue) << 0));
    }

    // If the color mode is not valid, return the error code 0xffffffff
    return 0xffffffff;
}

void iTermKittyPlaceholderScannerInit(iTermKittyPlaceholderScanner *scanner) {
    scanner->previousColumn = -1;
    scanner->previousImageIDLowBits = 0;
    scanner->previousPlacementID = 0;
    scanner->previousImageRow = 0;
    scanner->previousImageColumn = 0;
    scanner->previousImageMSB = 0;
}

BOOL iTermKittyPlaceholderScannerAddCell(iTermKittyPlaceholderScanner *scanner,
                                         const screen_char_t *c,
                                         iTermExternalAttribute *ea,
                                         int column,
                                         iTermKittyPlaceholderCell *cell) {
    NSString *s = ScreenCharToKittyPlaceholder(c);
    VT100GridCoord coord;
    int imageMSB = -1;
    if (![s parseKittyUnicodePlaceholder:&coord imageMSB:&imageMSB]) {
        scanner->previousColumn = -1;
        return NO;
    }
    VT100TerminalColorValue colorValue = {
        .red = c->foregroundColor,
        .green = c->fgGreen,
        .blue = c->fgBlue,
        .mode = c->foregroundColorMode
    };
    const unsigned int imageIDLowBits = VT100TerminalColorValueToKittyImageNumber(colorValue, 0);
    const unsigned int placementID = ea.hasUnderlineColor ? VT100TerminalColorValueToKittyImageNumber(ea.underlineColor, 0) : 0;
    // A row, column or most significant byte of -1 was not given. As in kitty, the cell
    // continues the previous cell's run when it is in the next column, has the same image id
    // and placement id, and each of these is either not given or agrees with the previous cell.
    // Those not given are then taken from the previous cell, the column being one more. A cell
    // that starts a run takes 0 for each one not given.
    const BOOL continues = (scanner->previousColumn >= 0 &&
                            column == scanner->previousColumn + 1 &&
                            imageIDLowBits == scanner->previousImageIDLowBits &&
                            placementID == scanner->previousPlacementID &&
                            (coord.y == -1 || coord.y == scanner->previousImageRow) &&
                            (coord.x == -1 || coord.x == scanner->previousImageColumn + 1) &&
                            (imageMSB == -1 || imageMSB == scanner->previousImageMSB));
    if (continues) {
        coord = VT100GridCoordMake(scanner->previousImageColumn + 1, scanner->previousImageRow);
        imageMSB = scanner->previousImageMSB;
    } else {
        coord = VT100GridCoordMake(MAX(0, coord.x), MAX(0, coord.y));
        imageMSB = MAX(0, imageMSB);
    }
    scanner->previousColumn = column;
    scanner->previousImageIDLowBits = imageIDLowBits;
    scanner->previousPlacementID = placementID;
    scanner->previousImageRow = coord.y;
    scanner->previousImageColumn = coord.x;
    scanner->previousImageMSB = imageMSB;
    *cell = (iTermKittyPlaceholderCell) {
        .imageRow = coord.y,
        .imageColumn = coord.x,
        .imageID = VT100TerminalColorValueToKittyImageNumber(colorValue, imageMSB),
        .placementID = placementID,
        .startsRun = !continues
    };
    return YES;
}

- (BOOL)zippy {
    return (!(_asciiLigaturesAvailable && _asciiLigatures) &&
            !(_nonAsciiLigatures) &&
            [iTermAdvancedSettingsModel zippyTextDrawing]);
}

- (int)lengthOfRTLRunInLine:(const screen_char_t *)line length:(int)length {
    for (int i = 0; i < length; i++) {
        if (line[i].rtlStatus != RTLStatusRTL) {
            return i;
        }
    }
    return length;
}

- (BOOL)useThinStrokesAgainstBackgroundColor:(NSColor *)backgroundColor
                             foregroundColor:(CGColorRef)foregroundColor {
    const CGFloat *components = CGColorGetComponents(foregroundColor);

    switch (self.thinStrokes) {
        case iTermThinStrokesSettingAlways:
            return YES;

        case iTermThinStrokesSettingDarkBackgroundsOnly:
            break;

        case iTermThinStrokesSettingNever:
            return NO;

        case iTermThinStrokesSettingRetinaDarkBackgroundsOnly:
            if (!_isRetina) {
                return NO;
            }
            break;

        case iTermThinStrokesSettingRetinaOnly:
            return _isRetina;
    }
    ITAssertWithMessage(CGColorGetNumberOfComponents(foregroundColor) >= 3,
                        @"Foreground color %@ has too few components", foregroundColor);
    // The background's components are read in its own color space, as the text's are, and a nil
    // background reads as black.
    const vector_float4 background = simd_make_float4((float)backgroundColor.redComponent,
                                                      (float)backgroundColor.greenComponent,
                                                      (float)backgroundColor.blueComponent,
                                                      1);
    const vector_float4 foreground = simd_make_float4((float)components[0],
                                                      (float)components[1],
                                                      (float)components[2],
                                                      1);
    return [iTermBoxCursorThinStrokes backgroundIsDarker:background thanForeground:foreground];
}

// Larger values are lower
- (CGFloat)yOriginForUnderlineForFont:(NSFont *)font yOffset:(CGFloat)yOffset cellHeight:(CGFloat)cellHeight {
    const CGFloat xHeight = font.xHeight;
    // Keep the underline a reasonable distance from the baseline.
    CGFloat underlineOffset = _underlineOffset;
    CGFloat distanceFromBaseline = underlineOffset - _baselineOffset;
    const CGFloat minimumDistance = [self retinaRound:xHeight * 0.4];
    if (distanceFromBaseline < minimumDistance) {
        underlineOffset = _baselineOffset + minimumDistance;
    } else if (distanceFromBaseline > xHeight / 2) {
        underlineOffset = _baselineOffset + xHeight / 2;
    }
    CGFloat scaleFactor = self.isRetina ? 2.0 : 1.0;
    CGFloat preferredOffset = [self retinaRound:yOffset + _cellSize.height + underlineOffset] - 1.0 / (2 * scaleFactor);

    const CGFloat thickness = [self underlineThicknessForFont:font];
    const CGFloat roundedPreferredOffset = [self retinaRound:preferredOffset];
    const CGFloat maximumOffset = [self retinaFloor:yOffset + cellHeight - thickness];
    return MIN(roundedPreferredOffset, maximumOffset);
}

// Larger values are lower
- (CGFloat)yOriginForStrikethroughForFont:(NSFont *)font yOffset:(CGFloat)yOffset cellHeight:(CGFloat)cellHeight {
    const CGFloat xHeight = font.xHeight;
    // Keep the underline a reasonable distance from the baseline.
    CGFloat underlineOffset = self.baselineOffset - xHeight / 2.0;
    return [self retinaRound:yOffset + _cellSize.height + underlineOffset];
}

- (CGFloat)underlineThicknessForFont:(NSFont *)font {
    // A line thinner than a pixel would be too dim in the GPU renderer and could be in the wrong row
    // in the legacy renderer.
    const CGFloat onePixel = 1.0 / (self.isRetina ? 2.0 : 1.0);
    return MAX(onePixel, [self retinaRound:font.underlineThickness]);
}

- (CGFloat)strikethroughThicknessForFont:(NSFont *)font {
    return [self underlineThicknessForFont:font];
}

- (void)drawUnderlineOrStrikethroughOfColor:(NSColor *)color
                              wantUnderline:(BOOL)wantUnderline
                                      style:(NSUnderlineStyle)underlineStyle
                                       font:(NSFont *)font
                                       rect:(NSRect)rawRect
                                    context:(CGContextRef)ctx
                              virtualOffset:(CGFloat)virtualOffset {
    CGColorRef cgColor = color.CGColor;
    [self drawUnderlineOrStrikethroughOfCGColor:cgColor
                                  wantUnderline:wantUnderline
                                          style:underlineStyle
                                           font:font
                                           rect:rawRect
                                        context:ctx
                                  virtualOffset:virtualOffset];
    // Underlines and strikethroughs get the HDR text boost too, as in the GPU
    // renderer. No style paints a pixel twice, so they needn't be grouped.
    [self drawHDRTextBoostForColor:cgColor inContext:ctx groupBounds:CGRectNull draw:^(CGColorRef boostColor) {
        [self drawUnderlineOrStrikethroughOfCGColor:boostColor
                                      wantUnderline:wantUnderline
                                              style:underlineStyle
                                               font:font
                                               rect:rawRect
                                            context:ctx
                                      virtualOffset:virtualOffset];
    }];
}

- (void)drawUnderlineOrStrikethroughOfCGColor:(CGColorRef)cgColor
                                wantUnderline:(BOOL)wantUnderline
                                        style:(NSUnderlineStyle)underlineStyle
                                         font:(NSFont *)font
                                         rect:(NSRect)rawRect
                                      context:(CGContextRef)ctx
                                virtualOffset:(CGFloat)virtualOffset {
    const NSRect rect = NSRectSubtractingVirtualOffset(rawRect, virtualOffset);
    iTermShapeBuilder *shapeBuilder = [[iTermShapeBuilder alloc] init];
    shapeBuilder.enableEndcap = NO;

    CGFloat y;
    if (!wantUnderline && _currentLineAttribute == iTermLineAttributeDoubleHeightTop) {
        // Strikethrough at the very bottom of the top-half cell.
        // Position so the line's bottom edge aligns with the cell boundary.
        const CGFloat scaleFactor = self.isRetina ? 2.0 : 1.0;
        const CGFloat onePixel = 1.0 / scaleFactor;
        y = rect.origin.y + _cellSize.height - onePixel;
    } else if (!wantUnderline && _currentLineAttribute == iTermLineAttributeDoubleHeightBottom) {
        // Strikethrough at the very top of the bottom-half cell.
        y = rect.origin.y;
    } else {
        y = [self retinaRound:(wantUnderline ?
                               [self yOriginForUnderlineForFont:font yOffset:rect.origin.y cellHeight:_cellSize.height] :
                               [self yOriginForStrikethroughForFont:font yOffset:rect.origin.y cellHeight:_cellSize.height])];
    }
    NSPoint origin = NSMakePoint(rect.origin.x,
                                 y);
    CGFloat dashPattern[] = { 4, 3 };
    CGFloat phase = fmod(rect.origin.x, dashPattern[0] + dashPattern[1]);

    CGFloat dotPattern[] = { 1, 1 };
    CGFloat dotPhase = fmod(rect.origin.x, dotPattern[0] + dotPattern[1]);

    const CGFloat lineWidth = wantUnderline ? [self underlineThicknessForFont:font] : [self strikethroughThicknessForFont:font];
    switch (underlineStyle) {
        case NSUnderlineStyleSingle:
            [shapeBuilder moveTo:origin];
            [shapeBuilder lineTo:NSMakePoint(origin.x + rect.size.width, origin.y)];
            [shapeBuilder setLineWidth:lineWidth];
            [shapeBuilder strokeInContext:ctx color:cgColor];
            break;

        case NSUnderlineStylePatternDot: {
            [shapeBuilder moveTo:origin];
            [shapeBuilder lineTo:NSMakePoint(origin.x + rect.size.width, origin.y)];
            [shapeBuilder setLineWidth:lineWidth];
            [shapeBuilder setLineDash:dotPattern count:2 phase:dotPhase];
            [shapeBuilder strokeInContext:ctx color:cgColor];
            break;
        }
        case NSUnderlineStyleDouble: {  // Actual double underline
            // The upper line is two points above the bottom of the cell. Thick lines are moved up so
            // the lower one hangs no more than a pixel below the cell, as in the GPU renderer.
            const CGFloat onePixel = 1.0 / (self.isRetina ? 2.0 : 1.0);
            origin.y = rect.origin.y + _cellSize.height - MAX(2, lineWidth * 2.5 - onePixel);
            [shapeBuilder moveTo:origin];
            [shapeBuilder lineTo:NSMakePoint(origin.x + rect.size.width, origin.y)];
            [shapeBuilder setLineWidth:lineWidth];
            [shapeBuilder strokeInContext:ctx color:cgColor];

            shapeBuilder = [[iTermShapeBuilder alloc] init];
            shapeBuilder.enableEndcap = NO;
            [shapeBuilder moveTo:NSMakePoint(origin.x, origin.y + lineWidth * 2)];
            [shapeBuilder lineTo:NSMakePoint(origin.x + rect.size.width, origin.y + lineWidth * 2)];
            [shapeBuilder setLineWidth:lineWidth];
            [shapeBuilder strokeInContext:ctx color:cgColor];
            break;
        }

        case NSUnderlineStyleThick: {  // We use this for curly. Cocoa doesn't have curly underlines, so we reprupose thick.
            // Like the GPU renderer, alternate between two rows of dashes that are always one point
            // thick. Each row starts where the other's dash ends, and the rows meet at the y
            // coordinate where a straight underline goes.
            CGFloat curlPattern[] = { 3, 3 };
            const CGFloat height = 1;
            const CGFloat wavelength = curlPattern[0] + curlPattern[1];
            [shapeBuilder moveTo:NSMakePoint(origin.x, origin.y + height / 2)];
            [shapeBuilder lineTo:NSMakePoint(origin.x + rect.size.width, origin.y + height / 2)];
            [shapeBuilder setLineWidth:height];
            [shapeBuilder setLineDash:curlPattern count:2 phase:fmod(origin.x, wavelength)];
            [shapeBuilder strokeInContext:ctx color:cgColor];

            shapeBuilder = [[iTermShapeBuilder alloc] init];
            shapeBuilder.enableEndcap = NO;
            [shapeBuilder moveTo:NSMakePoint(origin.x, origin.y - height / 2)];
            [shapeBuilder lineTo:NSMakePoint(origin.x + rect.size.width, origin.y - height / 2)];
            [shapeBuilder setLineWidth:height];
            [shapeBuilder setLineDash:curlPattern count:2 phase:fmod(origin.x + curlPattern[0], wavelength)];
            [shapeBuilder strokeInContext:ctx color:cgColor];
            break;
        }

        case NSUnderlinePatternDash: {
            [shapeBuilder moveTo:origin];
            [shapeBuilder lineTo:NSMakePoint(origin.x + rect.size.width, origin.y)];
            [shapeBuilder setLineWidth:lineWidth];
            [shapeBuilder setLineDash:dashPattern count:2 phase:phase];
            [shapeBuilder strokeInContext:ctx color:cgColor];
            break;

        case NSUnderlineStyleNone:
            break;

        default:
            ITCriticalError(NO, @"Unexpected underline style %@", @(underlineStyle));
            break;
        }
    }
}

- (CGFloat)retinaRound:(CGFloat)value {
    CGFloat scaleFactor = self.isRetina ? 2.0 : 1.0;
    return round(scaleFactor * value) / scaleFactor;
}

- (CGFloat)retinaFloor:(CGFloat)value {
    CGFloat scaleFactor = self.isRetina ? 2.0 : 1.0;
    return floor(scaleFactor * value) / scaleFactor;
}

- (BOOL)haveAnyImagesUnderText {
    return [_kittyImageDraws anyWithBlock:^BOOL(iTermKittyImageDraw *draw) {
        if (draw.virtual) {
            // A virtual placement's image is drawn in its Unicode placeholders, after all of the
            // backgrounds, not in the image layers. One with a z-index of 0 or less still selects
            // the split background drawing that images under the text use.
            return draw.zIndex <= 0;
        }
        return [iTermKittyImageLayers layerForZIndex:draw.zIndex] != iTermKittyImageLayerOverText;
    }];
}

- (void)setKittyImageDraws:(NSArray<iTermKittyImageDraw *> *)kittyImageDraws
placeholderLinesOfHiddenScreen:(iTermKittyLineSet *)placeholderLinesOfHiddenScreen {
    _kittyImageDraws = [kittyImageDraws copy];
    _kittyPlaceholderDrawIndex = _kittyImageDraws.count ? [[iTermKittyPlaceholderDrawIndex alloc] initWithDraws:_kittyImageDraws
                                                                                               hiddenScreenLines:placeholderLinesOfHiddenScreen] : nil;
    _positionedKittyImageDraws = _kittyImageDraws;
}

// Gives the draws relative to a virtual placement their place for this frame, from the Unicode
// placeholder cells of the visible lines. All of them are scanned, not just those being drawn,
// because such a draw can be far from its placeholders. Nothing is scanned when no draw needs it.
- (void)positionKittyImageDrawsForVisibleLines:(NSRange)visibleLines {
    const CGFloat scale = self.isRetina ? 2.0 : 1.0;
    _positionedKittyImageDraws =
        [iTermKittyPlaceholderAnchors positionedDraws:_kittyImageDraws ?: @[]
                                                index:_kittyPlaceholderDrawIndex
                                             cellSize:NSMakeSize(_cellSize.width * scale, _cellSize.height * scale)
                                                lines:visibleLines
                              totalScrollbackOverflow:_totalScrollbackOverflow
                                                width:_gridSize.width
                                                 line:^const screen_char_t *(int line) {
            return [self lineAtIndex:line isFirst:nil];
        }
                                   externalAttributes:^id<iTermExternalAttributeIndexReading>(int line) {
            return [self externalAttributesOnLine:line];
        }];
}

- (void)drawKittyImagesInLayer:(iTermKittyImageLayer)layer virtualOffset:(CGFloat)virtualOffset {
    // Virtual placements are not included: they are drawn in their Unicode placeholders.
    NSArray<iTermKittyImageDraw *> *draws = [iTermKittyImageLayers drawsInLayer:layer
                                                                      fromDraws:_positionedKittyImageDraws ?: @[]];
    DLog(@"drawKittyImagesInLayer: layer=%ld virtualOffset=%f drawing %lu of %lu draws",
         (long)layer, virtualOffset, (unsigned long)draws.count, (unsigned long)_kittyImageDraws.count);
    for (iTermKittyImageDraw *draw in draws) {
        DLog(@"  drawing imageID=%u (0x%x) zIndex=%d", draw.imageID, draw.imageID, draw.zIndex);
        [self drawKittyImage:draw virtualOffset:virtualOffset];
    }
}

// The draws in `layer` whose images reach into `rect`, or nil when there are none. Nothing is
// allocated when there are no kitty images.
- (NSArray<iTermKittyImageDraw *> *)kittyImageDrawsInLayer:(iTermKittyImageLayer)layer
                                          intersectingRect:(NSRect)rect {
    if (_positionedKittyImageDraws.count == 0) {
        return nil;
    }
    NSArray<iTermKittyImageDraw *> *draws = [iTermKittyImageLayers drawsInLayer:layer
                                                                      fromDraws:_positionedKittyImageDraws];
    NSArray<iTermKittyImageDraw *> *result = [draws filteredArrayUsingBlock:^BOOL(iTermKittyImageDraw *draw) {
        return NSIntersectsRect([self legacyDestinationForKittyImageDraw:draw], rect);
    }];
    return result.count ? result : nil;
}

// `from` moved toward `to` by `fraction`, component by component in extended sRGB. The extended
// space keeps a color outside sRGB, such as a saturated Display P3 color, from being clamped.
// The ends of the fade match the GPU renderer exactly; it mixes in the screen's color space, so
// on a Display P3 screen the colors between them may differ slightly.
static NSColor *iTermColorMovedTowardColor(NSColor *from, NSColor *to, CGFloat fraction) {
    NSColorSpace *space = [NSColorSpace extendedSRGBColorSpace];
    NSColor *a = [from colorUsingColorSpace:space];
    NSColor *b = [to colorUsingColorSpace:space];
    if (!a || !b) {
        return to;
    }
    CGFloat ca[4];
    CGFloat cb[4];
    [a getComponents:ca];
    [b getComponents:cb];
    CGFloat mixed[4];
    for (int i = 0; i < 4; i++) {
        mixed[i] = ca[i] + (cb[i] - ca[i]) * fraction;
    }
    return [NSColor colorWithColorSpace:space components:mixed count:4];
}

// Draws what comes next at full opacity, even while a fading cursor has lowered the current
// context's alpha. Callers save and restore the graphics state around it.
static void iTermSetFullOpacityInCurrentContext(void) {
    CGContextSetAlpha([[NSGraphicsContext currentContext] CGContext], 1.0);
}

// Whether the cursor's character may be drawn in the cursor's cell with the colors the text pass
// uses there, which happens whenever the cursor fades.
- (BOOL)needsCursorCellBackgroundColors {
    return _cursorSmoothBlink;
}

// Draws `draws` again, only inside `rect`, over what a cursor painted there. The images are
// drawn at full opacity even while a fading cursor has lowered the context's alpha, which is
// restored afterwards.
- (void)drawKittyImageDraws:(NSArray<iTermKittyImageDraw *> *)draws
                     inRect:(NSRect)rect
              virtualOffset:(CGFloat)virtualOffset {
    [NSGraphicsContext saveGraphicsState];
    iTermSetFullOpacityInCurrentContext();
    iTermRectClip(rect, virtualOffset);
    for (iTermKittyImageDraw *draw in draws) {
        [self drawKittyImage:draw virtualOffset:virtualOffset];
    }
    [NSGraphicsContext restoreGraphicsState];
}

// Whether a kitty image in the layer kitty stacks over `part` overlaps the exact rect that part
// of the cursor is drawn in. A rect that only shares an edge with an image does not count; the
// GPU renderer uses the same rule. The password key is not a cursor part.
- (BOOL)kittyImageCoversCursorPart:(iTermKittyCursorPart)part {
    if (_positionedKittyImageDraws.count == 0 || _passwordInput) {
        return NO;
    }
    const VT100GridCoord coord = [self coordinateByTransformingScreenCoordinateForRTL:_cursorCoord];
    if (coord.y < 0 || coord.y >= _gridSize.height) {
        return NO;
    }
    const NSRect rect = [self cursorRectWithoutUpdatingFindCursorForCoord:coord logicalColumn:_cursorCoord.x];
    iTermCursor *cursor = [iTermCursor cursorOfType:_cursorType];
    NSRect partRect = rect;
    switch (part) {
        case iTermKittyCursorPartFilledBox:
        case iTermKittyCursorPartHollowBox:
            break;
        case iTermKittyCursorPartShadow:
            partRect = [cursor shadowRectForCursorRect:rect];
            break;
        case iTermKittyCursorPartOutline:
            // The outline is half a point wide, just outside the cursor.
            partRect = NSInsetRect([cursor frameForSolidRectangle:rect], -0.5, -0.5);
            break;
    }
    return [self kittyImageDrawsInLayer:[iTermKittyCursorLayering lowestLayerOverPart:part]
                       intersectingRect:partRect] != nil;
}

// Whether the cell at screen coordinate `coord`, whose x is a logical column (an index into the
// line's characters, before any reordering of a bidi line), is a kitty Unicode placeholder.
- (BOOL)cellIsKittyPlaceholderAt:(VT100GridCoord)coord {
    if (!_kittyPlaceholderDrawIndex) {
        // There are no kitty images, so no placeholder shows one.
        return NO;
    }
    if (coord.x < 0 || coord.x >= _gridSize.width || coord.y < 0 || coord.y >= _gridSize.height) {
        return NO;
    }
    NS_VALID_UNTIL_END_OF_SCOPE ScreenCharArray *paddedOffscreenCommandLine = nil;
    const screen_char_t *line = [self fullWidthLineAtIndex:coord.y + _numberOfScrollbackLines
                                                    storage:&paddedOffscreenCommandLine];
    return line[coord.x].image && line[coord.x].virtualPlaceholder;
}

// Where `draw`'s image goes in this view.
- (NSRect)legacyDestinationForKittyImageDraw:(iTermKittyImageDraw *)draw {
    return [iTermKittyImageDraw legacyDestinationForFrame:draw.destinationFrame
                                                    scale:self.isRetina ? 2.0 : 1.0
                                               sideMargin:[iTermPreferences sideMargins]
                                 scrollbackOverflowHeight:self.cellSize.height * self.totalScrollbackOverflow];
}

- (void)drawKittyImage:(iTermKittyImageDraw *)draw virtualOffset:(CGFloat)virtualOffset {
    DLog(@"drawKittyImage: imageID=%u (0x%x) destFrame=%@ sourceFrame=%@",
         draw.imageID, draw.imageID, NSStringFromRect(draw.destinationFrame), NSStringFromRect(draw.sourceFrame));
    NSRect destination = [self legacyDestinationForKittyImageDraw:draw];
    if (!NSIntersectsRect(destination, _scrollViewDocumentVisibleRect)) {
        DLog(@"drawKittyImage: skipping, destination %@ does not intersect visible rect %@",
             NSStringFromRect(destination), NSStringFromRect(_scrollViewDocumentVisibleRect));
        return;
    }

    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:destination.origin.x yBy:NSMaxY(destination) - virtualOffset];
    [transform scaleXBy:1.0 yBy:-1.0];
    [transform concat];
    destination.origin = NSZeroPoint;

    NSImage *image = draw.image.images[draw.index];
    DLog(@"drawKittyImage: drawing image %@ in rect %@", image, NSStringFromRect(destination));
    [image drawInRect:destination
             fromRect:draw.sourceFrame
            operation:NSCompositingOperationSourceOver
             fraction:1];

    [NSGraphicsContext restoreGraphicsState];
}

+ (NSSize)sizeForKittyImageCellInPlacementOfSize:(VT100GridSize)placementSize
                                        cellSize:(NSSize)cellSize
                                sourceImageSize:(NSSize)sourceImageSize {
    // Calculate the aspect ratios
    CGFloat imageAspectRatio = sourceImageSize.width / sourceImageSize.height;
    CGFloat gridAspectRatio = (placementSize.width * cellSize.width) / (placementSize.height * cellSize.height);

    // The size of the source rectangle in the image that will be drawn to a single cell
    NSSize sourceRectSize;

    if (imageAspectRatio > gridAspectRatio) {
        // Image is wider than the grid, scale based on width
        sourceRectSize.width = sourceImageSize.width / placementSize.width;
        sourceRectSize.height = sourceRectSize.width * (cellSize.height / cellSize.width);
    } else {
        // Image is taller than the grid, scale based on height
        sourceRectSize.height = sourceImageSize.height / placementSize.height;
        sourceRectSize.width = sourceRectSize.height * (cellSize.width / cellSize.height);
    }

    return sourceRectSize;
}

iTermKittyPlaceholderDrawInstructions iTermKittyPlaceholderDrawInstructionsCreate(iTermKittyImageDraw *draw,
                                                                                  NSSize cellSize,
                                                                                  VT100GridCoord sourceCoord,
                                                                                  VT100GridCoord destCoord,
                                                                                  NSPoint point,
                                                                                  unsigned int imageID,
                                                                                  unsigned int placementID,
                                                                                  CGFloat virtualOffset) {
    DLog(@"iTermKittyPlaceholderDrawInstructionsCreate: imageID=%u (0x%x) placementID=%u sourceCoord=(%d,%d) destCoord=(%d,%d) point=%@ placementSize=%dx%d",
         imageID, imageID, placementID, sourceCoord.x, sourceCoord.y, destCoord.x, destCoord.y, NSStringFromPoint(point),
         draw.placementSize.width, draw.placementSize.height);
    return iTermKittyPlaceholderDrawInstructionsCreateForSourceFrame(draw.sourceFrame,
                                                                     draw.placementSize,
                                                                     cellSize,
                                                                     sourceCoord,
                                                                     point,
                                                                     virtualOffset);
}

iTermKittyPlaceholderDrawInstructions iTermKittyPlaceholderDrawInstructionsCreateForSourceFrame(NSRect sourceFrame,
                                                                                                VT100GridSize placementSize,
                                                                                                NSSize cellSize,
                                                                                                VT100GridCoord sourceCoord,
                                                                                                NSPoint point,
                                                                                                CGFloat virtualOffset) {
    return iTermKittyPlaceholderDrawInstructionsForSpan(sourceFrame, placementSize, cellSize, sourceCoord,
                                                       VT100GridSizeMake(1, 1), point, virtualOffset);
}

iTermKittyPlaceholderDrawInstructions iTermKittyPlaceholderDrawInstructionsForSpan(NSRect sourceFrame,
                                                                                   VT100GridSize placementSize,
                                                                                   NSSize cellSize,
                                                                                   VT100GridCoord sourceCoord,
                                                                                   VT100GridSize span,
                                                                                   NSPoint point,
                                                                                   CGFloat virtualOffset) {
    iTermKittyPlaceholderDrawInstructions result = { 0 };
    result.valid = NO;

    if (placementSize.width <= 0 || placementSize.height <= 0) {
        DLog(@"iTermKittyPlaceholderDrawInstructionsCreate: returning invalid - placementSize is %dx%d",
             placementSize.width, placementSize.height);
        return result;
    }
    if (sourceFrame.size.width <= 0 || sourceFrame.size.height <= 0) {
        DLog(@"iTermKittyPlaceholderDrawInstructionsCreate: returning invalid - sourceFrame is %@",
             NSStringFromRect(sourceFrame));
        return result;
    }
    const NSSize sourceCellSize = [iTermTextDrawingHelper sizeForKittyImageCellInPlacementOfSize:placementSize
                                                                                        cellSize:cellSize
                                                                                 sourceImageSize:sourceFrame.size];
    const NSRect sourceRect = [iTermTextDrawingHelper sourceRectangleForKittyPlaceholderAtSourceCoord:sourceCoord
                                                                                       sourceCellSize:sourceCellSize
                                                                                                 span:span
                                                                                        placementSize:placementSize
                                                                                             cellSize:cellSize
                                                                                          sourceFrame:sourceFrame];
    // A span in the letterbox padding around the image maps to a source rect that extends past the
    // source frame. Clip it, or a cropped placement draws the neighboring part of the image there.
    // The dest rect shrinks in proportion. Both rects have their origin at the bottom.
    const NSRect clippedSourceRect = NSIntersectionRect(sourceRect, sourceFrame);
    if (clippedSourceRect.size.width <= 0 || clippedSourceRect.size.height <= 0) {
        DLog(@"iTermKittyPlaceholderDrawInstructionsCreate: returning invalid - span is entirely padding");
        return result;
    }
    const CGFloat xScale = cellSize.width / sourceCellSize.width;
    const CGFloat yScale = cellSize.height / sourceCellSize.height;
    const NSRect destRect = NSMakeRect((NSMinX(clippedSourceRect) - NSMinX(sourceRect)) * xScale,
                                       (NSMinY(clippedSourceRect) - NSMinY(sourceRect)) * yScale,
                                       clippedSourceRect.size.width * xScale,
                                       clippedSourceRect.size.height * yScale);

    result.valid = YES;
    result.translation = NSMakePoint(point.x, point.y + span.height * cellSize.height - virtualOffset);
    result.destRect = destRect;
    result.sourceRect = clippedSourceRect;
    return result;
}

- (void)drawKittyImageInPlaceholderWithCoord:(VT100GridCoord)sourceCoord
                                      origin:(VT100GridCoord)destCoord
                                     atPoint:(NSPoint)point
                                     imageID:(unsigned int)imageID
                                 placementID:(unsigned int)placementID
                               virtualOffset:(CGFloat)virtualOffset {
    DLog(@"drawKittyImageInPlaceholderWithCoord: sourceCoord=(%d,%d) destCoord=(%d,%d) point=%@ imageID=%u (0x%x) placementID=%u",
         sourceCoord.x, sourceCoord.y, destCoord.x, destCoord.y, NSStringFromPoint(point), imageID, imageID, placementID);
    // Look up the placement
    // destCoord's y is the line number counted from the first line still in the scrollback.
    iTermKittyImageDraw *draw = [_kittyPlaceholderDrawIndex drawForImageID:imageID
                                                               placementID:placementID
                                                                   absLine:destCoord.y + _totalScrollbackOverflow];
    if (!draw) {
        DLog(@"drawKittyImageInPlaceholderWithCoord: NO DRAW FOUND for imageID=%u placementID=%u", imageID, placementID);
        return;
    }
    if (draw.placementSize.width <= 0 || draw.placementSize.height <= 0) {
        DLog(@"drawKittyImageInPlaceholderWithCoord: invalid placementSize %dx%d", draw.placementSize.width, draw.placementSize.height);
        return;
    }
    DLog(@"drawKittyImageInPlaceholderWithCoord: found draw=%@ placementSize=%dx%d", draw, draw.placementSize.width, draw.placementSize.height);
    NSImage *image = draw.image.images[0];
    iTermKittyPlaceholderDrawInstructions instructions =
        iTermKittyPlaceholderDrawInstructionsCreate(draw,
                                                    _cellSize,
                                                    sourceCoord,
                                                    destCoord,
                                                    point,
                                                    imageID,
                                                    placementID,
                                                    virtualOffset);
    if (!instructions.valid) {
        return;
    }
    DLog(@"drawKittyImageInPlaceholderWithCoord: instructions sourceRect=%@ destRect=%@ translation=%@",
         NSStringFromRect(instructions.sourceRect), NSStringFromRect(instructions.destRect), NSStringFromPoint(instructions.translation));
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:instructions.translation.x yBy:instructions.translation.y];
    [transform scaleXBy:1.0 yBy:-1.0];
    [transform concat];

    [image drawInRect:instructions.destRect
             fromRect:instructions.sourceRect
            operation:NSCompositingOperationSourceOver
             fraction:1.0];

    [NSGraphicsContext restoreGraphicsState];
}

// Draws the images that the kitty Unicode placeholder cells of the lines in `backgroundRunArrays`
// show. Lines that may not be drawn are skipped, as the text pass skips them. So are lines whose
// run arrays saw no placeholder cell while they were built, which spares nearly every line a
// second pass over its cells.
- (void)drawKittyPlaceholderImagesForBackgroundRunArrays:(NSArray<iTermBackgroundColorRunsInLine *> *)backgroundRunArrays
                                           virtualOffset:(CGFloat)virtualOffset {
    if (!_kittyPlaceholderDrawIndex) {
        return;
    }
    for (iTermBackgroundColorRunsInLine *runArray in backgroundRunArrays) {
        if (runArray.mayHaveKittyPlaceholder && [self canDrawLine:runArray.line]) {
            [self drawKittyPlaceholderImagesOnLine:runArray.sourceLine
                                                 y:runArray.y
                                           columns:NSMakeRange(0, _gridSize.width)
                                     virtualOffset:virtualOffset];
        }
    }
}

// Draws the images that the kitty Unicode placeholder cells in `columns` of line `line` show,
// with the line's top at `y`. A placeholder cell can take its image row and column from the
// cells before it, so the line is scanned from its first cell. Each cell's image goes at the
// cell's own column, before any reordering of a right-to-left line, as the GPU renderer draws it.
- (void)drawKittyPlaceholderImagesOnLine:(int)line
                                       y:(CGFloat)y
                                 columns:(NSRange)columns
                           virtualOffset:(CGFloat)virtualOffset {
    BOOL isOffscreenCommandLine = NO;
    const screen_char_t *chars = [self lineAtIndex:line isFirst:&isOffscreenCommandLine];
    if (!chars) {
        return;
    }
    int width = MIN(_gridSize.width, (int)NSMaxRange(columns));
    int externalAttributesLine = line;
    if (isOffscreenCommandLine) {
        // The offscreen command line holds only its own cells, and its external attributes are
        // those of the line it was copied from.
        width = MIN(width, _offscreenCommandLine.characters.length);
        externalAttributesLine = (int)(_offscreenCommandLine.absoluteLineNumber - _totalScrollbackOverflow);
    }
    id<iTermExternalAttributeIndexReading> eaIndex =
        externalAttributesLine >= 0 ? [self externalAttributesOnLine:externalAttributesLine] : nil;
    iTermKittyPlaceholderScanner scanner;
    iTermKittyPlaceholderScannerInit(&scanner);
    const CGFloat left = [iTermPreferences sideMargins];
    for (int x = 0; x < width; x++) {
        if (!chars[x].image || !chars[x].virtualPlaceholder) {
            continue;
        }
        iTermKittyPlaceholderCell cell;
        if (!iTermKittyPlaceholderScannerAddCell(&scanner, &chars[x], eaIndex[x], x, &cell) ||
            x < (int)columns.location) {
            continue;
        }
        [self drawKittyImageInPlaceholderWithCoord:VT100GridCoordMake(cell.imageColumn, cell.imageRow)
                                            origin:VT100GridCoordMake(x, line)
                                           atPoint:NSMakePoint(left + x * _cellSize.width, y)
                                           imageID:cell.imageID
                                       placementID:cell.placementID
                                     virtualOffset:virtualOffset];
    }
}

+ (NSRect)sourceRectangleForKittyPlaceholderAtSourceCoord:(VT100GridCoord)sourceCoord
                                           sourceCellSize:(NSSize)sourceCellSize
                                                     span:(VT100GridSize)span
                                            placementSize:(VT100GridSize)placementSize
                                                 cellSize:(NSSize)cellSize
                                              sourceFrame:(NSRect)sourceFrame {
    const NSSize imageSize = sourceFrame.size;
    const CGFloat totalPlacementWidth = placementSize.width * cellSize.width;
    const CGFloat totalPlacementHeight = placementSize.height * cellSize.height;

    // Calculate the actual scaled size of the image to fit within the placement
    const CGFloat imageAspectRatio = imageSize.width / imageSize.height;
    const CGFloat placementAspectRatio = totalPlacementWidth / totalPlacementHeight;

    CGFloat scaledWidth;
    CGFloat scaledHeight;
    if (imageAspectRatio > placementAspectRatio) {
        // Image is wider than the placement grid, scale by width
        scaledWidth = totalPlacementWidth;
        scaledHeight = scaledWidth / imageAspectRatio;
    } else {
        // Image is taller than the placement grid, scale by height
        scaledHeight = totalPlacementHeight;
        scaledWidth = scaledHeight * imageAspectRatio;
    }

    // Calculate the padding to center the image within the placement grid
    CGFloat horizontalPadding = (totalPlacementWidth - scaledWidth) / 2.0;
    CGFloat verticalPadding = (totalPlacementHeight - scaledHeight) / 2.0;

    // Adjust the source rectangle to account for the padding
    CGFloat adjustedSourceX = sourceCoord.x * sourceCellSize.width - horizontalPadding * (sourceCellSize.width / cellSize.width);
    CGFloat adjustedSourceY = sourceCoord.y * sourceCellSize.height - verticalPadding * (sourceCellSize.height / cellSize.height);

    // sourceFrame has its origin at the bottom of the image, while adjustedSourceY counts down from
    // the top of the source frame.
    const CGFloat height = span.height * sourceCellSize.height;
    return NSMakeRect(adjustedSourceX + sourceFrame.origin.x,
                      sourceFrame.origin.y + imageSize.height - adjustedSourceY - height,
                      span.width * sourceCellSize.width,
                      height);
}

// origin is the first location onscreen
- (void)drawImageWithCode:(unichar)code
                   origin:(VT100GridCoord)origin
                   length:(NSInteger)length
                  atPoint:(NSPoint)point
            originInImage:(VT100GridCoord)originInImage
            virtualOffset:(CGFloat)virtualOffset {
    //DLog(@"Drawing image at %@ with code %@", VT100GridCoordDescription(origin), @(code));
    id<iTermImageInfoReading> imageInfo = GetImageInfo(code);
    NSImage *image = [imageInfo imageWithCellSize:_cellSize scale:self.isRetina ? 2 : 1];
    if (!image) {
        if (!imageInfo) {
            DLog(@"Image is missing (brown)");
            [[NSColor brownColor] set];
        } else {
            DLog(@"Image isn't loaded yet (gray)");
            [_missingImages addObject:imageInfo.uniqueIdentifier];

            [[NSColor grayColor] set];
        }
        iTermRectFill(NSMakeRect(point.x, point.y, _cellSize.width * length, _cellSize.height), virtualOffset);
        return;
    }
    [_missingImages removeObject:imageInfo.uniqueIdentifier];

    NSSize chunkSize = NSMakeSize(image.size.width / imageInfo.size.width,
                                  image.size.height / imageInfo.size.height);

    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:point.x yBy:point.y + _cellSize.height - virtualOffset];
    [transform scaleXBy:1.0 yBy:-1.0];
    [transform concat];

    if (imageInfo.animated) {
        [_delegate drawingHelperDidFindRunOfAnimatedCellsStartingAt:origin ofLength:length];
        _animated = YES;
    }
    const NSRect destRect = NSMakeRect(0, 0, _cellSize.width * length, _cellSize.height);
    const NSRect sourceRect = NSMakeRect(chunkSize.width * originInImage.x,
                                         image.size.height - _cellSize.height - chunkSize.height * originInImage.y,
                                         chunkSize.width * length,
                                         chunkSize.height);
    DLog(@"Draw %@ -> %@ with source image of size %@", NSStringFromRect(sourceRect), NSStringFromRect(destRect), NSStringFromSize(image.size));
    [image drawInRect:destRect
             fromRect:sourceRect
            operation:NSCompositingOperationSourceOver
             fraction:1];
    [NSGraphicsContext restoreGraphicsState];
}

+ (NSRect)offscreenCommandLineFrameForVisibleRect:(NSRect)visibleRect
                                         cellSize:(NSSize)cellSize
                                         gridSize:(VT100GridSize)gridSize {
    const CGFloat hmargin = [iTermPreferences sideMargins];
    const CGFloat vmargin = [iTermPreferences topBottomMargins];
    NSRect rect = NSMakeRect(hmargin,
                             visibleRect.origin.y - vmargin - 1,
                             cellSize.width * gridSize.width,
                             cellSize.height + iTermOffscreenCommandLineVerticalPadding * 2);
    return rect;
}

- (NSRect)offscreenCommandLineFrame {
    return [iTermTextDrawingHelper offscreenCommandLineFrameForVisibleRect:_visibleRectExcludingTopMargin
                                                                  cellSize:_cellSize
                                                                  gridSize:_gridSize];
}

- (NSColor *)offscreenCommandLineBackgroundColor {
    if (!self.offscreenCommandLine) {
        return nil;
    }
    NSColor *color;
    if ([[self defaultBackgroundColor] isDark]) {
        color = [[self defaultBackgroundColor] it_colorByDimmingByAmount:0.7];
    } else {
        color = [[self defaultBackgroundColor] it_colorByDimmingByAmount:0.1];
    }
    return [color colorWithAlphaComponent:0.5];
}

- (NSColor *)offscreenCommandLineOutlineColor {
    if (!self.offscreenCommandLine) {
        return nil;
    }
    NSColor *textColor = self.defaultTextColor;
    NSColor *backgroundColor = self.defaultBackgroundColor;
    NSColor *blend = [textColor blendedWithColor:backgroundColor weight:0.5];
    return blend;
}

- (void)drawOffscreenCommandLineWithVirtualOffset:(CGFloat)virtualOffset {
    if (!_offscreenCommandLine) {
        return;
    }
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];

    BOOL blink = NO;
    const int row = [self rangeOfVisibleRows].location;

    const int line = _offscreenCommandLine.absoluteLineNumber - _totalScrollbackOverflow;
    iTermImmutableMetadata metadata = [self metadataOnLine:line];
    iTermBidiDisplayInfo *bidiInfo = metadata.rtlFound ? [self bidiInfoForLine:line] : nil;
    // The run builder reads a whole row.
    ScreenCharArray *paddedOffscreenCommandLine = [self offscreenCommandLinePaddedToGridWidth];

    iTermBackgroundColorRunsInLine *backgroundRuns =
    [iTermBackgroundColorRunsInLine backgroundRunsInLine:paddedOffscreenCommandLine.line
                                              lineLength:_gridSize.width
                                        sourceLineNumber:line
                                       displayLineNumber:row
                                         selectedIndexes:[NSIndexSet indexSet]
                                             withinRange:NSMakeRange(0, _gridSize.width)
                                                 matches:nil
                                                anyBlink:&blink
                                                       y:row * _cellSize.height
                                                    bidi:bidiInfo
                                                 eaIndex:iTermImmutableMetadataGetExternalAttributesIndex(metadata)
                                                darkMode:_colorMap.backgroundIsDark];
    // The text pass draws source line `line` (see -drawCharactersForDisplayLine:...), so that's
    // the row laid out.
    NS_VALID_UNTIL_END_OF_SCOPE ScreenCharArray *paddedSourceLine = nil;
    [self setShapingOfRuns:backgroundRuns
                      line:[self fullWidthLineAtIndex:line storage:&paddedSourceLine]
                  bidiInfo:bidiInfo
                  metadata:metadata];


    [self drawOffscreenCommandLineDecorationsInContext:ctx
                                         virtualOffset:virtualOffset];

    const CGFloat vmargin = [iTermPreferences topBottomMargins];
    // Use padding to disable drawing default background color
    [self drawBackgroundForLine:0
                            atY:row * _cellSize.height + iTermOffscreenCommandLineVerticalPadding - vmargin - 1
                           runs:backgroundRuns.array
                 columnGeometry:backgroundRuns.columnGeometry
                 equivalentRows:1
                  virtualOffset:virtualOffset
                            pad:YES
                        padding:NSZeroSize
                    drawingMode:iTermBackgroundDrawingModeDefault];

    if ([self textAppearanceDependsOnBackgroundColor]) {
        [self drawForegroundForBackgroundRunArrays:@[backgroundRuns]
                          drawOffscreenCommandLine:YES
                                               ctx:ctx
                                     virtualOffset:virtualOffset];
    } else {
        [self drawUnprocessedForegroundForBackgroundRunArrays:@[backgroundRuns]
                                     drawOffscreenCommandLine:YES
                                                          ctx:ctx
                                                virtualOffset:virtualOffset];
    }
}

- (void)drawOffscreenCommandLineDecorationsInContext:(CGContextRef)ctx
                                       virtualOffset:(CGFloat)virtualOffset {
    if (!self.offscreenCommandLine) {
        return;
    }

    const NSRect rect = self.offscreenCommandLineFrame;

    NSRect outline = rect;
    outline.origin.x = 0;
    outline.size.width = _visibleRectExcludingTopMargin.size.width;

    [[self offscreenCommandLineBackgroundColor] set];
    iTermRectFill(outline, virtualOffset);

    [[self offscreenCommandLineOutlineColor] set];

    const BOOL enableBlending = !iTermTextIsMonochrome() || [NSView iterm_takingSnapshot];
    const NSCompositingOperation operation = enableBlending ? NSCompositingOperationSourceOver : NSCompositingOperationCopy;

    iTermRectFillUsingOperation(NSMakeRect(outline.origin.x, outline.origin.y, outline.size.width, 1),
                                operation,
                                virtualOffset);
    iTermRectFillUsingOperation(NSMakeRect(outline.origin.x, NSMaxY(outline) - 1, outline.size.width, 1),
                                operation,
                                virtualOffset);
}

// Draws the input method's insertion point. The marked text itself was drawn with the rows it's
// on (see -prepareMarkedText).
- (void)drawInputMethodEditorCursorWithVirtualOffset:(CGFloat)virtualOffset {
    iTermMarkedTextLayout *layout = _markedTextLayout;
    if (!layout) {
        return;
    }
    // A visual column, so it lands with its text on a row with right-to-left text.
    const VT100GridCoord coord = layout.visualCursorCoord;
    const CGFloat sideMargins = [iTermPreferences sideMargins];
    CGFloat x = coord.x * _cellSize.width;
    if (coord.y >= 0) {
        // On a natural-width row the cursor goes where its column is drawn.
        NS_VALID_UNTIL_END_OF_SCOPE ScreenCharArray *paddedOffscreenCommandLine = nil;
        const screen_char_t *line = [self fullWidthLineAtIndex:coord.y storage:&paddedOffscreenCommandLine];
        const iTermImmutableMetadata metadata = [self metadataOnLine:coord.y];
        const BOOL naturalWidth = [iTermAdvancedSettingsModel naturalWidthComplexScripts];
        iTermBidiDisplayInfo *bidiInfo = (naturalWidth && metadata.rtlFound) ? [self bidiInfoForLine:coord.y] : nil;
        iTermColumnGeometry *columnGeometry = naturalWidth ? [self columnGeometryForCursorLine:line
                                                                                      bidiInfo:bidiInfo
                                                                                      metadata:metadata] : nil;
        if (columnGeometry) {
            x = [columnGeometry xForColumn:coord.x];
        }
    }
    CGFloat cursorX = floor(sideMargins + x);
    const double kCursorWidth = 2.0;
    const double rightMargin = sideMargins + _gridSize.width * _cellSize.width;
    if (cursorX + kCursorWidth >= rightMargin) {
        // Make sure the cursor doesn't draw in the margin. Shove it left
        // a little bit so it fits.
        cursorX = rightMargin - kCursorWidth;
    }
    const NSRect cursorFrame = NSMakeRect(cursorX,
                                          coord.y * _cellSize.height + round((_cellSize.height - _cellSizeWithoutSpacing.height) / 2.0),
                                          kCursorWidth,
                                          _cellSizeWithoutSpacing.height);
    _imeCursorLastPos = cursorFrame.origin;
    [self.delegate drawingHelperUpdateFindCursorView];
    [[_colorMap processedBackgroundColorForBackgroundColor:[_colorMap colorForKey:kColorMapIMECursor]] set];
    iTermRectFill(cursorFrame, virtualOffset);
}

#pragma mark - Drawing: Cursor

- (NSRect)dumbFrameForCursorAt:(VT100GridCoord)cursorCoord {
    const int rowNumber = cursorCoord.y + _numberOfLines - _gridSize.height;
    if ([iTermAdvancedSettingsModel fullHeightCursor]) {
        const CGFloat height = MAX(_cellSize.height, _cellSizeWithoutSpacing.height);
        return NSMakeRect(floor(cursorCoord.x * _cellSize.width + [iTermPreferences sideMargins]),
                          rowNumber * _cellSize.height,
                          MIN(_cellSize.width, _cellSizeWithoutSpacing.width),
                          height);
    } else {
        const CGFloat height = MIN(_cellSize.height, _cellSizeWithoutSpacing.height);
        return NSMakeRect(floor(cursorCoord.x * _cellSize.width + [iTermPreferences sideMargins]),
                          rowNumber * _cellSize.height + MAX(0, round((_cellSize.height - _cellSizeWithoutSpacing.height) / 2.0)),
                          MIN(_cellSize.width, _cellSizeWithoutSpacing.width),
                          height);
    }
}

- (NSRect)cursorFrameForSolidRectangle {
    const VT100GridCoord coord = [self coordinateByTransformingScreenCoordinateForRTL:_cursorCoord];
    const iTermCursorInfo cursorInfo = [self cursorInfoForCoord:coord
                                                  logicalColumn:_cursorCoord.x
                                                      placement:[self cursorPlacementForCopyMode:NO]];
    return [[iTermCursor cursorOfType:_cursorType] frameForSolidRectangle:cursorInfo.rect];
}

- (NSColor *)cursorColor {
    return [self cursorColorWithOutline:NO];
}

- (BOOL)cursorIsSolidRectangle {
    if (_passwordInput) {
        return NO;
    }
    BOOL saved = _blinkingItemsVisible;
    _blinkingItemsVisible = YES;
    const BOOL wouldDraw = [self shouldDrawCursor];
    _blinkingItemsVisible = saved;
    if (!wouldDraw) {
        return NO;
    }
    if (_showSearchingCursor) {
        return NO;
    }
    return [[iTermCursor cursorOfType:_cursorType] isSolidRectangleWithFocused:self.isFocused];
}

- (BOOL)cursorSupportsSmoothSlide {
    if (![self cursorIsSolidRectangle]) {
        return NO;
    }
    // The box cursor also redraws the character underneath it in a
    // contrasting color. The Metal renderer handles that mid-slide by
    // crossfading each covered column by coverage (see
    // applyBoxCursorTextColorTweakForRow: in iTermMetalPerFrameState.m). The
    // legacy renderer cannot, so PTYTextView does not slide a box cursor on
    // the legacy path.
    return _cursorType == CURSOR_UNDERLINE || _cursorType == CURSOR_VERTICAL || _cursorType == CURSOR_BOX;
}

typedef struct {
    NSRect rect;
    BOOL isDoubleWidth;
    screen_char_t screenChar;
} iTermCursorInfo;

// Where a cursor goes on a row with a natural-width geometry.
typedef NS_ENUM(NSInteger, iTermCursorPlacement) {
    // A box cursor covers what's drawn in its columns. It isn't rounded, so it's where the GPU
    // renderer draws it, and the text redrawn on it is clipped to exactly its fill.
    iTermCursorPlacementBox,
    // An underline cursor covers the same span, rounded to a point so its edges are sharp.
    iTermCursorPlacementUnderline,
    // A cursor of fixed size (the vertical bar, the password key, the copy mode cursor) starts at
    // its column's left edge, rounded to a point, and keeps its ordinary width.
    iTermCursorPlacementColumn
};

// The natural-width geometry of a row the cursor is on, or nil. `line` must be full width and
// `bidiInfo` the row's bidi info.
- (iTermColumnGeometry *)columnGeometryForCursorLine:(const screen_char_t *)line
                                            bidiInfo:(iTermBidiDisplayInfo *)bidiInfo
                                            metadata:(iTermImmutableMetadata)metadata {
    if (!iTermNaturalWidthLayoutAppliesToRow([iTermAdvancedSettingsModel naturalWidthComplexScripts],
                                             bidiInfo != nil,
                                             metadata.lineAttribute)) {
        return nil;
    }
    return iTermNaturalWidthGeometryForLine(_attributedStringBuilder,
                                            line,
                                            _gridSize.width,
                                            iTermRangeOfCellsNeedingShaping(line, _gridSize.width),
                                            bidiInfo,
                                            metadata.lineAttribute,
                                            iTermImmutableMetadataGetExternalAttributesIndex(metadata));
}

- (iTermColumnGeometry *)naturalWidthGeometryForLineNumber:(int)line
                                                     width:(int)width
                                             numberOfLines:(int)numberOfLines {
    if (![iTermAdvancedSettingsModel naturalWidthComplexScripts] || line < 0 || width != _gridSize.width) {
        return nil;
    }
    // Past the last line the data source would give some other row.
    if (line >= numberOfLines && ![_markedTextLayout lineOnRow:line]) {
        return nil;
    }
    NS_VALID_UNTIL_END_OF_SCOPE ScreenCharArray *paddedOffscreenCommandLine = nil;
    const screen_char_t *theLine = [self fullWidthLineAtIndex:line storage:&paddedOffscreenCommandLine];
    if (!theLine) {
        return nil;
    }
    const iTermImmutableMetadata metadata = [self metadataOnLine:line];
    iTermBidiDisplayInfo *bidiInfo = metadata.rtlFound ? [self bidiInfoForLine:line] : nil;
    return [self columnGeometryForCursorLine:theLine bidiInfo:bidiInfo metadata:metadata];
}

- (iTermColumnGeometry *)naturalWidthGeometryForDataSourceLineNumber:(int)line
                                                               width:(int)width
                                                       numberOfLines:(int)numberOfLines {
    if (![iTermAdvancedSettingsModel naturalWidthComplexScripts] ||
        line < 0 ||
        line >= numberOfLines ||
        width != _gridSize.width) {
        return nil;
    }
    id<iTermTextDrawingHelperDelegate> delegate = self.delegate;
    // The data source's rows are valid through the continuation cell at [width].
    const screen_char_t *theLine = [delegate drawingHelperLineAtIndex:line];
    if (!theLine) {
        return nil;
    }
    const iTermImmutableMetadata metadata = [delegate drawingHelperMetadataOnLine:line];
    iTermBidiDisplayInfo *bidiInfo = metadata.rtlFound ? [delegate drawingHelperBidiInfoForLine:line] : nil;
    return [self columnGeometryForCursorLine:theLine bidiInfo:bidiInfo metadata:metadata];
}

// `rect` moved and sized to cover `box`. Its width is scaled like an ordinary cursor's, which is
// narrower than its cell when there's horizontal spacing. It isn't rounded, so a box cursor's fill
// and the text redrawn on it, which is clipped to this, line up exactly.
- (NSRect)cursorRect:(NSRect)rect inBox:(iTermNaturalWidthCursorBox *)box {
    rect.origin.x = [iTermPreferences sideMargins] + box.left;
    rect.size.width = MIN(_cellSize.width, _cellSizeWithoutSpacing.width) * box.widthInCells;
    return rect;
}

// How the cursor of the current type is placed, or the copy mode cursor if `copyMode` is set.
- (iTermCursorPlacement)cursorPlacementForCopyMode:(BOOL)copyMode {
    if (copyMode || _passwordInput || _cursorType == CURSOR_VERTICAL) {
        return iTermCursorPlacementColumn;
    }
    if (_cursorType == CURSOR_UNDERLINE) {
        return iTermCursorPlacementUnderline;
    }
    return iTermCursorPlacementBox;
}


// `cursorCoord` is where the cursor is displayed and `logicalColumn` is the column of its cell in
// the line as it is stored. They differ on a line with right-to-left text.
- (iTermCursorInfo)cursorInfoForCoord:(VT100GridCoord)cursorCoord
                        logicalColumn:(int)logicalColumn
                            placement:(iTermCursorPlacement)placement {
    const iTermCursorInfo info = [self cursorInfoWithoutUpdatingFindCursorForCoord:cursorCoord
                                                                     logicalColumn:logicalColumn
                                                                         placement:placement];
    // Update the "find cursor" view.
    [self.delegate drawingHelperUpdateFindCursorView];
    return info;
}

// The cursor's rect at `cursorCoord`, covering both cells when the character at `logicalColumn`
// is double width.
- (NSRect)cursorRectWithoutUpdatingFindCursorForCoord:(VT100GridCoord)cursorCoord logicalColumn:(int)logicalColumn {
    return [self cursorInfoWithoutUpdatingFindCursorForCoord:cursorCoord
                                               logicalColumn:logicalColumn
                                                   placement:[self cursorPlacementForCopyMode:NO]].rect;
}

// The rect is at `cursorCoord`, where the cursor is displayed. The character, which decides
// whether the rect is two cells wide, is read at `logicalColumn`, because the line is stored in
// logical order.
- (iTermCursorInfo)cursorInfoWithoutUpdatingFindCursorForCoord:(VT100GridCoord)cursorCoord
                                                 logicalColumn:(int)logicalColumn
                                                     placement:(iTermCursorPlacement)placement {
    // Get the character that's under the cursor.
    const int absoluteLine = cursorCoord.y + _numberOfScrollbackLines;
    NS_VALID_UNTIL_END_OF_SCOPE ScreenCharArray *paddedOffscreenCommandLine = nil;
    const screen_char_t *theLine = [self fullWidthLineAtIndex:absoluteLine storage:&paddedOffscreenCommandLine];
    iTermImmutableMetadata metadata = [self metadataOnLine:absoluteLine];
    BOOL isDoubleWidth;
    screen_char_t screenChar = [self charForCursorAtColumn:logicalColumn
                                                    inLine:theLine
                                             lineAttribute:metadata.lineAttribute
                                               doubleWidth:&isDoubleWidth];

    NSRect rect = [self dumbFrameForCursorAt:cursorCoord];
    const int count = isDoubleWidth ? 2 : 1;
    // The bidi info matters only for natural-width layout, so don't fetch it otherwise.
    const BOOL naturalWidth = [iTermAdvancedSettingsModel naturalWidthComplexScripts];
    iTermBidiDisplayInfo *bidiInfo = (naturalWidth && metadata.rtlFound) ? [self bidiInfoForLine:absoluteLine] : nil;
    iTermColumnGeometry *columnGeometry = naturalWidth ? [self columnGeometryForCursorLine:theLine
                                                                                  bidiInfo:bidiInfo
                                                                                  metadata:metadata] : nil;
    if (!columnGeometry) {
        rect.size.width *= count;
    } else if (placement == iTermCursorPlacementColumn) {
        // It moves to its column but keeps its size, as in the GPU renderer.
        rect.origin.x = floor([iTermPreferences sideMargins] + [columnGeometry xForColumn:cursorCoord.x]);
        rect.size.width *= count;
    } else {
        iTermNaturalWidthCursorBox *box = [[iTermNaturalWidthCursorBox alloc] initWithGeometry:columnGeometry
                                                                                       column:cursorCoord.x
                                                                                        count:count
                                                                                         line:theLine
                                                                                        width:_gridSize.width];
        rect = [self cursorRect:rect inBox:box];
        if (placement == iTermCursorPlacementUnderline) {
            rect.origin.x = floor(rect.origin.x);
        }
    }
    return (iTermCursorInfo){
        .rect = rect,
        .isDoubleWidth = isDoubleWidth,
        .screenChar = screenChar
    };
}

- (NSColor *)cursorColorWithOutline:(BOOL)outline {
    if (outline) {
        return [_colorMap colorForKey:kColorMapBackground];
    } else {
        return [self backgroundColorForCursor];
    }
}

- (void)drawCopyModeCursorWithBackgroundColor:(NSColor *)cursorBackgroundColor
                                virtualOffset:(CGFloat)virtualOffset {
    iTermCursor *cursor = [iTermCursor itermCopyModeCursorInSelectionState:self.copyModeSelecting];
    cursor.delegate = self;

    // The coordinate is logical: the cursor is drawn where its cell is displayed, and its width
    // comes from the character stored in its cell.
    [self reallyDrawCursor:cursor
           backgroundColor:cursorBackgroundColor
                        at:VT100GridCoordMake(_copyModeCursorCoord.x, _copyModeCursorCoord.y - _numberOfScrollbackLines)
            coordIsLogical:YES
                  copyMode:YES
                   outline:NO
             virtualOffset:virtualOffset];
}

- (iTermCursor *)drawCursor:(BOOL)outline
      cursorBackgroundColor:(NSColor *)cursorBackgroundColor
              virtualOffset:(CGFloat)virtualOffset {
    DLog(@"drawCursor:%@", @(outline));

    // With smooth blink the cursor is drawn at the fade alpha via CGContextSetAlpha, and the
    // shadow via cursor.fadeAlpha. A block cursor's character is drawn at full opacity in a color
    // between its displayed color and the cursor's text color by the fade alpha (see
    // -drawFadingCursorCharacterAt:doubleWidth:cursorTextColor:fillColor:virtualOffset:).
    const CGFloat alpha = _frameCursorFadeAlpha;
    const BOOL draw = _frameCursorDrawn;

    iTermCursor *cursor = nil;
    if (draw) {
        cursor = [iTermCursor cursorOfType:_cursorType];
        cursor.delegate = self;
        cursor.fadeAlpha = alpha;
        _cursorFadeAlpha = alpha;

        CGContextRef ctx = NULL;
        const BOOL fading = (alpha < 1.0);
        if (fading) {
            ctx = [[NSGraphicsContext currentContext] CGContext];
            CGContextSaveGState(ctx);
            CGContextSetAlpha(ctx, alpha);
            // A fading cursor is mixed with what is already drawn under it (the cell's
            // background, a cursor guide, a badge, a background image), as in the GPU renderer.
            // With the copy operation it would replace those pixels with see-through ones.
            [[NSGraphicsContext currentContext] setCompositingOperation:NSCompositingOperationSourceOver];
        }
        NSRect rect = [self reallyDrawCursor:cursor
                             backgroundColor:cursorBackgroundColor
                                          at:_cursorCoord
                              coordIsLogical:YES
                                    copyMode:NO
                                     outline:outline
                               virtualOffset:virtualOffset];

        if (_showSearchingCursor) {
            NSImage *image = [NSImage it_imageNamed:@"SearchCursor" forClass:self.class];
            if (image) {
                NSRect imageRect = rect;
                CGFloat aspectRatio = image.size.height / image.size.width;
                imageRect.size.height = imageRect.size.width * aspectRatio;
                if (imageRect.size.height > rect.size.height) {
                    imageRect.size.height = rect.size.height;
                    imageRect.size.width = rect.size.height / aspectRatio;
                }
                imageRect.origin.y += (rect.size.height - imageRect.size.height) / 2;
                imageRect.origin.x += (rect.size.width - imageRect.size.width) / 2;

                [image it_drawInRect:imageRect
                            fromRect:NSZeroRect
                           operation:NSCompositingOperationSourceOver
                            fraction:1
                      respectFlipped:YES
                               hints:nil
                       virtualOffset:virtualOffset];
            }
        }
        if (fading) {
            CGContextRestoreGState(ctx);
        }
        _cursorFadeAlpha = 1.0;
        _cursorCharacterOverOpaqueText = NO;
        _cursorFadeRedone = NO;
    }

    return cursor;
}

// Decides once for the frame whether the cursor is drawn, with which smooth blink alpha, and
// whether its cell is left out of the text pass. All three depend on the time, so deciding again
// later in the frame could give the cursor a different answer from the one the text pass was
// drawn for.
- (void)prepareCursorForFrame {
    // A move makes cursorBlinkConditionActive return NO for the next half second, which resets
    // the fade cycle so the cursor is solid immediately rather than fading in at the new
    // location.
    if (!VT100GridCoordEquals(_cursorCoord, _oldCursorPosition)) {
        _lastTimeCursorMoved = [NSDate timeIntervalSinceReferenceDate];
    }
    _oldCursorPosition = _cursorCoord;

    if (_cursorSmoothBlink) {
        // For smooth blink the cursor is drawn even when it is blinked out (using a reduced
        // alpha) and is skipped only once it has fully faded away.
        _frameCursorFadeAlpha = [self cursorBlinkFadeAlphaForBlinking:[self cursorBlinkConditionActive]];
        _frameCursorDrawn = (_frameCursorFadeAlpha > 0.001) && [self shouldDrawCursorConsideringBlink:NO];
    } else {
        _frameCursorFadeAlpha = 1.0;
        _frameCursorDrawn = [self shouldDrawCursor];
    }
    // iTermBoxCursor fills the cell only in a focused view, and the password key image replaces
    // the cursor. The cursor draws its cell's line again over the fill, an empty cell included,
    // so the text pass leaves the cell out and what reaches into it is drawn once.
    _cursorCellLeftOutForFade = NO;
    if (_frameCursorDrawn &&
        _frameCursorFadeAlpha < 1.0 &&
        _cursorType == CURSOR_BOX &&
        [self isFocused] &&
        !_passwordInput) {
        // The cursor is drawn on a screen cell, which on a line with right-to-left text shows a
        // character from another logical column. That character decides what color it fades
        // from.
        const VT100GridCoord coord = [self coordinateByTransformingScreenCoordinateForRTL:_cursorCoord];
        const iTermCursorInfo info = [self cursorInfoWithoutUpdatingFindCursorForCoord:coord
                                                                         logicalColumn:_cursorCoord.x
                                                                             placement:[self cursorPlacementForCopyMode:NO]];
        const int row = coord.y + _numberOfScrollbackLines;
        iTermBidiDisplayInfo *bidiInfo = [self bidiInfoForLine:row];
        _leftOutCursorCellLogicalColumn = [iTermBidiDisplayInfo logicalColumnForVisualColumn:coord.x info:bidiInfo];
        _cursorCellLeftOutForFade = (_leftOutCursorCellLogicalColumn >= 0 &&
                                     _leftOutCursorCellLogicalColumn < _gridSize.width);
        const int width = info.isDoubleWidth ? 2 : 1;
        _leftOutCursorCellRect = [self rectForCoordRange:VT100GridCoordRangeMake(coord.x, row, coord.x + width, row + 1)];
    }
}

- (NSColor *)blockCursorFillColorRespectingSmartSelection {
    if (_useSmartCursorColor) {
        const int absoluteLine = _cursorCoord.y + _numberOfScrollbackLines;
        NS_VALID_UNTIL_END_OF_SCOPE ScreenCharArray *paddedOffscreenCommandLine = nil;
        const screen_char_t *theLine = [self fullWidthLineAtIndex:absoluteLine storage:&paddedOffscreenCommandLine];
        iTermImmutableMetadata metadata = [self metadataOnLine:absoluteLine];
        BOOL isDoubleWidth;
        screen_char_t screenChar = [self charForCursorAtColumn:_cursorCoord.x
                                                        inLine:theLine
                                                 lineAttribute:metadata.lineAttribute
                                                   doubleWidth:&isDoubleWidth];
        iTermSmartCursorColor *smartCursorColor = [[iTermSmartCursorColor alloc] init];
        smartCursorColor.delegate = self;
        return [smartCursorColor backgroundColorForCharacter:screenChar];
    } else {
        return self.backgroundColorForCursor;
    }
}

- (VT100GridCoord)visualCopyModeCursorCoord {
    const VT100GridCoord screenCoord = VT100GridCoordMake(_copyModeCursorCoord.x,
                                                          _copyModeCursorCoord.y - _numberOfScrollbackLines);
    const VT100GridCoord visual = [self coordinateByTransformingScreenCoordinateForRTL:screenCoord];
    return VT100GridCoordMake(visual.x, visual.y + _numberOfScrollbackLines);
}

- (BOOL)copyModeCursorIsDoubleWidth {
    const VT100GridCoord screenCoord = VT100GridCoordMake(_copyModeCursorCoord.x,
                                                          _copyModeCursorCoord.y - _numberOfScrollbackLines);
    const VT100GridCoord visual = [self coordinateByTransformingScreenCoordinateForRTL:screenCoord];
    return [self cursorInfoWithoutUpdatingFindCursorForCoord:visual
                                               logicalColumn:screenCoord.x
                                                   placement:[self cursorPlacementForCopyMode:YES]].isDoubleWidth;
}

// This is intended to transform the cursor coordinate for bidi lines.
- (VT100GridCoord)coordinateByTransformingScreenCoordinateForRTL:(VT100GridCoord)screenCoord {
    iTermBidiDisplayInfo *bidiInfo = [self bidiInfoForLine:screenCoord.y + _numberOfScrollbackLines];
    if (!bidiInfo) {
        return screenCoord;
    }
    if (screenCoord.x < 0 || bidiInfo.numberOfCells == 0) {
        return screenCoord;
    }
    const int numberOfCells = bidiInfo.numberOfCells;
    if (screenCoord.x >= numberOfCells) {
        const int offset = 0;
        // Cursor is logically after the last non-space character.
        if ([bidiInfo.rtlIndexes containsIndex:numberOfCells - 1]) {
            // Cursor follows an RTL run. Place it left of the last character.
            return VT100GridCoordMake(MAX(0, bidiInfo.lut[numberOfCells - 1] - offset), screenCoord.y);
        } else {
            // The line ends with LTR so place it right of last character.
            const int width = _gridSize.width;
            return VT100GridCoordMake(MIN(width, bidiInfo.lut[numberOfCells - 1] + offset + 1), screenCoord.y);
        }
    }
    // Cursor is somewhere in the bidi lookup table.
    return VT100GridCoordMake(bidiInfo.lut[screenCoord.x], screenCoord.y);
}

- (CGFloat)potentialHDRHeadroom {
    return _delegate.enclosingScrollView.window.screen.maximumPotentialExtendedDynamicRangeColorComponentValue;
}

- (NSRect)reallyDrawCursor:(iTermCursor *)cursor
           backgroundColor:(NSColor *)backgroundColor
                        at:(VT100GridCoord)nominalCursorCoord
            coordIsLogical:(BOOL)coordIsLogical
                  copyMode:(BOOL)copyMode
                   outline:(BOOL)outline
             virtualOffset:(CGFloat)virtualOffset {
    const VT100GridCoord cursorCoord = coordIsLogical ? [self coordinateByTransformingScreenCoordinateForRTL:nominalCursorCoord] : nominalCursorCoord;
    _cursorCellBackgroundColor = backgroundColor;
    // On a line with right-to-left text the cursor is displayed at another column than its cell
    // is stored at. The box goes where it is displayed; its character is the cell's own.
    const iTermCursorInfo cursorInfo = [self cursorInfoForCoord:cursorCoord
                                                  logicalColumn:coordIsLogical ? nominalCursorCoord.x : cursorCoord.x
                                                      placement:[self cursorPlacementForCopyMode:copyMode]];
    NSColor *cursorColor = [self cursorColorWithOutline:outline];

    // The HDR cursor hint forces a bright HDR-white cursor when it applies (the
    // profile's HDR cursor on, a dark background, and an EDR-capable display). The
    // white is drawn normally and then pushed past reference white with additive
    // passes,
    // because this drawRect: backing clamps a color with components > 1 at set
    // time but accumulates already-written values via plusLighter (the Tahoe tab
    // outline glows the same way). When the hint does not apply, the cursor draws
    // normally so cursor boost and smart cursor color still take effect.
    CGFloat hdrComponentValue = 1.0;
    BOOL hdrCursor = NO;
    // A box cursor in an unfocused window is drawn as a hollow frame that keeps its
    // profile color and is not filled, so forcing it white (and boosting it) would
    // both lose that color and do nothing useful. The Metal path shares this rule
    // via hdrCursorForcesWhiteForType:focused:. Underline and vertical cursors are
    // drawn solid regardless of focus, so they are unaffected.
    const BOOL forcesWhite = [iTermCursor hdrCursorForcesWhiteForType:_cursorType focused:[self isFocused]];
    if (!outline && forcesWhite) {
        // Potential (not current) headroom: on a reference-mode XDR display the
        // window backing can show values above 1.0 even while the *current*
        // headroom API reports 1.0. Potential reflects the panel's capability;
        // the display tonemaps whatever we draw down to what it can show.
        const CGFloat headroom = [self potentialHDRHeadroom];
        if ([iTermCursor shouldUseHDRCursorOnBackground:[self defaultBackgroundColor]
                                         profileEnabled:self.hdrCursorEnabled
                                      potentialHeadroom:headroom]) {
            cursorColor = [NSColor it_colorInDefaultColorSpaceWithRed:1 green:1 blue:1 alpha:1];
            hdrComponentValue = [iTermCursor hdrCursorComponentValueForRequestedBrightness:self.hdrCursorBrightness
                                                                                  headroom:headroom];
            hdrCursor = YES;
        }
    }

    if (_passwordInput) {
        NSImage *keyImage;
        if (backgroundColor.isDark) {
            keyImage = [NSImage it_imageNamed:@"key-light" forClass:self.class];
        } else {
            keyImage = [NSImage it_imageNamed:@"key-dark" forClass:self.class];
        }
        CGPoint point = cursorInfo.rect.origin;
        [keyImage it_drawInRect:NSMakeRect(point.x, point.y, _cellSize.width, _cellSize.height)
                       fromRect:NSZeroRect
                      operation:NSCompositingOperationSourceOver
                       fraction:1
                 respectFlipped:YES
                          hints:nil
                  virtualOffset:virtualOffset];
        return cursorInfo.rect;
    }


    NSColor *cursorTextColor;
    if (_reverseVideo) {
        cursorTextColor = [_colorMap colorForKey:kColorMapForeground];
    } else {
        cursorTextColor = [_delegate drawingHelperColorForCode:ALTSEM_CURSOR
                                                         green:0
                                                          blue:0
                                                     colorMode:ColorModeAlternate
                                                          bold:NO
                                                         faint:NO
                                                  isBackground:NO];
    }
    if (hdrCursor && _useSmartCursorColor) {
        // Smart cursor color is suppressed for the HDR cursor (see below), but the
        // user still asked for legible contrast, and black is the best contrast
        // against a full-white block. The Metal path does the same.
        cursorTextColor = [NSColor it_colorInDefaultColorSpaceWithRed:0 green:0 blue:0 alpha:1];
    }
    cursor.hdrComponentValue = hdrComponentValue;
    // The character is bold only while the cursor, as drawn at its Smooth Blink alpha, is
    // brighter than white. The GPU renderer asks the same question with the same inputs.
    _drawBoldCursorCharacter = (hdrCursor &&
                                [iTermHDRCursorBoldCharacter isBoldForComponentValue:hdrComponentValue
                                                                           fadeAlpha:_cursorFadeAlpha]);
    // When the HDR hint applies we force a full-white fill (see above), so smart
    // cursor color must be suppressed here too: otherwise the box cursor would
    // pick a smart background color and then get boosted past white, and the
    // Metal path (which forces white unconditionally) would disagree.
    [cursor drawWithRect:cursorInfo.rect
             doubleWidth:cursorInfo.isDoubleWidth
              screenChar:cursorInfo.screenChar
         backgroundColor:cursorColor
         foregroundColor:cursorTextColor
                   smart:(_useSmartCursorColor && !hdrCursor)
                 focused:[self isFocused]
                   coord:cursorCoord
                 outline:outline
           virtualOffset:virtualOffset];
    _drawBoldCursorCharacter = NO;
    return cursorInfo.rect;
}

#pragma mark - HDR text

// User-space bounds of `count` glyphs drawn at `positions` (text space) with
// `textMatrix`, widened by `extraWidth` for a double strike drawn that far to
// the right. For the HDR text boost's transparency layer, so it is padded to
// cover antialiasing and font smoothing.
static CGRect iTermHDRTextGlyphBounds(CTFontRef font,
                                      const CGGlyph *glyphs,
                                      const CGPoint *positions,
                                      size_t count,
                                      CGAffineTransform textMatrix,
                                      CGFloat extraWidth) {
    if (count == 0) {
        return CGRectNull;
    }
    const CGRect glyphBox = CTFontGetBoundingRectsForGlyphs(font,
                                                            kCTFontOrientationDefault,
                                                            glyphs,
                                                            NULL,
                                                            count);
    CGFloat minX = positions[0].x;
    CGFloat maxX = positions[0].x;
    CGFloat minY = positions[0].y;
    CGFloat maxY = positions[0].y;
    for (size_t i = 1; i < count; i++) {
        minX = MIN(minX, positions[i].x);
        maxX = MAX(maxX, positions[i].x);
        minY = MIN(minY, positions[i].y);
        maxY = MAX(maxY, positions[i].y);
    }
    const CGRect textSpaceBounds = CGRectMake(minX + glyphBox.origin.x,
                                              minY + glyphBox.origin.y,
                                              maxX - minX + glyphBox.size.width + MAX(0, extraWidth),
                                              maxY - minY + glyphBox.size.height);
    const CGFloat padding = 2;
    return CGRectInset(CGRectApplyAffineTransform(textSpaceBounds, textMatrix), -padding, -padding);
}

// Decides once per draw whether to brighten text and by how much, with the same
// rule and inputs as the GPU renderer (see iTermMetalPerFrameState).
- (void)updateHDRTextGain {
    const CGFloat potentialEDR = [self potentialHDRHeadroom];
    _hdrTextHeadroom = MAX(1.0, potentialEDR);
    _hdrTextGain = iTermHDRTextGain(_hdrTextBrightness,
                                    _hdrTextEnabled,
                                    (_isInKeyWindow && _textViewIsActiveSession),
                                    [self defaultBackgroundColor],
                                    potentialEDR);
}

// Call after drawing glyphs or lines normally in `color` to brighten them to the
// HDR text color (iTermHDRTextBoostedColor). The difference is added with
// plusLighter and the same coverage as the normal draw, so antialiased edges land
// where a single draw in the brighter color would put them, as in the GPU
// renderer. A view's drawRect: context clamps each component of a color to 1.0
// when the color is set, even in an extended-range color space, but plusLighter
// still builds up sums above 1.0 in the extended-range backing store. So the
// difference, which can exceed 1.0, is added in passes that each add at most 1.0
// per component: one pass when the difference fits, and at most three at the
// maximum gain. `draw` repeats the normal drawing with the context's fill and
// stroke colors, or with `boostColor` where it takes a color, and is called once
// per pass. When `draw` paints shapes that overlap (a double strike, box drawing),
// pass in `groupBounds` a rect in the current user space that contains everything
// `draw` paints. Each pass is then drawn into a transparency layer of that size
// and added once, so overlaps get the color once per pixel. Keep the rect tight:
// the layer is an offscreen buffer of that size. Pass CGRectNull when the shapes
// don't overlap.
- (void)drawHDRTextBoostForColor:(CGColorRef)color
                       inContext:(CGContextRef)ctx
                     groupBounds:(CGRect)groupBounds
                            draw:(void (NS_NOESCAPE ^)(CGColorRef boostColor))draw {
    if (!(_hdrTextGain > 1) || color == NULL) {
        return;
    }
    CGColorSpaceRef colorSpace = CGColorGetColorSpace(color);
    if (CGColorSpaceGetModel(colorSpace) != kCGColorSpaceModelRGB ||
        CGColorGetNumberOfComponents(color) != 4) {
        return;
    }
    const CGFloat *components = CGColorGetComponents(color);
    const iTermSRGBColor boosted =
        iTermHDRTextBoostedColor((iTermSRGBColor){ components[0], components[1], components[2] },
                                 _hdrTextGain,
                                 _hdrTextHeadroom);
    // What is still to be added to each of red, green and blue.
    CGFloat remaining[3] = {
        MAX(0, boosted.r - components[0]),
        MAX(0, boosted.g - components[1]),
        MAX(0, boosted.b - components[2])
    };
    // Differences this small can't be seen.
    const CGFloat epsilon = 1.0 / 1024.0;
    if (remaining[0] <= epsilon && remaining[1] <= epsilon && remaining[2] <= epsilon) {
        return;
    }
    CGContextSaveGState(ctx);
    CGContextSetBlendMode(ctx, kCGBlendModePlusLighter);
    while (remaining[0] > epsilon || remaining[1] > epsilon || remaining[2] > epsilon) {
        const CGFloat step[4] = {
            MIN(1.0, remaining[0]),
            MIN(1.0, remaining[1]),
            MIN(1.0, remaining[2]),
            components[3]
        };
        for (int i = 0; i < 3; i++) {
            remaining[i] -= step[i];
        }
        CGColorRef boostColor = CGColorCreate(colorSpace, step);
        CGContextSetFillColorWithColor(ctx, boostColor);
        CGContextSetStrokeColorWithColor(ctx, boostColor);
        if (!CGRectIsNull(groupBounds)) {
            // The layer is composited with plusLighter when it ends; inside it,
            // overlapping shapes combine normally.
            CGContextBeginTransparencyLayerWithRect(ctx, groupBounds, NULL);
            CGContextSaveGState(ctx);
            CGContextSetBlendMode(ctx, kCGBlendModeNormal);
            draw(boostColor);
            CGContextRestoreGState(ctx);
            CGContextEndTransparencyLayer(ctx);
        } else {
            draw(boostColor);
        }
        CGColorRelease(boostColor);
    }
    CGContextRestoreGState(ctx);
}

- (BOOL)isFocused {
    return ((_isInKeyWindow && _textViewIsActiveSession) || _shouldDrawFilledInCursor);
}
#pragma mark - Text Run Construction

- (NSRange)underlinedRangeOnLine:(long long)row {
    if (_underlinedRange.coordRange.start.x < 0) {
        return NSMakeRange(0, 0);
    }

    if (row == _underlinedRange.coordRange.start.y && row == _underlinedRange.coordRange.end.y) {
        // Whole underline is on one line.
        const int start = VT100GridAbsWindowedRangeStart(_underlinedRange).x;
        const int end = VT100GridAbsWindowedRangeEnd(_underlinedRange).x;
        return NSMakeRange(start, end - start);
    } else if (row == _underlinedRange.coordRange.start.y) {
        // Underline spans multiple lines, starting at this one.
        const int start = VT100GridAbsWindowedRangeStart(_underlinedRange).x;
        const int end =
            _underlinedRange.columnWindow.length > 0 ? VT100GridRangeMax(_underlinedRange.columnWindow) + 1
            : _gridSize.width;
        return NSMakeRange(start, end - start);
    } else if (row == _underlinedRange.coordRange.end.y) {
        // Underline spans multiple lines, ending at this one.
        const int start =
            _underlinedRange.columnWindow.length > 0 ? _underlinedRange.columnWindow.location : 0;
        const int end = VT100GridAbsWindowedRangeEnd(_underlinedRange).x;
        return NSMakeRange(start, end - start);
    } else if (row > _underlinedRange.coordRange.start.y && row < _underlinedRange.coordRange.end.y) {
        // Underline spans multiple lines. This is not the first or last line, so all chars
        // in it are underlined.
        const int start =
            _underlinedRange.columnWindow.length > 0 ? _underlinedRange.columnWindow.location : 0;
        const int end =
            _underlinedRange.columnWindow.length > 0 ? VT100GridRangeMax(_underlinedRange.columnWindow) + 1
            : _gridSize.width;
        return NSMakeRange(start, end - start);
    } else {
        // No underline on this line.
        return NSMakeRange(0, 0);
    }
}

#pragma mark - Cursor Utilities

- (NSColor *)backgroundColorForCursor {
    NSColor *color;
    if (_reverseVideo) {
        color = [[_colorMap colorForKey:kColorMapCursorText] colorWithAlphaComponent:1.0];
    } else {
        color = [[_colorMap colorForKey:kColorMapCursor] colorWithAlphaComponent:1.0];
    }
    return [_colorMap colorByDimmingTextColor:color];
}

- (iTermCursorBlinkFadeAnimator *)blinkFadeAnimator {
    if (!_blinkFadeAnimator) {
        _blinkFadeAnimator = [[iTermCursorBlinkFadeAnimator alloc] init];
    }
    _blinkFadeAnimator.fadeInDuration = _cursorBlinkFadeInDuration;
    _blinkFadeAnimator.fadeOutDuration = _cursorBlinkFadeOutDuration;
    _blinkFadeAnimator.fadeInCurve = (iTermCursorBlinkFadeCurve)_cursorBlinkFadeInCurve;
    _blinkFadeAnimator.fadeOutCurve = (iTermCursorBlinkFadeCurve)_cursorBlinkFadeOutCurve;
    _blinkFadeAnimator.visibleDwellDuration = _cursorBlinkVisibleDwell;
    _blinkFadeAnimator.hiddenDwellDuration = _cursorBlinkHiddenDwell;
    return _blinkFadeAnimator;
}

- (CGFloat)cursorBlinkFadeAlphaForBlinking:(BOOL)blinking {
    if (!_cursorSmoothBlink) {
        return 1.0;
    }
    return [self.blinkFadeAnimator alphaForBlinking:blinking atTime:CACurrentMediaTime()];
}

- (BOOL)cursorBlinkFadeWantsRedraw {
    return _cursorSmoothBlink && _blinkFadeAnimator.wantsRedraw;
}

- (NSTimeInterval)cursorBlinkFadeTimeUntilNextFrame {
    return _blinkFadeAnimator.timeUntilNextFrame;
}

// The condition under which the cursor blinks, factored out of shouldShowCursor
// so smooth blink can drive its own cycle from it.
- (BOOL)cursorBlinkConditionActive {
    return (_cursorBlinking &&
            self.isInKeyWindow &&
            _textViewIsActiveSession &&
            _textViewIsFirstResponder &&
            [NSDate timeIntervalSinceReferenceDate] - _lastTimeCursorMoved > 0.5);
}

- (BOOL)shouldShowCursor {
    // Allow the cursor to blink if it is configured, the window is key, this session is active
    // in the tab, and the cursor has not moved for half a second.
    if ([self cursorBlinkConditionActive]) {
        return _blinkingItemsVisible;
    } else {
        return YES;
    }
}

- (screen_char_t)charForCursorAtColumn:(int)column
                                inLine:(const screen_char_t *)theLine
                         lineAttribute:(iTermLineAttribute)lineAttribute
                           doubleWidth:(BOOL *)doubleWidth {
    screen_char_t screenChar = theLine[column];
    int width = _gridSize.width;
    if (column == width) {
        screenChar = theLine[column - 1];
        screenChar.code = 0;
        screenChar.complexChar = NO;
    }
    if (ScreenCharIsDWC_RIGHT(screenChar) || ScreenCharIsDWL_SPACER(screenChar)) {
        *doubleWidth = NO;
    } else if (iTermLineAttributeIsDoubleWidth(lineAttribute)) {
        *doubleWidth = YES;
    } else if (screenChar.code && column < width - 1 && ScreenCharIsDWC_RIGHT(theLine[column + 1])) {
        *doubleWidth = YES;
    } else {
        *doubleWidth = NO;
    }
    return screenChar;
}

- (BOOL)shouldDrawCursor {
    return [self shouldDrawCursorConsideringBlink:YES];
}

// When considerBlink is NO the blinked-out state is ignored, so the cursor is
// considered drawable even mid-blink. Smooth blink uses this and conveys the
// blink via alpha instead.
- (BOOL)shouldDrawCursorConsideringBlink:(BOOL)considerBlink {
    const BOOL shouldShowCursor = considerBlink ? [self shouldShowCursor] : YES;
    const int column = _cursorCoord.x;
    const int row = _cursorCoord.y;
    const int width = _gridSize.width;
    const int height = _gridSize.height;
    const BOOL copyMode = self.copyMode;

    const int cursorRow = row + _numberOfScrollbackLines;
    if (!NSLocationInRange(cursorRow, [self rangeOfVisibleRows])) {
        // Don't draw a cursor that isn't in one of the rows that's being drawn (e.g., if it's on a
        // row that's just below the last visible row, don't draw it, or else the top of the cursor
        // will be visible at the bottom of the window).
        return NO;
    }

    if (self.hideCursorWhenUnfocused && !self.isFocused) {
        return NO;
    }

    // Hide cursor during smooth slide animation to avoid showing both the real cursor
    // at the new position and the animated cursor sliding toward it.
    if ([_delegate drawingHelperSlideAnimationInProgress]) {
        return NO;
    }

    // Draw the regular cursor only if there's not an IME open as it draws its
    // own cursor. Also, it must be not blinked-out, and it must be within the expected bounds of
    // the screen (which is just a sanity check, really).
    BOOL result = [iTermRegularCursorVisibility regularCursorIsVisible:(![self hasMarkedText] &&
                                                                        _isCursorVisible &&
                                                                        shouldShowCursor &&
                                                                        column <= width &&
                                                                        column >= 0 &&
                                                                        row >= 0 &&
                                                                        row < height)
                                                            inCopyMode:copyMode];
    DLog(@"shouldDrawCursor: hasMarkedText=%d, isCursorVisible=%d, showCursor=%d, column=%d, row=%d"
         @"width=%d, height=%d, copyMode=%@. Result=%@",
         (int)[self hasMarkedText], (int)_isCursorVisible, (int)shouldShowCursor, column, row,
         width, height, @(copyMode), @(result));
    return result;
}

#pragma mark - Coord/Rect Utilities

- (NSRange)rangeOfVisibleRows {
    int visibleRows = floor((_scrollViewContentSize.height - [iTermPreferences topBottomMargins] * 2) / _cellSize.height);
    CGFloat top = _scrollViewDocumentVisibleRect.origin.y;
    int firstVisibleRow = floor(top / _cellSize.height);
    if (firstVisibleRow < 0) {
        // I'm pretty sure this will never happen, but safety first when
        // dealing with unsigned integers.
        visibleRows += firstVisibleRow;
        firstVisibleRow = 0;
    }
    if (visibleRows >= 0) {
        return NSMakeRange(firstVisibleRow, visibleRows);
    } else {
        return NSMakeRange(0, 0);
    }
}

// Takes bidi into account
- (VT100GridCoordRange)visualCoordRangeForRect:(NSRect)rect {
    const VT100GridCoordRange naive = [self coordRangeForRect:rect];
    if (naive.start.x == 0 && naive.end.x >= self.gridSize.width - 1) {
        // The rect is the full width so no need to mess around with bidi stuff.
        return naive;
    }
    const int minY = floor(rect.origin.y / _cellSize.height);
    const int maxY = ceil(NSMaxY(rect) / _cellSize.height);

    VT100GridCoordRange convexHull = VT100GridCoordRangeInvalid;
    const CGFloat sideMargin = [iTermPreferences sideMargins];
    for (int i = minY; i <= maxY; i++) {
        const VT100GridCoordRange logicalRect = VT100GridCoordRangeMake(MAX(0, floor((rect.origin.x - sideMargin) / _cellSize.width)),
                                                                        i,
                                                                        MAX(0, ceil((NSMaxX(rect) - sideMargin) / _cellSize.width)),
                                                                        i);
        VT100GridCoordRange visualRect;
        iTermBidiDisplayInfo *bidi = [self bidiInfoForLine:i];
        if (bidi) {
            NSRange visualRange = [bidi visualRangeForLogicalRange:NSMakeRange(logicalRect.start.x, logicalRect.end.x - logicalRect.start.x)];
            visualRect.start.x = visualRange.location;
            visualRect.end.x = NSMaxRange(visualRange);
            visualRect.start.y = logicalRect.start.y;
            visualRect.end.y = logicalRect.end.y;
        } else {
            visualRect = logicalRect;
        }
        convexHull = VT100GridCoordRangeUnionBoxes(convexHull, visualRect);
    }
    if (VT100GridCoordRangeEqualsCoordRange(convexHull, VT100GridCoordRangeInvalid)) {
        return naive;
    }
   return convexHull;
}

- (VT100GridCoordRange)coordRangeForRect:(NSRect)rect {
    return VT100GridCoordRangeMake(MAX(0, floor((rect.origin.x - [iTermPreferences sideMargins]) / _cellSize.width)),
                                   floor(rect.origin.y / _cellSize.height),
                                   MAX(0, ceil((NSMaxX(rect) - [iTermPreferences sideMargins]) / _cellSize.width)),
                                   ceil(NSMaxY(rect) / _cellSize.height));
}

- (NSRect)rectForCoordRange:(VT100GridCoordRange)coordRange {
    return NSMakeRect(coordRange.start.x * _cellSize.width + [iTermPreferences sideMargins],
                      coordRange.start.y * _cellSize.height,
                      (coordRange.end.x - coordRange.start.x) * _cellSize.width,
                      (coordRange.end.y - coordRange.start.y) * _cellSize.height);
}

- (NSRect)rectByGrowingRect:(NSRect)innerRect {
    NSSize frameSize = _frame.size;
    const NSInteger extraWidth = 8;
    const NSInteger extraHeight = 1;
    NSPoint minPoint = NSMakePoint(MAX(0, innerRect.origin.x - extraWidth * _cellSize.width),
                                   MAX(0, innerRect.origin.y - extraHeight * _cellSize.height));
    NSPoint maxPoint = NSMakePoint(MIN(frameSize.width, NSMaxX(innerRect) + extraWidth * _cellSize.width),
                                   MIN(frameSize.height, NSMaxY(innerRect) + extraHeight * _cellSize.height));
    NSRect outerRect = NSMakeRect(minPoint.x,
                                  minPoint.y,
                                  maxPoint.x - minPoint.x,
                                  maxPoint.y - minPoint.y);
    return outerRect;
}

- (NSRange)rangeOfColumnsFrom:(CGFloat)x ofWidth:(CGFloat)width {
    NSRange charRange;
    charRange.location = MAX(0, (x - [iTermPreferences sideMargins]) / _cellSize.width);
    charRange.length = ceil((x + width - [iTermPreferences sideMargins]) / _cellSize.width) - charRange.location;
    if (charRange.location + charRange.length > _gridSize.width) {
        charRange.length = _gridSize.width - charRange.location;
    }
    return charRange;
}

// Not inclusive of end.x or end.y. Range of coords clipped to addressable lines.
- (VT100GridCoordRange)drawableCoordRangeForRect:(NSRect)rect {
    VT100GridCoordRange range;
    NSRange charRange = [self rangeOfColumnsFrom:rect.origin.x ofWidth:rect.size.width];
    range.start.x = charRange.location;
    range.end.x = charRange.location + charRange.length;

    // Where to start drawing?
    int lineStart = rect.origin.y / _cellSize.height;
    int lineEnd = ceil((rect.origin.y + rect.size.height) / _cellSize.height);

    // Ensure valid line ranges
    range.start.y = MAX(0, lineStart);
    range.end.y = MIN(lineEnd, [self drawableLineLimit]);

    return range;
}

#pragma mark - Text Utilities

- (BOOL)hasMarkedText {
    return _inputMethodMarkedRange.length > 0;
}

- (const screen_char_t *)lineAtIndex:(int)line isFirst:(BOOL *)isFirstPtr {
    if (_offscreenCommandLine && line == [self rangeOfVisibleRows].location) {
        if (isFirstPtr) {
            *isFirstPtr = YES;
        }
        return _offscreenCommandLine.characters.line;
    }
    if (isFirstPtr) {
        *isFirstPtr = NO;
    }
    ScreenCharArray *marked = [_markedTextLayout lineOnRow:line];
    if (marked) {
        return marked.line;
    }
    return [self.delegate drawingHelperLineAtIndex:line];
}

// A row with marked text on it has its own metadata, external attributes, and bidi info. Rows
// past the data source's last line exist only while marked text spills onto them.
- (iTermImmutableMetadata)metadataOnLine:(int)line {
    ScreenCharArray *marked = [_markedTextLayout lineOnRow:line];
    if (marked) {
        return marked.metadata;
    }
    if (line >= _numberOfLines) {
        return iTermImmutableMetadataDefault();
    }
    return [self.delegate drawingHelperMetadataOnLine:line];
}

- (iTermBidiDisplayInfo *)bidiInfoForLine:(int)line {
    ScreenCharArray *marked = [_markedTextLayout lineOnRow:line];
    if (marked) {
        return marked.bidiInfo;
    }
    return [self.delegate drawingHelperBidiInfoForLine:line];
}

- (id<iTermExternalAttributeIndexReading>)externalAttributesOnLine:(int)line {
    ScreenCharArray *marked = [_markedTextLayout lineOnRow:line];
    if (marked) {
        return marked.eaIndex;
    }
    return [self.delegate drawingHelperExternalAttributesOnLine:line];
}

#pragma mark - Marked Text

// How many lines can be drawn: the data source's, plus any rows below them that marked text
// spills onto.
- (int)drawableLineLimit {
    return MAX(_numberOfLines, _markedTextLayout.lastRow + 1);
}

// Writes the marked text into copies of the rows it covers, for this draw, as the GPU renderer
// does. Then it's drawn like committed text: shaped and laid out with the text around it.
- (void)prepareMarkedText {
    [self clearMarkedText];
    if (![self hasMarkedText]) {
        return;
    }
    const int width = _gridSize.width;
    const int cursorLine = _cursorCoord.y + _numberOfLines - _gridSize.height;
    const int numberOfLines = _numberOfLines;
    id<iTermTextDrawingHelperDelegate> delegate = self.delegate;
    _markedTextLayout =
        [[iTermMarkedTextLayout alloc] initWithString:_markedText.string
                                     selectedLocation:(int)_inputMethodSelectedRange.location
                                                start:VT100GridCoordMake(_cursorCoord.x, cursorLine)
                                            gridWidth:width
                               ambiguousIsDoubleWidth:_ambiguousIsDoubleWidth
                                        normalization:_normalization
                                       unicodeVersion:self.unicodeVersion
                                  softAlternateScreen:self.softAlternateScreenMode
                                             baseLine:^ScreenCharArray *(int y) {
        if (y < 0 || y >= numberOfLines) {
            return nil;
        }
        // The data source's rows are valid through the continuation cell at [width]. The layout
        // copies this before the call returns.
        const screen_char_t *line = [delegate drawingHelperLineAtIndex:y];
        const iTermImmutableMetadata metadata = [delegate drawingHelperMetadataOnLine:y];
        iTermBidiDisplayInfo *bidiInfo = metadata.rtlFound ? [delegate drawingHelperBidiInfoForLine:y] : nil;
        MutableScreenCharArray *base = [[MutableScreenCharArray alloc] initWithLine:line
                                                                             length:width
                                                                           metadata:metadata
                                                                       continuation:line[width]
                                                                           bidiInfo:bidiInfo];
        [base setExternalAttributesIndex:[[delegate drawingHelperExternalAttributesOnLine:y] mutableCopyWithZone:nil]];
        return base;
    }];
}

- (void)clearMarkedText {
    _markedTextLayout = nil;
}

// The offscreen command line's buffer holds exactly its own length, which can be shorter than the
// grid, so code that reads a whole row uses this instead, as the Metal renderer does.
- (ScreenCharArray *)offscreenCommandLinePaddedToGridWidth {
    return [_offscreenCommandLine.characters paddedToAtLeastLength:_gridSize.width];
}

// Like -lineAtIndex:isFirst:, but always at least the grid's width, so the caller may read any
// column. When the row is the offscreen command line, the padded copy is stored in *storage, which
// the caller must keep alive (NS_VALID_UNTIL_END_OF_SCOPE) while it uses the result.
- (const screen_char_t *)fullWidthLineAtIndex:(int)line
                                      storage:(ScreenCharArray * __strong *)storage {
    BOOL isFirst = NO;
    const screen_char_t *result = [self lineAtIndex:line isFirst:&isFirst];
    if (isFirst) {
        *storage = [self offscreenCommandLinePaddedToGridWidth];
        result = (*storage).line;
    }
    return result;
}

#pragma mark - Background Utilities

- (NSColor *)defaultBackgroundColor {
    NSColor *aColor = [_delegate drawingHelperColorForCode:ALTSEM_DEFAULT
                                                     green:0
                                                      blue:0
                                                 colorMode:ColorModeAlternate
                                                      bold:NO
                                                     faint:NO
                                              isBackground:YES];
    aColor = [_colorMap processedBackgroundColorForBackgroundColor:aColor];
    aColor = [aColor colorWithAlphaComponent:_transparencyAlpha];
    return aColor;
}

- (NSColor *)defaultTextColor {
    return [_colorMap processedTextColorForTextColor:[_colorMap colorForKey:kColorMapForeground]
                                 overBackgroundColor:[self defaultBackgroundColor]
                              disableMinimumContrast:NO];
}

- (NSColor *)blockHoverColor {
    return [self.delegate drawingHelperColorForCode:1  // red, equivalent to SGR 31
                                              green:0
                                               blue:0
                                          colorMode:ColorModeNormal
                                               bold:NO
                                              faint:NO
                                       isBackground:NO];
}

- (NSColor *)selectionColorForCurrentFocus {
    if (_isFrontTextView) {
        return [_colorMap processedBackgroundColorForBackgroundColor:[_colorMap colorForKey:kColorMapSelection]];
    } else {
        return _unfocusedSelectionColor;
    }
}

#pragma mark - Other Utility Methods

// The single definition of "ASCII ligatures available": the profile enabled
// them and the default (ASCII) font actually supports them. Both the onscreen
// path (updateCachedMetrics) and the offscreen path
// (configureForOffscreenRenderingWithFrame:visibleRect:) call this so they can
// never drift apart and reintroduce an offscreen/onscreen ligature mismatch.
- (BOOL)computeAsciiLigaturesAvailable {
    BOOL ignore1 = NO, ignore2 = NO;
    UTF32Char ignore3;
    PTYFontInfo *fontInfo = [_delegate drawingHelperFontForChar:'a'
                                                      isComplex:NO
                                                     renderBold:&ignore1
                                                   renderItalic:&ignore2
                                                       remapped:&ignore3];
    return (fontInfo.ligatureLevel > 0 || fontInfo.hasDefaultLigatures) && _asciiLigatures;
}

- (void)updateCachedMetrics {
    _offscreen = NO;
    _frame = _delegate.frame;
    _visibleRectExcludingTopMargin = [_delegate textDrawingHelperVisibleRectExcludingTopMargin];
    _visibleRectIncludingTopMargin = [_delegate textDrawingHelperVisibleRectIncludingTopMargin];
    _scrollViewContentSize = _delegate.enclosingScrollView.contentSize;
    _scrollViewDocumentVisibleRect = _visibleRectExcludingTopMargin;
    _preferSpeedToFullLigatureSupport = [iTermAdvancedSettingsModel preferSpeedToFullLigatureSupport];
    _lowFiCombiningMarks = [iTermAdvancedSettingsModel lowFiCombiningMarks];
    _asciiLigaturesAvailable = [self computeAsciiLigaturesAvailable];
}

- (void)configureForOffscreenRenderingWithFrame:(NSRect)frame
                                    visibleRect:(NSRect)visibleRect {
    [self configureForOffscreenRenderingWithFrame:frame
                                      visibleRect:visibleRect
                                     boundingRect:visibleRect];
}

- (void)configureForOffscreenRenderingWithFrame:(NSRect)frame
                                    visibleRect:(NSRect)visibleRect
                                   boundingRect:(NSRect)boundingRect {
    _offscreen = YES;
    _frame = frame;
    _visibleRectExcludingTopMargin = visibleRect;
    _visibleRectIncludingTopMargin = boundingRect;
    // Add margins to content size so rangeOfVisibleRows calculates correctly
    // (it subtracts topBottomMargins * 2 from content height). Size from
    // visibleRect rather than frame so padded offscreen renders still count
    // only the requested rows.
    const CGFloat margins = [iTermPreferences topBottomMargins] * 2;
    _scrollViewContentSize = NSMakeSize(visibleRect.size.width, visibleRect.size.height + margins);
    _scrollViewDocumentVisibleRect = visibleRect;
    _offscreenBoundingRect = boundingRect;
    _preferSpeedToFullLigatureSupport = [iTermAdvancedSettingsModel preferSpeedToFullLigatureSupport];
    _lowFiCombiningMarks = [iTermAdvancedSettingsModel lowFiCombiningMarks];

    // Compute ASCII ligature availability exactly as the onscreen path does.
    // Hardcoding NO here made screenshots (and streamed frames) drop ASCII
    // ligatures that the profile enabled and the font supports, because
    // _asciiLigaturesAvailable gates whether ASCII runs take the CoreText
    // (ligated) path or the glyph-by-glyph fast path.
    _asciiLigaturesAvailable = [self computeAsciiLigaturesAvailable];

    // This is called after newDrawingHelperForOffscreenRendering builds the
    // helper, so finish setup here (mirroring the onscreen sequence of
    // updateCachedMetrics followed by didFinishSetup) to propagate the freshly
    // computed _asciiLigaturesAvailable and zippy state into the attributed
    // string builder.
    [self didFinishSetup];
}

- (void)startTiming {
    iTermPreciseTimerStatsMeasureAndRecordTimer(&_stats[TIMER_BETWEEN_CALLS_TO_DRAW_RECT]);
    iTermPreciseTimerStatsStartTimer(&_stats[TIMER_TOTAL_DRAW_RECT]);
}

- (void)stopTiming {
    iTermPreciseTimerStatsMeasureAndRecordTimer(&_stats[TIMER_STAT_CONSTRUCTION]);
    iTermPreciseTimerStatsMeasureAndRecordTimer(&_stats[TIMER_STAT_DRAW]);

    iTermPreciseTimerStatsRecordTimer(&_stats[TIMER_CONSTRUCT_BACKGROUND_RUNS]);
    iTermPreciseTimerStatsRecordTimer(&_stats[TIMER_DRAW_BACKGROUND]);
    iTermPreciseTimerStatsRecordTimer(&_stats[TIMER_STAT_BUILD_MUTABLE_ATTRIBUTED_STRING]);
    iTermPreciseTimerStatsRecordTimer(&_stats[TIMER_ATTRS_FOR_CHAR]);
    iTermPreciseTimerStatsRecordTimer(&_stats[TIMER_SHOULD_SEGMENT]);
    iTermPreciseTimerStatsRecordTimer(&_stats[TIMER_ADVANCES]);
    iTermPreciseTimerStatsRecordTimer(&_stats[TIMER_UPDATE_BUILDER]);
    iTermPreciseTimerStatsRecordTimer(&_stats[TIMER_COMBINE_ATTRIBUTES]);

    iTermPreciseTimerStatsMeasureAndRecordTimer(&_stats[TIMER_TOTAL_DRAW_RECT]);
    iTermPreciseTimerStatsStartTimer(&_stats[TIMER_BETWEEN_CALLS_TO_DRAW_RECT]);
}

#pragma mark - iTermCursorDelegate

- (iTermCursorNeighbors)cursorNeighbors {
    // Only the rows shown are read: while the view is scrolled back, the screen rows below the
    // view are not around the cursor on screen. The visible rows are counted as the GPU
    // renderer counts them, from the first visible row for the height of the grid.
    const int firstVisibleScreenRow = (int)[self rangeOfVisibleRows].location - _numberOfScrollbackLines;
    const int numberOfVisibleRows = _gridSize.height;
    // On a line with right-to-left text the cursor is drawn at another column than its cell is
    // stored at, and its neighbors are the cells drawn around it.
    const int visualColumn = [self coordinateByTransformingScreenCoordinateForRTL:_cursorCoord].x;
    // Keeps padded offscreen command lines alive while the returned pointers are read.
    NSMutableArray<ScreenCharArray *> *storage = [NSMutableArray array];
    return [iTermSmartCursorColor neighborsForCursorAtCoord:_cursorCoord
                                               visualColumn:visualColumn
                                                   gridSize:_gridSize
                                                   darkMode:_colorMap.backgroundIsDark
                                                 lineSource:^const screen_char_t *(int y) {
        if (y < firstVisibleScreenRow || y >= firstVisibleScreenRow + numberOfVisibleRows) {
            return nil;
        }
        ScreenCharArray *padded = nil;
        const screen_char_t *line = [self fullWidthLineAtIndex:y + self->_numberOfScrollbackLines
                                                       storage:&padded];
        if (padded) {
            [storage addObject:padded];
        }
        return line;
    }
                                   externalAttributesSource:^id<iTermExternalAttributeIndexReading>(int y) {
        const int line = [self sourceLineOfScreenRow:y];
        return line >= 0 ? [self externalAttributesOnLine:line] : nil;
    }
                                             bidiInfoSource:^iTermBidiDisplayInfo *(int y) {
        const int line = [self sourceLineOfScreenRow:y];
        return line >= 0 ? [self bidiInfoForLine:line] : nil;
    }];
}

// The line whose external attributes and bidi information go with the cells shown in screen row
// `y`. The first visible row can show the offscreen command line, which was copied from another
// line.
- (int)sourceLineOfScreenRow:(int)y {
    const int line = y + _numberOfScrollbackLines;
    if (_offscreenCommandLine && line == [self rangeOfVisibleRows].location) {
        return (int)(_offscreenCommandLine.absoluteLineNumber - _totalScrollbackOverflow);
    }
    return line;
}

// When a kitty image is at the cursor, or the cell is a Unicode placeholder showing an image, a
// fading block cursor must leave that image drawn once, at full opacity, over the cell's
// background mixed toward the cursor's color, with the character over it as the GPU renderer
// draws it: opaque, in a color between its displayed color and the cursor's text color, both by
// the fade alpha. This renderer draws the whole cursor at the fade
// alpha, so then the fill is redone here with the copy operation in the mixed color (the cursor
// then applies its HDR boost again, at the fade alpha, as the GPU renderer scales its HDR white).
- (BOOL)cursorRefillRect:(NSRect)rect
               fillColor:(NSColor *)fillColor
           virtualOffset:(CGFloat)virtualOffset {
    _cursorFadeRedone = (_cursorFadeAlpha < 1.0 &&
                         _positionedKittyImageDraws.count > 0 &&
                         ([self kittyImageDrawsInLayer:iTermKittyImageLayerUnderText intersectingRect:rect] ||
                          [self kittyImageDrawsInLayer:iTermKittyImageLayerOverText intersectingRect:rect] ||
                          [self cellIsKittyPlaceholderAt:_cursorCoord]));
    if (!_cursorFadeRedone) {
        return NO;
    }
    [NSGraphicsContext saveGraphicsState];
    iTermSetFullOpacityInCurrentContext();
    [[iTermKittyCursorLayering colorByDrawingColor:fillColor
                                         withAlpha:_cursorFadeAlpha
                                         overColor:_cursorCellBackgroundColor ?: [NSColor clearColor]] set];
    // The copy operation keeps the mixed color's alpha, as for any cell in a transparent window.
    iTermRectFillUsingOperation(rect, NSCompositingOperationCopy, virtualOffset);
    [NSGraphicsContext restoreGraphicsState];
    return YES;
}

// kitty draws a block cursor as its cell's background color, so the images with z from
// INT32_MIN / 2 to -1, drawn between the backgrounds and the text, cover it. Images with z
// below INT32_MIN / 2 are under the cells' backgrounds and stay under the cursor. After a refill
// for a fading cursor (see -cursorRefillRect:...), the character is drawn opaque in the colors it
// is displayed with; the cursor then draws its character at the fade alpha over that copy, and
// the two mix to the GPU renderer's color.
- (void)cursorDrawContentBetweenFillAndCharacterAt:(VT100GridCoord)coord
                                       doubleWidth:(BOOL)doubleWidth
                                            inRect:(NSRect)rect
                                         fillColor:(NSColor *)fillColor
                                     virtualOffset:(CGFloat)virtualOffset {
    NSArray<iTermKittyImageDraw *> *draws =
        [self kittyImageDrawsInLayer:[iTermKittyCursorLayering lowestLayerOverPart:iTermKittyCursorPartFilledBox]
                    intersectingRect:rect];
    if (draws) {
        [self drawKittyImageDraws:draws inRect:rect virtualOffset:virtualOffset];
    }
    if (_kittyPlaceholderDrawIndex) {
        // The images of Unicode placeholder cells are under the text too. Those in the columns
        // the cursor covers are drawn again, at full opacity, inside the cursor.
        [NSGraphicsContext saveGraphicsState];
        iTermSetFullOpacityInCurrentContext();
        iTermRectClip(rect, virtualOffset);
        const CGFloat left = [iTermPreferences sideMargins];
        const int firstColumn = MAX(0, (int)floor((NSMinX(rect) - left) / _cellSize.width));
        const int endColumn = MAX(firstColumn, (int)ceil((NSMaxX(rect) - left) / _cellSize.width));
        const int row = coord.y + _numberOfScrollbackLines;
        [self drawKittyPlaceholderImagesOnLine:row
                                             y:row * _cellSize.height
                                       columns:NSMakeRange(firstColumn, endColumn - firstColumn)
                                 virtualOffset:virtualOffset];
        [NSGraphicsContext restoreGraphicsState];
    }
    if (_cursorFadeRedone) {
        [NSGraphicsContext saveGraphicsState];
        iTermSetFullOpacityInCurrentContext();
        [self drawCharacterInItsDisplayedColorsAt:coord doubleWidth:doubleWidth virtualOffset:virtualOffset];
        [NSGraphicsContext restoreGraphicsState];
        _cursorCharacterOverOpaqueText = YES;
    }
}

// kitty draws the images with z of 0 or more after all of the cells, cursor included.
- (void)cursorDrawContentOverCursorInRect:(NSRect)rect
                            virtualOffset:(CGFloat)virtualOffset {
    NSArray<iTermKittyImageDraw *> *draws = [self kittyImageDrawsInLayer:iTermKittyImageLayerOverText
                                                        intersectingRect:rect];
    if (draws) {
        [self drawKittyImageDraws:draws inRect:rect virtualOffset:virtualOffset];
    }
}

// Draws the character at `coord` as the text pass displays it: its own colors, the selection's
// text color when it is selected, find matches and minimum contrast against its cell's
// background.
- (void)drawCharacterInItsDisplayedColorsAt:(VT100GridCoord)coord
                                doubleWidth:(BOOL)doubleWidth
                              virtualOffset:(CGFloat)virtualOffset {
    const int row = coord.y + _numberOfScrollbackLines;
    NSIndexSet *selectedIndexes = [_selection selectedIndexesIncludingTabFillersInAbsoluteLine:row + _totalScrollbackOverflow] ?: [NSIndexSet indexSet];
    // Selection indexes are logical columns, like the cursor's own coordinate.
    [self drawCharacterAt:coord
              doubleWidth:doubleWidth
            overrideColor:nil
          backgroundColor:_cursorCellUnprocessedBackgroundColor
 processedBackgroundColor:_cursorCellProcessedBackgroundColorForText
               bgselected:[selectedIndexes containsIndex:_cursorCoord.x]
          selectedIndexes:selectedIndexes
                  matches:[_delegate drawingHelperMatchesOnLine:row]
              cursorStyle:NO
            virtualOffset:virtualOffset];
}

- (void)cursorDrawCharacterAt:(VT100GridCoord)coord
                  doubleWidth:(BOOL)doubleWidth
                overrideColor:(NSColor *)overrideColor
                      context:(CGContextRef)ctx
              backgroundColor:(NSColor *)backgroundColor
                virtualOffset:(CGFloat)virtualOffset {
    if ([self cursorCharacterFadesInPlace]) {
        [self drawFadingCursorCharacterAt:coord
                              doubleWidth:doubleWidth
                          cursorTextColor:overrideColor
                                fillColor:backgroundColor
                            virtualOffset:virtualOffset];
        return;
    }
    [self drawCharacterAt:coord
              doubleWidth:doubleWidth
            overrideColor:overrideColor
          backgroundColor:backgroundColor
 processedBackgroundColor:backgroundColor
               bgselected:NO
          selectedIndexes:nil
                  matches:nil
              cursorStyle:YES
            virtualOffset:virtualOffset];
}

// Whether the character on the block cursor being drawn is the one the text pass left out of
// its cell for a fade (see -prepareCursorForFrame), which the cursor then draws once.
- (BOOL)cursorCharacterFadesInPlace {
    return _cursorCellLeftOutForFade && _cursorFadeAlpha < 1.0 && !_cursorCharacterOverOpaqueText;
}

// While a block cursor fades with Smooth Blink, the GPU renderer draws the character in its cell
// once, in a color between the character's displayed color and the cursor's text color by the
// fade alpha, over the cell's background mixed toward the cursor's color. The text pass left
// the cell out, and the fill is drawn at the fade alpha, so here the character is drawn once,
// at full opacity, in that color, as the character on a cursor that does not fade is drawn.
// At alpha 1 that is the character on a steady cursor, and as the alpha nears 0 it becomes the
// character as the text pass draws it, against the same background.
- (void)drawFadingCursorCharacterAt:(VT100GridCoord)coord
                        doubleWidth:(BOOL)doubleWidth
                    cursorTextColor:(NSColor *)cursorTextColor
                          fillColor:(NSColor *)fillColor
                      virtualOffset:(CGFloat)virtualOffset {
    NSColor *displayedColor = [self displayedTextColorOfCursorCell] ?: cursorTextColor;
    // Thin strokes are decided against what is under the glyph: the cell's background mixed
    // toward the fill by the fade alpha. At alpha 1 that is what the character on a cursor that
    // does not fade is decided against (the fill, or nothing for a smart cursor, which counts as
    // black), and near alpha 0 the cell's background, as in the text pass. The HDR text gain is
    // decided against the cell's own background instead (see
    // -hdrTextGainForFadingCursorCharacterWithTextGain:).
    NSColor *fill = fillColor ?: [NSColor colorWithSRGBRed:0 green:0 blue:0 alpha:1];
    NSColor *under = (_cursorCellProcessedBackgroundColorForText ?
                      iTermColorMovedTowardColor(_cursorCellProcessedBackgroundColorForText, fill, _cursorFadeAlpha) :
                      fill);
    [NSGraphicsContext saveGraphicsState];
    iTermSetFullOpacityInCurrentContext();
    [self drawCharacterAt:coord
              doubleWidth:doubleWidth
            overrideColor:iTermColorMovedTowardColor(displayedColor, cursorTextColor, _cursorFadeAlpha)
          backgroundColor:under
 processedBackgroundColor:under
               bgselected:NO
          selectedIndexes:nil
                  matches:nil
              cursorStyle:YES
            virtualOffset:virtualOffset];
    [NSGraphicsContext restoreGraphicsState];
}

// The color the text pass draws the character at the cursor in: its own color, or the
// selection's or a find match's text color, processed for minimum contrast, faint text and
// dimming against its cell's background, as the attributed string builder chooses it. Nil when
// the builder gives the cell no text color.
- (NSColor *)displayedTextColorOfCursorCell {
    int x = _leftOutCursorCellLogicalColumn;
    if (x < 0 || x >= _gridSize.width) {
        return nil;
    }
    const int row = _cursorCoord.y + _numberOfScrollbackLines;
    BOOL isFirst = NO;
    const screen_char_t *line = [self lineAtIndex:row isFirst:&isFirst];
    // The offscreen command line's buffer holds exactly its own length, which can be shorter than
    // the grid, so it is padded to cover every cell read here: the cursor's cell and the one after
    // it, which the builder reads.
    NS_VALID_UNTIL_END_OF_SCOPE ScreenCharArray *padded = nil;
    if (isFirst) {
        padded = [_offscreenCommandLine.characters paddedToAtLeastLength:_gridSize.width + 1];
        line = padded.line;
    }
    if (x > 0 && ScreenCharIsDWC_RIGHT(line[x])) {
        x -= 1;
    }
    NSColor *color = [self textColorFromBuilderForCell:x inLine:line row:row];
    if (color) {
        return color;
    }
    // The attributed string builder gives no text color to an empty cell or to a plain space,
    // because it draws nothing there, nor to a concealed letter or a blinking one in the phase
    // where it is hidden. The part of a neighbor's glyph that reaches into such a cell is still
    // drawn in its text color, as the GPU renderer draws it, so ask for the color of a visible
    // ordinary letter with the cell's other attributes in its place.
    const int copiedCells = x + 2;
    screen_char_t lineWithLetter[copiedCells];
    memcpy(lineWithLetter, line, sizeof(screen_char_t) * copiedCells);
    lineWithLetter[x].code = 'x';
    lineWithLetter[x].complexChar = NO;
    lineWithLetter[x].invisible = NO;
    lineWithLetter[x].blink = NO;
    return [self textColorFromBuilderForCell:x inLine:lineWithLetter row:row];
}

// The text color the attributed string builder gives the cell at `x` of `line`, which is the line
// at `row`, or nil when it gives the cell none. It reads the cells up to the one after `x`.
- (NSColor *)textColorFromBuilderForCell:(int)x
                                  inLine:(const screen_char_t *)line
                                     row:(int)row {
    const long long absoluteRow = row + _totalScrollbackOverflow;
    iTermImmutableMetadata metadata = [self metadataOnLine:row];
    // Selection indexes are logical columns, like the column of the character shown.
    NSIndexSet *selectedIndexes = _selection.hasSelection ? [_selection selectedIndexesIncludingTabFillersInAbsoluteLine:absoluteRow] : nil;
    CTVector(CGFloat) positions;
    CTVectorCreate(&positions, 2);
    NSArray<id<iTermAttributedString>> *strings =
        [_attributedStringBuilder attributedStringsForLine:line
                                                  bidiInfo:nil
                                        externalAttributes:iTermImmutableMetadataGetExternalAttributesIndex(metadata)
                                                     range:NSMakeRange(x, 1)
                                           hasSelectedText:[selectedIndexes containsIndex:x]
                                           selectedIndexes:selectedIndexes
                                           backgroundColor:_cursorCellUnprocessedBackgroundColor
                                            forceTextColor:nil
                                                  colorRun:nil
                                               findMatches:[_delegate drawingHelperMatchesOnLine:row]
                                           underlinedRange:[self underlinedRangeOnLine:absoluteRow]
                                                 positions:&positions];
    CTVectorDestroy(&positions);
    id<iTermAttributedString> string = strings.firstObject;
    NSDictionary *attributes = nil;
    if ([string isKindOfClass:[NSAttributedString class]]) {
        NSAttributedString *attributedString = (NSAttributedString *)string;
        attributes = attributedString.length > 0 ? [attributedString attributesAtIndex:0 effectiveRange:nil] : nil;
    } else if ([string isKindOfClass:[iTermCheapAttributedString class]]) {
        attributes = ((iTermCheapAttributedString *)string).attributes;
    }
    CGColorRef color = (__bridge CGColorRef)attributes[(__bridge NSString *)kCTForegroundColorAttributeName];
    return color ? [NSColor colorWithCGColor:color] : nil;
}

// Draws the character at `coord` clipped to its cell. With `cursorStyle` it is the character on
// a filled cursor: drawn in the cursor's text color, bold while an HDR cursor is brighter than
// white, and mixed with a copy drawn under it while the cursor fades over a kitty image. On a
// cursor that does not fade in place it is not HDR text; on a block cursor fading in place its
// HDR text gain grows as the cursor fades out (see
// -hdrTextGainForFadingCursorCharacterWithTextGain:), as in the GPU renderer.
- (void)drawCharacterAt:(VT100GridCoord)coord
            doubleWidth:(BOOL)doubleWidth
          overrideColor:(NSColor *)overrideColor
        backgroundColor:(NSColor *)backgroundColor
processedBackgroundColor:(NSColor *)processedBackgroundColor
             bgselected:(BOOL)bgselected
        selectedIndexes:(NSIndexSet *)selectedIndexes
                matches:(NSData *)matches
            cursorStyle:(BOOL)cursorStyle
          virtualOffset:(CGFloat)virtualOffset {
    NSGraphicsContext *context = [NSGraphicsContext currentContext];
    CGContextRef ctx = [context CGContext];
    [context saveGraphicsState];
    if (cursorStyle && _cursorCharacterOverOpaqueText) {
        // Some glyph paths draw with the context's compositing operation, which is copy here. A
        // copy of the character in its own colors is already drawn opaque under this one, so
        // source-over makes the two mix.
        context.compositingOperation = NSCompositingOperationSourceOver;
    }
    // The character on a filled cursor takes the cursor's text color. On a cursor that does not
    // fade in place it is not HDR text; on a block cursor fading in place its gain grows as the
    // cursor fades out (see -hdrTextGainForFadingCursorCharacterWithTextGain:), as in the GPU
    // renderer.
    const CGFloat savedHDRTextGain = _hdrTextGain;
    const BOOL savedGainDecided = _hdrTextGainDecidedForCursorCell;
    if (cursorStyle) {
        _hdrTextGain = ([self cursorCharacterFadesInPlace] ?
                        [self hdrTextGainForFadingCursorCharacterWithTextGain:savedHDRTextGain] :
                        1);
        _hdrTextGainDecidedForCursorCell = YES;
    }

    int row = coord.y + _numberOfScrollbackLines;
    int width = doubleWidth ? 2 : 1;
    VT100GridCoordRange coordRange = VT100GridCoordRangeMake(coord.x, row, coord.x + width, row + 1);

    // Everything below reads a full row, as -drawCharactersForDisplayLine: does.
    NS_VALID_UNTIL_END_OF_SCOPE ScreenCharArray *paddedOffscreenCommandLine = nil;
    const screen_char_t *line = [self fullWidthLineAtIndex:row
                                                   storage:&paddedOffscreenCommandLine];
    iTermImmutableMetadata metadata = [self metadataOnLine:row];
    iTermBidiDisplayInfo *bidiInfo = metadata.rtlFound ? [self bidiInfoForLine:row] : nil;
    id<iTermExternalAttributeIndexReading> eaIndex = iTermImmutableMetadataGetExternalAttributesIndex(metadata);
    // Laid out from the row as drawn, before the cursor cell is made bold, so the cursor's text is
    // where the rest of the row put it.
    iTermColumnGeometry *columnGeometry = [self columnGeometryForCursorLine:line
                                                                   bidiInfo:bidiInfo
                                                                   metadata:metadata];
    NSRect innerRect = [self rectForCoordRange:coordRange];
    if (columnGeometry) {
        // Clip to the cursor's fill, which follows the row's geometry.
        iTermNaturalWidthCursorBox *box = [[iTermNaturalWidthCursorBox alloc] initWithGeometry:columnGeometry
                                                                                       column:coord.x
                                                                                        count:width
                                                                                         line:line
                                                                                        width:_gridSize.width];
        innerRect = [self cursorRect:innerRect inBox:box];
    }
    iTermRectClip(innerRect, virtualOffset);

    // While an HDR cursor is brighter than white, draw the character bold so it stays legible
    // over the bright block (see -reallyDrawCursor:...). Copy the line and set the bold bit on the
    // cursor cell (and its double-width partner) rather than mutating in place:
    // `line` points into the data source's buffer (or, for the offscreen command
    // line, a padded ScreenCharArray) that other code may read, so an in-place
    // set/restore is not safe. This is an O(width) copy per frame while an HDR box
    // cursor is visible, which is acceptable for one cursor row.
    screen_char_t *boldLine = NULL;
    // `coord` is where the cursor is displayed. The line is stored in logical order, so the
    // cursor's own cell is at its logical column, which differs on a line with right-to-left text.
    const int boldColumn = _cursorCoord.x;
    if (cursorStyle && _drawBoldCursorCharacter && boldColumn >= 0 && boldColumn < _gridSize.width) {
        // A normal grid line is exactly _gridSize.width wide and its backing
        // ScreenCharArray is valid through the continuation cell at
        // [_gridSize.width], so copying width + 1 is safe. The offscreen command
        // line (the only isFirst case) is different: it was padded above to at
        // least the grid width but may have no continuation cell, so clamp to the
        // padded length to avoid reading past the buffer.
        size_t count = (size_t)_gridSize.width + 1;
        if (paddedOffscreenCommandLine) {
            count = MIN(count, (size_t)paddedOffscreenCommandLine.length);
        }
        // Bolding an empty cell or a plain space changes nothing, so the copy is skipped then.
        if ((size_t)boldColumn < count &&
            ScreenCharBoldCanChangeDrawing(line[boldColumn], eaIndex[boldColumn].url != nil)) {
            boldLine = ScreenCharLineCopyWithBoldCursorCell(line, count, boldColumn, width == 2);
            line = boldLine;
        }
    }

    [self constructAndDrawRunsForLine:line
                             bidiInfo:bidiInfo
                   externalAttributes:eaIndex
                      sourceLineNumer:row
                    displayLineNumber:row
                              inRange:NSMakeRange(0, _gridSize.width)
                      startingAtPoint:NSMakePoint([iTermPreferences sideMargins], row * _cellSize.height)
                           bgselected:bgselected
                      selectedIndexes:selectedIndexes
                              bgColor:backgroundColor
             processedBackgroundColor:processedBackgroundColor
                             colorRun:nil
                              matches:matches
                       forceTextColor:overrideColor
                              context:ctx
                        virtualOffset:virtualOffset
                        lineAttribute:metadata.lineAttribute
                       columnGeometry:columnGeometry];

    if (boldLine) {
        free(boldLine);
    }
    _hdrTextGain = savedHDRTextGain;
    _hdrTextGainDecidedForCursorCell = savedGainDecided;
    [context restoreGraphicsState];
}

// The HDR text gain for the character on a block cursor fading in place. Whether it may be boosted
// is decided against the cell's own background, as -drawMultipartAttributedString:... decides
// it for the same character without a cursor (where a run with no background color counts as
// dark), so the decision does not change during the fade.
- (CGFloat)hdrTextGainForFadingCursorCharacterWithTextGain:(CGFloat)textGain {
    NSColor *background = [_cursorCellProcessedBackgroundColorForText colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
    // With no background color every component reads as 0, so the cell counts as black.
    const CGFloat components[3] = {
        background.redComponent,
        background.greenComponent,
        background.blueComponent
    };
    return [iTermHDRTextUnderFadingCursor gainForTextGain:textGain
                                                fadeAlpha:_cursorFadeAlpha
                                           cellBackground:components];
}

+ (BOOL)cursorUsesBackgroundColorForScreenChar:(screen_char_t)screenChar
                                wantBackground:(BOOL)wantBackgroundColor
                                  reverseVideo:(BOOL)reverseVideo {
    if (reverseVideo) {
        if (wantBackgroundColor &&
            screenChar.backgroundColorMode == ColorModeAlternate &&
            screenChar.backgroundColor == ALTSEM_DEFAULT) {
            return NO;
        } else if (!wantBackgroundColor &&
                   screenChar.foregroundColorMode == ColorModeAlternate &&
                   screenChar.foregroundColor == ALTSEM_DEFAULT) {
            return YES;
        }
    }

    return wantBackgroundColor;
}

- (NSColor *)cursorColorForCharacter:(screen_char_t)screenChar
                      wantBackground:(BOOL)wantBackgroundColor
                               muted:(BOOL)muted {
    BOOL isBackground = [iTermTextDrawingHelper cursorUsesBackgroundColorForScreenChar:screenChar
                                                                        wantBackground:wantBackgroundColor
                                                                          reverseVideo:_reverseVideo];
    NSColor *color;
    if (wantBackgroundColor) {
        color = [_delegate drawingHelperColorForCode:screenChar.backgroundColor
                                               green:screenChar.bgGreen
                                                blue:screenChar.bgBlue
                                           colorMode:screenChar.backgroundColorMode
                                                bold:screenChar.bold
                                               faint:screenChar.faint
                                        isBackground:isBackground];
    } else {
        color = [_delegate drawingHelperColorForCode:screenChar.foregroundColor
                                               green:screenChar.fgGreen
                                                blue:screenChar.fgBlue
                                           colorMode:screenChar.foregroundColorMode
                                                bold:screenChar.bold
                                               faint:screenChar.faint
                                        isBackground:isBackground];
    }
    if (muted) {
        color = [_colorMap colorByMutingColor:color];
    }
    return color;
}

- (NSColor *)cursorWhiteColor {
    NSColor *whiteColor = [NSColor colorWithCalibratedRed:1
                                                    green:1
                                                     blue:1
                                                    alpha:1];
    return [_colorMap colorByDimmingTextColor:whiteColor];
}

- (NSColor *)cursorBlackColor {
    NSColor *blackColor = [NSColor colorWithCalibratedRed:0
                                                    green:0
                                                     blue:0
                                                    alpha:1];
    return [_colorMap colorByDimmingTextColor:blackColor];
}

- (NSColor *)cursorColorByDimmingSmartColor:(NSColor *)color {
    return [_colorMap colorByDimmingTextColor:color];
}

#pragma mark - iTermAttributedStringBuilderDelegate

- (NSColor *)colorForCode:(int)theIndex
                    green:(int)green
                     blue:(int)blue
                colorMode:(ColorMode)theMode
                     bold:(BOOL)isBold
                    faint:(BOOL)isFaint
             isBackground:(BOOL)isBackground {
    return [self.delegate drawingHelperColorForCode:theIndex
                                              green:green
                                               blue:blue
                                          colorMode:theMode
                                               bold:isBold
                                              faint:isFaint
                                       isBackground:isBackground];
}

@end
