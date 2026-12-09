//
//  iTermMetalPerFrameState.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 11/19/18.
//

#import "iTermMetalPerFrameState.h"
#import "iTermCursor.h"
#import "iTermHDRText.h"
#import "iTermMalloc.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermAlphaBlendingHelper.h"
#import "iTermAttributedStringBuilder.h"
#import "iTermAttributedStringProxy.h"
#import "iTermBoxDrawingBezierCurveFactory.h"
#import "iTermCharacterSets.h"
#import "iTermCharacterSource.h"
#import "iTermColorMap.h"
#import "iTermController.h"
#import "iTermCoreTextLineRenderingHelper.h"
#import "iTermData.h"
#import "iTermExternalAttributeIndex.h"
#import "iTermImageInfo.h"
#import "iTermLRUDictionary.h"
#import "iTermRowOutputCache.h"
#import "iTermMarkRenderer.h"
#import "iTermMetalPerFrameStateConfiguration.h"
#import "iTermRowRenderInputs.h"
#import "iTermMetalPerFrameStateRow.h"
#import "iTermMutableAttributedStringBuilder.h"
#import "iTermPreferences.h"
#import "iTermSelection.h"
#import "iTermSmartCursorColor.h"
#import "iTermTextDrawingHelper.h"
#import "iTermTextRendererTransientState.h"
#import "iTermTuple.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSMutableData+iTerm.h"
#import "NSStringITerm.h"
#import "PTYFontInfo.h"
#import "PTYTextView.h"
#import "VT100Screen.h"
#import "VT100ScreenMark.h"

NS_ASSUME_NONNULL_BEGIN

extern void CGContextSetFontSmoothingStyle(CGContextRef, int);
extern int CGContextGetFontSmoothingStyle(CGContextRef);

// Helps provide fast, safe access to iTermGlyphKeyData.
typedef struct {
    iTermGlyphKeyData *data;
    iTermMetalGlyphKey *buffer;
    // Cached data.count
    NSInteger size;
} iTermCachedGlyphKeysBuffer;

static void iTermCachedGlyphKeysBufferInit(iTermCachedGlyphKeysBuffer *buf, iTermGlyphKeyData *data) {
    buf->data = data;
    buf->buffer = data.basePointer;
    buf->size = data.count;
}

NS_INLINE void iTermCachedGlyphKeysBufferEnsureSize(iTermCachedGlyphKeysBuffer *buf, int count) {
    if (buf->data.count <= count) {
        buf->data.count = (count + 1) * 2;
        buf->buffer = buf->data.basePointer;
        buf->size = buf->data.count;
    }
}

typedef struct {
    unsigned int isMatch : 1;
    unsigned int inUnderlinedRange : 1;  // This is the underline for semantic history
    unsigned int selected : 1;
    unsigned int foregroundColor : 8;
    unsigned int fgGreen : 8;
    unsigned int fgBlue  : 8;
    unsigned int bold : 1;
    unsigned int faint : 1;
    vector_float4 background;
    ColorMode mode : 2;
    unsigned int isBlock : 1;
} iTermTextColorKey;

typedef struct {
    int bgColor;
    int bgGreen;
    int bgBlue;
    ColorMode bgColorMode;
    BOOL selected;
    BOOL isMatch;
    BOOL image;
} iTermBackgroundColorKey;

static vector_float4 VectorForColor(NSColor * _Nullable colorInUnknownSpace, NSColorSpace *colorSpace) {
    NSColor *color = [colorInUnknownSpace colorUsingColorSpace:colorSpace];
    return (vector_float4) { color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent };
}

static NSColor *ColorForVector(vector_float4 v) {
    return [NSColor colorWithRed:v.x green:v.y blue:v.z alpha:v.w];
}

typedef struct {
    BOOL havePreviousCharacterAttributes;
    screen_char_t previousCharacterAttributes;
    vector_float4 lastUnprocessedColor;
    BOOL havePreviousForegroundColor;
    vector_float4 previousForegroundColor;
} iTermMetalPerFrameStateCaches;

@interface iTermMetalPerFrameState()<iTermAttributedStringBuilderDelegate> {
    iTermMetalPerFrameStateConfiguration *_configuration;

    // Cursor
    BOOL _cursorVisible;
    // The column of the cursor's own cell in the line as it is stored. On a line with
    // right-to-left text this differs from _cursorInfo.coord.x, the column where the cell is
    // displayed.
    int _cursorLogicalColumn;
    // Whether an HDR cursor drawn at this frame's Smooth Blink alpha is bright enough for its
    // character to be bold (see iTermHDRCursorBoldCharacter). The row builder also requires a
    // visible, filled box cursor on the row.
    BOOL _hdrCursorBrightEnoughForBold;
    BOOL _cursorBlinking;
    iTermMetalCursorInfo *_cursorInfo;
    NSTimeInterval _timeSinceCursorMoved;

    // HDR text: linear brightness multiplier for this frame's text (1 = off) and
    // the display's potential EDR headroom, which caps it.
    float _hdrTextGain;
    float _hdrTextHeadroom;

    // Geometry
    CGRect _documentVisibleRect;
    NSRect _adjustedDocumentVisibleRect;
    long long _totalScrollbackOverflow;
    VT100GridCoordRange _visibleRange;
    NSInteger _numberOfScrollbackLines;
    long long _firstVisibleAbsoluteLineNumber;
    long long _lastVisibleAbsoluteLineNumber;
    NSRect _containerRect;
    NSRect _relativeFrame;

    // Badge
    NSImage *_badgeImage;
    CGRect _badgeSourceRect;
    CGRect _badgeDestinationRect;

    // IME
    NSRange _inputMethodMarkedRange;
    iTermMetalIMEInfo *_imeInfo;

    NSMutableArray<iTermMetalPerFrameStateRow *> *_rows;
    NSMutableArray<iTermIndicatorDescriptor *> *_indicators;
    iTermImageWrapper *_backgroundImage;
    NSDictionary<NSNumber *, NSIndexSet *> *_rowToAnnotationRanges;  // Row on screen to characters with annotation underline on that row.
    NSArray<iTermHighlightedRow *> *_highlightedRows;
    NSTimeInterval _startTime;
    NSEdgeInsets _extraMargins;
    BOOL _haveOffscreenCommandLine;
    NSArray<iTermKittyImageDraw *> *_kittyImageDraws;
    iTermKittyPlaceholderDrawIndex *_kittyPlaceholderDrawIndex;

    VT100GridRange _linesToSuppressDrawing;
    CGFloat _pointsOnBottomToSuppressDrawing;
    iTermAttributedStringBuilder *_attributedStringBuilder;
}
@end

@implementation iTermMetalPerFrameState {
    CGContextRef _metalContext;
    // For DECDWL and DECDHL glyphs. NULL unless this frame has a double-width row.
    CGContextRef _metalContextDoubleWidth;
    // Nil unless the row-output cache is enabled. Persists across frames (owned by
    // the glue), so on a hit we can skip rebuilding an unchanged row.
    iTermRowOutputCache *_rowOutputCache;
    // Per-frame cache hit/miss tallies, logged in dealloc when debug logging is on.
    NSUInteger _rowCacheHits;
    NSUInteger _rowCacheMisses;
}

@dynamic timestampBaseline;

- (instancetype)initWithTextView:(PTYTextView *)textView
                          screen:(VT100Screen *)screen
                            glue:(id<iTermMetalPerFrameStateDelegate>)glue
                         context:(CGContextRef)context
         attributedStringBuilder:(iTermAttributedStringBuilder *)attributedStringBuilder
                  rowOutputCache:(nullable iTermRowOutputCache *)rowOutputCache {
    assert([NSThread isMainThread]);
    self = [super init];
    if (self) {
        if ([iTermAdvancedSettingsModel metalRowOutputCacheEnabled]) {
            _rowOutputCache = rowOutputCache;
        }
        _configuration = [[iTermMetalPerFrameStateConfiguration alloc] init];
        _rows = [NSMutableArray array];
        _startTime = [NSDate timeIntervalSinceReferenceDate];
        _metalContext = CGContextRetain(context);
        _attributedStringBuilder = attributedStringBuilder;
        [textView performBlockWithFlickerFixerGrid:^{
            [self loadAllWithTextView:textView screen:screen glue:glue];
        }];
        if ([self hasDoubleWidthRow]) {
            // The glue keeps the context across frames. Retain it because the glue may replace it
            // while this frame is still drawing.
            _metalContextDoubleWidth = CGContextRetain([glue metalPerFrameStateDoubleWidthContext]);
        }
    }
    return self;
}

- (BOOL)hasDoubleWidthRow {
    for (iTermMetalPerFrameStateRow *row in _rows) {
        if (iTermLineAttributeIsDoubleWidth(row->_screenCharLine.metadata.lineAttribute)) {
            return YES;
        }
    }
    return NO;
}

- (void)dealloc {
    if (_metalContext) {
        CGContextRelease(_metalContext);
    }
    if (_metalContextDoubleWidth) {
        CGContextRelease(_metalContextDoubleWidth);
    }
    if (_rowCacheHits + _rowCacheMisses > 0) {
        DLog(@"Row output cache: %@ hits, %@ misses (%d%% hit rate)",
             @(_rowCacheHits), @(_rowCacheMisses),
             (int)(100 * _rowCacheHits / (_rowCacheHits + _rowCacheMisses)));
    }
}

- (NSString *)statisticsString {
    return _attributedStringBuilder.statisticsString;
}

- (void)loadAllWithTextView:(PTYTextView *)textView
                     screen:(VT100Screen *)screen
                       glue:(id<iTermMetalPerFrameStateDelegate>)glue {
    iTermTextDrawingHelper *drawingHelper = textView.drawingHelper;

    [_configuration loadSettingsWithDrawingHelper:drawingHelper textView:textView glue:glue];

    [_attributedStringBuilder copySettingsFrom:drawingHelper.attributedStringBuilder
                                      colorMap:_configuration->_colorMap
                                      delegate:self];

    [self loadSettingsWithDrawingHelper:drawingHelper textView:textView];
    [self loadMetricsWithDrawingHelper:drawingHelper textView:textView screen:screen];
    [self loadLinesWithDrawingHelper:drawingHelper textView:textView screen:screen];
    [self loadBadgeWithDrawingHelper:drawingHelper textView:textView];
    [self loadBlinkingCursorWithTextView:textView glue:glue];

    // This must come BEFORE loadCursorInfo so that slideAnimationInProgress is set
    // before cursor visibility is determined.
    [textView smearCursorIfNeededWithDrawingHelper:drawingHelper];

    [self loadCursorInfoWithDrawingHelper:drawingHelper textView:textView];
    [self loadHDRTextWithDrawingHelper:drawingHelper textView:textView];
    [self loadBackgroundImageWithGlue:glue];
    [self loadMarkedTextWithDrawingHelper:drawingHelper];
    [self loadIndicatorsFromTextView:textView drawingHelper:drawingHelper];
    [self loadHighlightedRowsFromTextView:textView];
    [self loadAnnotationRangesFromTextView:textView];
    [self loadOffscreenCommandLine:textView screen:screen drawingHelper:drawingHelper];
    [self loadImagesFromTextView:textView];
}

- (void)loadImagesFromTextView:(PTYTextView *)textView {
    _kittyImageDraws = [textView.dataSource.kittyImageDraws copy];
    if (_kittyImageDraws.count) {
        _kittyPlaceholderDrawIndex = [[iTermKittyPlaceholderDrawIndex alloc] initWithDraws:_kittyImageDraws
                                                                         hiddenScreenLines:textView.dataSource.kittyPlaceholderLinesOfHiddenScreen];
    }
    DLog(@"loadImagesFromTextView: loaded %lu kitty image draws", (unsigned long)_kittyImageDraws.count);
    for (iTermKittyImageDraw *draw in _kittyImageDraws) {
        DLog(@"  draw: %@", draw);
    }
}

- (void)loadSettingsWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper
                             textView:(PTYTextView *)textView {
    _numberOfScrollbackLines = textView.dataSource.numberOfScrollbackLines;
    _cursorBlinking = textView.isCursorBlinking;
    _inputMethodMarkedRange = drawingHelper.inputMethodMarkedRange;
}

- (void)loadMetricsWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper
                            textView:(PTYTextView *)textView
                              screen:(VT100Screen *)screen {
    const long long totalScrollbackOverflow = [screen totalScrollbackOverflow];
    _documentVisibleRect = textView.textDrawingHelperVisibleRectExcludingTopMargin;
    _adjustedDocumentVisibleRect = textView.textDrawingHelperVisibleRectIncludingTopMargin;
    _totalScrollbackOverflow = totalScrollbackOverflow;

    _visibleRange = [drawingHelper coordRangeForRect:_documentVisibleRect];
    DLog(@"Visible range for document visible rect %@ is %@",
         NSStringFromRect(_documentVisibleRect), VT100GridCoordRangeDescription(_visibleRange));
    _visibleRange.start.x = MAX(0, _visibleRange.start.x);
    _visibleRange.start.y = MAX(0, _visibleRange.start.y);
    _visibleRange.end.x = _visibleRange.start.x + _configuration->_gridSize.width;
    _visibleRange.end.y = _visibleRange.start.y + _configuration->_gridSize.height;
    DLog(@"Safe visible range is %@", VT100GridCoordRangeDescription(_visibleRange));
    _firstVisibleAbsoluteLineNumber = _visibleRange.start.y + totalScrollbackOverflow;
    _lastVisibleAbsoluteLineNumber = _visibleRange.end.y + totalScrollbackOverflow;
    _relativeFrame = textView.delegate.textViewRelativeFrame;
    _containerRect = textView.delegate.textViewContainerRect;
    _extraMargins = textView.delegate.textViewExtraMargins;

    _linesToSuppressDrawing = drawingHelper.linesToSuppress;
    _linesToSuppressDrawing.location -= _visibleRange.start.y;
    _pointsOnBottomToSuppressDrawing = drawingHelper.pointsOnBottomToSuppressDrawing;
}

- (void)loadLinesWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper
                          textView:(PTYTextView *)textView
                            screen:(VT100Screen *)screen {
    iTermMetalPerFrameStateRowFactory *factory = [[iTermMetalPerFrameStateRowFactory alloc] initWithDrawingHelper:drawingHelper
                                                                                                         textView:textView
                                                                                                           screen:screen
                                                                                                    configuration:_configuration
                                                                                                            width:_configuration->_gridSize.width];
    for (int i = _visibleRange.start.y; i < _visibleRange.end.y; i++) {
        [_rows addObject:[factory newRowForLine:i]];
    }
}

- (void)loadBadgeWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper
                          textView:(PTYTextView *)textView {
    _badgeImage = drawingHelper.badgeImage;
    if (_badgeImage) {
        _badgeDestinationRect = [iTermTextDrawingHelper rectForBadgeImageOfSize:_badgeImage.size
                                                           destinationFrameSize:textView.frame.size
                                                                  sourceRectPtr:&_badgeSourceRect
                                                                        margins:NSEdgeInsetsMake(drawingHelper.badgeTopMargin,
                                                                                                 0,
                                                                                                 0,
                                                                                                 drawingHelper.badgeRightMargin)
                                                               panelReservation:drawingHelper.panelReservation
                                                                 verticalOffset:0];
    }
}

- (void)loadBlinkingCursorWithTextView:(PTYTextView *)textView
                                  glue:(id<iTermMetalPerFrameStateDelegate>)glue {
    VT100GridCoord cursorScreenCoord = VT100GridCoordMake(textView.dataSource.cursorX - 1,
                                                          textView.dataSource.cursorY - 1);
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (!VT100GridCoordEquals(cursorScreenCoord, glue.oldCursorScreenCoord)) {
        glue.lastTimeCursorMoved = now;
    }
    _timeSinceCursorMoved = now - glue.lastTimeCursorMoved;
    glue.oldCursorScreenCoord = cursorScreenCoord;
}

- (vector_float4)backgroundColorForCharacter:(screen_char_t)c
                                selected:(BOOL)selected
                               findMatch:(BOOL)findMatch {
    iTermBackgroundColorKey backgroundKey = {
        .bgColor = c.backgroundColor,
        .bgGreen = c.bgGreen,
        .bgBlue = c.bgBlue,
        .bgColorMode = c.backgroundColorMode,
        .selected = selected,
        .isMatch = findMatch,
        .image = c.image != 0 && c.virtualPlaceholder == 0,
    };
    BOOL isDefaultBackgroundColor = NO;
    const vector_float4 unprocessedBackgroundColor = [self unprocessedColorForBackgroundColorKey:&backgroundKey
                                                                   isDefault:&isDefaultBackgroundColor];
    return [_configuration->_colorMap fastProcessedBackgroundColorForBackgroundColor:unprocessedBackgroundColor];

}
- (CGFloat)potentialEDRHeadroomForTextView:(PTYTextView *)textView {
    return textView.window.screen.maximumPotentialExtendedDynamicRangeColorComponentValue;
}

- (CGFloat)cursorBlinkFadeAlphaWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper {
    return [drawingHelper cursorBlinkFadeAlphaForBlinking:[self cursorBlinkConditionActive]];
}

// Decide whether this frame's text is drawn as HDR. Only the focused pane (the
// active session in the key window, the same test the cursor uses to decide
// between a filled and a hollow box) is boosted, so switching tabs, panes, or
// apps moves the glow with focus.
- (void)loadHDRTextWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper
                            textView:(PTYTextView *)textView {
    const CGFloat potentialEDR = [self potentialEDRHeadroomForTextView:textView];
    const BOOL focused = (_configuration->_isInKeyWindow && _configuration->_textViewIsActiveSession);
    _hdrTextHeadroom = MAX(1.0, potentialEDR);
    _hdrTextGain = iTermHDRTextGain(drawingHelper.hdrTextBrightness,
                                    drawingHelper.hdrTextEnabled,
                                    focused,
                                    [drawingHelper defaultBackgroundColor],
                                    potentialEDR);
}

