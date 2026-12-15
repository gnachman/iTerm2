//
//  iTermCoreTextLineRenderingHelper.m
//  iTerm2
//
//  Created by George Nachman on 11/1/24.
//

#import "iTermCoreTextLineRenderingHelper.h"

#import "iTerm2SharedARC-Swift.h"
#import "NSStringITerm.h"

@implementation iTermCoreTextLineRenderingHelper {
    CTLineRef _line;
    NSString *_string;
    NSData *_drawInCellIndex;
    NSData *_adjustedDisplayCells;
}

- (instancetype)initWithLine:(CTLineRef)line
                      string:(nonnull NSString *)string
             drawInCellIndex:(NSData *)drawInCellIndex {
    self = [super init];
    if (self) {
        _line = line;
        CFRetain(_line);
        _string = [string copy];
        _drawInCellIndex = drawInCellIndex;
    }
    return self;
}

- (void)dealloc {
    CFRelease(_line);
}

- (void)enumerateRuns:(void (^ NS_NOESCAPE)(size_t i,
                                            CTRunRef run,
                                            size_t length,
                                            const CGGlyph *glyphs,
                                            CGPoint *positions,
                                            const CGSize *advances,
                                            const CFIndex *glyphIndexToCharacterIndex,
                                            BOOL *stop))closure {
    CFArrayRef runs = CTLineGetGlyphRuns(_line);
    for (CFIndex j = 0; j < CFArrayGetCount(runs); j++) {
        CTRunRef run = CFArrayGetValueAtIndex(runs, j);
        size_t length = CTRunGetGlyphCount(run);
        NS_VALID_UNTIL_END_OF_SCOPE NSMutableData *glyphsBuffer = nil;
        const CGGlyph *buffer = CTRunGetGlyphsPtr(run);
        if (!buffer) {
            glyphsBuffer = [[NSMutableData alloc] initWithLength:sizeof(CGGlyph) * length];
            CTRunGetGlyphs(run, CFRangeMake(0, length), (CGGlyph *)glyphsBuffer.mutableBytes);
            buffer = glyphsBuffer.mutableBytes;
        }

        NS_VALID_UNTIL_END_OF_SCOPE NSMutableData *positionsBuffer =
        [[NSMutableData alloc] initWithLength:sizeof(CGPoint) * length];
        CTRunGetPositions(run, CFRangeMake(0, length), (CGPoint *)positionsBuffer.mutableBytes);
        CGPoint *positions = positionsBuffer.mutableBytes;

        NS_VALID_UNTIL_END_OF_SCOPE NSMutableData *advancesBuffer =
        [[NSMutableData alloc] initWithLength:sizeof(CGSize) * length];
        CTRunGetAdvances(run, CFRangeMake(0, length), advancesBuffer.mutableBytes);
        CGSize *advances = advancesBuffer.mutableBytes;

        NS_VALID_UNTIL_END_OF_SCOPE NSMutableData *indicesBuffer = nil;
        const CFIndex *glyphIndexToCharacterIndex = CTRunGetStringIndicesPtr(run);
        if (!glyphIndexToCharacterIndex) {
            indicesBuffer = [[NSMutableData alloc] initWithLength:sizeof(CFIndex) * length];
            CTRunGetStringIndices(run, CFRangeMake(0, length), (CFIndex *)indicesBuffer.mutableBytes);
            glyphIndexToCharacterIndex = (CFIndex *)indicesBuffer.mutableBytes;
        }

        BOOL stop = NO;
        closure(j, run, length, buffer, positions, advances, glyphIndexToCharacterIndex, &stop);
        if (stop) {
            break;
        }
    }
}

- (void)enumerateGridAlignedRunsWithColumnPositions:(const CGFloat *)xOriginsForCharacters
                                        alignToZero:(BOOL)alignToZero
                                            closure:(void (^ NS_NOESCAPE)(CTRunRef run,
                                                                          CTFontRef font,
                                                                          const CGGlyph *glyphs,
                                                                          const NSPoint *positions,
                                                                          const CFIndex *glyphIndexToCharacterIndex,
                                                                          size_t length,
                                                                          BOOL *stop))closure {
    [self enumerateGridAlignedRunsWithColumnPositions:xOriginsForCharacters
                                          alignToZero:alignToZero
                                       reportAnchors:NO
                                              closure:^(CTRunRef run,
                                                        CTFontRef font,
                                                        const CGGlyph *glyphs,
                                                        const NSPoint *positions,
                                                        const CFIndex *glyphIndexToCharacterIndex,
                                                        const CFIndex *glyphIndexToAnchorCharacterIndex,
                                                        size_t length,
                                                        BOOL *stop) {
        closure(run, font, glyphs, positions, glyphIndexToCharacterIndex, length, stop);
    }];
}

