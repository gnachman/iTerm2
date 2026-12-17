//
//  VT100ScreenMutableState+Resizing.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/10/22.
//

#import "VT100ScreenMutableState+Resizing.h"
#import "VT100ScreenMutableState+Private.h"
#import "VT100ScreenState+Private.h"
#import "VT100ScreenState+RCDataSource.h"
#import "VT100ScreenMutableState+RCDataSource.h"

#import "DebugLogging.h"
#import "NSArray+iTerm.h"
#import "PTYAnnotation.h"
#import "VT100RemoteHost.h"
#import "VT100ScreenDelegate.h"
#import "VT100WorkingDirectory.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermGCD.h"
#import "iTermImageMark.h"
#import "iTermSelection.h"


@implementation VT100ScreenMutableState (Resizing)

- (void)setSize:(VT100GridSize)proposedSize
   visibleLines:(VT100GridRange)previouslyVisibleLineRange
      selection:(iTermSelection *)selection
        hasView:(BOOL)hasView
       delegate:(id<VT100ScreenDelegate>)delegate {
    const VT100GridSize newSize = [self safeSizeForSize:proposedSize];
    if (![self shouldSetSizeTo:newSize]) {
        return;
    }
    [self.linebuffer beginResizing];
    const VT100GridSize oldSize = self.currentGrid.size;
    [self performBlockAddingImageCodesOnlyInLastLinesOfHistory:^int{
        [self reallySetSize:newSize
               visibleLines:previouslyVisibleLineRange
                  selection:selection
                   delegate:delegate
                    hasView:hasView];
        // Only lines that were on screen can have entered history. Rewrapped to the new width, the
        // old screen fills at most this many lines at the end of history. A wide character never
        // straddles two rows, so a row of them may use only newWidth - 1 cells.
        const int cellsPerRow = MAX(1, newSize.width - 1);
        const int rowsPerOldRow = (oldSize.width + cellsPerRow - 1) / cellsPerRow;
        return oldSize.height * MAX(1, rowsPerOldRow);
    }];
    [self.linebuffer endResizing];

    if (gDebugLogging) {
        DLog(@"Notes after resizing to width=%@", @(self.width));
        for (id<IntervalTreeObject> object in self.intervalTree.allObjects) {
            if (![object isKindOfClass:[PTYAnnotation class]]) {
                continue;
            }
            DLog(@"Note has coord range %@", VT100GridCoordRangeDescription([self coordRangeForInterval:object.entry.interval]));
        }
        DLog(@"------------ end -----------");
    }
}

- (void)restoreInitialSizeWithDelegate:(id<VT100ScreenDelegate>)delegate {
    if (self.initialSize.width > 0 && self.initialSize.height > 0) {
        [self setSize:self.initialSize delegate:delegate];
        self.initialSize = VT100GridSizeMake(-1, -1);
    }
}

- (void)restorePreferredCursorPositionIfPossible {
    [self.primaryGrid restoreSavedScrollRegionIfPossible];
    [self.altGrid restoreSavedScrollRegionIfPossible];
    VT100Grid *grid = self.currentGrid;
    const VT100GridCoord preferred = grid.preferredCursorPosition;
    const long long restoredCursorAbsLine = self.restoredCursorAbsLine;
    self.restoredCursorAbsLine = -1;
    if (grid == self.primaryGrid &&
        restoredCursorAbsLine >= 0 &&
        restoredCursorAbsLine == [self absLineOfCursor] &&
        grid.size.height <= self.restoredGridHeight &&
        preferred.x >= 0 &&
        preferred.y >= 0 &&
        preferred.x <= grid.size.width &&
        preferred.y < grid.size.height) {
        // A restored session is created at the wrong size and then fit to its window. That
        // resize round trip can pull lines from history onto the screen, e.g., when the blank
        // rows below a cleared screen are trimmed on a shrink. The content keeps its absolute
        // line numbers but it and the cursor end up lower on the screen. Scroll back up by the
        // same amount so the content returns to the rows it had when the state was saved;
        // moving only the cursor would point it at whatever history slid into its old row.
        // If the cursor's absolute line changed (output arrived or lines were rewrapped), the
        // difference is not a slide, so leave the content alone. A window that ends up taller
        // than the saved grid fills its extra rows with history like any grow, so leave that
        // alone too.
        // Measure the slide relative to where the cursor was right after restoring, since the
        // restoration banner can leave it off its preferred row.
        const int linesToScroll = (grid.cursor.y - preferred.y) - self.restoredCursorOffsetFromPreferred;
        DLog(@"Cursor at %@, preferred position %@. Scroll %d lines into history.",
             VT100GridCoordDescription(grid.cursor), VT100GridCoordDescription(preferred), MAX(0, linesToScroll));
        for (int i = 0; i < linesToScroll; i++) {
            [self incrementOverflowBy:[grid scrollWholeScreenUpIntoLineBuffer:self.linebuffer
                                                          unlimitedScrollback:self.unlimitedScrollback]];
        }
    }
    [grid restorePreferredCursorPositionIfPossible];
}

- (void)setSize:(VT100GridSize)size delegate:(id<VT100ScreenDelegate>)delegate {
    [self setSize:size
     visibleLines:[delegate screenRangeOfVisibleLines]
        selection:[delegate screenSelection]
          hasView:[delegate screenHasView]
         delegate:delegate];
}

- (void)destructivelySetScreenWidth:(int)width height:(int)height {
    self.primaryGrid.size = VT100GridSizeMake(width, height);
    self.altGrid.size = VT100GridSizeMake(width, height);
    self.primaryGrid.cursor = VT100GridCoordMake(0, 0);
    self.altGrid.cursor = VT100GridCoordMake(0, 0);
    [self.primaryGrid resetScrollRegions];
    [self.altGrid resetScrollRegions];
    [self.terminal resetSavedCursorPositions];

    self.scrollbackOverflow = 0;
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenRemoveSelection];
    }
                   name:@"destructively set screen width"];

    [self.primaryGrid markAllCharsDirty:YES updateTimestamps:NO];
    [self.altGrid markAllCharsDirty:YES updateTimestamps:NO];
}

#pragma mark - Private

- (VT100GridSize)safeSizeForSize:(VT100GridSize)proposedSize {
    VT100GridSize size;
    size.width = MAX(proposedSize.width, 1);
    size.height = MAX(proposedSize.height, 1);
    return size;
}

- (BOOL)shouldSetSizeTo:(VT100GridSize)size {
    [self.temporaryDoubleBuffer reset];

    RLog(@"Resize session to %@", VT100GridSizeDescription(size));
    DLog(@"Before:\n%@", [self.currentGrid compactLineDumpWithContinuationMarks]);
    DLog(@"Cursor at %d,%d", self.currentGrid.cursorX, self.currentGrid.cursorY);
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
    }
    self.lastCommandMark = nil;

    if (self.currentGrid.size.width == 0 ||
        self.currentGrid.size.height == 0 ||
        (size.width == self.currentGrid.size.width &&
         size.height == self.currentGrid.size.height)) {
        return NO;
    }
    return YES;
}

- (void)sanityCheckIntervalsFrom:(VT100GridSize)oldSize note:(NSString *)note {
#if BETA
    for (id<IntervalTreeObject> obj in [self.intervalTree allObjects]) {
        IntervalTreeEntry *entry = obj.entry;
        Interval *interval = entry.interval;
        ITBetaAssert(interval.limit >= 0, @"Bogus interval %@ after resizing from %@ to %@. Note: %@",
                     interval, VT100GridSizeDescription(oldSize), VT100GridSizeDescription(self.currentGrid.size),
                     note);
    }
#endif
}

- (void)willSetSizeWithSelection:(iTermSelection *)selection {
    if (selection.live) {
        [selection endLiveSelection];
    }
    [selection removeWindowsWithWidth:self.width];
}

// This assumes the window's height is going to change to newHeight but self.currentGrid.size.height
// is still the "old" height. Returns the number of lines appended.
- (int)appendScreen:(VT100Grid *)grid
       toScrollback:(LineBuffer *)lineBufferToUse
     withUsedHeight:(int)usedHeight
          newHeight:(int)newHeight {
    int n;
    if (grid.size.height - newHeight >= usedHeight) {
        // Height is decreasing but pushing HEIGHT lines into the buffer would scroll all the used
        // lines off the top, leaving the cursor floating without any text. Keep all used lines that
        // fit onscreen.
        n = MAX(usedHeight, newHeight);
    } else {
        if (newHeight < grid.size.height) {
            // Screen is shrinking.
            // If possible, keep the last used line a fixed distance from the top of
            // the screen. If not, at least save all the used lines.
            n = usedHeight;
        } else {
            // Screen is not shrinking in height. New content may be brought in on top.
            n = grid.size.height;
        }
    }
    [grid appendLines:n toLineBuffer:lineBufferToUse];

    return n;
}

// It's kind of wrong to use VT100GridRun here, but I think it's harmless enough.
- (VT100GridRun)runByTrimmingNullsFromRun:(VT100GridRun)run {
    VT100GridRun result = run;
    int x = result.origin.x;
    int y = result.origin.y;
    ITBetaAssert(y >= 0, @"Negative y to runByTrimmingNullsFromRun");
    const screen_char_t *line = [self getLineAtIndex:y];
    int numberOfLines = self.numberOfLines;
    int width = self.width;
    if (x > 0) {
        while (result.length > 0 && line[x].code == 0 && y < numberOfLines) {
            x++;
            result.length--;
            if (x == width) {
                x = 0;
                y++;
                if (y == numberOfLines) {
                    // Run is all nulls
                    result.length = 0;
                    return result;
                }
                break;
            }
        }
    }
    result.origin = VT100GridCoordMake(x, y);

    VT100GridCoord end = VT100GridRunMax(run, width);
    x = end.x;
    y = end.y;
    ITBetaAssert(y >= 0, @"Negative y to from max of run %@", VT100GridRunDescription(run));
    line = [self getLineAtIndex:y];
    if (x < width - 1) {
        while (result.length > 0 && line[x].code == 0 && y < numberOfLines) {
            if (x <= 0) {
                break;
            }
            x--;
            result.length--;
        }
    }
    return result;
}

