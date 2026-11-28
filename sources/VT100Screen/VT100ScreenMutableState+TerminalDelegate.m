//
//  VT100ScreenMutableState+TerminalDelegate.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/13/22.
//

#import "VT100ScreenMutableState+TerminalDelegate.h"
#import "VT100ScreenMutableState+Private.h"
#import "VT100ScreenMutableState+MRR.h"

#import "CVector.h"
#import "DebugLogging.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSData+iTerm.h"
#import "NSJSONSerialization+iTerm.h"
#import "NSStringITerm.h"
#import "VT100ScreenConfiguration.h"
#import "VT100ScreenState+Private.h"
#import "VT100ScreenState+RCDataSource.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermHistogram.h"

// When the ConEmu progress protocol pauses without giving a percentage and there is none to
// keep, show this much. The bar's width comes from the percentage, so 0 would be invisible.
// Windows Terminal substitutes the same value in Terminal::SetTaskbarProgress, where it is
// called TaskbarMinProgress.
static const int kMinimumVisibleProgressPercentage = 10;

@implementation VT100ScreenMutableState (TerminalDelegate)

- (BOOL)enteringCommand {
    // Are we after terminalCommandDidStart but before terminalCommandDidEnd?
    return VT100GridAbsCoordRangeLength(self.currentPromptRange, self.width) > 0 && self.commandStartCoord.x != -1;
}

- (void)appendStringToComposer:(NSString *)string {
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenAppendStringToComposer:string];
        [unpauser unpause];
    } name:@"append string to composer"];
}

- (void)terminalAppendString:(NSString *)string {
    [self terminalAppendString:string preconvertedData:NULL];
}

- (void)terminalAppendString:(NSString *)string
          preconvertedData:(PreconvertedStringData *)preconvertedData {
    DLog(@"begin %@", string);
    if (_collectInputForPrinting) {
        [self.printBuffer appendString:string];
    } else {
        [self appendStringAtCursor:string preconvertedData:preconvertedData];
    }
    [self appendStringToTriggerLine:string];
    if (self.config.loggingEnabled) {
        const screen_char_t foregroundColorCode = self.terminal.foregroundColorCode;
        const screen_char_t backgroundColorCode = self.terminal.backgroundColorCode;
        const BOOL atPrompt = _promptStateMachine.isAtPrompt;
        const NSStringEncoding encoding = self.terminal.encoding;
        id<iTermColorMapReading> colorMap = self.colorMapForLogging;
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"begin side-effect");
            [delegate screenDidAppendStringToCurrentLine:string
                                              isPlainText:YES
                                              foreground:foregroundColorCode
                                              background:backgroundColorCode
                                                atPrompt:atPrompt
                                                encoding:encoding
                                                colorMap:colorMap];
        } name:@"append string"];
    }
}

- (void)terminalAppendAsciiData:(AsciiData *)asciiData {
    DLog(@"begin");
    if (_collectInputForPrinting) {
        NSString *string = iTermCreateStringFromAsciiData(asciiData);
        [self terminalAppendString:string];
        return;
    }
    // else display string on screen
    [self appendAsciiDataAtCursor:asciiData];

    if (![self appendAsciiDataToTriggerLine:asciiData] &&
        self.config.loggingEnabled) {
        const screen_char_t foregroundColorCode = self.terminal.foregroundColorCode;
        const screen_char_t backgroundColorCode = self.terminal.backgroundColorCode;
        NSData *data = [NSData dataWithBytes:asciiData->buffer
                                      length:asciiData->length];
        const BOOL atPrompt = _promptStateMachine.isAtPrompt;
        id<iTermColorMapReading> colorMap = self.colorMapForLogging;
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"begin side-effect");
            [delegate screenDidAppendAsciiDataToCurrentLine:data
                                                 foreground:foregroundColorCode
                                                 background:backgroundColorCode
                                                   atPrompt:atPrompt
                                                   colorMap:colorMap];
        } name:@"append ascii data"];
    }
}

- (void)terminalAppendMixedAsciiCRLFData:(AsciiData *)asciiData
                                   crlfs:(CTVector(int) *)crlfs {
    [self appendMixedAsciiCRLFData:asciiData crlfs:crlfs startOffset:0];
}

- (int)appendMixedAsciiCRLFData:(AsciiData *)asciiData
                           crlfs:(CTVector(int) *)crlfs
                     startOffset:(int)startOffset {
    int numLines = 0;
    int start = 0;
    const int width = self.currentGrid.size.width;
    const NSInteger count = CTVectorCount(crlfs);
    for (NSInteger i = 0; i < count + 1; i+=2) {
        const int control = (i < count) ? CTVectorGet(crlfs, i) : asciiData->length;
        if (start < startOffset) {
            start = MIN(startOffset, control + 2);
            if (start < startOffset || start > control) {
                continue;
            }
        }
        if (control > start) {
            ScreenChars screenChars = {
                .buffer = asciiData->screenChars->buffer + start,
                .length = control - start,
                .rendition = asciiData->screenChars->rendition,
                .protectedMode = asciiData->screenChars->protectedMode
            };
            AsciiData temp = {
                .buffer = asciiData->buffer + start,
                .length = control - start,
                .screenChars = &screenChars
            };
            numLines += temp.length / width;
            DLog(@"Append ascii data at %@: %.*s", VT100GridCoordDescription(self.currentGrid.cursor), temp.length, temp.buffer);
            [self terminalAppendAsciiData:&temp];
        }
        if (control < asciiData->length) {
            numLines += 1;
            [self terminalCarriageReturn];
            [self terminalLineFeed];
            DLog(@"Append CRLF");
        }
        DLog(@"Cursor now at %@", VT100GridCoordDescription(self.currentGrid.cursor));
        start = control + 2;
    }
    return numLines;
}

typedef struct {
    // Where the cursor would be after appending
    VT100GridCoord cursor;
    // How many tokens to append directly to line buffer
    int tokenCount;
    // How many characters of the last token to append directly to line buffer
    int characterCount;
    // (Over)estimate of the Number of raw lines
    int lineCount;
} VT100ScreenMutableStateAppendInfo;

- (VT100ScreenMutableStateAppendInfo)appendInfoForTokens:(NSArray<VT100Token *> *)tokens {
    VT100ScreenMutableStateAppendInfo info = { 0 };

    // Count how many lines will be appended.
    const int width = self.width;
    VT100GridCoord cursor = self.currentGrid.cursor;
    // A vector of threeples for each raw line in tokens: (token Index, offset into token, line length)
    CTVector(WrappedLineInfo) wrappedLineInfos;
    CTVectorCreate(&wrappedLineInfos, tokens.count * 25);

    DLog(@"Initial cursor at %@", VT100GridCoordDescription(cursor));

    int tokenIndex = 0;
    int lineCount = 0;
    for (VT100Token *token in tokens) {
        DLog(@"Begin token number %d", tokenIndex);
        WrappedLineInfo info = {
            .tokenIndex = tokenIndex
        };
        int start = 0;
        AsciiData *asciiData = token.asciiData;
        CTVector(int) *crlfs = token.crlfs;
        const NSInteger count = CTVectorCount(crlfs);
        lineCount += count;
        for (int j = 0; j < count + 2; j += 2) {
            int control = (j < count) ? CTVectorGet(crlfs, j) : asciiData->length;
            const int length = control - start;
            ITAssertWithMessage(length >= 0, @"length >= 0");
            DLog(@"Check range %@..≤%@ on segment %d/%@: %.*s", @(start), @(control), j, @(count + 1), length, asciiData->buffer + start);
            info.startOffset = start;
            info.startX = cursor.x;
            info.startY = cursor.y;
            if (length > 0) {
                if (cursor.x == width) {
                    cursor.x = 0;
                    cursor.y += 1;
                }

                ITAssertWithMessage(cursor.x >= 0, @"cursor.x >= 0");
                cursor.x += length;
                ITAssertWithMessage(cursor.x >= 0, @"cursor.x >= 0");
                cursor.y += cursor.x / width;
                cursor.x %= width;
                ITAssertWithMessage(cursor.x >= 0, @"cursor.x >= 0");

                if (cursor.x == 0) {
                    // Leave cursor in the right margin.
                    cursor.x = width;
                    cursor.y -= 1;
                }

                DLog(@"After text of length %@, cursor is at %@", @(length), VT100GridCoordDescription(cursor));
            }
            if (j < count) {
                cursor.y += 1;
                cursor.x = 0;
                DLog(@"After crlf, cursor is at %@", VT100GridCoordDescription(cursor));
            }
            info.length = length;
            info.endX = cursor.x;
            info.endY = cursor.y;
            info.hard = j < count;
            CTVectorAppend(&wrappedLineInfos, info);

            start = control + 2;
        }
        tokenIndex += 1;
    }

    const int cutoff = cursor.y - self.height + 1;
    info.tokenCount = -1;
    for (int j = CTVectorCount(&wrappedLineInfos) - 1; j >= 0; j--) {
        WrappedLineInfo wli = CTVectorGet(&wrappedLineInfos, j);
        if (wli.startY <= cutoff && wli.endY >= cutoff) {
            const int distanceToGrid = VT100GridCoordDistance(VT100GridCoordMake(wli.startX, wli.startY),
                                                              VT100GridCoordMake(0, cutoff),
                                                              width);
            info.tokenCount = wli.tokenIndex;
            info.characterCount = wli.startOffset + distanceToGrid;
            break;
        }
    }
    CTVectorDestroy(&wrappedLineInfos);
    info.cursor = cursor;
    info.lineCount = lineCount;
    return info;
}

- (void)terminalAppendMixedAsciiGang:(NSArray<VT100Token *> *)tokens {
    VT100Terminal *terminal = self.terminal;
    BOOL canTakeFastPath = (!_collectInputForPrinting &&
                            ![self shouldEvaluateTriggers] &&
                            ![self shouldConvertCharactersToGraphicsCharacterSetInTerminal:terminal] &&
                            !self.config.publishing &&
                            self.commandStartCoord.x == -1 &&
                            tokens.count > 0 &&
                            self.wraparoundMode &&
                            !self.ansi &&
                            !self.insert &&
                            self.currentGrid == self.primaryGrid &&
                            self.currentGrid.canTakeFastPath);
    if (!canTakeFastPath) {
        const int numLines = [self appendGangSlowPath:tokens];
        [self.currentGrid didAppendDWCFreeLines:numLines];
        DLog(@"Slow path done");
    } else {
        [self appendGangFastPath:tokens];
        DLog(@"Fast path done");
    }
}

- (void)appendGangFastPath:(NSArray<VT100Token *> *)tokens {
    if (tokens.count == 1 && tokens[0].asciiData->length < self.height * 2) {
        // Quick check if this is tiny.
        DLog(@"Take slow path for tiny data");
        [self appendGangSlowPath:tokens];
        return;
    }

    DLog(@"Begin fast path for tokens:\n%@", tokens);

    // Now check if it's big enough to really benefit.
    VT100Terminal *terminal = self.terminal;
    // Remove CR tokens. They are always safe to ignore. See the note in TokenArray about how
    // the TTY driver inserts spurious CRs.
    tokens = [tokens filteredArrayUsingBlock:^BOOL(VT100Token *token) {
        return token.type != VT100CC_CR;
    }];
    const VT100ScreenMutableStateAppendInfo info = [self appendInfoForTokens:tokens];
    const VT100GridCoord coord = info.cursor;
    if (coord.y < self.height * 2) {
        [self appendGangSlowPath:tokens];
        return;
    }

    ITAssertWithMessage(info.tokenCount >= 0, @"Negative token count. cursor=%d, height=%d, tokens=%@", coord.y, self.height, tokens);
    // Scroll the whole grid into the line buffer.
    // This does not drop from the line buffer. We'll do that at the end for better performance.
    [self.currentGrid fastPathScrollLinesAtAndAboveCursorIntoLineBuffer:self.linebuffer];

    // Append to line buffer, bypassing grid
    iTermExternalAttribute *ea = [terminal externalAttributes];
    screen_char_t continuation = [terminal defaultChar];
    continuation.code = EOL_SOFT;
    iTermImmutableMetadata metadata;
    iTermImmutableMetadataInit(&metadata,
                               self.currentGrid.currentDate,
                               NO,
                               ea ? [iTermUniformExternalAttributes withAttribute:ea] : nil,
                               iTermLineAttributeSingleWidth);
    [self.currentGrid setCursorWithoutInvalidatingDWCFreeLineCount:VT100GridCoordMake(0, 0)];

    const int lastTokenIndexToSendToLineBuffer = info.tokenCount;
    CTVector(iTermAppendItem) items;
    CTVectorCreate(&items, info.lineCount);

    DLog(@"Will begin building items to add to line buffer");
    const int width = self.width;
    for (int ti = 0; ti <= lastTokenIndexToSendToLineBuffer; ti++) {
        VT100Token *token = tokens[ti];

        CTVector(int) *crlfs = token.crlfs;
        AsciiData *asciiData = token.asciiData;
        int start = 0;
        const NSInteger count = CTVectorCount(crlfs);

        for (NSInteger i = 0; i < count + 2; i += 2) {
            const int control = (i < count) ? CTVectorGet(crlfs, i) : asciiData->length;
            ScreenChars screenChars = {
                .buffer = asciiData->screenChars->buffer + start,
                .length = control - start,
                .rendition = asciiData->screenChars->rendition,
                .protectedMode = asciiData->screenChars->protectedMode
            };
            BOOL stop = (ti == lastTokenIndexToSendToLineBuffer && control > info.characterCount);
            BOOL stoppedEarly = NO;
            if (stop) {
                const int remainder = (control - info.characterCount);
                screenChars.length -= remainder;
                stoppedEarly = remainder > 0;
            }
            const int eol = (stoppedEarly || i == count) ? EOL_SOFT : EOL_HARD;
            if (!stop || screenChars.length > 0) {
                iTermAppendItem item = {
                    .buffer = screenChars.buffer,
                    .length = screenChars.length,
                    .partial = eol == EOL_SOFT,
                    .metadata = metadata,
                    .continuation = continuation
                };
                // Don't append empty partials. That has no effect.
                if (!item.partial || item.length > 0) {
                    DLog(@"Append direct to line buffer %d chars starting with %.*s",
                         screenChars.length,
                         MIN(screenChars.length, 40),
                         asciiData->buffer + start);
                    CTVectorAppend(&items, item);
                }
            }
            if (stop) {
                break;
            }
            start = control + 2;
        }
    }
    [self.linebuffer appendLines:&items
                           width:width];
    CTVectorDestroy(&items);

    DLog(@"Append the rest to the grid starting at offset %d in token %d. The predicted cursor X location is %d",
         info.characterCount, info.tokenCount, coord.x);
    int startOffset = info.characterCount;
    for (int ti = info.tokenCount; ti < tokens.count; ti++) {
        VT100Token *token = tokens[ti];
        DLog(@"Append to grid: %.*s", token.asciiData->length - startOffset, token.asciiData->buffer + startOffset);
        [self appendMixedAsciiCRLFData:token.asciiData
                                 crlfs:token.crlfs
                           startOffset:startOffset];
        startOffset = 0;
    }

    // Drop excess lines and place cursor properly.
    if (!self.unlimitedScrollback) {
        const int numDropped = [self.linebuffer dropExcessLinesWithWidth:self.width];
        [self incrementOverflowBy:self.unlimitedScrollback ? 0 : numDropped];
    }
    [self.currentGrid setCursorWithoutInvalidatingDWCFreeLineCount:VT100GridCoordMake(coord.x, self.height - 1)];
}

- (int)appendGangSlowPath:(NSArray<VT100Token *> *)tokens {
    int numLines = 0;
    for (VT100Token *token in tokens) {
        numLines += [self appendMixedAsciiCRLFData:token.asciiData crlfs:token.crlfs startOffset:0];
    }
    return numLines;
}

- (void)terminalRingBell {
    DLog(@"begin");
    [self appendStringToTriggerLine:@"\a"];

    [self activateBell];

    if (self.config.loggingEnabled) {
        const screen_char_t foregroundColorCode = self.terminal.foregroundColorCode;
        const screen_char_t backgroundColorCode = self.terminal.backgroundColorCode;
        const BOOL atPrompt = _promptStateMachine.isAtPrompt;
        const NSStringEncoding encoding = self.terminal.encoding;
        id<iTermColorMapReading> colorMap = self.colorMapForLogging;
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"begin side-effect");
            [delegate screenDidAppendStringToCurrentLine:@"\a"
                                             isPlainText:NO
                                              foreground:foregroundColorCode
                                              background:backgroundColorCode
                                                atPrompt:atPrompt
                                                encoding:encoding
                                                colorMap:colorMap];
        } name:@"ring bell"];
    }
}

- (void)terminalBackspace {
    DLog(@"begin");
    const int cursorX = self.currentGrid.cursorX;
    const int cursorY = self.currentGrid.cursorY;

    [self backspace];

    if (self.commandStartCoord.x != -1 && (self.currentGrid.cursorX != cursorX ||
                                           self.currentGrid.cursorY != cursorY)) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)terminalAppendTabAtCursor:(BOOL)setBackgroundColors {
    DLog(@"begin");
    [self appendTabAtCursor:setBackgroundColors];
}

- (void)terminalCarriageReturn {
    DLog(@"begin");
    [self carriageReturn];
}

- (void)terminalLineFeed {
    DLog(@"begin");
    if (self.currentGrid.cursor.y == VT100GridRangeMax(self.currentGrid.scrollRegionRows) &&
        self.cursorOutsideLeftRightMargin) {
        DLog(@"Ignore linefeed/formfeed/index because cursor outside left-right margin.");
        return;
    }
    if (_promptStateMachine.isEchoingBackCommand && self.lastPromptMark.promptDetectedByTrigger) {
        [_promptStateMachine triggerDetectedCommandDidBeginExecution];
        [self commandDidEnd];
    }
    if (_collectInputForPrinting) {
        [self.printBuffer appendString:@"\n"];
    } else {
        // A line feed cancels a pending wrap, even when it scrolls, as in kitty and xterm.
        [self.currentGrid cancelPendingWrap];
        [self appendLineFeed];
    }
    [self clearTriggerLine];
}

- (void)terminalCursorLeft:(int)n {
    DLog(@"begin %@", @(n));
    [self cursorLeft:n];
}

- (void)terminalCursorDown:(int)n andToStartOfLine:(BOOL)toStart {
    DLog(@"begin n=%@ toStart=%@", @(n), @(toStart));
    [self cursorDown:n andToStartOfLine:toStart];
}

- (void)terminalCursorRight:(int)n {
    DLog(@"begin %@", @(n));
    [self cursorRight:n];
}

- (void)terminalCursorUp:(int)n andToStartOfLine:(BOOL)toStart {
    DLog(@"begin n=%@ toStart=%@", @(n), @(toStart));
    [self cursorUp:n andToStartOfLine:toStart];
}

// Some full-screen programs that don’t use the alternate screen buffer repaint by moving the cursor
// to the top of the screen and drawing over whatever was already there, destroying content the user
// can still see (for example, Claude Code does this on launch via CSI H followed by line erases).
// When such a program moves the cursor above the start of its output, before it has written any
// output of its own, scroll the visible screen into history first so that content is preserved,
// much as though it had sent CSI 2J, except that no kitty image with an id is freed.
//
// We gate on appendedTextSinceCommandExecuted (reset at FTCS C, set when text is appended or a
// kitty image is shown) rather than inspecting the grid, because the screen may still show
// leftover content from a previous command that also didn’t clear on exit (e.g. relaunching
// Claude Code). That leftover content needs to be preserved too, but it would make a grid-contents
// check wrongly conclude this command had already produced output. The flag reflects only what
// *this* command has drawn, so it stays correct across relaunches and naturally fires at most once
// per command (the program’s first draw sets it).
- (void)saveScreenToScrollbackIfCursorMovedAboveCommandOutput {
    if (![iTermAdvancedSettingsModel saveScrollbackWhenCursorMovesAbovePrompt]) {
        return;
    }
    if (self.terminalSoftAlternateScreenMode) {
        // The alternate screen has its own buffer; leave the main scrollback alone.
        return;
    }
    if (self.appendedTextSinceCommandExecuted) {
        // The running program has already drawn output. Scrolling the screen into history now would
        // displace that output, so leave it alone.
        return;
    }
    const VT100GridAbsCoord outputStart = self.startOfRunningCommandOutput;
    if (outputStart.x < 0) {
        // No shell integration / no command is running, so we don’t know where output begins.
        return;
    }
    // Grid row where the running command’s output begins. Negative if it’s already in scrollback.
    const long long outputStartRow = (outputStart.y -
                                      self.cumulativeScrollbackOverflow -
                                      self.numberOfScrollbackLines);
    if (self.currentGrid.cursor.y >= outputStartRow) {
        // The cursor is within or below the command’s output region, so there’s nothing of the
        // user’s above it to preserve.
        return;
    }
    [self eraseScreenKeepingKittyImages];
}

// Like saveScreenToScrollbackIfCursorMovedAboveCommandOutput, but anchored on folds instead of the
// running command's output, so it works WITHOUT shell integration. A fold is itself evidence of user
// content worth preserving: collapsed lines whose content lives only in the fold mark. When a program
// that doesn't use the alternate screen moves the cursor above an in-grid fold (e.g. Claude Code's
// launch-time CSI H) and then paints over it, the fold's cells get overwritten while its mark survives
// in the interval tree, leaving an orphaned unfold icon in the margin next to unrelated content. To
// avoid that we scroll the fold (and everything above it) into history first, where the mark stays
// valid at its absolute position.
//
// This needs none of the command-output path's shell-integration state: not startOfRunningCommandOutput
// (where output begins) and not appendedTextSinceCommandExecuted (whether this command has drawn, reset
// only at FTCS C). It is self-limiting instead: the first relocate moves the fold into history, so the
// fold is no longer in the grid and subsequent cursor moves no-op. That's why it's safe without the
// "has the program already drawn?" guard the command-output path uses to avoid disturbing a mid-run
// repaint.
//
// Why saveScreenToScrollbackIfCursorMovedAboveCommandOutput didn't already cover this, even with shell
// integration installed: its appendedTextSinceCommandExecuted gate. That flag is reset at FTCS C and
// set by the first character a program draws. Claude Code emits FTCS C, then draws its banner, and only
// THEN homes the cursor to repaint (confirmed in the launch byte stream: ]133;C, then the banner
// glyphs, then CSI H). So by the time the cursor moves up the flag is YES and that path returns,
// mistaking the launch-time takeover for a mid-run repaint it must not disturb. (It is additionally
// inert with no shell integration at all: startOfRunningCommandOutput stays at its (-1,-1) sentinel,
// set only at FTCS C, so the outputStart.x < 0 gate returns.) When it DOES fire it preserves folds
// fine: it scrolls via the same scrollWholeScreenUpIntoLineBuffer, and a fold mark rides into history
// at its absolute coordinate just like any other line. So the gap is only that it bails here, never
// that it mishandles a fold once it runs.
//
// This path makes folds first-class: it has no appendedText gate (it can't use one, and doesn't need
// one, per the self-limiting note above) and no shell-integration dependency, so it fires for Claude's
// draw-then-home sequence where the command-output path bails.
- (void)saveScreenToScrollbackIfCursorMovedAboveFold {
    // This runs on every cursor-positioning command, so it must be cheap. _bottommostFoldAbsLine is the
    // cached absolute line of the bottommost in-grid fold (or -1 for none); the interval tree is touched
    // only by the cold recompute below, and only when _foldCacheDirty was set by a fold create/unfold,
    // the scroll below, or a reflow.
    if (!_foldCacheDirty && _bottommostFoldAbsLine < 0) {
        // Cache is clean and there are no folds at all. The overwhelmingly common case.
        return;
    }
    if (![iTermAdvancedSettingsModel saveScrollbackWhenCursorMovesAbovePrompt]) {
        return;
    }
    if (self.terminalSoftAlternateScreenMode) {
        // The alternate screen has its own buffer; leave the main scrollback alone.
        return;
    }
    if (_foldCacheDirty) {
        // Recompute lazily, now that the screen state (grid size, scrollback) is fully settled. Doing
        // this in the mutating events themselves is fragile because some, like reflow, run mid-resize.
        [self recomputeBottommostFoldAbsLine];
        _foldCacheDirty = NO;
    }
    if (_bottommostFoldAbsLine < 0) {
        return;
    }
    const long long gridTopAbs = self.cumulativeScrollbackOverflow + self.numberOfScrollbackLines;
    if (_bottommostFoldAbsLine < gridTopAbs) {
        // The bottommost fold is in history, not the addressable grid, so there's nothing to preserve.
        // Do NOT reset the cache: absolute coordinates are stable when a line moves between the line
        // buffer and the grid, so if a later operation pops the fold's line back into the grid this
        // same comparison detects it with no invalidation needed.
        return;
    }
    const int bottommostFoldRow = (int)(_bottommostFoldAbsLine - gridTopAbs);
    if (self.currentGrid.cursor.y > bottommostFoldRow) {
        // The cursor is below the bottommost fold, so they coexist and a repaint below it is harmless.
        return;
    }
    // Scroll the fold (and everything above it) into history. Mirrors the accounting in
    // scrollScreenIntoHistory; the fold mark rides along at its absolute position and stays valid.
    // A kitty image that starts on or above the fold's row goes into history whole with it, so the
    // rows it covers below the fold go too, up to a screen's height. An image that would still
    // reach the screen after a screen's height of rows has moved, because it extends below the
    // screen's last row, is deleted as if it had scrolled out of history, as when the screen is
    // saved above a command's output.
    iTermKittyImageController *kittyStore = self.kittyImageController;
    const long long lastKittyImageLine = [kittyStore lastLineOfPlacementsStartingAtOrAbove:_bottommostFoldAbsLine];
    const long long rowsThroughKittyImages = MIN((long long)self.currentGrid.size.height,
                                                 lastKittyImageLine - gridTopAbs + 1);
    const int linesToScroll = (int)MAX((long long)bottommostFoldRow + 1, rowsThroughKittyImages);
    for (int i = 0; i < linesToScroll; i++) {
        [self incrementOverflowBy:[self.currentGrid scrollWholeScreenUpIntoLineBuffer:self.linebuffer
                                                                  unlimitedScrollback:self.unlimitedScrollback]];
    }
    [kittyStore removePlacementsStartingAtOrAbove:_bottommostFoldAbsLine
                                  endingAtOrBelow:self.kittyScreenTopAbsLine];
    // The fold (and any above it) is now in history. Recompute on the next cursor move.
    _foldCacheDirty = YES;
    [self setNeedsRedraw];
}

