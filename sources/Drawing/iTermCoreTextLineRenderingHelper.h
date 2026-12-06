//
//  iTermCoreTextLineRenderingHelper.h
//  iTerm2
//
//  Created by George Nachman on 11/1/24.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface iTermCoreTextLineRenderingHelper: NSObject

@property (nonatomic) BOOL verbose;

// The drawInCellIndex passed to the initializer, with each cell whose letter Core Text folded into
// an earlier glyph (the य of the conjunct क्य) moved to that glyph's cell. Alignment groups glyphs
// by these cells.
@property (nonatomic, readonly, nullable) NSData *adjustedDisplayCells;

- (instancetype)initWithLine:(CTLineRef)line
                      string:(NSString *)string
             drawInCellIndex:(NSData *)drawInCellIndex NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;

- (void)enumerateRuns:(void (^ NS_NOESCAPE)(size_t j,
                                            CTRunRef run,
                                            size_t length,
                                            const CGGlyph *glyphs,
                                            CGPoint *positions,
                                            const CGSize *advances,
                                            const CFIndex *glyphIndexToCharacterIndex,
                                            BOOL *stop))closure;

// `positions` is relative to xOriginsForCharacters[0].
- (void)enumerateGridAlignedRunsWithColumnPositions:(const CGFloat *)xOriginsForCharacters
                                        alignToZero:(BOOL)alignToZero
                                            closure:(void (^ NS_NOESCAPE)(CTRunRef run,
                                                                          CTFontRef font,
                                                                          const CGGlyph *glyphs,
                                                                          const NSPoint *positions,
                                                                          const CFIndex *glyphIndexToCharacterIndex,
                                                                          size_t length,
                                                                          BOOL *stop))closure;

// Like enumerateGridAlignedRunsWithColumnPositions:alignToZero:YES, but also gives, for each
// glyph, the index of the character whose display cell (per drawInCellIndex) its position is
// relative to. Place each glyph in that cell, not in its own character's cell: a spacing mark
// is positioned relative to its base's cell.
- (void)enumerateCellRelativeRunsWithColumnPositions:(const CGFloat *)xOriginsForCharacters
                                             closure:(void (^ NS_NOESCAPE)(CTRunRef run,
                                                                           CTFontRef font,
                                                                           const CGGlyph *glyphs,
                                                                           const NSPoint *positions,
                                                                           const CFIndex *glyphIndexToCharacterIndex,
                                                                           const CFIndex *glyphIndexToAnchorCharacterIndex,
                                                                           size_t length,
                                                                           BOOL *stop))closure;

@end

NS_ASSUME_NONNULL_END