// Whether any cell in `range` (whose end is exclusive) holds a non-null character. A
// selection of nothing but nulls has no content to preserve across a resize, and since
// commit 5e401d357 runByTrimmingNullsFromRun: only trims within the run's first and last
// lines, so such a selection would otherwise survive as a degenerate sub-selection.
//
// Lines are addressed with getLineAtIndex:, which is only accurate for rows that are in the
// line buffer when this runs. The main-screen caller runs after the primary grid has been
// appended to the line buffer. When the height does not shrink the whole grid is appended
// and every row is read correctly. When the height shrinks only some rows are appended, and
// a row past them is served from the top of the grid instead, so this can wrongly return
// YES for an all-null range down there. That is harmless today only because
// convertRange:toWidth:to:inLineBuffer:tolerateEmpty: cannot convert a range past the
// appended rows and the selection is dropped anyway. Do not rely on this for rows that may
// not have been appended; filter before appending the grid if that is ever needed.
- (BOOL)coordRangeContainsNonNullCharacter:(VT100GridCoordRange)range {
    const int width = self.width;
    const int numberOfLines = self.numberOfLines;
    VT100GridCoord end = range.end;
    // Make the end inclusive.
    end.x--;
    if (end.x < 0) {
        end.x = width - 1;
        end.y--;
    }
    for (int y = MAX(0, range.start.y); y <= end.y && y < numberOfLines; y++) {
        const screen_char_t *line = [self getLineAtIndex:y];
        const int firstX = (y == range.start.y) ? MAX(0, range.start.x) : 0;
        const int lastX = (y == end.y) ? MIN(end.x, width - 1) : width - 1;
        for (int x = firstX; x <= lastX; x++) {
            if (line[x].code != 0) {
                return YES;
            }
        }
    }
    return NO;
}

static BOOL XYIsBeforeXY(int px1, int py1, int px2, int py2) {
    if (py1 == py2) {
        return px1 < px2;
    } else if (py1 < py2) {
        return YES;
    } else {
        return NO;
    }
}

static void SwapInt(int *a, int *b) {
    int temp = *a;
    *a = *b;
    *b = temp;
}

- (BOOL)trimSelectionFromStart:(VT100GridCoord)start
                           end:(VT100GridCoord)end
                      toStartX:(VT100GridCoord *)startPtr
                        toEndX:(VT100GridCoord *)endPtr {
    if (start.x < 0 || end.x < 0 ||
        start.y < 0 || end.y < 0) {
        *startPtr = start;
        *endPtr = end;
        return YES;
    }

    if (!XYIsBeforeXY(start.x, start.y, end.x, end.y)) {
        SwapInt(&start.x, &end.x);
        SwapInt(&start.y, &end.y);
    }

    // Advance start position until it hits a non-null or equals the end position.
    int startX = start.x;
    int startY = start.y;
    if (startX == self.currentGrid.size.width) {
        startX = 0;
        startY++;
    }

    int endX = end.x;
    int endY = end.y;
    if (endX == self.currentGrid.size.width) {
        endX = 0;
        endY++;
    }

    VT100GridRun run = VT100GridRunFromCoords(VT100GridCoordMake(startX, startY),
                                              VT100GridCoordMake(endX, endY),
                                              self.currentGrid.size.width);
    if (run.length <= 0) {
        RLog(@"Run has length %@ given start and end of %@ and %@", @(run.length), VT100GridCoordDescription(start),
             VT100GridCoordDescription(end));
        return NO;
    }
    run = [self runByTrimmingNullsFromRun:run];
    if (run.length == 0) {
        RLog(@"After trimming, run has length 0 given start and end of %@ and %@", VT100GridCoordDescription(start),
             VT100GridCoordDescription(end));
        return NO;
    }
    VT100GridCoord max = VT100GridRunMax(run, self.currentGrid.size.width);

    *startPtr = run.origin;
    *endPtr = max;
    return YES;
}

- (LineBufferPositionRange *)positionRangeForCoordRange:(VT100GridCoordRange)range
                                           inLineBuffer:(LineBuffer *)lineBuffer
                                          tolerateEmpty:(BOOL)tolerateEmpty {
    VLog(@"positionRangeForCoordRange:%@ tolerateEmpty:%@", VT100GridCoordRangeDescription(range), @(tolerateEmpty));
    assert(range.end.y >= 0);
    assert(range.start.y >= 0);

    LineBufferPositionRange *positionRange = [[LineBufferPositionRange alloc] init];

    BOOL endExtends = NO;
    // Use the predecessor of endx,endy so it will have a legal position in the line buffer.
    if (range.end.x == self.width) {
        VLog(@"positionRangeForCoordRange: x=width");
        // Get the line data and continuation mark. We use wrappedLineAtIndex for lines in the
        // scrollback buffer to avoid the showBlockBoundaries debug feature which would corrupt
        // the data by filling it with 'X' characters. For lines on the grid, we access directly.
        const int numLinesInLineBuffer = [lineBuffer numLinesWithWidth:self.width];
        const screen_char_t *line;
        int continuationCode;
        int lineLength = 0;  // Length of actual content on the line
        if (range.end.y < numLinesInLineBuffer) {
            // Line is in scrollback buffer - use wrappedLineAtIndex to get raw data
            screen_char_t continuation;
            ScreenCharArray *sca = [lineBuffer wrappedLineAtIndex:range.end.y
                                                            width:self.width
                                                     continuation:&continuation];
            line = sca.line;
            lineLength = sca.length;
            continuationCode = continuation.code;
        } else {
            // Line is on the visible grid
            line = [self.currentGrid immutableScreenCharsAtLineNumber:(range.end.y - numLinesInLineBuffer)];
            lineLength = [self.currentGrid lengthOfLineNumber:(range.end.y - numLinesInLineBuffer)];
            continuationCode = line[self.width].code;
        }
        // Check if the selection extends to the end of a line that has a hard newline.
        // For this to be true, either the line is shorter than the width (so range.end.x - 1 is
        // past the content), OR the last character of the line content is a null.
        const BOOL endsWithNull = (lineLength < range.end.x) || (line[range.end.x - 1].code == 0);
        if (endsWithNull && continuationCode == EOL_HARD) {
            VLog(@"positionRangeForCoordRange: has hard newline, set endExtends=YES");
            // The selection goes all the way to the end of the line and there is a null at the
            // end of the line, so it extends to the end of the line. The linebuffer can't recover
            // this from its position because the trailing null in the line wouldn't be in the
            // linebuffer.
            endExtends = YES;
        }
    }

    range.end.x--;
    if (range.end.x < 0) {
        VLog(@"positionRangeForCoordRange: x < 0");
        range.end.y--;
        range.end.x = self.width - 1;
        if (range.end.y < 0) {
            VLog(@"positionRangeForCoordRange: Can't move back");
            return nil;
        }
    }

    if (range.start.x < 0 || range.start.y < 0 ||
        range.end.x < 0 || range.end.y < 0) {
        VLog(@"positionRangeForCoordRange: off screen");
        return nil;
    }

    VT100GridCoord trimmedStart;
    VT100GridCoord trimmedEnd;
    BOOL ok = [self trimSelectionFromStart:VT100GridCoordMake(range.start.x, range.start.y)
                                       end:VT100GridCoordMake(range.end.x, range.end.y)
                                  toStartX:&trimmedStart
                                    toEndX:&trimmedEnd];
    VLog(@"positionRangeForCoordRange: Trimming %@ gives %@ - %@", VT100GridCoordRangeDescription(range), VT100GridCoordDescription(trimmedStart), VT100GridCoordDescription(trimmedEnd));

    if (!ok) {
        if (tolerateEmpty) {
            VLog(@"positionRangeForCoordRange: failed to trim, return empty");
            trimmedStart = trimmedEnd = range.start;
        } else {
            VLog(@"positionRangeForCoordRange: failed to trim, return nil");
            return nil;
        }
    }
    if (VT100GridCoordOrder(trimmedStart, trimmedEnd) == NSOrderedDescending) {
        VLog(@"positionRangeForCoordRange: Start after end");
        if (tolerateEmpty) {
            VLog(@"positionRangeForCoordRange: Return empty");
            trimmedStart = trimmedEnd = range.start;
        } else {
            VLog(@"positionRangeForCoordRange: Return nil");
            return nil;
        }
    }

    VLog(@"positionRangeForCoordRange: Get position for start of range %@", VT100GridCoordDescription(trimmedStart));
    positionRange.start = [lineBuffer positionForCoordinate:trimmedStart
                                                      width:self.currentGrid.size.width
                                                     offset:0];
    VLog(@"positionRangeForCoordRange: Start of range %@ is at %@", VT100GridCoordDescription(trimmedStart), positionRange.start);

    VLog(@"positionRangeForCoordRange: Get position for end of range %@", VT100GridCoordDescription(trimmedEnd));
    positionRange.end = [lineBuffer positionForCoordinate:trimmedEnd
                                                    width:self.currentGrid.size.width
                                                   offset:0];
    positionRange.end.extendsToEndOfLine = endExtends;
    VLog(@"positionRangeForCoordRange: End of range %@ is at %@", VT100GridCoordDescription(trimmedEnd), positionRange.end);

    if (positionRange.start && positionRange.end) {
        VLog(@"positionRangeForCoordRange: Return position range %@", positionRange);
        return positionRange;
    } else {
        VLog(@"positionRangeForCoordRange: Return nil");
        return nil;
    }
}

