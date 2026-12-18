//
//  VT100Grid.h
//  iTerm
//
//  Created by George Nachman on 10/9/13.
//
//

#import <Foundation/Foundation.h>
#import "DVRIndexEntry.h"
#import "ScreenChar.h"
#import "ScreenCharArray.h"
#import "VT100GridTypes.h"
#import "iTermMetadata.h"
#import "iTermParser.h"

@class LineBuffer;
@class VT100Grid;
@class VT100LineInfo;
@class VT100Terminal;
@class iTermBidiDisplayInfo;
@protocol iTermEncoderAdapter;

@protocol VT100GridDelegate <NSObject>
- (iTermUnicodeNormalization)gridUnicodeNormalizationForm;
- (void)gridCursorDidChangeLineFrom:(int)previuos;
- (void)gridDidResize;
// The attribute for cells filled with the grid's defaultChar when its colors are
// dual-mode (ColorModeExternal). Only consulted in that case.
- (iTermExternalAttribute *)gridDefaultExternalAttribute;
// Called with the codes of the inline images that had a cell in the lines just appended to
// lineBuffer. Not called when there are none. lineBuffer may be a temporary copy made only to
// read the grid's contents.
- (void)gridDidAppendImageCodes:(NSIndexSet *)codes toLineBuffer:(LineBuffer *)lineBuffer;
// Called before the rows from top through bottom scroll up one line, when the scroll is not of
// the whole screen into the line buffer. intoLineBuffer says whether the top row will be added
// to the line buffer.
- (void)gridWillScrollUpRowsFrom:(int)top
                         through:(int)bottom
                            grid:(VT100Grid *)grid
                  intoLineBuffer:(BOOL)intoLineBuffer;
@end

@protocol VT100GridReading<NSCopying, NSObject>
@property(nonatomic, readonly) VT100GridSize size;
@property(nonatomic, readonly) int cursorX;
@property(nonatomic, readonly) int cursorY;
@property(nonatomic, readonly) VT100GridCoord cursor;
// A pending wrap is the state after printing in the last column, or at the right margin when left
// and right margins are in use: the next printed character wraps to the next line. The cursor is
// then one column past the last character printed, so cursorX is size.width at the right edge
// and rightMargin + 1 at a right margin left of the last column. The second is also a real column
// outside the margins, so wrapPendingAtMargin tells them apart. It is set only when cursorX is
// less than size.width; at the right edge cursorX alone says that a wrap is pending.
@property(nonatomic, readonly) BOOL wrapPendingAtMargin;
// Whether the next printed character wraps to the next line.
@property(nonatomic, readonly) BOOL wrapPending;
// The column holding the last character printed while a wrap is pending, and otherwise cursorX.
// Cursor reports and editing act on this column.
@property(nonatomic, readonly) int pendingWrapAwareCursorX;
@property(nonatomic, readonly) BOOL haveScrollRegion;  // is there a left-right or top-bottom margin?
@property(nonatomic, readonly) BOOL haveRowScrollRegion;  // is there a top-bottom margin?
@property(nonatomic, readonly) BOOL haveColumnScrollRegion;  // is there a left-right margin?
@property(nonatomic, readonly) VT100GridRange scrollRegionRows;
@property(nonatomic, readonly) VT100GridRange scrollRegionCols;
@property(nonatomic, readonly) BOOL useScrollRegionCols;
@property(nonatomic, readonly, getter=isAllDirty) BOOL allDirty;
@property(nonatomic, readonly) int leftMargin;
@property(nonatomic, readonly) int rightMargin;
@property(nonatomic, readonly) int topMargin;
@property(nonatomic, readonly) int bottomMargin;
@property(nonatomic, readonly) screen_char_t savedDefaultChar;
@property(nonatomic, weak, readonly) id<VT100GridDelegate> delegate;
@property(nonatomic, readonly) VT100GridCoord preferredCursorPosition;
@property(nonatomic, readonly) VT100GridSize sizeRespectingRegionConditionally;
@property(nonatomic, readonly) BOOL haveScrolled;
// Monotonic identity of the grid's -encode: output, for restorable-state delta
// encoding. Changes on any mutation that -encode: serializes and is preserved
// across copies, so an unchanged grid can be skipped when saving state.
@property(nonatomic, readonly) int64_t contentGeneration;
// Call after mutating grid-wide state (bypassing the grid's own dirtying methods)
// in a way that changes what -encode: serializes, so the grid is not skipped on
// the next restorable-state save. For a per-line change use -markLineDidChange:.
- (void)markContentDidChange;
// Call after a per-line change that -encode: serializes but does not go through
// markCharsDirty: (per-line metadata such as rtlFound/lineAttribute, or the
// continuation/EOL cell). Marks the line dirty over its full width so
// copyDirtyFromGrid: copies it into the immutable grid, AND bumps the content
// generation. Both are required; see the implementation.
- (void)markLineDidChange:(int)line;