- (void)terminalMoveCursorToX:(int)x y:(int)y {
    DLog(@"begin x=%@ y=%@", @(x), @(y));
    [self cursorToX:x Y:y];
    [self saveScreenToScrollbackIfCursorMovedAboveCommandOutput];
    [self saveScreenToScrollbackIfCursorMovedAboveFold];
    [self clearTriggerLine];
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

// This is a complicated little mess.
// In issue 10206 we see that the cursor is drawn while hidden on every keystroke. The reason is that
// emacs hides the cursor, resets blink, and then shows the cursor. The blink reset used to pause and
// sync because it's reportable state (using VT100CSI_DECRQM_DEC).
// That was dumb because it didn't do anything 99% of the time (emacs never turns blink on, it just
// repeatedly turns it off). To avoid the unnecessary syncs and undesirable ill-timed draws, we don't
// want to pause & sync when mutating reportable state. Instead, pause and sync before sending a
// report becuse reports are pretty rare compared to decset and friends.
//
// All reports go through -terminalShouldSendReport: (or the coalescible variant).
// I know this because any that don't will break tmux integration.
//
// When you get a report, roll back the token (so it will be executed again later) and pause. Force
// a sync and unpause so the report goes through on re-execution.
//
// Coalescing (issue 13013): a report whose value the mutation thread owns uses
// -terminalShouldSendCoalescibleReport:. Currently that's OSC 4 color queries (which read the
// mutation-thread colorMap) and device status reports such as CSI 6 n cursor position (which read
// the mutation-thread grid cursor); both read constant or mutation-owned state that is always
// current at token-execution time. Its sync arms the executor's reportsMaySkipSync flag, which stays
// armed across a run of such reports so a burst (e.g. herdr querying all 256 palette colors on
// focus, or a program that pipelines many CSI 6 n queries) pays one sync, not one per query. Any
// state side effect scheduled in the interim disarms it (see TokenExecutor.addSideEffect/
// addDeferredSideEffect/setSideEffectFlag and addUnmanagedPausedSideEffect - the state-mutating
// paths, including cursor movement's redraw side effect, all funnel through those), forcing the next
// coalescible report to re-sync. Report-send side effects use addReportSideEffect so they don't
// disarm it.
//
// IMPORTANT: reports that read main-thread-mirrored state (the config snapshot: cell size, backing
// scale, window/grid size) must NOT be coalescible. That state is refreshed only by a sync running
// -updateConfigurationFields, and a change to it (e.g. dragging to a display with a different
// backing scale) schedules no mutation-queue side effect, so it would never disarm the flag and a
// skipped sync would report a stale value. Those reports use the plain -terminalShouldSendReport:,
// which always syncs.
//
// Some reports are OK to send for a tmux integration client: those that tmux itself is known not
// to catch.
- (BOOL)terminalShouldSendReport:(BOOL)tmuxAllowed {
    return [self shouldSendReport:tmuxAllowed coalescible:NO];
}

- (BOOL)terminalShouldSendCoalescibleReport:(BOOL)tmuxAllowed {
    return [self shouldSendReport:tmuxAllowed coalescible:YES];
}

- (BOOL)shouldSendReport:(BOOL)tmuxAllowed coalescible:(BOOL)coalescible {
    DLog(@"begin coalescible=%@", @(coalescible));
    if (!tmuxAllowed && self.config.isTmuxClient) {
        DLog(@"no - is tmux client");
        return NO;
    }
    // The one-shot handles the rolled-back report token re-executing after its
    // sync. It applies to EVERY report, so non-coalescible reports (device
    // attributes, cell size, ...) still get delivered. Checked first and consumed
    // here so a run's leftover cannot leak to the next report. This does NOT
    // depend on the coalescing flag, so an interleaved state side effect that
    // disarms coalescing cannot livelock the re-execution.
    if (self.allowNextReport) {
        DLog(@"Allowing the re-executed report to go through");
        self.allowNextReport = NO;
        return YES;
    }
    if (coalescible && self.tokenExecutor.reportsMaySkipSync) {
        // A joined sync already happened and no state side effect has been
        // scheduled since, so a mutation-thread-owned value (colorMap for OSC 4,
        // the grid cursor for CSI 6 n) reflects current state. Let it through
        // without another sync. This is what collapses herdr's 256-color palette
        // query burst, or a pipelined run of cursor-position queries, to a single
        // sync.
        DLog(@"Allowing coalescible report to go through without a new sync");
        return YES;
    }
    DLog(@"Will send a report. Rollback and pause");
    self.reportSyncCount = self.reportSyncCount + 1;
    [self.tokenExecutor rollBackCurrentToken];
    iTermTokenExecutorUnpauser *unpauser = [self.tokenExecutor pauseWithReason:@"Send report"];
    const BOOL arm = coalescible;
    __weak __typeof(self) weakSelf = self;
    // Urgent because it holds a pause and the program is blocked waiting for the
    // reply. In a background session a batched sync would wait out most of a
    // second. Issue 13271.
    [self addUrgentJoinedSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"Synced; allow the re-executed report and (if coalescible) arm skip-sync");
        // Allow the rolled-back token to send when it re-executes.
        weakSelf.allowNextReport = YES;
        if (arm) {
            // Armed after the joined side effect flushed everything queued before
            // it, so the main thread has applied all prior mutations. Only
            // coalescible reports arm; a non-coalescible report never lets a later
            // report skip its sync.
            [weakSelf.tokenExecutor armReportsMaySkipSync];
        }
        [unpauser unpause];
    } name:@"should send report"];
    DLog(@"Decline report");
    return NO;
}

- (void)terminalReportVariableNamed:(NSString *)variable {
    DLog(@"begin %@", variable);
    [self willSendReport];
    __weak __typeof(self) weakSelf = self;
    [self addReportSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenReportVariableNamed:variable];
        [weakSelf didSendReport:delegate];
    } name:@"report variable"];
}

- (VT100OutputOptionalDeviceAttributes)terminalOptionalDeviceAttributes {
    return (VT100OutputOptionalDeviceAttributes) {
        .osc52 = self.config.osc52
    };
}

- (void)terminalSendReport:(NSData *)report {
    DLog(@"begin %@", report);
    if (self.config.isTmuxClient) {
        DLog(@"Not sending report for tmux client");
        return;
    }
    [self sendReport:report];
}

- (void)terminalSendReportAllowedInTmux:(NSData *)report {
    DLog(@"begin %@", report);
    [self sendReport:report];
}

- (void)sendReport:(NSData *)report {
    if (!report) {
        return;
    }
    DLog(@"report %@", [report stringWithEncoding:NSUTF8StringEncoding]);
    [self willSendReport];
    __weak __typeof(self) weakSelf = self;
    [self addReportSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenSendReportData:report];
        [weakSelf didSendReport:delegate];
    } name:@"send report"];
}

- (void)terminalSendOSC4Report:(NSData *)report {
    DLog(@"begin OSC 4 report %@", report);
    if (!report) {
        return;
    }
    if (!self.config.isTmuxClient) {
        DLog(@"non-tmux");
        // Non-tmux: use normal report path
        [self terminalSendReport:report];
        return;
    }
    DLog(@"Sending report");
    // tmux: dispatch to session for tmux-specific handling (3.6+)
    [self willSendReport];
    __weak __typeof(self) weakSelf = self;
    [self addReportSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenSendTmuxOSC4Report:report];
        [weakSelf didSendReport:delegate];
    } name:@"OSC 4 tmux report"];
}

- (void)terminalSetLineAttribute:(iTermLineAttribute)attr {
    DLog(@"begin");
    const int y = self.currentGrid.cursorY;
    const int width = self.currentGrid.size.width;
    VT100LineInfo *lineInfo = [self.currentGrid lineInfoAtLineNumber:y];
    iTermLineAttribute oldAttr = lineInfo.metadata.lineAttribute;

    if (iTermLineAttributeIsDoubleWidth(oldAttr) == iTermLineAttributeIsDoubleWidth(attr)) {
        // Same width class (e.g., doubleWidth → doubleHeightTop). Just update the flag.
        iTermMetadata metadata = lineInfo.metadata;
        metadata.lineAttribute = attr;
        lineInfo.metadata = metadata;
        if (oldAttr != attr) {
            // The screen_char_t contents are unchanged, but the row build bakes
            // lineAttribute into the glyph keys (top-half vs bottom-half glyph
            // selection for double-height lines), so a DHL-top → DHL-bottom (or
            // DWL → DHL) transition changes what is drawn. markLineDidChange: marks
            // the line dirty (so copyDirtyFromGrid: copies the changed metadata into
            // the immutable grid the renderer reads) and bumps the content generation.
            [self.currentGrid markLineDidChange:y];
        }
        return;
    }

    screen_char_t *line = [self.currentGrid screenCharsAtLineNumber:y];
    const int oldCursorX = self.currentGrid.cursorX;
    int newCursorX;
    // Cells cleared to the default character get its external attribute (dual-mode colors), as
    // other clears do. The other external attributes move with their cells.
    const screen_char_t defaultChar = [self.currentGrid defaultChar];
    iTermExternalAttribute *fillEA = [self.currentGrid externalAttributeForFillChar:&defaultChar];

    if (iTermLineAttributeIsDoubleWidth(attr)) {
        // Expanding: normal → double-width.
        // Take the first width/2 characters, interleave DWL_SPACERs.
        const int effectiveWidth = width / 2;
        // Find the actual content length (skip trailing nulls).
        int contentLen = 0;
        for (int i = effectiveWidth - 1; i >= 0; i--) {
            if (line[i].code != 0 || line[i].complexChar) {
                contentLen = i + 1;
                break;
            }
        }
        // Clear positions beyond where expanded content will go.
        const screen_char_t blank = defaultChar;
        for (int i = contentLen * 2; i < width; i++) {
            line[i] = blank;
        }
        // Expand in-place (works backwards to avoid overwriting source data).
        ScreenCharExpandWithDWLSpacers(line, line, contentLen);
        [[lineInfo externalAttributesCreatingIfNeeded:fillEA != nil] expandForDoubleWidthWithContentLength:contentLen
                                                                                                     width:width
                                                                                                      fill:fillEA];
        // Cursor stays over the same character, which is now twice as wide.
        // If it was in the right half of the line, clamp to the right margin.
        newCursorX = MIN(oldCursorX * 2, width - 1);
    } else {
        // Compacting: double-width → normal.
        // Compact in-place (works forwards, safe since dest <= source).
        const int effectiveWidth = width / 2;
        ScreenCharCompactRemovingDWLSpacers(line, line, width);
        // Fill the rest with blanks.
        const screen_char_t blank = defaultChar;
        for (int i = effectiveWidth; i < width; i++) {
            line[i] = blank;
        }
        [[lineInfo externalAttributesCreatingIfNeeded:fillEA != nil] compactFromDoubleWidthWithWidth:width
                                                                                                fill:fillEA];
        newCursorX = oldCursorX / 2;
    }

    iTermMetadata metadata = lineInfo.metadata;
    metadata.lineAttribute = attr;
    lineInfo.metadata = metadata;
    // The in-place cell rewrite and lineAttribute change above are direct
    // line/cell mutations that bypass the grid's dirtying; markLineDidChange:
    // dirties the line (so copyDirtyFromGrid: copies it into the immutable grid)
    // and bumps the content generation. setCursor: below only bumps when the cursor
    // actually moves (it may not, e.g. at column 0), so it cannot be relied on here.
    [self.currentGrid markLineDidChange:y];
    [self.currentGrid setCursor:VT100GridCoordMake(newCursorX, y)];
}

- (void)terminalShowTestPattern {
    DLog(@"begin");
    screen_char_t ch = [self.currentGrid defaultChar];
    ch.code = 'E';
    [self.currentGrid setCharsFrom:VT100GridCoordMake(0, 0)
                                to:VT100GridCoordMake(self.currentGrid.size.width - 1,
                                                      self.currentGrid.size.height - 1)
                            toChar:ch
                externalAttributes:nil];
    [self.currentGrid resetScrollRegions];
    self.currentGrid.cursor = VT100GridCoordMake(0, 0);
}

- (int)terminalRelativeCursorX {
    DLog(@"begin");
    return self.currentGrid.pendingWrapAwareCursorX - self.currentGrid.leftMargin + 1;
}

- (int)terminalRelativeCursorY {
    DLog(@"begin");
    return self.currentGrid.cursorY - self.currentGrid.topMargin + 1;
}

- (void)terminalSetScrollRegionTop:(int)top bottom:(int)bottom {
    DLog(@"begin top=%@ bottom=%@", @(top), @(bottom));
    [self setScrollRegionTop:top bottom:bottom];
}

- (void)terminalEraseInDisplayBeforeCursor:(BOOL)before afterCursor:(BOOL)after {
    DLog(@"begin before=%@ after=%@", @(before), @(after));
    const BOOL clearsScreen = after && (before || (self.currentGrid.cursorX == 0 &&
                                                   self.currentGrid.cursorY == 0));
    if (clearsScreen) {
        [self performTmuxScreenClear:^{
            [self eraseInDisplayBeforeCursor:before afterCursor:after decProtect:NO];
        }];
    } else {
        [self eraseInDisplayBeforeCursor:before afterCursor:after decProtect:NO];
    }
}

- (void)terminalEraseLineBeforeCursor:(BOOL)before afterCursor:(BOOL)after {
    DLog(@"begin before=%@ after=%@", @(before), @(after));
    [self eraseLineBeforeCursor:before afterCursor:after decProtect:NO];
}

- (void)terminalSetTabStopAtCursor {
    DLog(@"begin");
    [self setTabStopAtCursor];
}

- (void)terminalReverseIndex {
    DLog(@"begin");
    [self reverseIndex];
}

- (void)terminalForwardIndex {
    DLog(@"begin");
    [self forwardIndex];
}

- (void)terminalBackIndex {
    DLog(@"begin");
    [self backIndex];
}

- (void)terminalWillResetForControlSequence {
    _resetIsForControlSequence = YES;
}

- (void)terminalResetPreservingPrompt:(BOOL)preservePrompt modifyContent:(BOOL)modifyContent {
    DLog(@"begin preservePrompt=%@ modifyContent=%@", @(preservePrompt), @(modifyContent));
    [self invalidatePendingPromptState];
    [self resetPreservingPrompt:preservePrompt modifyContent:modifyContent];
}

- (void)terminalDidReset {
    [self invalidatePendingPromptState];
    // Treat the next title of each kind as a change rather than reason about
    // what a reset does to the displayed titles.
    _lastWindowTitle = nil;
    _lastIconTitle = nil;
    _lastSubtitle = nil;
    self.progress = VT100ScreenProgressStopped;
    self.progressGeneration += 1;
    const NSInteger generation = self.progressGeneration;
    [self addDeferredSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenProgressWasResetWithGeneration:generation];
    } name:@"progress was reset"];
}

// Centralized cleanup for OSC 133 in-flight state. Called from the FTCS
// boundaries that close a prompt cycle (C / D / abort) and from terminal
// reset paths (RIS / soft reset / preserve-prompt reset). Leaves
// `lastPromptLine` alone — that's used by other paths to find a finished
// mark — and only clears state that's meaningful only across an open
// non-initial prompt or an A→B window.
- (void)invalidatePendingPromptState {
    self.currentPromptKind = VT100PromptKindInitial;
    self.pendingNonInitialPromptStart = nil;
    self.primaryPromptAwaitingCommandStart = NO;
}

- (void)terminalSetCursorType:(ITermCursorType)cursorType {
    DLog(@"begin cursorType=%@", @(cursorType));
    if (self.currentGrid.cursor.x < self.currentGrid.size.width) {
        // Redraw-only: the cursor SHAPE is not part of -[VT100Grid encode:], so use
        // the non-bumping dirty. A bumping dirty would re-save the whole grid every
        // time an app toggles cursor style (vim, vi-mode shells do this constantly).
        [self.currentGrid markCharDirtyForRedrawAt:self.currentGrid.cursor];
    }
    // Use a deferred side effect because the delegate doesn't do anything very important here and
    // programs like changing the cursor type all the time.
    [self addDeferredSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"begin side-effect");
        [delegate screenSetCursorType:cursorType];
    } name:@"set cursor type"];
}

- (void)terminalSetCursorBlinking:(BOOL)blinking {
    DLog(@"begin blinking=%@", @(blinking));
    if (!self.config.terminalCanChangeBlink) {
        DLog(@"not allowed");
        return;
    }
    [self addDeferredSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenSetCursorBlinking:blinking];
    } name:@"set cursor blinking"];
}

- (iTermPromise<NSNumber *> *)terminalCursorIsBlinkingPromise {
    DLog(@"begin");
    // Pause to avoid processing any more tokens since this is used for a report.
    dispatch_queue_t queue = _queue;
    return [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
        DLog(@"will add side effect");
        [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
            DLog(@"begin side-effect");
            const BOOL value = [delegate screenCursorIsBlinking];
            DLog(@"value=%@", @(value));
            // VT100Terminal is blithely unaware of dispatch queues so make sure to give it a result
            // on the queue it expects to run on.
            dispatch_async(queue, ^{
                DLog(@"fulfill");
                [seal fulfill:@(value)];
                [unpauser unpause];
            });
        } name:@"cursor is blinking promise"];
    }];
}

- (void)terminalGetCursorInfoWithCompletion:(void (^)(ITermCursorType type, BOOL blinking))completion {
    DLog(@"begin");
    // Pause to avoid processing any more tokens since this is used for a report.
    dispatch_queue_t queue = _queue;
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"begin side-effect");
        ITermCursorType type = CURSOR_BOX;
        BOOL blinking = YES;
        [delegate screenGetCursorType:&type blinking:&blinking];
        DLog(@"type=%@ blinking=%@", @(type), @(blinking));
        dispatch_async(queue, ^{
            DLog(@"fulfill");
            completion(type, blinking);
            [unpauser unpause];
        });
    } name:@"get cursor info"];
}

- (void)terminalResetCursorTypeAndBlink {
    DLog(@"begin");
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"begin side-effect");
        [delegate screenResetCursorTypeAndBlink];
    } name:@"reset cursor type and blink"];
}

- (BOOL)terminalLineDrawingFlagForCharset:(int)charset {
    DLog(@"begin charset=%@", @(charset));
    return [self.charsetUsesLineDrawingMode containsObject:@(charset)];
}

- (void)terminalRemoveTabStops {
    DLog(@"begin");
    [self.tabStops removeAllObjects];
    DLog(@"Tabstops are now %@", self.tabStops);
}

- (void)terminalSetWidth:(int)width
          preserveScreen:(BOOL)preserveScreen
           updateRegions:(BOOL)updateRegions
            moveCursorTo:(VT100GridCoord)newCursorCoord
              completion:(void (^)(void))completion {
    DLog(@"begin width=%@ preserveScreen=%@ updateRegions=%@ newCursorCoord=%@",
         @(width), @(preserveScreen), @(updateRegions), VT100GridCoordDescription(newCursorCoord));
    __weak __typeof(self) weakSelf = self;
    const int height = self.currentGrid.size.height;
    dispatch_queue_t queue = _queue;
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate,
                                         iTermTokenExecutorUnpauser * _Nonnull unpauser) {
        DLog(@"side effect starts");
        const BOOL shouldResize = ([delegate screenShouldInitiateWindowResize] == PTYSessionResizePermissionAllowed &&
                                   ![delegate screenWindowIsFullscreen]);
        if (shouldResize) {
            DLog(@"shouldResize is true");
            [delegate screenResizeToWidth:width
                                   height:height];
        }
        dispatch_async(queue, ^{
            DLog(@"begin async");
            __strong __typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                DLog(@"strongSelf is nil");
                [unpauser unpause];
                if (completion) {
                    completion();
                }
                return;
            }
            [strongSelf finishAfterResizing:shouldResize
                             preserveScreen:preserveScreen
                              updateRegions:updateRegions
                               moveCursorTo:newCursorCoord
                                   delegate:delegate
                                 completion:^{
                DLog(@"completed");
                if (completion) {
                    completion();
                }
                [unpauser unpause];
            }];
        });
    } name:@"set width"];
}

- (void)terminalSetRows:(int)rows andColumns:(int)columns {
    DLog(@"begin rows=%@ columns=%@", @(rows), @(columns));
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate,
                                         iTermTokenExecutorUnpauser * _Nonnull unpauser) {
        [delegate screenSetSize:VT100GridSizeMake(rows, columns)];
        [unpauser unpause];
    } name:@"set rows/columns"];
}

// This runs on the mutation queue.
- (void)finishAfterResizing:(BOOL)didResize
             preserveScreen:(BOOL)preserveScreen
              updateRegions:(BOOL)updateRegions
               moveCursorTo:(VT100GridCoord)newCursorCoord
                   delegate:(id<VT100ScreenDelegate>)delegate
                 completion:(void (^)(void))completion {
    DLog(@"begin didResize=%@ preserveScreen=%@ updateRegions=%@ newCursorCoord=%@",
         @(didResize), @(preserveScreen), @(updateRegions),
         VT100GridCoordDescription(newCursorCoord));;
    if (didResize && !preserveScreen) {
        DLog(@"erase screen");
        [self performBlockWithoutTriggers:^{
            [self eraseInDisplayBeforeCursor:YES afterCursor:YES decProtect:NO];  // erase the screen
        }];
        self.currentGrid.cursorX = 0;
        self.currentGrid.cursorY = 0;
    }
    if (updateRegions) {
        DLog(@"reset regions");
        [self setUseColumnScrollRegion:NO];
        [self setLeftMargin:0 rightMargin:self.width - 1];
        [self setScrollRegionTop:0
                          bottom:self.height - 1];
    }
    if (newCursorCoord.x >= 0 && newCursorCoord.y >= 0) {
        DLog(@"move cursor");
        [self cursorToX:newCursorCoord.x];
        [self clearTriggerLine];
        [self cursorToY:newCursorCoord.y];
        [self clearTriggerLine];
    }
    if (completion) {
        DLog(@"Invoke completion block");
        completion();
    }
    DLog(@"done");
}

- (void)terminalSetUseColumnScrollRegion:(BOOL)use {
    DLog(@"begin use=%@", @(use));
    [self setUseColumnScrollRegion:use];
}

- (void)terminalSetLeftMargin:(int)scrollLeft rightMargin:(int)scrollRight {
    DLog(@"begin scrollLeft=%@ scrollRight=%@", @(scrollLeft), @(scrollRight));
    [self setLeftMargin:scrollLeft rightMargin:scrollRight];
}