- (void)loadCursorInfoWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper
                               textView:(PTYTextView *)textView {
    const CGFloat potentialEDR = [self potentialEDRHeadroomForTextView:textView];
    _cursorVisible = drawingHelper.isCursorVisible;
    const int offset = _visibleRange.start.y - _numberOfScrollbackLines;
    _cursorInfo = [[iTermMetalCursorInfo alloc] init];
    _cursorInfo.fadeAlpha = 1.0;
    _cursorInfo.scale = _configuration->_scale;
    _cursorInfo.slideAnimationInProgress = textView.slideAnimationInProgress;
    // Decide the HDR-cursor treatment once, where the profile hint, headroom, and
    // background are all known, so the cursor renderer and the bold path agree.
    // Uses the default background (like the legacy renderer) as the dark test.
    _cursorInfo.useHDRWhite = [iTermCursor shouldUseHDRCursorOnBackground:[drawingHelper defaultBackgroundColor]
                                                          profileEnabled:drawingHelper.hdrCursorEnabled
                                                       potentialHeadroom:potentialEDR];
    _cursorInfo.hdrBrightness = drawingHelper.hdrCursorBrightness;
    _cursorInfo.password = drawingHelper.passwordInput;
    _cursorInfo.copyMode = drawingHelper.copyMode;
    const VT100GridCoord visualCopyModeCursorCoord = drawingHelper.visualCopyModeCursorCoord;
    _cursorInfo.copyModeCursorCoord = VT100GridCoordMake(visualCopyModeCursorCoord.x,
                                                         visualCopyModeCursorCoord.y - _visibleRange.start.y);
    _cursorInfo.copyModeCursorSelecting = drawingHelper.copyModeSelecting;
    _cursorInfo.copyModeCursorDoubleWidth = drawingHelper.copyMode && drawingHelper.copyModeCursorIsDoubleWidth;
    _cursorLogicalColumn = textView.dataSource.cursorX - 1;
    VT100GridCoord cursorCoord = [drawingHelper coordinateByTransformingScreenCoordinateForRTL:VT100GridCoordMake(_cursorLogicalColumn,
                                                                                                                  textView.dataSource.cursorY - 1)];
    cursorCoord.y -= offset;
    _cursorInfo.coord = cursorCoord;

    _cursorInfo.cursorShadow = drawingHelper.cursorShadow;

    const BOOL focused = ((_configuration->_isInKeyWindow && _configuration->_textViewIsActiveSession) || _configuration->_shouldDrawFilledInCursor);

    NSInteger lineWithCursor = textView.dataSource.cursorY - 1 + _numberOfScrollbackLines;
    // Get cursor animation pixel offset (for smooth slide animation)
    // Scale from points to pixels for Metal coordinate system
    const CGPoint pointOffset = [textView metalCursorAnimationPixelOffset];
    _cursorInfo.pixelOffset = CGPointMake(pointOffset.x * _configuration->_scale,
                                          pointOffset.y * _configuration->_scale);
    _cursorInfo.columnOffset = _configuration->_cellSize.width > 0 ? pointOffset.x / _configuration->_cellSize.width : 0;

    // For smooth blink the cursor is considered visible whenever it would be
    // drawn ignoring the blinked-out phase, and the blink is conveyed by
    // fadeAlpha. Once it has fully faded out we stop drawing it.
    const BOOL smoothBlink = drawingHelper.cursorSmoothBlink;
    CGFloat fadeAlpha = 1.0;
    BOOL cursorPassesBlinkGate;
    if (smoothBlink) {
        fadeAlpha = [self cursorBlinkFadeAlphaWithDrawingHelper:drawingHelper];
        cursorPassesBlinkGate = (fadeAlpha > 0.001) && [self shouldDrawCursorIgnoringBlink];
        if (drawingHelper.cursorBlinkFadeWantsRedraw) {
            // Keep the smooth-blink cycle going. Like the cursor slide animator
            // this runs independently of the update cadence. The delay is 0
            // mid-fade and the remaining dwell time while holding at an extreme.
            const NSTimeInterval delay = MAX(0, drawingHelper.cursorBlinkFadeTimeUntilNextFrame);
            __weak __typeof(textView) weakTextView = textView;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                weakTextView.drawingHelper.animated = YES;
                [weakTextView requestDelegateRedraw];
            });
        }
    } else {
        cursorPassesBlinkGate = [self shouldDrawCursor];
    }
    const BOOL cursorVisibleOutsideCopyMode = (cursorPassesBlinkGate &&
                                               (!drawingHelper.hideCursorWhenUnfocused || focused) &&
                                               _cursorVisible &&
                                               _visibleRange.start.y <= lineWithCursor &&
                                               lineWithCursor < _visibleRange.end.y);
    if ([iTermRegularCursorVisibility regularCursorIsVisible:cursorVisibleOutsideCopyMode
                                                  inCopyMode:drawingHelper.copyMode]) {

        _cursorInfo.cursorVisible = YES;
        _cursorInfo.fadeAlpha = fadeAlpha;
        // The cursor renderer draws the HDR white with this component value, from the same
        // brightness and potential headroom, at this fade alpha. The legacy renderer asks the
        // same question with the same inputs.
        if (_cursorInfo.useHDRWhite) {
            const CGFloat hdrComponentValue = [iTermCursor hdrCursorComponentValueForRequestedBrightness:_cursorInfo.hdrBrightness
                                                                                               headroom:potentialEDR];
            _hdrCursorBrightEnoughForBold = [iTermHDRCursorBoldCharacter isBoldForComponentValue:hdrComponentValue
                                                                                       fadeAlpha:fadeAlpha];
        }
        _cursorInfo.type = drawingHelper.cursorType;
        _cursorInfo.cursorColor = [self backgroundColorForCursor];
        // An unfocused box is drawn as a hollow frame by _frameCursorRenderer using
        // this cursorColor, and that frame must keep the profile color (the frame
        // renderer never forces white). Everywhere the block is actually filled and
        // forced white, the glyph's antialiasing background (also derived from
        // cursorColor) must be white too, or a saturated profile color fringes the
        // character. The box-frame exception rule is shared with the legacy path.
        if (_cursorInfo.useHDRWhite &&
            [iTermCursor hdrCursorForcesWhiteForType:_cursorInfo.type focused:focused]) {
            // Use an sRGB white, not +whiteColor: the latter is in the Generic Gray
            // colorspace, and the Metal driver reads -redComponent/-green/-blue off
            // this color, which raises NSColorRaiseWithColorSpaceError for a
            // non-RGB colorspace. The EDR boost comes from the useHDRCursor flag,
            // not from component values above 1, so a plain sRGB white is correct.
            _cursorInfo.cursorColor = [[NSColor whiteColor] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
        }
        {
            // The line is stored in logical order, so the cursor's own character is at its
            // logical column. The box is drawn at the visual column, _cursorInfo.coord.x.
            const int column = _cursorLogicalColumn;
            const screen_char_t *const line = _rows[_cursorInfo.coord.y]->_screenCharLine.line;
            const screen_char_t screenChar = (column >= 0 && column < _rows[_cursorInfo.coord.y]->_screenCharLine.length) ? line[column] : (screen_char_t){0};

            if (ScreenCharIsDWC_RIGHT(screenChar) || ScreenCharIsDWL_SPACER(screenChar)) {
                _cursorInfo.doubleWidth = NO;
            } else if (iTermLineAttributeIsDoubleWidth(_rows[_cursorInfo.coord.y]->_screenCharLine.metadata.lineAttribute)) {
                _cursorInfo.doubleWidth = YES;
            } else if (screenChar.code) {
                _cursorInfo.doubleWidth = (column < _configuration->_gridSize.width - 1) &&
                    ScreenCharIsDWC_RIGHT(line[column + 1]);
            } else {
                _cursorInfo.doubleWidth = NO;
            }
            iTermMetalPerFrameStateRow *row = _rows[_cursorInfo.coord.y];
            iTermExternalAttribute *ea = (screenChar.backgroundColorMode == ColorModeExternal) ? row->_eaIndex[column] : nil;
            const screen_char_t backgroundChar = iTermMetalCellWithResolvedBackground(screenChar,
                                                                                      ea,
                                                                                      _configuration->_colorMap.backgroundIsDark);
            _cursorInfo.backgroundColor = [self backgroundColorForCharacter:backgroundChar
                                                                   selected:[row->_selectedIndexSet containsIndex:column]
                                                                  findMatch:row->_matches && CheckFindMatchAtIndex(row->_matches, column)];
            if (_cursorInfo.type == CURSOR_BOX) {
                _cursorInfo.shouldDrawText = YES;
                iTermSmartCursorColor *smartCursorColor = nil;
                // When the HDR hint applies, iTermCursorRenderer force-overrides
                // the block to white, so smart cursor color must be suppressed
                // here: otherwise the glyph would be colored to contrast a
                // smart-picked background that is never drawn (e.g. light-on-white
                // and illegible). The legacy path does the same via
                // smart:(_useSmartCursorColor && !hdrCursor).
                if (drawingHelper.useSmartCursorColor && !_cursorInfo.useHDRWhite) {
                    smartCursorColor = [[iTermSmartCursorColor alloc] init];
                    smartCursorColor.delegate = self;
                }

                if (!focused) {
                    _cursorInfo.shouldDrawText = NO;
                    _cursorInfo.frameOnly = YES;
                } else if (smartCursorColor) {
                    _cursorInfo.textColor = [self fastCursorColorForCharacter:screenChar
                                                               wantBackground:YES
                                                                        muted:NO];
                    _cursorInfo.cursorColor = [smartCursorColor backgroundColorForCharacter:screenChar];
                    NSColor *regularTextColor = [NSColor colorWithRed:_cursorInfo.textColor.x
                                                                green:_cursorInfo.textColor.y
                                                                 blue:_cursorInfo.textColor.z
                                                                alpha:_cursorInfo.textColor.w];
                    NSColor *smartTextColor = [smartCursorColor textColorForCharacter:screenChar
                                                                     regularTextColor:regularTextColor
                                                                 smartBackgroundColor:_cursorInfo.cursorColor];
                    CGFloat components[4];
                    [smartTextColor getComponents:components];
                    _cursorInfo.textColor = simd_make_float4(components[0],
                                                             components[1],
                                                             components[2],
                                                             components[3]);
                } else if (drawingHelper.useSmartCursorColor && _cursorInfo.useHDRWhite) {
                    // Smart cursor color is suppressed for the HDR cursor, which
                    // is forced to a full-white block (we are focused here, so
                    // hdrCursorForcesWhiteForType:focused: holds). Black gives the
                    // contrast the user asked for. The legacy path does the same.
                    _cursorInfo.textColor = simd_make_float4(0, 0, 0, 1);
                } else {
                    if (_configuration->_renderInputs.reverseVideo) {
                        _cursorInfo.textColor = [_configuration->_colorMap fastColorForKey:kColorMapForeground];
                    } else {
                        _cursorInfo.textColor = [self colorForCode:ALTSEM_CURSOR
                                                             green:0
                                                              blue:0
                                                         colorMode:ColorModeAlternate
                                                              bold:NO
                                                             faint:NO
                                                      isBackground:NO].vector;
                    }
                }
            }
        }
    } else {
        _cursorInfo.cursorVisible = NO;
    }
}

- (void)loadBackgroundImageWithGlue:(id<iTermMetalPerFrameStateDelegate>)glue {
    _backgroundImage = [glue backgroundImage];
}

// Replace screen contents with input method editor.
- (void)loadMarkedTextWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper {
    if ([self hasMarkedText]) {
        VT100GridCoord startCoord = drawingHelper.cursorCoord;
        startCoord.y += drawingHelper.numberOfScrollbackLines - _visibleRange.start.y;
        [self copyMarkedText:drawingHelper.markedText.string
              cursorLocation:drawingHelper.inputMethodSelectedRange.location
                          to:drawingHelper.cursorCoord
      ambiguousIsDoubleWidth:drawingHelper.ambiguousIsDoubleWidth
               normalization:drawingHelper.normalization
              unicodeVersion:drawingHelper.unicodeVersion
                   gridWidth:drawingHelper.gridSize.width
            numberOfIMELines:drawingHelper.numberOfIMELines
         softAlternateScreen:drawingHelper.softAlternateScreenMode];
    }
}

- (void)loadHighlightedRowsFromTextView:(PTYTextView *)textView {
    _highlightedRows = [textView.highlightedRows copy];
}

- (BOOL)haveOffscreenCommandLine {
    return _haveOffscreenCommandLine;
}

- (iTermCharacterSourceDescriptor *)characterSourceDescriptorForASCIIWithGlyphSize:(CGSize)glyphSize
                                                                       asciiOffset:(CGSize)asciiOffset {
    return [iTermCharacterSourceDescriptor characterSourceDescriptorWithFontTable:_configuration->_fontTable
                                                                      asciiOffset:asciiOffset
                                                                        glyphSize:glyphSize
                                                                         cellSize:_configuration->_cellSize
                                                           cellSizeWithoutSpacing:_configuration->_cellSizeWithoutSpacing
                                                                            scale:_configuration->_scale
                                                                      useBoldFont:_configuration->_useBoldFont
                                                                    useItalicFont:_configuration->_useItalicFont
                                                                 usesNonAsciiFont:_configuration->_renderInputs.useNonAsciiFont
                                                                 asciiAntiAliased:_configuration->_asciiAntialias
                                                              nonAsciiAntiAliased:_configuration->_nonasciiAntialias];
}

- (CGFloat)transparencyAlpha {
    return _configuration->_renderInputs.transparencyAlpha;
}

- (CGFloat)blend {
    return _configuration->_backgroundImageBlend;
}

- (BOOL)hasBackgroundImage {
    return _backgroundImage != nil;
}

- (NSEdgeInsets)edgeInsets {
    return _configuration->_edgeInsets;
}

- (CGSize)cellSize {
    return _configuration->_cellSize;
}

- (CGSize)cellSizeWithoutSpacing {
    return _configuration->_cellSizeWithoutSpacing;
}

- (CGFloat)scale {
    return _configuration->_scale;
}

- (vector_float4)offscreenCommandLineOutlineColor {
    const float a = (float)_configuration->_offscreenCommandLineOutlineColor.alphaComponent;
    return simd_make_float4((float)_configuration->_offscreenCommandLineOutlineColor.redComponent * a,
                            (float)_configuration->_offscreenCommandLineOutlineColor.greenComponent * a,
                            (float)_configuration->_offscreenCommandLineOutlineColor.blueComponent * a,
                            a);
}

- (vector_float4)offscreenCommandLineBackgroundColor {
    const float a = (float)_configuration->_offscreenCommandLineBackgroundColor.alphaComponent;
    return simd_make_float4((float)_configuration->_offscreenCommandLineBackgroundColor.redComponent * a,
                            (float)_configuration->_offscreenCommandLineBackgroundColor.greenComponent * a,
                            (float)_configuration->_offscreenCommandLineBackgroundColor.blueComponent * a,
                            a);
}

- (VT100GridRange)linesToSuppressDrawing {
    return _linesToSuppressDrawing;
}

- (CGFloat)pointsOnBottomToSuppressDrawing {
    return _pointsOnBottomToSuppressDrawing;
}

// Populate _rowToAnnotationRanges.
- (void)loadAnnotationRangesFromTextView:(PTYTextView *)textView {
    NSRange rangeOfRows = NSMakeRange(_visibleRange.start.y, _visibleRange.end.y - _visibleRange.start.y + 1);
    NSArray<NSNumber *> *rows = [NSArray sequenceWithRange:rangeOfRows];
    _rowToAnnotationRanges = [rows reduceWithFirstValue:[NSMutableDictionary dictionary] block:^id(NSMutableDictionary *dict, NSNumber *second) {
        NSArray<NSValue *> *ranges = [textView.dataSource charactersWithNotesOnLine:second.intValue];
        if (ranges.count) {
            NSMutableIndexSet *indexes = [NSMutableIndexSet indexSet];
            [ranges enumerateObjectsUsingBlock:^(NSValue * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
                VT100GridRange gridRange = [obj gridRangeValue];
                [indexes addIndexesInRange:NSMakeRange(gridRange.location, gridRange.length)];
            }];
            dict[@(second.intValue - self->_visibleRange.start.y)] = indexes;
        }
        return dict;
    }];
}

// Replace the first entry in _rows with the offscren command line if we are showing one.
- (void)loadOffscreenCommandLine:(PTYTextView *)textView
                          screen:(VT100Screen *)screen 
                   drawingHelper:(iTermTextDrawingHelper *)drawingHelper {
    _haveOffscreenCommandLine = drawingHelper.offscreenCommandLine != nil;
    if (_haveOffscreenCommandLine) {
        // The offscreen command line replaces row 0's content but not its content
        // identity, so that identity no longer describes what will be drawn. Mark
        // the row uncacheable so the per-row cache never serves or stores it.
        _rows[0]->_contentIdentity.generation = iTermRowContentGenerationUncacheable;
        _rows[0]->_screenCharLine = drawingHelper.offscreenCommandLine.characters;
        _rows[0]->_selectedIndexSet = [[NSIndexSet alloc] init];
        _rows[0]->_matches = nil;
        _rows[0]->_date = drawingHelper.offscreenCommandLine.date;
        const long long totalScrollbackOverflow = [screen totalScrollbackOverflow];
        const int i = drawingHelper.offscreenCommandLine.absoluteLineNumber - totalScrollbackOverflow;
        if (i < 0) {
            _rows[0]->_eaIndex = nil;
        } else {
            _rows[0]->_eaIndex = [[screen externalAttributeIndexForLine:i] copy];
        }
    }
}

- (void)loadIndicatorsFromTextView:(PTYTextView *)textView 
                     drawingHelper:(iTermTextDrawingHelper *)drawingHelper {
    _indicators = [NSMutableArray array];
    NSRect frame = drawingHelper.indicatorFrame;
    frame.origin.y -= MAX(0, textView.virtualOffset);
    
    [textView.indicatorsHelper enumerateTopRightIndicatorsInFrame:frame andDraw:NO block:^(NSString *identifier, NSImage *image, NSRect rect, BOOL dark) {
        iTermIndicatorDescriptor *indicator = [[iTermIndicatorDescriptor alloc] init];
        indicator.identifier = identifier;
        assert(image);
        indicator.image = image;
        indicator.frame = rect;
        indicator.alpha = 0.75;
        indicator.dark = dark;
        [self->_indicators addObject:indicator];
    }];
    [textView.indicatorsHelper enumerateCenterIndicatorsInFrame:frame block:^(NSString *identifier, NSImage *image, NSRect rect, CGFloat alpha, BOOL dark) {
        iTermIndicatorDescriptor *indicator = [[iTermIndicatorDescriptor alloc] init];
        indicator.identifier = identifier;
        indicator.image = image;
        assert(image);
        indicator.frame = rect;
        indicator.alpha = alpha;
        indicator.dark = dark;
        [self->_indicators addObject:indicator];
    }];
    [textView.indicatorsHelper didDraw];
}

