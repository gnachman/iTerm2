//
//  VT100Grid.m
//  iTerm
//
//  Created by George Nachman on 10/9/13.
//
//

#import "VT100Grid.h"


#import "DebugLogging.h"
#import "iTermEncoderAdapter.h"
#import "iTermGeneration.h"
#import "iTermExternalAttributeIndex.h"
#import "iTermMetadata.h"
#import "CVector.h"
#import "LineBuffer.h"
#import "NSArray+iTerm.h"
#import "NSData+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSObject+iTerm.h"
#import "VT100GridTypes.h"
#import "VT100LineInfo.h"
#import "VT100Terminal.h"

static NSString *const kGridCursorKey = @"Cursor";
static NSString *const kGridScrollRegionRowsKey = @"Scroll Region Rows";
static NSString *const kGridScrollRegionColumnsKey = @"Scroll Region Columns";
static NSString *const kGridUseScrollRegionColumnsKey = @"Use Scroll Region Columns";
static NSString *const kGridSizeKey = @"Size";
static NSString *const kGridWrapPendingAtMarginKey = @"Wrap Pending At Margin";
// The key in the encoded grid. Older versions ignore it and read the cursor alone, so a wrap
// pending at a margin restores there as a cursor right of the margin.
static NSString *const kGridEncodedWrapPendingAtMarginKey = @"wrapPendingAtMargin";

#define MEDIAN(min_, mid_, max_) MAX(MIN(mid_, max_), min_)

@interface VT100Grid ()
@property(nonatomic, readonly) NSArray *lines;  // Warning: not in order found on screen!
@end

// Content generation for restorable-state delta encoding. A grid is re-saved
// only when this value changes, so idle grids (e.g. background tabs with no
// output) are not rewritten to the SQLite state db on every save. It is bumped
// on any mutation that -encode: serializes (cell content, cursor, scroll
// regions, size, saved default char) and preserved across copies so a synced or
// copied grid keeps its content identity. It is persisted in the POD by -encode:
// and restored by -initWithDictionary:..., so an unchanged restored grid is not
// rewritten. Values come from the shared counter in iTermGeneration.h, which
// keeps them distinct from anything already in the db. The grid nodes use new
// keys (PrimaryGridV2/AltGridV2) so pre-upgrade AlwaysEncode nodes are orphaned
// rather than compared against this counter.
//
// Bump *generation to a fresh value to record that something -encode: serializes
// changed. A plain C function taking the ivar by pointer rather than an
// Objective-C method because the callers (per-cell dirtying, cursor moves) are
// hot and this avoids objc_msgSend on those paths.
static inline void VT100GridDidChangeContent(int64_t *generation) {
    *generation = iTermGenerationNext();
}

static BOOL VT100GridCellIsImage(screen_char_t c) {
    return c.image && !c.virtualPlaceholder;
}

static BOOL VT100GridLineContainsImage(const screen_char_t *line, int width) {
    for (int i = 0; i < width; i++) {
        if (VT100GridCellIsImage(line[i])) {
            return YES;
        }
    }
    return NO;
}

// Returns whether the line has any image cell.
static BOOL VT100GridAddImageCodes(const screen_char_t *line, int width, NSMutableIndexSet *codes) {
    BOOL found = NO;
    for (int i = 0; i < width; i++) {
        if (VT100GridCellIsImage(line[i])) {
            [codes addIndex:line[i].code];
            found = YES;
        }
    }
    return found;
}

@implementation VT100Grid {
    VT100GridSize size_;
    int screenTop_;  // Index into lines_ and dirty_ of first line visible in the grid.
    NSMutableArray<NSMutableData *> *lines_;  // Array of NSMutableData. Each data has size_.width+1 screen_char_t's.
    NSMutableArray<VT100LineInfo *> *lineInfos_;  // Array of VT100LineInfo.
    __weak id<VT100GridDelegate> delegate_;
    VT100GridCoord cursor_;
    // See the wrapPendingAtMargin property. Only set while cursor_.x < size_.width.
    BOOL _wrapPendingAtMargin;
    VT100GridRange scrollRegionRows_;
    VT100GridRange scrollRegionCols_;
    BOOL useScrollRegionCols_;

    NSMutableData *cachedDefaultLine_;
    NSMutableData *resultLine_;
    screen_char_t savedDefaultChar_;
    NSTimeInterval _allDirtyTimestamp;
    BOOL allDirty_;
    // Base of a reserved block of line generations for the current all-dirty
    // epoch. While allDirty_ is set, generationForLine: hands line y the identity
    // _allDirtyGenerationBase + y so every line reports a distinct, never-reused
    // generation (the per-row cache misses uniformly) without touching every
    // VT100LineInfo. Reserved once per NO->YES transition; see setAllDirty:.
    int64_t _allDirtyGenerationBase;
    NSMutableArray *_bidiInfo;  // iTermBidiDisplayInfo or NSNull
    BOOL _bidiDirty;  // Did _bidiInfo change?
    // Number of lines counting from the top that we know are DWC-free.
    int _knownDWCFreeLines;
    // See VT100GridDidChangeContent. Identifies this grid's encoded content
    // for restorable-state delta encoding.
    int64_t _contentGeneration;
    // Scroll region read from a saved state, kept until the restored grid has
    // been fit to its window. Resizing resets the scroll region, and a restored
    // grid is created at the wrong size first. See
    // -restoreSavedScrollRegionIfPossible.
    BOOL _haveSavedScrollRegion;
    VT100GridSize _savedScrollRegionGridSize;
    VT100GridRange _savedScrollRegionRows;
    VT100GridRange _savedScrollRegionCols;
    BOOL _savedUseScrollRegionCols;
}

@synthesize size = size_;
@synthesize scrollRegionRows = scrollRegionRows_;
@synthesize scrollRegionCols = scrollRegionCols_;
@synthesize useScrollRegionCols = useScrollRegionCols_;
@synthesize lines = lines_;
@synthesize savedDefaultChar = savedDefaultChar_;
@synthesize cursor = cursor_;
@synthesize delegate = delegate_;

- (instancetype)initWithSize:(VT100GridSize)size delegate:(id<VT100GridDelegate>)delegate {
    self = [super init];
    if (self) {
        _contentGeneration = iTermGenerationNext();
        delegate_ = delegate;
        [self setSize:size withSideEffects:NO];
        scrollRegionRows_ = VT100GridRangeMake(0, size_.height);
        scrollRegionCols_ = VT100GridRangeMake(0, size_.width);
        _preferredCursorPosition = VT100GridCoordMake(-1, -1);
    }
    return self;
}

- (instancetype)initWithDictionary:(NSDictionary *)dictionary
                          delegate:(id<VT100GridDelegate>)delegate {
    self = [super init];
    if (self) {
        _contentGeneration = iTermGenerationNext();
        delegate_ = delegate;
        NSArray<NSString *> *requiredKeys = @[ @"size", @"cursor" ];
        for (NSString *requiredKey in requiredKeys) {
            if (!dictionary[requiredKey]) {
                return nil;
            }
        }
        [self setSize:[NSDictionary castFrom:dictionary[@"size"]].gridSize];
        assert(size_.width > 0 && size_.height > 0);
        
        NSMutableDictionary<NSNumber *, iTermExternalAttributeIndex *> *migrationIndexes = nil;
        if (dictionary[@"lines v3"]) {
            // 3.5.0beta6+ path
            lines_ = [[NSArray castFrom:dictionary[@"lines v3"]] mutableCopy];
        } else if (dictionary[@"lines v2"]) {
            // 3.5.0beta3+ path
            lines_ = [[[NSArray castFrom:dictionary[@"lines v2"]] mapWithBlock:^id _Nonnull(NSData *data) {
                return [data migrateV2ToV3];
            }] mutableCopy];
        } else if (dictionary[@"lines"]) {
            // Migration code path for v1 -> v3 - upgrade legacy_screen_char_t.
            NSArray<NSData *> *legacyLines = [NSArray castFrom:dictionary[@"lines"]];
            if (!legacyLines) {
                return nil;
            }
            lines_ = [[NSMutableArray alloc] init];
            migrationIndexes = [NSMutableDictionary dictionary];
            [legacyLines enumerateObjectsUsingBlock:^(NSData * _Nonnull legacyData, NSUInteger idx, BOOL * _Nonnull stop) {
                iTermExternalAttributeIndex *migrationIndex = nil;
                [lines_ addObject:[[legacyData migrateV1ToV3:&migrationIndex] mutableCopy]];
                if (migrationIndex) {
                    migrationIndexes[@(idx)] = migrationIndex;
                }
            }];
        }
        if (!lines_) {
            return nil;
        }

        // Deprecated: migration code path. Modern dicts have `metadata` instead.
        [[NSArray castFrom:dictionary[@"timestamps"]] enumerateObjectsUsingBlock:^(NSNumber *timestamp,
                                                                                   NSUInteger idx,
                                                                                   BOOL * _Nonnull stop) {
            if (idx >= lineInfos_.count) {
                DLog(@"Too many lineInfos");
                *stop = YES;
                return;
            }
            lineInfos_[idx].timestamp = timestamp.doubleValue;
        }];
        [[NSArray castFrom:dictionary[@"metadata"]] enumerateObjectsUsingBlock:^(NSArray *entry,
                                                                                 NSUInteger idx,
                                                                                 BOOL * _Nonnull stop) {
            if (idx >= lineInfos_.count) {
                DLog(@"Too many lineInfos");
                *stop = YES;
                return;
            }
            [lineInfos_[idx] decodeMetadataArray:entry];
        }];
        [migrationIndexes enumerateKeysAndObjectsUsingBlock:^(NSNumber * _Nonnull idx, iTermExternalAttributeIndex * _Nonnull ea, BOOL * _Nonnull stop) {
            [lineInfos_[idx.integerValue] setExternalAttributeIndex:ea];
        }];
        cursor_ = [NSDictionary castFrom:dictionary[@"cursor"]].gridCoord;
        _wrapPendingAtMargin = ([NSNumber castFrom:dictionary[kGridEncodedWrapPendingAtMarginKey]].boolValue &&
                                cursor_.x > 0 &&
                                cursor_.x < size_.width);
        scrollRegionRows_ = [NSDictionary castFrom:dictionary[@"scrollRegionRows"]].gridRange;
        scrollRegionCols_ = [NSDictionary castFrom:dictionary[@"scrollRegionCols"]].gridRange;
        useScrollRegionCols_ = [NSNumber castFrom:dictionary[@"useScrollRegionCols"]].boolValue;
        NSData *data = [NSData castFrom:dictionary[@"savedDefaultCharData"]];
        if (data.length == sizeof(savedDefaultChar_)) {
            memmove(&savedDefaultChar_, data.bytes, sizeof(savedDefaultChar_));
        }
        _preferredCursorPosition = cursor_;
        // Lines saved before imageFound existed decode with it set, and states older than
        // per-line metadata have none, so get it right for the screen once, here.
        [self updateMayContainImageOnAllLines];
        _haveSavedScrollRegion = YES;
        _savedScrollRegionGridSize = size_;
        _savedScrollRegionRows = scrollRegionRows_;
        _savedScrollRegionCols = scrollRegionCols_;
        _savedUseScrollRegionCols = useScrollRegionCols_;
        [self markAllCharsDirty:YES updateTimestamps:NO];
        // Restore the content generation from the POD (the value -encode: wrote) so an
        // unchanged restored grid is not rewritten, and raise the shared floor so future
        // allocations stay above it. A pre-upgrade save lacks this key; such a grid keeps
        // the fresh value assigned above and is re-saved under the new (…V2) key.
        NSNumber *savedContentGeneration = [NSNumber castFrom:dictionary[@"contentGeneration"]];
        if (savedContentGeneration) {
            _contentGeneration = savedContentGeneration.longLongValue;
            iTermGenerationRaiseFloorAbove(_contentGeneration);
        }
    }
    return self;
}

- (BOOL)canTakeFastPath {
    if (self.haveScrollRegion) {
        return NO;
    }
    if (_knownDWCFreeLines < size_.height) {
        return NO;
    }
    return YES;
}

- (void)didAppendDWCFreeLines:(int)count {
    _knownDWCFreeLines = MIN(size_.height, _knownDWCFreeLines + count);
}

- (void)resetDWCFreeCount {
    _knownDWCFreeLines = 0;
}

- (NSMutableData *)lineDataAtLineNumber:(int)lineNumber {
    if (lineNumber >= 0 && lineNumber < size_.height) {
        return [lines_ objectAtIndex:(screenTop_ + lineNumber) % size_.height];
    } else {
        return nil;
    }
}

- (iTermImmutableMetadata)immutableMetadataAtLineNumber:(int)lineNumber {
    return iTermMetadataMakeImmutable([self metadataAtLineNumber:lineNumber]);
}

- (iTermMetadata)metadataAtLineNumber:(int)lineNumber {
    return [self lineInfoAtLineNumber:lineNumber].metadata;
}

NS_INLINE iTermExternalAttributeIndex *VT100GridGetExternalAttributes(VT100Grid *self, int line, BOOL create) {
    const int i = VT100GridLineInfoIndex(self, line);
    if (i < 0) {
        return nil;
    }
    VT100LineInfo *info = self->lineInfos_[i];
    if (!info) {
        return nil;
    }
    if (!create) {
        return iTermMetadataGetExternalAttributesIndex(info.metadata);
    }
    return [info externalAttributesCreatingIfNeeded:YES];
}

- (iTermExternalAttributeIndex *)externalAttributesOnLine:(int)line
                                           createIfNeeded:(BOOL)createIfNeeded {
    return [[self lineInfoAtLineNumber:line] externalAttributesCreatingIfNeeded:createIfNeeded];
}

- (void)setMetadata:(iTermMetadata)metadata forLineNumber:(int)lineNumber {
    VT100LineInfo *info = [self lineInfoAtLineNumber:lineNumber];
    info.metadata = metadata;
}

NS_INLINE screen_char_t *VT100GridScreenCharsAtLine(VT100Grid *self, int lineNumber) {
#if DEBUG
    assert(lineNumber >= 0);
#endif
    const int i = (self->screenTop_ + lineNumber) % self->size_.height;
    return self->lines_[i].mutableBytes;
}

- (const screen_char_t *)immutableScreenCharsAtLineNumber:(int)lineNumber {
    return VT100GridScreenCharsAtLine(self, lineNumber);
}

- (screen_char_t *)screenCharsAtLineNumber:(int)lineNumber {
    [self resetDWCFreeCount];
    return VT100GridScreenCharsAtLine(self, lineNumber);
}

// Returns a mutable pointer that you promise not to put double-width characters into.
- (screen_char_t *)dwcFreeScreenCharsAtLineNumber:(int)lineNumber {
    return VT100GridScreenCharsAtLine(self, lineNumber);
}

- (NSInteger)numberOfCellsUsedInRange:(VT100GridRange)range {
    __block NSInteger sum = 0;

    [self enumerateCellsInRect:VT100GridRectMake(0, range.location, self.size.width, range.length) block:^(VT100GridCoord coord, screen_char_t c, iTermExternalAttribute *ea, BOOL *stop) {
        if (c.complexChar || c.code || c.image) {
            sum += 1;
        }
    }];

    return sum;
}

static int VT100GridIndex(int screenTop, int lineNumber, int height) {
    if (lineNumber >= 0 && lineNumber < height) {
        return (screenTop + lineNumber) % height;
    } else {
        return -1;
    }
}

NS_INLINE int VT100GridLineInfoIndex(VT100Grid *self, int lineNumber) {
    return VT100GridIndex(self->screenTop_, lineNumber, self->size_.height);
}

- (VT100LineInfo *)lineInfoAtLineNumber:(int)lineNumber {
    const int index = VT100GridIndex(screenTop_, lineNumber, size_.height);
    if (index < 0) {
        return nil;
    }
    return lineInfos_[index];
}

- (NSArray<VT100LineInfo *> *)metadataArray {
    NSMutableArray<VT100LineInfo *> *result = [NSMutableArray array];
    for (int i = 0; i < self.size.height; i++) {
        [result addObject:[self lineInfoAtLineNumber:i]];
    }
    return result;
}

- (int64_t)contentGeneration {
    return _contentGeneration;
}

// For callers that mutate grid-wide state -encode: serializes (via a path that
// bypasses the grid's own dirtying) but do not touch a specific line, so the grid
// is not skipped on the next restorable-state save. For a per-LINE change use
// -markLineDidChange:, which also makes copyDirtyFromGrid: copy it.
- (void)markContentDidChange {
    VT100GridDidChangeContent(&_contentGeneration);
}

// For a per-line change that -encode: serializes but does not go through
// markCharsDirty:, i.e. per-line metadata (rtlFound/lineAttribute/timestamp) or the
// continuation (EOL) cell. Marks the line dirty over its full width AND bumps the
// content generation. Both are required: copyDirtyFromGrid: only copies a line's
// cells+metadata into the immutable (encoded) grid when the line is dirty, but it
// adopts the content generation unconditionally, so bumping without dirtying would
// re-encode the immutable grid with stale content and then freeze it.
- (void)markLineDidChange:(int)line {
    [[self lineInfoAtLineNumber:line] setDirty:YES
                                       inRange:VT100GridRangeMake(0, size_.width)
                             updateTimestampTo:0];
    VT100GridDidChangeContent(&_contentGeneration);
}

- (void)setLineAttribute:(iTermLineAttribute)lineAttribute onLine:(int)line {
    VT100LineInfo *lineInfo = [self lineInfoAtLineNumber:line];
    iTermMetadata metadata = lineInfo.metadata;
    if (metadata.lineAttribute == lineAttribute) {
        return;
    }
    metadata.lineAttribute = lineAttribute;
    lineInfo.metadata = metadata;
    // lineAttribute lives in per-line metadata, which markCharsDirty: does not
    // cover, and it changes what is drawn (normal vs. double-size glyphs), so
    // the line has to be dirtied and the content generation bumped.
    [self markLineDidChange:line];
}

- (void)setLineAttribute:(iTermLineAttribute)lineAttribute
             onLinesFrom:(int)firstLine
                      to:(int)lastLine {
    for (int y = MAX(0, firstLine); y <= MIN(lastLine, size_.height - 1); y++) {
        [self setLineAttribute:lineAttribute onLine:y];
    }
}

static inline BOOL VT100GridCharsHaveSameColors(const screen_char_t *a, const screen_char_t *b) {
    return (a->foregroundColor == b->foregroundColor &&
            a->fgGreen == b->fgGreen &&
            a->fgBlue == b->fgBlue &&
            a->foregroundColorMode == b->foregroundColorMode &&
            a->backgroundColor == b->backgroundColor &&
            a->bgGreen == b->bgGreen &&
            a->bgBlue == b->bgBlue &&
            a->backgroundColorMode == b->backgroundColorMode);
}

- (iTermExternalAttribute *)externalAttributeForFillChar:(const screen_char_t *)c {
    if (c->foregroundColorMode != ColorModeExternal && c->backgroundColorMode != ColorModeExternal) {
        return nil;
    }
    if (!VT100GridCharsHaveSameColors(c, &_defaultChar)) {
        return nil;
    }
    return [delegate_ gridDefaultExternalAttribute];
}

// Lines cleared by copying defaultChar lose their external attributes when their
// metadata is reset. Give them the dual-mode attribute, if any.
- (void)setFillExternalAttribute:(iTermExternalAttribute *)ea onClearedLine:(int)lineNumber {
    [[self externalAttributesOnLine:lineNumber createIfNeeded:YES] setAttributes:ea
                                                                             at:0
                                                                          count:size_.width];
}

// Gives fillEA to cells on the line that have fill's colors but no external
// attribute: cells left holding the fill character after content was copied
// over part of the row. Content cells with dual-mode colors already have one.
- (void)setFillExternalAttribute:(iTermExternalAttribute *)fillEA
       onUnattributedCellsOfLine:(int)lineNumber
                            like:(const screen_char_t *)fill {
    const screen_char_t *line = [self immutableScreenCharsAtLineNumber:lineNumber];
    iTermExternalAttributeIndex *eaIndex = [self externalAttributesOnLine:lineNumber createIfNeeded:YES];
    for (int x = 0; x < size_.width; x++) {
        if (eaIndex[x] != nil) {
            continue;
        }
        if (VT100GridCharsHaveSameColors(&line[x], fill)) {
            [eaIndex setAttributes:fillEA at:x count:1];
        }
    }
}

- (void)clearAllWithChar:(screen_char_t)c {
    [self setLineAttribute:iTermLineAttributeSingleWidth
               onLinesFrom:0
                        to:size_.height - 1];
    [self setCharsFrom:VT100GridCoordMake(0, 0)
                    to:VT100GridCoordMake(size_.width - 1, size_.height - 1)
                toChar:c
    externalAttributes:nil];
}