- (void)terminalSetCursorX:(int)x {
    DLog(@"begin %@", @(x));
    [self cursorToX:x];
    [self clearTriggerLine];
}

- (void)terminalSetCursorY:(int)y {
    DLog(@"begin %@", @(y));
    [self cursorToY:y];
    [self clearTriggerLine];
}

- (void)terminalRemoveTabStopAtCursor {
    DLog(@"begin");
    [self removeTabStopAtCursor];
}

- (void)terminalBackTab:(int)n {
    DLog(@"begin %@", @(n));
    [self backTab:n];
}

- (void)terminalAdvanceCursorPastLastColumn {
    DLog(@"begin");
    [self advanceCursorPastLastColumn];
}

- (void)terminalEraseCharactersAfterCursor:(int)j {
    DLog(@"begin %@", @(j));
    [self eraseCharactersAfterCursor:j];
}

- (void)terminalPrintBuffer {
    DLog(@"begin");
    if (self.printBuffer.length == 0) {
        DLog(@"empty buffer");
        return;
    }
    NSString *string = [self.printBuffer copy];
    DLog(@"string is: %@", string);
    self.printBuffer = nil;
    _collectInputForPrinting = NO;
    // Pause so that attributes like colors don't change until printing (which is async) can begin.
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"begin side-effect");
        [delegate screenPrintStringIfAllowed:string completion:^{
            DLog(@"unpause");
            [unpauser unpause];
        }];
    } name:@"print buffer"];
}

- (void)terminalPrintScreen {
    DLog(@"begin");
    // Print out the whole screen
    self.printBuffer = nil;
    _collectInputForPrinting = NO;

    // Pause so we print the current state and not future updates.
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"begin side-effect");
        [delegate screenPrintVisibleAreaIfAllowed];
        [unpauser unpause];
    } name:@"print screen"];
}

- (void)terminalBeginRedirectingToPrintBuffer {
    DLog(@"begin");
    if (!self.config.printingAllowed) {
        DLog(@"disallowed");
        return;
    }
    DLog(@"allowed");
    // allocate a string for the stuff to be printed
    self.printBuffer = [[NSMutableString alloc] init];
    _collectInputForPrinting = YES;
}

// A program can set the title as fast as it can write. Title changes with no
// other side effect between them share one batch and one side effect, so a
// flood of them costs the main thread one title update (and at most one
// working directory fetch) per side-effect pass rather than one per
// sequence. A change never joins a batch that has another side effect behind
// it, which would move it ahead of that side effect.
//
// A change may join a batch after its side effect started running, so the
// main thread can see it before syncing state the mutation thread changed
// just before it. That is safe because applying a title update reads nothing
// from the screen.
//
// `immediate` means the change must not wait for a deferred side-effect pass,
// as with a working directory request, which used to be its own immediate
// side effect.
//
// `expedite` means the change alters a visible title, so it should not wait
// out a hidden session's batching. See -[TokenExecutor expediteForTitleChange].
- (void)updateTitles:(void (^)(iTermTitleUpdate *update))block
           immediate:(BOOL)immediate
            expedite:(BOOL)expedite {
    if (_titleBatch &&
        (_titleBatchIsImmediate || !immediate) &&
        self.tokenExecutor.sideEffectSerial == _titleBatchSideEffectSerial &&
        [_titleBatch addUpdate:block]) {
        // This changes state the main thread reads, like adding a side
        // effect would.
        [self.tokenExecutor noteStateSideEffectScheduled];
        [self expediteTitleChangeIfNeeded:expedite];
        return;
    }
    iTermTitleBatch *batch = [[iTermTitleBatch alloc] init];
    // A new batch is never taken yet.
    const BOOL added = [batch addUpdate:block];
    assert(added);
    const int64_t serialBefore = self.tokenExecutor.sideEffectSerial;
    __weak __typeof(self) weakSelf = self;
    void (^task)(void) = ^{
        // Take the update even without a delegate so the batch closes and
        // stops collecting changes.
        iTermTitleUpdate *update = [batch take];
        [weakSelf performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [weakSelf applyTitleUpdate:update delegate:delegate];
        } name:@"update titles"];
    };
    if (immediate) {
        [self.tokenExecutor addSideEffect:task];
    } else {
        // Deferred because we don't want to redraw at this moment. It is
        // often while/just after drawing a prompt and users hate when it
        // draws twice either during the prompt or just after entering a
        // command at the prompt.
        [self.tokenExecutor addDeferredSideEffect:task];
    }
    const int64_t serialAfter = self.tokenExecutor.sideEffectSerial;
    // If another side effect was added at the same moment, this one may not
    // be the last, so the next change starts a new batch.
    _titleBatch = (serialAfter == serialBefore + 1) ? batch : nil;
    _titleBatchSideEffectSerial = serialAfter;
    _titleBatchIsImmediate = immediate;
    [self expediteTitleChangeIfNeeded:expedite];
}

// A change that joined a batch needs this as much as one that started a
// batch: the batch may have started with a title that changed nothing.
- (void)expediteTitleChangeIfNeeded:(BOOL)expedite {
    if (!expedite || !self.config.allowTitleSetting) {
        return;
    }
    [self.tokenExecutor expediteForTitleChange];
}

// Main thread, in a side effect.
- (void)applyTitleUpdate:(iTermTitleUpdate *)update
                delegate:(id<VT100ScreenDelegate>)delegate {
    DLog(@"begin side-effect");
    if (update.setsWindowTitle || update.setsIconTitle || update.setsSubtitle) {
        if ([delegate screenAllowTitleSetting]) {
            if (update.setsWindowTitle) {
                DLog(@"calling screenSetWindowTitle:%@", update.windowTitle);
                [delegate screenSetWindowTitle:update.windowTitle];
            }
            if (update.setsIconTitle) {
                [delegate screenSetIconName:update.iconTitle];
            }
            if (update.setsSubtitle) {
                [delegate screenSetSubtitle:update.subtitle];
            }
        }
    }
    if (update.pollsLocalDirectoryOnly) {
        [delegate screenPollLocalDirectoryOnly];
    }
    [self fetchWorkingDirectoryWithDelegate:delegate
                                    fetches:update.directoryFetches
                                     pushed:YES];
}

- (void)terminalSetWindowTitle:(NSString *)title {
    DLog(@"begin %@", title);
    const BOOL changed = ![NSObject object:title isEqualToObject:_lastWindowTitle];
    _lastWindowTitle = [title copy];

    // If you know to use RemoteHost then assume you also use CurrentDirectory. Innocent window title
    // changes shouldn't override CurrentDirectory.
    if ([self remoteHostOnLine:self.numberOfScrollbackLines + self.height]) {
        DLog(@"Already have a remote host so not updating working directory because of title change");
        [self updateTitles:^(iTermTitleUpdate *update) {
            [update changeWindowTitle:title];
        } immediate:NO expedite:changed];
        return;
    }
    // If OSC 7 or shell integration has provided working directory updates, don't update the
    // interval tree or shell history from window title changes. This prevents the local pwd from
    // overwriting the remote directory when SSHed with a shell like fish that sends OSC 7 without
    // a hostname. However, we still poll for the local directory so it can be used when creating
    // new sessions that reuse the previous pwd.
    if (self.shouldExpectWorkingDirectoryUpdates) {
        DLog(@"Shell integration/OSC 7 is providing working directory updates, polling local directory only");
        [self updateTitles:^(iTermTitleUpdate *update) {
            [update changeWindowTitle:title];
            [update pollLocalDirectoryOnly];
        } immediate:YES expedite:changed];
        return;
    }
    DLog(@"Don't have a remote host, so changing working directory");
    // TODO: There's a bug here where remote host can scroll off the end of history, causing the
    // working directory to come from PTYTask (which is what happens when nil is passed here).
    //
    // NOTE: Even though this is kind of a pull, it happens at a good
    // enough rate (not too common, not too rare when part of a prompt)
    // that I'm comfortable calling it a push. I want it to do things like
    // update the list of recently used directories.
    const long long absLine = self.lineNumberOfCursor + self.cumulativeScrollbackOverflow;
    if ([self workingDirectoryLineForAbsLine:absLine] < 0) {
        [self updateTitles:^(iTermTitleUpdate *update) {
            [update changeWindowTitle:title];
        } immediate:NO expedite:changed];
        return;
    }
    id<iTermOrderedToken> token = [self.setWorkingDirectoryOrderEnforcer newToken];
    [self updateTitles:^(iTermTitleUpdate *update) {
        [update changeWindowTitle:title];
        [update fetchWorkingDirectoryOnAbsLine:absLine token:token];
    } immediate:YES expedite:changed];
}

- (void)terminalSetIconTitle:(NSString *)title {
    DLog(@"begin %@", title);
    const BOOL changed = ![NSObject object:title isEqualToObject:_lastIconTitle];
    _lastIconTitle = [title copy];
    [self updateTitles:^(iTermTitleUpdate *update) {
        [update changeIconTitle:title];
    } immediate:NO expedite:changed];
}

- (void)terminalSetSubtitle:(NSString *)subtitle {
    DLog(@"begin %@", subtitle);
    const BOOL changed = ![NSObject object:subtitle isEqualToObject:_lastSubtitle];
    _lastSubtitle = [subtitle copy];
    [self updateTitles:^(iTermTitleUpdate *update) {
        [update changeSubtitle:subtitle];
    } immediate:NO expedite:changed];
}

- (void)terminalCopyStringToPasteboard:(NSString *)string {
    DLog(@"begin %@", string);
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenCopyStringToPasteboard:string];
    } name:@"copy string to pasteboard"];
}

- (void)terminalReportPasteboard:(NSString *)pasteboard {
    DLog(@"begin");
    [self willSendReport];
    __weak __typeof(self) weakSelf = self;
    [self addPausedReportSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"running");
        [delegate screenReportPasteboard:pasteboard completion:^{
            DLog(@"unpausing");
            [unpauser unpause];
            [weakSelf didSendReport:delegate];
        }];
    } name:@"report pasteboard"];
}

- (void)terminalBeginCopyToPasteboard {
    DLog(@"begin");
    if (self.config.clipboardAccessAllowed) {
        DLog(@"allowed");
        self.pasteboardString = [[NSMutableString alloc] init];
    }
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenTerminalAttemptedPasteboardAccess];
    } name:@"begin copy to pasteboard"];
}

- (void)terminalDidReceiveBase64PasteboardString:(NSString *)string {
    DLog(@"begin");
    if (self.config.clipboardAccessAllowed) {
        DLog(@"allowed");
        [self.pasteboardString appendString:string];
    }
}

- (void)terminalDidFinishReceivingPasteboard {
    DLog(@"begin");
    if (self.pasteboardString && self.config.clipboardAccessAllowed) {
        DLog(@"have string and allowed");
        NSData *data = [NSData dataWithBase64EncodedString:self.pasteboardString];
        if (data) {
            DLog(@"data=%@", data);
            NSString *string = [[NSString alloc] initWithData:data
                                                     encoding:self.terminal.encoding];
            if (!string) {
                DLog(@"nil string");
                string = [[NSString alloc] initWithData:data
                                               encoding:[NSString defaultCStringEncoding]];
            }

            if (string) {
                [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
                    DLog(@"begin side-effect");
                    [delegate screenCopyStringToPasteboard:string];
                } name:@"did finish receiving pasteboard"];
            }
        }
    }
    self.pasteboardString = nil;
}

- (void)terminalInsertEmptyCharsAtCursor:(int)n {
    DLog(@"begin %@", @(n));
    if (![self cancelPendingWrapRespectingMargins:YES]) {
        return;
    }
    // Inserting more than the width clears to the margin, as the width does. Clamping keeps the
    // doubling from overflowing.
    const int clamped = MIN(n, self.currentGrid.size.width);
    const int count = [self.currentGrid currentLineIsDoubleWidth] ? clamped * 2 : clamped;
    [self.currentGrid insertChar:[self.currentGrid defaultChar]
              externalAttributes:nil
                              at:self.currentGrid.cursor
                           times:count];
}

- (void)terminalShiftLeft:(int)n {
    DLog(@"begin %@", @(n));
    if (n < 1) {
        return;
    }
    if (self.cursorOutsideLeftRightMargin || self.cursorOutsideTopBottomMargin) {
        DLog(@"outside margin");
        return;
    }
    [self.currentGrid moveContentLeft:n];
}

- (void)terminalShiftRight:(int)n {
    DLog(@"begin %@", @(n));
    if (n < 1) {
        return;
    }
    if (self.cursorOutsideLeftRightMargin || self.cursorOutsideTopBottomMargin) {
        DLog(@"outside margin");
        return;
    }
    [self.currentGrid moveContentRight:n];
}

- (void)terminalInsertBlankLinesAfterCursor:(int)n {
    DLog(@"begin %@", @(n));
    VT100GridRect scrollRegionRect = [self.currentGrid scrollRegionRect];
    if (scrollRegionRect.origin.x + scrollRegionRect.size.width == self.currentGrid.size.width) {
        // Cursor can be in right margin and still be considered in the scroll region if the
        // scroll region abuts the right margin.
        scrollRegionRect.size.width++;
        DLog(@"In right margin");
    }
    // A cursor with a wrap pending at the right margin is on the margin, inside the region.
    const VT100GridCoord cursor = VT100GridCoordMake(self.currentGrid.pendingWrapAwareCursorX,
                                                     self.currentGrid.cursorY);
    BOOL cursorInScrollRegion = VT100GridCoordInRect(cursor, scrollRegionRect);
    if (cursorInScrollRegion) {
        DLog(@"in scroll region");
        // xterm appears to ignore INSLN if the cursor is outside the scroll region.
        // See insln-* files in tests/.
        int top = self.currentGrid.cursorY;
        int left = self.currentGrid.leftMargin;
        int width = self.currentGrid.rightMargin - self.currentGrid.leftMargin + 1;
        int height = self.currentGrid.bottomMargin - top + 1;
        // Inserting more lines than the screen has clears to the bottom margin, as the height
        // does. Clamping keeps scrollRect's arithmetic from overflowing.
        [self.currentGrid scrollRect:VT100GridRectMake(left, top, width, height)
                              downBy:MIN(n, self.currentGrid.size.height)
                           softBreak:NO];
        // As in xterm and kitty, IL moves the cursor to the left margin, which is the first
        // column when no left margin is set. This also cancels a pending wrap. carriageReturn
        // moves a cursor that is left of the left margin to the first column instead, but the
        // cursor is inside the scroll region here, so it always goes to the left margin.
        [self carriageReturn];
    }
}

- (void)terminalDeleteCharactersAtCursor:(int)n {
    DLog(@"begin %@", @(n));
    if (![self cancelPendingWrapRespectingMargins:YES]) {
        return;
    }
    // Deleting more than the width clears to the margin, as the width does. Clamping keeps the
    // doubling from overflowing.
    const int clamped = MIN(n, self.currentGrid.size.width);
    const int count = [self.currentGrid currentLineIsDoubleWidth] ? clamped * 2 : clamped;
    [self.currentGrid deleteChars:count startingAt:self.currentGrid.cursor];
    [self clearTriggerLine];
}

- (void)terminalDeleteLinesAtCursor:(int)n {
    DLog(@"begin %@", @(n));
    if (n <= 0) {
        return;
    }
    VT100GridRect scrollRegionRect = [self.currentGrid scrollRegionRect];
    if (scrollRegionRect.origin.x + scrollRegionRect.size.width == self.currentGrid.size.width) {
        // Cursor can be in right margin and still be considered in the scroll region if the
        // scroll region abuts the right margin.
        scrollRegionRect.size.width++;
        DLog(@"In right margin");
    }
    // A cursor with a wrap pending at the right margin is on the margin, inside the region.
    const VT100GridCoord cursor = VT100GridCoordMake(self.currentGrid.pendingWrapAwareCursorX,
                                                     self.currentGrid.cursorY);
    BOOL cursorInScrollRegion = VT100GridCoordInRect(cursor, scrollRegionRect);
    if (cursorInScrollRegion) {
        DLog(@"In scroll region");
        [self.currentGrid scrollRect:VT100GridRectMake(self.currentGrid.leftMargin,
                                                       self.currentGrid.cursorY,
                                                       self.currentGrid.rightMargin - self.currentGrid.leftMargin + 1,
                                                       self.currentGrid.bottomMargin - self.currentGrid.cursorY + 1)
                              downBy:-MIN(n, self.currentGrid.size.height)
                           softBreak:NO];
        // As in xterm and kitty, DL moves the cursor to the left margin, which is the first
        // column when no left margin is set. This also cancels a pending wrap. carriageReturn
        // moves a cursor that is left of the left margin to the first column instead, but the
        // cursor is inside the scroll region here, so it always goes to the left margin.
        [self carriageReturn];
    }
}

- (void)terminalSetPixelWidth:(int)width height:(int)height {
    DLog(@"begin width=%@ height=%@", @(width), @(height));
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"begin side-effect");
        [delegate screenSetPointSize:NSMakeSize(width, height)];
        [unpauser unpause];
    } name:@"set pixel size"];
}

- (void)terminalMoveWindowTopLeftPointTo:(NSPoint)point {
    DLog(@"begin %@", NSStringFromPoint(point));
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"begin side-effect");
        if ([delegate screenShouldInitiateWindowResize] == PTYSessionResizePermissionAllowed &&
            ![delegate screenWindowIsFullscreen]) {
            // TODO: Only allow this if there is a single session in the tab.
            DLog(@"doing it");
            [delegate screenMoveWindowTopLeftPointTo:point];
        }
    } name:@"move window top left point"];
}

- (void)terminalSetWindowFrame:(NSRect)frame {
    DLog(@"begin %@", NSStringFromRect(frame));
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate, iTermTokenExecutorUnpauser * _Nonnull unpauser) {
        DLog(@"begin side-effect");
        if ([delegate screenShouldInitiateWindowResize] == PTYSessionResizePermissionAllowed &&
            ![delegate screenWindowIsFullscreen]) {
            DLog(@"doing it");
            [delegate screenSetWindowFrame:frame];
        }
        [unpauser unpause];
    } name:@"terminalSetWindowFrame"];

}

- (void)terminalMiniaturize:(BOOL)mini {
    DLog(@"begin %@", @(mini));
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"begin side-effect");
        // TODO: Only allow this if there is a single session in the tab.
        if ([delegate screenShouldInitiateWindowResize] == PTYSessionResizePermissionAllowed &&
            ![delegate screenWindowIsFullscreen]) {
            [delegate screenMiniaturizeWindow:mini];
        }
    } name:@"miniaturize"];
}

- (void)terminalRaise:(BOOL)raise {
    DLog(@"begin %@", @(raise));
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"begin side-effect");
        if ([delegate screenShouldInitiateWindowResize] == PTYSessionResizePermissionAllowed) {
            [delegate screenRaise:raise];
        }
    } name:@"raise"];
}

- (void)terminalScrollDown:(int)n {
    DLog(@"begin %@", @(n));
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenRemoveSelection];
    } name:@"scroll down"];
    [self.currentGrid scrollRect:[self.currentGrid scrollRegionRect]
                          downBy:MIN(self.currentGrid.size.height, n)
                       softBreak:NO];
    [self scrollKittyPlacementsDownBy:MIN(self.currentGrid.size.height, n)];
    [self clearTriggerLine];
}

- (void)terminalScrollUp:(int)n {
    DLog(@"begin %@", @(n));
    const VT100GridRect rect = [self.currentGrid scrollRegionRect];
    // In the alternate screen with saving to the scrollback off, the lines scrolled off the top
    // are discarded, as they are for a line feed.
    LineBuffer *lineBuffer = [self gridKeepsScrollback:self.currentGrid] ? self.linebuffer : nil;

    BOOL anySent = NO;
    for (int i = 0;
         i < MIN(self.currentGrid.size.height, n);
         i++) {
        BOOL sent = NO;
        [self incrementOverflowBy:[self.currentGrid scrollUpIntoLineBuffer:lineBuffer
                                                       unlimitedScrollback:self.unlimitedScrollback
                                                   useScrollbackWithRegion:self.appendToScrollbackWithStatusBar
                                                                 softBreak:NO
                                                          sentToLineBuffer:&sent]];
        if (sent) {
            anySent = YES;
        }
    }
    if (n > 0 && !anySent && self.currentGrid.haveScrollRegion) {
        const long long regionAbsTop = [self absLineOfGridRow:rect.origin.y];
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"begin side-effect");
            [delegate screenMoveSelectionUpBy:n inRegion:rect regionAbsTop:regionAbsTop];
        } name:@"scroll up"];
    }
    [self clearTriggerLine];
}

- (BOOL)terminalWindowIsMiniaturized {
    DLog(@"begin");
    return self.config.miniaturized;
}

- (NSPoint)terminalWindowTopLeftPixelCoordinate {
    DLog(@"begin");
    return self.config.windowFrame.origin;
}

- (NSRect)terminalWindowFrameInPoints {
    DLog(@"begin");
    return self.config.globalWindowFrame;
}

- (NSArray<NSValue *> *)terminalScreenFramesInPoints {
    DLog(@"begin");
    return self.config.screenFrames ?: @[];
}

- (int)terminalWindowWidthInPixels {
    DLog(@"begin");
    return round(self.config.windowFrame.size.width);
}

- (int)terminalWindowHeightInPixels {
    DLog(@"begin");
    return round(self.config.windowFrame.size.height);
}

- (int)terminalScreenHeightInCells {
    DLog(@"begin");
    return self.config.theoreticalGridSize.height;
}

- (int)terminalScreenWidthInCells {
    DLog(@"begin");
    return self.config.theoreticalGridSize.width;
}

- (void)terminalReportIconTitle {
    DLog(@"begin");
    if (!self.config.allowTitleReporting) {
        return;
    }
    [self willSendReport];
    __weak __typeof(self) weakSelf = self;
    [self addReportSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenReportIconTitle];
        [weakSelf didSendReport:delegate];
    } name:@"report icon title"];
}

- (void)terminalReportWindowTitle {
    DLog(@"begin");
    if (!self.config.allowTitleReporting) {
        return;
    }
    [self willSendReport];
    __weak __typeof(self) weakSelf = self;
    [self addReportSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenReportWindowTitle];
        [weakSelf didSendReport:delegate];
    } name:@"report window title"];
}

- (void)terminalPushCurrentTitleForWindow:(BOOL)isWindow {
    DLog(@"begin %@", @(isWindow));
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        if ([delegate screenAllowTitleSetting]) {
            DLog(@"allowed");
            [delegate screenPushCurrentTitleForWindow:isWindow];
        }
    } name:@"push title for window"];
}

- (void)terminalPopCurrentTitleForWindow:(BOOL)isWindow {
    DLog(@"begin %@", @(isWindow));
    // The restored title may differ from the last one the program set, so
    // setting that one again would be a visible change.
    if (isWindow) {
        _lastWindowTitle = nil;
    } else {
        _lastIconTitle = nil;
    }
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"begin side-effect");
        if ([delegate screenAllowTitleSetting]) {
            DLog(@"allowed");
            [delegate screenPopCurrentTitleForWindow:isWindow completion:^{
                [unpauser unpause];
            }];
        } else {
            [unpauser unpause];
        }
    } name:@"pop title for window"];
}

// A progress state the program reported through OSC 9;4. Distinct from
// setting the property directly (as a reset does) because only the program's
// own report says anything about whether its work is still running.
- (void)setProgressFromProtocol:(VT100ScreenProgress)progress {
    self.progressGeneration += 1;
    const NSInteger generation = self.progressGeneration;
    [self setProgress:progress];
    [self addDeferredSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenProgressProtocolDidReportProgress:progress generation:generation];
    } name:@"progress protocol"];
}

// OSC 9;4 has no way to say a program died without clearing its bar, so a bar
// left alone for too long is taken down, as Ghostty and kitty do. A newer
// report or a reset moves the generation on. A bar the OSC 7501 records took
// over keeps the generation but changes the value, and is theirs to manage.
- (void)expireProgressFromProtocol:(VT100ScreenProgress)progress generation:(NSInteger)generation {
    if (self.progressGeneration != generation || self.progress != progress) {
        DLog(@"Not expiring progress %@ from generation %@: now %@ in generation %@",
             @(progress), @(generation), @(self.progress), @(self.progressGeneration));
        return;
    }
    DLog(@"Expiring stale progress %@ from generation %@", @(progress), @(generation));
    [self setProgressFromProtocol:VT100ScreenProgressStopped];
}