- (void)enumerateCellRelativeRunsWithColumnPositions:(const CGFloat *)xOriginsForCharacters
                                             closure:(void (^ NS_NOESCAPE)(CTRunRef run,
                                                                           CTFontRef font,
                                                                           const CGGlyph *glyphs,
                                                                           const NSPoint *positions,
                                                                           const CFIndex *glyphIndexToCharacterIndex,
                                                                           const CFIndex *glyphIndexToAnchorCharacterIndex,
                                                                           size_t length,
                                                                           BOOL *stop))closure {
    [self enumerateGridAlignedRunsWithColumnPositions:xOriginsForCharacters
                                          alignToZero:YES
                                       reportAnchors:YES
                                              closure:closure];
}

- (void)enumerateGridAlignedRunsWithColumnPositions:(const CGFloat *)xOriginsForCharacters
                                        alignToZero:(BOOL)alignToZero
                                     reportAnchors:(BOOL)reportAnchors
                                            closure:(void (^ NS_NOESCAPE)(CTRunRef run,
                                                                          CTFontRef font,
                                                                          const CGGlyph *glyphs,
                                                                          const NSPoint *positions,
                                                                          const CFIndex *glyphIndexToCharacterIndex,
                                                                          const CFIndex *glyphIndexToAnchorCharacterIndex,
                                                                          size_t length,
                                                                          BOOL *stop))closure {
    // The x origin of the column for the current cell. Initialize to -1 to ensure it gets set on
    // the first pass through the position-adjusting loop.
    __block CGFloat lastMaxExtent = 0;
    const int *displayCells = (const int *)self.adjustedDisplayCells.bytes;
    [self enumerateRuns:^(size_t j,
                          CTRunRef run,
                          size_t length,
                          const CGGlyph * _Nonnull glyphs,
                          CGPoint * _Nonnull positions,
                          const CGSize * _Nonnull advances,
                          const CFIndex * _Nonnull glyphIndexToCharacterIndex,
                          BOOL * _Nonnull stop) {
        const BOOL verbose = self->_verbose;
        if (verbose) {
            NSLog(@"Begin run %@", @(j));
        }
        NS_VALID_UNTIL_END_OF_SCOPE NSMutableData *anchorsBuffer =
            reportAnchors ? [[NSMutableData alloc] initWithLength:sizeof(CFIndex) * length] : nil;
        CFIndex *anchors = (CFIndex *)anchorsBuffer.mutableBytes;
        [self alignGlyphsToGridWithGlyphIndex:glyphIndexToCharacterIndex
                                       length:length
                        xOriginsForCharacters:xOriginsForCharacters
                                  alignToZero:alignToZero
                                    positions:positions
                                     advances:advances
                                lastMaxExtent:&lastMaxExtent
                  characterIndexToDisplayCell:displayCells
                             anchorCharacters:anchors
                               groupBaselines:NULL];
        CTFontRef runFont = CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
        closure(run, runFont, glyphs, positions, glyphIndexToCharacterIndex, anchors, length, stop);
    }];
}

