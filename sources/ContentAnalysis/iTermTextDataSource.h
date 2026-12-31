//
//  iTermTextDataSource.h
//  iTerm2
//
//  Created by George Nachman on 2/15/22.
//

#import "ScreenCharArray.h"
#import "iTermMetadata.h"

@protocol VT100ScreenMarkReading;
@protocol iTermExternalAttributeIndexReading;
@class iTermBidiDisplayInfo;

NS_ASSUME_NONNULL_BEGIN

@protocol iTermTextDataSource <NSObject>

- (int)width;
- (int)numberOfLines;
// Deprecated - use fetchLine:block: instead because it manages the lifetime of the ScreenCharArray safely.
- (ScreenCharArray *)screenCharArrayForLine:(int)line;
- (ScreenCharArray *)screenCharArrayAtScreenIndex:(int)index;
- (long long)totalScrollbackOverflow;
- (id<iTermExternalAttributeIndexReading> _Nullable)externalAttributeIndexForLine:(int)y;
- (id _Nullable)fetchLine:(int)line block:(id _Nullable (^ NS_NOESCAPE)(ScreenCharArray *sct))block;
- (NSDate * _Nullable)dateForLine:(int)line;
- (id<VT100ScreenMarkReading> _Nullable)commandMarkAt:(VT100GridCoord)coord
                                      mustHaveCommand:(BOOL)mustHaveCommand
                                                range:(out nullable VT100GridWindowedRange *)range;
- (iTermImmutableMetadata)metadataOnLine:(int)lineNumber;

// Returns YES if the given line is the first line of a LineBuffer block.
// For lines in the current grid (not in scrollback), this returns NO.
- (BOOL)isFirstLineOfBlock:(int)lineNumber;

@optional
// Like -screenCharArrayForLine: but the metadata's line attribute is not derived from the external
// attributes. Use it when only the characters and the EOL are needed, as that derivation takes time
// proportional to the attributes of the whole raw line.
- (ScreenCharArray *)screenCharArrayIgnoringLineAttributeForLine:(int)line;

// Calls block with the EOL of each line in range, in order: the EOL -screenCharArrayForLine: would
// give it. Reading lines one at a time finds each from the start of its line block; this finds only
// the first.
- (void)enumerateEOLsOfLinesInRange:(NSRange)range block:(void (^ NS_NOESCAPE)(int eol))block;

// The number of rows of the visible grid. A data source that is not a screen need not implement
// it; the text extractor then treats the height as 0.
- (int)height;

@end

NS_ASSUME_NONNULL_END