- (void)terminalPostUserNotification:(NSString *)message {
    NSArray<NSString *> *params = [message componentsSeparatedByString:@";"];
    if (params.count >= 1 && [params[0] it_isNumeric]) {
        if ([params[0] intValue] == 4) {
            if (params.count >= 2 && [params[1] it_isNumeric]) {
                const int st = [params[1] intValue];
                // A missing pr is not the same as an invalid one: st=4 preserves the current
                // percentage when pr is absent but ignores an explicit out-of-range value.
                // An empty field (as in 9;4;4;) counts as present and parses as 0.
                const BOOL havePR = params.count >= 3;
                const int pr = havePR ? [params[2] intValue] : -1;
                switch (st) {
                    case 0:
                        [self setProgressFromProtocol:VT100ScreenProgressStopped];
                        break;
                    case 1:  // set progress value to pr (number, 0-100)
                        if (pr >= 0 && pr <= 100) {
                            [self setProgressFromProtocol:VT100ScreenProgressSuccessBase + pr];
                        }
                        break;
                    case 2:  // set error state in progress. pr is optional
                        if (pr >= 0 && pr <= 100) {
                            [self setProgressFromProtocol:VT100ScreenProgressErrorBase + pr];
                        } else {
                            [self setProgressFromProtocol:VT100ScreenProgressError];
                        }
                        break;
                    case 3:  // set indeterminate state
                        [self setProgressFromProtocol:VT100ScreenProgressIndeterminate];
                        break;
                    case 4: {  // set paused state in progress. pr is optional
                        if (pr >= 0 && pr <= 100) {
                            [self setProgressFromProtocol:VT100ScreenProgressWarningBase + pr];
                        } else if (!havePR) {
                            // Keep the percentage that is already showing and just recolor it,
                            // as Ghostty does: its docs say the value is used when specified and
                            // the current one is left unchanged otherwise. A spinner has no
                            // percentage to keep, so it pauses as a spinner. When there is
                            // nothing showing at all, show the minimum visible amount.
                            if (self.progress == VT100ScreenProgressIndeterminate ||
                                self.progress == VT100ScreenProgressPausedIndeterminate) {
                                [self setProgressFromProtocol:VT100ScreenProgressPausedIndeterminate];
                                break;
                            }
                            const int currentPercentage = VT100ScreenProgressPercentage(self.progress);
                            const int percentage = currentPercentage > 0 ? currentPercentage : kMinimumVisibleProgressPercentage;
                            [self setProgressFromProtocol:VT100ScreenProgressWarningBase + percentage];
                        }
                        // A pr that is present but out of range is ignored, as in case 1.
                        break;
                    }
                }
            } else if (params.count == 1) {
                [self setProgressFromProtocol:VT100ScreenProgressStopped];
            }
        } else {
            DLog(@"Ignoring %@", message);
        }
    } else {
        [self terminalPostUserNotification:message rich:NO];
    }
}

- (void)terminalPostUserNotification:(NSString *)message rich:(BOOL)rich {
    DLog(@"begin %@", message);
    if (!self.config.postUserNotifications) {
        DLog(@"Declining to allow terminal to post user notification %@", message);
        return;
    }
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        DLog(@"Post %@", message);
        [delegate screenPostUserNotification:message rich:rich];
    } name:@"post user notification"];
}

- (void)terminalStartTmuxModeWithDCSIdentifier:(NSString *)dcsID {
    RLog(@"begin %@", dcsID);
    if (!_tmuxGroup) {
        DLog(@"create tmux group");
        _tmuxGroup = dispatch_group_create();
    }
    // Use the group to ensure all tmux tokens are handled completely before the first token that
    // follows them.
    dispatch_group_enter(_tmuxGroup);
    dispatch_group_t group = _tmuxGroup;

    // Force a sync.
    __weak __typeof(self) weakSelf = self;
    [self addJoinedSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"start side effect %@", dcsID);
        // Use an unmanaged side effect to avoid reentrancy. It's safe to assume the delegate will
        // do basically anything here so we want to keep it simple. We'll keep it paused so that
        // tmux tokens get get handled.
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            DLog(@"dealloced");
            dispatch_group_leave(group);
            return;
        }
        [strongSelf addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate, iTermTokenExecutorUnpauser * _Nonnull unpauser) {
            DLog(@"start unmanaged side erffect %@", dcsID);
            [delegate screenStartTmuxModeWithDCSIdentifier:dcsID];
            dispatch_group_leave(group);
            [unpauser unpause];
        } name:@"start tmux mode 1"];
    } name:@"start tmux mode 2"];
}

// Tmux tokens are *not* side effects because it's basically impossible to avoid them having runloops.
// See the note about reentrant runloops in -reallyPerformBlockWithJoinedThreads:delegate:topmost:.
// This is OK because tmux token execution is not ordered meaningfully relative to the execution
// of any other token. As long as TMUX_LINE and TMUX_EXIT are handled in order w/r/t each other then
// all is well. The trick we play is that when we get a non-tmux token after a tmux token, we pause
// token execution until all previous tmux tokens are done being executed.
//
// Here is a sample token stream:
//
// VT100_ASCIISTRING("tmux -CC")
// DCS_TMUX_HOOK
// TMUX_LINE
// …many more
// TMUX_LINE("%output hello")
// TMUX_LINE("%output world")
// TMUX_EXIT("%exit")
// VT100_ASCIISTRING
//
// It would produce the following side-effects and other main-thread blocks:
// TokenExecutor.executeSideEffects(syncFirst:) {
//   [delegate screenDidAppendAsciiDataToCurrentLine:@"tmux -CC"]
//   [delegate screenStartTmuxModeWithDCSIdentifier:dcsID]
// }
// DispatchQueue.main.async { [delegate screenHandleTmuxInput:@"%output hello"] }
// DispatchQueue.main.async { [delegate screenHandleTmuxInput:@"%output world"] }
// DispatchQueue.main.async { [delegate screenHandleTmuxInput:@"%exit"] }
//
// Since starting tmux mode pauses token execution, there is no race. THe side-effect gets to run
// before the manually dispatched calls to screenHandleTmuxInput and all is well.
//
// Similarly, the first non-tmux token won't be executed until we know (via the dispatch group)
// that all previously dispatched screenHandleTmuxInput calls have completed.
- (void)terminalHandleTmuxInput:(VT100Token *)token {
    DLog(@"begin %@", token);
    if (!_tmuxGroup) {
        _tmuxGroup = dispatch_group_create();
    }
    dispatch_group_enter(_tmuxGroup);
    if (token->type == TMUX_EXIT) {
        // Pause so that the "Detached" message can be appended before any more tokens
        // are handled. That's added as a high-pri task and will therefore run before
        // the token executor handles another token post-unpause.
        iTermTokenExecutorUnpauser *unpauser = [self.tokenExecutor pauseWithReason:@"tmux exit"];
        dispatch_async(dispatch_get_main_queue(), ^{
            DLog(@"finish handling exit");
            id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
            [delegate screenHandleTmuxInput:token];
            [unpauser unpause];
            dispatch_group_leave(self->_tmuxGroup);
        });
        return;
    }

    // A gateway's budget counts the line (approximately: UTF-16 units, but tmux lines are ASCII)
    // from now until main has handled it, so the gateway stops reading while main is behind and
    // doesn't overshoot by what main hasn't handled yet.
    iTermByteBudget *budget = self.tmuxInputBudget;
    const NSInteger charge = budget ? (NSInteger)token.string.length : 0;
    [budget take:charge];
    dispatch_async(dispatch_get_main_queue(), ^{
        DLog(@"on main queue for %@", token);
        id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
        [delegate screenHandleTmuxInput:token];
        [budget give:charge];
        DLog(@"leave group");
        dispatch_group_leave(self->_tmuxGroup);
    });
}

- (void)terminalDidTransitionOutOfTmuxMode {
    RLog(@"begin");
    // Let's try this token again next time.
    [self.tokenExecutor rollBackCurrentToken];

    // Unpause when all pending tmux handlers are done. These were enqueued with dispatch_async
    // rather than as side-effects.
    iTermTokenExecutorUnpauser *unpauser = [self.tokenExecutor pauseWithReason:@"Wait for tmux handlers"];
    dispatch_group_notify(_tmuxGroup, _queue, ^{
        DLog(@"All tmux handlers are done");
        [unpauser unpause];
    });
}

- (void)terminalSynchronizedUpdate:(BOOL)begin {
    DLog(@"begin %@", @(begin));
    if (begin) {
        [self.unconditionalTemporaryDoubleBuffer startExplicitly];
    } else {
        [self.unconditionalTemporaryDoubleBuffer resetExplicitly];
    }
}

- (VT100GridSize)terminalSizeInCells {
    DLog(@"begin");
    return self.currentGrid.size;
}

- (void)terminalMouseModeDidChangeTo:(MouseMode)mouseMode {
    DLog(@"begin");
    // Joined because the delegate reads the mouse mode back from the screen to decide whether to
    // track mouse-moved events. An ordinary side effect can be drained before the next sync and
    // would see the old mode, leaving motion unreported (issue 13184). setMouseMode: only calls
    // this on a real change, so the cost of joining is rare.
    [self addJoinedSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"begin side-effect");
        [delegate screenMouseModeDidChange];
    } name:@"mouse mode did change"];
}

- (void)terminalShowAltBuffer {
    DLog(@"begin");
    self.screenChosenSinceSessionSwitched = YES;
    [self showAltBuffer];
}

- (BOOL)terminalUseColumnScrollRegion {
    DLog(@"begin");
    return self.currentGrid.useScrollRegionCols;
}

- (BOOL)terminalIsShowingAltBuffer {
    DLog(@"begin");
    return self.currentGrid == self.altGrid;
}

- (void)terminalShowPrimaryBuffer {
    DLog(@"begin");
    self.screenChosenSinceSessionSwitched = YES;
    [self showPrimaryBuffer];
}

- (void)terminalSetRemoteHost:(NSString *)remoteHost {
    DLog(@"begin");
    // Location reported via a proprietary code, so OSC 7 isn't the only path;
    // suppress the "OSC 7 disabled breaks shell integration" warning.
    _sawProprietaryLocationCode = YES;
    [self setRemoteHostFromString:remoteHost];
}

- (void)terminalSetWorkingDirectoryURL:(NSString *)URLString {
    DLog(@"begin");
    [self setWorkingDirectoryFromURLString:URLString];
}

- (void)terminalWillStartLinkWithURL:(iTermURL *)url {
    DLog(@"begin %@", url.url);
}

- (void)terminalWillEndLinkWithURL:(iTermURL *)url {
    DLog(@"begin %@", url.url);
}

- (void)terminalCurrentDirectoryDidChangeTo:(NSString *)dir {
    DLog(@"begin");
    // Proprietary CurrentDir code: see -terminalSetRemoteHost:.
    _sawProprietaryLocationCode = YES;
    [self currentDirectoryDidChangeTo:dir completion:^{}];
}

- (void)terminalClearScreen {
    DLog(@"begin");
    if (self.currentGrid == self.altGrid) {
        // This clears the alternate screen when entering it with DECSET 1049 and when leaving it
        // with DECRST 1047. kitty deletes the alternate screen's placements for 1049 and keeps
        // them for 1047, which in kitty also keeps the alternate screen's text. iTerm2 clears the
        // text for 1047, so the placements on the screen go with it. Placements in the shared
        // scrollback, where the alternate screen's lines go when it saves them, stay with their
        // text; kitty's alternate screen has no scrollback.
        [_alternateKittyImageController clearPlacementsOnScreenOnly:YES screenTop:self.kittyScreenTopAbsLine];
    }
    [self eraseScreenAndRemoveSelection];
}

- (void)terminalSaveScrollPositionWithArgument:(NSString *)argument {
    DLog(@"begin %@", argument);
    // The difference between an argument of saveScrollPosition and saveCursorLine (the default) is
    // subtle. When saving the scroll position, the entire region of visible lines is recorded and
    // will be restored exactly. When saving only the line the cursor is on, when restored, that
    // line will be made visible but no other aspect of the scroll position must be restored. This
    // is often preferable because when setting a mark as part of the prompt, we wouldn't want the
    // prompt to be the last line on the screen (such lines are scrolled to the center of
    // the screen).
    if ([argument isEqualToString:@"saveScrollPosition"]) {
        // Unmanaged because it will call refresh and then perform a joined block.
        [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate,
                                             iTermTokenExecutorUnpauser * _Nonnull unpauser) {
            [delegate screenSaveScrollPosition];
            [unpauser unpause];
        } name:@"save scroll position"];
    } else {  // implicitly "saveCursorLine"
        DLog(@"saveCursorLine");
        [self saveCursorLine];
    }
}

- (void)terminalStealFocus {
    DLog(@"begin");
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenStealFocus];
    } name:@"steal focus"];
}

- (void)terminalSetProxyIcon:(NSString *)value {
    DLog(@"begin %@", value);
    NSString *path = [value length] ? value : nil;
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenSetPreferredProxyIcon:path];
    } name:@"set proxy icon"];
}

- (void)terminalClearScrollbackBuffer {
    DLog(@"begin");
    if (!self.config.clearScrollbackAllowed) {
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"begin side-effect");
            [delegate screenAskAboutClearingScrollback];
        } name:@"clear scrollback buffer"];
        [self tmuxHistoryCleared];
        return;
    }
    if (!iTermKittyImageController.clearingScrollbackKeepsOnScreenPlacements) {
        [self.kittyImageController clearPlacementsOnScreenOnly:NO screenTop:self.kittyScreenTopAbsLine];
    }
    [self clearScrollbackBuffer];
    [self tmuxHistoryCleared];
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenDidClearScrollbackWithPermission];
    } name:@"cleared scrollback buffer"];
}

- (void)terminalClearBuffer {
    DLog(@"begin");
    [self clearBufferSavingPrompt:YES];
}

- (void)terminalProfileShouldChangeTo:(NSString *)value {
    DLog(@"begin %@", value);
    [self forceCheckTriggers];
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"begin side-effect");
        [delegate screenSetProfileToProfileNamed:value];
        [unpauser unpause];
    } name:@"profile should change"];
}

- (void)terminalAddNote:(NSString *)value show:(BOOL)show {
    DLog(@"begin");
    NSArray *parts = [value componentsSeparatedByString:@"|"];
    VT100GridCoord location = self.currentGrid.cursor;
    NSString *message = nil;
    int length = self.currentGrid.size.width - self.currentGrid.cursorX - 1;
    if (parts.count == 1) {
        message = parts[0];
    } else if (parts.count == 2) {
        message = parts[1];
        length = [parts[0] intValue];
    } else if (parts.count >= 4) {
        message = parts[0];
        length = [parts[1] intValue];
        VT100GridCoord limit = {
            .x = self.width - 1,
            .y = self.height - 1
        };
        location.x = MIN(MAX(0, [parts[2] intValue]), limit.x);
        location.y = MIN(MAX(0, [parts[3] intValue]), limit.y);
    }
    VT100GridCoord end = location;
    end.x += length;
    end.y += end.x / self.width;
    end.x %= self.width;

    int endVal = end.x + end.y * self.width;
    int maxVal = self.width - 1 + (self.height - 1) * self.width;
    if (length > 0 &&
        message.length > 0 &&
        endVal <= maxVal) {
        PTYAnnotation *note = [[PTYAnnotation alloc] init];
        note.stringValue = message;
        [self addAnnotation:note
                    inRange:VT100GridCoordRangeMake(location.x,
                                                    location.y + self.numberOfScrollbackLines,
                                                    end.x,
                                                    end.y + self.numberOfScrollbackLines)
                      focus:NO
                    visible:show];
    }
}

- (void)terminalSetPasteboard:(NSString *)value {
    DLog(@"begin %@", value);
    // Don't pause because there will never be a code to get the pasteboard value.
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenSetPasteboard:value];
    } name:@"set pasteboard"];
}

- (void)terminalAppendDataToPasteboard:(NSData *)data {
    DLog(@"begin %@", data);
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenAppendDataToPasteboard:data];
    } name:@"append data to pasteboard"];
}

- (void)terminalCopyBufferToPasteboard {
    DLog(@"begin");
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenCopyBufferToPasteboard];
    } name:@"copy buffer to pasteboard"];
}

- (BOOL)terminalIsTrusted {
    DLog(@"begin");
    return [super terminalIsTrusted];
}

- (BOOL)terminalCanUseDECRQCRA {
    DLog(@"begin");
    if (![iTermAdvancedSettingsModel disableDECRQCRA]) {
        DLog(@"not disabled");
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"begin side-effect");
            [delegate screenDidUseDECRQCRA];
        } name:@"used decrqcra"];
        return YES;
    }
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenDidTryToUseDECRQCRA];
    } name:@"can use decrqcra"];
    DLog(@"fail by default");
    return NO;
}

- (void)terminalRequestAttention:(VT100AttentionRequestType)request {
    DLog(@"begin %@", @(request));
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenRequestAttention:request];
    } name:@"request attention"];
}

- (void)terminalDisinterSession {
    DLog(@"begin");
    // Use an unmanaged paused side effect because screenDisinterSession restores a buried
    // session, which can trigger tab/window creation and session setup. This can lead to
    // performBlockWithJoinedThreads being called, which is forbidden from regular side effects.
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate> delegate,
                                         iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"begin side-effect");
        [delegate screenDisinterSession];
        [unpauser unpause];
    } name:@"disinter session"];
}

- (void)terminalSetBackgroundImageFile:(NSString *)filename {
    DLog(@"begin %@", filename);
    // Paused because it may modify the profile.
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"begin side-effect");
        [delegate screenSetBackgroundImageFile:filename];
        [unpauser unpause];
    } name:@"set bg image"];
}

- (void)terminalSetProfileProperty:(NSString *)kvps {
    NSArray<iTermTuple<NSString *, NSString *> *> *tuples = [[kvps componentsSeparatedByString:@";"] mapWithBlock:^id _Nullable(NSString *kvp) {
        return [kvp keyValuePair];
    }];
    DLog(@"begin %@ -> %@", kvps, tuples);
    if (!tuples.count) {
        return;
    }
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    [tuples enumerateObjectsUsingBlock:^(iTermTuple<NSString *,NSString *> *tuple, NSUInteger idx, BOOL * _Nonnull stop) {
        NSString *string = [tuple.secondObject stringByBase64DecodingStringWithEncoding:NSUTF8StringEncoding];
        if (!string) {
            DLog(@"Base base64 %@", tuple.secondObject);
            return;
        }
        id obj = [NSJSONSerialization it_objectForJsonString:string];
        if (!obj) {
            DLog(@"Failed to decode %@", tuple.secondObject);
            return;
        }
        dict[tuple.firstObject] = obj;
    }];
    DLog(@"After decoding: %@", dict);
    if (!dict.count) {
        DLog(@"Nothing to do");
        return;
    }
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"begin side-effect");
        [delegate screenSetProfileProperties:dict];
        [unpauser unpause];
    } name:@"set profile property"];
}

- (void)terminalSetBadgeFormat:(NSString *)badge {
    DLog(@"begin %@", badge);
    // Pause because this changes the profile.
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"begin side-effect");
        [delegate screenSetBadgeFormat:badge];
        [unpauser unpause];
    } name:@"set badge format"];
}

- (void)terminalDidReportCloneState:(NSString *)payload connectionDepth:(int)depth {
    // Not the payload: it holds a token, a key and exported variables.
    DLog(@"begin depth=%d", depth);
    NSString *copy = [payload copy];
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenDidReportCloneState:copy connectionDepth:depth];
    } name:@"clone state report"];
}

- (void)terminalSetUserVar:(NSString *)kvp {
    DLog(@"begin %@", kvp);
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"begin side-effect");
        [delegate screenSetUserVar:kvp];
    } name:@"set user var"];
}

- (void)terminalResetColor:(VT100TerminalColorIndex)n {
    DLog(@"begin %@", @(n));
    const int key = [self colorMapKeyForTerminalColorIndex:n];
    DLog(@"Key for %@ is %@", @(n), @(key));
    if (key < 0) {
        return;
    }
    if (key >= kColorMap8bitBase && key < kColorMap8bitBase + 256) {
        if (key >= kColorMap8bitBase + 16 && key < kColorMap8bitBase + 256) {
            // ANSI colors above 16 don't come from the profile. They have hard-coded defaults.
            NSColor *theColor = [NSColor colorForAnsi256ColorIndex:key - kColorMap8bitBase];
            [self mutateColorMap:^(iTermColorMap * _Nonnull colorMap) {
                [colorMap setColor:theColor forKey:key];
            }];
            return;
        }
        // If you get here then it's one of the 16 ANSI colors and it is allowed to be changed.
    } else {
        // Non-ANSI color. Only some of them may be reset.
        DLog(@"Reset dynamic color with colormap key %d", key);
        if (![[iTermColorMap colorMapKeysResettableByEscapeSequence] containsObject:@(key)]) {
            DLog(@"Unexpected key");
            return;
        }
    }
    NSString *profileKey = [self.colorMap profileKeyForColorMapKey:key];
    if ([self resetColorWithoutPausing:key profileKey:profileKey]) {
        return;
    }
    const BOOL darkMode = self.colorMap.darkMode;
    [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"side effect running");
        [delegate screenResetColorWithColorMapKey:key profileKey:profileKey dark:darkMode];
    } name:@"reset color"];
}

#pragma mark - Color escape sequences

// Changes a color for an escape sequence without pausing token execution, if
// EscapeSequenceColorState can. Returns NO if the caller has to use
// -addPausedEscapeSequenceColorSideEffect:name: instead.
- (BOOL)setColorWithoutPausing:(NSColor *)color forKey:(int)key {
    NSString *baseKey = [iTermColorMap colormapKeyToProfileKeyDictionary][@(key)];
    if (!color || !baseKey) {
        return NO;
    }
    iTermEscapeSequenceColorOperation *operation =
        [self.escapeSequenceColorState operationSettingColor:color baseKey:baseKey];
    return [self applyEscapeSequenceColorOperation:operation baseKey:baseKey colorMapKey:key];
}

- (BOOL)resetColorWithoutPausing:(int)key profileKey:(NSString *)profileKey {
    NSString *baseKey = [iTermColorMap colormapKeyToProfileKeyDictionary][@(key)];
    if (!baseKey || !profileKey) {
        return NO;
    }
    iTermEscapeSequenceColorOperation *operation =
        [self.escapeSequenceColorState operationResettingColorWithBaseKey:baseKey
                                                               profileKey:profileKey
                                                                     dark:self.colorMap.darkMode];
    return [self applyEscapeSequenceColorOperation:operation baseKey:baseKey colorMapKey:key];
}

// Puts the color the operation leaves into this thread's color map at once, so later escape
// sequences (a color query, for example) see it, and has the main thread make the same change to
// the profile in an ordinary side effect.
- (BOOL)applyEscapeSequenceColorOperation:(iTermEscapeSequenceColorOperation *)operation
                                  baseKey:(NSString *)baseKey
                              colorMapKey:(int)key {
    if (!operation) {
        return NO;
    }
    DLog(@"%@", operation);
    if (operation.isEmpty) {
        return YES;
    }
    NSColor *color = [self.escapeSequenceColorState colorForBaseKey:baseKey dark:self.colorMap.darkMode];
    [self mutateColorMap:^(iTermColorMap *colorMap) {
        [colorMap setColor:color forKey:key];
    }];
    iTermEscapeSequenceColorState *state = self.escapeSequenceColorState;
    [state operationWasQueuedForBaseKey:baseKey colorMapKey:key];
    __weak __typeof(self) weakSelf = self;
    // A side effect that runs without a delegate too, so the pending operations stay right while
    // a closed session waits to be revived.
    [self addNoDelegateSideEffect:^{
        id<VT100ScreenDelegate> delegate = weakSelf.sideEffectPerformer.sideEffectPerformingScreenDelegate;
        [state operationDidRunForColorMapKey:key applied:delegate != nil];
        [delegate screenApplyEscapeSequenceColorOperation:operation];
    } name:@"escape sequence color"];
    return YES;
}

- (void)restorePendingEscapeSequenceColors {
    [self.escapeSequenceColorState enumeratePendingColorsDark:self.colorMap.darkMode
                                                         block:^(int32_t key, NSColor *color) {
        DLog(@"Restore pending color %@ for %@", color, @(key));
        [self mutateColorMap:^(iTermColorMap *colorMap) {
            [colorMap setColor:color forKey:key];
        }];
    }];
}