// Sets the DECDWL/DECDHL attribute of a line, dirtying it if it changed. The
// attribute belongs to the line's content, so it has to travel with that
// content when lines move and be cleared when a line is erased in full.
- (void)setLineAttribute:(iTermLineAttribute)lineAttribute onLine:(int)line;

// Same, for an inclusive range of lines, clamped to the grid. Call this before
// blanking those lines: setCharsFrom: preserves the DWL_SPACER layout of a line
// it still believes is double-width.
- (void)setLineAttribute:(iTermLineAttribute)lineAttribute
             onLinesFrom:(int)firstLine
                      to:(int)lastLine;

// Blanks every cell in the grid with `c` and returns every line to
// single-width. This is what a caller wants when it blanks the whole grid and
// then restores only some of the lines (from the line buffer, a DVR frame, and
// so on): the lines it does not restore would otherwise keep a stale
// DECDWL/DECDHL attribute, and setCharsFrom: would have written DWL_SPACERs
// into their supposedly blank odd cells. DECALN deliberately does not use this:
// xterm's alignment test fills the screen without touching line attributes.
- (void)clearAllWithChar:(screen_char_t)c;
@property(nonatomic, readonly) NSDictionary *dictionaryValue;
@property(nonatomic, readonly) NSArray<VT100LineInfo *> *metadataArray;
@property(nonatomic, readonly) screen_char_t defaultChar;

- (id<VT100GridReading>)copy;

- (const screen_char_t *)immutableScreenCharsAtLineNumber:(int)lineNumber;
- (iTermImmutableMetadata)immutableMetadataAtLineNumber:(int)lineNumber;
- (BOOL)isCharDirtyAt:(VT100GridCoord)coord;
- (BOOL)isAnyCharDirty;

// Returns the set of dirty indexes on |line|.
- (NSIndexSet *)dirtyIndexesOnLine:(int)line;
- (VT100GridRange)dirtyRangeForLine:(int)y;

// Globally-unique identifier of the content of grid line |y|. Advances when the
// line changes; equal generations imply equal content. Used to key a per-row
// draw cache.
- (int64_t)generationForLine:(int)y;

// Returns the count of lines excluding totally empty lines at the bottom, and always including the
// line the cursor is on.
- (int)numberOfLinesUsed;

// Like numberOfLinesUsed, but it doesn't care about where the cursor is. Also, if
// `includeWhitespace` is YES then spaces and tabs are considered empty.
- (int)numberOfNonEmptyLinesIncludingWhitespaceAsEmpty:(BOOL)whitespaceIsEmpty;

// Number of used chars in line at lineNumber.
- (int)lengthOfLineNumber:(int)lineNumber;

- (screen_char_t)defaultChar;
- (NSData *)defaultLineOfWidth:(int)width;

// Converts a range relative to the start of a row into a grid run. If row is negative, a smaller-
// than-range.length (but valid!) grid run will be returned.
- (VT100GridRun)gridRunFromRange:(NSRange)range relativeToRow:(int)row;

// Returns temp storage for one line. While this is mutable, it's trivial because it's used only temporarily as a convenience to the caller.
- (screen_char_t *)resultLine;
- (NSMutableData *)resultLineData;