- (NSArray *)subSelectionTuplesWithUsedHeight:(int)usedHeight
                                    newHeight:(int)newHeight
                                    selection:(iTermSelection *)selection {
    // In alternate screen mode, get the original positions of the
    // selection. Later this will be used to set the selection positions
    // relative to the end of the updated linebuffer (which could change as
    // lines from the base screen are pushed onto it).
    LineBuffer *lineBufferWithAltScreen = [self.linebuffer copy];
    [self appendScreen:self.currentGrid
          toScrollback:lineBufferWithAltScreen
        withUsedHeight:usedHeight
             newHeight:newHeight];
    NSMutableArray *altScreenSubSelectionTuples = [NSMutableArray array];
    for (iTermSubSelection *sub in selection.allSubSelections) {
        VT100GridAbsCoordRangeTryMakeRelative(sub.absRange.coordRange,
                                              self.cumulativeScrollbackOverflow,
                                              ^(VT100GridCoordRange range) {
            if (![self coordRangeContainsNonNullCharacter:range]) {
                DLog(@"Drop all-null selection on alt screen %@", VT100GridCoordRangeDescription(range));
                return;
            }
            LineBufferPositionRange *positionRange =
            [self positionRangeForCoordRange:range
                                inLineBuffer:lineBufferWithAltScreen
                               tolerateEmpty:NO];
            if (positionRange) {
                [altScreenSubSelectionTuples addObject:@[ positionRange, sub ]];
            } else {
                RLog(@"Failed to get position range for selection on alt screen %@",
                     VT100GridCoordRangeDescription(range));
            }
        });
    }
    return altScreenSubSelectionTuples;
}

- (BOOL)intervalTreeObjectMayBeEmpty:(id<IntervalTreeImmutableObject>)note {
    // These kinds of ranges are allowed to be empty because
    // although they nominally refer to an entire line, sometimes
    // that line is blank such as just before the prompt is
    // printed. See issue 4261.
    return ([note isKindOfClass:[VT100RemoteHost class]] ||
            [note isKindOfClass:[VT100WorkingDirectory class]] ||
            [note isKindOfClass:[iTermImageMark class]] ||
            [note isKindOfClass:[PTYAnnotation class]]);
}

- (NSArray *)intervalTreeObjectsWithUsedHeight:(int)usedHeight
                                     newHeight:(int)newHeight
                                          grid:(VT100Grid *)grid
                                    lineBuffer:(LineBuffer *)realLineBuffer {
    // Add notes that were on the alt grid to altScreenNotes, leaving notes in history alone.
    VT100GridCoordRange screenCoordRange =
    VT100GridCoordRangeMake(0,
                            self.numberOfScrollbackLines,
                            0,
                            self.numberOfScrollbackLines + self.height);
    NSArray *notesAtLeastPartiallyOnScreen =
    [self.intervalTree objectsInInterval:[self intervalForGridCoordRange:screenCoordRange]];

    LineBuffer *appendOnlyLineBuffer = [realLineBuffer copy];
    [self appendScreen:grid
          toScrollback:appendOnlyLineBuffer
        withUsedHeight:usedHeight
             newHeight:newHeight];

    NSMutableArray *triples = [NSMutableArray array];

    for (id<IntervalTreeObject> note in notesAtLeastPartiallyOnScreen) {
        VT100GridCoordRange range = [self coordRangeForInterval:note.entry.interval];
        const BOOL removed = [self.mutableIntervalTree removeObject:note];
        assert(removed);
        LineBufferPositionRange *positionRange =
        [self positionRangeForCoordRange:range
                            inLineBuffer:appendOnlyLineBuffer
                           tolerateEmpty:[self intervalTreeObjectMayBeEmpty:note]];
        if (positionRange) {
            DLog(@"Add note on alt screen at %@ (position %@ to %@) to triples",
                 VT100GridCoordRangeDescription(range),
                 positionRange.start,
                 positionRange.end);
            [triples addObject:@[ note, positionRange.start, positionRange.end ]];
        } else {
            RLog(@"Failed to get position range while in alt screen for note %@ with range %@",
                 note, VT100GridCoordRangeDescription(range));
        }
    }
    return triples;
}

- (LineBuffer *)prepareToResizeInAlternateScreenMode:(NSArray **)altScreenSubSelectionTuplesPtr
                                 intervalTreeObjects:(NSArray **)altScreenNotesPtr
                                        hasSelection:(BOOL)couldHaveSelection
                                           selection:(iTermSelection *)selection
                                          lineBuffer:(LineBuffer *)realLineBuffer
                                          usedHeight:(int)usedHeight
                                             newSize:(VT100GridSize)newSize {
    if (couldHaveSelection) {
        *altScreenSubSelectionTuplesPtr = [self subSelectionTuplesWithUsedHeight:usedHeight
                                                                       newHeight:newSize.height
                                                                       selection:selection];
    }

    LineBuffer *altScreenLineBuffer = [[LineBuffer alloc] init];
    [altScreenLineBuffer beginResizing];
    [self appendScreen:self.altGrid
          toScrollback:altScreenLineBuffer
        withUsedHeight:usedHeight
             newHeight:newSize.height];

    if ([self.mutableIntervalTree count]) {
        *altScreenNotesPtr = [self intervalTreeObjectsWithUsedHeight:usedHeight
                                                           newHeight:newSize.height
                                                                grid:self.altGrid
                                                          lineBuffer:realLineBuffer];
    }

    self.currentGrid = self.primaryGrid;
    // Move savedIntervalTree_ into intervalTree_. This should leave savedIntervalTree_ empty.
    [self swapOnscreenIntervalTreeObjects];
    self.currentGrid = self.altGrid;

    return altScreenLineBuffer;
}

- (BOOL)convertRange:(VT100GridCoordRange)range
             toWidth:(int)newWidth
                  to:(VT100GridCoordRange *)resultPtr
        inLineBuffer:(LineBuffer *)lineBuffer
       tolerateEmpty:(BOOL)tolerateEmpty {
    VLog(@"convertRange:%@ toWidth:%@", VT100GridCoordRangeDescription(range), @(newWidth));
    if (range.start.y < 0 || range.end.y < 0) {
        return NO;
    }

    // Temporarily swap in the passed-in linebuffer so the call below can access lines in the right line buffer.
    LineBuffer *savedLineBuffer = self.linebuffer;
    self.linebuffer = lineBuffer;
    LineBufferPositionRange *selectionRange = [self positionRangeForCoordRange:range
                                                                  inLineBuffer:lineBuffer
                                                                 tolerateEmpty:tolerateEmpty];
    DLog(@"convertRange: range=%@ -> selectionRange=%@", VT100GridCoordRangeDescription(range), selectionRange);
    self.linebuffer = savedLineBuffer;
    if (!selectionRange) {
        // One case where this happens is when the start and end of the range are past the last
        // character in the line buffer (e.g., all nulls). It could occur when a note exists on a
        // null line.
        VLog(@"convertRange: return NO because selection range was nil");
        return NO;
    }

    VLog(@"convertRange: compute coordinate for start %@", selectionRange.start);
    resultPtr->start = [lineBuffer coordinateForPosition:selectionRange.start
                                                   width:newWidth
                                            extendsRight:NO
                                                      ok:NULL];
    VLog(@"convertRange: start %@ gives %@", selectionRange.start, VT100GridCoordDescription(resultPtr->start));

    VLog(@"convertRange: compute coordinate for end %@", selectionRange.end);
    BOOL ok = NO;
    VT100GridCoord newEnd = [lineBuffer coordinateForPosition:selectionRange.end
                                                        width:newWidth
                                                 extendsRight:YES
                                                           ok:&ok];
    if (ok) {
        VLog(@"convertRange: end %@ gives %@", selectionRange.end, VT100GridCoordDescription(newEnd));
        VLog(@"convertRange: advance x");
        newEnd.x++;
        if (newEnd.x > newWidth) {
            VLog(@"convertRange: wrap to next line");
            newEnd.y++;
            newEnd.x -= newWidth;
        }
        VLog(@"convertRange: end is %@", VT100GridCoordDescription(newEnd));
        resultPtr->end = newEnd;
    } else {
        VLog(@"convertRange: got an error from coordinateForPosition. This can't happen?");
        // I'm not sure how to get here. It would happen if the endpoint of the selection could
        // be converted into a LineBufferPosition with the original width but that LineBufferPosition
        // could not be converted back into a VT100GridCoord with the new width.
        resultPtr->end.x = self.currentGrid.size.width;
        resultPtr->end.y = [lineBuffer numLinesWithWidth:newWidth] + self.currentGrid.size.height - 1;
    }
    if (selectionRange.end.extendsToEndOfLine) {
        VLog(@"convertRange: extend end to end of line");
        resultPtr->end.x = newWidth;
    }
    VLog(@"convertRange return success with range %@", VT100GridCoordRangeDescription(*resultPtr));
    return YES;
}

- (NSArray *)subSelectionsWithConvertedRangesFromSelection:(iTermSelection *)selection
                                                  newWidth:(int)newWidth {
    NSMutableArray *newSubSelections = [NSMutableArray array];
    const long long overflow = self.cumulativeScrollbackOverflow;
    for (iTermSubSelection *sub in selection.allSubSelections) {
        DLog(@"convert sub %@", sub);
        VT100GridAbsCoordRangeTryMakeRelative(sub.absRange.coordRange,
                                              overflow,
                                              ^(VT100GridCoordRange range) {
            if (![self coordRangeContainsNonNullCharacter:range]) {
                DLog(@"Drop all-null selection %@", VT100GridCoordRangeDescription(range));
                return;
            }
            VT100GridCoordRange newSelection;
            const BOOL ok = [self convertRange:range
                                       toWidth:newWidth
                                            to:&newSelection
                                  inLineBuffer:self.linebuffer
                                 tolerateEmpty:NO];
            if (ok) {
                assert(range.start.y >= 0);
                assert(range.end.y >= 0);
                const VT100GridWindowedRange relativeRange = VT100GridWindowedRangeMake(newSelection, 0, 0);
                const VT100GridAbsWindowedRange absRange =
                VT100GridAbsWindowedRangeFromWindowedRange(relativeRange, overflow);
                iTermSubSelection *theSub =
                [iTermSubSelection subSelectionWithAbsRange:absRange
                                                       mode:sub.selectionMode
                                                      width:newWidth];
                theSub.connected = sub.connected;
                theSub.precedesSameLineBidiPiece = sub.precedesSameLineBidiPiece;
                [newSubSelections addObject:theSub];
            }
        });
    }
    return newSubSelections;
}

