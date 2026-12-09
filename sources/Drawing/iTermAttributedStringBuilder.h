//
//  iTermAttributedStringBuilder.h
//  iTerm2
//
//  Created by George Nachman on 10/31/24.
//

#import <Cocoa/Cocoa.h>

#import "CVector.h"
#import "ScreenChar.h"
#import "iTermBackgroundColorRun.h"
#import "iTermPreciseTimer.h"

@protocol FontProviderProtocol;
@protocol iTermAttributedString;
@class iTermBidiDisplayInfo;
@class iTermColumnGeometry;
@class iTermNaturalWidthGeometryCache;

// The cells from the first to the last character in a script whose shaping spans cells (see
// iTermComplexShapingDetector), or location NSNotFound. Called for every row drawn, so a row of
// ordinary text is ruled out with one comparison per cell and no call into the detector.
NSRange iTermRangeOfCellsNeedingShaping(const screen_char_t *line, int width);

// Whether a row may be laid out at natural width (see -naturalWidthGeometryForLine:...): the
// feature is on, the row isn't reordered for display (it has no bidi info), and it isn't double
// width or height. Both renderers and the legacy renderer's cursor redraw decide with this, so
// they agree on which rows are laid out. It's cheap, so test it before scanning a row for complex
// scripts.
NS_INLINE BOOL iTermNaturalWidthLayoutAppliesToRow(BOOL enabled,
                                                   BOOL hasBidiInfo,
                                                   iTermLineAttribute lineAttribute) {
    return enabled && !hasBidiInfo && lineAttribute == iTermLineAttributeSingleWidth;
}
@class iTermColorMap;
@protocol iTermExternalAttributeIndexReading;
@class iTermFontTable;

@protocol iTermAttributedStringBuilderDelegate<NSObject>
@property (nonatomic, readonly) BOOL useSelectedTextColor;

- (NSColor *)unprocessedColorForBackgroundRun:(const iTermBackgroundColorRun *)run
                               enableBlending:(BOOL)enableBlending;
- (NSColor *)colorForCode:(int)theIndex
                    green:(int)green
                     blue:(int)blue
                colorMode:(ColorMode)theMode
                     bold:(BOOL)isBold
                    faint:(BOOL)isFaint
             isBackground:(BOOL)isBackground;
@end

typedef struct {
    iTermPreciseTimerStats attrsForChar;
    iTermPreciseTimerStats shouldSegment;
    iTermPreciseTimerStats buildMutableAttributedString;
    iTermPreciseTimerStats combineAttributes;
    iTermPreciseTimerStats updateBuilder;
    iTermPreciseTimerStats advances;
} iTermAttributedStringBuilderStats;

typedef struct {
    iTermPreciseTimerStats *attrsForChar;
    iTermPreciseTimerStats *shouldSegment;
    iTermPreciseTimerStats *buildMutableAttributedString;
    iTermPreciseTimerStats *combineAttributes;
    iTermPreciseTimerStats *updateBuilder;
    iTermPreciseTimerStats *advances;
} iTermAttributedStringBuilderStatsPointers;

extern NSString *const iTermAntiAliasAttribute;
extern NSString *const iTermBoldAttribute;
extern NSString *const iTermFaintAttribute;
extern NSString *const iTermFakeBoldAttribute;
extern NSString *const iTermFakeItalicAttribute;
// NSNumber: the -it_metalFontID of the NSFontAttributeName font, so the GPU renderer doesn't
// have to look it up.
extern NSString *const iTermMetalFontIDAttribute;
extern NSString *const iTermImageCodeAttribute;
extern NSString *const iTermImageColumnAttribute;
extern NSString *const iTermImageLineAttribute;
extern NSString *const iTermImageDisplayColumnAttribute;
extern NSString *const iTermIsBoxDrawingAttribute;
extern NSString *const iTermUnderlineLengthAttribute;
// On a row with a natural-width column geometry, the underline's width in points, since its cells
// aren't all one cell wide. When present it takes precedence over iTermUnderlineLengthAttribute.
extern NSString *const iTermUnderlineWidthAttribute;
extern NSString *const iTermHasUnderlineColorAttribute;
extern NSString *const iTermOverlineAttribute;  // NSNumber bool. SGR 53.
extern NSString *const iTermUnderlineColorAttribute;
// NSNumber bool. Marks a kitty Unicode placeholder cell, which has no glyph to draw.
extern NSString *const iTermKittyPlaceholderAttribute;