- (void)markCharDirty:(BOOL)dirty at:(VT100GridCoord)coord updateTimestamp:(BOOL)updateTimestamp {
    DLog(@"Mark %@ dirty=%@ delegate=%@", VT100GridCoordDescription(coord), @(dirty), delegate_);

    if (!dirty) {
        allDirty_ = NO;
    } else {
        VT100GridDidChangeContent(&_contentGeneration);
    }
    VT100LineInfo *lineInfo = [self lineInfoAtLineNumber:coord.y];
    [lineInfo setDirty:dirty
               inRange:VT100GridRangeMake(coord.x, 1)
     updateTimestampTo:updateTimestamp ? self.currentDate : 0];
    _hasChanged = YES;
}

// Marks a single cell dirty for redraw WITHOUT bumping the content generation, for
// a change that affects rendering but not what -encode: serializes (e.g. the
// cursor shape set by DECSCUSR, which apps like vim toggle constantly). Mirrors the
// deliberately non-bumping markAllCharsDirty:updateTimestamps:NO redraw path; using
// the bumping markCharDirty: here would re-save the whole grid on every cursor-style
// change and defeat the delta encoding for interactive sessions.
- (void)markCharDirtyForRedrawAt:(VT100GridCoord)coord {
    [[self lineInfoAtLineNumber:coord.y] setDirty:YES
                                          inRange:VT100GridRangeMake(coord.x, 1)
                                updateTimestampTo:0];
    _hasChanged = YES;
}

- (void)markCharsDirty:(BOOL)dirty inRectFrom:(VT100GridCoord)from to:(VT100GridCoord)to {
    DLog(@"Mark rect from %@ to %@ dirty=%@ delegate=%@", VT100GridCoordDescription(from), VT100GridCoordDescription(to), @(dirty), delegate_);
    assert(from.x <= to.x);
    if (!dirty) {
        allDirty_ = NO;
    } else {
        VT100GridDidChangeContent(&_contentGeneration);
    }
    const VT100GridRange xrange = VT100GridRangeMake(from.x, to.x - from.x + 1);
    const NSTimeInterval timestamp = self.currentDate;
    for (int y = from.y; y <= to.y; y++) {
        const int index = VT100GridIndex(screenTop_, y, size_.height);
        if (index < 0) {
            continue;
        }
        [lineInfos_[index] setDirty:dirty
                            inRange:xrange
                  updateTimestampTo:dirty ? timestamp : 0];
    }
    _hasChanged = YES;
}

- (void)markAllCharsDirty:(BOOL)dirty updateTimestamps:(BOOL)updateTimestamps {
    DLog(@"Mark all chars dirty=%@ delegate=%@", @(dirty), delegate_);

    if (dirty) {
        // Fast path
        const VT100GridRange horizontalRange = VT100GridRangeMake(0, size_.width);
        const NSTimeInterval timestamp = self.currentDate;
        if (allDirty_ && (!updateTimestamps || _allDirtyTimestamp == timestamp)) {
            // Nothing changed.
            return;
        }
        allDirty_ = YES;
        if (updateTimestamps) {
            _allDirtyTimestamp = timestamp;
            // updateTimestamps:YES rewrites every line's timestamp, which -encode:
            // serializes in per-line metadata, so this IS a content change: bump the
            // generation (the lines dirtied below make copyDirtyFromGrid: copy the
            // new timestamps into the immutable grid).
            VT100GridDidChangeContent(&_contentGeneration);
        }
        // The updateTimestamps:NO path only flips dirty flags: a redraw signal that
        // changes no serialized state, so it must NOT bump. Bumping there would
        // re-save idle grids perpetually. A redraw-only caller like restoreState:
        // would push the immutable grid's generation past the mutable grid's and
        // trip the delta encoder's regression self-heal every sync.
        [lineInfos_ enumerateObjectsUsingBlock:^(VT100LineInfo * _Nonnull lineInfo, NSUInteger idx, BOOL * _Nonnull stop) {
            [lineInfo setDirty:YES inRange:horizontalRange updateTimestampTo:updateTimestamps ? timestamp : 0];
        }];
        return;
    }
    _hasChanged = YES;
    allDirty_ = dirty;
    [self markCharsDirty:dirty
              inRectFrom:VT100GridCoordMake(0, 0)
                      to:VT100GridCoordMake(size_.width - 1, size_.height - 1)];
}

- (void)markCharsDirty:(BOOL)dirty inRun:(VT100GridRun)run {
    DLog(@"Mark chars in run (origin=%@, length=%@) dirty=%@ delegate=%@", VT100GridCoordDescription(run.origin), @(run.length), @(dirty), delegate_);

    if (!dirty) {
        allDirty_ = NO;
    }
    for (NSValue *value in [self rectsForRun:run]) {
        VT100GridRect rect = [value gridRectValue];
        [self markCharsDirty:dirty inRectFrom:rect.origin to:VT100GridRectMax(rect)];
    }
}

- (BOOL)isCharDirtyAt:(VT100GridCoord)coord {
    if (allDirty_) {
        return YES;
    }
    VT100LineInfo *lineInfo = [self lineInfoAtLineNumber:coord.y];
    return [lineInfo isDirtyAtOffset:coord.x];
}

- (NSIndexSet *)dirtyIndexesOnLine:(int)line {
    if (allDirty_) {
        return [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.size.width)];
    }
    VT100LineInfo *lineInfo = [self lineInfoAtLineNumber:line];
    return [lineInfo dirtyIndexes];
}

- (BOOL)isAnyCharDirty {
    if (allDirty_) {
        return YES;
    }
    for (int y = 0; y < size_.height; y++) {
        VT100LineInfo *lineInfo = [self lineInfoAtLineNumber:y];
        if ([lineInfo anyCharIsDirty]) {
            return YES;
        }
    }
    return NO;
}

- (VT100GridRange)dirtyRangeForLine:(int)y {
    if (allDirty_) {
        return VT100GridRangeMake(0, self.size.width);
    }
    VT100LineInfo *lineInfo = [self lineInfoAtLineNumber:y];
    return [lineInfo dirtyRange];
}

- (BOOL)isAllDirty {
    return allDirty_;
}

- (void)setAllDirty:(BOOL)allDirty {
    if (allDirty && !allDirty_) {
        // Entering an all-dirty epoch: reserve a fresh, never-reused block of
        // `height` generations so generationForLine: can give each line a distinct
        // identity below. O(1) (one atomic) rather than bumping every line, which
        // matters because this is on the hot scroll path.
        _allDirtyGenerationBase = VT100LineInfoAllocateGenerationBlock(MAX(1, size_.height));
    }
    allDirty_ = allDirty;
}

- (int64_t)generationForLine:(int)y {
    const int64_t perLine = [[self lineInfoAtLineNumber:y] generation];
    if (allDirty_) {
        // Everything is dirty but setAllDirty: (unlike markAllCharsDirty:) does not
        // advance per-line generations. Hand out a distinct fresh identity per line
        // from the reserved block so the row cache misses uniformly. Take the max
        // with the per-line value so a line individually dirtied after the epoch
        // began (which got a generation past the reserved block) still wins.
        return MAX(perLine, _allDirtyGenerationBase + y);
    }
    return perLine;
}

- (int)cursorX {
    return cursor_.x;
}

- (int)cursorY {
    return cursor_.y;
}

- (BOOL)currentLineIsDoubleWidth {
    return iTermLineAttributeIsDoubleWidth([self lineInfoAtLineNumber:cursor_.y].metadata.lineAttribute);
}

- (BOOL)lineIsDoubleWidth:(int)lineNumber {
    return iTermLineAttributeIsDoubleWidth([self lineInfoAtLineNumber:lineNumber].metadata.lineAttribute);
}

// Snap x to an even position on double-width lines.
- (int)clampedCursorX:(int)x onLine:(int)y {
    if ([self lineIsDoubleWidth:y] && (x % 2) != 0 && x < size_.width) {
        return x & ~1;
    }
    return x;
}

- (BOOL)wrapPendingAtMargin {
    return _wrapPendingAtMargin;
}

- (BOOL)wrapPending {
    return _wrapPendingAtMargin || cursor_.x >= size_.width;
}

- (int)pendingWrapAwareCursorX {
    if (self.wrapPending) {
        return MAX(0, cursor_.x - 1);
    }
    return cursor_.x;
}

// Clears the flag without moving the cursor. Every cursor setter calls this: a cursor placed
// anywhere, even right of the right margin, is an ordinary position with nothing pending.
- (void)clearWrapPendingAtMargin {
    if (_wrapPendingAtMargin) {
        _wrapPendingAtMargin = NO;
        VT100GridDidChangeContent(&_contentGeneration);
    }
}

- (void)setWrapPendingAtMargin {
    ITAssertWithMessage(cursor_.x > 0 && cursor_.x < size_.width,
                        @"A wrap pending at a margin needs the cursor inside the screen, not at %d of %d",
                        cursor_.x, size_.width);
    if (!_wrapPendingAtMargin) {
        _wrapPendingAtMargin = YES;
        VT100GridDidChangeContent(&_contentGeneration);
    }
}

- (void)cancelPendingWrap {
    if (!self.wrapPending) {
        return;
    }
    DLog(@"Cancel pending wrap at x=%d", cursor_.x);
    self.cursorX = self.pendingWrapAwareCursorX;
}

- (void)makeWrapPendingAtCursor {
    if (self.wrapPending) {
        return;
    }
    if (cursor_.x == size_.width - 1) {
        self.cursorX = size_.width;
        return;
    }
    if (useScrollRegionCols_ &&
        cursor_.x == self.rightMargin &&
        cursor_.x >= self.leftMargin) {
        self.cursorX = cursor_.x + 1;
        [self setWrapPendingAtMargin];
    }
}

- (void)setCursorX:(int)cursorX {
    [self clearWrapPendingAtMargin];
    int newX = [self clampedCursorX:MIN(size_.width, MAX(0, cursorX)) onLine:cursor_.y];
    if (newX != cursor_.x) {
        DLog(@"Move cursor x to %d (requested %d)", newX, cursorX);
        cursor_.x = newX;
        VT100GridDidChangeContent(&_contentGeneration);
    }
}

- (void)setCursorY:(int)cursorY {
    [self setCursorY:cursorY resetDWCCount:YES];
}

- (void)setCursorY:(int)cursorY resetDWCCount:(BOOL)resetDWCCount {
    if (_wrapPendingAtMargin) {
        // Moving to another row keeps the column, which is the margin's, not the one right of it.
        cursor_.x -= 1;
        [self clearWrapPendingAtMargin];
    }
    int prev = cursor_.y;
    cursor_.y = MIN(size_.height - 1, MAX(0, cursorY));
    if (cursorY != prev) {
        DLog(@"Move cursor y to %d (requested %d)", cursor_.y, cursorY);
        VT100GridDidChangeContent(&_contentGeneration);
        if (resetDWCCount && cursorY < prev) {
            [self resetDWCFreeCount];
        }
        [delegate_ gridCursorDidChangeLineFrom:prev];
    }
}

- (void)setCursor:(VT100GridCoord)coord {
    [self clearWrapPendingAtMargin];
    const int y = MIN(size_.height - 1, MAX(0, coord.y));
    int x = MIN(size_.width, MAX(0, coord.x));
    x = [self clampedCursorX:x onLine:y];
    if (x != cursor_.x) {
        // setCursorY: below bumps the content generation when y changes, but an
        // x-only move would otherwise go unrecorded.
        cursor_.x = x;
        VT100GridDidChangeContent(&_contentGeneration);
    }
    self.cursorY = y;
}

- (void)setCursorWithoutInvalidatingDWCFreeLineCount:(VT100GridCoord)coord {
    [self clearWrapPendingAtMargin];
    const int y = MIN(size_.height - 1, MAX(0, coord.y));
    const int newX = [self clampedCursorX:MIN(size_.width, MAX(0, coord.x)) onLine:y];
    if (newX != cursor_.x) {
        cursor_.x = newX;
        VT100GridDidChangeContent(&_contentGeneration);
    }
    [self setCursorY:y
       resetDWCCount:NO];
}

// These scalars are @synthesize'd (getter + ivar); we implement the setters so a
// change bumps the content generation for restorable-state delta encoding. They
// are also set through -copyMiscellaneousStateTo:, which would spuriously bump
// the destination, but the copy/adopt paths overwrite _contentGeneration after
// calling it, so those bumps are harmless.
- (void)setScrollRegionRows:(VT100GridRange)scrollRegionRows {
    if (scrollRegionRows.location == scrollRegionRows_.location &&
        scrollRegionRows.length == scrollRegionRows_.length) {
        return;
    }
    scrollRegionRows_ = scrollRegionRows;
    VT100GridDidChangeContent(&_contentGeneration);
}

- (void)setScrollRegionCols:(VT100GridRange)scrollRegionCols {
    if (scrollRegionCols.location == scrollRegionCols_.location &&
        scrollRegionCols.length == scrollRegionCols_.length) {
        return;
    }
    scrollRegionCols_ = scrollRegionCols;
    VT100GridDidChangeContent(&_contentGeneration);
}

- (void)setUseScrollRegionCols:(BOOL)useScrollRegionCols {
    if (useScrollRegionCols == useScrollRegionCols_) {
        return;
    }
    useScrollRegionCols_ = useScrollRegionCols;
    VT100GridDidChangeContent(&_contentGeneration);
}

- (void)setSavedDefaultChar:(screen_char_t)savedDefaultChar {
    if (!memcmp(&savedDefaultChar, &savedDefaultChar_, sizeof(screen_char_t))) {
        return;
    }
    savedDefaultChar_ = savedDefaultChar;
    VT100GridDidChangeContent(&_contentGeneration);
}

- (int)numberOfNonEmptyLinesIncludingWhitespaceAsEmpty:(BOOL)includeWhitespace {
    int numberOfLinesUsed = size_.height;
    NSMutableCharacterSet *allowedCharacters = [[NSMutableCharacterSet alloc] init];
    [allowedCharacters addCharactersInRange:NSMakeRange(0, 1)];
    if (includeWhitespace) {
        [allowedCharacters addCharactersInString:@" \t"];
        [allowedCharacters addCharactersInRange:NSMakeRange(TAB_FILLER, 1)];
        [allowedCharacters addCharactersInRange:NSMakeRange(DWC_RIGHT, 1)];
        [allowedCharacters addCharactersInRange:NSMakeRange(DWC_SKIP, 1)];
        [allowedCharacters addCharactersInRange:NSMakeRange(DWL_SPACER, 1)];
    }
    for(; numberOfLinesUsed > 0; numberOfLinesUsed--) {
        const screen_char_t *line = [self immutableScreenCharsAtLineNumber:numberOfLinesUsed - 1];
        int i;
        for (i = 0; i < size_.width; i++) {
            if (line[i].complexChar ||
                line[i].image ||
                ![allowedCharacters characterIsMember:line[i].code]) {
                break;
            }
        }
        if (i < size_.width) {
            break;
        }
    }

    return numberOfLinesUsed;
}