// Returns a human-readable string with the screen contents and dirty lines interspersed.
- (NSString *)debugString;

// Returns a string for the character at |coord|.
- (NSString *)stringForCharacterAt:(VT100GridCoord)coord;
- (NSString *)stringOrKittyPlaceholderStringForCharacterAt:(VT100GridCoord)coord;
- (VT100GridCoord)successorOf:(VT100GridCoord)coord;
- (screen_char_t)characterAt:(VT100GridCoord)coord;

// Converts a run into one or more VT100GridRect NSValues.
- (NSArray *)rectsForRun:(VT100GridRun)run;

// Returns a rect describing the current scroll region. Takes useScrollRegionCols into account.
- (VT100GridRect)scrollRegionRect;

// Returns the timestamp of a given line.
- (NSTimeInterval)timestampForLine:(int)y;

- (NSString *)compactLineDump;
- (NSString *)compactLineDumpWithTimestamps;
- (NSString *)compactLineDumpWithContinuationMarks;
- (NSString *)kittyPlaceholderDump;
- (NSString *)compactDirtyDump;

// Returns the coordinate of the cell before this one. It respects scroll regions and double-width
// characters.
// Returns (-1,-1) if there is no previous cell.
- (VT100GridCoord)coordinateBefore:(VT100GridCoord)coord movedBackOverDoubleWidth:(BOOL *)dwc;

// Saves restorable state. Goes with initWithDictionary:delegate:
- (void)encode:(id<iTermEncoderAdapter>)encoder;

// Returns an array of NSData for lines in order (corresponding with lines on screen).
- (NSArray *)orderedLines;

- (void)enumerateCellsInRect:(VT100GridRect)rect
                       block:(void (^)(VT100GridCoord, screen_char_t, iTermExternalAttribute *, BOOL *))block;

// Append the first numLines to the given line buffer. Returns the number of lines appended.
- (int)appendLines:(int)numLines
      toLineBuffer:(LineBuffer *)lineBuffer
makeCursorLineSoft:(BOOL)makeCursorLineSoft;

// Defaults makeCursorLineSoft=NO
- (int)appendLines:(int)numLines
      toLineBuffer:(LineBuffer *)lineBuffer;

// After appending lines that you know for certain have no DWCs, call this. Once we can prove the
// whole screen is DWC-free then the fast path for ASCII text becomes available.
- (void)didAppendDWCFreeLines:(int)count;

// Something happened that either invalidates the DWC-free count (such as the cursor moving up,
// appending non-ascii text, etc)
- (void)resetDWCFreeCount;

// This is the sole mutation method. We need it to track which lines need to be redrawn and to reduce
// the cost of syncing.
- (void)markAllCharsDirty:(BOOL)dirty updateTimestamps:(BOOL)updateTimestamps;

// How many used cells exist in the range of lines?
- (NSInteger)numberOfCellsUsedInRange:(VT100GridRange)range;

- (BOOL)lineIsEmpty:(int)n;
- (BOOL)anyLineDirtyInRange:(NSRange)range;

@property (nonatomic, readonly) BOOL mayContainRTL;
- (BOOL)mayContainRTLInRange:(NSRange)range;
- (iTermBidiDisplayInfo *)bidiInfoForLine:(int)line;
@end

@interface VT100Grid : NSObject<VT100GridReading> {
@public
    // A gross little optimization
    screen_char_t _defaultChar;
}