// For a color escape sequence that only the main thread can handle. `block` may change the profile
// and join threads, so this pauses token execution. Before execution resumes, it gives
// EscapeSequenceColorState a new snapshot, so later color escape sequences don't need to pause.
- (void)addPausedEscapeSequenceColorSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))block
                                          name:(NSString *)name {
    __weak __typeof(self) weakSelf = self;
    dispatch_queue_t queue = _queue;
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate> delegate,
                                         iTermTokenExecutorUnpauser *unpauser) {
        block(delegate);
        iTermEscapeSequenceColorSnapshot *snapshot = [delegate screenEscapeSequenceColorSnapshot];
        dispatch_async(queue, ^{
            [weakSelf.escapeSequenceColorState installSnapshot:snapshot];
            [unpauser unpause];
        });
    } name:name];
}

- (void)terminalSetForegroundColor:(NSColor *)color {
    DLog(@"begin %@", color);
    [self makeDelegateSetColor:color forKey:kColorMapForeground];
}

- (void)terminalSetBackgroundColor:(NSColor *)color {
    DLog(@"begin %@", color);
    [self makeDelegateSetColor:color forKey:kColorMapBackground];
}

- (void)terminalSetBoldColor:(NSColor *)color {
    DLog(@"begin %@", color);
    [self makeDelegateSetColor:color forKey:kColorMapBold];
}

- (void)terminalSetSelectionColor:(NSColor *)color {
    DLog(@"begin %@", color);
    [self makeDelegateSetColor:color forKey:kColorMapSelection];
}

- (void)terminalSetSelectedTextColor:(NSColor *)color {
    DLog(@"begin %@", color);
    [self makeDelegateSetColor:color forKey:kColorMapSelectedText];
}

- (void)terminalSetCursorColor:(NSColor *)color {
    DLog(@"begin %@", color);
    [self makeDelegateSetColor:color forKey:kColorMapCursor];
}

- (void)terminalSetCursorTextColor:(NSColor *)color {
    DLog(@"begin %@", color);
    [self makeDelegateSetColor:color forKey:kColorMapCursorText];
}

- (void)makeDelegateSetColor:(NSColor *)color forKey:(int)key {
    DLog(@"begin %@ key=%@", color, @(key));
    if ([self setColorWithoutPausing:color forKey:key]) {
        return;
    }
    VT100ScreenState *state = self.mainThreadCopy;
    [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
        NSString *profileKey = [state.colorMap profileKeyForColorMapKey:key];
        [delegate screenSetColor:color profileKey:profileKey];
    } name:@"set color for key"];
}

- (void)terminalSetColorTableEntryAtIndex:(VT100TerminalColorIndex)n color:(NSColor *)color {
    DLog(@"begin %@ n=%@", color, @(n));
    const int key = [self colorMapKeyForTerminalColorIndex:n];
    DLog(@"Key for %@ is %@", @(n), @(key));
    if (key < 0) {
        return;
    }

    if (![self.colorMap profileKeyForColorMapKey:key]) {
        // Colors 16 through 255 aren't in the profile.
        if (color) {
            [self setColor:color forKey:key];
        }
        return;
    }
    if ([self setColorWithoutPausing:color forKey:key]) {
        return;
    }
    VT100ScreenState *state = self.mainThreadCopy;
    [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
        NSString *profileKey = [state.colorMap profileKeyForColorMapKey:key];
        [delegate screenSetColor:color profileKey:profileKey];
    } name:@"set color table entry"];
}

- (void)terminalSetCurrentTabColor:(NSColor *)color {
    DLog(@"begin %@", color);
    [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenSetCurrentTabColor:color];
    } name:@"set current tab color"];
}

- (void)terminalSetTabColorRedComponentTo:(CGFloat)color {
    DLog(@"begin %f", color);
    [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenSetTabColorRedComponentTo:color];
    } name:@"set tab color red"];
}

- (void)terminalSetTabColorGreenComponentTo:(CGFloat)color {
    DLog(@"begin %f", color);
    [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenSetTabColorGreenComponentTo:color];
    } name:@"set tab color green"];
}

- (void)terminalSetTabColorBlueComponentTo:(CGFloat)color {
    DLog(@"begin %f", color);
    [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenSetTabColorBlueComponentTo:color];
    } name:@"set tab color blue"];
}

- (BOOL)terminalFocusReportingAllowed {
    DLog(@"begin");
    return [iTermAdvancedSettingsModel focusReportingEnabled];
}

- (BOOL)terminalAllowAlternateMouseScroll {
    return self.config.allowAlternateMouseScroll;
}

- (BOOL)terminalCursorVisible {
    DLog(@"begin");
    return self.cursorVisible;
}

- (NSColor *)terminalColorForIndex:(VT100TerminalColorIndex)index {
    DLog(@"begin %@", @(index));
    const int key = [self colorMapKeyForTerminalColorIndex:index];
    if (key < 0) {
        return nil;
    }
    return [self.colorMap colorForKey:key];
}


// While a wrap is pending this is the column holding the last character printed, as in xterm.
- (int)terminalCursorX {
    DLog(@"begin");
    return self.currentGrid.pendingWrapAwareCursorX + 1;
}

- (int)terminalCursorY {
    DLog(@"begin");
    return self.cursorY;
}

- (BOOL)terminalWillAutoWrap {
    DLog(@"begin");
    return self.currentGrid.wrapPending;
}

- (void)terminalSetCursorVisible:(BOOL)visible {
    DLog(@"begin %@", @(visible));
    [self setCursorVisible:visible];
}

- (void)terminalSetHighlightCursorLine:(BOOL)highlight {
    DLog(@"begin %@", @(highlight));
    self.trackCursorLineMovement = highlight;
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenSetHighlightCursorLine:highlight];
    } name:@"set highlight cursor line"];
}

- (void)terminalClearCapturedOutput {
    DLog(@"begin");
    id<VT100ScreenMarkReading> commandMark = self.lastCommandMark;
    if (commandMark.capturedOutput.count) {
        [self incrementClearCountForCommandMark:commandMark];
    }
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"begin side-effect");
        [delegate screenClearCapturedOutput];
    } name:@"clear captured output"];
}

// Compute the BFS closure over `aid`'s parentAid descendants in the
// currently-open registry. Returns the set of every aid that should
// close along with `aid` (including `aid` itself).
- (NSSet<NSString *> *)aidClosureForCloseOfAid:(NSString *)aid {
    DLog(@"aidClosureForCloseOfAid:%@ marksByAid.keys=%@", aid, self.marksByAid.allKeys);
    NSMutableSet<NSString *> *closing = [NSMutableSet setWithObject:aid];
    BOOL added = YES;
    while (added) {
        added = NO;
        for (NSString *candidate in self.marksByAid.allKeys) {
            if ([closing containsObject:candidate]) {
                continue;
            }
            VT100ScreenMark *m = self.marksByAid[candidate];
            if (m.parentAid != nil && [closing containsObject:m.parentAid]) {
                DLog(@"aidClosureForCloseOfAid: pulling in %@ (parentAid=%@ already closing)",
                     candidate, m.parentAid);
                [closing addObject:candidate];
                added = YES;
            }
        }
    }
    DLog(@"aidClosureForCloseOfAid:%@ -> %@", aid, closing);
    return closing;
}

// Close a specific open mark by aid (the close-by-aid path for D;aid=X),
// then cascade-close any open marks whose parentAid chain leads back to
// `aid`. The target mark gets `code` (if non-nil) and an endDate set;
// cascade-closed marks get endDate only (no exit-code claim). Removes
// all closed aids from the registry and the open-aid stack.
- (void)setReturnCodeForAidMark:(NSString *)aid code:(NSNumber * _Nullable)code {
    RLog(@"setReturnCodeForAidMark:%@ code=%@", aid, code);
    VT100ScreenMark *target = self.marksByAid[aid];
    if (target == nil) {
        RLog(@"setReturnCodeForAidMark: no mark for aid=%@; returning early", aid);
        return;
    }
    NSSet<NSString *> *closing = [self aidClosureForCloseOfAid:aid];
    NSDate *now = [NSDate date];
    // Close the target with code + notifications, mirroring
    // setReturnCodeOfLastCommand:'s shape so observers see the same
    // intervalTreeDidRemove/Add pair and screenCommandDidExitWithCode call.
    DLog(@"setReturnCodeForAidMark: closing target aid=%@ mark=%@", aid, target);
    [self closeAidMark:target code:code endDate:now isTarget:YES];
    // Close cascade descendants with endDate only (no exit-code claim).
    for (NSString *otherAid in closing) {
        if ([otherAid isEqualToString:aid]) {
            continue;
        }
        VT100ScreenMark *m = self.marksByAid[otherAid];
        DLog(@"setReturnCodeForAidMark: cascade-closing descendant aid=%@ mark=%@",
             otherAid, m);
        [self closeAidMark:m code:nil endDate:now isTarget:NO];
    }
    // Drop registry + stack entries for everything we closed.
    for (NSString *closedAid in closing) {
        [self.marksByAid removeObjectForKey:closedAid];
        [self.openAidStack removeObject:closedAid];
    }
    RLog(@"setReturnCodeForAidMark end: marksByAid.count=%@ openAidStack=%@",
         @(self.marksByAid.count), self.openAidStack);
}

// D-while-inCommand_ variant: shell emitted D before C, meaning the
// command never reached the output phase. Removes the targeted mark
// from the interval tree (matching commandWasAborted's shape) and
// cascade-closes descendants the same way as the code-bearing path.
- (void)closeAidMarkAsAbort:(NSString *)aid {
    RLog(@"closeAidMarkAsAbort:%@", aid);
    VT100ScreenMark *target = self.marksByAid[aid];
    if (target == nil) {
        RLog(@"closeAidMarkAsAbort: no mark for aid=%@; returning early", aid);
        return;
    }
    NSSet<NSString *> *closing = [self aidClosureForCloseOfAid:aid];
    NSDate *now = [NSDate date];
    // Descendants close quietly (endDate only). The target itself goes
    // through the full commandWasAborted-equivalent path so it's removed
    // from the tree and observers see the abort notification.
    for (NSString *otherAid in closing) {
        if ([otherAid isEqualToString:aid]) {
            continue;
        }
        VT100ScreenMark *m = self.marksByAid[otherAid];
        DLog(@"closeAidMarkAsAbort: cascade-closing descendant aid=%@ mark=%@",
             otherAid, m);
        [self closeAidMark:m code:nil endDate:now isTarget:NO];
        // Registry cleanup for cascade entries: the marks stay in the tree
        // (only endDate set), so -didRemoveObjectFromIntervalTree: doesn't
        // fire for them. Drop the entries explicitly here.
        [self.marksByAid removeObjectForKey:otherAid];
        [self.openAidStack removeObject:otherAid];
    }
    // Mirror commandWasAborted's full cleanup: remove the mark + fire
    // screenCommandDidAbortWithOutput:, then reset commandStartCoord and
    // close the command's interval so downstream state (Cmd-K's
    // commandStartCoord.x check, prompt-state-machine, etc.) tracks
    // the post-abort world the same way as the aid-less path.
    RLog(@"closeAidMarkAsAbort: aborting target aid=%@ mark=%@", aid, RLogRedact(target, target.redactedDescription));
    [self abortSpecificAidMark:target];
    [self invalidateCommandStartCoordWithoutSideEffects];
    [self didUpdatePromptLocation];
    [self commandDidEndWithRange:VT100GridCoordRangeMake(-1, -1, -1, -1)];
    // The target's mark.entry is now nil (removed by abortSpecificAidMark).
    // pruneAidRegistry drops it from marksByAid + openAidStack.
    [self pruneAidRegistry];
    DLog(@"closeAidMarkAsAbort end");
}

// Abort one specific mark. Mirrors commandWasAborted but operates on
// `target` rather than reading lastPromptMark, so it works for the
// close-by-aid case where the target may not be the topmost open one.
// Pulls `command` from the mark's already-captured fullCommand /
// firstLineOfCommand instead of re-extracting via contentInRange:,
// which avoids needing to call a private VT100ScreenMutableState helper
// from this category.
- (void)abortSpecificAidMark:(VT100ScreenMark *)target {
    DLog(@"abortSpecificAidMark: target=%@ aid=%@", target, target.aid);
    iTermCommandOutput *output = [self commandOutputForMark:target];
    NSString *command = target.fullCommand ?: target.firstLineOfCommand ?: @"";

    const int relativeLine = [self coordRangeForInterval:target.entry.interval].start.y;
    const NSInteger absLine = relativeLine + self.cumulativeScrollbackOverflow;
    [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver> observer) {
        [observer intervalTreeDidRemoveObjectOfType:iTermIntervalTreeObjectTypeForObject(target)
                                             onLine:absLine];
    } name:@"aid abort 1"];
    DLog(@"abortSpecificAidMark: removing %@ from tree (relativeLine=%@)", target, @(relativeLine));
    // The hook drops the mark from the mark cache, the last command mark caches, and the aid
    // registry, as for every other permanent removal.
    [self willRemoveScreenMarksFromIntervalTree:@[ target ]];
    [self.mutableIntervalTree removeObject:target];
    [self.mutableSavedIntervalTree removeObject:target];
    id<VT100ScreenMarkReading> doppelganger = target.doppelganger;
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenCommandDidAbortWithOutput:output
                                          command:command
                                             mark:doppelganger];
    } name:@"aid abort 2"];
}

// Set endDate (always) and code (when non-nil) on `mark`. Fire the same
// side-effect notifications setReturnCodeOfLastCommand: emits when
// `isTarget` is YES. Cascade-closed marks (`isTarget == NO`) get only an
// endDate + the returnCodePromise rejection — no exit-code observer
// churn, no command-end notification (the cascade itself isn't a
// command-end signal, the outer command's close-by-aid is).
//
// The remove+add interval-tree side effect is intentional: the observer
// API only has add/remove (no didChangeType), and setting code switches
// the mark's iTermIntervalTreeObjectType between "running"/"manual" and
// "success"/"error". The remove+add pair signals that transition to
// observers that draw a colored bar in the gutter. Mirrors the
// setReturnCodeOfLastCommand: pattern at VT100ScreenMutableState.m:3661.
- (void)closeAidMark:(VT100ScreenMark *)mark
                code:(NSNumber * _Nullable)code
             endDate:(NSDate *)endDate
            isTarget:(BOOL)isTarget {
    RLog(@"closeAidMark: mark=%@ aid=%@ code=%@ isTarget=%@",
         RLogRedact(mark, mark.redactedDescription), mark.aid, code, @(isTarget));
    id<VT100ScreenMarkReading> doppelganger = mark.doppelganger;
    const NSInteger line = [self coordRangeForInterval:mark.entry.interval].start.y + self.cumulativeScrollbackOverflow;
    const iTermIntervalTreeObjectType originalType = iTermIntervalTreeObjectTypeForObject(mark);
    [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> obj) {
        VT100ScreenMark *m = (VT100ScreenMark *)obj;
        m.endDate = endDate;
        if (code != nil) {
            m.code = code.intValue;
        } else {
            // Cascade-closed: no exit code known. Reject the
            // returnCodePromise now so awaiters (CommandInfoViewController,
            // PTYSession's exit-status hooks) resolve at close-time
            // rather than at mark dealloc.
            DLog(@"closeAidMark: cascade path — calling markAbandoned on %@", m);
            [m markAbandoned];
        }
    }];
    if (!isTarget) {
        DLog(@"closeAidMark: cascade descendant — skipping target notifications");
        return;
    }
    // Close-by-aid: point lastCommandMark at the just-closed target so
    // consumers (PTYSession.swift's lastExitStatus / rerunLastCommand,
    // PTYSession.m's offscreen-command-line render) see the right
    // command in nested sessions. The legacy non-aid path
    // (setReturnCodeOfLastCommand:) implicitly stays consistent because
    // it operates on self.lastCommandMark; the aid path may target an
    // arbitrary mark, so we update explicitly.
    RLog(@"closeAidMark: updating lastCommandMark to %@", RLogRedact(mark, mark.redactedDescription));
    self.lastCommandMark = mark;
    const iTermIntervalTreeObjectType type = iTermIntervalTreeObjectTypeForObject(mark);
    [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver> observer) {
        [observer intervalTreeDidRemoveObjectOfType:originalType onLine:line];
        [observer intervalTreeDidAddObjectOfType:type onLine:line];
    } name:@"close aid mark (target)"];
    id<VT100RemoteHostReading> remoteHost = [[self remoteHostOnLine:self.numberOfLines] doppelganger];
    const int notifyCode = code != nil ? code.intValue : 0;
    // Snapshot key reporting flags as of this FTCS D token (see 13015).
    const VT100TerminalKeyReportingFlags keyReportingFlags = self.terminalKeyReportingFlags;
    iTermCommandOutput *output = [self commandOutputForMark:mark];
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenDidUpdateReturnCodeForMark:doppelganger remoteHost:remoteHost];
        // screenCommandDidExitWithCode always fires for the target so
        // command-finished triggers + Python COMMAND_END subscribers see
        // every close-by-aid. With the parser synthesizing 0 for the
        // no-code D forms, the code argument is always meaningful here;
        // we keep the explicit "0 when unknown" default as a safety net.
        [delegate screenCommandDidExitWithCode:notifyCode
                             keyReportingFlags:keyReportingFlags
                                          mark:doppelganger
                                        output:output];
    } name:@"close aid mark notify"];
}

// FTCS A
- (void)terminalPromptDidStart:(BOOL)wasInCommand
                          kind:(VT100PromptKind)kind
                     freshLine:(BOOL)freshLine
                           aid:(NSString * _Nullable)aid {
    RLog(@"begin kind=%@ freshLine=%@ aid=%@", @(kind), @(freshLine), aid);
    self.currentPromptKind = kind;
    // .unknown means the parser saw a k= value it doesn't recognize (typo,
    // future kind a newer shell-integration emits, etc.). Per the design,
    // unknown folds to .initial at the receiver: better to over-create a
    // mark than to silently drop a prompt the user is sitting at. The
    // alternative ("paste-unblock-only") would mean a single bad k= byte
    // permanently hides a prompt from navigation/Cmd-Shift-Up.
    if (kind == VT100PromptKindInitial || kind == VT100PromptKindUnknown) {
        self.pendingNonInitialPromptStart = nil;
        self.primaryPromptAwaitingCommandStart = YES;
        [self promptDidStartAt:VT100GridAbsCoordMake(self.currentGrid.cursor.x,
                                                     self.currentGrid.cursor.y + self.numberOfScrollbackLines + self.cumulativeScrollbackOverflow)
                  wasInCommand:wasInCommand
             detectedByTrigger:NO
                     freshLine:freshLine
                           aid:aid];
        return;
    }
    // Non-initial (secondary/continuation/right): the user is mid-command.
    // Don't create a mark, don't touch lastPromptLine, currentPromptRange,
    // lastCommandOutputRange, or any prompt-state-machine state. Record the
    // cursor coord (resilient so it survives a resize between A and B) so
    // the matching B can append (start, cursor) as an excluded subrange on
    // the active prompt mark, and route to paste-unblock so Advanced Paste
    // with "Wait for shell prompt" can advance past PS2 / right prompts
    // (issue 5749).
    const VT100GridAbsCoord start =
        VT100GridAbsCoordMake(self.currentGrid.cursor.x,
                              self.currentGrid.cursor.y + self.numberOfScrollbackLines + self.cumulativeScrollbackOverflow);
    self.pendingNonInitialPromptStart =
        [[iTermResilientCoordinate alloc] initWithDataSource:self absCoord:start];
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenPromptOfNonInitialKindDidStart:kind];
    } name:@"non-initial prompt start"];
}

- (NSArray<NSNumber *> *)terminalTabStops {
    DLog(@"begin");
    return [[self.tabStops.allObjects sortedArrayUsingSelector:@selector(compare:)] mapWithBlock:^NSNumber *(NSNumber *ts) {
        return @(ts.intValue + 1);
    }];
}

- (void)terminalSetTabStops:(NSArray<NSNumber *> *)tabStops {
    DLog(@"begin %@", tabStops);
    [self.tabStops removeAllObjects];
    [tabStops enumerateObjectsUsingBlock:^(NSNumber * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        [self.tabStops addObject:@(obj.intValue - 1)];
    }];
    DLog(@"tabsts are now %@", self.tabStops);
}

// FTCS B
- (void)terminalCommandDidStart {
    RLog(@"begin currentPromptKind=%@", @(self.currentPromptKind));
    [self closeVerifiedOSC7Window];
    const VT100PromptKind kind = self.currentPromptKind;
    self.currentPromptKind = VT100PromptKindInitial;
    // .unknown rides the initial path here too: the A handler above already
    // ran the initial branch and did not set pendingNonInitialPromptStart,
    // so we must take the initial commandDidStart path or the prompt-state
    // machine won't transition into enteringCommand.
    if (kind != VT100PromptKindInitial && kind != VT100PromptKindUnknown) {
        // This B closes a non-initial prompt (PS2 line, right-prompt). The
        // user hasn't started a new command, they're still typing the same
        // logical one. Record the closed cell range as an excluded subrange
        // on the active prompt mark so selection/share/AI consumers can
        // subtract these from the typed-command region. PR 4 will plumb
        // through the consumer side.
        [self recordPendingExcludedSubrangeForNonInitialB];
        if (self.primaryPromptAwaitingCommandStart) {
            // A B ends the whole prompt, including a non-initial prompt nested
            // inside it. reedline draws its right prompt between the primary
            // A and its only B, so this B is also the primary prompt's B.
            RLog(@"B closes a non-initial prompt nested in the primary prompt; starting command");
            self.primaryPromptAwaitingCommandStart = NO;
            [self commandDidStart];
        }
        return;
    }
    self.primaryPromptAwaitingCommandStart = NO;
    [self commandDidStart];
}