@interface iTermAttributedStringBuilder: NSObject

@property (nonatomic, strong, readonly) iTermColorMap *colorMap;
@property (nonatomic, readonly) BOOL reverseVideo;
@property (nonatomic, readonly) CGFloat minimumContrast;
@property (nonatomic, readonly) BOOL zippy;
@property (nonatomic, readonly) BOOL asciiLigaturesAvailable;
@property (nonatomic, readonly) BOOL asciiLigatures;
@property (nonatomic, readonly) iTermAttributedStringBuilderStatsPointers stats;
// Whatever owns the memory that `stats` points into, retained so it lives as long as this builder.
@property (nonatomic, strong, nullable) id statsOwner;
@property (nonatomic, readonly) BOOL preferSpeedToFullLigatureSupport;
@property (nonatomic, readonly) BOOL lowFiCombiningMarks;
@property (nonatomic, readonly) NSSize cellSize;
@property (nonatomic, readonly) BOOL blinkingItemsVisible;
@property (nonatomic, readonly) BOOL blinkAllowed;
@property (nonatomic, readonly) BOOL useNonAsciiFont;
@property (nonatomic, readonly) BOOL asciiAntiAlias;
@property (nonatomic, readonly) BOOL nonAsciiAntiAlias;
@property (nonatomic, readonly) BOOL isRetina;
@property (nonatomic, readonly) BOOL forceAntialiasingOnRetina;
@property (nonatomic, strong, readonly) id<FontProviderProtocol> fontProvider;
@property (nonatomic, readonly) BOOL boldAllowed;
@property (nonatomic, readonly) BOOL italicAllowed;
@property (nonatomic, readonly) BOOL nonAsciiLigatures;
@property (nonatomic, readonly) BOOL useNativePowerlineGlyphs;
@property (nonatomic, strong) iTermFontTable *fontTable;
@property (nonatomic, readonly) NSString *statisticsString;

@property (nonatomic, weak) id<iTermAttributedStringBuilderDelegate> delegate;
// Where -naturalWidthGeometryForLine:... remembers its results, shared by the builders of one text
// view's renderers. -copySettingsFrom: copies it. Nil to compute every time.
@property (nonatomic, strong, nullable) iTermNaturalWidthGeometryCache *naturalWidthGeometryCache;

- (void)setColorMap:(iTermColorMap *)colorMap
       reverseVideo:(BOOL)reverseVideo
    minimumContrast:(CGFloat)minimumContrast
              zippy:(BOOL)zippy
asciiLigaturesAvailable:(BOOL)asciiLigaturesAvailable
     asciiLigatures:(BOOL)asciiLigatures
preferSpeedToFullLigatureSupport:(BOOL)preferSpeedToFullLigatureSupport
 lowFiCombiningMarks:(BOOL)lowFiCombiningMarks
           cellSize:(NSSize)cellSize
blinkingItemsVisible:(BOOL)blinkingItemsVisible
       blinkAllowed:(BOOL)blinkAllowed
    useNonAsciiFont:(BOOL)useNonAsciiFont
     asciiAntiAlias:(BOOL)asciiAntiAlias
  nonAsciiAntiAlias:(BOOL)nonAsciiAntiAlias
           isRetina:(BOOL)isRetina
forceAntialiasingOnRetina:(BOOL)forceAntialiasingOnRetina
        boldAllowed:(BOOL)boldAllowed
      italicAllowed:(BOOL)italicAllowed
  nonAsciiLigatures:(BOOL)nonAsciiLigatures
useNativePowerlineGlyphs:(BOOL)useNativePowerlineGlyphs
       fontProvider:(id<FontProviderProtocol>)fontProvider
          fontTable:(iTermFontTable *)fontTable
           delegate:(id<iTermAttributedStringBuilderDelegate>)delegate;