// Changing the size erases grid contents.
@property(nonatomic, readwrite) VT100GridSize size;
@property(nonatomic, readwrite) int cursorX;
@property(nonatomic, readwrite) int cursorY;
@property(nonatomic, readwrite) VT100GridCoord cursor;
@property(nonatomic, readonly) BOOL haveScrollRegion;  // is there a left-right or top-bottom margin?
@property(nonatomic, readonly) BOOL haveRowScrollRegion;  // is there a top-bottom margin?
@property(nonatomic, readonly) BOOL haveColumnScrollRegion;  // is there a left-right margin?
@property(nonatomic, readwrite) VT100GridRange scrollRegionRows;
@property(nonatomic, readwrite) VT100GridRange scrollRegionCols;
@property(nonatomic, readwrite) BOOL useScrollRegionCols;
@property(nonatomic, readwrite, getter=isAllDirty) BOOL allDirty;
@property(nonatomic, readonly) int leftMargin;
@property(nonatomic, readonly) int rightMargin;
@property(nonatomic, readonly) int topMargin;
@property(nonatomic, readonly) int bottomMargin;
@property(nonatomic, readwrite) screen_char_t savedDefaultChar;
@property(nonatomic, readwrite) screen_char_t defaultChar;
@property(nonatomic, weak, readwrite) id<VT100GridDelegate> delegate;
@property(nonatomic, readwrite) VT100GridCoord preferredCursorPosition;
// Size of the grid if the cursor is outside the scroll region. Otherwise, size of the scroll region.
@property(nonatomic, readonly) VT100GridSize sizeRespectingRegionConditionally;

// Did the whole screen scroll up? Won't be reflected in dirty bits.
@property(nonatomic, assign) BOOL haveScrolled;

// The external attribute cells filled with `c` need so their dual-mode colors
// resolve. Nil unless `c` has ColorModeExternal colors equal to defaultChar's,
// so the normal case costs only a color-mode check.
- (iTermExternalAttribute *)externalAttributeForFillChar:(const screen_char_t *)c;

// Serialized state, but excludes screen contents.
// DEPRECATED - use encode: instead.
@property(nonatomic, readonly) NSDictionary *dictionaryValue;
@property(nonatomic, readonly) NSArray<VT100LineInfo *> *metadataArray;
// Time of last update. Used for setting timestamps.
@property(nonatomic) NSTimeInterval currentDate;
@property(nonatomic) BOOL hasChanged;
@property(nonatomic, readonly) BOOL canTakeFastPath;

+ (VT100GridSize)sizeInStateDictionary:(NSDictionary *)dict;

- (instancetype)initWithSize:(VT100GridSize)size delegate:(id<VT100GridDelegate>)delegate;
- (instancetype)initWithDictionary:(NSDictionary *)dictionary
                          delegate:(id<VT100GridDelegate>)delegate;

- (VT100Grid *)copy;

- (screen_char_t *)screenCharsAtLineNumber:(int)lineNumber;

// When you call this you promise not to put double-width characters in the line.
- (screen_char_t *)dwcFreeScreenCharsAtLineNumber:(int)lineNumber;
- (iTermMetadata)metadataAtLineNumber:(int)lineNumber;

// Returns YES if the line at the cursor has a double-width attribute (DECDWL/DECDHL).
- (BOOL)currentLineIsDoubleWidth;

// Returns YES if the line has a double-width attribute (DECDWL/DECDHL).
- (BOOL)lineIsDoubleWidth:(int)lineNumber;

// Set both x and y coord of cursor at once. Cursor positions are clamped to legal values. The cursor
// may extend into the right edge (cursorX == size.width is allowed). Setting the cursor or its x
// coordinate clears wrapPendingAtMargin. Setting only the y coordinate cancels a wrap pending at a
// margin, leaving the cursor on the margin's column.
- (void)setCursor:(VT100GridCoord)coord;

// If a wrap is pending, moves the cursor back onto the column holding the last character printed
// (pendingWrapAwareCursorX) so that nothing is pending. Otherwise does nothing.
- (void)cancelPendingWrap;

// Makes a wrap pending as though a character had just been printed at the cursor, if the cursor
// is on the last column or on the right margin inside the margins. Otherwise does nothing. Used to
// restore the pending wrap that a cursor information report (DECCIR) described.
- (void)makeWrapPendingAtCursor;
- (void)setCursorWithoutInvalidatingDWCFreeLineCount:(VT100GridCoord)coord;