- (VT100GridAbsCoord)absCoordFromAbsCoord:(VT100GridAbsCoord)oldCoord
                                 newWidth:(int)newWidth {
    VT100GridAbsCoordRange absRange =
    VT100GridAbsCoordRangeMake(oldCoord.x,
                               oldCoord.y,
                               oldCoord.x + 1,
                               oldCoord.y);
    const long long overflow = self.cumulativeScrollbackOverflow;
    __block VT100GridAbsCoord result = VT100GridAbsCoordMake(-1, -1);
    VT100GridAbsCoordRangeTryMakeRelative(absRange, overflow, ^(VT100GridCoordRange range) {
        VT100GridCoordRange updatedRange;
        const BOOL ok = [self convertRange:range
                                   toWidth:newWidth
                                        to:&updatedRange
                              inLineBuffer:self.linebuffer
                             tolerateEmpty:NO];
        if (ok) {
            result = VT100GridAbsCoordRangeFromCoordRange(updatedRange, overflow).start;
        }
    });
    return result;
}

- (void)updateIntervalTreeWithWidth:(int)newWidth {
    NSArray<id<IntervalTreeObject>> *objects = [self.mutableIntervalTree mutableObjects];
    NSArray<id<IntervalTreeImmutableEntry>> *entries = [objects mapWithBlock:^id(id<IntervalTreeImmutableObject> anObject) {
        return anObject.entry;
    }];

    // This is OK because we nil the entries ourselves.
    [self.mutableIntervalTree removeAllObjects];

    [self.blockStartAbsLine removeAllObjects];
    self.blocksGeneration += 1;
    const long long overflow = self.cumulativeScrollbackOverflow;

    // Convert ranges of notes to their new coordinates and replace the interval tree.
    [objects enumerateObjectsUsingBlock:^(id<IntervalTreeObject>  _Nonnull note, NSUInteger idx, BOOL * _Nonnull stop) {
        id<IntervalTreeImmutableEntry> entry = entries[idx];
        VT100GridCoordRange noteRange = [self coordRangeForInterval:entry.interval];
        VT100GridCoordRange newRange;
        if (noteRange.end.x < 0 && noteRange.start.y == 0 && noteRange.end.y < 0) {
            return;
        }
        VLog(@"Begin converting %@ for %@", VT100GridCoordRangeDescription(noteRange), note);
        if (![self convertRange:noteRange
                        toWidth:newWidth
                             to:&newRange
                   inLineBuffer:self.linebuffer
                  tolerateEmpty:[self intervalTreeObjectMayBeEmpty:note]]) {
            return;
        }
        VLog(@"Done converting newRange=%@ for %@", VT100GridCoordRangeDescription(newRange), note);
        assert(noteRange.start.y >= 0);
        assert(noteRange.end.y >= 0);
        // Clamp negative coordinates to valid values to avoid creating bogus intervals.
        if (newRange.start.y < 0) {
            newRange.start.y = 0;
            newRange.start.x = 0;
        }
        if (newRange.start.x < 0) {
            newRange.start.x = 0;
        }
        if (newRange.end.y < 0) {
            // End is before valid region - collapse to empty range at origin.
            newRange.start.y = 0;
            newRange.start.x = 0;
            newRange.end.y = 0;
            newRange.end.x = 0;
        }
        if (newRange.end.x < 0) {
            newRange.end.x = 0;
        }
        // Skip empty ranges after clamping.
        if (newRange.end.y < newRange.start.y ||
            (newRange.end.y == newRange.start.y && newRange.end.x <= newRange.start.x)) {
            return;
        }
        Interval *newInterval = [self intervalForGridAbsCoordRange:VT100GridAbsCoordRangeFromCoordRange(newRange, overflow)
                                                             width:newWidth];
        [self.mutableIntervalTree addObject:note withInterval:newInterval];

        iTermBlockMark *blockMark = [iTermBlockMark castFrom:note];
        if (blockMark) {
            DLog(@"Record block %@ as starting at line %@", blockMark.blockID, @(newRange.start.y));
            self.blockStartAbsLine[blockMark.blockID] = @(newRange.start.y);
        }

        // promptRange / commandRange / outputStart self-update via the
        // ResilientCoordinate resize converter posted at the end of the
        // resize pass; no per-field rewrite needed here. See
        // VT100ScreenMark's RC-backed accessors.
    }];
}

- (VT100GridCoordRange)safeCoordRange:(VT100GridCoordRange)unsafeRange {
    const int width = self.width;
    if (unsafeRange.start.x >= 0 && unsafeRange.start.x < width &&
        unsafeRange.end.x >= 0 && unsafeRange.end.x < width &&
        unsafeRange.start.y >= 0 && unsafeRange.end.y >= 0) {
        return unsafeRange;
    }
    VT100GridCoordRange safe = unsafeRange;
    int (^clamp)(int, int, int) = ^(int min, int max, int value) {
        return MAX(MIN(max, value), min);
    };
    safe.start.x = clamp(0, width, safe.start.x);
    safe.end.x = clamp(0, width, safe.end.x);
    if (safe.start.y < 0) {
        safe.start.y = 0;
        safe.start.x = 0;
    }
    if (safe.end.y < 0) {
        safe.start.y = 0;
        safe.start.x = 0;
        safe.end.y = 0;
        safe.end.x = 0;
    }
    return safe;
}

- (void)fixUpPrimaryGridIntervalTreeForNewSize:(VT100GridSize)newSize
                           wasShowingAltScreen:(BOOL)wasShowingAltScreen {
    if ([self.mutableIntervalTree count]) {
        // Fix up the intervals for the primary grid.
        if (wasShowingAltScreen) {
            // Temporarily swap in primary grid so convertRange: will do the right thing.
            self.currentGrid = self.primaryGrid;
        }

        [self updateIntervalTreeWithWidth:newSize.width];

        // Reflow rewrote every fold's absolute coordinate, so the cached bottommost-fold line is now
        // stale. Mark it dirty; it is recomputed lazily on the next cursor move, by which point the
        // resize has fully settled (grid size and scrollback are still mid-update here).
        _foldCacheDirty = YES;

        if (wasShowingAltScreen) {
            // Return to alt grid.
            self.currentGrid = self.altGrid;
        }
    }
}

- (void)restorePrimaryGridWithLineBuffer:(LineBuffer *)realLineBuffer
                                 oldSize:(VT100GridSize)oldSize
                                 newSize:(VT100GridSize)newSize {
    self.primaryGrid.size = newSize;
    // clearAllWithChar: because restoreScreenFromLineBuffer: below restores at
    // most MIN(oldSize.height, newSize.height) lines and sets metadata only on
    // those. Setting the size above rebuilds the line info (clearing attributes)
    // only when the size actually changed, which is too subtle to rely on.
    [self.primaryGrid clearAllWithChar:self.primaryGrid.savedDefaultChar];
    // If the height increased:
    // Growing (avoid pulling in stuff from scrollback. Add blank lines
    // at bottom instead). Note there's a little hack here: we use saved_primary_buffer as the default
    // line because it was just initialized with default lines.
    //
    // If the height decreased or stayed the same:
    // Shrinking (avoid pulling in stuff from scrollback, pull in no more
    // than might have been pushed, even if more is available). Note there's a little hack
    // here: we use saved_primary_buffer as the default line because it was just initialized with
    // default lines.
    [self.primaryGrid restoreScreenFromLineBuffer:realLineBuffer
                                  withDefaultChar:[self.primaryGrid defaultChar]
                                maxLinesToRestore:MIN(oldSize.height, newSize.height)];
}

// This is used for a very specific case. It's used when you have some history, optionally followed
// by lines pulled from the primary grid, followed by the alternate grid, all stuffed into a line
// buffer. Given a pair of positions, it converts them to a range. If a position is between
// originalLastPos and newLastPos, it's invalid. Likewise, if a position is in the first
// |linesMovedUp| lines of the screen, it's invalid.
// NOTE: This assumes that _mutableState.linebuffer contains the history plus lines from the primary grid.
// Returns YES if the range is valid, NO if it could not be converted (e.g., because it was entirely
// in the area of dropped lines).
/*
 * 0 History      }                                                                     }
 * 1 History      } These lines were in history before resizing began                   }
 * 2 History      }                    <- originalLimit                                 } equal to _mutableState.linebuffer
 * 3 Line from primary grid            <- limit (pushed into history due to resize)     }
 * 4 Line to be lost from alt grid     <- linesMovedUp = 1 because this one line will be lost
 * 5 Line from alt grid                }
 * 6 Line from alt grid                } These lines will be restored to the alt grid later
 */