- (screen_char_t)screenCharStyledForMarkedText:(screen_char_t)input {
    screen_char_t c = input;
    c.foregroundColor = ALTSEM_DEFAULT;
    c.fgGreen = 0;
    c.fgBlue = 0;
    c.foregroundColorMode = ColorModeAlternate;

    c.backgroundColor = ALTSEM_DEFAULT;
    c.bgGreen = 0;
    c.bgBlue = 0;
    c.backgroundColorMode = ColorModeAlternate;

    c.underline = YES;
    ScreenCharSetUnderlineStyle(&c, VT100UnderlineStyleSingle);
    c.strikethrough = NO;
    c.rtlStatus = RTLStatusUnknown;

    return c;
}

- (void)copyMarkedText:(NSString *)str
        cursorLocation:(int)cursorLocation
                    to:(VT100GridCoord)startCoord
ambiguousIsDoubleWidth:(BOOL)ambiguousIsDoubleWidth
         normalization:(iTermUnicodeNormalization)normalization
        unicodeVersion:(NSInteger)unicodeVersion
             gridWidth:(int)gridWidth
      numberOfIMELines:(int)numberOfIMELines
   softAlternateScreen:(BOOL)softAlternateScreen {
    const int maxLen = [str length] * kMaxParts;
    screen_char_t buf[maxLen];
    screen_char_t fg = {0}, bg = {0};
    int len;
    int cursorIndex = cursorLocation;
    StringToScreenChars(str,
                        buf,
                        fg,
                        bg,
                        &len,
                        ambiguousIsDoubleWidth,
                        &cursorIndex,
                        NULL,
                        normalization,
                        unicodeVersion,
                        softAlternateScreen,
                        NULL);
    VT100GridCoord coord = startCoord;
    coord.y -= numberOfIMELines;
    BOOL foundCursor = NO;
    BOOL justWrapped = NO;
    BOOL foundStart = NO;
    if (coord.x == gridWidth) {
        coord.x = 0;
        coord.y++;
        justWrapped = YES;
    }

    _imeInfo = [[iTermMetalIMEInfo alloc] init];
    _imeInfo.cursorColor = [_configuration->_colorMap colorForKey:kColorMapIMECursor];
    // i indexes into buf.
    for (int i = 0; i < len; i++) {
        if (coord.y >= 0 && coord.y < _rows.count) {
            if (i == cursorIndex) {
                foundCursor = YES;
                _imeInfo.cursorCoord = coord;
            }

            const BOOL wouldSplit = (i + 1 < len &&
                                     coord.x == gridWidth - 1 &&
                                     (ScreenCharIsDWC_RIGHT(buf[i+1]) || ScreenCharIsDWL_SPACER(buf[i+1])) &&
                                     !buf[i+1].complexChar);
            if (wouldSplit) {
                // Bump DWC to start of next line instead of splitting it
                i--;
            } else {
                if (!foundStart) {
                    foundStart = YES;
                    [_imeInfo setRangeStart:coord];
                }
                ScreenCharArray *sca = _rows[coord.y]->_screenCharLine;
                const screen_char_t styled = [self screenCharStyledForMarkedText:buf[i]];
                _rows[coord.y]->_screenCharLine = [sca screenCharArrayBySettingCharacterAtIndex:coord.x
                                                                                             to:styled];
                // Marked text is not committed to the grid, so the underlying
                // line's generation is frozen during composition while the row's
                // content changes each keystroke. Mark the row uncacheable (as the
                // offscreen-command-line path does) so the cache can't serve a
                // stale pre-composition or earlier-composition blob under the same
                // content identity.
                _rows[coord.y]->_contentIdentity.generation = iTermRowContentGenerationUncacheable;
            }
        }
        justWrapped = NO;
        coord.x++;
        if (coord.x == gridWidth) {
            coord.x = 0;
            coord.y++;
            justWrapped = YES;
        }
        [_imeInfo setRangeEnd:coord];
    }

    if (!foundCursor) {
        if (justWrapped) {
            _imeInfo.cursorCoord = VT100GridCoordMake(gridWidth, coord.y - 1);
        } else {
            _imeInfo.cursorCoord = coord;
        }
    }
}

- (BOOL)isAnimating {
    return _highlightedRows.count > 0;
}

- (long long)firstVisibleAbsoluteLineNumber {
    return _firstVisibleAbsoluteLineNumber;
}

- (BOOL)timestampsEnabled {
    return _configuration->_timestampsEnabled;
}

- (NSColor *)timestampsTextColor {
    assert(_configuration->_timestampsEnabled);
    return [_configuration->_colorMap colorForKey:kColorMapForeground];
}

- (NSColor *)timestampsBackgroundColor {
    assert(_configuration->_timestampsEnabled);
    return [_configuration->_processedDefaultBackgroundColor colorUsingColorSpace:[NSImage colorSpaceForProgramaticallyGeneratedImages]];
}

- (void)enumerateIndicatorsInFrame:(NSRect)frame block:(void (^)(iTermIndicatorDescriptor * _Nonnull))block {
    [_indicators enumerateObjectsUsingBlock:^(iTermIndicatorDescriptor * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        block(obj);
    }];
}

- (void)metalEnumerateHighlightedRows:(void (^)(vector_float3, NSTimeInterval, int))block {
    for (iTermHighlightedRow *row in _highlightedRows) {
        long long line = row.absoluteLineNumber;
        if (line >= _firstVisibleAbsoluteLineNumber && line <= _lastVisibleAbsoluteLineNumber) {
            vector_float3 color;
            if (row.success) {
                color = simd_make_float3(0, 0, 1);
            } else {
                color = simd_make_float3(1, 0, 0);
            }
            block(color, _startTime - row.creationDate, line - _firstVisibleAbsoluteLineNumber);
        }
    }
}

- (vector_float4)fullScreenFlashColor {
    return _configuration->_fullScreenFlashColor;
}

- (BOOL)cursorGuideEnabled {
    return _configuration->_cursorGuideColor && _configuration->_cursorGuideEnabled;
}

- (nullable NSColor *)cursorGuideColor {
    return _configuration->_cursorGuideColor;
}

- (BOOL)showBroadcastStripes {
    return _configuration->_showBroadcastStripes;
}

- (nullable iTermMetalIMEInfo *)imeInfo {
    return _imeInfo;
}

- (CGRect)badgeSourceRect {
    return _badgeSourceRect;
}

- (CGRect)badgeDestinationRect {
    return _badgeDestinationRect;
}

- (nullable NSImage *)badgeImage {
    return _badgeImage;
}

- (VT100GridSize)gridSize {
    return _configuration->_gridSize;
}

- (NSColorSpace *)colorSpace {
    return _configuration->_colorSpace;
}

- (vector_float4)defaultBackgroundColor {
    NSColor *color = [_configuration->_colorMap colorForKey:kColorMapBackground];
    vector_float4 result = VectorForColor(color, _configuration->_colorSpace);
    result.w = 1;
    return result;
}

- (vector_float4)selectedBackgroundColor {
    return _configuration->_selectionColor;
}

- (vector_float4)processedDefaultBackgroundColor {
    float alpha;
    if (iTermTextIsMonochrome()) {
        if (_backgroundImage) {
            alpha = iTermAlphaValueForTopView(1 - _configuration->_renderInputs.transparencyAlpha,
                                              _configuration->_backgroundImageBlend);
        } else {
            alpha = iTermAlphaValueForTopView(1 - _configuration->_renderInputs.transparencyAlpha, 0);
        }
    } else {
        // Can assume transparencyAlpha is 1
        alpha = iTermAlphaValueForTopView(0, _configuration->_backgroundImageBlend);
    }
    return simd_make_float4((float)_configuration->_processedDefaultBackgroundColor.redComponent,
                            (float)_configuration->_processedDefaultBackgroundColor.greenComponent,
                            (float)_configuration->_processedDefaultBackgroundColor.blueComponent,
                            alpha);
}

- (vector_float4)colorForHorizontalMargins {
    if (!_configuration->_marginColorEnabled) {
        return [self processedDefaultBackgroundColor];
    }
    return _configuration->_processedMarginColor;
}

- (vector_float4)colorForVerticalMargins {
    return [self processedDefaultBackgroundColor];
}

- (const vector_float4 *)selectedCommandOutlineColors {
    return _configuration->_selectedCommandOutlineColors;
}

- (iTermRectArray *)buttonsBackgroundRects {
    return _configuration->_buttonsBackgroundRects;
}

- (NSArray<iTermButtonPillInfo *> *)buttonPillInfos {
    return _configuration->_buttonPillInfos;
}

- (BOOL)shouldDrawCursorGuideBelowText {
    return !_configuration->_renderInputs.useNativePowerlineGlyphs || _configuration->_cursorGuideColor.alphaComponent > iTermCursorGuideAlphaThreshold;
}

- (BOOL)softAlternateScreenMode {
    return _configuration->_softAlternateScreenMode;
}

- (vector_float4)shadeColor {
    return _configuration->_shadeColor;
}

- (BOOL)forceRegularBottomMargin {
    return _configuration->_forceRegularBottomMargin;
}

- (vector_float4)processedDefaultTextColor {
    return simd_make_float4((float)_configuration->_processedDefaultTextColor.redComponent,
                            (float)_configuration->_processedDefaultTextColor.greenComponent,
                            (float)_configuration->_processedDefaultTextColor.blueComponent,
                            1.0);
}

- (vector_float4)blockHoverColor {
    return simd_make_float4((float)_configuration->_blockHoverColor.redComponent,
                            (float)_configuration->_blockHoverColor.greenComponent,
                            (float)_configuration->_blockHoverColor.blueComponent,
                            1.0);
}

- (vector_float4)defaultTextColor {
    return simd_make_float4((float)_configuration->_defaultTextColor.redComponent,
                            (float)_configuration->_defaultTextColor.greenComponent,
                            (float)_configuration->_defaultTextColor.blueComponent,
                            1.0);
}

- (iTermLineStyleMarkColors)lineStyleMarkColors {
    return _configuration->_lineStyleMarkColors;
}

- (NSColor *)markSuccessColor {
    return _configuration->_markSuccessColor;
}

- (NSColor *)markOtherColor {
    return _configuration->_markOtherColor;
}

- (NSColor *)markFailureColor {
    return _configuration->_markFailureColor;
}

- (BOOL)hasSelectedCommand {
    return _configuration->_selectedCommandRegion.length > 0;
}

- (VT100GridRect)selectedCommandRect {
    long long minY = ((long long)_configuration->_selectedCommandRegion.location) - _visibleRange.start.y;
    minY -= _configuration->_totalScrollbackOverflow;
    long long maxY = ((long long)NSMaxRange(_configuration->_selectedCommandRegion)) - _visibleRange.start.y;
    maxY -= _configuration->_totalScrollbackOverflow;
    minY = MAX(-1, minY);
    maxY = MIN(_configuration->_gridSize.height + 1, maxY);

    return VT100GridRectMake(0,
                             minY,
                             _configuration->_gridSize.width,
                             MAX(0, maxY - minY));
}

- (NSRange)selectedCommandRegion {
    return _configuration->_selectedCommandRegion;
}

// Private queue
- (nullable iTermMetalCursorInfo *)metalDriverCursorInfo {
    return _cursorInfo;
}

// Private queue
- (float)metalDriverHDRTextGain {
    return _hdrTextGain;
}

// Private queue
- (float)metalDriverHDRTextHeadroom {
    return _hdrTextHeadroom;
}

// Private queue
- (nullable iTermImageWrapper *)metalBackgroundImageGetMode:(nullable iTermBackgroundImageMode *)mode {
    if (mode) {
        *mode = _configuration->_backgroundImageMode;
    }
    return _backgroundImage;
}

NS_INLINE void iTermGlyphKeySetVisualPosition(iTermCachedGlyphKeysBuffer *buf,
                                              int gk,
                                              int logicalIndex,
                                              const int * _Nullable bidiLUT,
                                              int bidiLUTLength) {
    iTermCachedGlyphKeysBufferEnsureSize(buf, gk);
    if (bidiLUT && logicalIndex < bidiLUTLength) {
        buf->buffer[gk].visualColumn = bidiLUT[logicalIndex];
    } else {
        buf->buffer[gk].visualColumn = logicalIndex;
    }
}

NS_INLINE int iTermGlyphKeyEmitPlaceholder(iTermCachedGlyphKeysBuffer *buf,
                                           int i,
                                           int logicalIndex,
                                           const int * _Nullable bidiLUT,
                                           int bidiLUTLength) {
    iTermCachedGlyphKeysBufferEnsureSize(buf, i);
    buf->buffer[i].type = iTermMetalGlyphTypeRegular;
    buf->buffer[i].payload.regular.drawable = NO;
    buf->buffer[i].payload.regular.combiningSuccessor = 0;
    iTermGlyphKeySetVisualPosition(buf, i, logicalIndex, bidiLUT, bidiLUTLength);
    return i + 1;
}

NS_INLINE int iTermGlyphKeyEmitRegular(iTermCachedGlyphKeysBuffer *buf,
                                       int i,
                                       int logicalIndex,
                                       int width,
                                       BOOL characterIsDrawable,
                                       const screen_char_t *line,
                                       BOOL isBoxDrawingCharacter,
                                       BOOL thinStrokes,
                                       const int * _Nullable bidiLUT,
                                       int bidiLUTLength,
                                       iTermBidiDisplayInfo * _Nullable bidiInfo,
                                       iTermLineAttribute lineAttribute,
                                       BOOL useNativePowerlineGlyphs) {
    iTermCachedGlyphKeysBufferEnsureSize(buf, i);
    iTermMetalGlyphKey *glyphKeys = buf->buffer;
    glyphKeys[i].type = iTermMetalGlyphTypeRegular;
    if (characterIsDrawable) {
        glyphKeys[i].payload.regular.code = line[logicalIndex].code;
        glyphKeys[i].payload.regular.isComplex = line[logicalIndex].complexChar;
        // UBA rule L4: draw a bidi-mirrorable character (e.g. a bracket) as its
        // counterpart when CoreText resolved this cell right-to-left. Only simple
        // cells mirror. The CoreGraphics renderer does this in
        // iTermAttributedStringBuilder.m; the Metal glyph path needs it too, or
        // parentheses in right-to-left text render reversed («)تهران(» for
        // «(تهران)»).
        if (bidiInfo && !line[logicalIndex].complexChar && [bidiInfo mirrorsSourceCell:logicalIndex]) {
            glyphKeys[i].payload.regular.code = iTermBidiMirroredCounterpart(glyphKeys[i].payload.regular.code);
        }
    } else {
        glyphKeys[i].payload.regular.code = ' ';
        glyphKeys[i].payload.regular.isComplex = NO;
    }
    glyphKeys[i].payload.regular.boxDrawing = isBoxDrawingCharacter;
    const int boldBit = line[logicalIndex].bold ? (1 << 0) : 0;
    const int italicBit = line[logicalIndex].italic ? (1 << 1) : 0;
    glyphKeys[i].typeface = (boldBit | italicBit);
    glyphKeys[i].payload.regular.drawable = YES;
    if (logicalIndex + 1 < width &&
        line[logicalIndex + 1].complexChar &&
        ComplexCharCodeIsSpacingCombiningMark(line[logicalIndex + 1].code) &&
        iTermScreenCharCanHostSpacingMark(&line[logicalIndex], useNativePowerlineGlyphs)) {
        // Next character is a combining spacing mark that will join with this character.
        glyphKeys[i].payload.regular.combiningSuccessor = line[logicalIndex + 1].code;
    } else {
        glyphKeys[i].payload.regular.combiningSuccessor = 0;
    }
    glyphKeys[i].thinStrokes = thinStrokes;
    glyphKeys[i].logicalIndex = logicalIndex;
    glyphKeys[i].lineAttribute = lineAttribute;
    iTermGlyphKeySetVisualPosition(buf, i, logicalIndex, bidiLUT, bidiLUTLength);
    return i + 1;
}

// The -it_metalFontID of attributes[NSFontAttributeName]. iTermAttributedStringBuilder stores it
// alongside the font because looking it up is slow.
NS_INLINE int iTermMetalFontIDFromAttributes(NSDictionary *attributes) {
    NSNumber *fontID = attributes[iTermMetalFontIDAttribute];
    if (fontID) {
        return fontID.intValue;
    }
    return [attributes[NSFontAttributeName] it_metalFontID];
}

NS_INLINE int iTermGlyphKeyEmitDecomposedFromCheap(iTermCachedGlyphKeysBuffer *buf,
                                                   BOOL bold,
                                                   BOOL italic,
                                                   int gk,
                                                   int logicalIndex,
                                                   iTermCheapAttributedString *cheapString,
                                                   BOOL thinStrokes,
                                                   const int *bidiLUT,
                                                   int bidiLUTLength,
                                                   iTermLineAttribute lineAttribute) {
    CGGlyph glyphs[cheapString.length];
    NSFont *font = cheapString.attributes[NSFontAttributeName];
    BOOL ok = CTFontGetGlyphsForCharacters((CTFontRef)font,
                                           cheapString.characters,
                                           glyphs,
                                           cheapString.length);
    if (!ok) {
        return -1;
    }
    CGPoint positions[cheapString.length];
    memset(positions, 0, sizeof(positions));

    const BOOL fakeBold = [cheapString.attributes[iTermFakeBoldAttribute] boolValue];
    const BOOL fakeItalic = [cheapString.attributes[iTermFakeItalicAttribute] boolValue];
    NSData *sourceCellData = [NSData castFrom:cheapString.attributes[iTermSourceCellIndexAttribute]];
    const int *characterIndexToSourceCell = (const int *)sourceCellData.bytes;
    return iTermGlyphKeyEmitDecomposedFromGlyphs(buf,
                                                 bold,
                                                 italic,
                                                 fakeBold,
                                                 fakeItalic,
                                                 gk,
                                                 logicalIndex,
                                                 iTermMetalFontIDFromAttributes(cheapString.attributes),
                                                 glyphs,
                                                 cheapString.length,
                                                 thinStrokes,
                                                 bidiLUT,
                                                 bidiLUTLength,
                                                 characterIndexToSourceCell,
                                                 lineAttribute);
}