// Mark a specific character dirty. If updateTimestamp is set, then the line's last-modified time is
// set to the current time.
- (void)markCharDirty:(BOOL)dirty at:(VT100GridCoord)coord updateTimestamp:(BOOL)updateTimestamp;
// Marks a cell dirty for redraw without bumping the content generation. Use for a
// change that affects rendering but not serialized content (e.g. cursor shape).
- (void)markCharDirtyForRedrawAt:(VT100GridCoord)coord;

// Mark chars dirty in a rectangle, inclusive of endpoints.
- (void)markCharsDirty:(BOOL)dirty inRectFrom:(VT100GridCoord)from to:(VT100GridCoord)to;

// Advances the cursor down one line and scrolls the screen, or part of the screen, if necessary.
// Returns the number of lines dropped from lineBuffer. lineBuffer may be nil. If a scroll region is
// present, the lineBuffer is only added to if useScrollbackWithRegion is set. willScroll is called
// if the region will need to scroll up by one line.
- (int)moveCursorDownOneLineScrollingIntoLineBuffer:(LineBuffer *)lineBuffer
                                unlimitedScrollback:(BOOL)unlimitedScrollback
                            useScrollbackWithRegion:(BOOL)useScrollbackWithRegion
                                         willScroll:(void (^)(void))willScroll
                                   sentToLineBuffer:(out BOOL *)sentToLineBuffer;

- (void)mutateCellsInRect:(VT100GridRect)rect
                    block:(void (^NS_NOESCAPE)(VT100GridCoord, screen_char_t *, iTermExternalAttribute **, BOOL *))block;

// Move cursor to the left by n steps. Does not wrap around when it hits the left margin.
// If it starts left of the scroll region, clamp it to the left. If it starts right of the scroll
// region, don't move it.  TODO: This is probably wrong w/r/t scroll region logic.
- (void)moveCursorLeft:(int)n;

// Move cursor to the right by n steps. Does not wrap around when it hits the right margin. The
// cursor is not permitted to extend into the width'th column, which setCursorX: allows.
// It has a similar same logic oddity as moveCursorLeft:, but slightly different (if the cursor's
// moved position is inside the scroll region, then it can change).
- (void)moveCursorRight:(int)n;

// Move cursor up by n steps. If there is a scroll region, it won't go past the top.
// Also clamps the cursor's x position to be valid.
- (void)moveCursorUp:(int)n;

// Move cursor down by n steps. If there is a scroll region, it won't go past the bottom.
// Also clamps the cursor's x position to be valid.
- (void)moveCursorDown:(int)n;

// Move cursor up one line.
// Scroll the screen or a region of the screen up by one line. If lineBuffer is set, a line scrolled
// off the top will be moved into the line buffer. If a scroll region is present, the lineBuffer is
// only added to if useScrollbackWithRegion is set.

// When scrolling vertically within a region, the |softBreak| flag is used.
// If |softBreak| is YES then the soft line break on the top line (when scrolling down) or bottom
// line (when scrolling up) is preserved. Otherwise it is made hard.
- (int)scrollUpIntoLineBuffer:(LineBuffer *)lineBuffer
          unlimitedScrollback:(BOOL)unlimitedScrollback
      useScrollbackWithRegion:(BOOL)useScrollbackWithRegion
                    softBreak:(BOOL)softBreak
             sentToLineBuffer:(out BOOL *)sentToLineBuffer;

// Scroll the whole screen into the line buffer by one line. Returns the number of lines dropped.
// Scroll regions are ignored.
- (int)scrollWholeScreenUpIntoLineBuffer:(LineBuffer *)lineBuffer
                     unlimitedScrollback:(BOOL)unlimitedScrollback;
- (void)fastPathScrollLinesAtAndAboveCursorIntoLineBuffer:(LineBuffer *)lineBuffer;

// Scroll the scroll region down by one line.
- (void)scrollDown;
- (void)moveContentLeft:(int)n;
- (void)moveContentRight:(int)n;