- (NSArray<id<iTermAttributedString>> *)attributedStringsForLine:(const screen_char_t *)line
                                                        bidiInfo:(iTermBidiDisplayInfo *)bidiInfo
                                              externalAttributes:(id<iTermExternalAttributeIndexReading>)eaIndex
                                                           range:(NSRange)indexRange
                                                 hasSelectedText:(BOOL)hasSelectedText
                                                 backgroundColor:(NSColor *)backgroundColor
                                                  forceTextColor:(NSColor *)forceTextColor
                                                        colorRun:(const iTermBackgroundColorRun *)colorRun
                                                     findMatches:(NSData *)findMatches
                                                 underlinedRange:(NSRange)underlinedRange
                                                       positions:(CTVector(CGFloat) *)positions;

// selectedIndexes holds selected logical columns. When it is non-nil, selection
// and find-match text colors are decided per cell (hasSelectedText still marks
// every cell selected, so pass NO for a partly selected range). The range may
// then span a selection or find-match boundary. On a bidi line that keeps an
// Arabic word partly covered by the selection in one shaped string.
- (NSArray<id<iTermAttributedString>> *)attributedStringsForLine:(const screen_char_t *)line
                                                        bidiInfo:(iTermBidiDisplayInfo *)bidiInfo
                                              externalAttributes:(id<iTermExternalAttributeIndexReading>)eaIndex
                                                           range:(NSRange)indexRange
                                                 hasSelectedText:(BOOL)hasSelectedText
                                                 selectedIndexes:(NSIndexSet *)selectedIndexes
                                                 backgroundColor:(NSColor *)backgroundColor
                                                  forceTextColor:(NSColor *)forceTextColor
                                                        colorRun:(const iTermBackgroundColorRun *)colorRun
                                                     findMatches:(NSData *)findMatches
                                                 underlinedRange:(NSRange)underlinedRange
                                                       positions:(CTVector(CGFloat) *)positions;

// columnGeometry, if non-nil, gives the x position of each display column for `positions`, for
// a row laid out at natural width (see -naturalWidthGeometryForLine:...). Nil means each column
// is one cell wide.
- (NSArray<id<iTermAttributedString>> *)attributedStringsForLine:(const screen_char_t *)line
                                                        bidiInfo:(iTermBidiDisplayInfo *)bidiInfo
                                              externalAttributes:(id<iTermExternalAttributeIndexReading>)eaIndex
                                                           range:(NSRange)indexRange
                                                 hasSelectedText:(BOOL)hasSelectedText
                                                 selectedIndexes:(NSIndexSet *)selectedIndexes
                                                 backgroundColor:(NSColor *)backgroundColor
                                                  forceTextColor:(NSColor *)forceTextColor
                                                        colorRun:(const iTermBackgroundColorRun *)colorRun
                                                     findMatches:(NSData *)findMatches
                                                 underlinedRange:(NSRange)underlinedRange
                                                       positions:(CTVector(CGFloat) *)positions
                                                  columnGeometry:(iTermColumnGeometry *)columnGeometry;

// The geometry that draws the row's complex-script words at their natural width with this
// builder's fonts, or nil if nothing on the row changes. complexRange is the row's
// iTermRangeOfCellsNeedingShaping; nothing is shaped when it has location NSNotFound. Both
// renderers get a row's geometry from here, so they agree on where every column is drawn.
// Selection and mouse hit testing don't use it yet. The row must not have bidi info or a
// double-width line attribute. With a naturalWidthGeometryCache, a row whose content was laid out
// before isn't shaped again.
- (iTermColumnGeometry *)naturalWidthGeometryForLine:(const screen_char_t *)line
                                               width:(int)width
                                        complexRange:(NSRange)complexRange
                                  externalAttributes:(id<iTermExternalAttributeIndexReading>)eaIndex;

- (void)copySettingsFrom:(iTermAttributedStringBuilder *)other
                colorMap:(iTermColorMap *)colorMap
                delegate:(id<iTermAttributedStringBuilderDelegate>)delegate;

- (instancetype)initWithStats:(const iTermAttributedStringBuilderStatsPointers)stats NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@end