- (BOOL)computeRangeFromOriginalLimit:(LineBufferPosition *)originalLimit
                        limitPosition:(LineBufferPosition *)limit
                        startPosition:(LineBufferPosition *)startPos
                          endPosition:(LineBufferPosition *)endPos
                             newWidth:(int)newWidth
                           lineBuffer:(LineBuffer *)lineBuffer  // NOTE: May be append-only
                                range:(VT100GridCoordRange *)resultRangePtr
                         linesMovedUp:(int)linesMovedUp {
    BOOL result = YES;
    // Compute selection positions relative to the end of the line buffer, which may have
    // grown or shrunk.
    int growth = limit.absolutePosition - originalLimit.absolutePosition;
    LineBufferPosition *savedEndPos = endPos;
    LineBufferPosition *predecessorOfLimit = [limit predecessor];
    if (growth > 0) {
        /*
         +--------------------+
         |                    |
         |  Original History  |
         |                    |
         +....................+ <------- originalLimit
         | Lines pushed from  | ^
         | primary into       | |- growth = number of lines in this section
         | history            | V
         +--------------------+ <------- limit
         |                    |
         | Alt screen         |
         |                    |
         +--------------------+
         */
        if (startPos.absolutePosition >= originalLimit.absolutePosition) {
            // Start position was on alt screen originally. Move it down by the number of lines
            // pulled in from the primary screen.
            startPos.absolutePosition += growth;
        }
        if (endPos.absolutePosition >= originalLimit.absolutePosition) {
            // End position was on alt screen originally. Move it down by the number of lines
            // pulled in from the primary screen.
            endPos.absolutePosition += growth;
        }
    } else if (growth < 0) {
        /*
         +--------------------+
         |                    |
         | Original history   |
         |                    |
         +--------------------+ +....................+ <------- limit
         | Current alt screen | | Lines pulled back  | ^
         |                    | | into primary from  | |- growth = -(number of lines in this section)
         +--------------------+ | history            | V
         +--------------------+ <------- originalLimit
         | Original           |
         | Alt screen         |
         +--------------------+
         */
        if (startPos.absolutePosition >= limit.absolutePosition &&
            startPos.absolutePosition < originalLimit.absolutePosition) {
            // Started in history in the region pulled into primary screen. Advance start to
            // new beginning of alt screen
            startPos = limit;
        } else if (startPos.absolutePosition >= originalLimit.absolutePosition) {
            // Starts after deleted region. Move start position up by number of deleted lines so
            // it refers to the same cell.
            startPos.absolutePosition += growth;
        }
        if (endPos.absolutePosition >= predecessorOfLimit.absolutePosition &&
            endPos.absolutePosition < originalLimit.absolutePosition) {
            // Ended in deleted region. Move end point to just before current alt screen.
            endPos = predecessorOfLimit;
        } else if (endPos.absolutePosition >= originalLimit.absolutePosition) {
            // Ends in alt screen. Move it up to refer to the same cell.
            endPos.absolutePosition += growth;
        }
    }
    if (startPos.absolutePosition >= endPos.absolutePosition + 1) {
        result = NO;
    }
    resultRangePtr->start = [lineBuffer coordinateForPosition:startPos
                                                        width:newWidth
                                                 extendsRight:NO
                                                           ok:NULL];
    int numScrollbackLines = [self.linebuffer numLinesWithWidth:newWidth];

    // |linesMovedUp| wrapped lines will not be restored into the alt grid later on starting at |limit|
    if (resultRangePtr->start.y >= numScrollbackLines) {
        if (resultRangePtr->start.y < numScrollbackLines + linesMovedUp) {
            // The selection started in one of the lines that was lost. Move it to the
            // first cell of the screen.
            resultRangePtr->start.y = numScrollbackLines;
            resultRangePtr->start.x = 0;
        } else {
            // The selection starts on screen, so move it up by the number of lines by which
            // the alt screen shifted up.
            resultRangePtr->start.y -= linesMovedUp;
        }
    }

    resultRangePtr->end = [lineBuffer coordinateForPosition:endPos
                                                      width:newWidth
                                               extendsRight:YES
                                                         ok:NULL];
    if (resultRangePtr->end.y >= numScrollbackLines) {
        if (resultRangePtr->end.y < numScrollbackLines + linesMovedUp) {
            // The selection ends in one of the lines that was lost. The whole selection is
            // gone.
            result = NO;
        } else {
            // The selection ends on screen, so move it up by the number of lines by which
            // the alt screen shifted up.
            resultRangePtr->end.y -= linesMovedUp;
        }
    }
    if (savedEndPos.extendsToEndOfLine) {
        resultRangePtr->end.x = newWidth;
    } else {
        // Move to the successor of newSelection.end.x, newSelection.end.y.
        resultRangePtr->end.x++;
        if (resultRangePtr->end.x > newWidth) {
            resultRangePtr->end.x -= newWidth;
            resultRangePtr->end.y++;
        }
    }

    return result;
}

- (void)addObjectsToIntervalTreeFromTuples:(NSArray *)altScreenNotes
                                   newSize:(VT100GridSize)newSize
                      originalLastPosition:(LineBufferPosition *)originalLastPos
                           newLastPosition:(LineBufferPosition *)newLastPos
                              linesMovedUp:(int)linesMovedUp
                      appendOnlyLineBuffer:(LineBuffer *)appendOnlyLineBuffer {
    for (NSArray *tuple in altScreenNotes) {
        id<IntervalTreeObject> note = tuple[0];
        LineBufferPosition *start = tuple[1];
        LineBufferPosition *end = tuple[2];
        VT100GridCoordRange newRange;
        DLog(@"  Note positions=%@ to %@", start, end);
        BOOL ok = [self computeRangeFromOriginalLimit:originalLastPos
                                        limitPosition:newLastPos
                                        startPosition:start
                                          endPosition:end
                                             newWidth:newSize.width
                                           lineBuffer:appendOnlyLineBuffer
                                                range:&newRange
                                         linesMovedUp:linesMovedUp];
        if (ok) {
            DLog(@"  New range=%@", VT100GridCoordRangeDescription(newRange));
            // Clamp negative coordinates to valid values to avoid creating bogus intervals.
            if (newRange.start.y < 0) {
                newRange.start.y = 0;
                newRange.start.x = 0;
            }
            if (newRange.start.x < 0) {
                newRange.start.x = 0;
            }
            if (newRange.end.y < 0) {
                // End is before valid region - collapse to empty range at origin.
                newRange.start.y = 0;
                newRange.start.x = 0;
                newRange.end.y = 0;
                newRange.end.x = 0;
            }
            if (newRange.end.x < 0) {
                newRange.end.x = 0;
            }
            // Skip empty ranges after clamping.
            if (newRange.end.y < newRange.start.y ||
                (newRange.end.y == newRange.start.y && newRange.end.x <= newRange.start.x)) {
                RLog(@"  *SKIPPED EMPTY RANGE AFTER CLAMPING*");
                continue;
            }
            Interval *interval = [self intervalForGridAbsCoordRange:VT100GridAbsCoordRangeFromCoordRange(newRange, self.cumulativeScrollbackOverflow)
                                                              width:newSize.width];
            [self.mutableIntervalTree addObject:note withInterval:interval];
        } else {
            RLog(@"  *FAILED TO CONVERT*");
        }
    }
}

- (NSArray *)subSelectionsForNewSize:(VT100GridSize)newSize
                          lineBuffer:(LineBuffer *)realLineBuffer
                                grid:(VT100Grid *)copyOfAltGrid
                          usedHeight:(int)usedHeight
                  subSelectionTuples:(NSArray *)altScreenSubSelectionTuples
                originalLastPosition:(LineBufferPosition *)originalLastPos
                     newLastPosition:(LineBufferPosition *)newLastPos
                        linesMovedUp:(int)linesMovedUp
                appendOnlyLineBuffer:(LineBuffer *)appendOnlyLineBuffer {
    [self appendScreen:copyOfAltGrid
          toScrollback:appendOnlyLineBuffer
        withUsedHeight:usedHeight
             newHeight:newSize.height];

    NSMutableArray *newSubSelections = [NSMutableArray array];
    for (int i = 0; i < altScreenSubSelectionTuples.count; i++) {
        LineBufferPositionRange *positionRange = altScreenSubSelectionTuples[i][0];
        iTermSubSelection *originalSub = altScreenSubSelectionTuples[i][1];
        VT100GridCoordRange newSelection;
        BOOL ok = [self computeRangeFromOriginalLimit:originalLastPos
                                        limitPosition:newLastPos
                                        startPosition:positionRange.start
                                          endPosition:positionRange.end
                                             newWidth:newSize.width
                                           lineBuffer:appendOnlyLineBuffer
                                                range:&newSelection
                                         linesMovedUp:linesMovedUp];
        if (ok) {
            const VT100GridAbsWindowedRange theRange =
            VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeFromCoordRange(newSelection, self.cumulativeScrollbackOverflow),
                                          0, 0);
            iTermSubSelection *theSub = [iTermSubSelection subSelectionWithAbsRange:theRange
                                                                               mode:originalSub.selectionMode
                                                                              width:self.width];
            theSub.connected = originalSub.connected;
            theSub.precedesSameLineBidiPiece = originalSub.precedesSameLineBidiPiece;
            [newSubSelections addObject:theSub];
        }
    }
    return newSubSelections;
}