// Appends an excluded subrange of pendingNonInitialPromptStart...cursor to 
// the mark on lastPromptLine.
- (void)recordPendingExcludedSubrangeForNonInitialB {
    iTermResilientCoordinate *pending = self.pendingNonInitialPromptStart;
    self.pendingNonInitialPromptStart = nil;
    if (!pending) {
        // Defensive: a non-initial B with no preceding non-initial A. Tolerate.
        RLog(@"non-initial B with no pending start; ignoring");
        return;
    }
    // The pending RC may have been invalidated between A and B by a
    // clear-to-end, scrolled off, or otherwise promoted to .invalid by a
    // notification that ran on the mutation thread mid-OSC-burst.
    // ResilientCoordinate.coord returns VT100GridAbsCoordInvalid (-1, -1)
    // for any status != .valid; writing a (-1, -1)-anchored subrange onto
    // a real prompt mark would be worse than dropping the event.
    if (pending.status != StatusValid) {
        RLog(@"pending non-initial start RC no longer valid (status=%@); dropping",
             @(pending.status));
        return;
    }
    // Snapshot the closing coord. Build both pool variants below.
    const VT100GridAbsCoord startCoord = pending.coord;
    VT100GridAbsCoord endCoord =
        VT100GridAbsCoordMake(self.currentGrid.cursor.x,
                              self.currentGrid.cursor.y + self.numberOfScrollbackLines + self.cumulativeScrollbackOverflow);
    if (VT100GridAbsCoordOrder(endCoord, startCoord) == NSOrderedAscending) {
        // The shell drew this prompt inside a cursor save/restore and put the
        // cursor back before sending B (reedline's right prompt). The cursor
        // doesn't say where the prompt ended; it runs to the end of its row.
        RLog(@"B at %@ precedes its prompt start %@; excluding to end of row",
             VT100GridAbsCoordDescription(endCoord), VT100GridAbsCoordDescription(startCoord));
        // The range is half-open, so an end at x == width includes the row's
        // last cell. The range's end coordinate allows that.
        endCoord = VT100GridAbsCoordMake(self.width, startCoord.y);
    }
    const VT100GridAbsCoordRange absRange =
        VT100GridAbsCoordRangeMake(startCoord.x, startCoord.y, endCoord.x, endCoord.y);

    // Locate the active primary prompt mark via lastPromptLine and append.
    // Guard against the prompt mark having scrolled off (long multi-line
    // command where the primary A's line was pushed out of the visible
    // history before its closing B fired). The relative-line conversion
    // below would underflow into a huge value otherwise; screenMarkOnLine:
    // would then do an out-of-range markCache lookup.
    const long long absLine = self.lastPromptLine;
    if (absLine < 0) {
        RLog(@"no active prompt mark; dropping excluded subrange");
        return;
    }
    const long long relativeLine = absLine - self.cumulativeScrollbackOverflow;
    if (relativeLine < 0 || relativeLine > INT_MAX) {
        RLog(@"prompt mark scrolled off (absLine=%@, overflow=%@); dropping excluded subrange",
             @(absLine), @(self.cumulativeScrollbackOverflow));
        return;
    }
    id<VT100ScreenMarkReading> mark = [self screenMarkOnLine:(int)relativeLine];
    if (!mark) {
        RLog(@"no mark on lastPromptLine %@; dropping excluded subrange", @(absLine));
        return;
    }
    // lastPromptLine is not reset by FTCS C/D, so it can still point at a
    // *finished* mark when a stray non-initial A/B arrives after a full
    // cycle (some shells emit right-prompt redraws on idle). Only attach
    // to a mark that's still in its "being built" state. The auto-composer
    // sets a mark's command before the shell draws it, so check for C too.
    if (![self markIsAwaitingCommandEnd:mark]) {
        RLog(@"prompt mark on line %@ already has a command; dropping stray excluded subrange",
             @(absLine));
        return;
    }
    // Build one bound RCRange (mutation pool, against `self`) for the
    // progenitor, then derive an unbound twin via -unboundCopy for the
    // doppelganger. The EventuallyConsistentIntervalTree's mutate side
    // effect binds the unbound twin to the main-thread pool's dataSource
    // right after this closure runs on the doppelganger side.
    iTermResilientCoordinateRange *mutationRange =
        [[iTermResilientCoordinateRange alloc] initWithDataSource:self absRange:absRange];
    iTermResilientCoordinateRange *unboundRange = [mutationRange unboundCopy];
    // Remember what the prompt showed so a later erase or overwrite can be detected when the
    // command ends.
    [self.excludedSubrangeTexts setObject:[self textInExcludedAbsRange:absRange] forKey:mutationRange];

    // A prompt drawn over cells that an earlier one covered replaces it. fish redraws its right
    // prompt after every keystroke, which would otherwise add an exclusion each time.
    NSMutableIndexSet *overlapping = [NSMutableIndexSet indexSet];
    [mark.excludedSubranges enumerateObjectsUsingBlock:^(iTermResilientCoordinateRange *existing,
                                                         NSUInteger i,
                                                         BOOL *stop) {
        if (existing.start.status != StatusValid || existing.end.status != StatusValid) {
            return;
        }
        const VT100GridAbsCoordRange other = existing.absRange;
        // Half-open ranges overlap when each starts before the other ends.
        if (VT100GridAbsCoordOrder(other.start, absRange.end) == NSOrderedAscending &&
            VT100GridAbsCoordOrder(absRange.start, other.end) == NSOrderedAscending) {
            [overlapping addIndex:i];
        }
    }];
    if (overlapping.count > 0) {
        DLog(@"New excluded subrange %@ replaces %@ overlapping ones",
             VT100GridAbsCoordRangeDescription(absRange), @(overlapping.count));
    }
    [self replaceExcludedSubrangesOfMark:mark
                               atIndexes:overlapping
                       withMutationRange:mutationRange
                            unboundRange:unboundRange];
}

// FTCS C
// <A>prompt<B>command user types<C>
// output<D>
- (void)terminalCommandDidEnd {
    DLog(@"begin");
    [self closeVerifiedOSC7Window];
    [self invalidatePendingPromptState];
    [self commandDidEnd];
}

- (void)terminalAbortCommandWithAid:(NSString * _Nullable)aid {
    RLog(@"FinalTerm: terminalAbortCommand aid=%@", aid);
    [self invalidatePendingPromptState];
    // If aid targets a known open mark, abort that mark specifically + its
    // descendants. Otherwise (common case for malformed sequences without
    // aid) fall through to the legacy "abort topmost" path. Registry
    // cleanup for aid'd marks happens automatically via
    // -didRemoveObjectFromIntervalTree: as their marks leave the tree.
    if (aid != nil && self.marksByAid[aid] != nil) {
        RLog(@"terminalAbortCommandWithAid: routing to close-by-aid abort path");
        [self closeAidMarkAsAbort:aid];
        return;
    }
    RLog(@"terminalAbortCommandWithAid: aid=%@ not in registry; falling through "
         @"to legacy commandWasAborted", aid);
    [self commandWasAborted];
}

- (void)terminalSemanticTextDidStartOfType:(VT100TerminalSemanticTextType)type {
    DLog(@"begin");
    // TODO
}

- (void)terminalSemanticTextDidEndOfType:(VT100TerminalSemanticTextType)type {
    DLog(@"begin");
    // TODO
}

- (void)terminalProgressAt:(double)fraction label:(NSString *)label {
    DLog(@"begin");
     // TODO
}

- (void)terminalProgressDidFinish {
    DLog(@"begin");
    // TODO
}

- (void)terminalReturnCodeOfLastCommandWas:(NSNumber * _Nullable)returnCode
                                       aid:(NSString * _Nullable)aid {
    RLog(@"begin returnCode=%@ aid=%@", returnCode, aid);
    [self invalidatePendingPromptState];
    if (aid != nil && self.marksByAid[aid] != nil) {
        RLog(@"terminalReturnCodeOfLastCommandWas: routing to close-by-aid path "
             @"for aid=%@", aid);
        [self setReturnCodeForAidMark:aid code:returnCode];
        return;
    }
    // No aid match: fall through to today's "close topmost" path. The
    // legacy method requires a code, so we only reach it when returnCode
    // is non-nil. (If both returnCode and aid are nil the parser declined
    // to dispatch.)
    if (returnCode != nil) {
        RLog(@"terminalReturnCodeOfLastCommandWas: aid=%@ not in registry; "
             @"falling through to legacy setReturnCodeOfLastCommand:%@",
             aid, returnCode);
        [self setReturnCodeOfLastCommand:returnCode.intValue];
    } else {
        RLog(@"terminalReturnCodeOfLastCommandWas: returnCode nil and no aid "
             @"match; dropping (shouldn't happen — parser declined to dispatch)");
    }
}

- (void)terminalFinalTermCommand:(NSArray *)argv {
    DLog(@"begin %@", argv);
    // TODO
    // Currently, FinalTerm supports these commands:
  /*
   QUIT_PROGRAM,
   SEND_TO_SHELL,
   CLEAR_SHELL_COMMAND,
   SET_SHELL_COMMAND,
   RUN_SHELL_COMMAND,
   TOGGLE_VISIBLE,
   TOGGLE_FULLSCREEN,
   TOGGLE_DROPDOWN,
   ADD_TAB,
   SPLIT,
   CLOSE,
   LOG,
   PRINT_METRICS,
   COPY_TO_CLIPBOARD,
   OPEN_URL
   */
}

// version is formatted as
// <version number>;<key>=<value>;<key>=<value>...
// Older scripts may have only a version number and no key-value pairs.
// The only defined key is "shell", and the value will be tcsh, bash, zsh, fish, xonsh, or nu.
- (void)terminalSetShellIntegrationVersion:(NSString *)version {
    RLog(@"begin %@", version);
    NSArray *parts = [version componentsSeparatedByString:@";"];
    NSString *shell = nil;
    NSInteger versionNumber = [parts[0] integerValue];
    if (parts.count >= 2) {
        NSMutableDictionary *params = [NSMutableDictionary dictionary];
        for (NSString *kvp in [parts subarrayWithRange:NSMakeRange(1, parts.count - 1)]) {
            NSRange equalsRange = [kvp rangeOfString:@"="];
            if (equalsRange.location == NSNotFound) {
                continue;
            }
            NSString *key = [kvp substringToIndex:equalsRange.location];
            NSString *value = [kvp substringFromIndex:NSMaxRange(equalsRange)];
            params[key] = value;
        }
        shell = params[@"shell"];
    }

    NSDictionary<NSString *, NSNumber *> *latestVersionByShell;
    if ([iTermPreferences boolForKey:kPreferenceKeyNotifyOnlyForCriticalShellIntegrationUpdates]) {
        latestVersionByShell = @{ @"tcsh": @2,
                                  @"bash": @5,
                                  @"zsh": @5,
                                  @"fish": @5 };
    } else {
#include "iTermLatestVersionByShell.h"
    }
    NSInteger latestKnownVersion = [latestVersionByShell[shell ?: @""] integerValue];
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenDidReportShellIntegrationVersion:versionNumber shell:shell];
        if (shell) {
            DLog(@"shell=%@", shell);
            [delegate screenDidDetectShell:shell];
        }
        if (!shell || versionNumber < latestKnownVersion) {
            DLog(@"suggest upgrade");
            [delegate screenSuggestShellIntegrationUpgrade];
        }
    } name:@"set shell integration version"];
}

- (void)terminalWraparoundModeDidChangeTo:(BOOL)newValue {
    DLog(@"begin %@", @(newValue));
    self.wraparoundMode = newValue;
}

- (void)terminalTypeDidChange {
    DLog(@"begin");
    self.ansi = [self.terminal isAnsi];
}

- (void)terminalInsertModeDidChangeTo:(BOOL)newValue {
    DLog(@"begin %@", @(newValue));
    self.insert = newValue;
}

- (int)terminalChecksumInRectangle:(VT100GridRect)rect {
    DLog(@"begin %@", VT100GridRectDescription(rect));
    // DECRQCRA reports a 16-bit checksum. Sum in unsigned arithmetic, which wraps, and reduce to
    // 16 bits; the sum of a large screen of wide characters overflowed int.
    unsigned int result = 0;
    // Rows below the screen hold nothing. Reading them would wrap around onto the screen's own
    // rows, and a huge height would loop once per row.
    // The sums are formed in a wider type so a huge size cannot overflow them.
    const int bottom = (int)MIN((long long)rect.origin.y + rect.size.height, (long long)self.currentGrid.size.height);
    const int right = (int)MIN((long long)rect.origin.x + rect.size.width, (long long)self.width);
    for (int y = rect.origin.y; y < bottom; y++) {
        const screen_char_t *theLine = [self.currentGrid screenCharsAtLineNumber:y];
        for (int x = rect.origin.x; x < right; x++) {
            unichar code = theLine[x].code;
            // iTerm2's private codes (the right half of a wide character, the cells a tab skips)
            // are bookkeeping, not text. A complex character's or an image's code is a registry
            // index instead, so it is never private.
            BOOL isPrivate = (!theLine[x].complexChar &&
                              !theLine[x].image &&
                              code >= ITERM2_PRIVATE_BEGIN &&
                              code <= ITERM2_PRIVATE_END);
            if (code && !isPrivate) {
                NSString *s = ScreenCharToStr(&theLine[x]);
                for (int i = 0; i < s.length; i++) {
                    result += [s characterAtIndex:i];
                }
            }
        }
    }
    return (int)(result & 0xFFFF);
}

- (NSString *)terminalProfileName {
    DLog(@"begin");
    return self.config.profileName;
}

- (VT100GridRect)terminalScrollRegion {
    DLog(@"begin");
    return self.currentGrid.scrollRegionRect;
}

- (NSArray<NSString *> *)terminalSGRCodesInRectangle:(VT100GridRect)screenRect {
    DLog(@"begin %@", VT100GridRectDescription(screenRect));
    __block NSMutableOrderedSet<NSString *> *codes = nil;
    VT100GridRect rect = screenRect;
    // Rows below the screen hold nothing. Enumerating them would wrap around onto the screen's
    // own rows, and a huge height would loop once per row.
    const int gridHeight = self.currentGrid.size.height;
    const int firstRow = MIN(screenRect.origin.y, gridHeight);
    rect.size.height = MIN(rect.size.height, gridHeight - firstRow);
    rect.origin.y = firstRow + [self.linebuffer numLinesWithWidth:self.currentGrid.size.width];
    const int right = (int)MIN((long long)rect.origin.x + rect.size.width, (long long)self.width);
    [self enumerateLinesInRange:NSMakeRange(rect.origin.y, rect.size.height)
                          block:^(int y,
                                  ScreenCharArray *sca,
                                  iTermImmutableMetadata metadata,
                                  BOOL *stop) {
        const screen_char_t *theLine = sca.line;
        id<iTermExternalAttributeIndexReading> eaIndex = iTermImmutableMetadataGetExternalAttributesIndex(metadata);
        for (int x = rect.origin.x; x < right; x++) {
            // Empty cells count too, as in xterm: they hold attributes that DECCARA and
            // erasing with a background color can set.
            const screen_char_t c = theLine[x];
            NSOrderedSet<NSString *> *charCodes = [VT100Terminal sgrCodesForCharacter:c
                                                                   externalAttributes:eaIndex[x]];
            if (!codes) {
                codes = [charCodes mutableCopy];
            } else {
                [codes intersectSet:charCodes.set];
                if (!codes.count) {
                    *stop = YES;
                    return;
                }
            }
        }
    }];
    // With no cells to look at, report the reset that every report starts with, as xterm does,
    // rather than an empty parameter list.
    return codes.array ?: @[ @"0" ];
}

- (void)terminalWillReceiveFileNamed:(NSString *)name
                              ofSize:(NSInteger)size
                          completion:(void (^)(BOOL ok))completion {
    RLog(@"begin name=%@ size=%@", RLogRedact(name, @"[name]"), @(size));
    dispatch_queue_t queue = _queue;
    __weak __typeof(self) weakSelf = self;
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate,
                                         iTermTokenExecutorUnpauser * _Nonnull unpauser) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            DLog(@"dealloced");
            [unpauser unpause];
            return;
        }
        BOOL promptIfBig = YES;
        // This has a runloop
        const BOOL ok = [delegate screenConfirmDownloadAllowed:name
                                                          size:size
                                                 displayInline:NO
                                                   promptIfBig:&promptIfBig];
        if (ok) {
            DLog(@"ok");
            [delegate screenWillReceiveFileNamed:name ofSize:size preconfirmed:!promptIfBig];
        }
        dispatch_async(queue, ^{
            DLog(@"finish");
            completion(ok);
            [unpauser unpause];
        });
    } name:@"will receive file"];
};

- (void)terminalWillReceiveInlineFileNamed:(NSString *)name
                                    ofSize:(NSInteger)size
                                     width:(int)width
                                     units:(VT100TerminalUnits)widthUnits
                                    height:(int)height
                                     units:(VT100TerminalUnits)heightUnits
                       preserveAspectRatio:(BOOL)preserveAspectRatio
                                     inset:(NSEdgeInsets)inset
                                      type:(NSString *)type
                                 forceWide:(BOOL)forceWide
                                completion:(void (^)(BOOL ok))completion {
    RLog(@"begin name=%@ size=%@ width=%@ widthUnits=%@ height=%@ heightUnits=%@ preserveAR=%@ inset=%f,%f,%f,%f type=%@",
         RLogRedact(name, @"[name]"), @(size), @(width), @(widthUnits), @(height), @(heightUnits), @(preserveAspectRatio), inset.top, inset.bottom, inset.left, inset.right, type);
    __weak __typeof(self) weakSelf = self;
    dispatch_queue_t queue = _queue;
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate,
                                         iTermTokenExecutorUnpauser * _Nonnull unpauser) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            completion(NO);
            [unpauser unpause];
            DLog(@"dealloced");
            return;
        }
        [weakSelf reallyWillReceiveInlineFileNamed:name
                                            ofSize:size
                                             width:width
                                             units:widthUnits
                                            height:height
                                             units:heightUnits
                               preserveAspectRatio:preserveAspectRatio
                                             inset:inset
                                              type:type
                                         forceWide:forceWide
                                          delegate:delegate
                                             queue:queue
                                        completion:^(BOOL ok) {
            // Runs on queue
            completion(ok);
            [unpauser unpause];
        }];
    } name:@"will receive inline file"];
}

// Main queue, unmanaged
- (void)reallyWillReceiveInlineFileNamed:(NSString *)name
                                  ofSize:(NSInteger)size
                                   width:(int)width
                                   units:(VT100TerminalUnits)widthUnits
                                  height:(int)height
                                   units:(VT100TerminalUnits)heightUnits
                     preserveAspectRatio:(BOOL)preserveAspectRatio
                                   inset:(NSEdgeInsets)inset
                                    type:(NSString *)type
                               forceWide:(BOOL)forceWide
                                delegate:(id<VT100ScreenDelegate>)delegate
                                   queue:(dispatch_queue_t)queue
                              completion:(void (^)(BOOL ok))completion {
    DLog(@"begin name=%@ size=%@ width=%@ widthUnits=%@ height=%@ heightUnits=%@ preserveAR=%@ inset=%f,%f,%f,%f type=%@",
         name, @(size), @(width), @(widthUnits), @(height), @(heightUnits), @(preserveAspectRatio), inset.top, inset.bottom, inset.left, inset.right, type);
    BOOL promptIfBig = YES;
    const BOOL allowed = [delegate screenConfirmDownloadAllowed:name
                                                           size:size
                                                  displayInline:YES
                                                    promptIfBig:&promptIfBig];
    DLog(@"allowed=%@", @(allowed));
    __weak __typeof(self) weakSelf = self;
    dispatch_async(queue, ^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf || !allowed) {
            completion(NO);
            DLog(@"dealloced");
            return;
        }
        DLog(@"make helper");
        const CGFloat scale = strongSelf.config.backingScaleFactor;
        strongSelf.inlineImageHelper = [[VT100InlineImageHelper alloc] initWithName:name
                                                                              width:width
                                                                         widthUnits:widthUnits
                                                                             height:height
                                                                        heightUnits:heightUnits
                                                                        scaleFactor:scale
                                                                preserveAspectRatio:preserveAspectRatio
                                                                              inset:inset
                                                                               type:type
                                                                       preconfirmed:!promptIfBig
                                                                          forceWide:forceWide];
        strongSelf.inlineImageHelper.delegate = self;
        completion(YES);
    });
}

- (void)terminalFileReceiptEndedUnexpectedly {
    RLog(@"begin");
    [self fileReceiptEndedUnexpectedly];
}

- (void)terminalDidReceiveBase64FileData:(NSString *)data {
    DLog(@"begin");
    data = [data stringByReplacingOccurrencesOfString:@"\r" withString:@""];
    data = [data stringByReplacingOccurrencesOfString:@"\n" withString:@""];
    if (self.inlineImageHelper) {
        DLog(@"append");
        [self.inlineImageHelper appendBase64EncodedData:data];
    } else {
        dispatch_queue_t queue = _queue;
        __weak __typeof(self) weakSelf = self;
        [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate,
                                             iTermTokenExecutorUnpauser * _Nonnull unpauser) {
            DLog(@"call out to delegate");
            __block BOOL confirmed = NO;
            [delegate screenDidReceiveBase64FileData:data
                                             confirm:^void(NSString *name,
                                                           NSInteger lengthBefore,
                                                           NSInteger lengthAfter) {
                confirmed = YES;
                __strong __typeof(self) strongSelf = weakSelf;
                if (!strongSelf) {
                    [unpauser unpause];
                    DLog(@"dealloced");
                    return;
                }
                DLog(@"confirm");
                [strongSelf confirmBigDownloadWithBeforeSize:lengthBefore
                                                   afterSize:lengthAfter
                                                        name:name
                                                    delegate:delegate
                                                       queue:queue
                                                    unpauser:unpauser];
            }];
            if (!confirmed){
                [unpauser unpause];
            }
        } name:@"did receive base64 file"];
    }
}

- (void)terminalAppendSixelData:(NSData *)data {
    DLog(@"begin");
    VT100InlineImageHelper *helper = [[VT100InlineImageHelper alloc] initWithSixelData:data
                                                                           scaleFactor:self.config.backingScaleFactor];
    helper.delegate = self;
    const VT100GridCoord savedCursor = self.currentGrid.cursor;
    if (self.terminal.sixelDisplayMode) {
        [self.currentGrid setCursor:VT100GridCoordMake(0, 0)];
        helper.sixelDisplayMode = YES;
    }
    [helper writeToGrid:self.currentGrid];
    if (self.terminal.sixelDisplayMode) {
        [self.currentGrid setCursor:savedCursor];
    } else {
        [self.currentGrid setCursorX:savedCursor.x];
    }
}

- (NSSize)terminalCellSizeInPoints:(double *)scaleOut {
    DLog(@"begin");
    *scaleOut = self.config.backingScaleFactor;
    return self.config.cellSize;
}

- (void)terminalSetUnicodeVersion:(NSInteger)unicodeVersion {
    DLog(@"begin %@", @(unicodeVersion));
    if (unicodeVersion == self.config.unicodeVersion) {
        DLog(@"Short-circuit unicode version update with no change");
        return;
    }
    // This will change the profile. Use unmanaged+paused to avoid reentrancy.
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate,
                                         iTermTokenExecutorUnpauser * _Nonnull unpauser) {
        [delegate screenSetUnicodeVersion:unicodeVersion];
        [unpauser unpause];
    } name:@"set unicode version"];
}

- (NSInteger)terminalUnicodeVersion {
    DLog(@"begin");
    return self.config.unicodeVersion;
}

- (void)terminalSetLabel:(NSString *)label forKey:(NSString *)keyName {
    DLog(@"begin label=%@ keyName=%@", label, keyName);
    const long long absLineOfCursor = [self absLineOfCursor];
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenSetLabel:label forKey:keyName absLineOfCursor:absLineOfCursor];
    } name:@"set label for key"];
}

- (void)terminalPushKeyLabels:(NSString *)value {
    DLog(@"begin %@", value);
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenPushKeyLabels:value];
    } name:@"push key labels"];
}

- (void)terminalPopKeyLabels:(NSString *)value {
    DLog(@"begin %@", value);
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenPopKeyLabels:value];
    } name:@"pop key labels"];
}

// fg=ff0080,bg=srgb:808080
static NSCharacterSet *iTermNonASCIIDigitCharacterSet(void) {
    static NSCharacterSet *set;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
    });
    return set;
}

static NSCharacterSet *iTermASCIIDigitCharacterSet(void) {
    static NSCharacterSet *set;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
    });
    return set;
}

static NSCharacterSet *iTermNonASCIIDecimalCharacterSet(void) {
    static NSCharacterSet *set;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789."] invertedSet];
    });
    return set;
}

// A non-empty string of only ASCII 0-9. Unlike -it_isNumeric (which uses
// decimalDigitCharacterSet), this rejects non-ASCII digits that -integerValue
// would parse as 0.
static BOOL iTermStringIsASCIIDigits(NSString *string) {
    if (string.length == 0) {
        return NO;
    }
    return [string rangeOfCharacterFromSet:iTermNonASCIIDigitCharacterSet()].location == NSNotFound;
}

// An ASCII decimal: only 0-9 and at most one dot, with at least one digit. Lenient
// about a leading or trailing dot (".5", "1.").
static BOOL iTermStringIsASCIIDecimal(NSString *string) {
    if (string.length == 0 || [string rangeOfCharacterFromSet:iTermNonASCIIDecimalCharacterSet()].location != NSNotFound) {
        return NO;
    }
    if ([[string componentsSeparatedByString:@"."] count] > 2) {
        return NO;
    }
    return [string rangeOfCharacterFromSet:iTermASCIIDigitCharacterSet()].location != NSNotFound;
}