// Clear scroll region, clear screen, move cursor and saved cursor to origin, leaving only the last
// non-empty line at the top of the screen. Some lines may be left behind by giving a positive value
// for |leave|.
- (int)resetWithLineBuffer:(LineBuffer *)lineBuffer
       unlimitedScrollback:(BOOL)unlimitedScrollback
        preserveCursorLine:(BOOL)preserveCursorLine
     additionalLinesToSave:(int)additionalLinesToSave;

// Move the grid contents up, leaving only the whole wrapped line the cursor is on at the top.
- (void)moveWrappedCursorLineToTopOfGrid;

// Set chars in a rectangle, inclusive of from and to. It will clean up orphaned DWCs.
- (void)setCharsFrom:(VT100GridCoord)from to:(VT100GridCoord)to toChar:(screen_char_t)c externalAttributes:(iTermExternalAttribute *)attribute;

// Same as above, but for runs.
- (void)setCharsInRun:(VT100GridRun)run toChar:(unichar)c externalAttributes:(iTermExternalAttribute *)ea;

// Copy everything from another grid if needed. Returns whether this grid's
// lines may have changed: a line was dirty, the size changed, or the content
// changed since the previous copy.
- (BOOL)copyDirtyFromGrid:(VT100Grid *)otherGrid didScroll:(BOOL)didScroll;

// Codes of the inline images with a cell on screen. Only lines whose mayContainImage is set are
// examined.
- (NSIndexSet *)imageCodesOnScreen;

// Sets each line's mayContainImage from its contents, for use after writing lines directly.
- (void)updateMayContainImageOnAllLines;

// Sets one line's mayContainImage, for a caller that knows what it wrote there.
- (void)setMayContainImage:(BOOL)mayContainImage onLine:(int)lineNumber;

// Per-line RTL state, for writes that edit a line without going through
// appendCharsAtCursor (a combining mark merged into its predecessor) and for the
// bidi analysis pass. These change metadata or cells only; the first and last
// return whether anything changed so the caller can mark the line changed.
//
// Flags the line as containing right-to-left text written under `bidiDirection`.
- (BOOL)setRTLFoundInLine:(int)line bidiDirection:(iTermBidiDirection)bidiDirection;
// Makes the line look like it never held right-to-left text: clears the flag,
// the direction and every cell's RTL status, and marks the line changed.
- (void)clearRTLStateInLine:(int)line;
// Resets every cell's RTL status to unknown. Used when a line's bidi info is
// dropped, since the status is only meaningful alongside a reorder table.
- (BOOL)resetRTLStatusInLine:(int)line;

// Append a string starting from the cursor's current position.
// Returns number of scrollback lines dropped from lineBuffer.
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
             bidiDirection:(iTermBidiDirection)bidiDirection  // SCP direction to record when rtlUpdate is Found
                   dwcFree:(BOOL)dwcFree;

// Delete some number of chars starting at a given location, moving chars to the right of them back.
- (void)deleteChars:(int)num
         startingAt:(VT100GridCoord)startCoord;

// Scroll a rectangular area of the screen down (positive direction) or up (negative direction).
// Clears the left-over region.
// If |softBreak| is YES then the soft line break on the top line (when scrolling down) or bottom
// line (when scrolling up) is preserved. Otherwise it is made hard.
- (void)scrollRect:(VT100GridRect)rect downBy:(int)direction softBreak:(BOOL)softBreak;

// Load contents from a DVR frame.
- (void)setContentsFromDVRFrame:(const screen_char_t*)s
                  metadataArray:(iTermMetadata *)sourceMetadataArray
                           info:(DVRFrameInfo)info;

- (void)setCharactersInLine:(int)line
                         to:(const screen_char_t *)chars
                     length:(int)length;

// Scroll backwards, pulling content from history back in to the grid. The lowest lines of the grid
// will be lost.
- (int)scrollWholeScreenDownByLines:(int)count poppingFromLineBuffer:(LineBuffer *)lineBuffer;

// Returns a grid-owned empty line.
- (NSMutableData *)defaultLineOfWidth:(int)width;