- (NSArray *)subSelectionsAfterRestoringPrimaryGridWithCopyOfAltGrid:(VT100Grid *)copyOfAltGrid
                                                        linesMovedUp:(int)linesMovedUp
                                                        toLineBuffer:(LineBuffer *)realLineBuffer
                                                  subSelectionTuples:(NSArray *)altScreenSubSelectionTuples
                                                originalLastPosition:(LineBufferPosition *)originalLastPos
                                                             oldSize:(VT100GridSize)oldSize
                                                             newSize:(VT100GridSize)newSize
                                                          usedHeight:(int)usedHeight
                                                 intervalTreeObjects:(NSArray *)altScreenNotes {
    [self restorePrimaryGridWithLineBuffer:realLineBuffer
                                   oldSize:oldSize
                                   newSize:newSize];

    // Any onscreen notes in primary grid get moved to savedIntervalTree_.
    self.currentGrid = self.primaryGrid;
    [self swapOnscreenIntervalTreeObjects];
    self.currentGrid = self.altGrid;

    ///////////////////////////////////////
    // Create a cheap append-only copy of the line buffer and add the
    // screen to it. This sets up the current state so that if there is a
    // selection, linebuffer has the configuration that the user actually
    // sees (history + the alt screen contents). That'll make
    // convertRange:toWidth:... happy (the selection's Y values
    // will be able to be looked up) and then after that's done we can swap
    // back to the tempLineBuffer.
    LineBuffer *appendOnlyLineBuffer = [realLineBuffer copy];
    LineBufferPosition *newLastPos = [realLineBuffer lastPosition];
    NSArray *newSubSelections = [self subSelectionsForNewSize:newSize
                                                   lineBuffer:realLineBuffer
                                                         grid:copyOfAltGrid
                                                   usedHeight:usedHeight
                                           subSelectionTuples:altScreenSubSelectionTuples
                                         originalLastPosition:originalLastPos
                                              newLastPosition:newLastPos
                                                 linesMovedUp:linesMovedUp
                                         appendOnlyLineBuffer:appendOnlyLineBuffer];
    DLog(@"Original limit=%@", originalLastPos);
    DLog(@"New limit=%@", newLastPos);
    [self addObjectsToIntervalTreeFromTuples:altScreenNotes
                                     newSize:newSize
                        originalLastPosition:originalLastPos
                             newLastPosition:newLastPos
                                linesMovedUp:linesMovedUp
                        appendOnlyLineBuffer:appendOnlyLineBuffer];
    return newSubSelections;
}

- (void)updateSavedIntervalTreeWithWidth:(int)newWidth
                              lineBuffer:(LineBuffer *)altScreenLineBuffer
                                 dropped:(int)numLinesDroppedFromTop {
    NSArray<id<IntervalTreeObject>> *objects = (NSArray<id<IntervalTreeObject>> *)self.savedIntervalTree.allObjects;
    // Snapshot entries BEFORE removeAllObjects, which nils each object's
    // entry. Without this snapshot, every later read of object.entry.interval
    // returns nil (location 0, length 0), collapsing the convert range to
    // (0,0) and dropping the mark. Snapshot the entry (always non-nil for an
    // in-tree object) rather than entry.interval so mapWithBlock can't drop an
    // element and desync the parallel array. Matches updateIntervalTreeWithWidth.
    NSArray<id<IntervalTreeImmutableEntry>> *entries = [objects mapWithBlock:^id(id<IntervalTreeObject> anObject) {
        return anObject.entry;
    }];
    [self.mutableSavedIntervalTree removeAllObjects];
    for (NSUInteger idx = 0; idx < objects.count; idx++) {
        id<IntervalTreeObject> object = objects[idx];
        Interval *interval = entries[idx].interval;
        VT100GridCoordRange objectRange = [self coordRangeForInterval:interval];
        DLog(@"Found object at %@", VT100GridCoordRangeDescription(objectRange));
        VT100GridCoordRange newRange;
        if (![self convertRange:objectRange
                        toWidth:newWidth
                             to:&newRange
                   inLineBuffer:altScreenLineBuffer
                  tolerateEmpty:[self intervalTreeObjectMayBeEmpty:object]]) {
            continue;
        }
        assert(objectRange.start.y >= 0);
        assert(objectRange.end.y >= 0);
        // Anticipate the lines that will be dropped when the alt grid is restored.
        newRange.start.y += self.cumulativeScrollbackOverflow - numLinesDroppedFromTop;
        newRange.end.y += self.cumulativeScrollbackOverflow - numLinesDroppedFromTop;
        if (newRange.start.y < 0) {
            newRange.start.y = 0;
            newRange.start.x = 0;
        }
        if (newRange.start.x < 0) {
            newRange.start.x = 0;
        }
        // Clamp negative end coordinates to valid values.
        if (newRange.end.y < 0) {
            // End is before valid region - collapse to empty range at origin.
            newRange.start.y = 0;
            newRange.start.x = 0;
            newRange.end.y = 0;
            newRange.end.x = 0;
        }
        if (newRange.end.x < 0) {
            newRange.end.x = 0;
        }
        DLog(@"  Its new range is %@ including %d lines dropped from top. Remove %@", VT100GridCoordRangeDescription(objectRange), numLinesDroppedFromTop, object);
        if (newRange.end.y > 0 || (newRange.end.y == 0 && newRange.end.x > 0)) {
            Interval *newInterval = [self intervalForGridAbsCoordRange:VT100GridAbsCoordRangeFromCoordRange(newRange, 0)
                                                                 width:newWidth];
            object.entry = nil;
            object.doppelganger.entry = nil;
            [self.mutableSavedIntervalTree addObject:object withInterval:newInterval];
            // promptRange / commandRange / outputStart on saved-tree
            // screen marks self-update via the saved-tree RC resize
            // broadcast (built against altScreenLineBuffer); no
            // per-field rewrite needed here.
        } else {
            RLog(@"Failed to convert");
        }
    }
}

- (void)updateAlternateScreenIntervalTreeForNewSize:(VT100GridSize)newSize
                                            oldWidth:(int)oldWidth
                                            delegate:(id<VT100ScreenDelegate>)delegate {
    // Append alt screen to empty line buffer
    LineBuffer *altScreenLineBuffer = [[LineBuffer alloc] init];
    [altScreenLineBuffer beginResizing];
    [self appendScreen:self.altGrid
          toScrollback:altScreenLineBuffer
        withUsedHeight:[self.altGrid numberOfLinesUsed]
             newHeight:newSize.height];
    int numLinesThatWillBeRestored = MIN([altScreenLineBuffer numLinesWithWidth:newSize.width],
                                         newSize.height);
    int numLinesDroppedFromTop = [altScreenLineBuffer numLinesWithWidth:newSize.width] - numLinesThatWillBeRestored;

    // Broadcast the saved-tree RC resize converter so each saved-tree
    // mark's promptRange / commandRange / outputStart self-update.
    // wasShowingAltScreen=NO got here: saved-tree marks reference
    // alt-grid coords and reflow via altScreenLineBuffer. Pass
    // numLinesDroppedFromTop so the converter applies the same
    // -dropped adjustment that updateSavedIntervalTreeWithWidth
    // applies to the mark's interval; otherwise RCs overshoot the
    // saved-tree DS's bounds and revert to sentinel.
    [self broadcastSavedTreeResizeWithOldWidth:oldWidth
                                       newWidth:newSize.width
                                     lineBuffer:altScreenLineBuffer
                                        dropped:numLinesDroppedFromTop
                                       delegate:delegate];

    // Convert note ranges to new coords, dropping or truncating as needed
    self.currentGrid = self.altGrid;  // Swap to alt grid temporarily for convertRange:toWidth:to:inLineBuffer:
    [self updateSavedIntervalTreeWithWidth:newSize.width
                                lineBuffer:altScreenLineBuffer
                                   dropped:numLinesDroppedFromTop];
    self.currentGrid = self.primaryGrid;  // Swap back to primary grid

    // Restore alt screen with new width
    self.altGrid.size = VT100GridSizeMake(newSize.width, newSize.height);
    [self.altGrid restoreScreenFromLineBuffer:altScreenLineBuffer
                              withDefaultChar:[self.altGrid defaultChar]
                            maxLinesToRestore:[altScreenLineBuffer numLinesWithWidth:self.currentGrid.size.width]];
    [altScreenLineBuffer endResizing];
}

- (void)broadcastSavedTreeResizeWithOldWidth:(int)oldWidth
                                     newWidth:(int)newWidth
                                   lineBuffer:(LineBuffer *)lineBuffer
                                      dropped:(int)numLinesDroppedFromTop
                                     delegate:(id<VT100ScreenDelegate>)delegate {
    if (!lineBuffer) {
        return;
    }
    const long long overflow = self.totalScrollbackOverflow;
    const int dropped = numLinesDroppedFromTop;
    VT100GridAbsCoord (^converter)(VT100GridAbsCoord) =
        ^VT100GridAbsCoord(VT100GridAbsCoord oldAbs) {
            BOOL ok = NO;
            VT100GridCoord old = VT100GridCoordFromAbsCoord(oldAbs, overflow, &ok);
            if (!ok) {
                return VT100GridAbsCoordInvalid;
            }
            LineBufferPosition *pos = [lineBuffer positionForCoordinate:old
                                                                    width:oldWidth
                                                                   offset:0];
            if (!pos) {
                return VT100GridAbsCoordInvalid;
            }
            VT100GridCoord result = [lineBuffer coordinateForPosition:pos
                                                                  width:newWidth
                                                           extendsRight:NO
                                                                     ok:&ok];
            if (!ok) {
                return VT100GridAbsCoordInvalid;
            }
            result.y -= dropped;
            // When the mark's reflowed row lands within the dropped
            // region, the interval reflows clamp to (0, 0) — see
            // updateSavedIntervalTreeWithWidth's newRange.y < 0 clamp
            // and the same logic in addObjectsToIntervalTreeFromTuples.
            // Match that here so the RC follows its interval rather
            // than reverting to the (-1, -1) sentinel.
            if (result.y < 0) {
                result.y = 0;
                result.x = 0;
            }
            return VT100GridAbsCoordFromCoord(result, overflow);
        };
    NSString *savedMutationGuid = self.savedTreeMutationThreadDataSource.rcGuid;
    if (savedMutationGuid) {
        [iTermRCResizeNotification postWithGuid:savedMutationGuid converter:converter];
        // That moved resilient coordinates in the tree's marks, which the tree can't see.
        [self.mutableSavedIntervalTree noteContentsChanged];
    }
    NSString *savedMainGuid = self.savedTreeMainThreadDataSource.rcGuid;
    if (savedMainGuid && delegate) {
        [delegate screenResizeResilientCoordinatesForSavedTree:converter
                                                          guid:savedMainGuid];
    }
}