- (void)terminalSetColorNamed:(NSString *)name to:(NSString *)colorString {
    DLog(@"begin name=%@ colorString=%@", name, colorString);
    if ([name isEqualToString:@"preset"]) {
        [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
            DLog(@"handle preset");
            [delegate screenSelectColorPresetNamed:colorString];
        } name:@"set color 1"];
        return;
    }
    if ([colorString isEqualToString:@"default"] && [name isEqualToString:@"tab"]) {
        [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
            DLog(@"handle default");
            [delegate screenSetCurrentTabColor:nil];
        } name:@"set color 2"];
        return;
    }

    // Colors whose profile key is not in the color map. Resolved directly to a
    // profile key, used both to decide alpha capability below and to write the
    // value later.
    NSDictionary *names2 = @{ @"badge": KEY_BADGE_COLOR };

    NSColor *color = nil;
    NSString *bindingExpression = nil;
    if ([colorString hasPrefix:@"i:"]) {
        // Bind this color setting to palette index N so it tracks the live palette
        // instead of freezing an RGB value. Indices 0-15 follow the loaded preset
        // and dark mode; 16-255 are the fixed 6x6x6 cube and grayscale ramp. This
        // writes an expression binding (see iTermColorScopeVariables) rather than
        // a concrete color. An optional @A suffix (0-1) applies transparency, but
        // only for colors that honor alpha (currently the badge).
        NSString *rest = [colorString substringFromIndex:2];
        NSString *indexString = rest;
        NSString *alphaString = nil;
        const NSInteger at = [rest rangeOfString:@"@"].location;
        if (at != NSNotFound) {
            indexString = [rest substringToIndex:at];
            alphaString = [rest substringFromIndex:at + 1];
        }
        // Require ASCII digits only. -it_isNumeric uses decimalDigitCharacterSet,
        // which matches non-ASCII digits (Arabic-Indic, fullwidth, ...) that
        // -integerValue then parses as 0, so "i:٣" would silently bind to index 0.
        if (!iTermStringIsASCIIDigits(indexString)) {
            DLog(@"non-ASCII-numeric palette index %@", indexString);
            return;
        }
        const NSInteger index = [indexString integerValue];
        if (index < 0 || index > 255) {
            DLog(@"palette index %@ out of range", @(index));
            return;
        }
        NSString *paletteExpression = [iTermColorScopeVariables expressionForPaletteIndex:index];
        // Gate alpha on the single source of truth,
        // +[iTermProfilePreferences colorKeyHonorsAlpha:], applied to this name's
        // resolved profile key rather than a hardcoded name. Today only the badge
        // is both a SetColors target and alpha-honoring; the cursor guide honors
        // alpha but is not a SetColors target, so it gets alpha via a settings-panel
        // with_alpha binding. If a future alpha-honoring color becomes a SetColors
        // target, adding it to the resolution below is enough.
        // Only profile-only colors (names2) can honor alpha: colorKeyHonorsAlpha:
        // is YES for badge and cursor guide, and tab is not alpha-honoring, so the
        // color-map names never reach here.
        NSString *targetBaseKeyForAlpha = names2[name];
        const BOOL alphaCapable = (targetBaseKeyForAlpha != nil &&
                                   [iTermProfilePreferences colorKeyHonorsAlpha:targetBaseKeyForAlpha]);
        if (alphaString.length > 0 && alphaCapable) {
            // Validate as an ASCII decimal in [0,1], so non-ASCII digits, which
            // -doubleValue reads as 0 and would make an invisible badge, are
            // rejected. Leading/trailing dots (".5", "1.") are accepted here and
            // fixed by the %g canonicalization below, which also emits a leading
            // digit the expression grammar requires and is not localized.
            const double alphaValue = alphaString.doubleValue;
            if (!iTermStringIsASCIIDecimal(alphaString) || alphaValue < 0.0 || alphaValue > 1.0) {
                DLog(@"invalid alpha %@", alphaString);
                return;
            }
            // Fixed-point (not %g, which can emit scientific notation like "5e-05"
            // for a tiny alpha that the expression grammar would reject). Four
            // decimals exceed 8-bit alpha precision and always parse.
            NSString *canonicalAlpha = [NSString stringWithFormat:@"%.4f", alphaValue];
            bindingExpression = [NSString stringWithFormat:@"iterm2.with_alpha(color: %@, alpha: %@)",
                                 paletteExpression, canonicalAlpha];
        } else {
            if (alphaString.length > 0) {
                DLog(@"alpha ignored: %@ does not honor alpha", name);
            }
            bindingExpression = paletteExpression;
        }
    } else {
        NSInteger colon = [colorString rangeOfString:@":"].location;
        NSString *cs;
        NSString *hex;
        if (colon != NSNotFound && colon + 1 != colorString.length && colon != 0) {
            DLog(@"found color space");
            cs = [colorString substringToIndex:colon];
            hex = [colorString substringFromIndex:colon + 1];
        } else {
            DLog(@"use default color space");
            if ([iTermAdvancedSettingsModel p3]) {
                cs = @"p3";
            } else {
                cs = @"srgb";
            }
            hex = colorString;
        }
        NSDictionary *colorSpaces = @{ @"srgb": [NSColorSpace sRGBColorSpace],
                                       @"rgb": [NSColorSpace genericRGBColorSpace],
                                       @"p3": [NSColorSpace displayP3ColorSpace] };
        NSColorSpace *colorSpace = colorSpaces[cs] ?: [NSColorSpace it_defaultColorSpace];
        if (!colorSpace) {
            DLog(@"failed to make colorspace from %@", cs);
            return;
        }

        DLog(@"hex=%@", hex);
        CGFloat r, g, b;
        if (hex.length == 6) {
            NSScanner *scanner = [NSScanner scannerWithString:hex];
            unsigned int rgb = 0;
            if (![scanner scanHexInt:&rgb]) {
                return;
            }
            r = ((rgb >> 16) & 0xff);
            g = ((rgb >> 8) & 0xff);
            b = ((rgb >> 0) & 0xff);
        } else if (hex.length == 3) {
            NSScanner *scanner = [NSScanner scannerWithString:hex];
            unsigned int rgb = 0;
            if (![scanner scanHexInt:&rgb]) {
                return;
            }
            r = ((rgb >> 8) & 0xf) | ((rgb >> 4) & 0xf0);
            g = ((rgb >> 4) & 0xf) | ((rgb >> 0) & 0xf0);
            b = ((rgb >> 0) & 0xf) | ((rgb << 4) & 0xf0);
        } else {
            DLog(@"fail");
            return;
        }
        CGFloat components[4] = { r / 255.0, g / 255.0, b / 255.0, 1.0 };
        color = [NSColor colorWithColorSpace:colorSpace
                                  components:components
                                       count:sizeof(components) / sizeof(*components)];
    }
    if (!bindingExpression) {
        DLog(@"color=%@", color);
        if (!color) {
            return;
        }
    }

    if ([name isEqualToString:@"tab"]) {
        [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
            if (bindingExpression) {
                DLog(@"tab binding %@", bindingExpression);
                [delegate screenSetColorBinding:bindingExpression forProfileKey:KEY_TAB_COLOR];
            } else {
                DLog(@"tab");
                [delegate screenSetCurrentTabColor:color];
            }
        } name:@"set color 3"];
        return;
    }

    NSDictionary *names = @{ @"fg": @(kColorMapForeground),
                             @"bg": @(kColorMapBackground),
                             @"bold": @(kColorMapBold),
                             @"link": @(kColorMapLink),
                             @"match": @(kColorMapMatch),
                             @"selbg": @(kColorMapSelection),
                             @"selfg": @(kColorMapSelectedText),
                             @"curbg": @(kColorMapCursor),
                             @"curfg": @(kColorMapCursorText),
                             @"underline": @(kColorMapUnderline),

                             @"black": @(kColorMapAnsiBlack),
                             @"red": @(kColorMapAnsiRed),
                             @"green": @(kColorMapAnsiGreen),
                             @"yellow": @(kColorMapAnsiYellow),
                             @"blue": @(kColorMapAnsiBlue),
                             @"magenta": @(kColorMapAnsiMagenta),
                             @"cyan": @(kColorMapAnsiCyan),
                             @"white": @(kColorMapAnsiWhite),

                             @"br_black": @(kColorMapAnsiBlack + kColorMapAnsiBrightModifier),
                             @"br_red": @(kColorMapAnsiRed + kColorMapAnsiBrightModifier),
                             @"br_green": @(kColorMapAnsiGreen + kColorMapAnsiBrightModifier),
                             @"br_yellow": @(kColorMapAnsiYellow + kColorMapAnsiBrightModifier),
                             @"br_blue": @(kColorMapAnsiBlue + kColorMapAnsiBrightModifier),
                             @"br_magenta": @(kColorMapAnsiMagenta + kColorMapAnsiBrightModifier),
                             @"br_cyan": @(kColorMapAnsiCyan + kColorMapAnsiBrightModifier),
                             @"br_white": @(kColorMapAnsiWhite + kColorMapAnsiBrightModifier) };

    NSNumber *keyNumber = names[name];
    DLog(@"name=%@", name);
    if (!keyNumber && !names2[name]) {
        DLog(@"fail");
        return;
    }
    DLog(@"key=%@", keyNumber);
    if (!bindingExpression && keyNumber && [self setColorWithoutPausing:color forKey:keyNumber.intValue]) {
        return;
    }
    __weak __typeof(self) weakSelf = self;
    [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            DLog(@"dealloced");
            return;
        }
        NSString *profileKey;
        if (keyNumber) {
            profileKey = [strongSelf.mainThreadCopy.colorMap profileKeyForColorMapKey:keyNumber.integerValue];
        } else {
            profileKey = [strongSelf.mainThreadCopy.colorMap profileKeyForBaseKey:names2[name]];
        }
        if (bindingExpression) {
            DLog(@"bind %@=%@", profileKey, bindingExpression);
            [delegate screenSetColorBinding:bindingExpression forProfileKey:profileKey];
        } else {
            DLog(@"set %@=%@", profileKey, color);
            [delegate screenSetColor:color
                          profileKey:profileKey];
        }
    } name:@"set color 4"];
}

- (void)terminalCustomEscapeSequenceWithParameters:(NSDictionary<NSString *, NSString *> *)parameters
                                           payload:(NSString *)payload {
    DLog(@"begin params=%@ payload=%@", parameters, payload);
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenDidReceiveCustomEscapeSequenceWithParameters:parameters
                                                             payload:payload];
    } name:@"custom esc sequence"];
}

- (void)terminalRepeatPreviousCharacter:(int)times {
    DLog(@"begin %@", @(times));
    if (![iTermAdvancedSettingsModel supportREPCode]) {
        DLog(@"Unsupported");
        return;
    }
    if (self.lastCharacter.code) {
        DLog(@"Have last character");
        int length = 1;
        screen_char_t chars[2];
        chars[0] = self.lastCharacter;
        if (self.lastCharacterIsDoubleWidth) {
            length++;
            chars[1] = self.lastCharacter;
            ScreenCharSetDWC_RIGHT(&chars[1]);
            chars[1].complexChar = NO;
        }

        const screen_char_t foregroundColorCode = self.terminal.foregroundColorCode;
        const screen_char_t backgroundColorCode = self.terminal.backgroundColorCode;
        NSString *string = ScreenCharToStr(chars);
        // Read on the mutation thread. The side effect runs on the main thread.
        const BOOL isPlainText = (self.lastCharacter.complexChar || self.lastCharacter.code >= ' ');
        const NSStringEncoding encoding = self.terminal.encoding;
        for (int i = 0; i < times; i++) {
            [self appendScreenCharArrayAtCursor:chars
                                         length:length
                         externalAttributeIndex:[iTermUniformExternalAttributes withAttribute:self.lastExternalAttribute]
                                       rtlFound:NO
                                        dwcFree:!self.lastCharacterIsDoubleWidth];
            [self appendStringToTriggerLine:string];
            if (self.config.loggingEnabled) {
                const BOOL atPrompt = _promptStateMachine.isAtPrompt;
                id<iTermColorMapReading> colorMap = self.colorMapForLogging;
                [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
                    DLog(@"begin side-effect");
                    [delegate screenDidAppendStringToCurrentLine:string
                                                     isPlainText:isPlainText
                                                      foreground:foregroundColorCode
                                                      background:backgroundColorCode
                                                        atPrompt:atPrompt
                                                        encoding:encoding
                                                        colorMap:colorMap];
                } name:@"repeat previous char"];
            }
        }
    }
}

- (void)terminalReportFocusWillChangeTo:(BOOL)reportFocus {
    DLog(@"begin %@", @(reportFocus));
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenReportFocusWillChangeTo:reportFocus];
    } name:@"report focus change"];
}

- (void)terminalPasteBracketingWillChangeTo:(BOOL)bracket {
    DLog(@"begin %@", @(bracket));
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenReportPasteBracketingWillChangeTo:bracket];
    } name:@"paste bracketing"];
}

- (void)terminalReportKeyUpDidChange:(BOOL)reportKeyUp {
    DLog(@"begin %@", @(reportKeyUp));
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenReportKeyUpDidChange:reportKeyUp];
    } name:@"report key-up"];
}

- (BOOL)terminalIsInAlternateScreenMode {
    DLog(@"begin");
    return self.currentGrid == self.altGrid;
}

- (NSString *)terminalTopBottomRegionString {
    DLog(@"begin");
    if (!self.currentGrid.haveRowScrollRegion) {
        DLog(@"No region");
        return @"";
    }
    return [NSString stringWithFormat:@"%d;%d", self.currentGrid.topMargin + 1, self.currentGrid.bottomMargin + 1];
}

- (NSString *)terminalLeftRightRegionString {
    DLog(@"begin");
    if (!self.currentGrid.haveColumnScrollRegion) {
        DLog(@"no region");
        return @"";
    }
    return [NSString stringWithFormat:@"%d;%d", self.currentGrid.leftMargin + 1, self.currentGrid.rightMargin + 1];
}

- (iTermPromise<NSString *> *)terminalStringForKeypressWithCode:(unsigned short)keyCode
                                                          flags:(NSEventModifierFlags)flags
                                                     characters:(NSString *)characters
                                    charactersIgnoringModifiers:(NSString *)charactersIgnoringModifiers {
    DLog(@"begin keyCode=%@ flags=%@ chars=%@ cim=%@", @(keyCode), @(flags), characters, charactersIgnoringModifiers);
    return [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
        [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
            DLog(@"begin side-effect");
            NSString *value = [delegate screenStringForKeypressWithCode:keyCode
                                                                  flags:flags
                                                             characters:characters
                                            charactersIgnoringModifiers:charactersIgnoringModifiers];
            DLog(@"value=%@", value);
            if (value) {
                [seal fulfill:value];
            } else {
                [seal rejectWithDefaultError];
            }
            [unpauser unpause];
        } name:@"string for keypress"];
    }];
}

- (dispatch_queue_t)terminalQueue {
    DLog(@"begin");
    return _queue;
}

- (id)terminalPause {
    DLog(@"begin");
    return [self.tokenExecutor pauseWithReason:@"Terminal capability query"];
}

- (void)terminalApplicationKeypadModeDidChange:(BOOL)mode {
    DLog(@"begin %@", @(mode));
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        DLog(@"begin side-effect");
        [delegate screenApplicationKeypadModeDidChange:mode];
    } name:@"keypad mode did change"];
}

- (VT100SavedColorsSlot *)terminalSavedColorsSlot {
    DLog(@"begin");
    return self.colorMap.savedColorsSlot;
}

- (void)terminalRestoreColorsFromSlot:(VT100SavedColorsSlot *)slot {
    DLog(@"begin %@", slot);
    [self restoreColorsFromSlot:slot];
}

- (int)terminalMaximumTheoreticalImageDimension {
    DLog(@"begin");
    return self.config.maximumTheoreticalImageDimension;
}

- (void)terminalInsertColumns:(int)n {
    DLog(@"begin %@", @(n));
    [self insertColumns:n];
}

- (void)terminalDeleteColumns:(int)n {
    DLog(@"begin %@", @(n));
    [self deleteColumns:n];
}

- (void)terminalSetAttribute:(int)sgrAttribute inRect:(VT100GridRect)rect {
    DLog(@"begin attr=%@ rect=%@", @(sgrAttribute), VT100GridRectDescription(rect));
    [self setAttribute:sgrAttribute inRect:rect];
}

- (void)terminalToggleAttribute:(int)sgrAttribute inRect:(VT100GridRect)rect {
    DLog(@"begin attr=%@ rect=%@", @(sgrAttribute), VT100GridRectDescription(rect));
    [self toggleAttribute:sgrAttribute inRect:rect];
}

- (void)terminalCopyFrom:(VT100GridRect)source to:(VT100GridCoord)dest {
    DLog(@"begin %@ -> %@", VT100GridRectDescription(source), VT100GridCoordDescription(dest));
    [self copyFrom:source to:dest];
}

- (void)terminalFillRectangle:(VT100GridRect)rect withCharacter:(unichar)inputChar {
    DLog(@"begin rect=%@ char=%@", VT100GridRectDescription(rect), @(inputChar));
    screen_char_t c = {
        .code = inputChar
    };
    if ([self.charsetUsesLineDrawingMode containsObject:@(self.terminal.charset)]) {
        ConvertCharsToGraphicsCharset(&c, 1);
    }
    CopyForegroundColor(&c, [self.terminal foregroundColorCode]);
    CopyBackgroundColor(&c, [self.terminal backgroundColorCode]);

    // Only preserve SGR attributes. image is OSC, not SGR.
    c.image = 0;
    c.virtualPlaceholder = NO;

    [self fillRectangle:rect
                   with:c
     externalAttributes:[self.terminal externalAttributes]];
}

- (void)terminalEraseRectangle:(VT100GridRect)rect {
    DLog(@"begin %@", VT100GridRectDescription(rect));
    screen_char_t c = [self.currentGrid defaultChar];
    c.code = ' ';
    [self fillRectangle:rect with:c externalAttributes:nil];
}

- (void)terminalSetCharset:(int)charset toLineDrawingMode:(BOOL)lineDrawingMode {
    DLog(@"begin charset=%@ lineDrawingMode=%@", @(charset), @(lineDrawingMode));
    [self setCharacterSet:charset usesLineDrawingMode:lineDrawingMode];
}

- (void)terminalNeedsRedraw {
    DLog(@"begin");
    [self.currentGrid markAllCharsDirty:YES updateTimestamps:NO];
}

- (void)terminalDidChangeSendModifiers {
    DLog(@"begin");
    // CSI u is too different from xterm's modifyOtherKeys to allow the terminal to change it with
    // xterm's control sequences. Lots of strange problems appear with vim. For example, mailing
    // list thread with subject "Control Keys Failing After System Bell".
    // TODO: terminal_.sendModifiers[i] holds the settings. See xterm's modifyOtherKeys and friends.
    // Use a joined side effect so that this object gets an updated config, which is used to report
    // keystrokes via DCS_REQUEST_TERMCAP_TERMINFO.
    [self addJoinedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenSendModifiersDidChange];
    } name:@"change send modifiers"];
}

- (void)terminalDidResetKeyReportingLocally {
    DLog(@"begin");
    [self addJoinedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenDidResetKeyReportingLocally];
    } name:@"key reporting reset locally"];
}

- (void)terminalKeyReportingFlagsDidChange:(BOOL)wholeValueReplaced {
    DLog(@"begin");
    // It's safe to do this because it won't be reeentrant and it's necessary because it syncs
    // afterwards (this change is reporable). It's joined so we get the updated config and can
    // respond to DCS_REQUEST_TERMCAP_TERMINFO properly.
    [self addJoinedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenKeyReportingFlagsDidChange:wholeValueReplaced];
    } name:@"key reporting flags did change"];
}

- (void)terminalDidFinishReceivingFile {
    DLog(@"begin");
    if (self.inlineImageHelper) {
        DLog(@"have helper");
        [self.inlineImageHelper writeToGrid:self.currentGrid];
        self.inlineImageHelper = nil;
        // TODO: Handle objects other than images.
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"begin side-effect");
            [delegate screenDidFinishReceivingInlineFile];
        } name:@"finished receiving file 1"];
    } else {
        DLog(@"Download finished");
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"begin side-effect");
            [delegate screenDidFinishReceivingFile];
        } name:@"finished receiving file 2"];
    }
}

- (void)terminalRequestUpload:(NSString *)args {
    DLog(@"begin %@", args);
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        DLog(@"begin side-effect");
        [delegate screenRequestUpload:args completion:^{
            [unpauser unpause];
        }];
    } name:@"request upload"];
}

- (void)terminalPasteboardReceiptEndedUnexpectedly {
    DLog(@"begin");
    self.pasteboardString = nil;
}

- (void)terminalSoftAlternateScreenModeDidChange {
    DLog(@"begin");
    [self softAlternateScreenModeDidChange];
}

- (void)terminalSelectiveEraseRectangle:(VT100GridRect)rect {
    DLog(@"begin %@", VT100GridRectDescription(rect));
    [self selectiveEraseRectangle:rect];
}

- (void)terminalSelectiveEraseInDisplay:(int)mode {
    DLog(@"begin %@", @(mode));
    BOOL before = NO;
    BOOL after = NO;
    switch (mode) {
        case 0:
            after = YES;
            break;
        case 1:
            before = YES;
            break;
        case 2:
            before = YES;
            after = YES;
            break;
    }
    // Unlike DECSERA, this does erase attributes.
    [self eraseInDisplayBeforeCursor:before afterCursor:after decProtect:YES];
}

- (void)terminalSelectiveEraseInLine:(int)mode {
    DLog(@"begin %@", @(mode));
    switch (mode) {
        case 0:
            // Like EL 0, this keeps the column holding the last character printed when a wrap is
            // pending.
            [self selectiveEraseRange:VT100GridCoordRangeMake(self.currentGrid.cursorX,
                                                              self.currentGrid.cursorY,
                                                              self.currentGrid.size.width,
                                                              self.currentGrid.cursorY)
                      eraseAttributes:YES];
            return;
        case 1:
            // Through the column holding the last character printed when a wrap is pending, as
            // EL 1 does.
            [self selectiveEraseRange:VT100GridCoordRangeMake(0,
                                                              self.currentGrid.cursorY,
                                                              self.currentGrid.pendingWrapAwareCursorX + 1,
                                                              self.currentGrid.cursorY)
                      eraseAttributes:YES];
            return;
        case 2:
            [self selectiveEraseRange:VT100GridCoordRangeMake(0,
                                                              self.currentGrid.cursorY,
                                                              self.currentGrid.size.width,
                                                              self.currentGrid.cursorY)
                      eraseAttributes:YES];
    }
}

- (void)terminalProtectedModeDidChangeTo:(VT100TerminalProtectedMode)mode {
    DLog(@"begin %@", @(mode));
    self.protectedMode = mode;
}

- (VT100TerminalProtectedMode)terminalProtectedMode {
    DLog(@"begin");
    return self.protectedMode;
}

- (void)terminalSendCapabilitiesReport {
    DLog(@"begin");
    [self willSendReport];
    __weak __typeof(self) weakSelf = self;
    [self addReportSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenReportCapabilities];
        [weakSelf didSendReport:delegate];
    } name:@"send caps"];
}

- (NSArray<NSString *> *)parseHookSSHConductorParameter:(NSString *)param {
    // param carries base64 sshargs (ssh target, user, options); keep it out of the ring.
    RLog(@"%@", RLogRedact(param, @(param.length)));
    NSArray<NSString *> *parts = [param componentsSeparatedByString:@" "];
    if (parts.count < 5) {
        RLog(@"Bad param %@", RLogRedact(param, [NSString stringWithFormat:@"[%@ characters]", @(param.length)]));
        return nil;
    }
    NSInteger i = 0;
    NSString *token = parts[i++];
    NSString *uniqueID = parts[i++];
    NSString *boolArgs = parts[i++];

    // Skip unrecognized arguments until you get to the separator
    while (i < parts.count && ![parts[i] isEqualToString:@"-"]) {
        i += 1;
    }
    if (i == parts.count) {
        RLog(@"Didn't find separator");
        return nil;
    }
    i += 1;
    if (i >= parts.count) {
        RLog(@"No sshargs");
        return nil;
    }
    NSString *dcsid = [parts lastObject];
    parts = [parts it_arrayByDroppingLastN:1];
    NSString *sshargs = [[parts subarrayFromIndex:i] componentsJoinedByString:@" "];

    return @[token, uniqueID, boolArgs, sshargs, dcsid];
}

- (void)terminalDidHookSSHConductorWithParams:(NSString *)params parentDepth:(int)parentDepth {
    NSArray<NSString *> *values = [self parseHookSSHConductorParameter:params];
    // values are the decoded conductor params (ssh target/args); log the count in the ring.
    RLog(@"%@", RLogRedact(values, @(values.count)));
    if (!values) {
        return;
    }
    NSString *token = values[0];
    NSString *uniqueID = values[1];
    NSString *dcsID = values[4];
    NSString *boolArgs = [values[2] stringByBase64DecodingStringWithEncoding:NSUTF8StringEncoding];
    // it2ssh quotes the ssh arguments with bash's printf %q, which can produce bytes that
    // are not UTF-8 (F-608), so decode the quoting at the byte level.
    NSData *sshargsData = [NSData dataWithBase64EncodedString:values[3]];
    NSString *sshargs = sshargsData ? [iTermSSHHookArguments normalizedArgumentsFromData:sshargsData] : nil;
    if (!boolArgs || !sshargs) {
        // sshargs may hold private data, so keep it out of the ring.
        RLog(@"Failed to decode conductor hook parameters (boolArgs ok=%@, sshargs length=%@)",
             @(boolArgs != nil), @(values[3].length));
        // The remote conductor waits for an answer with the tty in raw mode. Tell it to
        // quit so it restores the tty and the connection ends.
        NSDictionary *savedState = self.savedState;
        [self addUrgentSideEffect:^(id<VT100ScreenDelegate> _Nonnull delegate) {
            [delegate screenDidFailToParseSSHConductorHookWithToken:token
                                                           uniqueID:uniqueID
                                                              dcsID:dcsID
                                                        parentDepth:parentDepth
                                                         savedState:savedState];
        } name:@"ssh hook failed"];
        [self.terminal resetForSSH];
        return;
    }
    [self appendBannerMessage:[NSString stringWithFormat:@"ssh %@", [iTermSSHHookArguments displayStringForNormalizedArguments:sshargs]]];
    NSDictionary *savedState = self.savedState;
    [self addUrgentSideEffect:^(id<VT100ScreenDelegate> _Nonnull delegate) {
        [delegate screenDidHookSSHConductorWithToken:token
                                            uniqueID:uniqueID
                                            boolArgs:boolArgs
                                             sshargs:sshargs
                                               dcsID:dcsID
                                         parentDepth:parentDepth
                                       savedState:savedState];
    } name:@"did hook ssh"];
    [self.terminal resetForSSH];
}