NS_INLINE int iTermGlyphKeyEmitDecomposedFromGlyphs(iTermCachedGlyphKeysBuffer *buf,
                                                    BOOL bold,
                                                    BOOL italic,
                                                    BOOL fakeBold,
                                                    BOOL fakeItalic,
                                                    int gk,
                                                    int logicalIndex,
                                                    int fontID,
                                                    CGGlyph *glyphs,
                                                    NSUInteger length,
                                                    BOOL thinStrokes,
                                                    const int *bidiLUT,
                                                    int bidiLUTLength,
                                                    const int *characterIndexToSourceCell,
                                                    iTermLineAttribute lineAttribute) {
    for (NSUInteger i = 0; i < length; i++) {
        const int sourceCell = characterIndexToSourceCell ? characterIndexToSourceCell[i] : (logicalIndex + (int)i);
        iTermGlyphKeyEmitDecomposedForSingleGlyph(buf,
                                                  bold,
                                                  italic,
                                                  fakeBold,
                                                  fakeItalic,
                                                  fontID,
                                                  glyphs[i],
                                                  CGPointZero,
                                                  gk + i,
                                                  sourceCell,
                                                  thinStrokes,
                                                  bidiLUT,
                                                  bidiLUTLength,
                                                  lineAttribute);
    }
    return gk + length;
}

NS_INLINE void iTermGlyphKeyEmitDecomposedForSingleGlyph(iTermCachedGlyphKeysBuffer *buf,
                                                         BOOL bold,
                                                         BOOL italic,
                                                         BOOL fakeBold,
                                                         BOOL fakeItalic,
                                                         int fontID,
                                                         CGGlyph glyph,
                                                         NSPoint glyphPositionRelativeToCellOrigin,
                                                         int gk,
                                                         CFIndex logicalIndex,
                                                         BOOL thinStrokes,
                                                         const int *bidiLUT,
                                                         int bidiLUTLength,
                                                         iTermLineAttribute lineAttribute) {
    iTermCachedGlyphKeysBufferEnsureSize(buf, gk);
    iTermMetalGlyphKey *glyphKeys = buf->buffer;
    glyphKeys[gk].type = iTermMetalGlyphTypeDecomposed;
    glyphKeys[gk].payload.decomposed.fontID = fontID;
    glyphKeys[gk].payload.decomposed.glyphNumber = glyph;
    glyphKeys[gk].payload.decomposed.fakeBold = fakeBold;
    glyphKeys[gk].payload.decomposed.fakeItalic = fakeItalic;
    glyphKeys[gk].payload.decomposed.position = glyphPositionRelativeToCellOrigin;
    glyphKeys[gk].logicalIndex = logicalIndex;
    glyphKeys[gk].thinStrokes = thinStrokes;
    glyphKeys[gk].lineAttribute = lineAttribute;
    const int boldBit = bold ? (1 << 0) : 0;
    const int italicBit = italic ? (1 << 1) : 0;
    glyphKeys[gk].typeface = (boldBit | italicBit);

    iTermGlyphKeySetVisualPosition(buf, gk, logicalIndex, bidiLUT, bidiLUTLength);
}

NS_INLINE int iTermGlyphKeyEmitDecomposedFromNSAttributedString(iTermCachedGlyphKeysBuffer *buf,
                                                                BOOL bold,
                                                                BOOL italic,
                                                                BOOL fakeBold,
                                                                BOOL fakeItalic,
                                                                int gk,
                                                                int logicalIndex,
                                                                NSAttributedString *attributedString,
                                                                BOOL thinStrokes,
                                                                const CTVector(CGFloat) *positions,
                                                                const int *bidiLUT,
                                                                int bidiLUTLength,
                                                                const int *characterIndexToSourceCell,
                                                                iTermLineAttribute lineAttribute) {
    NSDictionary *attributes = [attributedString attributesAtIndex:0 effectiveRange:nil];
    if (attributes[iTermImageCodeAttribute] ||
        [attributes[iTermIsBoxDrawingAttribute] boolValue]) {
        ITAssertWithMessage(NO,
                            @"Unexpected attribute in decomposed string path: imageCode=%@, boxDrawing=%@, attributes=%@",
                            attributes[iTermImageCodeAttribute],
                            attributes[iTermIsBoxDrawingAttribute],
                            attributes);
        return gk;
    }
    NSFont *attributedFont = attributes[NSFontAttributeName];
    const int attributedFontID = iTermMetalFontIDFromAttributes(attributes);

    // Shared by every session's per-frame state. A lookup reorders the cache by recency, so this
    // relies on all per-frame state being built on the one Metal queue (see ENABLE_PRIVATE_QUEUE in
    // iTermMetalDriver), which also keeps an eviction from freeing a line another session is using.
    static iTermLRUDictionary<iTermAttributedStringProxy *, id> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[iTermLRUDictionary alloc] initWithMaximumSize:10000];
    });
    iTermAttributedStringProxy *proxy = [iTermAttributedStringProxy withAttributedString:attributedString];
    CTLineRef lineRef = (__bridge CTLineRef)cache[proxy];
    if (lineRef == nil) {
        lineRef = CTLineCreateWithAttributedString((CFAttributedStringRef)attributedString);
        [cache addObjectWithKey:proxy
                          value:(__bridge id)lineRef
                           cost:1];
        CFRelease(lineRef);
    }

    // The display (visual) cell the builder assigned to each character. A spacing mark is drawn
    // in its base's cell, not its own.
    NSData *drawInCellData = [NSData castFrom:attributes[iTermDrawInCellIndexAttribute]];
    const int *characterIndexToDrawCell = (const int *)drawInCellData.bytes;
    iTermCoreTextLineRenderingHelper *helper = [[iTermCoreTextLineRenderingHelper alloc] initWithLine:lineRef
                                                                                               string:attributedString.string
                                                                                      drawInCellIndex:drawInCellData];
    __block int o = gk;
    [helper enumerateCellRelativeRunsWithColumnPositions:CTVectorElementsFromIndex(positions, logicalIndex)
                                                 closure:^(CTRunRef run,
                                                           CTFontRef font,
                                                           const CGGlyph *glyphs,
                                                           const NSPoint *positions,
                                                           const CFIndex *glyphIndexToCharacterIndex,
                                                           const CFIndex *glyphIndexToAnchorCharacterIndex,
                                                           size_t length,
                                                           BOOL *stop) {
        iTermCachedGlyphKeysBufferEnsureSize(buf, o + length);
        // A run's font is the string's own font unless CoreText substituted a fallback font
        // (e.g., for emoji or CJK), which needs a real lookup.
        const int fontID = ((__bridge NSFont *)font == attributedFont) ? attributedFontID : [(__bridge NSFont *)font it_metalFontID];
        for (int i = 0; i < length; i++) {
            const CFIndex characterIndex = glyphIndexToCharacterIndex[i];
            const int sourceCell = characterIndexToSourceCell ? characterIndexToSourceCell[characterIndex] : (logicalIndex + characterIndex);
            iTermGlyphKeyEmitDecomposedForSingleGlyph(buf,
                                                      bold,
                                                      italic,
                                                      fakeBold,
                                                      fakeItalic,
                                                      fontID,
                                                      glyphs[i],
                                                      positions[i],
                                                      o + i,
                                                      sourceCell,
                                                      thinStrokes,
                                                      bidiLUT,
                                                      bidiLUTLength,
                                                      lineAttribute);
            if (characterIndexToDrawCell) {
                // `positions` is relative to the anchor's display cell, so draw the glyph there.
                // The source cell stays the logical index. Placing it at its own source cell
                // drew every spacing vowel sign one cell too far right (साकिनो as स ाकि न ो).
                buf->buffer[o + i].visualColumn = characterIndexToDrawCell[glyphIndexToAnchorCharacterIndex[i]];
            }
        }
        o += length;
    }];
    return o;
}

NS_INLINE int iTermGlyphKeyEmitDecomposed(iTermCachedGlyphKeysBuffer *buf,
                                          BOOL bold,
                                          BOOL italic,
                                          int gk,
                                          int logicalIndex,
                                          id<iTermAttributedString> attributedString,
                                          BOOL thinStrokes,
                                          const CTVector(CGFloat) *positions,
                                          const int *bidiLUT,
                                          int bidiLUTLength,
                                          iTermLineAttribute lineAttribute) {
    iTermCheapAttributedString *cheapString = [iTermCheapAttributedString castFrom:attributedString];
    NSAttributedString *nsAttributedString = nil;
    if (cheapString) {
        int result = iTermGlyphKeyEmitDecomposedFromCheap(buf,
                                                          bold,
                                                          italic,
                                                          gk,
                                                          logicalIndex,
                                                          cheapString,
                                                          thinStrokes,
                                                          bidiLUT,
                                                          bidiLUTLength,
                                                          lineAttribute);
        if (result >= 0) {
            return result;
        }
    }
    nsAttributedString = iTermAttributedStringAsNSAttributedString(attributedString);
    if (!nsAttributedString) {
        assert(false);
        return gk;
    }
    const BOOL fakeBold = [[nsAttributedString attribute:iTermFakeBoldAttribute atIndex:0 effectiveRange:nil] boolValue];
    const BOOL fakeItalic = [[nsAttributedString attribute:iTermFakeItalicAttribute atIndex:0 effectiveRange:nil] boolValue];
    NSData *data = [NSData castFrom:[nsAttributedString attribute:iTermSourceCellIndexAttribute atIndex:0 effectiveRange:nil]];
    const int *characterIndexToSourceCell = (const int *)data.bytes;
    return iTermGlyphKeyEmitDecomposedFromNSAttributedString(buf,
                                                             bold,
                                                             italic,
                                                             fakeBold,
                                                             fakeItalic,
                                                             gk,
                                                             logicalIndex,
                                                             nsAttributedString,
                                                             thinStrokes,
                                                             positions,
                                                             bidiLUT,
                                                             bidiLUTLength,
                                                             characterIndexToSourceCell,
                                                             lineAttribute);
}

NS_INLINE void iTermGlyphKeyEmitImage(const screen_char_t *const line,
                                      int logicalIndex,
                                      int row,
                                      long long absLine,
                                      iTermExternalAttribute *ea,
                                      iTermKittyPlaceholderScanner *kittyPlaceholderScannerPtr,
                                      NSMutableArray<iTermKittyImageRun *> *kittyImageRuns,
                                      iTermKittyPlaceholderDrawIndex *kittyPlaceholderDrawIndex,
                                      int *previousImageCodePtr,
                                      VT100GridCoord *previousImageCoordPtr,
                                      NSMutableArray<iTermMetalImageRun *> *imageRuns) {
    if (line[logicalIndex].virtualPlaceholder) {
        iTermKittyPlaceholderCell cell;
        if (iTermKittyPlaceholderScannerAddCell(kittyPlaceholderScannerPtr, &line[logicalIndex], ea, logicalIndex, &cell)) {
            DLog(@"Metal: decoded virtual placeholder at logicalIndex=%d row=%d: imageID=%u (0x%x) placementID=%u sourceRow=%d sourceCol=%d startsRun=%d",
                 logicalIndex, row, cell.imageID, cell.imageID, cell.placementID, cell.imageRow, cell.imageColumn, (int)cell.startsRun);
            iTermKittyImageDraw *draw = [kittyPlaceholderDrawIndex drawForImageID:cell.imageID
                                                                      placementID:cell.placementID
                                                                          absLine:absLine];
            const VT100GridCoord source = VT100GridCoordMake(cell.imageColumn, cell.imageRow);
            const VT100GridCoord dest = VT100GridCoordMake(logicalIndex, row);
            // A cell that continues a run is in the next column and shows the next column of the
            // same image, so it extends the run's last draw when the run has one.
            if (draw && (cell.startsRun || ![kittyImageRuns.lastObject extendWithDraw:draw sourceCoord:source destCoord:dest])) {
                [kittyImageRuns addObject:[[iTermKittyImageRun alloc] initWithDraw:draw
                                                                       sourceCoord:source
                                                                         destCoord:dest]];
            }
        } else {
            DLog(@"Metal: failed to decode virtual placeholder at logicalIndex=%d row=%d", logicalIndex, row);
        }
    } else {
        if (line[logicalIndex].code == *previousImageCodePtr &&
            line[logicalIndex].foregroundColor == ((previousImageCoordPtr->x + 1) & 0xff) &&
            line[logicalIndex].backgroundColor == previousImageCoordPtr->y) {
            imageRuns.lastObject.length = imageRuns.lastObject.length + 1;
            previousImageCoordPtr->x++;
        } else {
            DLog(@"Metal: new image run at logicalIndex=%d row=%d: code=%d pos=(%d,%d); previous run code=%d expected next pos=(%d,%d)",
                 logicalIndex, row,
                 (int)line[logicalIndex].code,
                 (int)line[logicalIndex].foregroundColor,
                 (int)line[logicalIndex].backgroundColor,
                 *previousImageCodePtr,
                 (previousImageCoordPtr->x + 1) & 0xff,
                 previousImageCoordPtr->y);
            *previousImageCodePtr = line[logicalIndex].code;
            iTermMetalImageRun *run = [[iTermMetalImageRun alloc] init];
            *previousImageCoordPtr = GetPositionOfImageInChar(line[logicalIndex]);
            run.code = line[logicalIndex].code;
            run.startingCoordInImage = *previousImageCoordPtr;
            run.startingCoordOnScreen = VT100GridCoordMake(logicalIndex, row);
            run.length = 1;
            run.imageInfo = GetImageInfo(line[logicalIndex].code);
            [imageRuns addObject:run];
        }
    }
}

static inline void iTermRLEGrowToInclude(unsigned short *origin, unsigned short *count, int visualX) {
    const int newOrigin = MIN(*origin, visualX);
    const int newEnd = MAX(*origin + *count, visualX + 1);
    *origin = newOrigin;
    *count = newEnd - newOrigin;
}

int iTermGetMetalBackgroundColors(iTermMetalPerFrameState *self,
                                         const screen_char_t *const line,
                                         iTermMetalBackgroundColorRLE *backgroundRLE,
                                         iTermMetalGlyphAttributes *attributes,
                                         vector_float4 *unprocessedBackgroundColors,
                                         int width,
                                         NSIndexSet * _Nullable selectedIndexes,
                                         NSData * _Nullable findMatches,
                                         id<iTermColorMapReading> colorMap,
                                         iTermExternalAttributeIndex * _Nullable eaIndex,
                                         iTermBidiDisplayInfo * _Nullable bidiInfo,
                                         iTermLineAttribute lineAttribute) {
    iTermBackgroundColorKey lastBackgroundKey;
    vector_float4 lastUnprocessedBackgroundColor = simd_make_float4(0, 0, 0, 0);
    int rles = 0;
    const int *bidiLUT = [bidiInfo lut];
    const int bidiLUTLength = bidiInfo.numberOfCells;
    const int adjacentDistance = iTermLineAttributeIsDoubleWidth(lineAttribute) ? 2 : 1;
    int prevVisualX = -1;
    const BOOL darkMode = colorMap.backgroundIsDark;

    // Set background colors
    for (int logicalX = 0; logicalX < width; logicalX++) {
        int visualX = logicalX;
        if (logicalX < bidiLUTLength) {
            visualX = bidiLUT[logicalX];
        }
        if (ScreenCharIsDWL_SPACER(line[logicalX])) {
            // Spacers inherit background from the preceding character.
            // Grow the RLE to include this position without updating
            // prevVisualX, so the next real character can still merge.
            if (rles > 0) {
                iTermRLEGrowToInclude(&backgroundRLE[rles - 1].origin,
                                      &backgroundRLE[rles - 1].count, visualX);
                attributes[visualX].backgroundColor = backgroundRLE[rles - 1].color;
                attributes[visualX].unprocessedBackgroundColor = lastUnprocessedBackgroundColor;
            }
            continue;
        }
        // selectedIndexes is in LOGICAL coordinates (the selection is stored and
        // reported logically), so test the logical cell index. The run is still
        // positioned at its visual column via the LUT above; testing visualX here
        // lit the mirror-image cells on right-to-left lines (the highlight landed
        // on empty trailing-space columns at the left). Matches the CoreGraphics
        // path in iTermBackgroundColorRun.m.
        const BOOL selected = [selectedIndexes containsIndex:logicalX];
        BOOL findMatch = NO;
        if (findMatches && !selected) {
            findMatch = CheckFindMatchAtIndex(findMatches, logicalX);
        }

        // Background colors
        iTermBackgroundColorKey backgroundKey = {
            .bgColor = line[logicalX].backgroundColor,
            .bgGreen = line[logicalX].bgGreen,
            .bgBlue = line[logicalX].bgBlue,
            .bgColorMode = line[logicalX].backgroundColorMode,
            .selected = selected,
            .isMatch = findMatch,
            .image = line[logicalX].image && !line[logicalX].virtualPlaceholder,
        };
        if (line[logicalX].backgroundColorMode == ColorModeExternal) {
            iTermExternalAttribute *bgEA = eaIndex[logicalX];
            if (bgEA.dualModeBackground.valid) {
                // RLE key uses the resolved variant so consecutive External cells with same
                // light but different dark variants don't falsely coalesce.
                const VT100TerminalColorValue v = darkMode ? bgEA.dualModeBackground.dark
                                                           : bgEA.dualModeBackground.light;
                backgroundKey.bgColor = v.red;
                backgroundKey.bgGreen = v.green;
                backgroundKey.bgBlue = v.blue;
                backgroundKey.bgColorMode = v.mode;
            }
        }

        vector_float4 backgroundColor;
        vector_float4 unprocessedBackgroundColor;
        if (logicalX > 0 &&
            abs(visualX - prevVisualX) <= adjacentDistance &&
            backgroundKey.bgColor == lastBackgroundKey.bgColor &&
            backgroundKey.bgGreen == lastBackgroundKey.bgGreen &&
            backgroundKey.bgBlue == lastBackgroundKey.bgBlue &&
            backgroundKey.bgColorMode == lastBackgroundKey.bgColorMode &&
            backgroundKey.selected == lastBackgroundKey.selected &&
            backgroundKey.isMatch == lastBackgroundKey.isMatch &&
            backgroundKey.image == lastBackgroundKey.image) {
            // Extend RLE
            const int previousRLE = rles - 1;
            backgroundColor = backgroundRLE[previousRLE].color;
            iTermRLEGrowToInclude(&backgroundRLE[previousRLE].origin,
                                  &backgroundRLE[previousRLE].count,
                                  visualX);
            unprocessedBackgroundColor = lastUnprocessedBackgroundColor;
        } else {
            // Start new RLE
            BOOL isDefaultBackgroundColor = NO;
            unprocessedBackgroundColor = [self unprocessedColorForBackgroundColorKey:&backgroundKey
                                                                           isDefault:&isDefaultBackgroundColor];
            lastUnprocessedBackgroundColor = unprocessedBackgroundColor;
            // The unprocessed color is needed for minimum contrast computation for text color.
            backgroundColor = [colorMap fastProcessedBackgroundColorForBackgroundColor:unprocessedBackgroundColor];
            backgroundRLE[rles].color = backgroundColor;
            backgroundRLE[rles].origin = visualX;
            backgroundRLE[rles].count = 1;
            backgroundRLE[rles].logicalOrigin = logicalX;
            backgroundRLE[rles].isDefault = isDefaultBackgroundColor;
            unprocessedBackgroundColors[rles] = unprocessedBackgroundColor;
            rles++;
        }
        prevVisualX = visualX;
        lastBackgroundKey = backgroundKey;
        attributes[visualX].backgroundColor = backgroundColor;
        attributes[visualX].unprocessedBackgroundColor = unprocessedBackgroundColor;
    }

    return rles;
}