- (BOOL)lineIsEmpty:(int)n {
    const screen_char_t *line = [self immutableScreenCharsAtLineNumber:n];
    for (int i = 0; i < size_.width; i++) {
        if (line[i].complexChar ||
            line[i].image ||
            line[i].code) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)anyLineDirtyInRange:(NSRange)range {
    for (NSInteger i = 0; i < range.length; i++) {
        if ([self dirtyRangeForLine:range.location + i].length > 0) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)mayContainRTL {
    const int height = size_.height;
    for (int i = 0; i < height; i++) {
        if (lineInfos_[i].metadata.rtlFound) {
            return YES;
        }
    }
    if ([_bidiInfo anyWithBlock:^BOOL(id anObject) {
        return ![anObject isKindOfClass:[NSNull class]];
    }]) {
        return YES;
    }
    return NO;
}

- (int)numberOfLinesUsed {
    return MAX(MIN(size_.height, cursor_.y + 1), [self numberOfNonEmptyLinesIncludingWhitespaceAsEmpty:NO]);
}

- (int)appendLines:(int)numLines
      toLineBuffer:(LineBuffer *)lineBuffer {
    return [self appendLines:numLines toLineBuffer:lineBuffer makeCursorLineSoft:NO];
}

- (int)appendLines:(int)numLines
      toLineBuffer:(LineBuffer *)lineBuffer
makeCursorLineSoft:(BOOL)makeCursorLineSoft {
    assert(numLines <= size_.height);

    // Set numLines to the number of lines on the screen that are in use.
    int i;

    // Push the current screen contents into the scrollback buffer.
    // The maximum number of lines of scrollback are temporarily ignored because this
    // loop doesn't call dropExcessLinesWithWidth.
    int lengthOfNextLine = 0;
    if (numLines > 0) {
        lengthOfNextLine = [self lengthOfLineNumber:0];
    }
    NSMutableIndexSet *imageCodes = nil;
    for (i = 0; i < numLines; ++i) {
        const screen_char_t *line = [self immutableScreenCharsAtLineNumber:i];
        [self addImageCodesOnLine:i to:&imageCodes];
        int currentLineLength = lengthOfNextLine;
        if (i + 1 < size_.height) {
            lengthOfNextLine = [self lengthOfLine:[self immutableScreenCharsAtLineNumber:i+1]];
        } else {
            lengthOfNextLine = -1;
        }

        int continuation = line[size_.width].code;
        if (i == cursor_.y) {
            [lineBuffer setCursor:cursor_.x];
        } else if ((cursor_.x == 0) &&
                   (i == cursor_.y - 1) &&
                   (lengthOfNextLine == 0) &&
                   line[size_.width].code != EOL_HARD) {
            // This line is continued, the next line is empty, and the cursor is
            // on the first column of the next line. Pull it up.
            // NOTE: This was cursor_.x + 1, but I'm pretty sure that's wrong as it would always be 1.
            [lineBuffer setCursor:currentLineLength];
        }

        // NOTE: When I initially wrote the session restoration code, there was
        // an '|| (i == size.height)' conjunction. It caused issue 3788 so I
        // removed it. Unfortunately, I can't recall why it was added in the
        // first place.
        BOOL isPartial = (continuation != EOL_HARD);
        if (makeCursorLineSoft && !isPartial) {
            isPartial = (i + 1 == numLines &&
                         self.cursor.y == i &&
                         self.cursor.x == [self lengthOfLineNumber:i]);
        }
        VT100LineInfo *lineInfo = [self lineInfoAtLineNumber:i];
        const iTermLineAttribute lineAttr = lineInfo.metadata.lineAttribute;
        if (iTermLineAttributeIsDoubleWidth(lineAttr) && currentLineLength > 0) {
            iTermExternalAttributeIndex *eaIndex =
                [lineInfo externalAttributesCreatingIfNeeded:YES];
            [eaIndex mutateAttributesFrom:0 to:currentLineLength - 1 block:^iTermExternalAttribute *(iTermExternalAttribute *old) {
                return old ? [old copyWithLineAttribute:lineAttr]
                           : [iTermExternalAttribute attributeWithLineAttribute:lineAttr];
            }];
        }
        [lineBuffer appendLine:line
                        length:currentLineLength
                       partial:isPartial
                         width:size_.width
                      metadata:[lineInfo immutableMetadata]
                  continuation:line[size_.width]];
#ifdef DEBUG_RESIZEDWIDTH
        NSLog(@"Appended a line. now have %d lines for width %d\n",
              [lineBuffer numLinesWithWidth:size_.width], size_.width);
#endif
    }
    [lineBuffer commitLastBlock];
    [self reportImageCodes:imageCodes appendedToLineBuffer:lineBuffer];

    return numLines;
}

- (NSTimeInterval)timestampForLine:(int)y {
    return [[self lineInfoAtLineNumber:y] metadata].timestamp;
}

- (int)lengthOfLineNumber:(int)lineNumber {
    const screen_char_t *line = [self immutableScreenCharsAtLineNumber:lineNumber];
    return [self lengthOfLine:line];
}

- (int)lengthOfLine:(const screen_char_t *)line {
    int lineLength = 0;
    // Figure out the line length.
    if (line[size_.width].code == EOL_SOFT) {
        lineLength = size_.width;
    } else if (line[size_.width].code == EOL_DWC) {
        lineLength = size_.width - 1;
    } else {
        for (lineLength = size_.width - 1; lineLength >= 0; --lineLength) {
            if (line[lineLength].code && !ScreenCharIsDWC_SKIP(line[lineLength])) {
                break;
            }
        }
        ++lineLength;
    }
    return lineLength;
}

- (int)continuationMarkForLineNumber:(int)lineNumber {
    const screen_char_t *line = [self immutableScreenCharsAtLineNumber:lineNumber];
    return line[size_.width].code;
}

- (int)indexOfLineNumber:(int)lineNumber {
    while (lineNumber < 0) {
        lineNumber += size_.height;
    }
    return (screenTop_ + lineNumber) % size_.height;
}

- (void)fastPathScrollLinesAtAndAboveCursorIntoLineBuffer:(LineBuffer *)lineBuffer {
    const int y = self.cursor.y;
    if (y == 0) {
        return;
    }
    [self setAllDirty:YES];

    CTVector(iTermAppendItem) items;
    const int width = self.size.width;
    CTVectorCreate(&items, y);
    NSMutableIndexSet *imageCodes = nil;
    for (int i = 0; i < y; i++) {
        [self addImageCodesOnLine:i to:&imageCodes];
        const screen_char_t *line = VT100GridScreenCharsAtLine(self, i);
        const screen_char_t continuation = line[width];
        iTermAppendItem item = {
            .buffer = line,
            .length = [self lengthOfLine:line],
            .partial = continuation.code != EOL_HARD,
            .metadata = [self immutableMetadataAtLineNumber:i],
            .continuation = continuation
        };
        if (!item.partial || item.length > 0) {
            DLog(@"Scroll line %d above cursor into linebuffer: %@", i, ScreenCharArrayToStringDebug(item.buffer, item.length));
            CTVectorAppend(&items, item);
        }
    }
    const int x = self.cursor.x;
    if (x > 0) {
        // Append partial line with cursor
        screen_char_t *line = VT100GridScreenCharsAtLine(self, y);
        const screen_char_t continuation = line[width];
        iTermAppendItem item = {
            .buffer = line,
            .length = MIN(x, [self lengthOfLine:line]),
            .partial = YES,
            .metadata = [self immutableMetadataAtLineNumber:y],
            .continuation = continuation
        };
        if (item.length > 0) {
            DLog(@"Scroll partial line %d with cursor into linebuffer: %@", y, ScreenCharArrayToStringDebug(item.buffer, item.length));
            CTVectorAppend(&items, item);
            [self addImageCodesOnLine:y to:&imageCodes];
        }
    }
    [lineBuffer appendLines:&items width:width];
    CTVectorDestroy(&items);
    [self reportImageCodes:imageCodes appendedToLineBuffer:lineBuffer];
    screenTop_ = (screenTop_ + y) % size_.height;
    _haveScrolled = YES;

    // Clear the bottom lines which have scrolled in.
    const int height = self.size.height;
    const screen_char_t *first = nil;
    iTermExternalAttribute *fillEA = [self externalAttributeForFillChar:&_defaultChar];
    for (int i = 0; i <= y; i++) {
        const int line = height - i - 1;
        screen_char_t *chars = VT100GridScreenCharsAtLine(self, line);
        if (!first) {
            [self clearLineDataBytes:chars count:width];
            first = chars;
        } else {
            memcpy(chars, first, (width + 1) * sizeof(screen_char_t));
        }
        const int j = VT100GridLineInfoIndex(self, line);
        [lineInfos_[j] resetMetadata];
        if (fillEA) {
            [self setFillExternalAttribute:fillEA onClearedLine:line];
        }
    }

    // Advance the generation of the recycled (now-blank) lines. setAllDirty:YES
    // above only flips the allDirty_ flag and resetMetadata does not touch the
    // generation, so without this the rotated-in bottom lines would keep
    // advertising the generation (and content identity) of the top-of-screen
    // rows they used to hold, and the per-row draw cache would render them as
    // ghost copies of that old text.
    [self markCharsDirty:YES
              inRectFrom:VT100GridCoordMake(0, height - y - 1)
                      to:VT100GridCoordMake(width - 1, height - 1)];
}

- (int)scrollWholeScreenUpIntoLineBuffer:(LineBuffer *)lineBuffer
                     unlimitedScrollback:(BOOL)unlimitedScrollback {
    if (_knownDWCFreeLines < size_.height) {
        [self resetDWCFreeCount];
    }
    // Mark the cursor's previous location dirty. This fixes a rare race condition where
    // the cursor is not erased.
    // TODO: I'm not sure this still exists post-refactoring.
    if (cursor_.x < size_.width) {
      [self markCharDirty:YES at:cursor_ updateTimestamp:YES];
    }

    // Add the top line to the scrollback
    int numLinesDropped = [self appendLineToLineBuffer:lineBuffer
                                   unlimitedScrollback:unlimitedScrollback];

    // Increment screenTop_, effectively scrolling the lines & dirty up by one line.
    screenTop_ = (screenTop_ + 1) % size_.height;
    _haveScrolled = YES;
    // Empty contents of last line on screen.
    NSMutableData *lastLineData = [self lineDataAtLineNumber:(size_.height - 1)];
    if (lastLineData) {  // This if statement is just to quiet the analyzer.
        [self clearLineDataBytes:lastLineData.mutableBytes count:lastLineData.length / sizeof(screen_char_t)];
        const int i = VT100GridLineInfoIndex(self, size_.height - 1);
        if (i >= 0) {
            [lineInfos_[i] resetMetadata];
            iTermExternalAttribute *fillEA = [self externalAttributeForFillChar:&_defaultChar];
            if (fillEA) {
                [self setFillExternalAttribute:fillEA onClearedLine:size_.height - 1];
            }
        }
    }

    // Mark new line at bottom of screen dirty and update its timestamp.
    [self markCharsDirty:YES
              inRectFrom:VT100GridCoordMake(0, size_.height - 1)
                      to:VT100GridCoordMake(size_.width - 1, size_.height - 1)];
    if (!lineBuffer) {
        // Mark everything dirty if we're not using the scrollback buffer.
        [self markAllCharsDirty:YES updateTimestamps:NO];
    }

    DLog(@"scrolled screen up by 1 line");
    return numLinesDropped;
}

- (int)scrollUpIntoLineBuffer:(LineBuffer *)lineBuffer
          unlimitedScrollback:(BOOL)unlimitedScrollback
      useScrollbackWithRegion:(BOOL)useScrollbackWithRegion
                    softBreak:(BOOL)softBreak
             sentToLineBuffer:(out BOOL *)sentToLineBuffer {
    const int scrollTop = self.topMargin;
    const int scrollBottom = self.bottomMargin;
    const int scrollLeft = self.leftMargin;
    const int scrollRight = self.rightMargin;

    assert(scrollTop >= 0 && scrollTop < size_.height);
    assert(scrollBottom >= 0 && scrollBottom < size_.height);
    assert(scrollTop <= scrollBottom );

    if (![self haveScrollRegion]) {
        // Scroll the whole screen. This is the fast path.
        if (sentToLineBuffer) {
            *sentToLineBuffer = YES;
        }
        if (!lineBuffer) {
            [delegate_ gridWillScrollUpRowsFrom:0 through:size_.height - 1 grid:self intoLineBuffer:NO];
        }
        return [self scrollWholeScreenUpIntoLineBuffer:lineBuffer
                                   unlimitedScrollback:unlimitedScrollback];
    } else {
        // Scroll a region

        int numLinesDropped = 0;
        const BOOL appendsToLineBuffer = (scrollTop == 0 && useScrollbackWithRegion && ![self haveColumnScrollRegion]);
        [delegate_ gridWillScrollUpRowsFrom:scrollTop
                                    through:scrollBottom
                                       grid:self
                             intoLineBuffer:appendsToLineBuffer && lineBuffer != nil];
        // Not scrolling the whole screen.
        if (appendsToLineBuffer) {
            // A line is being scrolled off the top of the screen so add it to
            // the scrollback buffer.
            if (sentToLineBuffer) {
                *sentToLineBuffer = YES;
            }
            numLinesDropped = [self appendLineToLineBuffer:lineBuffer
                                       unlimitedScrollback:unlimitedScrollback];
        } else {
            if (sentToLineBuffer) {
                *sentToLineBuffer = NO;
            }
        }
        // TODO: formerly, scrollTop==scrollBottom was a no-op but I think that's wrong. See what other terms do.
        [self scrollRect:VT100GridRectMake(scrollLeft,
                                           scrollTop,
                                           scrollRight - scrollLeft + 1,
                                           scrollBottom - scrollTop + 1)
                    downBy:-1
               softBreak:softBreak];
        // Absolute line numbers referring to positions in the grid are no longer meaningful.
        // Although the grid didn't change everywhere, this is the simplest way to ensure that
        // things like search results get updated.
        [self setAllDirty:YES];

        return numLinesDropped;
    }
}

- (int)resetWithLineBuffer:(LineBuffer *)lineBuffer
        unlimitedScrollback:(BOOL)unlimitedScrollback
        preserveCursorLine:(BOOL)preserveCursorLine
     additionalLinesToSave:(int)additionalLinesToSave {
    [self resetDWCFreeCount];
    self.scrollRegionRows = VT100GridRangeMake(0, size_.height);
    self.scrollRegionCols = VT100GridRangeMake(0, size_.width);
    int numLinesToScroll;
    if (preserveCursorLine) {
        numLinesToScroll = MAX(0, cursor_.y - additionalLinesToSave);
    } else {
        numLinesToScroll = [self lineNumberOfLastNonEmptyLine] + 1;
    }
    int numLinesDropped = 0;
    for (int i = 0; i < numLinesToScroll; i++) {
        numLinesDropped += [self scrollUpIntoLineBuffer:lineBuffer
                                    unlimitedScrollback:unlimitedScrollback
                                useScrollbackWithRegion:NO
                                              softBreak:NO
                                       sentToLineBuffer:nil];
    }
    self.cursor = VT100GridCoordMake(0, 0);

    const VT100GridCoord topLeft = VT100GridCoordMake(0, preserveCursorLine ? 1 + additionalLinesToSave : 0);
    const VT100GridCoord bottomRight = VT100GridCoordMake(size_.width - 1, size_.height - 1);
    // DEC specifies that a reset returns the screen to single-height,
    // single-width lines. Only the lines scrolled into history above had their
    // metadata recycled; the rest are just blanked here, and the preserved lines
    // above topLeft keep their content and so keep their attribute.
    [self setLineAttribute:iTermLineAttributeSingleWidth
               onLinesFrom:topLeft.y
                        to:bottomRight.y];
    [self setCharsFrom:topLeft
                    to:bottomRight
                toChar:[self defaultChar]
    externalAttributes:nil];

    return numLinesDropped;
}

- (void)moveWrappedCursorLineToTopOfGrid {
    if (cursor_.y < 0) {
        return;  // Not sure how this would happen, but the old code in -[VT100Screen clearScreen] had this check.
    }
    int sourceLineNumber = [self cursorLineNumberIncludingPrecedingWrappedLines];
    for (int i = 0; i < sourceLineNumber; i++) {
        [self scrollWholeScreenUpIntoLineBuffer:nil unlimitedScrollback:NO];
    }
    self.cursorY = cursor_.y - sourceLineNumber;
}

- (int)moveCursorDownOneLineScrollingIntoLineBuffer:(LineBuffer *)lineBuffer
                                unlimitedScrollback:(BOOL)unlimitedScrollback
                            useScrollbackWithRegion:(BOOL)useScrollbackWithRegion
                                         willScroll:(void (^)(void))willScroll
                                   sentToLineBuffer:(out BOOL *)sentToLineBuffer {
    // This doesn't call -bottomMargin because it was a hotspot in profiling.
    const int scrollBottom = VT100GridRangeMax(scrollRegionRows_);
    if (sentToLineBuffer) {
        *sentToLineBuffer = NO;
    }
    if (cursor_.y != scrollBottom) {
        // Do not scroll the screen; just move the cursor.
        self.cursorY = cursor_.y + 1;
        DLog(@"moved cursor down by 1 line");
        return 0;
    } else {
        // We are scrolling within a subset of the screen.
        DebugLog(@"scrolled a subset or whole screen up by 1 line");
        if (willScroll) {
            willScroll();
        }
        return [self scrollUpIntoLineBuffer:lineBuffer
                        unlimitedScrollback:unlimitedScrollback
                    useScrollbackWithRegion:useScrollbackWithRegion
                                  softBreak:YES
                           sentToLineBuffer:sentToLineBuffer];
    }
}

- (void)moveCursorLeft:(int)n {
    const int step = [self currentLineIsDoubleWidth] ? 2 : 1;
    if ([self haveColumnScrollRegion]) {
        // Don't allow cursor to wrap around the left margin when there is a
        // column scroll region. If the cursor begins at/right of the left margin, it stops at the
        // left margin. If the cursor begins left of the left margin, it stops at the left edge.
        // A count beyond the width reaches the margin like the width does; clamping it keeps
        // n * step from overflowing.
        int x = cursor_.x - MIN(n, size_.width) * step;
        const int leftMargin = [self leftMargin];

        int limit;
        if (cursor_.x < leftMargin) {
            limit = 0;
        } else {
            limit = leftMargin;
        }

        x = MAX(limit, x);
        self.cursorX = x;
        return;
    }

    while (n > 0) {
        if (self.cursorX == 0 && self.cursorY == 0) {
            // Can't move any farther left.
            return;
        } else if (self.cursorX == 0) {
            // Wrap around?
            switch ([self continuationMarkForLineNumber:self.cursorY - 1]) {
                case EOL_SOFT:
                case EOL_DWC:
                    // Wrap around to the end of the previous line, even if this leaves the cursor
                    // on a DWC_RIGHT.
                    n--;
                    self.cursorX = [self rightMargin];
                    self.cursorY = self.cursorY - 1;
                    break;

                case EOL_HARD:
                    // Can't wrap across EOL_HARD.
                    return;
            }
        } else {
            // Move as far as the left margin
            // n may exceed the width (it carries over wrapped lines), but this step can move at
            // most to the left edge. Clamping keeps n * step from overflowing.
            int x = MAX(0, cursor_.x - MIN(n, size_.width) * step);
            int moved = self.cursorX - x;
            n -= moved / step;
            self.cursorX = x;
        }
    }
}

- (void)moveCursorRight:(int)n {
    // A cursor with a wrap pending at the right margin is on the margin, not right of it.
    [self cancelPendingWrap];
    const int step = [self currentLineIsDoubleWidth] ? 2 : 1;
    // A count beyond the width stops at the margin like the width does; clamping it keeps the
    // sum from overflowing.
    int x = cursor_.x + MIN(n, size_.width) * step;
    int rightMargin = [self rightMargin];
    if (cursor_.x > rightMargin) {
        rightMargin = size_.width - 1;
    }

    x = MIN(x, rightMargin);
    self.cursorX = x;
}

- (void)moveCursorUp:(int)n {
    [self cancelPendingWrap];
    const int scrollTop = self.topMargin;
    int y = MAX(0, MIN(size_.height - 1, cursor_.y - n));
    int x = MIN(cursor_.x, size_.width - 1);
    if (cursor_.y >= scrollTop) {
        [self setCursor:VT100GridCoordMake(x,
                                           y < scrollTop ? scrollTop : y)];
    } else {
        [self setCursor:VT100GridCoordMake(x, y)];
    }
}

- (void)moveCursorDown:(int)n {
    [self cancelPendingWrap];
    const int scrollBottom = self.bottomMargin;
    // A count beyond the height stops at the edge like the height does; clamping it keeps the
    // sum from overflowing.
    int y = MAX(0, MIN(size_.height - 1, cursor_.y + MIN(n, size_.height)));
    int x = MIN(cursor_.x, size_.width - 1);
    if (cursor_.y <= scrollBottom) {
        [self setCursor:VT100GridCoordMake(x,
                                           y > scrollBottom ? scrollBottom : y)];
    } else {
        [self setCursor:VT100GridCoordMake(x, y)];
    }
}

- (void)performBlockWithoutScrollRegions:(void (^NS_NOESCAPE)(void))block {
    const VT100GridRange scrollRegionRows = scrollRegionRows_;
    const VT100GridRange scrollRegionCols = scrollRegionCols_;
    const BOOL useScrollRegionCols = useScrollRegionCols_;

    scrollRegionRows_ = VT100GridRangeMake(0, size_.height);
    scrollRegionCols_ = VT100GridRangeMake(0, size_.width);
    useScrollRegionCols_ = NO;

    block();

    scrollRegionRows_ = scrollRegionRows;
    scrollRegionCols_ = scrollRegionCols;
    useScrollRegionCols_ = useScrollRegionCols;
}

- (void)mutateCharactersInRange:(VT100GridCoordRange)range
                        dwcFree:(BOOL)dwcFree
                          block:(void (^)(screen_char_t *sct,
                                          iTermExternalAttribute **eaOut,
                                          VT100GridCoord coord,
                                          BOOL *stop))block {
    if (!dwcFree) {
        [self resetDWCFreeCount];
    }
    int left = MAX(0, range.start.x);
    for (int y = MAX(0, range.start.y); y <= MIN(range.end.y, size_.height - 1); y++) {
        const int right = MAX(left, y == range.end.y ? range.end.x : size_.width);
        screen_char_t *line = [self lineDataAtLineNumber:y].mutableBytes;
        iTermExternalAttributeIndex *eaIndex = [self externalAttributesOnLine:y createIfNeeded:NO];
        [self markCharsDirty:YES inRun:VT100GridRunMake(left, y, right - left)];
        for (int x = left; x < right; x++) {
            BOOL stop = NO;
            iTermExternalAttribute *ea = eaIndex[x];
            iTermExternalAttribute *originalEa = ea;
            block(&line[x], &ea, VT100GridCoordMake(x, y), &stop);
            if (ea != originalEa) {
                if (!eaIndex) {
                    eaIndex = [self externalAttributesOnLine:y createIfNeeded:YES];
                }
                [eaIndex setAttributes:ea at:x count:1];
            }
            if (stop) {
                return;
            }
        }
        left = 0;
    }
}

- (void)setCharsFrom:(VT100GridCoord)unsafeFrom
                  to:(VT100GridCoord)unsafeTo
              toChar:(screen_char_t)c
  externalAttributes:(iTermExternalAttribute *)attrs {
    if (unsafeFrom.x > unsafeTo.x || unsafeFrom.y > unsafeTo.y) {
        return;
    }
    if (!attrs) {
        attrs = [self externalAttributeForFillChar:&c];
    }
    if (c.complexChar || c.code > 127) {
        [self resetDWCFreeCount];
    }
    const VT100GridCoord from = [self clamp:unsafeFrom];
    const VT100GridCoord to = [self clamp:unsafeTo];
    const BOOL isImage = VT100GridCellIsImage(c);
    for (int y = MAX(0, from.y); y <= MIN(to.y, size_.height - 1); y++) {
        screen_char_t *line = [self screenCharsAtLineNumber:y];
        if (isImage) {
            [self setMayContainImage:YES onLine:y];
        }
        [self erasePossibleDoubleWidthCharInLineNumber:y startingAtOffset:from.x - 1 withChar:c];
        [self erasePossibleDoubleWidthCharInLineNumber:y startingAtOffset:to.x withChar:c];
        const int minX = MAX(0, from.x);
        const int maxX = MIN(to.x, size_.width - 1);
        const BOOL isDWL = [self lineIsDoubleWidth:y];
        for (int x = minX; x <= maxX; x++) {
            if (isDWL && (x % 2) != 0) {
                // Preserve DWL_SPACER on odd cells of double-width lines.
                screen_char_t spacer = c;
                ScreenCharSetDWL_SPACER(&spacer);
                line[x] = spacer;
            } else {
                line[x] = c;
            }
        }
        if (c.code == 0 && to.x == size_.width - 1) {
            line[size_.width] = c;
            line[size_.width].code = EOL_HARD;
        }
        iTermExternalAttributeIndex *eaIndex = [self externalAttributesOnLine:y
                                                               createIfNeeded:attrs != nil];
        [eaIndex setAttributes:attrs
                            at:minX
                         count:maxX - minX + 1];
    }
    [self markCharsDirty:YES inRectFrom:from to:to];
}

#pragma mark - Inline images

// Adds the image codes on a line whose mayContainImage is set, creating *codes if needed. A line
// without the flag costs one test and its cells aren't read. A flagged line whose image cells have
// all been drawn over loses the flag, so it isn't scanned again.
- (void)addImageCodesOnLine:(int)lineNumber to:(NSMutableIndexSet **)codes {
    VT100LineInfo *lineInfo = [self lineInfoAtLineNumber:lineNumber];
    if (!lineInfo.mayContainImage) {
        return;
    }
    if (!*codes) {
        *codes = [NSMutableIndexSet indexSet];
    }
    if (!VT100GridAddImageCodes([self immutableScreenCharsAtLineNumber:lineNumber], size_.width, *codes)) {
        lineInfo.mayContainImage = NO;
    }
}

- (void)reportImageCodes:(NSIndexSet *)codes appendedToLineBuffer:(LineBuffer *)lineBuffer {
    if (codes.count == 0) {
        return;
    }
    DLog(@"Image codes appended to line buffer: %@", codes);
    [delegate_ gridDidAppendImageCodes:codes toLineBuffer:lineBuffer];
}

- (void)setMayContainImage:(BOOL)mayContainImage onLine:(int)lineNumber {
    [self lineInfoAtLineNumber:lineNumber].mayContainImage = mayContainImage;
}

- (NSIndexSet *)imageCodesOnScreen {
    NSMutableIndexSet *codes = [NSMutableIndexSet indexSet];
    for (int y = 0; y < size_.height; y++) {
        [self addImageCodesOnLine:y to:&codes];
    }
    return codes;
}

- (void)updateMayContainImageOnAllLines {
    for (int y = 0; y < size_.height; y++) {
        [self setMayContainImage:VT100GridLineContainsImage([self immutableScreenCharsAtLineNumber:y], size_.width)
                          onLine:y];
    }
}

- (void)setMetadata:(iTermMetadata)metadata forLine:(int)lineNumber {
    [[self lineInfoAtLineNumber:lineNumber] setMetadata:metadata];
}

- (void)setCharsInRun:(VT100GridRun)run toChar:(unichar)code externalAttributes:(iTermExternalAttribute *)ea {
    screen_char_t c = [self defaultChar];
    c.code = code;
    c.complexChar = NO;

    VT100GridCoord max = VT100GridRunMax(run, size_.width);
    int y = run.origin.y;

    if (y == max.y) {
        // Whole run is on one line.
        [self setCharsFrom:run.origin to:max toChar:c externalAttributes:ea];
    } else {
        // Fill partial first line
        [self setCharsFrom:run.origin
                        to:VT100GridCoordMake(size_.width - 1, y)
                    toChar:c
        externalAttributes:ea];
        y++;

        if (y < max.y) {
            // Fill a bunch of full lines
            [self setCharsFrom:VT100GridCoordMake(0, y)
                            to:VT100GridCoordMake(size_.width - 1, max.y - 1)
                        toChar:c
            externalAttributes:ea];
        }

        // Fill possibly-partial last line
        [self setCharsFrom:VT100GridCoordMake(0, max.y)
                        to:VT100GridCoordMake(max.x, max.y)
                    toChar:c
        externalAttributes:ea];
    }
}

- (void)setBackgroundColor:(screen_char_t)bg
                   applyBg:(BOOL)applyBg
           foregroundColor:(screen_char_t)fg
                   applyFg:(BOOL)applyFg
                inRectFrom:(VT100GridCoord)from
                        to:(VT100GridCoord)to {
    for (int y = from.y; y <= to.y; y++) {
        screen_char_t *line = [self screenCharsAtLineNumber:y];
        for (int x = from.x; x <= to.x; x++) {
            if (applyFg) {
                CopyForegroundColor(&line[x], fg);
            }
            if (applyBg) {
                CopyBackgroundColor(&line[x], bg);
            }
        }
        [self markCharsDirty:YES
                  inRectFrom:VT100GridCoordMake(from.x, y)
                          to:VT100GridCoordMake(to.x, y)];
    }
}

- (iTermExternalAttribute *)applySGR:(CSIParam)csi to:(screen_char_t *)cPtr externalAttribute:(iTermExternalAttribute *)attr {
    __block iTermExternalAttribute *updatedAttr = attr;
    VT100GraphicRendition rendition = VT100GraphicRenditionFromCharacter(cPtr, attr);
    for (int i = 0; i < csi.count; i++) {
        switch (VT100GraphicRenditionExecuteSGR(&rendition, &csi, i)) {
            case VT100GraphicRenditionSideEffectNone:
                break;
            case VT100GraphicRenditionSideEffectReset:
                updatedAttr = nil;
                memset(&rendition, 0, sizeof(rendition));
                break;
            case VT100GraphicRenditionSideEffectUpdateExternalAttributes:
                updatedAttr = [iTermExternalAttribute attributeHavingUnderlineColor:rendition.hasUnderlineColor
                                                                     underlineColor:rendition.underlineColor
                                                                           overline:rendition.overline
                                                                                url:updatedAttr.url
                                                                        blockIDList:updatedAttr.blockIDList
                                                                        controlCode:updatedAttr.controlCodeNumber
                                                                 dualModeForeground:VT100GraphicRenditionDualModeFg(&rendition)
                                                                 dualModeBackground:VT100GraphicRenditionDualModeBg(&rendition)];
                break;
            case VT100GraphicRenditionSideEffectSkip2AndUpdateExternalAttributes:
                updatedAttr = [iTermExternalAttribute attributeHavingUnderlineColor:rendition.hasUnderlineColor
                                                                     underlineColor:rendition.underlineColor
                                                                           overline:rendition.overline
                                                                                url:updatedAttr.url
                                                                        blockIDList:updatedAttr.blockIDList
                                                                        controlCode:updatedAttr.controlCodeNumber
                                                                 dualModeForeground:VT100GraphicRenditionDualModeFg(&rendition)
                                                                 dualModeBackground:VT100GraphicRenditionDualModeBg(&rendition)];
                i += 2;
                break;
            case VT100GraphicRenditionSideEffectSkip4AndUpdateExternalAttributes:
                updatedAttr = [iTermExternalAttribute attributeHavingUnderlineColor:rendition.hasUnderlineColor
                                                                     underlineColor:rendition.underlineColor
                                                                           overline:rendition.overline
                                                                                url:updatedAttr.url
                                                                        blockIDList:updatedAttr.blockIDList
                                                                        controlCode:updatedAttr.controlCodeNumber
                                                                 dualModeForeground:VT100GraphicRenditionDualModeFg(&rendition)
                                                                 dualModeBackground:VT100GraphicRenditionDualModeBg(&rendition)];
                i += 4;
                break;
            case VT100GraphicRenditionSideEffectSkip2:
                i += 2;
                break;
            case VT100GraphicRenditionSideEffectSkip4:
                i += 4;
                break;
        }
    }
    VT100GraphicRenditionUpdateForeground(&rendition, YES, cPtr->guarded, cPtr);
    VT100GraphicRenditionUpdateBackground(&rendition, YES, cPtr);
    return updatedAttr;
}

- (void)setSGR:(CSIParam)csi
    inRectFrom:(VT100GridCoord)from
            to:(VT100GridCoord)to {
    for (int y = from.y; y <= to.y; y++) {
        VT100LineInfo *info = [self lineInfoAtLineNumber:y];
        iTermExternalAttributeIndex *eaIndex = [info externalAttributesCreatingIfNeeded:NO];
        screen_char_t *line = [self screenCharsAtLineNumber:y];
        for (int x = from.x; x <= to.x; x++) {
            screen_char_t c = line[x];
            iTermExternalAttribute *attr = eaIndex[x];
            iTermExternalAttribute *updatedAttr = [self applySGR:csi to:&c externalAttribute:attr];
            line[x] = c;
            if (updatedAttr != attr) {
                if (!eaIndex) {
                    eaIndex = [info externalAttributesCreatingIfNeeded:YES];
                }
                eaIndex[x] = updatedAttr;
            }
        }
        [self markCharsDirty:YES
                  inRectFrom:VT100GridCoordMake(from.x, y)
                          to:VT100GridCoordMake(to.x, y)];
    }
}

- (void)setURL:(iTermURL *)url
        inRectFrom:(VT100GridCoord)from
                to:(VT100GridCoord)to {
    for (int y = from.y; y <= to.y; y++) {
        VT100LineInfo *info = [self lineInfoAtLineNumber:y];
        iTermExternalAttributeIndex *eaIndex = [info externalAttributesCreatingIfNeeded:url != nil];
        [eaIndex mutateAttributesFrom:from.x to:to.x block:^iTermExternalAttribute * _Nullable(iTermExternalAttribute * _Nullable old) {
            return [iTermExternalAttribute attributeHavingUnderlineColor:old.hasUnderlineColor
                                                          underlineColor:old.underlineColor
                                                                overline:old.overline
                                                                     url:url
                                                             blockIDList:old.blockIDList
                                                             controlCode:old.controlCodeNumber
                                                      dualModeForeground:old.dualModeForeground
                                                      dualModeBackground:old.dualModeBackground];
        }];
        [self markCharsDirty:YES
                  inRectFrom:VT100GridCoordMake(from.x, y)
                          to:VT100GridCoordMake(to.x, y)];
    }
}

- (void)setBlockIDList:(NSString *)blockIDList onLine:(int)line {
    VT100LineInfo *info = [self lineInfoAtLineNumber:line];
    iTermExternalAttributeIndex *eaIndex = [info externalAttributesCreatingIfNeeded:blockIDList != nil];
    [eaIndex mutateAttributesFrom:0
                               to:self.size.width - 1
                            block:^iTermExternalAttribute * _Nullable(iTermExternalAttribute * _Nullable old) {
        return [iTermExternalAttribute attributeHavingUnderlineColor:old.hasUnderlineColor
                                                      underlineColor:old.underlineColor
                                                            overline:old.overline
                                                                 url:old.url
                                                         blockIDList:blockIDList
                                                         controlCode:old.controlCodeNumber
                                                  dualModeForeground:old.dualModeForeground
                                                  dualModeBackground:old.dualModeBackground];
    }];
    [self markCharsDirty:YES
              inRectFrom:VT100GridCoordMake(0, line)
                      to:VT100GridCoordMake(self.size.width - 1, line)];
}

- (BOOL)copyDirtyFromGrid:(VT100Grid *)otherGrid  didScroll:(BOOL)didScroll {
    if (otherGrid == self) {
        return NO;
    }
    // The source's content generation as of the previous copy, which this grid
    // adopted then (below). Captured before anything here can bump ours.
    const int64_t previousContentGeneration = _contentGeneration;
    [self resetDWCFreeCount];
    const BOOL sizeChanged = !VT100GridSizeEquals(self.size, otherGrid.size);
    // didScroll stays set until a sync that resets the scrollback overflow, so
    // syncs in between copy every line again. Report those copies as a change
    // only if the content actually changed since the previous copy. Lines the
    // source marked dirty count either way, since some redraw-only changes
    // (like the cursor shape) don't advance the content generation.
    BOOL changed = sizeChanged || (didScroll && otherGrid->_contentGeneration != previousContentGeneration);
    [self setSize:otherGrid.size];
    for (int i = 0; i < size_.height; i++) {
        const VT100GridRange dirtyRange = [otherGrid dirtyRangeForLine:i];
        if (dirtyRange.length > 0) {
            changed = YES;
        }
        if (didScroll || sizeChanged || dirtyRange.length > 0) {
            screen_char_t *dest = [self screenCharsAtLineNumber:i];
            const screen_char_t *source = [otherGrid immutableScreenCharsAtLineNumber:i];
            memmove(dest,
                    source,
                    sizeof(screen_char_t) * (size_.width + 1));
            iTermMetadata metadata = iTermMetadataCopy([otherGrid metadataAtLineNumber:i]);
            [self setMetadata:metadata forLineNumber:i];
            iTermMetadataRelease(metadata);
            if (dirtyRange.length > 0) {
                [[self lineInfoAtLineNumber:i] setDirty:YES inRange:dirtyRange updateTimestampTo:0];
            }
        }
        // Mirror the source's content generation onto the destination for EVERY
        // line (cheap; no allocation), after any setDirty: above. Without this,
        // scrolled/resized/bidi-only lines get new content here but keep the
        // generation the cache already bound to their old content (screenTop_ is
        // not propagated, so the source rotates while the dest slots are fixed).
        // The mutable grid tracks generation correctly through rotation, so
        // adopting it makes the immutable grid the renderer reads report the
        // right identity while still hitting the cache for truly-unchanged lines.
        [[self lineInfoAtLineNumber:i] setGeneration:[otherGrid generationForLine:i]];
    }
    _hasChanged = YES;
    [otherGrid copyMiscellaneousStateTo:self];
    // Adopt the source's content identity (this grid now mirrors it). Do this
    // after copyMiscellaneousStateTo:, whose scalar setters may have bumped our
    // generation. If the source is unchanged since the last sync its generation
    // is stable, so an unchanged grid stays skippable by the delta encoder.
    _contentGeneration = otherGrid->_contentGeneration;
    [otherGrid resetBidiDirty];
    return changed;
}

- (int)scrollLeft {
    return scrollRegionCols_.location;
}

- (int)scrollRight {
    return VT100GridRangeMax(scrollRegionCols_);
}

- (int)appendCharsAtCursor:(const screen_char_t *)buffer
                    length:(int)len
   scrollingIntoLineBuffer:(LineBuffer *)lineBuffer
       unlimitedScrollback:(BOOL)unlimitedScrollback
   useScrollbackWithRegion:(BOOL)useScrollbackWithRegion
                wraparound:(BOOL)wraparound
                      ansi:(BOOL)ansi
                    insert:(BOOL)insert
    externalAttributeIndex:(id<iTermExternalAttributeIndexReading>)attributes
                 rtlUpdate:(VT100GridRTLUpdate)rtlUpdate
             bidiDirection:(iTermBidiDirection)bidiDirection
                   dwcFree:(BOOL)dwcFree {
    int numDropped = 0;
    assert(buffer);
    int idx;  // Index into buffer
    int charsToInsert;
    int newx;
    int leftMargin, rightMargin;
    screen_char_t *aLine;
    const int scrollLeft = self.scrollLeft;
    const int scrollRight = self.scrollRight;
    const screen_char_t defaultChar = [self defaultChar];
    int lastY = -1;
    if (!dwcFree) {
        [self resetDWCFreeCount];
    }
    // Iterate over each character in the buffer and copy/insert into screen.
    // Grab a block of consecutive characters up to the remaining length in the
    // line and append them at once.
    for (idx = 0; idx < len; )  {
        int startIdx = idx;
#ifdef VERBOSE_STRING
        NSLog(@"Begin inserting line. cursor_.x=%d, WIDTH=%d", cursor_.x, WIDTH);
#endif

        int widthOffset;
        if (idx + 1 < len && ScreenCharIsDWC_RIGHT(buffer[idx + 1])) {
            // If we're about to insert a double width character then reduce the
            // line width for the purposes of testing if the cursor is in the
            // rightmost position.
            widthOffset = 1;
#ifdef VERBOSE_STRING
            NSLog(@"The first char we're going to insert is a DWC");
#endif
        } else {
            widthOffset = 0;
        }

        // A wrap pending at the right margin leaves the cursor at scrollRight + 1, which is
        // otherwise a column outside the margins.
        const BOOL wrapPendingAtMargin = _wrapPendingAtMargin;
        // Where a wrap goes. A run that started outside the margins and wraps at the right edge
        // also goes to the left margin of the next line, as in xterm.
        const int wrapX = useScrollRegionCols_ ? scrollLeft : 0;
        if (useScrollRegionCols_ && (cursor_.x <= scrollRight || wrapPendingAtMargin)) {
            // If the cursor is left of the right margin,
            // the text run stops (or wraps) at right margin.
            // And if a text run wraps at the right margin,
            // the next line starts from left margin.
            //
            // NOTE:
            //    Above behavior is compatible with xterm, but incompatible with VT525.
            //    VT525 has curious glitch:
            //        If a text run which starts from left of the left margin
            //        wraps or returns by CR, the next line starts from column 1, but not left margin.
            //        (see Mr. IWAMOTO's gist https://gist.github.com/ttdoda/5902671)
            //    We're going for xterm compatibility, not VT525 compatibility.
            leftMargin = scrollLeft;
            rightMargin = scrollRight + 1;
        } else {
            leftMargin = 0;
            rightMargin = size_.width;
        }
        // Only a wrap from the right edge to the left edge continues the line. A wrap to a left
        // margin skips the columns left of it, so the line ends hard.
        const BOOL wrapContinuesLine = (leftMargin == 0 && rightMargin == size_.width && wrapX == 0 &&
                                        !wrapPendingAtMargin);
        // A wrap pending at a margin is still pending after the margins are turned off.
        if (wrapPendingAtMargin || cursor_.x >= rightMargin - widthOffset) {
            if (wraparound) {
                if (wrapContinuesLine) {
                    // Set the continuation marker
                    screen_char_t* prevLine = VT100GridScreenCharsAtLine(self, cursor_.y);
                    BOOL splitDwc = (cursor_.x == size_.width - 1);
                    prevLine[size_.width] = defaultChar;
                    prevLine[size_.width].code = (splitDwc ? EOL_DWC : EOL_SOFT);
                    if (splitDwc) {
                        ScreenCharSetDWC_SKIP(&prevLine[size_.width - 1]);
                    }
                }
                self.cursorX = wrapX;
                // Advance to the next line
                numDropped += [self moveCursorDownOneLineScrollingIntoLineBuffer:lineBuffer
                                                             unlimitedScrollback:unlimitedScrollback
                                                         useScrollbackWithRegion:useScrollbackWithRegion
                                                                      willScroll:nil
                                                                sentToLineBuffer:nil];

#ifdef VERBOSE_STRING
                NSLog(@"Advance cursor to next line");
#endif
            } else {
                // Wraparound is off.
                // That means all the characters are effectively inserted at the
                // rightmost position. Move the cursor to the end of the line
                // and insert the last character there.

                // Cause the loop to end after this character. With a wrap pending at a margin
                // that is no longer in use, the last column is still the margin's.
                int newCursorX = wrapPendingAtMargin ? cursor_.x - 1 : rightMargin - 1;

                idx = len - 1;
                if (ScreenCharIsDWC_RIGHT(buffer[idx]) && idx > startIdx) {
                    // The last character to insert is double width. Back up one
                    // byte in buffer and move the cursor left one position.
                    idx--;
                    newCursorX--;
                }

                if (rtlUpdate != VT100GridRTLUpdateNone && cursor_.y != lastY) {
                    lastY = cursor_.y;
                    [self applyRTLUpdate:rtlUpdate bidiDirection:bidiDirection toLine:cursor_.y];
                }
                screen_char_t *line = VT100GridScreenCharsAtLine(self, cursor_.y);
                if (rightMargin == size_.width) {
                    // Clear the continuation marker
                    line[size_.width].code = EOL_HARD;
                }

                if (newCursorX < 0) {
                    newCursorX = 0;
                }
                self.cursorX = newCursorX;
                if (ScreenCharIsDWC_RIGHT(line[cursor_.x])) {
                    // This would cause us to overwrite the second part of a
                    // double-width character. Convert it to a space.
                    line[cursor_.x - 1].code = 0;
                    line[cursor_.x - 1].complexChar = NO;
                }

#ifdef VERBOSE_STRING
                NSLog(@"Scribbling on last position");
#endif
            }
        }
        const int spaceRemainingInLine = rightMargin - cursor_.x;
        const int charsLeftToAppend = len - idx;

#ifdef VERBOSE_STRING
        DumpBuf(buffer + idx, charsLeftToAppend);
#endif
        BOOL wrapDwc = NO;
#ifdef VERBOSE_STRING
        NSLog(@"There is %d space left in the line and we are appending %d chars",
              spaceRemainingInLine, charsLeftToAppend);
#endif
        int effective_width;
        if (useScrollRegionCols_) {
            effective_width = size_.width;
        } else {
            effective_width = scrollRight + 1;
        }
        if (spaceRemainingInLine <= charsLeftToAppend) {
#ifdef VERBOSE_STRING
            NSLog(@"Not enough space in the line for everything we want to append.");
#endif
            // There is enough text to at least fill the line. Place the cursor
            // at the end of the line.
            int potentialCharsToInsert = spaceRemainingInLine;
            if (idx + potentialCharsToInsert < len &&
                ScreenCharIsDWC_RIGHT(buffer[idx + potentialCharsToInsert])) {
                // If we filled the line all the way out to WIDTH a DWC would be
                // split. Wrap the DWC around to the next line.
#ifdef VERBOSE_STRING
                NSLog(@"Dropping a char from the end to avoid splitting a DWC.");
#endif
                wrapDwc = YES;
                newx = rightMargin - 1;
                --effective_width;
            } else {
#ifdef VERBOSE_STRING
                NSLog(@"Inserting up to the end of the line only.");
#endif
                newx = rightMargin;
            }
        } else {
            // This is the last iteration through this loop and we will not
            // advance to another line. Place the cursor at the end of the line
            // where it should be after appending is complete.
            newx = cursor_.x + charsLeftToAppend;
#ifdef VERBOSE_STRING
            NSLog(@"All remaining chars fit.");
#endif
        }

        // Get the number of chars to insert this iteration (no more than fit
        // on the current line).
        charsToInsert = newx - cursor_.x;
#ifdef VERBOSE_STRING
        NSLog(@"Will insert %d chars", charsToInsert);
#endif
        if (charsToInsert <= 0) {
            //NSLog(@"setASCIIString: output length=0?(%d+%d)%d+%d",cursor_.x,charsToInsert,idx2,len);
            break;
        }

        const int lineNumber = cursor_.y;
        if (rtlUpdate != VT100GridRTLUpdateNone && cursor_.y != lastY) {
            lastY = cursor_.y;
            [self applyRTLUpdate:rtlUpdate bidiDirection:bidiDirection toLine:cursor_.y];
        }
        aLine = VT100GridScreenCharsAtLine(self, lineNumber);
        iTermExternalAttributeIndex *eaIndex = VT100GridGetExternalAttributes(self, lineNumber, attributes != nil);

        BOOL mayStompSplitDwc = NO;
        if (newx == size_.width) {
            // The cursor is ending at the right margin. See if there's a DWC_SKIP/EOL_DWC pair
            // there which may be affected.
            mayStompSplitDwc = (!useScrollRegionCols_ &&
                                aLine[size_.width].code == EOL_DWC &&
                                ScreenCharIsDWC_SKIP(aLine[size_.width - 1]));
        } else if (!wraparound &&
                   rightMargin < size_.width &&
                   useScrollRegionCols_ &&
                   newx >= rightMargin &&
                   cursor_.x < rightMargin) {
            // Prevent the cursor from going past the right margin when wraparound is off.
            newx = rightMargin - 1;
        }

        if (insert) {
            if (cursor_.x + charsToInsert < rightMargin) {
                [self shiftLine:lineNumber
                        rightBy:charsToInsert
                     startingAt:cursor_.x
                           upTo:rightMargin
         externalAttributeIndex:eaIndex];
            }
        }

        // Overwriting the second-half of a double-width character so turn the
        // DWC into a space.
        if (ScreenCharIsDWC_RIGHT(aLine[cursor_.x])) {
            [self eraseDWCRightOnLine:lineNumber x:cursor_.x externalAttributeIndex:eaIndex];
        }

        // This is an ugly little optimization--if we're inserting just one character, see if it would
        // change anything (because the memcmp is really cheap). In particular, this helps vim out because
        // it really likes redrawing pane separators when it doesn't need to.
        if (charsToInsert > 1 ||
            memcmp(aLine + cursor_.x, buffer + idx, charsToInsert * sizeof(screen_char_t))) {
            // copy charsToInsert characters into the line and set them dirty.
            memcpy(aLine + cursor_.x,
                   buffer + idx,
                   charsToInsert * sizeof(screen_char_t));
            [self markCharsDirty:YES
                      inRectFrom:VT100GridCoordMake(cursor_.x, lineNumber)
                              to:VT100GridCoordMake(cursor_.x + charsToInsert - 1, lineNumber)];
            [eaIndex copyFrom:attributes source:idx destination:cursor_.x count:charsToInsert];
        }
        if (wrapDwc) {
            [eaIndex eraseAt:cursor_.x + charsToInsert];
            if (cursor_.x + charsToInsert == size_.width - 1) {
                ScreenCharSetDWC_SKIP(&aLine[cursor_.x + charsToInsert]);
            } else {
                aLine[cursor_.x + charsToInsert].code = 0;
            }
            aLine[cursor_.x + charsToInsert].complexChar = NO;
            // This cell is one past the copied run, so it is outside the
            // markCharsDirty: rect above, and that dirty call is itself gated by the
            // memcmp "did anything change" optimization. Mark this cell dirty
            // explicitly so the DWC-skip/blank side-write always advances the line's
            // content generation (otherwise a row cache keyed on it could serve a
            // stale blob that draws a stray glyph here).
            [self markCharsDirty:YES
                      inRectFrom:VT100GridCoordMake(cursor_.x + charsToInsert, lineNumber)
                              to:VT100GridCoordMake(cursor_.x + charsToInsert, lineNumber)];
        }
        self.cursorX = newx;
        if (wraparound && newx == rightMargin && rightMargin < size_.width) {
            // Filled the margins up to the right margin, which is left of the last column. The
            // cursor is now right of the margin, and only this flag says that a wrap is pending
            // rather than that the cursor is in that column.
            [self setWrapPendingAtMargin];
        }
        idx += charsToInsert;

        // Overwrote some stuff that was already on the screen leaving behind the
        // second half of a DWC
        if (cursor_.x < size_.width - 1 && ScreenCharIsDWC_RIGHT(aLine[cursor_.x])) {
            [eaIndex eraseAt:cursor_.x];
            aLine[cursor_.x].code = 0;
            aLine[cursor_.x].complexChar = NO;
        }

        if (mayStompSplitDwc &&
            !ScreenCharIsDWC_SKIP(aLine[size_.width - 1]) &&
            aLine[size_.width].code == EOL_DWC) {
            // The line no longer ends in a DWC_SKIP, but the continuation mark is still EOL_DWC.
            // Change the continuation mark to EOL_SOFT since there's presumably still a DWC at the
            // start of the next line.
            aLine[size_.width].code = EOL_SOFT;
        }

        // The next char in the buffer shouldn't be DWC_RIGHT because we
        // wouldn't have inserted its first half due to a check at the top.
        assert(!(idx < len && ScreenCharIsDWC_RIGHT(buffer[idx]) ));

        // ANSI terminals will go to a new line after displaying a character at
        // the rightmost column.
        if (cursor_.x >= effective_width && ansi) {
            if (wraparound) {
                if (wrapContinuesLine) {
                    //set the wrapping flag
                    aLine[size_.width] = defaultChar;
                    aLine[size_.width].code = ((effective_width == size_.width) ? EOL_SOFT : EOL_DWC);
                }
                self.cursorX = wrapX;
                numDropped += [self moveCursorDownOneLineScrollingIntoLineBuffer:lineBuffer
                                                             unlimitedScrollback:unlimitedScrollback
                                                         useScrollbackWithRegion:useScrollbackWithRegion
                                                                      willScroll:nil
                                                                sentToLineBuffer:nil];
            } else {
                self.cursorX = rightMargin - 1;
                if (idx < len - 1) {
                    // Iterate once more to draw the last character at the end
                    // of the line.
                    idx = len - 1;
                } else {
                    // Break out of the loop after the last character is drawn.
                    idx = len;
                }
            }
        }
    }

    assert(numDropped >= 0);
    return numDropped;
}

- (void)shiftLine:(int)lineNumber
          rightBy:(int)amount
       startingAt:(int)cursorX
             upTo:(int)rightMargin
externalAttributeIndex:(iTermExternalAttributeIndex *)ea {
#ifdef VERBOSE_STRING
                NSLog(@"Shifting old contents to the right");
#endif
    screen_char_t *aLine = [self screenCharsAtLineNumber:lineNumber];

    // Shift the old line contents to the right by 'amount' positions.
    screen_char_t *src = aLine + cursorX;
    screen_char_t *dst = aLine + cursorX + amount;
    const int elements = rightMargin - cursorX - amount;
    if (cursorX > 0 && (ScreenCharIsDWC_RIGHT(src[0]) || ScreenCharIsDWL_SPACER(src[0]))) {
        // The insert occurred on a DWC_RIGHT or DWL_SPACER. Back up to find the
        // real character that owns this placeholder and erase it.
        int j = -1;
        while (cursorX + j > 0 && (ScreenCharIsDWC_RIGHT(src[j]) || ScreenCharIsDWL_SPACER(src[j]))) {
            j--;
        }
        // src[j] is the real character — erase it.
        src[j].code = 0;
        src[j].complexChar = NO;
    }
    if (ScreenCharIsDWC_RIGHT(src[elements]) || ScreenCharIsDWL_SPACER(src[elements])) {
        // The push-off boundary falls on a DWC_RIGHT or DWL_SPACER. Back up to
        // find the real character and erase it.
        int j = elements - 1;
        while (j > 0 && (ScreenCharIsDWC_RIGHT(src[j]) || ScreenCharIsDWL_SPACER(src[j]))) {
            j--;
        }
        src[j].code = 0;
        src[j].complexChar = NO;
    } else if (ScreenCharIsDWC_SKIP(src[elements]) &&
               aLine[size_.width].code == EOL_DWC) {
        // Stomping on a DWC_SKIP. Join the lines normally.
        aLine[size_.width] = [self defaultChar];
        aLine[size_.width].code = EOL_SOFT;
    }
    memmove(dst, src, elements * sizeof(screen_char_t));
    [self markCharsDirty:YES
              inRectFrom:VT100GridCoordMake(cursorX, lineNumber)
                      to:VT100GridCoordMake(rightMargin - 1, lineNumber)];
    [ea copyFrom:ea source:cursorX destination:cursorX + amount count:elements];
}

- (void)eraseDWCRightOnLine:(int)lineNumber x:(int)cursorX
     externalAttributeIndex:(iTermExternalAttributeIndex *)eaIndex {
#ifdef VERBOSE_STRING
    NSLog(@"Wiping out the right-half DWC at the cursor before writing to screen");
    ITAssertWithMessage(cursor_.x > 0, @"DWC split");  // there should never be the second half of a DWC at x=0
#endif
    screen_char_t *aLine = [self screenCharsAtLineNumber:lineNumber];
    aLine[cursorX].code = 0;
    aLine[cursorX].complexChar = NO;
    [eaIndex eraseAt:cursorX];
    if (cursorX > 0) {
        aLine[cursorX - 1].code = 0;
        aLine[cursorX - 1].complexChar = NO;
        [eaIndex eraseAt:cursorX - 1];
    }
    [self markCharDirty:YES
                     at:VT100GridCoordMake(cursorX, lineNumber)
        updateTimestamp:YES];
    if (cursorX > 0) {
        [self markCharDirty:YES
                         at:VT100GridCoordMake(cursorX - 1, lineNumber)
            updateTimestamp:YES];
    }
}

- (void)deleteChars:(int)numberOfCharactersToDelete
         startingAt:(VT100GridCoord)startCoord {
    DLog(@"deleteChars:%d startingAt:%d,%d", numberOfCharactersToDelete, startCoord.x, startCoord.y);

    screen_char_t *aLine;
    const int leftMargin = [self leftMargin];
    // rightMargin is the index of last column within the margins.
    const int rightMargin = [self rightMargin];
    screen_char_t defaultChar = [self defaultChar];

    iTermExternalAttributeIndex *eaIndex = [self externalAttributesOnLine:startCoord.y
                                                           createIfNeeded:NO];
    if (startCoord.x >= leftMargin &&
        startCoord.x <= rightMargin &&
        startCoord.y >= 0 &&
        startCoord.y < size_.height) {
        int lineNumber = startCoord.y;
        int n = numberOfCharactersToDelete;
        // Compare without adding, which could overflow for a huge count.
        if (n > rightMargin - startCoord.x) {
            n = rightMargin - startCoord.x + 1;
        }

        // get the appropriate screen line
        aLine = [self screenCharsAtLineNumber:startCoord.y];

        if (n > 0 && startCoord.x + n <= rightMargin) {
            // Erase a section in the middle of a line. Shift the stuff to the right of the
            // deletion region left to the startCoord.

            // Deleting right half of DWC at startCoord?
            [self erasePossibleDoubleWidthCharInLineNumber:startCoord.y
                                          startingAtOffset:startCoord.x - 1
                                                  withChar:[self defaultChar]];

            // Deleting left half of DWC at end of run to be deleted?
            [self erasePossibleDoubleWidthCharInLineNumber:startCoord.y
                                          startingAtOffset:startCoord.x + n - 1
                                                  withChar:[self defaultChar]];

            // When there's a scroll region, are we moving the left half of a DWC w/o right half?
            [self erasePossibleDoubleWidthCharInLineNumber:startCoord.y
                                          startingAtOffset:self.rightMargin
                                                  withChar:[self defaultChar]];
            const int numCharsToMove = rightMargin - startCoord.x - n + 1;

            // Try to clean up DWC_SKIP+EOL_DWC pair, if needed.
            if (rightMargin == size_.width - 1 &&
                ScreenCharIsDWC_SKIP(aLine[rightMargin])) {
                // Moving DWC_SKIP left will break it.
                aLine[rightMargin] = aLine[rightMargin + 1];
                aLine[rightMargin].complexChar = NO;
                aLine[rightMargin].code = 0;
            }
            if (rightMargin == size_.width - 1 &&
                aLine[size_.width].code == EOL_DWC) {
                // When the previous if statement is true, this one should also always be true.
                aLine[size_.width].code = EOL_HARD;
            }

            memmove(aLine + startCoord.x,
                    aLine + startCoord.x + n,
                    numCharsToMove * sizeof(screen_char_t));
            [self markCharsDirty:YES
                      inRectFrom:VT100GridCoordMake(startCoord.x, lineNumber)
                              to:VT100GridCoordMake(startCoord.x + numCharsToMove - 1, lineNumber)];
            [eaIndex copyFrom:eaIndex source:startCoord.x + n destination:startCoord.x count:numCharsToMove];
        }
        // Erase chars on right side of line.
        [self setCharsFrom:VT100GridCoordMake(rightMargin - n + 1, lineNumber)
                        to:VT100GridCoordMake(rightMargin, lineNumber)
                    toChar:defaultChar
        externalAttributes:nil];
    }
}

- (void)scrollDown {
    [self scrollRect:[self scrollRegionRect] downBy:1 softBreak:NO];
}

- (void)moveContentLeft:(int)n {
    int x = 0;
    // A cursor with a wrap pending at the right margin is on the margin, inside the region.
    const int cursorX = self.pendingWrapAwareCursorX;
    if (self.useScrollRegionCols && cursorX >= self.leftMargin && cursorX <= self.rightMargin) {
        // Cursor is within the scroll region so move the content within the scroll region.
        x = self.leftMargin;
    }
    for (int i = self.topMargin; i <= self.bottomMargin; i++) {
        [self deleteChars:n startingAt:VT100GridCoordMake(x, i)];
    }
}

- (void)moveContentRight:(int)n {
    int x = 0;
    // A cursor with a wrap pending at the right margin is on the margin, inside the region.
    const int cursorX = self.pendingWrapAwareCursorX;
    if (self.useScrollRegionCols && cursorX >= self.leftMargin && cursorX <= self.rightMargin) {
        // Cursor is within the scroll region so move the content within the scroll region.
        x = self.leftMargin;
    }
    const screen_char_t c = [self defaultChar];
    for (int i = self.topMargin; i <= self.bottomMargin; i++) {
        [self insertChar:c externalAttributes:nil at:VT100GridCoordMake(x, i) times:n];
    }
}

// NOTE: `rect` is *not* inclusive of rect.end.y, unlike most uses of VT100GridRect.
- (void)scrollRect:(VT100GridRect)rect downBy:(int)distance softBreak:(BOOL)softBreak {
    DLog(@"scrollRect:%d,%d %dx%d downBy:%d",
             rect.origin.x, rect.origin.y, rect.size.width, rect.size.height, distance);
    if (distance == 0) {
        return;
    }
    int direction = (distance > 0) ? 1 : -1;
    [self resetDWCFreeCount];
    screen_char_t defaultChar = [self defaultChar];

    if (rect.size.width > 0 && rect.size.height > 0) {
        int rightIndex = rect.origin.x + rect.size.width - 1;
        int bottomIndex = rect.origin.y + rect.size.height - 1;
        int sourceHeight = rect.size.height - abs(distance);
        int sourceIndex = (direction > 0 ? bottomIndex - distance :
                           rect.origin.y - distance);
        int destIndex = direction > 0 ? bottomIndex : rect.origin.y;
        int continuation = (rightIndex == size_.width - 1) ? 1 : 0;

        // Fix up split DWCs that will be broken.
        if (continuation) {
            // The last line scrolled may have had a split-dwc. Replace its continuation mark with a hard
            // newline.
            [self erasePossibleSplitDwcAtLineNumber:bottomIndex];
            [self erasePossibleSplitDwcAtLineNumber:rect.origin.y - 1];
        }

        // clear DWC's that are about to get orphaned
        for (int iteration = 0; iteration < rect.size.height; iteration++) {
            const int lineNumber = iteration + rect.origin.y;
            [self erasePossibleDoubleWidthCharInLineNumber:lineNumber
                                          startingAtOffset:rect.origin.x - 1
                                                  withChar:defaultChar];
            [self erasePossibleDoubleWidthCharInLineNumber:lineNumber
                                          startingAtOffset:rightIndex
                                                  withChar:defaultChar];
            if (rect.origin.x < 2 && rightIndex < size_.width - 1) {
                // We could stop half a dwc (or not) but for safety erase the DWC_SKIP
                [self erasePossibleDWCSkipOnLine:lineNumber];
            }
        }

        // Move lines.
        for (int iteration = 0; (iteration < sourceHeight &&
                                 sourceIndex < size_.height &&
                                 destIndex < size_.height &&
                                 sourceIndex >= 0 &&
                                 destIndex >= 0);
             iteration++) {
            const screen_char_t *sourceLine = [self immutableScreenCharsAtLineNumber:sourceIndex];
            screen_char_t *targetLine = [self screenCharsAtLineNumber:destIndex];

            const int length = rect.size.width + continuation;
            memmove(targetLine + rect.origin.x,
                    sourceLine + rect.origin.x,
                    length * sizeof(screen_char_t));
            [self copyExternalAttributesFrom:VT100GridCoordMake(rect.origin.x, sourceIndex)
                                          to:VT100GridCoordMake(rect.origin.x, destIndex)
                                      length:length];
            // Bidi analysis is gated on rtlFound, so it must travel with the
            // content. A full-width move replaces the whole row; a partial move
            // mixes moved and existing content, where a stale YES only costs a
            // wasted analysis but a stale NO would leave RTL text drawn in
            // logical order.
            const iTermMetadata sourceMetadata = [self lineInfoAtLineNumber:sourceIndex].metadata;
            const BOOL sourceRTL = sourceMetadata.rtlFound;
            if (rect.origin.x == 0 && rect.size.width == size_.width) {
                [[self lineInfoAtLineNumber:destIndex] setRTLFound:sourceRTL];
                [[self lineInfoAtLineNumber:destIndex] setBidiDirection:sourceMetadata.bidiDirection];
                // The DECDWL/DECDHL attribute describes how this line's cells
                // are laid out (each character followed by a DWL_SPACER) and how
                // they are drawn, so it has to move with them. Only whole-line
                // moves qualify: a partial move mixes moved and existing content,
                // which has no single width class. Reading the source metadata
                // before writing the destination is safe for the same reason the
                // memmove above is: the loop walks in the direction that visits
                // each source line before it is overwritten.
                [self setLineAttribute:sourceMetadata.lineAttribute onLine:destIndex];
            } else if (sourceRTL) {
                [[self lineInfoAtLineNumber:destIndex] setRTLFound:YES];
                [[self lineInfoAtLineNumber:destIndex] setBidiDirection:sourceMetadata.bidiDirection];
            }
            // Image cells travel with the content too. A full-width move replaces the whole row;
            // a partial one only adds to it, so it can't clear the flag.
            const BOOL sourceMayContainImage = [self lineInfoAtLineNumber:sourceIndex].mayContainImage;
            if (rect.origin.x == 0 && rect.size.width == size_.width) {
                [self setMayContainImage:sourceMayContainImage onLine:destIndex];
            } else if (sourceMayContainImage) {
                [self setMayContainImage:YES onLine:destIndex];
            }

            sourceIndex -= direction;
            destIndex -= direction;
        }

        [self markCharsDirty:YES
                  inRectFrom:rect.origin
                          to:VT100GridCoordMake(rightIndex, bottomIndex)];

        int lineNumberAboveScrollRegion = rect.origin.y - 1;
        // Fix up broken soft or dwc_skip continuation marks. It could occur on line just above
        // the scroll region.
        if (lineNumberAboveScrollRegion >= 0 &&
            lineNumberAboveScrollRegion < size_.height &&
            rect.origin.x == 0) {
            // Affecting continuation marks on line above/below rect.
            screen_char_t *pred =
                [self screenCharsAtLineNumber:lineNumberAboveScrollRegion];
            if (pred[size_.width].code == EOL_SOFT) {
                pred[size_.width].code = EOL_HARD;
                // This line is above the scrolled rect, so the markCharsDirty: above
                // does not cover it. Mark it dirty so its generation advances and
                // the changed continuation mark re-syncs to the immutable grid.
                [self markCharsDirty:YES
                          inRectFrom:VT100GridCoordMake(size_.width - 1, lineNumberAboveScrollRegion)
                                  to:VT100GridCoordMake(size_.width - 1, lineNumberAboveScrollRegion)];
            }
        }
        if (rect.origin.x + rect.size.width == size_.width && !softBreak) {
            // Clean up continuation mark on last line inside scroll region when scrolling down,
            // or last last preserved line when scrolling up, unless we were asked to preserve
            // soft breaks.
            int lastLineOfScrollRegion;
            if (direction > 0) {
                lastLineOfScrollRegion = rect.origin.y + rect.size.height - 1;
            } else {
                lastLineOfScrollRegion = rect.origin.y + rect.size.height - 1 + distance;
            }
            // Affecting continuation mark on first/last line in block
            if (lastLineOfScrollRegion >= 0 && lastLineOfScrollRegion < size_.height) {
                screen_char_t *lastLine =
                    [self screenCharsAtLineNumber:lastLineOfScrollRegion];
                if (lastLine[size_.width].code == EOL_SOFT) {
                    lastLine[size_.width].code = EOL_HARD;
                }
            }
        }

        // Clear region left over. The lines scrolled in are blank, so they must
        // not keep the attribute of whatever used to be there, waiting to
        // inflate the next thing written to them. Reset it before clearing:
        // setCharsFrom: preserves the DWL_SPACER layout of a line it still
        // believes is double-width.
        const BOOL movingWholeLines = (rect.origin.x == 0 && rect.size.width == size_.width);
        if (direction > 0) {
            const VT100GridCoord extent = VT100GridCoordMake(rightIndex, MIN(bottomIndex, rect.origin.y + distance - 1));
            if (movingWholeLines) {
                [self setLineAttribute:iTermLineAttributeSingleWidth
                           onLinesFrom:rect.origin.y
                                    to:extent.y];
            }
            [self setCharsFrom:rect.origin
                            to:extent
                        toChar:defaultChar
            externalAttributes:nil];
        } else {
            const VT100GridCoord origin = VT100GridCoordMake(rect.origin.x, MAX(rect.origin.y, bottomIndex + distance + 1));
            const VT100GridCoord extent = VT100GridCoordMake(rightIndex, bottomIndex);
            if (movingWholeLines) {
                [self setLineAttribute:iTermLineAttributeSingleWidth
                           onLinesFrom:origin.y
                                    to:extent.y];
            }
            [self setCharsFrom:origin
                            to:extent
                        toChar:defaultChar
            externalAttributes:nil];
        }

        if ((rect.origin.x == 0) ^ continuation) {
            // It's possible that either a continuation mark is being moved or a DWC was moved
            // (but not both!), causing a split-dwc continuation mark to become invalid.
            for (int iteration = 0; iteration < rect.size.height; iteration++) {
                [self erasePossibleSplitDwcAtLineNumber:iteration + rect.origin.y];
            }
        }

        // Clean up split-dwc continuation marker on last line if scrolling down, or line before
        // rectangle if scrolling up.
        if (continuation && rect.origin.x == 0) {
            // Moving whole lines
            if (direction > 0) {
                // scrolling down
                [self erasePossibleSplitDwcAtLineNumber:rect.origin.y + rect.size.height - 1];
            } else {
                // scrolling up
                [self erasePossibleSplitDwcAtLineNumber:rect.origin.y - 1];
            }
        }
    }
}

- (void)setContentsFromDVRFrame:(const screen_char_t *)s
                  metadataArray:(iTermMetadata *)sourceMetadataArray
                           info:(DVRFrameInfo)info {
    [self resetDWCFreeCount];
    // Only the lines the loop below restores get their metadata set from the
    // frame; any line past the frame's height keeps what it had, so clear the
    // attributes here. (The second blanking below needs no reset of its own:
    // nothing between the two re-establishes an attribute.)
    [self clearAllWithChar:[self defaultChar]];
    int charsToCopyPerLine = MIN(size_.width, info.width);
    if (size_.width == info.width) {
        // Ok to copy continuation mark.
        charsToCopyPerLine++;
    }
    int sourceLineOffset = 0;
    if (info.height > size_.height) {
        sourceLineOffset = info.height - size_.height;
    }
    if (info.height < size_.height || info.width < size_.width) {
        [self setCharsFrom:VT100GridCoordMake(0, 0)
                        to:VT100GridCoordMake(size_.width - 1, size_.height - 1)
                    toChar:[self defaultChar]
        externalAttributes:nil];
    }
    for (int y = 0; y < MIN(info.height, size_.height); y++) {
        screen_char_t *dest = [self screenCharsAtLineNumber:y];
        const screen_char_t *src = s + ((y + sourceLineOffset) * (info.width + 1));
        memmove(dest, src, sizeof(screen_char_t) * charsToCopyPerLine);
        if (size_.width != info.width) {
            // Not copying continuation marks, set them all to hard.
            dest[size_.width] = dest[size_.width - 1];
            dest[size_.width].code = EOL_HARD;
        }
        if (charsToCopyPerLine < info.width && ScreenCharIsDWC_RIGHT(src[charsToCopyPerLine])) {
            dest[charsToCopyPerLine - 1].code = 0;
            dest[charsToCopyPerLine - 1].complexChar = NO;
        }
        if (charsToCopyPerLine - 1 < info.width && ScreenCharIsTAB_FILLER(src[charsToCopyPerLine - 1])) {
            dest[charsToCopyPerLine - 1].code = '\t';
            dest[charsToCopyPerLine - 1].complexChar = NO;
        }
        [self setMetadata:sourceMetadataArray[y] forLine:y];
    }
    [self markAllCharsDirty:YES updateTimestamps:NO];

    const int yOffset = MAX(0, info.height - size_.height);
    self.cursorX = MIN(size_.width - 1, MAX(0, info.cursorX));
    self.cursorY = MIN(size_.height - 1, MAX(0, info.cursorY - yOffset));
}

- (void)setCharactersInLine:(int)line
                         to:(const screen_char_t *)chars
                     length:(int)length {
    [self resetDWCFreeCount];
    assert(length <= self.size.width);
    screen_char_t *destination = [self screenCharsAtLineNumber:line];
    assert(destination != nil);
    memmove(destination, chars, length * sizeof(screen_char_t));
    [self markCharsDirty:YES
              inRectFrom:VT100GridCoordMake(0, line)
                      to:VT100GridCoordMake(length - 1, line)];
}

- (NSString *)debugString {
    NSMutableString* result = [NSMutableString stringWithString:@""];
    int x, y;
    for (y = 0; y < size_.height; ++y) {
        screen_char_t* p = [self screenCharsAtLineNumber:y];
        if (y == screenTop_) {
            [result appendString:@"--- top of buffer ---\n"];
        }
        NSMutableString *lineString = [[NSMutableString alloc] init];
        NSMutableString *dirtyLineString = [[NSMutableString alloc] init];
        for (x = 0; x < size_.width; ++x) {
            unichar c = 0;
            unichar d = 0;
            if ([self isCharDirtyAt:VT100GridCoordMake(x, y)]) {
                d = '-';
            } else {
                d = '.';
            }
            if (y == cursor_.y && x == cursor_.x) {
                if (d == '-') {
                    d = '=';
                }
                if (d == '.') {
                    d = ':';
                }
            }
            if (p[x].image) {
                c = 'I';
            } else if (p[x].code && !p[x].complexChar) {
                if (p[x].code > 0 && p[x].code < 128) {
                    c = p[x].code;
                } else if (ScreenCharIsDWC_RIGHT(p[x])) {
                    c = '-';
                } else if (ScreenCharIsDWL_SPACER(p[x])) {
                    c = '|';
                } else if (ScreenCharIsTAB_FILLER(p[x])) {
                    c = ' ';
                } else if (ScreenCharIsDWC_SKIP(p[x])) {
                    c = '>';
                } else {
                    c = '?';
                }
            } else {
                c = '.';
            }
            [lineString appendCharacter:c];
            [dirtyLineString appendCharacter:d];
        }
        [result appendFormat:@"%04d: %@ %@\n", y, lineString, [self stringForContinuationMark:p[size_.width].code]];
        [result appendFormat:@"dirty %@%@\n", dirtyLineString, y == cursor_.y ? @" -cursor-" : @""];
    }
    return result;
}

- (VT100GridRun)gridRunFromRange:(NSRange)range relativeToRow:(int)row {
    const NSInteger longRow = row;
    const NSInteger location = (NSInteger)range.location + longRow * (NSInteger)size_.width;
    const NSInteger length = range.length;
    const NSInteger overage = MAX(0, -location);
    const NSInteger adjustedLocation = location + overage;
    const NSInteger adjustedLength = length - overage;

    if (adjustedLocation < 0 || adjustedLength < 0) {
        return VT100GridRunMake(0, 0, 0);
    }

    return VT100GridRunMake(adjustedLocation % size_.width,
                            adjustedLocation / size_.width,
                            adjustedLength);
}

- (int)scrollWholeScreenDownByLines:(int)count poppingFromLineBuffer:(LineBuffer *)lineBuffer {
    int result = 0;
    for (int i = 0; i < count; i++) {
        if ([self scrollWholeScreenDownPoppingFromLineBuffer:lineBuffer]) {
            result += 1;
        } else {
            break;
        }
    }
    return result;
}

- (BOOL)scrollWholeScreenDownPoppingFromLineBuffer:(LineBuffer *)lineBuffer {
    const int width = self.size.width;
    if ([lineBuffer numLinesWithWidth:width] == 0 || width < 1) {
        return NO;
    }
    [self resetDWCFreeCount];
    [self scrollRect:VT100GridRectMake(0, 0, width, self.size.height)
              downBy:1
           softBreak:NO];
    screen_char_t *line = [self screenCharsAtLineNumber:0];
    int eol = 0;
    iTermImmutableMetadata metadata;
    screen_char_t continuation;
    const BOOL ok = [lineBuffer popAndCopyLastLineInto:line
                                                 width:width
                                     includesEndOfLine:&eol
                                              metadata:&metadata
                                          continuation:&continuation];
    assert(ok);
    iTermImmutableMetadataDeriveLineAttributeFromExternalAttributes(&metadata);
    [[self lineInfoAtLineNumber:0] setMetadataFromImmutable:metadata];
    line[width] = continuation;
    line[width].code = eol;
    if (eol == EOL_DWC) {
        ScreenCharSetDWC_SKIP(&line[width - 1]);
    }
    return YES;
}

- (BOOL)restoreScreenFromLineBuffer:(LineBuffer *)lineBuffer
                    withDefaultChar:(screen_char_t)defaultChar
                  maxLinesToRestore:(int)maxLines {
    [self resetDWCFreeCount];
    // Move scrollback lines into screen
    int numLinesInLineBuffer = [lineBuffer numLinesWithWidth:size_.width];
    int destLineNumber;
    if (numLinesInLineBuffer >= size_.height) {
        destLineNumber = size_.height - 1;
    } else {
        destLineNumber = numLinesInLineBuffer - 1;
    }
    destLineNumber = MIN(destLineNumber, maxLines - 1);

    screen_char_t *defaultLine = [[self lineOfWidth:size_.width
                                     filledWithChar:defaultChar] mutableBytes];
    // Popped lines rarely fill the width; the rest of each row keeps defaultChar.
    iTermExternalAttribute *fillEA = [self externalAttributeForFillChar:&defaultChar];

    BOOL foundCursor = NO;
    BOOL prevLineStartsWithDoubleWidth = NO;
    BOOL isFirst = YES;
    while (destLineNumber >= 0) {
        screen_char_t *dest = [self screenCharsAtLineNumber:destLineNumber];
        memcpy(dest, defaultLine, sizeof(screen_char_t) * size_.width);
        [self markCharsDirty:YES
                  inRectFrom:VT100GridCoordMake(0, destLineNumber)
                          to:VT100GridCoordMake(size_.width - 1, destLineNumber)];
        if (!foundCursor) {
            int tempCursor = cursor_.x;
            foundCursor = [lineBuffer getCursorInLastLineWithWidth:size_.width atX:&tempCursor];
            if (foundCursor) {
                VT100GridCoord newCursorCoord = VT100GridCoordMake(tempCursor % size_.width,
                                                                   destLineNumber + tempCursor / size_.width);
                if (tempCursor / size_.width > 0 && newCursorCoord.x == 0) {
                    // Allow the cursor to enter the right margin.
                    newCursorCoord.x = size_.width;
                    newCursorCoord.y -= 1;
                }
                [self setCursor:newCursorCoord];
            }
        }
        int cont;
        iTermImmutableMetadata metadata;
        screen_char_t continuation;
        assert([lineBuffer popAndCopyLastLineInto:dest
                                            width:size_.width
                                includesEndOfLine:&cont
                                         metadata:&metadata
                                     continuation:&continuation]);
        iTermImmutableMetadataDeriveLineAttributeFromExternalAttributes(&metadata);
        [[self lineInfoAtLineNumber:destLineNumber] setMetadataFromImmutable:metadata];
        if (fillEA) {
            [self setFillExternalAttribute:fillEA onUnattributedCellsOfLine:destLineNumber like:&defaultChar];
        }
        if (cont && dest[size_.width - 1].code == 0 && prevLineStartsWithDoubleWidth) {
            // If you pop a soft-wrapped line that's a character short and the
            // line below it starts with a DWC, it's safe to conclude that a DWC
            // was wrapped.
            ScreenCharSetDWC_SKIP(&dest[size_.width - 1]);
            cont = EOL_DWC;
        }
        if (ScreenCharIsDWC_RIGHT(dest[1])) {
            prevLineStartsWithDoubleWidth = YES;
        } else {
            prevLineStartsWithDoubleWidth = NO;
        }
        // If the first line you pop has a soft EOL but doesn't extend to the right margin then
        // force it to be a hard EOL. The eol flag is just an indication that the line buffer
        // doesn't end in a newline, not that the restore screen ought to have a soft EOL for the
        // corresponding line.
        BOOL forceHard = (isFirst &&
                          cont == EOL_SOFT &&
                          ScreenCharIsNull(dest[size_.width - 1]));
        if (forceHard) {
            cont = EOL_HARD;
            continuation.code = cont;
        }
        dest[size_.width] = continuation;
        dest[size_.width].code = cont;
        if (cont == EOL_DWC) {
            ScreenCharSetDWC_SKIP(&dest[size_.width - 1]);
        }
        --destLineNumber;
        isFirst = NO;
    }
    return foundCursor;
}

- (VT100GridCoord)clamp:(VT100GridCoord)coord {
    return VT100GridCoordMake(MEDIAN(0, coord.x, MAX(0, self.size.width - 1)),
                              MEDIAN(0, coord.y, MAX(0, self.size.height - 1)));
}

- (void)clampCursorPositionToValid
{
    if (cursor_.x >= size_.width) {
        // Allow the cursor to enter the right margin.
        self.cursorX = size_.width;
    }
    if (cursor_.y >= size_.height) {
        self.cursorY = size_.height - 1;
    }
}

- (NSMutableData *)resultLineData {
    assert(size_.width < INT_MAX);
    assert(size_.width >= 0);
    const int length = sizeof(screen_char_t) * (size_.width + 1);
    if (resultLine_.length != length) {
        resultLine_ = [[NSMutableData alloc] initWithLength:length];
    }
    return resultLine_;
}

- (screen_char_t *)resultLine {
    return (screen_char_t *)resultLine_.mutableBytes;
}

- (void)moveCursorToLeftMargin {
    const int leftMargin = [self leftMargin];
    self.cursorX = leftMargin;
}

- (NSArray *)rectsForRun:(VT100GridRun)run {
    NSMutableArray *rects = [NSMutableArray array];
    int length = run.length;
    int x = run.origin.x;
    for (int y = run.origin.y; length > 0; y++) {
        int endX = MIN(size_.width - 1, x + length - 1);
        [rects addObject:[NSValue valueWithGridRect:VT100GridRectMake(x, y, endX - x + 1, 1)]];
        length -= (endX - x + 1);
        x = 0;
    }
    assert(length >= 0);
    return rects;
}

- (int)leftMargin {
    return useScrollRegionCols_ ? scrollRegionCols_.location : 0;
}

- (int)rightMargin {
    return useScrollRegionCols_ ? VT100GridRangeMax(scrollRegionCols_) : size_.width - 1;
}

- (int)topMargin {
    return scrollRegionRows_.location;
}

- (int)bottomMargin {
    return VT100GridRangeMax(scrollRegionRows_);
}

- (VT100GridRect)scrollRegionRect {
    return VT100GridRectMake(self.leftMargin,
                             self.topMargin,
                             self.rightMargin - self.leftMargin + 1,
                             self.bottomMargin - self.topMargin + 1);
}

// . = null cell
// ? = non-ascii
// - = righthalf of dwc
// > = split-dwc (in rightmost column only)
// U = complex unicode char
// anything else = literal ascii char
- (NSString *)compactLineDump {
    NSMutableString *dump = [NSMutableString string];
    for (int y = 0; y < size_.height; y++) {
        const screen_char_t *line = [self immutableScreenCharsAtLineNumber:y];
        for (int x = 0; x < size_.width; x++) {
            char c = line[x].code;
            if (line[x].code == 0) c = '.';
            if (line[x].code > 127) c = '?';
            if (ScreenCharIsDWC_RIGHT(line[x])) c = '-';
            if (ScreenCharIsDWL_SPACER(line[x])) c = '|';
            if (ScreenCharIsDWC_SKIP(line[x])) {
                assert(x == size_.width - 1);
                c = '>';
            }
            if (line[x].complexChar) c = 'U';
            if (line[x].image) c = 'I';
            [dump appendFormat:@"%c", c];
        }
        if (y != size_.height - 1) {
            [dump appendString:@"\n"];
        }
    }
    return dump;
}

- (NSString *)compactLineDumpWithTimestamps {
    NSMutableString *dump = [NSMutableString string];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    [fmt setTimeStyle:NSDateFormatterLongStyle];

    for (int y = 0; y < size_.height; y++) {
        const screen_char_t *line = [self immutableScreenCharsAtLineNumber:y];
        for (int x = 0; x < size_.width; x++) {
            char c = line[x].code;
            if (line[x].code == 0) c = '.';
            if (line[x].code > 127) c = '?';
            if (ScreenCharIsDWC_RIGHT(line[x])) c = '-';
            if (ScreenCharIsDWL_SPACER(line[x])) c = '|';
            if (ScreenCharIsDWC_SKIP(line[x])) {
                assert(x == size_.width - 1);
                c = '>';
            }
            if (line[x].complexChar) c = 'U';
            [dump appendFormat:@"%c", c];
        }
        NSDate* date = [NSDate dateWithTimeIntervalSinceReferenceDate:[[self lineInfoAtLineNumber:y] metadata].timestamp];
        [dump appendFormat:@"  | %@", [fmt stringFromDate:date]];
        if (y != size_.height - 1) {
            [dump appendString:@"\n"];
        }
    }
    return dump;
}

- (NSString *)compactLineDumpWithContinuationMarks {
    NSMutableString *dump = [NSMutableString string];
    for (int y = 0; y < size_.height; y++) {
        const screen_char_t *line = [self immutableScreenCharsAtLineNumber:y];
        for (int x = 0; x < size_.width; x++) {
            char c = line[x].code;
            if (line[x].code == 0) c = '.';
            if (line[x].code > 127) c = '?';
            if (ScreenCharIsDWC_RIGHT(line[x])) c = '-';
            if (ScreenCharIsDWL_SPACER(line[x])) c = '|';
            if (ScreenCharIsDWC_SKIP(line[x])) {
                assert(x == size_.width - 1);
                c = '>';
            }
            if (line[x].complexChar) c = 'U';
            [dump appendFormat:@"%c", c];
        }
        switch (line[size_.width].code) {
            case EOL_HARD:
                [dump appendString:@"!"];
                break;
            case EOL_SOFT:
                [dump appendString:@"+"];
                break;
            case EOL_DWC:
                [dump appendString:@">"];
                break;
            default:
                [dump appendString:@"?"];
                break;
        }
        if (y != size_.height - 1) {
            [dump appendString:@"\n"];
        }
    }
    return dump;
}

- (NSString *)kittyPlaceholderDump {
    NSMutableString *dump = [NSMutableString string];
    for (int y = 0; y < size_.height; y++) {
        const screen_char_t *line = [self immutableScreenCharsAtLineNumber:y];
        VT100GridCoord prev = { -1, -1 };
        for (int x = 0; x < size_.width; x++) {
            if (line[x].virtualPlaceholder) {
                // This is a kitty virtual placeholder. Extract x,y from combining marks.
                NSString *str = ScreenCharToKittyPlaceholder(&line[x]);
                VT100GridCoord coord;
                int msb;
                if ([str parseKittyUnicodePlaceholder:&coord imageMSB:&msb]) {
                    [dump appendFormat:@"(%02d,%02d)", coord.x, coord.y];
                    if (prev.x != -1) {
                        if (coord.x != prev.x + 1 || coord.y != prev.y) {
                            NSLog(@"BUG");
                        }
                    }
                    prev = coord;
                } else {
                    // Debug: show what we got
                    [dump appendFormat:@"[VP:%d/%@c=%x]", (int)(str ? str.length : -1),
                     line[x].complexChar ? @"C" : @"S", (int)line[x].code];
                }
            } else {
                [dump appendString:@"."];
            }
        }
        if (y != size_.height - 1) {
            [dump appendString:@"\n"];
        }
    }
    return dump;
}

- (NSString *)compactDirtyDump {
    NSMutableString *dump = [NSMutableString string];
    for (int y = 0; y < size_.height; y++) {
        for (int x = 0; x < size_.width; x++) {
            if ([self isCharDirtyAt:VT100GridCoordMake(x, y)]) {
                [dump appendString:@"d"];
            } else {
                [dump appendString:@"c"];
            }
        }
        if (y != size_.height - 1) {
            [dump appendString:@"\n"];
        }
    }
    return dump;
}

- (void)insertChar:(screen_char_t)c externalAttributes:(iTermExternalAttribute *)attrs at:(VT100GridCoord)pos times:(int)n {
    if (pos.x > self.rightMargin ||  // TODO: Test right-margin boundary case
        pos.x < self.leftMargin) {
        return;
    }
    // Compare without adding, which could overflow for a huge count.
    if (n > self.rightMargin - pos.x) {
        n = self.rightMargin - pos.x + 1;
    }
    if (n < 1) {
        return;
    }
    if (c.complexChar || c.code > 127) {
        [self resetDWCFreeCount];
    }
    screen_char_t *line = [self screenCharsAtLineNumber:pos.y];
    int charsToMove = self.rightMargin - pos.x - n + 1;

    // Splitting a dwc in half?
    [self erasePossibleDoubleWidthCharInLineNumber:pos.y
                                  startingAtOffset:pos.x - 1
                                          withChar:[self defaultChar]];

    // If the last char to be moved is the left half of a DWC, erase it.
    [self erasePossibleDoubleWidthCharInLineNumber:pos.y
                                  startingAtOffset:pos.x + charsToMove - 1
                                          withChar:[self defaultChar]];

    // When there's a scroll region, does the right margin overlap half a dwc?
    [self erasePossibleDoubleWidthCharInLineNumber:pos.y
                                  startingAtOffset:self.rightMargin
                                          withChar:[self defaultChar]];

    memmove(line + pos.x + n,
            line + pos.x,
            charsToMove * sizeof(screen_char_t));
    iTermExternalAttributeIndex *eaIndex = [self externalAttributesOnLine:pos.y
                                                           createIfNeeded:attrs != nil];
    [eaIndex copyFrom:eaIndex source:pos.x destination:pos.x + n count:charsToMove];

    // Try to clean up DWC_SKIP+EOL_DWC pair, if needed.
    if (self.rightMargin == size_.width - 1 &&
        line[size_.width].code == EOL_DWC) {
        // The line shifting means a split DWC is gone. The wrapping changes to hard if the last
        // code is 0 because soft wrapping doesn't make sense across a null code.
        line[size_.width].code = line[size_.width - 1].code ? EOL_SOFT : EOL_HARD;
    }

    if (size_.width > 0 &&
        self.rightMargin == size_.width - 1 &&
        line[size_.width].code == EOL_SOFT &&
        line[size_.width - 1].code == 0) {
        // If the last char becomes a null, convert to a hard line break.
        line[size_.width].code = EOL_HARD;
    }

    [self markCharsDirty:YES
              inRectFrom:VT100GridCoordMake(MIN(self.rightMargin - 1, pos.x), pos.y)
                      to:VT100GridCoordMake(self.rightMargin, pos.y)];
    [self setCharsFrom:pos to:VT100GridCoordMake(pos.x + n - 1, pos.y) toChar:c externalAttributes:attrs];
}

- (NSArray *)orderedLines {
    NSMutableArray *array = [NSMutableArray array];
    for (int i = 0; i < size_.height; i++) {
        [array addObject:[self lineDataAtLineNumber:i]];
    }
    return array;
}

- (NSArray<VT100LineInfo *> *)orderedLineInfos {
    NSMutableArray *array = [NSMutableArray array];
    for (int i = 0; i < size_.height; i++) {
        [array addObject:[self lineInfoAtLineNumber:i]];
    }
    return array;
}

- (NSDictionary *)dictionaryValue {
    return @{ kGridCursorKey: [NSDictionary dictionaryWithGridCoord:cursor_],
              kGridWrapPendingAtMarginKey: @(_wrapPendingAtMargin),
              kGridScrollRegionRowsKey: [NSDictionary dictionaryWithGridRange:scrollRegionRows_],
              kGridScrollRegionColumnsKey: [NSDictionary dictionaryWithGridRange:scrollRegionCols_],
              kGridUseScrollRegionColumnsKey: @(useScrollRegionCols_),
              kGridSizeKey: [NSDictionary dictionaryWithGridSize:size_] };
}

+ (VT100GridSize)sizeInStateDictionary:(NSDictionary *)dict {
    VT100GridSize size = [dict[kGridSizeKey] gridSize];
    return size;
}

- (void)setStateFromDictionary:(NSDictionary *)dict {
    if (!dict || [dict isKindOfClass:[NSNull class]]) {
        return;
    }
    VT100GridSize size = [dict[kGridSizeKey] gridSize];

    // Saved values only make sense if the size is at least as large as when the state was saved.
    // When restoring from a saved arrangement, the initial grid size is a guess which is a bit too
    // wide when legacy scrollbars are in use.
    if (size.width <= size_.width && size.height <= size_.height) {
        cursor_ = [dict[kGridCursorKey] gridCoord];
        _wrapPendingAtMargin = ([dict[kGridWrapPendingAtMarginKey] boolValue] &&
                                cursor_.x > 0 &&
                                cursor_.x < size_.width);
        scrollRegionRows_ = [dict[kGridScrollRegionRowsKey] gridRange];
        scrollRegionCols_ = [dict[kGridScrollRegionColumnsKey] gridRange];
        useScrollRegionCols_ = [dict[kGridUseScrollRegionColumnsKey] boolValue];
    }
}

- (void)resetTimestamps {
    for (VT100LineInfo *info in lineInfos_) {
        // The cells stay, so whether the line may hold an image must too.
        const BOOL mayContainImage = info.mayContainImage;
        [info resetMetadata];
        info.mayContainImage = mayContainImage;
    }
    // Per-line metadata (timestamps) is serialized by -encode:. Mark every line
    // dirty so copyDirtyFromGrid: copies the reset metadata into the immutable grid
    // (it copies metadata only for dirty lines), and bump the content generation.
    // markAllCharsDirty: is a redraw signal that does not bump (and early-returns
    // when already all-dirty), so bump explicitly.
    [self markAllCharsDirty:YES updateTimestamps:NO];
    VT100GridDidChangeContent(&_contentGeneration);
}

- (void)restorePreferredCursorPositionIfPossible {
    if (_preferredCursorPosition.x >= 0 &&
        _preferredCursorPosition.y >= 0 &&
        _preferredCursorPosition.x <= size_.width &&
        _preferredCursorPosition.y < size_.height) {
        DLog(@"Restore preferred cursor position to %@", VT100GridCoordDescription(_preferredCursorPosition));
        self.cursor = _preferredCursorPosition;
        _preferredCursorPosition = VT100GridCoordMake(-1, -1);
    }
}

- (VT100GridSize)sizeRespectingRegionConditionally {
    if (self.cursor.x >= self.leftMargin &&
        self.cursor.x <= self.rightMargin &&
        self.cursor.y >= self.topMargin &&
        self.cursor.y <= self.bottomMargin) {
        return VT100GridSizeMake(self.rightMargin - self.leftMargin + 1,
                                 self.bottomMargin - self.topMargin + 1);
    }
    return self.size;
}

- (void)setContinuationMarkOnLine:(int)line to:(unichar)code {
    screen_char_t *chars = [self screenCharsAtLineNumber:line];
    assert(chars);
    if (chars[size_.width].code == code) {
        return;
    }
    chars[size_.width].code = code;
    // The continuation mark lives in the WIDTH+1 cell, which -encode: serializes.
    // This is a raw write that does not go through markCharsDirty:. Mark the line
    // dirty (so copyDirtyFromGrid: copies the WIDTH+1 cell into the immutable grid)
    // and bump the content generation; a caller may not follow with a dirtying erase.
    [self markLineDidChange:line];
}

- (void)encode:(id<iTermEncoderAdapter>)encoder {
    NSArray<NSArray *> *metadata = [[self orderedLineInfos] mapWithBlock:^id(VT100LineInfo *anObject) {
        return anObject.encodedMetadata;
    }];
    NSArray<NSData *> *lines = [[NSArray sequenceWithRange:NSMakeRange(0, size_.height)] mapWithBlock:^id(NSNumber *i) {
        return [self lineDataAtLineNumber:i.intValue];
    }];
    NSArray<NSData *> *legacyLines = [lines mapEnumeratedWithBlock:^id(NSUInteger i, NSData *modernData, BOOL *stop) {
        return [modernData legacyScreenCharArrayWithExternalAttributes:[self externalAttributesOnLine:i createIfNeeded:NO]];
    }];
    [encoder mergeDictionary:@{
        @"size": [NSDictionary dictionaryWithGridSize:size_],
        @"lines v2": lines,
        @"lines": legacyLines,  // works around a crash pre-3.5 when downgrading with saved state
        @"metadata": metadata,
        @"cursor": [NSDictionary dictionaryWithGridCoord:cursor_],
        kGridEncodedWrapPendingAtMarginKey: @(_wrapPendingAtMargin),
        @"scrollRegionRows": [NSDictionary dictionaryWithGridRange:scrollRegionRows_],
        @"scrollRegionCols": [NSDictionary dictionaryWithGridRange:scrollRegionCols_],
        @"useScrollRegionCols": @(useScrollRegionCols_),
        @"savedDefaultCharData": [NSData dataWithBytes:&savedDefaultChar_ length:sizeof(savedDefaultChar_)],
        // Persist the content generation in the POD so it survives restore on both
        // paths (dictionaryValue and implicitDictionaryValue both preserve the POD).
        // This mirrors how LineBlock persists kLineBlockGenerationKey. The injected
        // "<key>_Generation" is only a migration fallback for pre-upgrade saves that
        // lack this key. On the next save an unchanged grid's generation matches the
        // stored node generation and is skipped.
        @"contentGeneration": @(_contentGeneration)
    }];
}

- (void)mutateCellsInRect:(VT100GridRect)rect
                    block:(void (^NS_NOESCAPE)(VT100GridCoord, screen_char_t *, iTermExternalAttribute **, BOOL *))block {
    [self resetDWCFreeCount];
    for (int y = MAX(0, rect.origin.y); y < MIN(size_.height, rect.origin.y + rect.size.height); y++) {
        NSMutableData *data = [self lineDataAtLineNumber:y];
        screen_char_t *line = (screen_char_t *)data.mutableBytes;
        iTermExternalAttributeIndex *eaIndex = [self externalAttributesOnLine:y
                                                               createIfNeeded:NO];
        const int left = MAX(0, rect.origin.x);
        const int right = MIN(size_.width, rect.origin.x + rect.size.width);
        [self markCharsDirty:YES inRun:VT100GridRunMake(left, y, right - left)];

        for (int x = left; x < right; x++) {
            BOOL stop = NO;
            iTermExternalAttribute *eaOrig = eaIndex[x];
            iTermExternalAttribute *ea = eaOrig;
            block(VT100GridCoordMake(x, y), &line[x], &ea, &stop);
            if (ea != eaOrig) {
                if (!eaIndex) {
                    eaIndex = [self externalAttributesOnLine:y createIfNeeded:YES];
                }
                eaIndex[x] = ea;
            }
            if (stop) {
                return;
            }
        }
    }
}

- (void)enumerateCellsInRect:(VT100GridRect)rect block:(void (^)(VT100GridCoord, screen_char_t, iTermExternalAttribute *, BOOL *))block {
    for (int y = MAX(0, rect.origin.y); y < MIN(size_.height, rect.origin.y + rect.size.height); y++) {
        NSMutableData *data = [self lineDataAtLineNumber:y];
        screen_char_t *line = (screen_char_t *)data.mutableBytes;
        iTermExternalAttributeIndex *eaIndex = [self externalAttributesOnLine:y
                                                               createIfNeeded:NO];
        const int left = MAX(0, rect.origin.x);
        const int right = MIN(size_.width, rect.origin.x + rect.size.width);
        [self markCharsDirty:YES inRun:VT100GridRunMake(left, y, right - left)];

        for (int x = left; x < right; x++) {
            BOOL stop = NO;
            block(VT100GridCoordMake(x, y), line[x], eaIndex[x], &stop);
            if (stop) {
                return;
            }
        }
    }
}

- (int)lengthOfParagraphFromLineNumber:(int)line {
    int length = 1;
    // Stop before the last line: a paragraph still soft-wrapped at the bottom of the grid ends
    // there, and counting past it would name a line beyond the grid.
    for (int i = line; i < self.size.height - 1; i++) {
        if ([self continuationMarkForLineNumber:i] == EOL_HARD) {
            break;
        }
        length += 1;
    }
    return length;
}

- (void)enumerateParagraphs:(void (^)(int, NSArray<MutableScreenCharArray *> *))closure {
    for (int i = 0; i < self.size.height; ) {
        int length = [self lengthOfParagraphFromLineNumber:i];
        closure(i, [self mutableLinesInRange:NSMakeRange(i, length)]);
        i += length;
    }
}

- (NSArray<MutableScreenCharArray *> *)mutableLinesInRange:(NSRange)range {
    return [[NSArray sequenceWithRange:range] mapWithBlock:^id _Nullable(NSNumber *number) {
        return [self mutableScreenCharArrayForLine:number.intValue];
    }];
}

- (MutableScreenCharArray *)mutableScreenCharArrayForLine:(int)line {
    screen_char_t *chars = [self screenCharsAtLineNumber:line];
    return [[MutableScreenCharArray alloc] initWithLine:chars
                                                 length:self.size.width
                                               metadata:[self immutableMetadataAtLineNumber:line]
                                           continuation:chars[self.size.width]];
}

// Applies a write's effect on the RTL state of a line it touches. A write
// dirties the cells it changes, which carries the line's metadata along, so
// Found needs no extra marking here.
- (void)applyRTLUpdate:(VT100GridRTLUpdate)rtlUpdate
         bidiDirection:(iTermBidiDirection)bidiDirection
                toLine:(int)line {
    switch (rtlUpdate) {
        case VT100GridRTLUpdateNone:
            break;
        case VT100GridRTLUpdateFound:
            [self setRTLFoundInLine:line bidiDirection:bidiDirection];
            break;
        case VT100GridRTLUpdateClear:
            [self clearRTLStateInLine:line];
            break;
    }
}

- (BOOL)setRTLFoundInLine:(int)line bidiDirection:(iTermBidiDirection)bidiDirection {
    VT100LineInfo *info = [self lineInfoAtLineNumber:line];
    if (info.rtlFound && info.bidiDirection == bidiDirection) {
        return NO;
    }
    [info setRTLFound:YES];
    [info setBidiDirection:bidiDirection];
    return YES;
}

- (void)clearRTLStateInLine:(int)line {
    VT100LineInfo *info = [self lineInfoAtLineNumber:line];
    if (!info.rtlFound) {
        // Cells only carry an RTL status on lines that were flagged and analyzed.
        return;
    }
    [info setRTLFound:NO];
    [info setBidiDirection:iTermBidiDirectionDefault];
    [self resetRTLStatusInLine:line];
    // Cells outside the range this write touches changed too, and the line may
    // scroll into history before the next bidi pass, so mark the whole line now.
    [self markLineDidChange:line];
}

- (BOOL)resetRTLStatusInLine:(int)line {
    screen_char_t *chars = [self screenCharsAtLineNumber:line];
    BOOL changed = NO;
    for (int i = 0; i < size_.width; i++) {
        if (chars[i].rtlStatus != RTLStatusUnknown) {
            chars[i].rtlStatus = RTLStatusUnknown;
            changed = YES;
        }
    }
    return changed;
}

- (BOOL)mayContainRTLInRange:(NSRange)range {
    for (NSInteger i = 0; i < range.length; i++) {
        if ([self metadataAtLineNumber:range.location + i].rtlFound) {
            return YES;
        }
    }
    return NO;
}

- (void)resetBidiDirty {
    _bidiDirty = NO;
}

- (BOOL)eraseBidiInfoInDirtyLines {
    const int height = self.size.height;
    if (height == _bidiInfo.count) {
        if (![self isAnyCharDirty]) {
            return NO;
        }
        for (int i = 0; i < height; i++) {
            if ([self dirtyRangeForLine:i].length <= 0) {
                continue;
            }
            if (![_bidiInfo[i] isKindOfClass:[NSNull class]]) {
                _bidiDirty = YES;
            }
            _bidiInfo[i] = [NSNull null];
        }
        return YES;
    }

    // Height has changed.
    [self initializeBidi];
    return YES;
}

- (void)initializeBidi {
    const int height = self.size.height;
    _bidiDirty = YES;
    _bidiInfo = [[NSMutableArray alloc] initWithCapacity:height];
    for (int i = 0; i < height; i++) {
        [_bidiInfo addObject:[NSNull null]];
    }
}

- (void)setBidiInfo:(iTermBidiDisplayInfo *)bidiInfo forLine:(int)line {
    id newValue = bidiInfo ?: (id)[NSNull null];
    // Compare by value (iTermBidiDisplayInfo has content-based isEqual:) so a
    // reordering change to an already-present line is detected, not just a
    // null<->non-null transition.
    const BOOL changed = ![_bidiInfo[line] isEqual:newValue];
    _bidiInfo[line] = newValue;
    if (changed) {
        _bidiDirty = YES;
        // Bidi changes a line's visual order, so it changes rendered content; the
        // per-line generation must advance even though no cells were marked dirty.
        [[self lineInfoAtLineNumber:line] advanceGeneration];
    }
}

- (iTermBidiDisplayInfo *)bidiInfoForLine:(int)line {
    if (line  < 0 || line >= _bidiInfo.count) {
        return nil;
    }
    return [_bidiInfo[line] nilIfNull];
}

#pragma mark - Private

- (NSMutableArray *)linesWithSize:(VT100GridSize)size {
    NSMutableArray *lines = [[NSMutableArray alloc] init];
    for (int i = 0; i < size.height; i++) {
        [lines addObject:[[self defaultLineOfWidth:size.width] mutableCopy]];
    }
    return lines;
}

- (NSMutableArray *)lineInfosWithSize:(VT100GridSize)size {
    NSMutableArray *dirty = [NSMutableArray array];
    for (int i = 0; i < size.height; i++) {
        [dirty addObject:[[VT100LineInfo alloc] initWithWidth:size_.width]];
    }
    return dirty;
}

- (NSMutableData *)lineOfWidth:(int)width filledWithChar:(screen_char_t)c {
    NSMutableData *data = [NSMutableData dataWithLength:sizeof(screen_char_t) * (width + 1)];
    screen_char_t *line = data.mutableBytes;
    for (int i = 0; i < width + 1; i++) {
        line[i] = c;
    }
    return data;
}

static const screen_char_t *VT100GridDefaultLine(VT100Grid *self, int width) {
    size_t length = (width + 1) * sizeof(screen_char_t);

    screen_char_t *existingCache = (screen_char_t *)[self->cachedDefaultLine_ mutableBytes];
    screen_char_t currentDefaultChar = self->_defaultChar;
    if (self->cachedDefaultLine_ &&
        self->cachedDefaultLine_.length == length &&
        length > 0 &&
        !memcmp(existingCache, &currentDefaultChar, sizeof(screen_char_t))) {
        return self->cachedDefaultLine_.bytes;
    }

    NSMutableData *line = [NSMutableData dataWithLength:length];

    self->cachedDefaultLine_ = nil;
    [self clearLineDataBytes:line.mutableBytes count:line.length / sizeof(screen_char_t)];
    self->cachedDefaultLine_ = line;

    return line.bytes;
}

- (NSData *)defaultLineOfWidth:(int)width {
    // Force cache to be updated if necessary.
    VT100GridDefaultLine(self, width);
    return cachedDefaultLine_;
}

// Not double-width char safe.
- (void)clearScreenChars:(screen_char_t *)chars inRange:(VT100GridRange)range {
    if (cachedDefaultLine_) {
        // Only do this if there is a cached line; otherwise there's an infinite recursion since
        // -defaultLineOfWidth indirectly calls this method.
        const screen_char_t *defaultLineChars = VT100GridDefaultLine(self, size_.width);
        memcpy(chars + range.location,
               defaultLineChars,
               sizeof(screen_char_t) * MIN(size_.width, range.length));
        if (range.length > size_.width) {
            const screen_char_t c = chars[range.location];
            for (int i = range.location + MIN(size_.width, range.length);
                 i < range.location + range.length;
                 i++) {
                chars[i] = c;
            }
        }
    } else {
        // Rarely called slow path.
        screen_char_t c = _defaultChar;
        for (int i = range.location; i < range.location + range.length; i++) {
            chars[i] = c;
        }
    }
}

- (void)clearLineDataBytes:(screen_char_t *)dest count:(NSInteger)length {
    const screen_char_t c = _defaultChar;
    for (int i = 0; i < length; i++) {
        dest[i] = c;
    }
    dest[length].code = EOL_HARD;
}

// Returns number of lines dropped from line buffer because it exceeded its size (always 0 or 1).
- (int)appendLineToLineBuffer:(LineBuffer *)lineBuffer
          unlimitedScrollback:(BOOL)unlimitedScrollback {
    if (!lineBuffer) {
        return 0;
    }
    const screen_char_t *line = [self immutableScreenCharsAtLineNumber:0];
    int len = [self lengthOfLine:line];
    int continuationMark = line[size_.width].code;
    if (continuationMark == EOL_DWC && len == size_.width) {
        --len;
    }

    VT100LineInfo *lineInfo = [self lineInfoAtLineNumber:0];

    // For DWL/DHL lines, stamp the lineAttribute onto every character's
    // external attribute. This preserves the double-width/height flag
    // per-character so that after rewrapping at a different width, the
    // lineAttribute can be derived for each wrapped line by checking
    // whether all characters share the same attribute.
    const iTermLineAttribute lineAttr = lineInfo.metadata.lineAttribute;
    if (iTermLineAttributeIsDoubleWidth(lineAttr) && len > 0) {
        iTermExternalAttributeIndex *eaIndex =
            [lineInfo externalAttributesCreatingIfNeeded:YES];
        [eaIndex mutateAttributesFrom:0 to:len - 1 block:^iTermExternalAttribute *(iTermExternalAttribute *old) {
            return old ? [old copyWithLineAttribute:lineAttr]
                       : [iTermExternalAttribute attributeWithLineAttribute:lineAttr];
        }];
    }

    [lineBuffer appendLine:line
                    length:len
                   partial:(continuationMark != EOL_HARD)
                     width:size_.width
                  metadata:[lineInfo immutableMetadata]
              continuation:line[size_.width]];
    NSMutableIndexSet *imageCodes = nil;
    [self addImageCodesOnLine:0 to:&imageCodes];
    [self reportImageCodes:imageCodes appendedToLineBuffer:lineBuffer];
    int dropped;
    if (!unlimitedScrollback) {
        dropped = [lineBuffer dropExcessLinesWithWidth:size_.width];
    } else {
        dropped = 0;
    }

    return dropped;
}

- (BOOL)haveColumnScrollRegion {
    return (useScrollRegionCols_ &&
            (self.scrollLeft != 0 || self.scrollRight != size_.width - 1));
}

- (BOOL)haveRowScrollRegion {
    return !(self.topMargin == 0 && self.bottomMargin == size_.height - 1);;
}

- (BOOL)haveScrollRegion {
    return [self haveRowScrollRegion] || [self haveColumnScrollRegion];
}

- (int)cursorLineNumberIncludingPrecedingWrappedLines {
    for (int i = cursor_.y - 1; i >= 0; i--) {
        int mark = [self continuationMarkForLineNumber:i];
        if (mark == EOL_HARD) {
            return i + 1;
        }
    }
    return 0;
}

// NOTE: Returns -1 if there are no non-empty lines.
- (int)lineNumberOfLastNonEmptyLine {
    int y;
    for (y = size_.height - 1; y >= 0; --y) {
        if ([self lengthOfLineNumber:y] > 0) {
            return y;
        }
    }
    return -1;
}

// Warning: does not set dirty.
- (void)setSize:(VT100GridSize)newSize {
    [self setSize:newSize withSideEffects:YES];
}

- (void)setSize:(VT100GridSize)newSize withSideEffects:(BOOL)withSideEffects {
    if (newSize.width != size_.width || newSize.height != size_.height) {
        DLog(@"Grid for %@ resized to %@", self.delegate, VT100GridSizeDescription(newSize));
        size_ = newSize;
        VT100GridDidChangeContent(&_contentGeneration);
        lines_ = [self linesWithSize:newSize];
        lineInfos_ = [self lineInfosWithSize:newSize];
        iTermExternalAttribute *fillEA = [self externalAttributeForFillChar:&_defaultChar];
        if (fillEA) {
            for (int y = 0; y < size_.height; y++) {
                [self setFillExternalAttribute:fillEA onClearedLine:y];
            }
        }

        scrollRegionRows_.location = MIN(scrollRegionRows_.location, size_.height - 1);
        scrollRegionRows_.length = MIN(scrollRegionRows_.length,
                                       size_.height - scrollRegionRows_.location);

        scrollRegionCols_.location = MIN(scrollRegionCols_.location, size_.width - 1);
        scrollRegionCols_.length = MIN(scrollRegionCols_.length,
                                       size_.width - scrollRegionCols_.location);

        cursor_.x = MIN(cursor_.x, size_.width - 1);
        [self clearWrapPendingAtMargin];
        self.cursorY = MIN(cursor_.y, size_.height - 1);
        [self initializeBidi];
        if (withSideEffects) {
            [self.delegate gridDidResize];
        }
        [self resetDWCFreeCount];
    }
}

- (VT100GridCoord)coordinateBefore:(VT100GridCoord)coord movedBackOverDoubleWidth:(BOOL *)dwc {
    // set cx, cy to the char before the given coordinate.
    VT100GridCoord invalid = VT100GridCoordMake(-1, -1);
    int cx = coord.x;
    int cy = coord.y;
    if (cx == self.leftMargin || cx == 0) {
        cx = self.rightMargin + 1;
        --cy;
        if (cy < 0) {
            return invalid;
        }
        if (![self haveColumnScrollRegion]) {
            switch ([self continuationMarkForLineNumber:cy]) {
                case EOL_HARD:
                    return invalid;
                case EOL_SOFT:
                    // Ok to wrap around
                    break;
                case EOL_DWC:
                    // Ok to wrap around, but move back over presumed DWC_SKIP at line[rightMargin-1].
                    cx--;
                    if (cx < 0) {
                        return invalid;
                    }
                    break;
            }
        }
    }
    --cx;
    if (cx < 0 || cy < 0) {
        // can't affect characters above screen so have it stand alone. cx really should never be
        // less than zero, but paranoia.
        return invalid;
    }

    const screen_char_t *line = [self immutableScreenCharsAtLineNumber:cy];
    // Back up over any DWL_SPACERs and DWC_RIGHTs to land on the real character.
    BOOL movedOverDWC = NO;
    while (cx >= 0 && (ScreenCharIsDWL_SPACER(line[cx]) || ScreenCharIsDWC_RIGHT(line[cx]))) {
        if (ScreenCharIsDWC_RIGHT(line[cx])) {
            movedOverDWC = YES;
        }
        cx--;
        if (cx < 0) {
            // This should never happen.
            return invalid;
        }
    }
    if (dwc) {
        *dwc = movedOverDWC;
    }

    return VT100GridCoordMake(cx, cy);
}

- (screen_char_t)characterAt:(VT100GridCoord)coord {
    if (coord.y < 0 || coord.y >= self.size.height || coord.x < 0 || coord.x > self.size.width) {
        ITBetaAssert(NO, @"Asked for %@ in %@", VT100GridCoordDescription(coord), self);
        screen_char_t defaultChar = { 0 };
        return defaultChar;
    } else if (coord.x == self.size.width) {
        screen_char_t defaultChar = { 0 };
        return defaultChar;
    }
    const screen_char_t *line = [self immutableScreenCharsAtLineNumber:coord.y];
    return line[coord.x];
}

- (NSString *)stringForCharacterAt:(VT100GridCoord)coord {
    const screen_char_t *theLine = [self immutableScreenCharsAtLineNumber:coord.y];
    if (!theLine) {
        return nil;
    }
    screen_char_t theChar = theLine[coord.x];
    if (theChar.code == 0 && !theChar.complexChar) {
        return nil;
    }
    if (theChar.image) {
        return nil;
    }
    if (theChar.complexChar) {
        return ComplexCharToStr(theChar.code);
    } else {
        return [NSString stringWithFormat:@"%C", theChar.code];
    }
}

- (NSString *)stringOrKittyPlaceholderStringForCharacterAt:(VT100GridCoord)coord {
    const screen_char_t *theLine = [self immutableScreenCharsAtLineNumber:coord.y];
    if (!theLine) {
        return nil;
    }
    screen_char_t theChar = theLine[coord.x];
    if (theChar.code == 0 && !theChar.complexChar) {
        return nil;
    }
    if (theChar.image) {
        if (theChar.virtualPlaceholder) {
            return ScreenCharToKittyPlaceholder(&theChar);
        }
        return nil;
    }
    if (theChar.complexChar) {
        return ComplexCharToStr(theChar.code);
    } else {
        return [NSString stringWithFormat:@"%C", theChar.code];
    }
}

- (BOOL)haveDoubleWidthExtensionAt:(VT100GridCoord)coord {
    screen_char_t sct = [self characterAt:coord];
    return !sct.complexChar && (ScreenCharIsDWC_RIGHT(sct) || ScreenCharIsDWC_SKIP(sct) || ScreenCharIsDWL_SPACER(sct));
}

- (VT100GridCoord)successorOf:(VT100GridCoord)origin {
    VT100GridCoord coord = origin;
    coord.x += 1;
    BOOL checkedForDWC = NO;
    while (coord.x < self.size.width && [self haveDoubleWidthExtensionAt:coord]) {
        coord.x += 1;
        checkedForDWC = YES;
    }
    if (coord.x >= self.size.width) {
        coord.x = 0;
        coord.y += 1;
        if (coord.y >= self.size.height) {
            return VT100GridCoordMake(-1, -1);
        }
        if (!checkedForDWC) {
            while (coord.x < self.size.width && [self haveDoubleWidthExtensionAt:coord]) {
                coord.x++;
            }
        }
    }
    return coord;
}

#ifdef VERBOSE_STRING
static void DumpBuf(screen_char_t* p, int n) {
    for (int i = 0; i < n; ++i) {
        NSLog(@"%3d: \"%@\" (0x%04x)", i, ScreenCharToStr(&p[i]), (int)p[i].code);
    }
}
#endif

- (void)erasePossibleSplitDwcAtLineNumber:(int)lineNumber {
    if (lineNumber < 0) {
        return;
    }
    screen_char_t *line = [self screenCharsAtLineNumber:lineNumber];
    if (line[size_.width].code == EOL_DWC) {
        line[size_.width].code = EOL_HARD;
        if (ScreenCharIsDWC_SKIP(line[size_.width - 1])) {  // This really should always be the case.
            line[size_.width - 1].code = 0;
            [self eraseExternalAttributesAt:VT100GridCoordMake(size_.width - 1, lineNumber)
                                      count:1];
        } else {
            NSLog(@"Warning! EOL_DWC without DWC_SKIP at line %d", lineNumber);
        }
        // A cell (and the continuation mark) on this line changed. Mark it dirty so
        // its per-line generation advances and copyDirtyFromGrid: re-syncs the row;
        // callers here (e.g. scrollRect: on the line above the region) do not
        // otherwise cover this line, which would leave the row cache serving the
        // stale DWC_SKIP glyph.
        [self markCharsDirty:YES
                  inRectFrom:VT100GridCoordMake(size_.width - 1, lineNumber)
                          to:VT100GridCoordMake(size_.width - 1, lineNumber)];
    }
}

- (void)eraseExternalAttributesAt:(VT100GridCoord)coord count:(int)count{
    iTermExternalAttributeIndex *eaIndex = [self externalAttributesOnLine:coord.y
                                                           createIfNeeded:NO];
    [eaIndex eraseInRange:VT100GridRangeMake(coord.x, count)];
}

- (void)copyExternalAttributesFrom:(VT100GridCoord)sourceCoord
                                to:(VT100GridCoord)destinationCoord
                            length:(int)length {
    iTermExternalAttributeIndex *source = [self externalAttributesOnLine:sourceCoord.y
                                                          createIfNeeded:NO];
    iTermExternalAttributeIndex *dest = [self externalAttributesOnLine:destinationCoord.y
                                         createIfNeeded:source != nil];
    if (!source && !dest) {
        return;
    }
    if (!dest) {
        dest = [self createExternalAttributesForLine:destinationCoord.y];
    }
    [dest copyFrom:source
            source:sourceCoord.x
       destination:destinationCoord.x
             count:length];
}

- (iTermExternalAttributeIndex *)createExternalAttributesForLine:(int)line {
    VT100LineInfo *info = [self lineInfoAtLineNumber:line];
    return [info externalAttributesCreatingIfNeeded:YES];
}

- (void)erasePossibleDWCSkipOnLine:(int)lineNumber {
    screen_char_t *aLine = [self screenCharsAtLineNumber:lineNumber];
    if (ScreenCharIsDWC_SKIP(aLine[size_.width - 1])) {
        aLine[size_.width - 1].code = 0;
        [self markCharDirty:YES
                         at:VT100GridCoordMake(size_.width - 1, lineNumber)
            updateTimestamp:YES];
        [self setContinuationMarkOnLine:lineNumber to:EOL_HARD];
    }
}

- (BOOL)erasePossibleDoubleWidthCharInLineNumber:(int)lineNumber
                                startingAtOffset:(int)offset
                                        withChar:(screen_char_t)c {
    screen_char_t *aLine = [self screenCharsAtLineNumber:lineNumber];
    // Check for DWC_RIGHT immediately after offset, or after a DWL_SPACER
    // (on double-width lines: [char][DWL_SPACER][DWC_RIGHT][DWL_SPACER]).
    int dwcRightOffset = -1;
    if (offset >= 0 && offset < size_.width - 1) {
        if (ScreenCharIsDWC_RIGHT(aLine[offset + 1])) {
            dwcRightOffset = offset + 1;
        } else if (ScreenCharIsDWL_SPACER(aLine[offset + 1]) &&
                   offset + 2 < size_.width &&
                   ScreenCharIsDWC_RIGHT(aLine[offset + 2])) {
            dwcRightOffset = offset + 2;
        }
    }
    if (dwcRightOffset >= 0) {
        // Erase the DWC character and DWC_RIGHT, but leave DWL_SPACERs intact
        // (they are structural on double-width lines).
        for (int i = offset; i <= dwcRightOffset; i++) {
            if (!ScreenCharIsDWL_SPACER(aLine[i])) {
                aLine[i] = c;
            }
            [self markCharDirty:YES
                             at:VT100GridCoordMake(i, lineNumber)
                updateTimestamp:YES];
        }
        iTermExternalAttribute *fillEA = [self externalAttributeForFillChar:&c];
        if (fillEA) {
            [[self externalAttributesOnLine:lineNumber createIfNeeded:YES] setAttributes:fillEA
                                                                                     at:offset
                                                                                  count:dwcRightOffset - offset + 1];
        } else {
            [self eraseExternalAttributesAt:VT100GridCoordMake(offset, lineNumber)
                                      count:dwcRightOffset - offset + 1];
        }

        if (offset == 0 && lineNumber > 0) {
            [self erasePossibleSplitDwcAtLineNumber:lineNumber - 1];
        }

        return YES;
    } else {
        return NO;
    }
}

- (NSString *)stringForContinuationMark:(int)c {
    switch (c) {
        case EOL_HARD:
            return @"[hard]";
        case EOL_SOFT:
            return @"[soft]";
        case EOL_DWC:
            return @"[dwc]";
        default:
            return @"[?]";
    }
}

// Number of cells between two coords, including both endpoints For example, with a grid of
// xxyy
// yyxx
// The number of cells from (2,0) to (1,1) is 4 (the cells containing "y").
- (int)numCellsFrom:(VT100GridCoord)from to:(VT100GridCoord)to {
    VT100GridRun run = VT100GridRunFromCoords(from, to, size_.width);
    return run.length;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p size=%d x %d, cursor @ (%d,%d)>",
            [self class], self, size_.width, size_.height, cursor_.x, cursor_.y];
}

// Returns NSString representation of line. This exists to facilitate debugging only.
+ (NSString *)stringForScreenChars:(screen_char_t *)theLine length:(int)length
{
    NSMutableString* result = [NSMutableString stringWithCapacity:length];

    for (int i = 0; i < length; i++) {
        [result appendString:ScreenCharToStr(&theLine[i])];
    }

    if (theLine[length].code) {
        [result appendString:@"\n"];
    }

    return result;
}

- (void)discardSavedScrollRegion {
    _haveSavedScrollRegion = NO;
}

- (void)restoreSavedScrollRegionIfPossible {
    if (!_haveSavedScrollRegion) {
        return;
    }
    _haveSavedScrollRegion = NO;
    if (!VT100GridSizeEquals(size_, _savedScrollRegionGridSize)) {
        // A different size resets the scroll region, as any resize does.
        return;
    }
    const BOOL isDefault = (scrollRegionRows_.location == 0 &&
                            scrollRegionRows_.length == size_.height &&
                            scrollRegionCols_.location == 0 &&
                            scrollRegionCols_.length == size_.width);
    if (!isDefault) {
        // Something set a scroll region since the state was restored. Keep it.
        // (A program that explicitly reset the region to the full screen in the
        // meantime can't be told apart from one that did nothing.)
        return;
    }
    DLog(@"Restore saved scroll region rows=%@ cols=%@",
         VT100GridRangeDescription(_savedScrollRegionRows),
         VT100GridRangeDescription(_savedScrollRegionCols));
    self.scrollRegionRows = _savedScrollRegionRows;
    self.scrollRegionCols = _savedScrollRegionCols;
    self.useScrollRegionCols = _savedUseScrollRegionCols;
}

- (void)resetScrollRegions {
    // Assign through the setters, which bump the content generation if the value
    // actually changes. (Scroll regions are scalars copied unconditionally by
    // copyMiscellaneousStateTo:, so no per-line dirtying is needed.)
    self.scrollRegionRows = VT100GridRangeMake(0, size_.height);
    self.scrollRegionCols = VT100GridRangeMake(0, size_.width);
}

#pragma mark - NSCopying

- (VT100Grid *)copy {
    return [self copyWithZone:nil];
}

// NOTE: This deliberately does not maintain theCopy's content generation. The
// cursor is set via the ivar (no bump), and the scalar setters here DO bump, but
// none of that is meaningful: a copy has the same content as its source and must
// report the SAME content generation (bumping would make an unchanged grid look
// changed and force a spurious re-save). Every caller therefore overwrites
// theCopy->_contentGeneration with the source's generation immediately after
// calling this (see copyWithZone: and copyDirtyFromGrid:). Any new caller MUST do
// the same.
- (void)copyMiscellaneousStateTo:(VT100Grid *)theCopy {
    theCopy->cursor_ = cursor_;  // Don't use property to avoid delegate call
    theCopy->_wrapPendingAtMargin = _wrapPendingAtMargin;
    theCopy.scrollRegionRows = scrollRegionRows_;
    theCopy.scrollRegionCols = scrollRegionCols_;
    theCopy.useScrollRegionCols = useScrollRegionCols_;
    theCopy.savedDefaultChar = savedDefaultChar_;
    if (_bidiDirty || theCopy->_bidiInfo == nil) {
        theCopy->_bidiInfo = [_bidiInfo mutableCopy];
    }
}

- (id)copyWithZone:(NSZone *)zone {
    VT100Grid *theCopy = [[VT100Grid alloc] initWithSize:size_
                                                delegate:delegate_];
    theCopy->lines_ = [[NSMutableArray alloc] init];
    for (NSObject *line in lines_) {
        [theCopy->lines_ addObject:[line mutableCopy]];
    }
    theCopy->lineInfos_ = [[NSMutableArray alloc] init];
    for (VT100LineInfo *line in lineInfos_) {
        [theCopy->lineInfos_ addObject:[line copy]];
    }
    theCopy->screenTop_ = screenTop_;
    // setAllDirty: doesn't touch the per-line dirty bits copied above, so carry the flag and its
    // generation block too. Otherwise a copy taken while all-dirty would repaint nothing.
    theCopy->allDirty_ = allDirty_;
    theCopy->_allDirtyGenerationBase = _allDirtyGenerationBase;
    theCopy->_allDirtyTimestamp = _allDirtyTimestamp;
    [self copyMiscellaneousStateTo:theCopy];
    // copyMiscellaneousStateTo: copies the bidi tables only when they changed since the last sync
    // or the destination has none. That suits copyDirtyFromGrid:, but a fresh copy already has
    // empty tables from -initializeBidi, so it would keep those and draw every RTL row
    // unreordered. A copy always needs the source's tables.
    theCopy->_bidiInfo = [_bidiInfo mutableCopy];
    // Preserve content identity across the copy (copyMiscellaneousStateTo: may
    // have bumped it via the scalar setters). A copy has the same encoded content
    // as the original, so it must report the same generation.
    theCopy->_contentGeneration = _contentGeneration;

    return theCopy;
}

@end