- (void)terminalDidReadSSHConductorLine:(NSString *)string depth:(int)depth {
    [self addUrgentSideEffect:^(id<VT100ScreenDelegate> _Nonnull delegate) {
        [delegate screenDidReadSSHConductorLine:string depth:(int)depth];
    } name:@"read ssh"];

}
- (void)terminalDidUnhookSSHConductorWithDCSID:(NSString *)dcsID depth:(int)depth {
    [self addUrgentSideEffect:^(id<VT100ScreenDelegate> _Nonnull delegate) {
        [delegate screenDidUnhookSSHConductorWithDCSID:dcsID depth:depth];
    } name:@"unhook ssh"];
}

- (void)terminalDidBeginSSHConductorCommandWithIdentifier:(NSString *)identifier
                                                    depth:(int)depth {
    [self addUrgentSideEffect:^(id<VT100ScreenDelegate> _Nonnull delegate) {
        [delegate screenDidBeginSSHConductorCommandWithIdentifier:identifier
                                                            depth:depth];
    } name:@"begin ssh command"];
}

- (void)terminalDidEndSSHConductorCommandWithIdentifier:(NSString *)identifier
                                                   type:(NSString *)type
                                                 status:(uint8_t)status
                                                  depth:(int)depth {
    [self addUrgentPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenDidEndSSHConductorCommandWithIdentifier:identifier
                                                           type:type
                                                         status:status
                                                          depth:depth];

        [unpauser unpause];
    } name:@"end ssh command"];
}

- (void)terminalHandleSSHSideChannelOutput:(NSString *)string
                                       pid:(int32_t)pid
                                   channel:(uint8_t)channel
                                     depth:(int)depth {
    DLog(@"terminalHandleSSHSideChannelOutput:%@ pid:%@ channel:%@ depth:%@", string, @(pid), @(channel), @(depth));
    // Not urgent. A running command's output lines are always followed by an
    // "end ssh command", which is urgent, and side effects share one FIFO, so they flush
    // with it. The cases where this can be the last thing queued (autopoll lines and the
    // EOF that re-arms autopoll, %notif) hold nothing up.
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenHandleSSHSideChannelOutput:string pid:pid channel:channel depth:depth];
    } name:@"handle side channel"];
}

- (void)terminalDidReadRawSSHData:(NSData *)data
                              pid:(int)pid
                          channel:(int)channel {
    if (channel != -1) {
        // Don't are about side-channel stuff
        DLog(@"Ignore side channel (channel=%d)", channel);
        return;
    }
    DLog(@"Add side effect to handle raw ssh data %@", data.shortDebugString);
    // Not urgent. This only feeds a coprocess, if one is attached; it does not advance the
    // conductor and nothing waits on it. Delivering coprocess input in batches when the
    // session is off-screen is the batching working as intended.
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenDidReadRawSSHData:data];
    } name:@"read raw ssh"];
}

- (void)terminalDidExecuteFlowControlledSSHOutputOfLength:(NSUInteger)length
                                         sendMilliseconds:(int64_t)sendMilliseconds
                                                    flags:(int)flags
                                                    depth:(int)depth {
    [self.flowLedger frameDidExecuteWithLength:length depth:depth];
}

- (void)terminalDidReadSSHPaneOutput:(NSData *)data
                                 pid:(int)pid
                               depth:(int)depth {
    if (!data) {
        return;
    }
    DLog(@"Add side effect to handle pane output %@ for pid %d", data.shortDebugString, pid);
    // Urgent: it is another session's output, and that session is on screen exactly when this
    // one (its workgroup's leader) is not.
    [self addUrgentSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenDidReadSSHPaneOutput:data pid:pid depth:depth];
    } name:@"read pane output"];
}

- (void)terminalHandleSSHTerminatePID:(int)pid withCode:(int)code depth:(int)depth {
    [self addUrgentPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenDidTerminateSSHProcess:pid code:code depth:depth];
        [unpauser unpause];
    } name:@"terminate pid"];
}

- (void)terminalHandleIT2:(NSString *)string depth:(int)depth {
    if (!string) {
        return;
    }
    DLog(@"terminalHandleIT2:%@ depth:%@", string, @(depth));
    [self addUrgentSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenHandleIT2:string depth:depth];
    } name:@"handle it2"];
}

- (void)terminalBeginSSHIntegeration:(NSString *)args {
    RLog(@"begin %@", RLogRedact(args, [NSString stringWithFormat:@"[%@ characters]", @(args.length)]));
    if (args) {
        // Save args
        NSArray<NSString *> *parts = [args componentsSeparatedByString:@" "];
        if (parts.count < 4) {
            RLog(@"Not enough parts");
            return;
        }
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenWillBeginSSHIntegration];
        } name:@"begin ssh integration"];
        _sshIntegrationFlags = parts;
        return;
    }
}

// Done here rather than in a side effect so the binding is in place before the secret could be
// claimed: the it2ssh= that claims it is parsed later, and its claim runs in a side effect.
- (void)terminalBindSSHIntegrationSecret:(NSString *)args {
    // The key, the secret, and the arguments, which have spaces of their own.
    NSArray<NSString *> *parts = [args componentsSeparatedByString:@" "];
    if (parts.count < 3) {
        RLog(@"Malformed it2ssh binding");
        return;
    }
    NSString *arguments = [[parts subarrayWithRange:NSMakeRange(2, parts.count - 2)] componentsJoinedByString:@" "];
    if (![[iTermSecretServer instance] bindSecret:parts[1] key:parts[0] arguments:arguments]) {
        RLog(@"Refused an it2ssh binding: its key or secret is unknown or used, or the secret is already bound");
    }
}

- (void)terminalRefuseSSHIntegrationBinding:(NSString *)args {
    NSArray<NSString *> *parts = [args componentsSeparatedByString:@" "];
    if (parts.count < 3) {
        RLog(@"Malformed it2ssh binding while untrusted");
        return;
    }
    // Printed text can't know the key, so this can't be forged, and it's used up so it can't be
    // repeated.
    if (![[iTermSecretServer instance] forgoSecret:parts[1] key:parts[0]]) {
        RLog(@"Ignore an it2ssh binding while untrusted: its key or secret is unknown or used");
        return;
    }
    RLog(@"it2ssh on this Mac started, but SSH Integration is off because the terminal is not trusted");
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenDidRefuseSSHIntegrationForLocalIt2ssh];
    } name:@"refuse ssh integration"];
}

- (void)terminalSendConductor:(NSString *)args {
    RLog(@"begin %@", RLogRedact(args, [NSString stringWithFormat:@"[%@ characters]", @(args.length)]));
    if (!_sshIntegrationFlags) {
        return;
    }
    NSDictionary<NSString *, NSString *> *params = [args it_keyValuePairsSeparatedBy:@";"];
    NSString *v = params[@"v"];
    if (!v || [v integerValue] < 3) {
        _sshIntegrationFlags = nil;
        [self appendBannerMessage:@"Out-of-date version of it2ssh detected. Please upgrade it2ssh."];
        return;
    } else if (v.integerValue > 3) {
        _sshIntegrationFlags = nil;
        [self appendBannerMessage:@"Future version of it2ssh detected. Please upgrade iTerm2."];
        return;
    }

    // Send conductor
    NSString *token = _sshIntegrationFlags[0];
    NSString *uniqueID = _sshIntegrationFlags[1];
    NSString *encodedBA = _sshIntegrationFlags[2];
    NSString *sshArgs = _sshIntegrationFlags[3];
    _sshIntegrationFlags = nil;
    // it2ssh loads shell integration on the host unless it was run with --no-shell-integration,
    // which it reports as si=0. An older it2ssh never sends si, so it gets the default.
    const BOOL injectShellIntegration = ![params[@"si"] isEqualToString:@"0"];
    // conductor.sh prints these back in its hook after the nonce.
    NSString *nonce = [self.terminal.sshHookExpectations makeNonceForUniqueID:uniqueID
                                                           encodedBooleanArgs:encodedBA
                                                                      sshArgs:sshArgs];
    // Urgent: this is the handshake that starts the conductor, and it pauses the token
    // executor until it runs.
    [self addUrgentPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenBeginSSHIntegrationWithToken:token
                                               nonce:nonce
                                            uniqueID:uniqueID
                                           encodedBA:encodedBA
                                             sshArgs:sshArgs
                              injectShellIntegration:injectShellIntegration];
        [unpauser unpause];
    } name:@"send conductor"];
}

- (void)terminalUpdateEnv:(NSString *)value {
    DLog(@"begin %@", value);
    const NSInteger colon = [value rangeOfString:@":"].location;
    if (colon == NSNotFound) {
        DLog(@"no colon");
        return;
    }
    NSString *paramString = [value substringToIndex:colon];
    NSString *payload = [value substringFromIndex:colon + 1];
    NSArray<NSString *> *parts = [paramString componentsSeparatedByString:@";"];
    NSArray<iTermTuple<NSString *, NSString *> *> *kvps = [parts mapWithBlock:^id _Nullable(NSString * _Nonnull string) {
        return [string keyValuePair] ?: [iTermTuple tupleWithObject:string andObject:@""];
    }];
    if (![kvps containsObject:[iTermTuple tupleWithObject:@"report" andObject:@"all"]]) {
        DLog(@"missing report=all");
        return;
    }
    NSString *decodedPayload = [payload stringByBase64DecodingStringWithEncoding:self.terminal.encoding];
    if (!decodedPayload) {
        DLog(@"failed to decode payload");
    }
    self.exfiltratedEnvironment = [[decodedPayload componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] mapWithBlock:^id _Nullable(NSString * _Nonnull string) {
        return [string keyValuePair] ?: [iTermTuple tupleWithObject:string andObject:@""];
    }];
}

- (void)terminalEndSSH:(NSString *)uniqueID {
    _sshIntegrationFlags = nil;
    __weak __typeof(self) weakSelf = self;
    dispatch_queue_t queue = _queue;
    // Urgent: tears the conductor down and pauses the token executor until it runs.
    [self addUrgentPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        const NSInteger count = [delegate screenEndSSH:uniqueID];
        if (count <= 0) {
            [unpauser unpause];
            return;
        }
        NSString *banner = [weakSelf sshEndBannerTerminatingCount:count
                                                        newLocation:[delegate screenSSHLocation]];
        dispatch_async(queue, ^{
            [weakSelf appendBanner:banner andUnpause:unpauser];
        });
    } name:@"end ssh"];
}

- (void)appendBanner:(NSString *)banner andUnpause:(iTermTokenExecutorUnpauser *)unpauser {
    [self appendBannerMessage:banner];
    [unpauser unpause];
}

- (void)terminalBeginFramerRecoveryForChildOfConductorAtDepth:(int)parentDepth {
    self.terminal.framerRecoveryMode = VT100TerminalFramerRecoveryModeRecovering;
    self.terminal.framerRecoveryParentDepth = parentDepth;
    __weak __typeof(self) weakSelf = self;
    dispatch_queue_t queue = _queue;
    // Urgent: opens the recovery handshake, which is strictly serial and pauses the token
    // executor per step. See -terminalHandleFramerRecoveryString:.
    [self addUrgentPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        // The session may have abandoned this connection after this token was executed
        // but before this ran (F-459). Then it refuses, and the framer output must be
        // ignored instead. No token runs until the unpause, so none sees the stale mode.
        const BOOL began = [delegate screenBeginFramerRecovery:parentDepth];
        dispatch_async(queue, ^{
            [weakSelf framerRecoveryDidBegin:began unpauser:unpauser];
        });
    } name:@"begin framer recovery for child"];
}

- (void)framerRecoveryDidBegin:(BOOL)began unpauser:(iTermTokenExecutorUnpauser *)unpauser {
    if (began) {
        [self appendBannerMessage:@"Recovering ssh connection…"];
    } else if (self.terminal.framerRecoveryMode == VT100TerminalFramerRecoveryModeRecovering) {
        DLog(@"Framer recovery refused");
        self.terminal.framerRecoveryMode = VT100TerminalFramerRecoveryModeNone;
    }
    [unpauser unpause];
}

- (void)terminalHandleFramerRecoveryString:(NSString *)string {
    __weak __typeof(self) weakSelf = self;
    dispatch_queue_t queue = _queue;
    // Urgent, and this is the one that matters most on this path. The framer emits one
    // recovery line per process and per saved key between begin-recovery and end-recovery,
    // each arriving here as its own paused side effect that stops token execution until it
    // runs. Batched at the background period that is a second per line, so recovering a
    // hidden ssh session would be as slow as issue 13013 made typing.
    [self addUrgentPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        iTermConductorRecovery *recovery = [delegate screenHandleFramerRecoveryString:string];
        if (recovery) {
            weakSelf.terminal.framerRecoveryMode = VT100TerminalFramerRecoveryModeSyncing;
            // The outermost conductor's it2ssh hooked the top-level parser. Its unique ID
            // lets the parser recognize that it2ssh's EndSSH even mid-frame.
            iTermConductor *rootConductor = recovery.parent;
            while (rootConductor.parent) {
                rootConductor = rootConductor.parent;
            }
            NSString *clientUniqueID = rootConductor ? rootConductor.clientUniqueID : recovery.clientUniqueID;
            // Drop tokens until we get a SSH_RECOVERY_BOUNDARY with the right boundary number.
            weakSelf.terminal.framerBoundaryNumber = [weakSelf.terminal.parser startConductorRecoveryModeWithID:recovery.dcsID
                                                                                                           tree:recovery.tree
                                                                                                 clientUniqueID:clientUniqueID.length ? clientUniqueID : nil];
            [delegate screenFramerRecoveryDidFinish];
            // Resynchronizing should not wait for the host to print something.
            [weakSelf flushParserAsynchronously];
            dispatch_async(queue, ^{
                [weakSelf appendBanner:@"ssh connection recovered!" andUnpause:unpauser];
            });
        } else {
            [unpauser unpause];
        }
    } name:@"handle recovery"];
}

- (void)terminalDidResynchronizeSSH {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenDidResynchronizeSSH];
    } name:@"resynchronize"];
}

- (void)terminalDidExecuteToken:(VT100Token *)token {
    [self executePostTriggerActions];
}

- (void)terminal:(VT100Terminal *)terminal
willExecuteToken:(VT100Token *)token
     defaultChar:(const screen_char_t *)defaultChar
        encoding:(NSStringEncoding)encoding {
    [self fastTerminal:terminal willExecuteToken:token defaultChar:defaultChar encoding:encoding];
}

- (void)terminalOpenURL:(NSURL *)url {
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenOpenURL:url completion:^{
            [unpauser unpause];
        }];
    } name:@"open url"];
}

- (void)terminalUpdateBlock:(NSString *)blockID action:(iTermUpdateBlockAction)action {
    // Joined because folding finds the block and reads its lines, which may have arrived since the
    // last sync.
    [self addJoinedSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenUpdateBlock:blockID action:action];
    } name:@"Update block"];
}
- (void)terminalBlock:(NSString *)blockID
                start:(BOOL)start
                 type:(NSString *)type
               render:(BOOL)render {
    DLog(@"start=%@ blockID=%@", @(start), blockID);
    if (self.currentGrid == self.altGrid) {
        return;
    }
    iTermBlockMark *mark;
    VT100GridAbsCoordRange range;
    if (!start && [[_currentBlockIDList componentsSeparatedByString:iTermExternalAttributeBlockIDDelimiter] containsObject:blockID]) {
        mark = [self mutableBlockMarkWithID:blockID];
        if (!mark) {
            return;
        }
    }
    const long long absY = self.cumulativeScrollbackOverflow + self.numberOfScrollbackLines + self.currentGrid.cursor.y;
    if (mark) {
        range = [self absCoordRangeForInterval:mark.entry.interval];
        [self.mutableIntervalTree removeObject:mark];
    } else if (start) {
        range.start = VT100GridAbsCoordMake(0, absY);
        mark = [[iTermBlockMark alloc] init];
        mark.blockID = blockID;
        mark.type = type;
    } else {
        // End without a start
        return;
    }
    range.end = VT100GridAbsCoordMake(self.width, absY);
    [self.mutableIntervalTree addObject:mark withInterval:[self intervalForGridAbsCoordRange:range]];
    if (!render) {
        NSString *updated = self.terminal.currentBlockIDList ?: @"";
        if (start) {
            updated = [updated prependingString:blockID toListDelimitedBy:iTermExternalAttributeBlockIDDelimiter];
        } else {
            updated = [updated removingString:blockID fromListDelimitedBy:iTermExternalAttributeBlockIDDelimiter];
        }
        if (updated.length == 0) {
            updated = nil;
        }
        self.terminal.currentBlockIDList = updated;
    }

    NSString *updated = _currentBlockIDList ?: @"";
    if (!render && start) {
        updated = [updated prependingString:blockID toListDelimitedBy:iTermExternalAttributeBlockIDDelimiter];
        _currentBlockIDList = updated;
    } else {
        updated = [updated removingString:blockID fromListDelimitedBy:iTermExternalAttributeBlockIDDelimiter];
        if (updated.length > 0) {
            _currentBlockIDList = updated;
        } else {
            _currentBlockIDList = nil;
        }
    }
    if (start) {
        self.blockStartAbsLine[blockID] = @(absY);
        self.blocksGeneration += 1;
    } else if (render) {
        [self inlineImageDidCreateTextDocumentInRange:[self absCoordRangeForInterval:mark.entry.interval]
                                                 type:mark.type
                                             filename:nil
                                            forceWide:NO];
    }
}

- (void)terminalInsertCopyButtonForBlock:(NSString *)blockID {
    iTermButtonMark *mark = (iTermButtonMark *)[self addMarkOnLine:self.numberOfScrollbackLines + self.currentGrid.cursorY
                                                            column:self.currentGrid.cursorX
                                                           ofClass:[iTermButtonMark class]];
    [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
        iTermButtonMark *mark = (iTermButtonMark *)obj;
        mark.copyBlockID = blockID;
    }];
    [self advanceCursorAfterAddingButton];
}

- (void)terminalInsertCustomButtonWithCode:(int)code icon:(NSString *)icon {
    iTermButtonMark *mark = (iTermButtonMark *)[self addMarkOnLine:self.numberOfScrollbackLines + self.currentGrid.cursorY
                                                            column:self.currentGrid.cursorX
                                                           ofClass:[iTermButtonMark class]];
    [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
        iTermButtonMark *mark = (iTermButtonMark *)obj;
        [mark makeCustomWithCode:code icon:icon];
    }];
    [self advanceCursorAfterAddingButton];
}

- (void)terminalInvalidateCustomButtons {
    NSArray<id<IntervalTreeImmutableObject>> *buttonMarks = [[self.intervalTree allObjects] filteredArrayUsingBlock:^BOOL(id<IntervalTreeImmutableObject> object) {
        return [object isKindOfClass:[iTermButtonMark class]];
    }];
    [self.mutableIntervalTree bulkMutateObjects:buttonMarks block:^(id<IntervalTreeObject> obj) {
        [[iTermButtonMark castFrom:obj] invalidate];
    }];
}

- (void)advanceCursorAfterAddingButton {
    [self appendStringAtCursor:@"    "];
}

- (void)terminalSetPointerShape:(NSString *)pointerShape {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenSetPointerShape:pointerShape];
    } name:@"set pointer shape"];
}

- (void)terminalDidReceiveKittyImageCommand:(iTermKittyImageCommand *)kittyImageCommand {
    if (kittyImageCommand.displaysImage) {
        // Showing an image counts as output from the running command, as printing text does, so
        // a later cursor move above the command's output does not save the screen into the
        // scrollback.
        self.appendedTextSinceCommandExecuted = YES;
    }
    [self.kittyImageController executeCommand:kittyImageCommand];
}

- (void)terminalDidReceiveKittyDragAndDrop:(NSString *)content {
    // The Kitty DnD controller lives on the main-thread session (it drives
    // AppKit drag machinery and the @MainActor SSH endpoint), so hop out of the
    // mutation thread to deliver the raw OSC 72 content.
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenDidReceiveKittyDragAndDrop:content];
    } name:@"kitty drag-and-drop"];
}

- (void)terminalStartWrappedCommand:(NSString *)command channel:(NSString *)uid {
    if (![iTermAdvancedSettingsModel channelsEnabled]) {
        return;
    }
    if (self.currentGrid.cursor.x != 0) {
        [self appendCarriageReturnLineFeed];
    }
    iTermButtonMark *mark = (iTermButtonMark *)[self addMarkOnLine:self.numberOfScrollbackLines + self.currentGrid.cursor.y ofClass:[iTermButtonMark class]];
    [self.mutableIntervalTree mutateObject:mark block:^(id obj) {
        iTermButtonMark *mark = obj;
        mark.channelUID = uid;
    }];
    [self appendBannerMessage:[NSString stringWithFormat:@"   Started %@", command]];
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenStartWrappedCommand:command channel:uid];
        [unpauser unpause];
    } name:@"start wrapped command"];
}

- (void)terminalExecDidFail {
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenExecDidFail];
        [unpauser unpause];
    } name:@"execDidFail"];
}

- (void)terminalRemoveProgramStatusRecords {
    DLog(@"begin");
    [self addDeferredSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenRemoveProgramStatusRecords];
    } name:@"remove program status records"];
}

- (void)terminalReportProgramResume:(NSString *)body {
    DLog(@"begin");
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenReportProgramResume:body];
    } name:@"program resume report"];
}

// A program can report as fast as it can write. Reports with no other side
// effect between them share one batch and one side effect, so a flood of them
// costs the main thread one update per side-effect pass rather than one per
// report. A report never joins a batch that has another side effect behind
// it, which would move it ahead of that side effect.
//
// A report may join a batch after its side effect started running, so the
// main thread can see it before syncing state the mutation thread changed
// just before it. That is safe only because whatever handling a report reads
// from the screen changes through a side effect, which closes the batch.
// Anything new it comes to read must keep that true.
- (void)terminalReportProgramStatus:(iTermProgramStatusReport *)report {
    DLog(@"begin %@", report);
    if (_programStatusBatch &&
        self.tokenExecutor.sideEffectSerial == _programStatusBatchSideEffectSerial &&
        [_programStatusBatch addReport:report]) {
        // This changes state the main thread reads, like adding a side
        // effect would.
        [self.tokenExecutor noteStateSideEffectScheduled];
        return;
    }
    iTermProgramStatusReportBatch *batch = [[iTermProgramStatusReportBatch alloc] initWithReport:report];
    const int64_t serialBefore = self.tokenExecutor.sideEffectSerial;
    __weak __typeof(self) weakSelf = self;
    [self.tokenExecutor addDeferredSideEffect:^{
        // Take the reports even without a delegate so the batch closes and
        // stops collecting them.
        NSArray<iTermProgramStatusReport *> *reports = [batch take];
        [weakSelf performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenReportProgramStatusReports:reports];
        } name:@"report program status"];
    }];
    const int64_t serialAfter = self.tokenExecutor.sideEffectSerial;
    // If another side effect was added at the same moment, this one may not
    // be the last, so the next report starts a new batch.
    _programStatusBatch = (serialAfter == serialBefore + 1) ? batch : nil;
    _programStatusBatchSideEffectSerial = serialAfter;
}

- (void)terminalSetTabStatus:(VT100TabStatusUpdate *)status {
    DLog(@"begin %@", status);
    [self addDeferredSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenSetTabStatus:status];
    } name:@"set tab status"];
}

- (BOOL)terminalIsInDarkMode {
    // I honestly don't understand how reporting the OS's dark/light mode would be useful, but
    // for sure knowing the terminal's color scheme is so we'll do that instead.
    NSColor *color = [self.colorMap colorForKey:kColorMapBackground];
    return color.isDark;
}

@end