static void iTermInitializeColorKey(BOOL findMatch,
                                    BOOL inUnderlinedRange,
                                    BOOL selected,
                                    BOOL isBlockCharacter,
                                    vector_float4 bgColor,
                                    const screen_char_t *characterPointer,
                                    iTermExternalAttribute * _Nullable ea,
                                    BOOL darkMode,
                                    iTermTextColorKey *currentColorKey) {
    currentColorKey->isMatch = findMatch;
    currentColorKey->inUnderlinedRange = inUnderlinedRange;
    currentColorKey->selected = selected;
    currentColorKey->mode = characterPointer->foregroundColorMode;
    currentColorKey->foregroundColor = characterPointer->foregroundColor;
    currentColorKey->fgGreen = characterPointer->fgGreen;
    currentColorKey->fgBlue = characterPointer->fgBlue;
    if (characterPointer->foregroundColorMode == ColorModeExternal && ea.dualModeForeground.valid) {
        // Cache key reflects the resolved appearance variant, not the cell's
        // light-mode fallback bytes; otherwise consecutive dual-mode cells
        // with same light but different dark variants would falsely cache-hit.
        const VT100TerminalColorValue v = darkMode ? ea.dualModeForeground.dark : ea.dualModeForeground.light;
        currentColorKey->mode = v.mode;
        currentColorKey->foregroundColor = v.red;
        currentColorKey->fgGreen = v.green;
        currentColorKey->fgBlue = v.blue;
    }
    currentColorKey->bold = characterPointer->bold;
    currentColorKey->faint = characterPointer->faint;
    currentColorKey->background = bgColor;
    currentColorKey->isBlock = isBlockCharacter;
}

static BOOL iTermColorKeysEqual(const iTermTextColorKey *lhs,
                                const iTermTextColorKey *rhs) {
    return (lhs->isMatch == rhs->isMatch &&
            lhs->inUnderlinedRange == rhs->inUnderlinedRange &&
            lhs->selected == rhs->selected &&
            lhs->foregroundColor == rhs->foregroundColor &&
            lhs->mode == rhs->mode &&
            lhs->fgGreen == rhs->fgGreen &&
            lhs->fgBlue == rhs->fgBlue &&
            lhs->bold == rhs->bold &&
            lhs->faint == rhs->faint &&
            simd_equal(lhs->background, rhs->background) &&
            lhs->isBlock == rhs->isBlock);
}

// Returns YES if this cell has any underline or strikethrough.
static BOOL iTermMetalSetUnderline(iTermMetalPerFrameState *self,
                                   BOOL annotated,
                                   BOOL inUnderlinedRange,
                                   BOOL underlineHyperlinks,
                                   const screen_char_t *const line,
                                   const iTermTextColorKey *currentColorKey,
                                   int logicalIndex,
                                   int visualX,
                                   iTermURL * _Nullable url,
                                   iTermExternalAttribute * _Nullable ea,
                                   iTermMetalGlyphAttributes *attributes) {
    if (annotated || inUnderlinedRange) {
        attributes[visualX].underlineStyle = iTermMetalGlyphAttributesUnderlineSingle;
    } else if (line[logicalIndex].underline) {
        switch (ScreenCharGetUnderlineStyle(line[logicalIndex])) {
            case VT100UnderlineStyleSingle:
                attributes[visualX].underlineStyle = iTermMetalGlyphAttributesUnderlineSingle;
                break;
            case VT100UnderlineStyleCurly:
                attributes[visualX].underlineStyle = iTermMetalGlyphAttributesUnderlineCurly;
                break;
            case VT100UnderlineStyleDouble:
                attributes[visualX].underlineStyle = iTermMetalGlyphAttributesUnderlineDouble;
                break;
            case VT100UnderlineStyleDotted:
                attributes[visualX].underlineStyle = iTermMetalGlyphAttributesUnderlineDotted;
                break;
            case VT100UnderlineStyleDashed:
                attributes[visualX].underlineStyle = iTermMetalGlyphAttributesUnderlineDashed;
                break;
        }
    } else if (url != nil && underlineHyperlinks) {
        attributes[visualX].underlineStyle = iTermMetalGlyphAttributesUnderlineDashedSingle;
    } else {
        attributes[visualX].underlineStyle = iTermMetalGlyphAttributesUnderlineNone;
    }
    if (line[logicalIndex].strikethrough) {
        // This right here is why strikethrough and underline is mutually exclusive
        attributes[visualX].underlineStyle |= iTermMetalGlyphAttributesUnderlineStrikethroughFlag;
    }
    attributes[visualX].overline = ea.overline ? 1 : 0;
    if (ea) {
        attributes[visualX].hasUnderlineColor = ea.hasUnderlineColor;
        if (attributes[visualX].hasUnderlineColor) {
            // Resolve any light/dark variant against the current background
            // before converting to a concrete RGB.
            const VT100TerminalColorValue uc = [self->_configuration->_colorMap resolvedColorValue:ea.underlineColor];
            attributes[visualX].underlineColor = [self vectorColorForCode:uc.red
                                                              green:uc.green
                                                               blue:uc.blue
                                                          colorMode:uc.mode
                                                               bold:NO
                                                              faint:currentColorKey->faint
                                                       isBackground:NO];
        }
    } else {
        attributes[visualX].hasUnderlineColor = NO;
    }
    return (attributes[visualX].underlineStyle != iTermMetalGlyphAttributesUnderlineNone ||
            attributes[visualX].overline);
}

// `line` gives the glyphs and `colorLine` the text colors. They differ only in the cell or cells
// under an HDR block cursor (both halves of a double-width character), which `line` marks bold so
// that the glyph is drawn bold while its color stays the one it has without the cursor. Both are
// in logical order and cover `width` cells.
static int iTermEmitGlyphsAndSetAttributes(iTermMetalPerFrameState *self,
                                           const screen_char_t *const line,
                                           const screen_char_t *const colorLine,
                                           int row,
                                           int width,
                                           NSArray<id<iTermAttributedString>> * _Nullable attributedStrings,
                                           CTVector(CGFloat) positions,
                                           iTermBidiDisplayInfo * _Nullable bidiInfo,
                                           NSIndexSet *selectedIndexes,
                                           NSIndexSet * _Nullable annotatedIndexes,
                                           NSData * _Nullable findMatches,
                                           NSRange underlinedRange,
                                           iTermExternalAttributeIndex * _Nullable eaIndex,
                                           iTermMetalPerFrameStateConfiguration *_configuration,
                                           NSMutableArray<iTermKittyImageRun *> *kittyImageRuns,
                                           NSMutableArray<iTermMetalImageRun *> *imageRuns,
                                           iTermLineAttribute lineAttribute,
                                           // out parameters:
                                           iTermCachedGlyphKeysBuffer *buf,
                                           iTermMetalGlyphAttributes *attributes,
                                           int *drawableGlyphsPtr,
                                           BOOL *hasUnderlineOrStrikethroughPtr,
                                           // Set when the row contains a cell whose drawn output can change
                                           // while its content identity does NOT: a blink-phase cell (its
                                           // drawability tracks _blinkingItemsVisible, deliberately excluded
                                           // from both cache keys) or a kitty virtual placeholder (whose draw
                                           // is looked up in _kittyImageDraws, state not captured by the
                                           // content identity). The caller must not store such a row.
                                           BOOL *rowContentIsVolatilePtr) {
    const BOOL blinkAllowed = self->_configuration->_renderInputs.blinkAllowed;
    const BOOL useNativePowerlineGlyphs = self->_configuration->_renderInputs.useNativePowerlineGlyphs;
    // The volatile-row scan only feeds the store path, so skip it entirely when the
    // cache is disabled (the default) to keep it out of the innermost glyph loop.
    const BOOL trackVolatile = (self->_rowOutputCache != nil);
    *rowContentIsVolatilePtr = NO;
    const int *bidiLUT = [bidiInfo lut];
    const int bidiLUTLength = bidiInfo.numberOfCells;
    int asIndex = -1;
    int previousVisualX = -1;
    BOOL lastSelected = NO;
    NSCharacterSet *boxCharacterSet = [iTermBoxDrawingBezierCurveFactory boxDrawingCharactersWithBezierPathsIncludingPowerline:useNativePowerlineGlyphs];
    iTermTextColorKey keys[2];
    iTermTextColorKey *currentColorKey = &keys[0];
    iTermTextColorKey *previousColorKey = &keys[1];
    const BOOL underlineHyperlinks = self->_configuration->_renderInputs.underlineHyperlinks;
    const BOOL darkMode = _configuration->_colorMap.backgroundIsDark;
    int nextAttributedStringLogicalStartIndex = attributedStrings.count > 0 ? [attributedStrings.firstObject sourceColumnRange].location : -1;
    id<iTermAttributedString> attributedString = nil;
    NSInteger gk = 0;
    BOOL haveEmittedAttributedString = NO;
    NSCharacterSet *blockCharacterSet = [iTermBoxDrawingBezierCurveFactory blockDrawingCharacters];
    int previousImageCode = -1;
    VT100GridCoord previousImageCoord = VT100GridCoordMake(-1, -1);
    int lastDrawableGlyph = -1;

    iTermKittyPlaceholderScanner kittyPlaceholderScanner;
    iTermKittyPlaceholderScannerInit(&kittyPlaceholderScanner);

    iTermMetalPerFrameStateCaches caches;
    memset(&caches, 0, sizeof(caches));

    for (int logicalIndex = 0; logicalIndex < width; logicalIndex++) {
        if (trackVolatile &&
            ((blinkAllowed && line[logicalIndex].blink) ||
             (line[logicalIndex].image && line[logicalIndex].virtualPlaceholder))) {
            *rowContentIsVolatilePtr = YES;
        }
        if (attributedStrings && logicalIndex == nextAttributedStringLogicalStartIndex) {
            // Check for an attributed string.
            if (asIndex + 1 < attributedStrings.count) {
                const NSRange columnRange = [attributedStrings[asIndex + 1] sourceColumnRange];
                if (NSLocationInRange(logicalIndex, columnRange)) {
                    // We can use this attributed string.
                    asIndex += 1;
                    nextAttributedStringLogicalStartIndex = NSMaxRange(columnRange);
                    attributedString = attributedStrings[asIndex];
                    haveEmittedAttributedString = NO;
                } else {
                    // There is a gap before the next attributed string.
                    nextAttributedStringLogicalStartIndex = columnRange.location;
                    attributedString = nil;
                }
            } else {
                // We are out of attributed strings.
                nextAttributedStringLogicalStartIndex = -1;
                attributedString = nil;
            }
        }
        int visualX = logicalIndex;
        if (logicalIndex < bidiLUTLength) {
            visualX = bidiLUT[logicalIndex];
        }

        const vector_float4 bgColor = attributes[visualX].backgroundColor;
        // selectedIndexes is in LOGICAL coordinates; testing visualX here gave
        // a glyph the selected background with the unselected foreground on
        // reordered lines (the background path below tests logicalX), which
        // made selected glyphs disappear on the GPU renderer.
        BOOL selected = [selectedIndexes containsIndex:logicalIndex];
        BOOL findMatch = NO;
        if (findMatches && !selected) {
            findMatch = CheckFindMatchAtIndex(findMatches, logicalIndex);
        }
        if (lastSelected && (ScreenCharIsDWC_RIGHT(line[logicalIndex]) || ScreenCharIsDWL_SPACER(line[logicalIndex]))) {
            // If the left half of a DWC (or its preceding char) was selected, extend the selection
            // to the right half and any DWL_SPACERs.
            lastSelected = selected;
            selected = YES;
        } else if (!lastSelected && selected && (ScreenCharIsDWC_RIGHT(line[logicalIndex]) || ScreenCharIsDWL_SPACER(line[logicalIndex]))) {
            // If a DWC_RIGHT or DWL_SPACER is selected but the preceding char is not, un-select it.
            lastSelected = YES;
            selected = NO;
        } else {
            // Normal code path
            lastSelected = selected;
        }
        // Annotation indexes are logical as well; the attribute is still
        // STORED at the visual column, where the cell draws.
        const BOOL annotated = [annotatedIndexes containsIndex:logicalIndex];
        const BOOL inUnderlinedRange = NSLocationInRange(logicalIndex, underlinedRange) || annotated;


        attributes[visualX].annotation = annotated;

        iTermExternalAttribute *ea = eaIndex[logicalIndex];
        iTermURL *url = ea.url;
        NSString *complexString = line[logicalIndex].complexChar ? ScreenCharToStr(&line[logicalIndex]) : nil;
        const BOOL characterIsDrawable = iTermTextDrawingHelperIsCharacterDrawable(&line[logicalIndex],
                                                                                   logicalIndex > 0 ? &line[logicalIndex - 1] : NULL,
                                                                                   line[logicalIndex].complexChar && (complexString != nil),
                                                                                   _configuration->_blinkingItemsVisible,
                                                                                   blinkAllowed,
                                                                                   NO /* preferSpeedToFullLigatureSupport */,
                                                                                   url != nil,
                                                                                   useNativePowerlineGlyphs);
        const BOOL isBoxDrawingCharacter = (characterIsDrawable &&
                                            ((!line[logicalIndex].complexChar &&
                                              line[logicalIndex].code > 127 &&
                                              [boxCharacterSet characterIsMember:line[logicalIndex].code]) ||
                                             (line[logicalIndex].complexChar &&
                                              [boxCharacterSet longCharacterIsMember:[complexString it_firstCharacter]])));
        const BOOL isBlockCharacter = (characterIsDrawable &&
                                       !line[logicalIndex].complexChar &&
                                       line[logicalIndex].code > 127 &&
                                       [blockCharacterSet characterIsMember:line[logicalIndex].code]);
        // Foreground colors
        // Build up a compact key describing all the inputs to a text color
        iTermInitializeColorKey(findMatch,
                                inUnderlinedRange,
                                selected,
                                isBlockCharacter,
                                bgColor,
                                &colorLine[logicalIndex],
                                ea,
                                darkMode,
                                currentColorKey);
        if (logicalIndex > 0 && iTermColorKeysEqual(currentColorKey, previousColorKey)) {
            attributes[visualX].foregroundColor = attributes[previousVisualX].foregroundColor;
        } else {
            vector_float4 textColor = [self textColorForCharacter:&colorLine[logicalIndex]
                                                externalAttribute:ea
                                                             line:row
                                                  backgroundColor:attributes[visualX].unprocessedBackgroundColor
                                                         selected:selected
                                                        findMatch:findMatch
                                                inUnderlinedRange:inUnderlinedRange && !annotated
                                           disableMinimumContrast:isBlockCharacter
                                                           caches:&caches];
            attributes[visualX].foregroundColor = textColor;
            attributes[visualX].foregroundColor.w = 1;
        }
        if (iTermMetalSetUnderline(self,
                                   annotated,
                                   inUnderlinedRange,
                                   underlineHyperlinks,
                                   line,
                                   currentColorKey,
                                   logicalIndex,
                                   visualX,
                                   url,
                                   ea,
                                   attributes)) {
            *hasUnderlineOrStrikethroughPtr = YES;
        }

        // Swap current and previous
        iTermTextColorKey *temp = currentColorKey;
        currentColorKey = previousColorKey;
        previousColorKey = temp;

        if (line[logicalIndex].image) {
            iTermGlyphKeyEmitImage(line,
                                   logicalIndex,
                                   row,
                                   self->_firstVisibleAbsoluteLineNumber + row,
                                   ea,
                                   &kittyPlaceholderScanner,
                                   kittyImageRuns,
                                   self->_kittyPlaceholderDrawIndex,
                                   &previousImageCode,
                                   &previousImageCoord,
                                   imageRuns);
            gk = iTermGlyphKeyEmitPlaceholder(buf, gk, logicalIndex, bidiLUT, bidiLUTLength);
        } else if (attributedString && !isBoxDrawingCharacter && !ScreenCharIsDWL_SPACER(line[logicalIndex]) && !ScreenCharIsDWC_RIGHT(line[logicalIndex])) {
            if (!haveEmittedAttributedString) {
                gk = iTermGlyphKeyEmitDecomposed(buf,
                                                 !!line[logicalIndex].bold,
                                                 !!line[logicalIndex].italic,
                                                 gk,
                                                 logicalIndex,
                                                 attributedString,
                                                 [self useThinStrokesWithAttributes:&attributes[visualX]],
                                                 &positions,
                                                 bidiLUT,
                                                 bidiLUTLength,
                                                 lineAttribute);
                haveEmittedAttributedString = YES;
            }
        } else if (attributes[visualX].underlineStyle != iTermMetalGlyphAttributesUnderlineNone || characterIsDrawable) {
            lastDrawableGlyph = logicalIndex;
            gk = iTermGlyphKeyEmitRegular(buf,
                                          gk,
                                          logicalIndex,
                                          width,
                                          characterIsDrawable,
                                          line,
                                          isBoxDrawingCharacter,
                                          [self useThinStrokesWithAttributes:&attributes[visualX]],
                                          bidiLUT,
                                          bidiLUTLength,
                                          bidiInfo,
                                          lineAttribute,
                                          useNativePowerlineGlyphs);
        } else {
            iTermGlyphKeyEmitPlaceholder(buf, gk, logicalIndex, bidiLUT, bidiLUTLength);
        }
        previousVisualX = visualX;
    }

    *drawableGlyphsPtr = lastDrawableGlyph + 1;
    return gk;
}