// The builder's draw cells, extended with what only shaping reveals. The builder already puts a
// spacing mark in its base's cell. Core Text can also fold a later cell's letter into an earlier
// glyph: in क्या the conjunct क्य is one glyph mapped to क, and य gets none. Every character in
// such a cell is moved to the cell of the glyph that absorbed its letter, so the vowel sign ा
// stays with the conjunct instead of being pinned to the start of य's cell. The builder's data
// may be shared through caches, so this is a copy.
- (NSData *)adjustedDisplayCells {
    if (_adjustedDisplayCells) {
        return _adjustedDisplayCells;
    }
    if (_drawInCellIndex.length == 0) {
        return _drawInCellIndex;
    }
    const NSUInteger length = MIN(_string.length, _drawInCellIndex.length / sizeof(int));
    NSMutableData *adjustedData = [_drawInCellIndex mutableCopy];
    int *adjusted = (int *)adjustedData.mutableBytes;
    const int *original = (const int *)_drawInCellIndex.bytes;

    NSMutableData *hasGlyphData = [NSMutableData dataWithLength:length];
    BOOL *hasGlyph = (BOOL *)hasGlyphData.mutableBytes;
    [self enumerateRuns:^(size_t j,
                          CTRunRef run,
                          size_t glyphCount,
                          const CGGlyph *glyphs,
                          CGPoint *positions,
                          const CGSize *advances,
                          const CFIndex *glyphIndexToCharacterIndex,
                          BOOL *stop) {
        for (size_t g = 0; g < glyphCount; g++) {
            const CFIndex c = glyphIndexToCharacterIndex[g];
            if (c >= 0 && (NSUInteger)c < length) {
                hasGlyph[c] = YES;
            }
        }
    }];

    // The most recent character with a glyph, in logical order.
    NSInteger absorber = -1;
    NSUInteger c = 0;
    while (c < length) {
        // Characters [c, end) are drawn in the same cell; c is that cell's letter.
        NSUInteger end = c + 1;
        while (end < length && original[end] == original[c]) {
            end++;
        }
        if (!hasGlyph[c] && absorber >= 0) {
            for (NSUInteger k = c; k < end; k++) {
                adjusted[k] = adjusted[absorber];
            }
        }
        for (NSUInteger k = c; k < end; k++) {
            if (hasGlyph[k]) {
                absorber = k;
            }
        }
        c = end;
    }
    _adjustedDisplayCells = adjustedData;
    return _adjustedDisplayCells;
}

- (NSIndexSet *)baseCharacterIndexes {
    NSMutableIndexSet *indexSet = [NSMutableIndexSet indexSet];
    [_string enumerateComposedCharacters:^(NSRange range, unichar simple, NSString *complexString, BOOL *stop) {
        [indexSet addIndex:range.location];
    }];
    return indexSet;
}

// Transform positions to put each grapheme cluster in its proper column.
// positions[glyphIndex].x needs to be transformed to subtract whatever horizontal advance
// was present earlier in the string.
- (void)legacy_alignGlyphsToGridWithGlyphIndex:(const CFIndex *)glyphIndexToCharacterIndex
                                 length:(size_t)length
                  xOriginsForCharacters:(const CGFloat *)xOriginsForCharacters
                            alignToZero:(BOOL)alignToZero
                              positions:(CGPoint *)positions
                     advanceAccumulator:(CGFloat *)advanceAccumulatorPtr
                               advances:(const CGSize *)advances
                                    rtl:(BOOL)rtl
                                verbose:(BOOL)verbose {
    CFIndex previousCharacterIndex = -1;
    CGFloat xOriginForCurrentColumn = -1;

    // endOfLastCharacter gives the x coordinate where the previous character ended (its last glyph's origin plus its last glyph's advance).
    CGFloat startOfThisCharacter = 0;

    for (size_t glyphIndex = 0; glyphIndex < length; glyphIndex++) {
        // `characterIndex` indexes into the attributed string.
        const CFIndex characterIndex = glyphIndexToCharacterIndex[glyphIndex];

        // Where this character's column begins
        const CGFloat xOriginForThisCharacter = xOriginsForCharacters[characterIndex] - xOriginsForCharacters[0];

        if (verbose) {
            NSLog(@"  begin glyph %@", @(glyphIndex));
        }

        if (characterIndex != previousCharacterIndex &&
            xOriginForThisCharacter != xOriginForCurrentColumn) {
            // Have advanced to the next character or column.
            startOfThisCharacter = *advanceAccumulatorPtr;
            xOriginForCurrentColumn = xOriginForThisCharacter;
            if (verbose) {
                NSLog(@"  This glyph begins a new character or column. xOffset<-%@, xOriginForCurrentColumn<-%@", @(startOfThisCharacter), @(xOriginForCurrentColumn));
            }
        }
        *advanceAccumulatorPtr = advances[glyphIndex].width + positions[glyphIndex].x;
        if (verbose) {
            NSLog(@"  advance=%@, position=%@. advanceAccumulator<-%@", @(advances[glyphIndex].width), @(positions[glyphIndex].x), @(*advanceAccumulatorPtr));
        }
        // The existing value in `positions` is where Core Text would place this glyph. That is based
        // on the properties of the font itself, which is typically variable width.
        // We subtract `startOfThisCharacter`, which is where the character would nominally begin
        // based on the "advance" of the preceding character. Then add in the x origin that we want (or zero if we just want to know where glyphs fall within their cell).
        positions[glyphIndex].x += (alignToZero ? 0 : xOriginForCurrentColumn) - startOfThisCharacter;
        if (verbose) {
            NSLog(@"  position<-%@", @(positions[glyphIndex].x));
        }
    }
}

@end