- (void)didResizeToSize:(VT100GridSize)newSize
              selection:(iTermSelection *)selection
     couldHaveSelection:(BOOL)couldHaveSelection
          subSelections:(NSArray *)newSubSelections
                 newTop:(int)newTop
               delegate:(id<VT100ScreenDelegate>)delegate {
    [self.terminal clampSavedCursorToScreenSize:VT100GridSizeMake(newSize.width, newSize.height)];

    [self.primaryGrid resetScrollRegions];
    [self.altGrid resetScrollRegions];
    [self.primaryGrid clampCursorPositionToValid];
    [self.altGrid clampCursorPositionToValid];

    // The linebuffer may have grown. Ensure it doesn't have too many lines.
    int linesDropped = 0;
    if (!self.unlimitedScrollback) {
        linesDropped = [self.linebuffer dropExcessLinesWithWidth:self.currentGrid.size.width];
        [self incrementOverflowBy:linesDropped];
    }
    int lines __attribute__((unused)) = [self.linebuffer numLinesWithWidth:self.currentGrid.size.width];
    ITAssertWithMessage(lines >= 0, @"Negative lines");

    [selection clearSelection];
    [self reloadMarkCache];
    if (couldHaveSelection) {
        NSMutableArray *subSelectionsToAdd = [NSMutableArray array];
        for (iTermSubSelection *sub in newSubSelections) {
            VT100GridAbsCoordRangeTryMakeRelative(sub.absRange.coordRange,
                                                  self.cumulativeScrollbackOverflow,
                                                  ^(VT100GridCoordRange range) {
                [subSelectionsToAdd addObject:sub];
            });
        }
        [selection addSubSelections:subSelectionsToAdd];
    }
    // Use an unmanaged paused side effect because screenNeedsRedraw can trigger a
    // reentrant resize via: screenNeedsRedraw -> refresh -> textViewResizeFrameIfNeeded ->
    // frame changes -> splitViewDidResizeSubviews -> fitSessionToCurrentViewSize ->
    // performBlockWithJoinedThreads. Calling performBlockWithJoinedThreads from a regular
    // side effect is forbidden (it asserts) because it would cause side effects to run out
    // of order.
    //
    // We use "unmanaged" (dispatched async to main queue) rather than a regular paused side
    // effect because:
    // 1. These are UI notification callbacks that don't require strict ordering with other
    //    token-originated side effects.
    // 2. The async dispatch ensures any nested performBlockWithJoinedThreads calls happen
    //    outside the context of side effect execution, avoiding the assertion.
    // 3. PTYSession.setSize already calls sync (which does refreshAfterSync) after the
    //    resize completes, so the UI is updated promptly regardless.
    // 4. This matches the pattern used elsewhere for delegate callbacks that can trigger
    //    layout changes (e.g., screenDidAddNote, screenCurrentDirectoryDidChangeTo).
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate> delegate,
                                         iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"Running post-resize side effects");
        [delegate screenNeedsRedraw];
        [delegate screenSizeDidChangeWithNewTopLineAt:newTop];
        [unpauser unpause];
    } name:@"did resize"];
}