// Private queue
- (void)metalGetGlyphKeysData:(iTermGlyphKeyData *)glyphKeysData
                glyphKeyCount:(out NSUInteger *)glyphKeyCountPtr
                   attributes:(iTermMetalGlyphAttributes *)attributes
                    imageRuns:(NSMutableArray<iTermMetalImageRun *> *)imageRuns
               kittyImageRuns:(NSMutableArray<iTermKittyImageRun *> *)kittyImageRuns
                   background:(iTermMetalBackgroundColorRLE *)backgroundRLE
                     rleCount:(int *)rleCount
                    markStyle:(out iTermMarkStyle *)markStylePtr
                   hoverState:(out BOOL *)hoverStatePtr
                lineStyleMark:(out nonnull BOOL *)lineStyleMarkPtr
      lineStyleMarkRightInset:(out nonnull int *)lineStyleMarkRightInsetPtr
                          row:(int)row
                        width:(int)width
                     bidiInfo:(nullable iTermBidiDisplayInfo *)bidiInfo
               drawableGlyphs:(int *)drawableGlyphsPtr
                         date:(out NSDate **)datePtr
               belongsToBlock:(out BOOL *)belongsToBlockPtr
  hasUnderlineOrStrikethrough:(out BOOL *)hasUnderlineOrStrikethroughPtr
               columnGeometry:(out iTermColumnGeometry **)columnGeometryPtr {
    *columnGeometryPtr = nil;
    iTermCachedGlyphKeysBuffer buf = { 0 };
    iTermCachedGlyphKeysBufferInit(&buf, glyphKeysData);
    if (_configuration->_timestampsEnabled) {
        *datePtr = _rows[row]->_date;
    }
    *belongsToBlockPtr = _rows[row]->_belongsToBlock;
    ScreenCharArray *lineData = [_rows[row]->_screenCharLine paddedToAtLeastLength:width];
    ITDebugAssert(lineData != nil);
    NSData *findMatches = _rows[row]->_matches;
    NSIndexSet *selectedIndexes = _rows[row]->_selectedIndexSet;
    NSRange underlinedRange = _rows[row]->_underlinedRange;
    NSIndexSet *annotatedIndexes = _rowToAnnotationRanges[@(row)];
    const BOOL suppressed = VT100GridRangeContains(_linesToSuppressDrawing, row);
    if (suppressed) {
        lineData = [ScreenCharArray emptyLineOfLength:width];
        findMatches = nil;
        selectedIndexes = nil;
        underlinedRange = NSMakeRange(NSNotFound, 0);
        annotatedIndexes = nil;
    }
    const screen_char_t *line = (const screen_char_t *)lineData.line;
    // The cells the text colors come from. This stays the real line when `line` is replaced below
    // by a copy in which the HDR cursor's cell is bold.
    const screen_char_t *const colorLine = line;
    const iTermLineAttribute rowLineAttribute = _rows[row]->_screenCharLine.metadata.lineAttribute;

    // While an HDR box cursor is brighter than white at its Smooth Blink alpha, its character is
    // drawn bold so it stays legible over the bright block. Do it at the source (mark the cell bold and
    // let the normal glyph pipeline resolve weight) so decomposed, regular, and
    // ASCII glyphs all get the same treatment, real bold font if the font has one,
    // otherwise a synthetic strike, independent of whether RTL/ligatures decompose
    // the glyph. This mirrors the legacy renderer.
    // Bolding an empty cell or a plain space changes nothing, so then the row is left alone.
    iTermExternalAttributeIndex *eaIndex = _rows[row]->_eaIndex;
    const BOOL hdrBoldCursorOnRow = (_cursorInfo != nil &&
                                     _cursorInfo.useHDRWhite &&
                                     _hdrCursorBrightEnoughForBold &&
                                     _cursorInfo.cursorVisible &&
                                     !_cursorInfo.frameOnly &&
                                     _cursorInfo.type == CURSOR_BOX &&
                                     _cursorInfo.coord.y == row &&
                                     _cursorLogicalColumn >= 0 &&
                                     _cursorLogicalColumn < width &&
                                     ScreenCharBoldCanChangeDrawing(line[_cursorLogicalColumn],
                                                                    eaIndex[_cursorLogicalColumn].url != nil));

    // Laid out from the row's content before the HDR cursor cell is made bold below, so the
    // cursor doesn't move the words around it. The legacy renderer chooses rows with the same
    // predicate. The range is kept for shaping below; making a cell bold doesn't change it.
    NSRange complexRange = NSMakeRange(NSNotFound, 0);
    BOOL haveComplexRange = NO;
    if (iTermNaturalWidthLayoutAppliesToRow(_configuration->_naturalWidthComplexScripts,
                                            bidiInfo != nil,
                                            rowLineAttribute)) {
        complexRange = iTermRangeOfCellsNeedingShaping(line, width);
        haveComplexRange = YES;
        if (complexRange.location != NSNotFound) {
            *columnGeometryPtr = [_attributedStringBuilder naturalWidthGeometryForLine:line
                                                                                 width:width
                                                                          complexRange:complexRange
                                                                    externalAttributes:eaIndex];
        }
    }
    iTermColumnGeometry *columnGeometry = *columnGeometryPtr;
    if (columnGeometry) {
        // The cursors follow the row's geometry, as in the legacy renderer.
        if (row == _cursorInfo.coord.y) {
            [_cursorInfo setColumnGeometry:columnGeometry line:line width:width];
        }
        const VT100GridCoord copyModeCoord = _cursorInfo.copyModeCursorCoord;
        if (_cursorInfo.copyMode && row == copyModeCoord.y) {
            _cursorInfo.copyModeColumnShift = [columnGeometry xForColumn:copyModeCoord.x] - copyModeCoord.x * columnGeometry.cellWidth;
        }
        // Marked text is already in the row, so its cursor follows the geometry too.
        const VT100GridCoord imeCoord = _imeInfo.cursorCoord;
        if (_imeInfo && row == imeCoord.y) {
            _imeInfo.columnShift = [columnGeometry xForColumn:imeCoord.x] - imeCoord.x * columnGeometry.cellWidth;
        }
    }

    *hoverStatePtr =_rows[row]->_hoverState;
    *markStylePtr = [_rows[row]->_markStyle intValue];
    *lineStyleMarkPtr = _rows[row]->_lineStyleMark;
    *lineStyleMarkRightInsetPtr = _rows[row]->_lineStyleMarkRightInset;

    // Per-row output cache. A row is cacheable only when nothing outside its
    // content identity + config generation can affect the built blobs: no
    // per-row overlay (selection, find match, semantic-history underline, or
    // annotation), not suppressed, and a real (non-sentinel) content identity.
    // The box-cursor text-color tweak below is a per-frame effect applied on top
    // of the cached attributes, so it does not make a row uncacheable.
    // A row with the HDR cursor's bold character is neither looked up nor stored,
    // so every cached row is built from the plain line. That matters because the
    // bold decision changes during a Smooth Blink fade while the row's content,
    // and so its cache key, stays the same.
    // The "no underline" sentinel is a zero LENGTH, not a NSNotFound location:
    // underlinedRangeOnLine: returns NSMakeRange(0, 0) for an un-underlined row,
    // and the build decides to underline via NSLocationInRange (length-based).
    const BOOL hasOverlay = (selectedIndexes.count > 0 ||
                             findMatches != nil ||
                             underlinedRange.length > 0 ||
                             annotatedIndexes.count > 0);
    // The cache doesn't store a row's column geometry, so a row with one always rebuilds.
    const BOOL cacheable = (_rowOutputCache != nil &&
                            *columnGeometryPtr == nil &&
                            !suppressed &&
                            !hasOverlay &&
                            !hdrBoldCursorOnRow &&
                            _rows[row]->_contentIdentity.generation != iTermRowContentGenerationUncacheable);
    iTermRowCacheKey cacheKey;
    if (cacheable) {
        memset(&cacheKey, 0, sizeof(cacheKey));
        cacheKey.configGeneration = _configuration->_configGeneration;
        cacheKey.contentIdentity = _rows[row]->_contentIdentity;
        NSUInteger hitGlyphKeyCount = 0;
        int hitRles = 0;
        int hitDrawableGlyphs = 0;
        BOOL hitUnderline = NO;
        if ([_rowOutputCache lookup:&cacheKey
                          glyphKeys:glyphKeysData
                         attributes:attributes
                         background:backgroundRLE
                      glyphKeyCount:&hitGlyphKeyCount
                           rleCount:&hitRles
                     drawableGlyphs:&hitDrawableGlyphs
        hasUnderlineOrStrikethrough:&hitUnderline]) {
            _rowCacheHits++;
            *glyphKeyCountPtr = hitGlyphKeyCount;
            *rleCount = hitRles;
            *drawableGlyphsPtr = hitDrawableGlyphs;
            *hasUnderlineOrStrikethroughPtr = hitUnderline;
            [self applyBoxCursorTextColorTweakForRow:row width:width attributes:attributes];
            [self applyBoxCursorThinStrokesToGlyphKeys:(iTermMetalGlyphKey *)glyphKeysData.mutableBytes
                                                 count:hitGlyphKeyCount
                                                   row:row
                                                 width:width
                                            attributes:attributes];
            return;
        }
        _rowCacheMisses++;
    }

    // Substitute a bold copy of the cursor cell so the glyph is built bold. Kept
    // local and freed below; the row is uncacheable (see hdrBoldCursorOnRow) so
    // this per-frame edit is never stored. We copy rather than set/restore the bit
    // in place because lineData may be the shared per-frame snapshot
    // (paddedToAtLeastLength returns self when already wide enough); an in-place
    // edit could corrupt it or a concurrent read. This is an O(width) copy per
    // frame while the character is bold, acceptable for one cursor row.
    screen_char_t *hdrBoldLine = NULL;
    if (hdrBoldCursorOnRow) {
        // lineData is paddedToAtLeastLength:width, so its buffer covers the full
        // drawn range; copy that many cells. The line is in logical order, so the cursor's
        // cell is at its logical column, which differs from the column where it is displayed
        // on a line with right-to-left text.
        hdrBoldLine = ScreenCharLineCopyWithBoldCursorCell(line,
                                                           (size_t)lineData.length,
                                                           _cursorLogicalColumn,
                                                           _cursorInfo.doubleWidth);
        line = hdrBoldLine;
    }

    vector_float4 unprocessedBackgroundColors[width];

    int rles = iTermGetMetalBackgroundColors(self,
                                             line,
                                             backgroundRLE,
                                             attributes,
                                             unprocessedBackgroundColors,
                                             width,
                                             selectedIndexes,
                                             findMatches,
                                             _configuration->_colorMap,
                                             eaIndex,
                                             bidiInfo,
                                             rowLineAttribute);
    *rleCount = rles;

    CTVector(CGFloat) positions;
    CTVectorCreate(&positions, width);

    NSMutableArray<id<iTermAttributedString>> *allAttributedStrings = nil;

    const BOOL shapeWholeRow = (bidiInfo || _configuration->_renderInputs.ligaturesEnabled);
    // Otherwise only the cells from the first to the last character in a script whose shaping
    // spans cells (a Devanagari conjunct) are shaped. The rest of the row, and every row without
    // such characters, keeps the per-cell path. With the row output cache off (the default) a
    // shaped range is rebuilt every frame; Core Text's layout is cached, but building the
    // attributed string and aligning its glyphs are not.
    if (!shapeWholeRow && !haveComplexRange) {
        complexRange = iTermRangeOfCellsNeedingShaping(line, width);
    }
    const BOOL shapeComplexRange = (!shapeWholeRow && complexRange.location != NSNotFound);
    if (shapeWholeRow || shapeComplexRange) {
        allAttributedStrings = [NSMutableArray array];

        // On a bidi line, build the whole row in ONE call instead of one call
        // per background-color run. Each call shapes its range independently,
        // so per-run calls sever Arabic cursive joining wherever the background
        // changes: a selection or SGR background split «کاملاً» into final and
        // isolated letter forms on the Metal renderer. The colors the builder
        // resolves depend on the background (minimum contrast, faint blending),
        // but this path ignores them: glyph tinting is per cell from the
        // attributes buffer. Only the shaping matters, so one representative
        // background color is fine.
        // A complex-script range is likewise built in one call, so a background change inside a
        // word doesn't split a conjunct between two separately shaped strings.
        const BOOL singleCall = (bidiInfo || shapeComplexRange);
        const int rleCountForStrings = (singleCall && rles > 0) ? 1 : rles;
        for (int i = 0; i < rleCountForStrings; i++) {
            const iTermMetalBackgroundColorRLE *bgrle = &backgroundRLE[i];
            NSColor *bgColor = [NSColor colorWithDisplayP3Red:bgrle->color.x
                                                        green:bgrle->color.y
                                                         blue:bgrle->color.z
                                                        alpha:bgrle->color.w];
            NSRange modelRange;
            NSRange visualRange;
            if (bidiInfo) {
                modelRange = NSMakeRange(0, width);
                visualRange = modelRange;
            } else if (shapeComplexRange) {
                modelRange = complexRange;
                visualRange = complexRange;
            } else {
                modelRange = NSMakeRange(bgrle->logicalOrigin, bgrle->count);
                visualRange = NSMakeRange(bgrle->origin, bgrle->count);
            }
            iTermBackgroundColorRun run = {
                .modelRange = modelRange,
                .visualRange = visualRange,
                .bgColor = line[bgrle->origin].backgroundColor,
                .bgGreen = line[bgrle->origin].bgGreen,
                .bgBlue = line[bgrle->origin].bgBlue,
                .bgColorMode = line[bgrle->origin].backgroundColorMode,
                // selectedIndexes and findMatches are both logical; bgrle->origin
                // is a visual column, so test bgrle->logicalOrigin for each.
                .selected = [selectedIndexes containsIndex:bgrle->logicalOrigin],
                .isMatch = (findMatches &&
                            !run.selected &&
                            CheckFindMatchAtIndex(findMatches, bgrle->logicalOrigin)),
                .beneathFaintText = line[bgrle->origin].faint
            };
            NSArray<id<iTermAttributedString>> *attributedStrings =
                [_attributedStringBuilder attributedStringsForLine:line
                                                          bidiInfo:bidiInfo
                                                externalAttributes:eaIndex
                                                             range:run.modelRange
                                                   hasSelectedText:selectedIndexes.count > 0
                                                   backgroundColor:bgColor
                                                    forceTextColor:nil
                                                          colorRun:&run
                                                       findMatches:findMatches
                                                   underlinedRange:underlinedRange
                                                         positions:&positions];

            [allAttributedStrings addObjectsFromArray:attributedStrings];
        }
    }

    *hasUnderlineOrStrikethroughPtr = NO;
    BOOL rowContentIsVolatile = NO;
    *glyphKeyCountPtr = iTermEmitGlyphsAndSetAttributes(self,
                                                        line,
                                                        colorLine,
                                                        row,
                                                        width,
                                                        allAttributedStrings,
                                                        positions,
                                                        bidiInfo,
                                                        selectedIndexes,
                                                        annotatedIndexes,
                                                        findMatches,
                                                        underlinedRange,
                                                        eaIndex,
                                                        _configuration,
                                                        kittyImageRuns,
                                                        imageRuns,
                                                        rowLineAttribute,
                                                        &buf,
                                                        attributes,
                                                        drawableGlyphsPtr,
                                                        hasUnderlineOrStrikethroughPtr,
                                                        &rowContentIsVolatile);

    // Store the freshly built blobs BEFORE the box-cursor tweak, which is a
    // per-frame overlay that must not be baked into the cached attributes. Rows
    // that produced image runs are skipped: the blobs alone don't reproduce the
    // image draws, so such a row must always rebuild. Rows with volatile content
    // (a blink-phase cell or a kitty virtual placeholder) are likewise skipped so
    // the cache never freezes blinking text or hides a late-arriving image.
    if (cacheable &&
        imageRuns.count == 0 &&
        kittyImageRuns.count == 0 &&
        !rowContentIsVolatile) {
        [_rowOutputCache store:&cacheKey
                     glyphKeys:glyphKeysData.mutableBytes
               glyphKeysLength:*glyphKeyCountPtr * sizeof(iTermMetalGlyphKey)
                    attributes:attributes
              attributesLength:(size_t)width * sizeof(iTermMetalGlyphAttributes)
                    background:backgroundRLE
              backgroundLength:(size_t)*rleCount * sizeof(iTermMetalBackgroundColorRLE)
                 glyphKeyCount:*glyphKeyCountPtr
                      rleCount:*rleCount
                drawableGlyphs:*drawableGlyphsPtr
   hasUnderlineOrStrikethrough:*hasUnderlineOrStrikethroughPtr];
    }

    [self applyBoxCursorTextColorTweakForRow:row width:width attributes:attributes];
    [self applyBoxCursorThinStrokesToGlyphKeys:(iTermMetalGlyphKey *)glyphKeysData.mutableBytes
                                         count:*glyphKeyCountPtr
                                           row:row
                                         width:width
                                    attributes:attributes];
    CTVectorDestroy(&positions);
    if (hdrBoldLine) {
        free(hdrBoldLine);
    }
}

// Tweaks the text color for the cell(s) under a box cursor. This is a
// per-frame effect (it depends on the cursor position and fade animation,
// not the row's content), so it is applied after both a cache hit and a
// fresh build.
- (void)applyBoxCursorTextColorTweakForRow:(int)row
                                     width:(int)width
                                attributes:(iTermMetalGlyphAttributes *)attributes {
    if (!(row == _cursorInfo.coord.y &&
          _cursorInfo.type == CURSOR_BOX &&
          _cursorInfo.cursorVisible &&
          !_cursorInfo.frameOnly)) {
        return;
    }
    vector_float4 cursorTextColor;
    if (_cursorInfo.shouldDrawText) {
        cursorTextColor = _cursorInfo.textColor;
    } else if (_configuration->_renderInputs.reverseVideo) {
        cursorTextColor = VectorForColor([_configuration->_colorMap colorForKey:kColorMapBackground],
                                         _configuration->_colorSpace);
    } else {
        cursorTextColor = [self vectorColorForCode:ALTSEM_CURSOR
                                             green:0
                                              blue:0
                                         colorMode:ColorModeAlternate
                                              bold:NO
                                             faint:NO
                                      isBackground:NO];
    }
    cursorTextColor.w = 1;

    // During a smooth slide the box only partially covers one or two adjacent
    // columns, so crossfade each covered column's foreground toward
    // cursorTextColor in proportion to its coverage (scaled by the smooth
    // blink fade). At rest this is coord.x with full coverage, which reduces
    // to a flat assignment. The driver crossfades the backgrounds to match.
    //
    // Each covered column's normal color is also recorded. The text renderer
    // draws glyphs in these columns in their normal color and recolors only
    // the pixels inside the cursor box, so a glyph that extends past its cell
    // (like a ligature) takes the cursor color only inside the box. The
    // attributes still get the crossfaded color because underlines and
    // antialiasing backgrounds use it. Issue 13203.
    const CGFloat fade = _cursorInfo.fadeAlpha;
    __block CGFloat bestCoverage = 0;
    __block vector_float4 boxNormalTextColor = cursorTextColor;
    [_cursorInfo enumerateBoxCoverageInRowOfWidth:width block:^(int x, CGFloat coverage) {
        const CGFloat t = coverage * fade;
        vector_float4 normal = attributes[x].foregroundColor;
        normal.w = 1;
        [self->_cursorInfo recordNormalTextColor:normal forColumn:x];
        if (coverage > bestCoverage) {
            bestCoverage = coverage;
            boxNormalTextColor = normal;
        }
        attributes[x].foregroundColor = simd_mix(normal, cursorTextColor, simd_make_float4(t, t, t, t));
    }];
    if (bestCoverage > 0) {
        // Inside the box, text is crossfaded only by the blink fade. While
        // sliding over columns with different colors, the most-covered
        // column's normal color stands in for all of them.
        _cursorInfo.boxTextColor = simd_mix(boxNormalTextColor, cursorTextColor, simd_make_float4(fade, fade, fade, fade));
        _cursorInfo.recolorsText = YES;
    }
}