// Set background/foreground colors in a range. Pass NO for applyFg or applyBg
// to leave that color unchanged.
- (void)setBackgroundColor:(screen_char_t)bg
                   applyBg:(BOOL)applyBg
           foregroundColor:(screen_char_t)fg
                   applyFg:(BOOL)applyFg
                inRectFrom:(VT100GridCoord)from
                        to:(VT100GridCoord)to;
- (void)setSGR:(CSIParam)csi
    inRectFrom:(VT100GridCoord)from
            to:(VT100GridCoord)to;

// Set URLCode in a range.
- (void)setURL:(iTermURL *)url
    inRectFrom:(VT100GridCoord)from
            to:(VT100GridCoord)to;

- (void)setBlockIDList:(NSString *)blockIDList onLine:(int)line;

// Pop lines out of the line buffer and on to the screen. Up to maxLines will be restored. Before
// popping, lines to be modified will first be filled with defaultChar.
// Returns whether the cursor position was set.
- (BOOL)restoreScreenFromLineBuffer:(LineBuffer *)lineBuffer
                    withDefaultChar:(screen_char_t)defaultChar
                  maxLinesToRestore:(int)maxLines;

// Ensure the cursor and savedCursor positions are valid.
- (void)clampCursorPositionToValid;

// Returns temp storage for one line.
- (screen_char_t *)resultLine;
- (NSMutableData *)resultLineData;

// Reset scroll regions to whole screen. NOTE: It does not reset useScrollRegionCols.
- (void)resetScrollRegions;

// If a DWC is present at (offset, lineNumber), then both its cells are erased. They're replaced
// with c (normally -defaultChar). If there's a DWC_SKIP + EOL_DWC on the preceding line
// when offset==0 then those are converted to a null and EOL_HARD. Returns true if a DWC was erased.
- (BOOL)erasePossibleDoubleWidthCharInLineNumber:(int)lineNumber
                                startingAtOffset:(int)offset
                                        withChar:(screen_char_t)c;

// Moves the cursor to the left margin (either 0 or scrollRegionCols.location, depending on
// useScrollRegionCols).
- (void)moveCursorToLeftMargin;

- (void)setContinuationMarkOnLine:(int)line to:(unichar)code ;

// TODO: write a test for this
- (void)insertChar:(screen_char_t)c externalAttributes:(iTermExternalAttribute *)attrs at:(VT100GridCoord)pos times:(int)num;

// Restore saved state excluding screen contents.
// DEPRECATED - use initWithDictionary:delegate: instead.
- (void)setStateFromDictionary:(NSDictionary *)dict;

// Reset timestamps to the uninitialized state.
- (void)resetTimestamps;

// If there is a preferred cursor position that is legal, restore it.
- (void)restorePreferredCursorPositionIfPossible;
// A grid made from a saved state keeps that state's scroll region until this
// is called, after the restored session has been fit to its window. If the
// grid is back at the saved size and nothing has set a scroll region since,
// the saved one is put back (resizing in between had reset it).
- (void)restoreSavedScrollRegionIfPossible;
// Forget the saved scroll region, for a restored session whose program is gone.
- (void)discardSavedScrollRegion;

- (void)mutateCharactersInRange:(VT100GridCoordRange)range
                        dwcFree:(BOOL)dwcFree
                          block:(void (^)(screen_char_t *sct,
                                          iTermExternalAttribute **eaOut,
                                          VT100GridCoord coord,
                                          BOOL *stop))block;

- (void)enumerateParagraphs:(void (^)(int startLine, NSArray<MutableScreenCharArray *> *scas))closure;
- (void)performBlockWithoutScrollRegions:(void (^NS_NOESCAPE)(void))block;

// Returns YES if it must be recomputed for all lines. Returns NO if you can look only at dirty lines.
- (BOOL)eraseBidiInfoInDirtyLines;
- (void)setBidiInfo:(iTermBidiDisplayInfo *)bidiInfo forLine:(int)line;
- (void)resetBidiDirty;

#pragma mark - Testing use only

- (VT100LineInfo *)lineInfoAtLineNumber:(int)lineNumber;

@end