- (void)reallySetSize:(VT100GridSize)newSize
         visibleLines:(VT100GridRange)previouslyVisibleLineRange
            selection:(iTermSelection *)selection
             delegate:(id<VT100ScreenDelegate>)delegate
              hasView:(BOOL)hasView {
    [iTermGCD assertMainQueueSafe];

    DLog(@"------------ reallySetSize");
    RLog(@"Set size to %@", VT100GridSizeDescription(newSize));

    const VT100GridCoordRange previouslyVisibleLines =
    VT100GridCoordRangeMake(0,
                            previouslyVisibleLineRange.location,
                            0,
                            previouslyVisibleLineRange.location + 1);
    VT100GridCoord savedCursorPosition = [self.terminal savedCursorPosition];
    savedCursorPosition.y += self.numberOfScrollbackLines;
    const VT100GridAbsCoord absSavedCursorPosition = VT100GridAbsCoordFromCoord(savedCursorPosition, self.totalScrollbackOverflow);

    [self sanityCheckIntervalsFrom:self.currentGrid.size note:@"pre-hoc"];
    [self.temporaryDoubleBuffer resetExplicitly];
    const VT100GridSize oldSize = self.currentGrid.size;
    [self willSetSizeWithSelection:selection];

    const BOOL couldHaveSelection = hasView && selection.hasSelection;
    const int usedHeight = [self.currentGrid numberOfLinesUsed];
    const long long kittyScreenTopBefore = self.kittyScreenTopAbsLine;

    VT100Grid *copyOfAltGrid = [self.altGrid copy];
    LineBuffer *realLineBuffer = self.linebuffer;

    // This is an array of tuples:
    // [LineBufferPositionRange, iTermSubSelection]
    NSArray *altScreenSubSelectionTuples = nil;
    LineBufferPosition *originalLastPos = [self.linebuffer lastPosition];
    BOOL wasShowingAltScreen = (self.currentGrid == self.altGrid);


    // If non-nil, contains 3-tuples NSArray*s of
    // [ PTYAnnotation*,
    //   LineBufferPosition* for start of range,
    //   LineBufferPosition* for end of range ]
    // These will be re-added to intervalTree_ later on.
    NSArray *altScreenNotes = nil;

    // If we're in the alternate screen, create a temporary linebuffer and append
    // the base screen's contents to it.
    LineBuffer *altScreenLineBuffer = nil;
    if (wasShowingAltScreen) {
        altScreenLineBuffer = [self prepareToResizeInAlternateScreenMode:&altScreenSubSelectionTuples
                                                     intervalTreeObjects:&altScreenNotes
                                                            hasSelection:couldHaveSelection
                                                               selection:selection
                                                              lineBuffer:realLineBuffer
                                                              usedHeight:usedHeight
                                                                 newSize:newSize];
    }

    // In a tmux pane, tmux decides how many history lines come back onto the screen. See
    // iTermTmuxScrolledLinesTracker. With the alternate screen showing, the count is forgotten
    // and nothing is limited.
    const BOOL followsTmuxResize = self.config.isTmuxClient && !wasShowingAltScreen;
    long long tmuxPulledRows = -1;
    const int primaryCursorY = self.primaryGrid.cursor.y;
    if (followsTmuxResize) {
        tmuxPulledRows = [self tmuxRowsToRestoreFromHistoryResizingFrom:oldSize to:newSize];
    } else if (self.config.isTmuxClient) {
        [self.tmuxScrolledLines forget];
    }

    // Append primary grid to line buffer.
    const int appendedLines = [self appendScreen:self.primaryGrid
                                    toScrollback:self.linebuffer
                                  withUsedHeight:[self.primaryGrid numberOfLinesUsed]
                                       newHeight:newSize.height];
    DLog(@"History after appending screen to scrollback:\n%@", [self.linebuffer debugString]);

    int maxLinesToRestore = INT_MAX;
    if (followsTmuxResize) {
        maxLinesToRestore = [VT100ScreenMutableState tmuxMaxLinesToRestoreResizingFrom:oldSize
                                                                                    to:newSize
                                                                            pulledRows:tmuxPulledRows
                                                                         appendedLines:appendedLines
                                                                               cursorY:primaryCursorY];
        DLog(@"tmux pane pulls %@ rows from history, so restore at most %@ lines",
             @(tmuxPulledRows), @(maxLinesToRestore));
    }

    VT100GridCoordRange convertedRangeOfVisibleLines;
    const BOOL rangeOfVisibleLinesConvertedCorrectly = [self convertRange:previouslyVisibleLines
                                                                  toWidth:newSize.width
                                                                       to:&convertedRangeOfVisibleLines
                                                             inLineBuffer:self.linebuffer
                                                            tolerateEmpty:YES];

    // Contains iTermSubSelection*s updated for the new screen size. Used
    // regardless of whether we were in the alt screen, as it's simply the set
    // of new sub-selections.
    NSArray *newSubSelections = @[];
    if (!wasShowingAltScreen && couldHaveSelection) {
        newSubSelections = [self subSelectionsWithConvertedRangesFromSelection:selection
                                                                      newWidth:newSize.width];
    }
    const VT100GridAbsCoord updatedSavedCursorPosition = [self absCoordFromAbsCoord:absSavedCursorPosition
                                                                           newWidth:newSize.width];

    [self fixUpPrimaryGridIntervalTreeForNewSize:newSize
                             wasShowingAltScreen:wasShowingAltScreen];
    const int oldWidth = self.currentGrid.size.width;
    self.currentGrid.size = newSize;
    const long long overflow = self.totalScrollbackOverflow;

    VT100GridAbsCoord (^resizeConverter)(VT100GridAbsCoord) =
        ^VT100GridAbsCoord(VT100GridAbsCoord oldAbs) {
            BOOL ok = NO;
            VT100GridCoord old = VT100GridCoordFromAbsCoord(oldAbs, overflow, &ok);
            if (!ok) {
                return VT100GridAbsCoordInvalid;
            }
            // Use the old width to find the position in the linebuffer, then convert
            // to the new width. We can't use convertRange: here because it uses
            // self.currentGrid.size.width which is already the new width.
            LineBufferPosition *pos = [self.linebuffer positionForCoordinate:old
                                                                      width:oldWidth
                                                                     offset:0];
            if (!pos) {
                return VT100GridAbsCoordInvalid;
            }
            VT100GridCoord result = [self.linebuffer coordinateForPosition:pos
                                                                     width:newSize.width
                                                              extendsRight:NO
                                                                        ok:&ok];
            if (!ok) {
                return VT100GridAbsCoordInvalid;
            }
            return VT100GridAbsCoordFromCoord(result, overflow);
        };

    // A new width rewraps the scrollback and the main screen, which moves their text to new
    // absolute lines. The kitty stores keep their placements where they are relative to the
    // screen, as kitty does, and move the records of which screen wrote each scrollback line
    // with the text. The line buffer holds the main screen's rows at this point, whichever screen
    // is shown.
    iTermKittyReflow *primaryKittyReflow = nil;
    iTermKittyReflow *alternateKittyReflow = nil;
    if (oldWidth != newSize.width) {
        primaryKittyReflow = [_primaryKittyImageController reflowWithScreenTop:kittyScreenTopBefore
                                                                     converter:resizeConverter];
        alternateKittyReflow = [_alternateKittyImageController reflowWithScreenTop:kittyScreenTopBefore
                                                                         converter:resizeConverter];
    }

    // Alt screen was showing, so the visible marks are alt-content marks
    // now held in altScreenNotes, still bound to the primary RC pool.
    // (They were pulled into a plain list before the tree swap, so the
    // swap's rebind never reached them.) Their content lives in
    // altScreenLineBuffer, not self.linebuffer, so only the saved-tree
    // converter built below can reflow them. Move them to the saved pool
    // for the broadcasts, then restore the primary binding afterward.
    //
    // Example: a prompt mark on alt row 2. The primary converter looks
    // up row 2 in self.linebuffer (primary content) and gets the wrong
    // line; the saved converter looks it up in altScreenLineBuffer and
    // reflows it correctly.
    id<iTermResilientCoordinateDataSource> primaryMutDS = self;
    id<iTermResilientCoordinateDataSource> primaryMainDS =
        (id<iTermResilientCoordinateDataSource>)self.mainThreadCopy;
    id<iTermResilientCoordinateDataSource> savedMutDS = self.savedTreeMutationThreadDataSource;
    id<iTermResilientCoordinateDataSource> savedMainDS = self.savedTreeMainThreadDataSource;
    if (wasShowingAltScreen) {
        for (NSArray *triple in altScreenNotes) {
            id<IntervalTreeObject> note = triple.firstObject;
            if (savedMutDS && [note conformsToProtocol:@protocol(iTermResilientCoordinateHolder)]) {
                [(id<iTermResilientCoordinateHolder>)note rebindResilientCoordinatesToDataSource:savedMutDS];
            }
            id<IntervalTreeImmutableObject> dop = note.doppelganger;
            if (savedMainDS && [dop conformsToProtocol:@protocol(iTermResilientCoordinateHolder)]) {
                [(id<iTermResilientCoordinateHolder>)dop rebindResilientCoordinatesToDataSource:savedMainDS];
            }
        }
    }

    // Post the primary-tree resize broadcast. Primary-tree RCs are
    // bound to self.uniqueIdentifier; the converter uses self.linebuffer
    // (primary content).
    [iTermRCResizeNotification postWithGuid:self.uniqueIdentifier converter:resizeConverter];
    // That moved resilient coordinates in the tree's marks, which the tree can't see.
    [self.mutableIntervalTree noteContentsChanged];
    [delegate screenResizeResilientCoordinates:resizeConverter];

    // Reflow the saved-tree marks against the alt content. Only does
    // work when alt was showing; otherwise altScreenLineBuffer is nil and
    // broadcastSavedTreeResize... returns immediately (the primary-was-
    // showing case is handled later in updateAlternateScreenIntervalTreeForNewSize).
    //
    // `dropped` is how many rows fall off the top when the alt content
    // reflows to the new width. It must equal the `linesMovedUp` the
    // interval reflow uses (subSelectionsAfterRestoringPrimaryGridWithCopyOfAltGrid
    // → addObjectsToIntervalTreeFromTuples), which works out to
    // numLines − newHeight.
    //
    // Example: alt content reflows to 15 rows but newSize.height is 12,
    // so the top 3 rows scroll off and dropped = 3.
    const int altLineCountAtNewW = [altScreenLineBuffer numLinesWithWidth:newSize.width];
    const int altScreenDropped = MAX(0, altLineCountAtNewW - newSize.height);
    [self broadcastSavedTreeResizeWithOldWidth:oldWidth
                                       newWidth:newSize.width
                                     lineBuffer:altScreenLineBuffer
                                        dropped:altScreenDropped
                                       delegate:delegate];

    // Broadcasts done — restore each rebound mark's RC binding to the
    // primary pool. rebind preserves the RC location (set by the saved
    // broadcast above) so the converter result survives.
    if (wasShowingAltScreen) {
        for (NSArray *triple in altScreenNotes) {
            id<IntervalTreeObject> note = triple.firstObject;
            if (primaryMutDS && [note conformsToProtocol:@protocol(iTermResilientCoordinateHolder)]) {
                [(id<iTermResilientCoordinateHolder>)note rebindResilientCoordinatesToDataSource:primaryMutDS];
            }
            id<IntervalTreeImmutableObject> dop = note.doppelganger;
            if (primaryMainDS && [dop conformsToProtocol:@protocol(iTermResilientCoordinateHolder)]) {
                [(id<iTermResilientCoordinateHolder>)dop rebindResilientCoordinatesToDataSource:primaryMainDS];
            }
        }
    }
    // Restore the screen contents that were pushed onto the linebuffer.
    LineBuffer *lineBufferToRestoreFrom = wasShowingAltScreen ? altScreenLineBuffer : self.linebuffer;
    [self.currentGrid restoreScreenFromLineBuffer:lineBufferToRestoreFrom
                                  withDefaultChar:[self.currentGrid defaultChar]
                                maxLinesToRestore:MIN(maxLinesToRestore,
                                                      [lineBufferToRestoreFrom numLinesWithWidth:self.currentGrid.size.width])];
    if (followsTmuxResize) {
        [self.tmuxScrolledLines finishResizeWithScreenTop:self.screenTopAbsLine
                                                    width:newSize.width];
    }
    DLog(@"After restoring screen from line buffer:\n%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbers]);

    if (wasShowingAltScreen) {
        // If we're in the alternate screen, restore its contents from the temporary
        // linebuffer.
        // In alternate screen mode, the screen contents move up when the screen gets smaller.
        // For example, if your alt screen looks like this before:
        //   abcd
        //   ef..
        // And then gets shrunk to 3 wide, it becomes
        //   d..
        //   ef.
        // The "abc" line was lost, so "linesMovedUp" is 1. That's the number of lines at the top
        // of the alt screen that were lost.
        newSubSelections = [self subSelectionsAfterRestoringPrimaryGridWithCopyOfAltGrid:copyOfAltGrid
                                                                            linesMovedUp:[altScreenLineBuffer numLinesWithWidth:self.currentGrid.size.width]
                                                                            toLineBuffer:realLineBuffer
                                                                      subSelectionTuples:altScreenSubSelectionTuples
                                                                    originalLastPosition:originalLastPos
                                                                                 oldSize:oldSize
                                                                                 newSize:newSize
                                                                              usedHeight:usedHeight
                                                                     intervalTreeObjects:altScreenNotes];
    } else {
        // Was showing primary grid. Fix up notes in the alt screen.
        [self updateAlternateScreenIntervalTreeForNewSize:newSize
                                                  oldWidth:oldWidth
                                                  delegate:delegate];
    }
    if (updatedSavedCursorPosition.x >= 0) {
        BOOL ok;
        VT100GridCoord coord = VT100GridCoordFromAbsCoord(updatedSavedCursorPosition,
                                                          self.totalScrollbackOverflow,
                                                          &ok);
        if (ok) {
            coord.y = MAX(0, coord.y - self.numberOfScrollbackLines);
            self.terminal.savedCursorPosition = coord;
        }
    }

    const int newTop = rangeOfVisibleLinesConvertedCorrectly ? convertedRangeOfVisibleLines.start.y : -1;

    [self didResizeToSize:newSize
                selection:selection
       couldHaveSelection:couldHaveSelection
            subSelections:newSubSelections
                   newTop:newTop
                 delegate:delegate];
    [altScreenLineBuffer endResizing];
    if (primaryKittyReflow && alternateKittyReflow) {
        const long long kittyScreenTopAfter = self.kittyScreenTopAbsLine;
        [_primaryKittyImageController finishReflow:primaryKittyReflow newScreenTop:kittyScreenTopAfter];
        [_alternateKittyImageController finishReflow:alternateKittyReflow newScreenTop:kittyScreenTopAfter];
    } else if (wasShowingAltScreen) {
        // A resize while the alternate screen is shown moves lines into or out of the scrollback
        // without the alternate screen writing them.
        [self.kittyImageController screenTopMovedWithoutWritingFrom:kittyScreenTopBefore
                                                                 to:self.kittyScreenTopAbsLine];
    }
    self.commandStartCoord = [self startCoordOfCurrentCommand];
    [self sanityCheckIntervalsFrom:oldSize note:@"post-hoc"];
    DLog(@"After:\n%@", [self.currentGrid compactLineDumpWithContinuationMarks]);
    DLog(@"Cursor at %d,%d", self.currentGrid.cursorX, self.currentGrid.cursorY);
}

- (VT100GridAbsCoord)startCoordOfCurrentCommand {
    id<VT100ScreenMarkReading> lastScreenMark = [self lastPromptMark];
    if (!lastScreenMark || ![self markIsAwaitingCommandEnd:lastScreenMark]) {
        return VT100GridAbsCoordMake(-1, -1);
    }
    const VT100GridAbsCoordRange markRange = [self absCoordRangeForInterval:lastScreenMark.entry.interval];
    long long dx = markRange.start.x - lastScreenMark.promptRange.start.x;
    long long dy = markRange.start.y - lastScreenMark.promptRange.start.y;

    return VT100GridAbsCoordMake(lastScreenMark.commandRange.start.x + dx,
                                 lastScreenMark.commandRange.start.y + dy);
}

@end