- (BOOL)useThinStrokesWithAttributes:(iTermMetalGlyphAttributes *)attributes {
    return [iTermBoxCursorThinStrokes useThinStrokesWithSetting:_configuration->_renderInputs.thinStrokes
                                                       isRetina:_configuration->_renderInputs.isRetina
                                                     background:attributes->backgroundColor
                                                     foreground:attributes->foregroundColor];
}

// The glyph keys of the cursor's row were built with thin strokes decided from the cells' own
// colors. A filled block cursor changes the colors of the cells it covers afterwards (the text
// color above, the background in the driver), so the thin strokes of the glyphs in those cells
// are decided again from the colors the cursor gives them: the text color crossfaded above and
// the cell's background crossfaded toward the cursor's color, as the driver crossfades it. The
// legacy renderer draws the character on its cursor against the same colors; the thin strokes
// rule applied to them is this renderer's own.
- (void)applyBoxCursorThinStrokesToGlyphKeys:(iTermMetalGlyphKey *)glyphKeys
                                       count:(NSUInteger)count
                                         row:(int)row
                                       width:(int)width
                                  attributes:(const iTermMetalGlyphAttributes *)attributes {
    if (!(row == _cursorInfo.coord.y &&
          _cursorInfo.type == CURSOR_BOX &&
          _cursorInfo.cursorVisible &&
          !_cursorInfo.frameOnly)) {
        return;
    }
    int columns[iTermBoxCursorMaxColumns];
    float coverages[iTermBoxCursorMaxColumns];
    int *columnsPointer = columns;
    float *coveragesPointer = coverages;
    __block int columnCount = 0;
    [_cursorInfo enumerateBoxCoverageInRowOfWidth:width block:^(int x, CGFloat coverage) {
        if (columnCount >= iTermBoxCursorMaxColumns) {
            return;
        }
        columnsPointer[columnCount] = x;
        coveragesPointer[columnCount] = coverage;
        columnCount += 1;
    }];
    NSColor *cursorColor = _cursorInfo.cursorColor;
    [iTermBoxCursorThinStrokes applyToGlyphKeys:glyphKeys
                                          count:count
                                        columns:columns
                                      coverages:coverages
                                    columnCount:columnCount
                                           fade:_cursorInfo.fadeAlpha
                                    cursorColor:simd_make_float4(cursorColor.redComponent,
                                                                 cursorColor.greenComponent,
                                                                 cursorColor.blueComponent,
                                                                 1)
                                   cursorColumn:_cursorInfo.coord.x
                           cursorCellBackground:_cursorInfo.backgroundColor
                                     attributes:attributes
                                        setting:_configuration->_renderInputs.thinStrokes
                                       isRetina:_configuration->_renderInputs.isRetina];
}

- (vector_float4)selectionColorForCurrentFocus {
    if (_configuration->_renderInputs.isFrontTextView) {
        return VectorForColor([_configuration->_colorMap processedBackgroundColorForBackgroundColor:[_configuration->_colorMap colorForKey:kColorMapSelection]],
                              _configuration->_colorSpace);
    } else {
        return _configuration->_renderInputs.unfocusedSelectionColor;
    }
}

- (vector_float4)unprocessedColorForBackgroundColorKey:(iTermBackgroundColorKey *)colorKey
                                             isDefault:(BOOL *)isDefault {
    vector_float4 color = { 0, 0, 0, 0 };
    CGFloat alpha = _configuration->_renderInputs.transparencyAlpha;
    *isDefault = NO;
    if (colorKey->selected) {
        color = [self selectionColorForCurrentFocus];
        if (_configuration->_renderInputs.transparencyAffectsOnlyDefaultBackgroundColor) {
            alpha = 1;
        }
    } else if (colorKey->image) {
        // Recurse to get the default background color
        iTermBackgroundColorKey temp = {
            .bgColor = ALTSEM_DEFAULT,
            .bgGreen = 0,
            .bgBlue = 0,
            .bgColorMode = ColorModeAlternate,
            .selected = NO,
            .isMatch = NO,
            .image = NO,
        };
        return [self unprocessedColorForBackgroundColorKey:&temp isDefault:isDefault];
    } else if (colorKey->isMatch) {
        color = VectorForColor([_configuration->_colorMap colorForKey:kColorMapMatch],
                              _configuration->_colorSpace);
    } else {
        const BOOL defaultBackground = (colorKey->bgColor == ALTSEM_DEFAULT &&
                                        colorKey->bgColorMode == ColorModeAlternate);
        // When set in preferences, applies alpha only to the defaultBackground
        // color, useful for keeping Powerline segments opacity(background)
        // consistent with their seperator glyphs opacity(foreground).
        if (_configuration->_renderInputs.transparencyAffectsOnlyDefaultBackgroundColor && !defaultBackground) {
            alpha = 1;
        }
        if (_configuration->_renderInputs.reverseVideo && defaultBackground) {
            // Reverse video is only applied to default background-
            // color chars.
            color = [self vectorColorForCode:ALTSEM_DEFAULT
                                       green:0
                                        blue:0
                                   colorMode:ColorModeAlternate
                                        bold:NO
                                       faint:NO
                                isBackground:NO];
        } else {
            *isDefault = defaultBackground;
            // Use the regular background color.
            color = [self vectorColorForCode:colorKey->bgColor
                                       green:colorKey->bgGreen
                                        blue:colorKey->bgBlue
                                   colorMode:colorKey->bgColorMode
                                        bold:NO
                                       faint:NO
                                isBackground:YES];
            if (*isDefault) {
                alpha = 0;
            }
        }
    }
    color.w = alpha;
    return color;
}

- (vector_float4)vectorColorForCode:(int)theIndex
                              green:(int)green
                               blue:(int)blue
                          colorMode:(ColorMode)theMode
                               bold:(BOOL)isBold
                              faint:(BOOL)isFaint
                       isBackground:(BOOL)isBackground {
    iTermColorMapKey key = [self colorMapKeyForCode:theIndex
                                              green:green
                                               blue:blue
                                          colorMode:theMode
                                               bold:isBold
                                       isBackground:isBackground];
    if (isBackground) {
        return [_configuration->_colorMap fastColorForKey:key colorSpace:_configuration->_colorSpace];
    } else {
        vector_float4 color = [_configuration->_colorMap fastColorForKey:key colorSpace:_configuration->_colorSpace];
        if (isFaint) {
            // TODO: I think this is wrong and the color components need premultiplied alpha.
            color.w = _configuration->_colorMap.faintTextAlpha;
        }
        return color;
    }
}

- (iTermColorMapKey)colorMapKeyForCode:(int)theIndex
                                 green:(int)green
                                  blue:(int)blue
                             colorMode:(ColorMode)theMode
                                  bold:(BOOL)isBold
                          isBackground:(BOOL)isBackground {
    BOOL isBackgroundForDefault = isBackground;
    switch (theMode) {
        case ColorModeAlternate:
            switch (theIndex) {
                case ALTSEM_SELECTED:
                    if (isBackground) {
                        return kColorMapSelection;
                    } else {
                        return kColorMapSelectedText;
                    }
                case ALTSEM_CURSOR:
                    if (isBackground) {
                        return kColorMapCursor;
                    } else {
                        return kColorMapCursorText;
                    }
                case ALTSEM_SYSTEM_MESSAGE:
                    return [_configuration->_colorMap keyForSystemMessageForBackground:isBackground];
                case ALTSEM_REVERSED_DEFAULT:
                    isBackgroundForDefault = !isBackgroundForDefault;
                    // Fall through.
                case ALTSEM_DEFAULT:
                    if (isBackgroundForDefault) {
                        return kColorMapBackground;
                    } else {
                        if (isBold && _configuration->_renderInputs.useCustomBoldColor) {
                            return kColorMapBold;
                        } else {
                            return kColorMapForeground;
                        }
                    }
            }
            break;
        case ColorMode24bit:
            return [iTermColorMap keyFor8bitRed:theIndex green:green blue:blue];
        case ColorModeExternal:
            // Reached only when the renderer didn't pre-resolve via the EA;
            // fall back to keying on the cell's stored light variant.
            return [iTermColorMap keyFor8bitRed:theIndex green:green blue:blue];
        case ColorModeNormal:
            // Render bold text as bright. The spec (ECMA-48) describes the intense
            // display setting (esc[1m) as "bold or bright". We make it a
            // preference.
            if (isBold &&
                _configuration->_renderInputs.brightenBold &&
                (theIndex < 8) &&
                !isBackground) { // Only colors 0-7 can be made "bright".
                theIndex |= 8;  // set "bright" bit.
            }
            return kColorMap8bitBase + (theIndex & 0xff);
    }
    ITAssertWithMessage(ok, @"Bogus color mode %d", (int)theMode);
    return kColorMapInvalid;
}

- (id)metalASCIICreationIdentifierWithOffset:(CGSize)asciiOffset {
    return @{ @"font": _configuration->_fontTable.uniqueIdentifier ?: [NSNull null],
              @"useBold": @(_configuration->_useBoldFont),
              @"useItalic": @(_configuration->_useItalicFont),
              @"asciiAntialiased": @(_configuration->_asciiAntialias),
              @"nonasciiAntialiased": @(_configuration->_nonasciiAntialias),
              @"asciiOffset": @(asciiOffset), };
}

- (nullable NSDictionary<NSNumber *, iTermCharacterBitmap *> *)metalImagesForGlyphKey:(iTermMetalGlyphKey *)glyphKey
                                                                          asciiOffset:(CGSize)asciiOffset
                                                                                 size:(CGSize)size
                                                                                scale:(CGFloat)scale
                                                                                emoji:(nonnull BOOL *)emoji {
    switch (glyphKey->type) {
        case iTermMetalGlyphTypeRegular:
            return [self imagesForRegularGlyphKey:glyphKey
                                      asciiOffset:asciiOffset
                                             size:size
                                            scale:scale
                                            emoji:emoji];
        case iTermMetalGlyphTypeDecomposed:
            return [self imagesForDecomposedGlyphKey:glyphKey
                                                size:size
                                               scale:scale
                                               emoji:emoji];
    }
}

- (nullable NSDictionary<NSNumber *, iTermCharacterBitmap *> *)imagesForDecomposedGlyphKey:(iTermMetalGlyphKey *)glyphKey
                                                                                      size:(CGSize)size
                                                                                     scale:(CGFloat)scale
                                                                                     emoji:(nonnull BOOL *)emoji {
    const BOOL bold = !!(glyphKey->typeface & iTermMetalGlyphKeyTypefaceBold);
    const BOOL italic = !!(glyphKey->typeface & iTermMetalGlyphKeyTypefaceItalic);
    const BOOL isDoubleWidth = iTermLineAttributeIsDoubleWidth(glyphKey->lineAttribute);
    // Larger radius for double-width so 2x-scaled glyphs have room to overflow.
    const int radius = isDoubleWidth ? iTermTextureMapMaxCharacterParts : (iTermTextureMapMaxCharacterParts / 2);
    iTermCharacterSourceDescriptor *descriptor =
    [iTermCharacterSourceDescriptor characterSourceDescriptorWithFontTable:_configuration->_fontTable
                                                               asciiOffset:CGSizeZero
                                                                 glyphSize:size
                                                                  cellSize:_configuration->_cellSize
                                                    cellSizeWithoutSpacing:_configuration->_cellSizeWithoutSpacing
                                                                     scale:scale
                                                               useBoldFont:_configuration->_useBoldFont
                                                             useItalicFont:_configuration->_useItalicFont
                                                          usesNonAsciiFont:_configuration->_renderInputs.useNonAsciiFont
                                                          asciiAntiAliased:_configuration->_asciiAntialias
                                                       nonAsciiAntiAliased:_configuration->_nonasciiAntialias];
    iTermCharacterSourceAttributes *attributes =
    [iTermCharacterSourceAttributes characterSourceAttributesWithThinStrokes:glyphKey->thinStrokes
                                                                        bold:bold
                                                                      italic:italic];
    CGContextRef ctx = (isDoubleWidth && _metalContextDoubleWidth) ? _metalContextDoubleWidth : _metalContext;
    iTermCharacterSource *characterSource =
    [[iTermCharacterSource alloc] initWithFontID:glyphKey->payload.decomposed.fontID
                                        fakeBold:glyphKey->payload.decomposed.fakeBold
                                      fakeItalic:glyphKey->payload.decomposed.fakeItalic
                                     glyphNumber:glyphKey->payload.decomposed.glyphNumber
                                        position:glyphKey->payload.decomposed.position
                                      descriptor:descriptor
                                      attributes:attributes
                                          radius:radius
                                   lineAttribute:glyphKey->lineAttribute
                                         context:ctx];
    if (characterSource == nil) {
        return nil;
    }
    NSMutableDictionary<NSNumber *, iTermCharacterBitmap *> *result = [NSMutableDictionary dictionary];
    [characterSource.parts enumerateObjectsUsingBlock:^(NSNumber * _Nonnull partNumber, NSUInteger idx, BOOL * _Nonnull stop) {
        int part = partNumber.intValue;
        result[partNumber] = [characterSource bitmapForPart:part];
    }];
    if (emoji) {
        *emoji = characterSource.isEmoji;
    }
    return result;
}

- (nullable NSDictionary<NSNumber *, iTermCharacterBitmap *> *)imagesForRegularGlyphKey:(iTermMetalGlyphKey *)glyphKey
                                                                            asciiOffset:(CGSize)asciiOffset
                                                                                   size:(CGSize)size
                                                                                  scale:(CGFloat)scale
                                                                                  emoji:(nonnull BOOL *)emoji {
    const BOOL bold = !!(glyphKey->typeface & iTermMetalGlyphKeyTypefaceBold);
    const BOOL italic = !!(glyphKey->typeface & iTermMetalGlyphKeyTypefaceItalic);
    const BOOL isAscii = !glyphKey->payload.regular.isComplex && (glyphKey->payload.regular.code < 128);
    const BOOL isDoubleWidth = iTermLineAttributeIsDoubleWidth(glyphKey->lineAttribute);
    // Larger radius for double-width so 2x-scaled glyphs have room to overflow.
    const int radius = isDoubleWidth ? iTermTextureMapMaxCharacterParts : (iTermTextureMapMaxCharacterParts / 2);
    iTermCharacterSourceDescriptor *descriptor =
    [iTermCharacterSourceDescriptor characterSourceDescriptorWithFontTable:_configuration->_fontTable
                                                               asciiOffset:asciiOffset
                                                                 glyphSize:size
                                                                  cellSize:_configuration->_cellSize
                                                    cellSizeWithoutSpacing:_configuration->_cellSizeWithoutSpacing
                                                                     scale:scale
                                                               useBoldFont:_configuration->_useBoldFont
                                                             useItalicFont:_configuration->_useItalicFont
                                                          usesNonAsciiFont:_configuration->_renderInputs.useNonAsciiFont
                                                          asciiAntiAliased:_configuration->_asciiAntialias
                                                       nonAsciiAntiAliased:_configuration->_nonasciiAntialias];
    iTermCharacterSourceAttributes *attributes =
    [iTermCharacterSourceAttributes characterSourceAttributesWithThinStrokes:glyphKey->thinStrokes
                                                                        bold:bold
                                                                      italic:italic];
    NSString *string = CharToStr(glyphKey->payload.regular.code, glyphKey->payload.regular.isComplex);
    if (glyphKey->payload.regular.combiningSuccessor) {
        const unichar successor = glyphKey->payload.regular.combiningSuccessor;
        const BOOL currentIsSpacingMark = (glyphKey->payload.regular.isComplex &&
                                           ComplexCharCodeIsSpacingCombiningMark(glyphKey->payload.regular.code));
        if (ComplexCharCodeIsSpacingCombiningMark(successor) && !currentIsSpacingMark) {
            // Append the successor cell's spacing combining mark, provided it has a predecessor.
            NSString *successorString = CharToStr(successor, YES);
            string = [string stringByAppendingString:successorString];
        }
    }
    CGContextRef ctx = (isDoubleWidth && _metalContextDoubleWidth) ? _metalContextDoubleWidth : _metalContext;
    iTermCharacterSource *characterSource =
    [[iTermCharacterSource alloc] initWithCharacter:string
                                         descriptor:descriptor
                                         attributes:attributes
                                         boxDrawing:glyphKey->payload.regular.boxDrawing
                                             radius:radius
                           useNativePowerlineGlyphs:_configuration->_renderInputs.useNativePowerlineGlyphs
                                      lineAttribute:glyphKey->lineAttribute
                                            context:ctx];
    if (characterSource == nil) {
        return nil;
    }
    NSMutableDictionary<NSNumber *, iTermCharacterBitmap *> *result = [NSMutableDictionary dictionary];
    [characterSource.parts enumerateObjectsUsingBlock:^(NSNumber * _Nonnull partNumber, NSUInteger idx, BOOL * _Nonnull stop) {
        int part = partNumber.intValue;
        if (isAscii && !isDoubleWidth &&
            part != iTermImagePartFromDeltas(0, 0) &&
            part != iTermImagePartFromDeltas(-1, 0) &&
            part != iTermImagePartFromDeltas(1, 0)) {
            return;
        }
        result[partNumber] = [characterSource bitmapForPart:part];
    }];
    if (emoji) {
        *emoji = characterSource.isEmoji;
    }
    return result;
}

- (void)metalGetUnderlineDescriptorsForASCII:(out iTermMetalUnderlineDescriptor *)ascii
                                    nonASCII:(out iTermMetalUnderlineDescriptor *)nonAscii
                               strikethrough:(out iTermMetalUnderlineDescriptor *)strikethrough {
    *ascii = _configuration->_asciiUnderlineDescriptor;
    *nonAscii = _configuration->_nonAsciiUnderlineDescriptor;
    *strikethrough = _configuration->_strikethroughUnderlineDescriptor;
}

// Use 24-bit color to set the text and background color of a cell.
- (void)setTextColor:(vector_float4)textColor
     backgroundColor:(vector_float4)backgroundColor
             atCoord:(VT100GridCoord)coord
               lines:(screen_char_t *)lines
            gridSize:(VT100GridSize)gridSize {
    if (coord.x < 0 || coord.y < 0 || coord.x >= gridSize.width || coord.y >= gridSize.height) {
        return;
    }
    screen_char_t *c = &lines[coord.x + coord.y * (gridSize.width + 1)];
    c->foregroundColorMode = ColorMode24bit;
    c->foregroundColor = textColor.x * 255;
    c->fgGreen = textColor.y * 255;
    c->fgBlue = textColor.z * 255;

    c->backgroundColorMode = ColorMode24bit;
    c->backgroundColor = backgroundColor.x * 255;
    c->bgGreen = backgroundColor.y * 255;
    c->bgBlue = backgroundColor.z * 255;
}

- (void)setDebugString:(NSString *)debugString {
    NSMutableData *mutableData NS_VALID_UNTIL_END_OF_SCOPE;
    mutableData = [_rows[0]->_screenCharLine mutableLineData];
    screen_char_t *line = (screen_char_t *)mutableData.mutableBytes;
    for (int i = 0, o = MAX(0, _configuration->_gridSize.width - (int)debugString.length);
         i < debugString.length && o < _configuration->_gridSize.width;
         i++, o++) {
        [self setTextColor:simd_make_float4(1, 0, 1, 1)
           backgroundColor:simd_make_float4(0.1, 0.1, 0.1, 1)
                   atCoord:VT100GridCoordMake(o, 0)
                     lines:line
                  gridSize:_configuration->_gridSize];
        line[o].code = [debugString characterAtIndex:i];
    }
    _rows[0]->_screenCharLine = [[ScreenCharArray alloc] initWithData:mutableData
                                                             metadata:_rows[0]->_screenCharLine.metadata
                                                         continuation:_rows[0]->_screenCharLine.continuation];
    // The FPS meter text replaces row 0's content but not its content identity, and
    // it changes every frame, so mark the row uncacheable (like the offscreen
    // command line and IME marked text). Otherwise the per-row cache serves the
    // stale underlying row and the meter is hidden -- reliably so when row 0 is a
    // stable scrollback line that is already cached.
    _rows[0]->_contentIdentity.generation = iTermRowContentGenerationUncacheable;
}

- (id)screenCharArrayForRow:(int)y {
    return _rows[y]->_screenCharLine;
}

- (CGRect)containerRect {
    return _containerRect;
}

- (NSRect)adjustedDocumentVisibleRect {
    return _adjustedDocumentVisibleRect;
}

- (long long)totalScrollbackOverflow {
    return _totalScrollbackOverflow;
}

- (CGRect)relativeFrame {
    return NSMakeRect(_relativeFrame.origin.x,
                      1 - _relativeFrame.size.height - _relativeFrame.origin.y,
                      _relativeFrame.size.width,
                      _relativeFrame.size.height);
}

- (nullable NSArray<iTermKittyImageDraw *> *)kittyImageDraws {
    return _kittyImageDraws;
}

- (NSEdgeInsets)extraMargins {
    return _extraMargins;
}

- (BOOL)thinStrokesForTimestamps {
    switch (_configuration->_renderInputs.thinStrokes) {
        case iTermThinStrokesSettingNever:
            return NO;
        case iTermThinStrokesSettingAlways:
            return YES;
        case iTermThinStrokesSettingRetinaOnly:
            return _configuration->_renderInputs.isRetina;
        case iTermThinStrokesSettingDarkBackgroundsOnly:
            return self.timestampsBackgroundColor.isDark;
        case iTermThinStrokesSettingRetinaDarkBackgroundsOnly:
            return _configuration->_renderInputs.isRetina && self.timestampsBackgroundColor.isDark;
    }
}

- (BOOL)asciiAntiAliased {
    return _configuration->_asciiAntialias;
}

- (PTYFontInfo *)timestampFontInfo {
    return _configuration->_timestampFontInfo;
}

- (NSTimeInterval)timestampBaseline {
    return _configuration->_timestampBaseline;
}

#pragma mark - Color

- (vector_float4)textColorForCharacter:(const screen_char_t *const)c
                     externalAttribute:(nullable iTermExternalAttribute *)ea
                                  line:(int)line
                       backgroundColor:(vector_float4)unprocessedBackgroundColor
                              selected:(BOOL)selected
                             findMatch:(BOOL)findMatch
                     inUnderlinedRange:(BOOL)inUnderlinedRange
                disableMinimumContrast:(BOOL)disableMinimumContrast
                                caches:(iTermMetalPerFrameStateCaches *)caches {
    vector_float4 rawColor = { 0, 0, 0, 0 };
    iTermColorMap *colorMap = _configuration->_colorMap;
    const BOOL needsProcessing = (colorMap.minimumContrast > 0.001 ||
                                  colorMap.dimmingAmount > 0.001 ||
                                  colorMap.mutingAmount > 0.001 ||
                                  c->faint);  // faint implies alpha<1 and is faster than getting the alpha component


    if (findMatch) {
        // Black-on-yellow search result.
        NSColor *bgColor = [_configuration->_colorMap colorForKey:kColorMapMatch];
        rawColor = VectorForColor(iTermTextDrawingHelperTextColorForMatch(bgColor),
                                  _configuration->_colorSpace);
        caches->havePreviousCharacterAttributes = NO;
    } else if (inUnderlinedRange) {
        // Blue link text.
        rawColor = VectorForColor([_configuration->_colorMap colorForKey:kColorMapLink],
                                  _configuration->_colorSpace);
        caches->havePreviousCharacterAttributes = NO;
    } else if (selected && _configuration->_renderInputs.useSelectedTextColor) {
        // Selected text.
        rawColor = VectorForColor([colorMap colorForKey:kColorMapSelectedText],
                                  _configuration->_colorSpace);
        caches->havePreviousCharacterAttributes = NO;
    } else if (_configuration->_renderInputs.reverseVideo &&
               ((c->foregroundColor == ALTSEM_DEFAULT && c->foregroundColorMode == ColorModeAlternate) ||
                (c->foregroundColor == ALTSEM_CURSOR && c->foregroundColorMode == ColorModeAlternate))) {
           // Reverse video is on. Either is cursor or has default foreground color. Use
           // background color.
           rawColor = VectorForColor([colorMap colorForKey:kColorMapBackground],
                                     _configuration->_colorSpace);
           caches->havePreviousCharacterAttributes = NO;
    } else {
        screen_char_t resolvedChar = *c;
        if (c->foregroundColorMode == ColorModeExternal && ea.dualModeForeground.valid) {
            const VT100TerminalColorValue v = [colorMap resolvedDualModeColor:ea.dualModeForeground];
            resolvedChar.foregroundColor = v.red;
            resolvedChar.fgGreen = v.green;
            resolvedChar.fgBlue = v.blue;
            resolvedChar.foregroundColorMode = v.mode;
        }
        if (!caches->havePreviousCharacterAttributes ||
            resolvedChar.foregroundColor != caches->previousCharacterAttributes.foregroundColor ||
            resolvedChar.fgGreen != caches->previousCharacterAttributes.fgGreen ||
            resolvedChar.fgBlue != caches->previousCharacterAttributes.fgBlue ||
            resolvedChar.foregroundColorMode != caches->previousCharacterAttributes.foregroundColorMode ||
            c->bold != caches->previousCharacterAttributes.bold ||
            c->faint != caches->previousCharacterAttributes.faint ||
            !caches->havePreviousForegroundColor) {
            caches->previousCharacterAttributes = resolvedChar;
            caches->havePreviousCharacterAttributes = YES;
            rawColor = [self vectorColorForCode:resolvedChar.foregroundColor
                                          green:resolvedChar.fgGreen
                                           blue:resolvedChar.fgBlue
                                      colorMode:resolvedChar.foregroundColorMode
                                           bold:c->bold
                                          faint:c->faint
                                   isBackground:NO];
        } else if (needsProcessing) {
            rawColor = caches->lastUnprocessedColor;
        } else {
            return caches->previousForegroundColor;
        }
    }

    caches->lastUnprocessedColor = rawColor;

    vector_float4 result;
    if (needsProcessing) {
      result = VectorForColor([_configuration->_colorMap processedTextColorForTextColor:ColorForVector(rawColor)
                                                                    overBackgroundColor:ColorForVector(unprocessedBackgroundColor)
                                                                 disableMinimumContrast:disableMinimumContrast],
                              _configuration->_colorSpace);
    } else {
        result = rawColor;
    }
    caches->previousForegroundColor = result;
    caches->havePreviousForegroundColor = YES;
    return result;
}

- (nullable NSColor *)backgroundColorForCursor {
    NSColor *color;
    if (_configuration->_renderInputs.reverseVideo) {
        color = [[_configuration->_colorMap colorForKey:kColorMapCursorText] colorWithAlphaComponent:1.0];
    } else {
        color = [[_configuration->_colorMap colorForKey:kColorMapCursor] colorWithAlphaComponent:1.0];
    }
    return [_configuration->_colorMap colorByDimmingTextColor:color];
}

#pragma mark - iTermSmartCursorColorDelegate

- (iTermCursorNeighbors)cursorNeighbors {
    return iTermMetalCursorNeighbors(VT100GridCoordMake(_cursorLogicalColumn, _cursorInfo.coord.y),
                                     _cursorInfo.coord.x,
                                     _visibleRange.start.y - _numberOfScrollbackLines,
                                     _configuration->_gridSize,
                                     (int)_rows.count,
                                     _configuration->_colorMap.backgroundIsDark,
                                     ^const screen_char_t *(int i) {
        return (const screen_char_t *)self->_rows[i]->_screenCharLine.line;
    },
                                     ^id<iTermExternalAttributeIndexReading>(int i) {
        return self->_rows[i]->_eaIndex;
    },
                                     ^iTermBidiDisplayInfo *(int i) {
        return self->_rows[i]->_screenCharLine.bidiInfo;
    });
}

- (vector_float4)fastCursorColorForCharacter:(screen_char_t)screenChar
                              wantBackground:(BOOL)wantBackgroundColor
                                       muted:(BOOL)muted {
    BOOL isBackground = [iTermTextDrawingHelper cursorUsesBackgroundColorForScreenChar:screenChar
                                                                        wantBackground:wantBackgroundColor
                                                                          reverseVideo:_configuration->_renderInputs.reverseVideo];

    vector_float4 color;
    if (wantBackgroundColor) {
        color = [self vectorColorForCode:screenChar.backgroundColor
                                   green:screenChar.bgGreen
                                    blue:screenChar.bgBlue
                               colorMode:screenChar.backgroundColorMode
                                    bold:screenChar.bold
                                   faint:screenChar.faint
                            isBackground:isBackground];
    } else {
        color = [self vectorColorForCode:screenChar.foregroundColor
                                   green:screenChar.fgGreen
                                    blue:screenChar.fgBlue
                               colorMode:screenChar.foregroundColorMode
                                    bold:screenChar.bold
                                   faint:screenChar.faint
                            isBackground:isBackground];
    }
    if (muted) {
        color = [_configuration->_colorMap fastColorByMutingColor:color];
    }
    return color;
}

- (NSColor *)cursorColorForCharacter:(screen_char_t)screenChar
                      wantBackground:(BOOL)wantBackgroundColor
                               muted:(BOOL)muted {
    vector_float4 v = [self fastCursorColorForCharacter:screenChar wantBackground:wantBackgroundColor muted:muted];
    return [NSColor colorWithRed:v.x green:v.y blue:v.z alpha:v.w];
}

- (NSColor *)cursorColorByDimmingSmartColor:(NSColor *)color {
    return [_configuration->_colorMap colorByDimmingTextColor:color];
}

- (NSColor *)cursorWhiteColor {
    NSColor *whiteColor = [NSColor colorWithCalibratedRed:1
                                                    green:1
                                                     blue:1
                                                    alpha:1];
    return [_configuration->_colorMap colorByDimmingTextColor:whiteColor];
}

- (NSColor *)cursorBlackColor {
    NSColor *blackColor = [NSColor colorWithCalibratedRed:0
                                                    green:0
                                                     blue:0
                                                    alpha:1];
    return [_configuration->_colorMap colorByDimmingTextColor:blackColor];
}

#pragma mark - Cursor Logic

- (BOOL)shouldDrawCursor {
    BOOL hideCursorBecauseBlinking = [self hideCursorBecauseBlinking];

    // Draw the regular cursor only if there's not an IME open as it draws its
    // own cursor. Also, it must be not blinked-out, and it must be within the expected bounds of
    // the screen (which is just a sanity check, really).
    BOOL result = (![self hasMarkedText] &&
                   _cursorVisible &&
                   !hideCursorBecauseBlinking);
    DLog(@"shouldDrawCursor: hasMarkedText=%d, cursorVisible=%d, hideCursorBecauseBlinking=%d, result=%@",
         (int)[self hasMarkedText], (int)_cursorVisible, (int)hideCursorBecauseBlinking, @(result));
    return result;
}

// Like -shouldDrawCursor but ignores the blinked-out phase. Smooth blink uses
// this and conveys the blink via fadeAlpha instead.
- (BOOL)shouldDrawCursorIgnoringBlink {
    return (![self hasMarkedText] && _cursorVisible);
}

// The condition under which the cursor blinks. Smooth blink drives its own
// cycle from this.
- (BOOL)cursorBlinkConditionActive {
    return (_cursorBlinking &&
            _configuration->_isInKeyWindow &&
            _configuration->_textViewIsActiveSession &&
            _configuration->_textViewIsFirstResponder &&
            _timeSinceCursorMoved > 0.5);
}

- (BOOL)hideCursorBecauseBlinking {
    // Allow the cursor to blink if it is configured, the window is key, this session is active
    // in the tab, and the cursor has not moved for half a second.
    if ([self cursorBlinkConditionActive]) {
        return !_configuration->_blinkingItemsVisible;
    } else {
        return NO;
    }
}

- (BOOL)hasMarkedText {
    return _inputMethodMarkedRange.length > 0;
}

- (NSArray<iTermTerminalButton *> *)terminalButtons {
    return _configuration->_terminalButtons;
}

#pragma mark - iTermAttributedStringBuilderDelegate

- (BOOL)useSelectedTextColor {
    return _configuration->_renderInputs.useSelectedTextColor;
}

// I believe this is never called because we always set the background color in the text context.
// It is used in an optimization in the legacy renderer and we have to implement it to satisfy
// protocol conformance.
- (NSColor *)unprocessedColorForBackgroundRun:(const iTermBackgroundColorRun *)run
                               enableBlending:(BOOL)enableBlending {
    iTermBackgroundColorKey backgroundKey = {
        .bgColor = run->bgColor,
        .bgGreen = run->bgGreen,
        .bgBlue = run->bgBlue,
        .bgColorMode = run->bgColorMode,
        .selected = run->selected,
        .isMatch = run->isMatch,
        .image = NO
    };
    BOOL isDefault;

    vector_float4 v = [self unprocessedColorForBackgroundColorKey:&backgroundKey isDefault:&isDefault];
    return [NSColor colorWithDisplayP3Red:v.x
                                    green:v.y
                                     blue:v.z
                                    alpha:v.w];
}

- (NSColor *)colorForCode:(int)theIndex green:(int)green blue:(int)blue colorMode:(ColorMode)theMode bold:(BOOL)isBold faint:(BOOL)isFaint isBackground:(BOOL)isBackground {
    vector_float4 color = [self vectorColorForCode:theIndex
                                             green:green
                                              blue:blue
                                         colorMode:theMode
                                              bold:isBold
                                             faint:isFaint
                                      isBackground:isBackground];
    return [NSColor colorWithDisplayP3Red:color.x
                                    green:color.y
                                     blue:color.z
                                    alpha:color.w];
}
@end

NS_ASSUME_NONNULL_END

iTermCursorNeighbors iTermMetalCursorNeighbors(VT100GridCoord visibleCoord,
                                               int visualColumn,
                                               int firstVisibleScreenRow,
                                               VT100GridSize gridSize,
                                               int numberOfVisibleRows,
                                               BOOL darkMode,
                                               const screen_char_t *(^NS_NOESCAPE lineForVisibleRow)(int),
                                               id<iTermExternalAttributeIndexReading> _Nullable (^NS_NOESCAPE _Nullable externalAttributesForVisibleRow)(int),
                                               iTermBidiDisplayInfo * _Nullable (^NS_NOESCAPE _Nullable bidiInfoForVisibleRow)(int)) {
    // The neighbors are found by screen row, as the legacy renderer finds them, so that rows
    // outside the screen (the scrollback) are not read. Each screen row is then looked up among
    // the visible rows.
    const VT100GridCoord screenCoord = VT100GridCoordMake(visibleCoord.x, visibleCoord.y + firstVisibleScreenRow);
    return [iTermSmartCursorColor neighborsForCursorAtCoord:screenCoord
                                               visualColumn:visualColumn
                                                   gridSize:gridSize
                                                   darkMode:darkMode
                                                 lineSource:^const screen_char_t *(int y) {
        const int i = y - firstVisibleScreenRow;
        if (i >= 0 && i < numberOfVisibleRows) {
            return lineForVisibleRow(i);
        }
        return nil;
    }
                                   externalAttributesSource:^id<iTermExternalAttributeIndexReading>(int y) {
        // Only rows the line source returned are asked for, so y is a visible row.
        return externalAttributesForVisibleRow ? externalAttributesForVisibleRow(y - firstVisibleScreenRow) : nil;
    }
                                             bidiInfoSource:^iTermBidiDisplayInfo *(int y) {
        // Only rows the line source returned are asked for, so y is a visible row.
        return bidiInfoForVisibleRow ? bidiInfoForVisibleRow(y - firstVisibleScreenRow) : nil;
    }];
}
