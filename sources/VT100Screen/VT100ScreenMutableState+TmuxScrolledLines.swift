//
//  VT100ScreenMutableState+TmuxScrolledLines.swift
//  iTerm2SharedARC
//

import Foundation

// Keeps a tmux pane's screen in step with tmux's when the pane is cleared and resized. See
// TmuxScrolledLinesTracker.
extension VT100ScreenMutableState {
    // The absolute line number of the top row of the screen.
    @objc var screenTopAbsLine: Int64 {
        Int64(numberOfScrollbackLines) + cumulativeScrollbackOverflow
    }

    private var isTmuxPane: Bool {
        config?.isTmuxClient == true
    }

    // `clear` erases the whole screen, as ED 2 or ED 0 at the top left corner do. In a tmux pane
    // this tells the tracker, since tmux resets its count of scrolled lines when it clears a screen
    // with something on it. Only the main screen has history in tmux.
    @objc(performTmuxScreenClear:)
    func performTmuxScreenClear(_ clear: () -> Void) {
        guard isTmuxPane, currentGrid === primaryGrid else {
            clear()
            return
        }
        let hadContent = screenHasCellsTmuxCountsAsUsed
        let screenTopBefore = screenTopAbsLine
        clear()
        tmuxScrolledLines.screenCleared(hadContent: hadContent,
                                        screenTopBefore: screenTopBefore,
                                        screenTopAfter: screenTopAbsLine,
                                        width: currentGrid.size.width)
    }

    private var screenHasCellsTmuxCountsAsUsed: Bool {
        let grid = currentGrid
        let width = Int(grid.size.width)
        let tabsWriteCells = config?.tmuxTabsWriteCells == true
        for y in 0..<grid.size.height {
            guard let line = grid.immutableScreenChars(atLineNumber: y) else {
                continue
            }
            for x in 0..<width where Self.tmuxCountsCellAsUsed(line[x], tabsWriteCells: tabsWriteCells) {
                return true
            }
        }
        return false
    }

    // Whether tmux would count this cell's row as having content. tmux counts a row once a
    // character, even a space, is written to it. These cells hold nothing tmux wrote:
    //   - empty cells, including ones erased with a background color;
    //   - before tmux 3.6, the tab fillers and '\t' iTerm2 puts where a tab skipped empty cells,
    //     since a tab only moved tmux's cursor. 3.6 writes a tab cell there unless the tab is
    //     wider than a cell's data (about 21 columns, only with unusual tab stops) or the skipped
    //     cells differ in color or attributes, which this doesn't check. OpenBSD's tmux is taken
    //     to be 3.4 and a next-3.6 build to be 3.6, whatever they actually do;
    //   - DWL_SPACER, left on a double-width line (which tmux ignores) after it is erased;
    //   - image cells: tmux keeps images apart from its grid and sets no cells for them. Kitty's
    //     Unicode placeholders are the exception: the program writes them as text, so tmux has
    //     cells for them.
    // This judges what the screen holds now, not what was ever written, so it differs from tmux
    // after a partial erase (EL 0 or 1, ECH, ED 1) or ICH/DCH on a blank row: tmux still counts
    // those rows. A DWC_SKIP left alone on a row is one of those, so it counts.
    private static func tmuxCountsCellAsUsed(_ c: screen_char_t, tabsWriteCells: Bool) -> Bool {
        if c.image != 0 && c.virtualPlaceholder == 0 {
            return false
        }
        if c.complexChar != 0 {
            return true
        }
        if c.code == 0 || ScreenCharIsDWL_SPACER(c) {
            return false
        }
        if c.code == unichar(UInt8(ascii: "\t")) || ScreenCharIsTAB_FILLER(c) {
            return tabsWriteCells
        }
        return true
    }

    // ED 3 asked to clear history, or iTerm2 asked tmux to clear it. tmux resets its count.
    @objc func tmuxHistoryCleared() {
        guard isTmuxPane else {
            return
        }
        tmuxScrolledLines.historyCleared(screenTop: screenTopAbsLine, width: currentGrid.size.width)
    }

    @objc func tmuxAlternateScreenWillShow() {
        guard isTmuxPane else {
            return
        }
        tmuxScrolledLines.alternateScreenWillShow(screenTop: screenTopAbsLine,
                                                  width: primaryGrid.size.width)
    }

    @objc func tmuxPrimaryScreenDidShow() {
        guard isTmuxPane else {
            return
        }
        tmuxScrolledLines.primaryScreenDidShow(screenTop: screenTopAbsLine,
                                               width: primaryGrid.size.width)
    }

    // Call before resizing the main screen of a tmux pane, while the line buffer holds only
    // history. Returns how many rows tmux brings back from history, or -1 if that's unknown.
    @objc(tmuxRowsToRestoreFromHistoryResizingFrom:to:)
    func tmuxRowsToRestoreFromHistory(resizingFrom oldSize: VT100GridSize,
                                      to newSize: VT100GridSize) -> Int64 {
        let lineBuffer: LineBuffer = linebuffer
        let grid: VT100Grid = primaryGrid
        let oldWidth = oldSize.width
        let historyRows = lineBuffer.numLines(withWidth: oldWidth)
        return tmuxScrolledLines.resize(
            screenTop: screenTopAbsLine,
            fromWidth: oldWidth,
            height: oldSize.height,
            toWidth: newSize.width,
            height: newSize.height,
            cursorY: grid.cursor.y,
            historyRows: historyRows,
            historyRowsAtNewWidth: lineBuffer.numLines(withWidth: newSize.width),
            row: { i, used, wrapped in
                if i < historyRows {
                    let line = lineBuffer.wrappedLine(at: i, width: oldWidth)
                    used.pointee = line.length
                    wrapped.pointee = ObjCBool(line.eol != EOL_HARD)
                    return true
                }
                let y = i - historyRows
                guard y < grid.size.height else {
                    return false
                }
                used.pointee = grid.length(ofLineNumber: y)
                let eol = grid.immutableScreenChars(atLineNumber: y)[Int(grid.size.width)].code
                wrapped.pointee = ObjCBool(eol == EOL_SOFT || eol == EOL_DWC)
                return true
            })
    }

    // The most lines to move from the line buffer back onto the main screen of a tmux pane after
    // `appendedLines` rows of the screen were appended to it. tmux keeps the bottom of its
    // content at the bottom of the screen and adds blank rows below it only where the height
    // change leaves rows that nothing fills. Blank rows rewrap one for one, so leaving that many
    // rows unrestored matches tmux at any width. `pulledRows` is what
    // tmuxRowsToRestoreFromHistoryResizingFrom:to: returned.
    //
    // When a shrink deletes rows below the cursor that have text on them, tmux loses that text
    // while iTerm2 keeps it and pushes rows off the top instead. That difference remains.
    @objc(tmuxMaxLinesToRestoreResizingFrom:to:pulledRows:appendedLines:cursorY:)
    static func tmuxMaxLinesToRestore(resizingFrom oldSize: VT100GridSize,
                                      to newSize: VT100GridSize,
                                      pulledRows: Int64,
                                      appendedLines: Int32,
                                      cursorY: Int32) -> Int32 {
        let oldHeight = Int64(oldSize.height)
        let newHeight = Int64(newSize.height)
        let blankRows: Int64
        if newHeight > oldHeight {
            guard pulledRows >= 0 else {
                // The count is unknown, so nothing is limited.
                return Int32.max
            }
            blankRows = newHeight - oldHeight - pulledRows
        } else if newHeight < oldHeight {
            // tmux deletes rows below the cursor first, so its content ends at lastRow. iTerm2
            // appended rows through appendedLines - 1, and the rows between are blank.
            let deleted = Int64(TmuxScrolledLinesTracker.rowsDeletedBelowCursor(shrinkingFrom: oldSize.height,
                                                                                to: newSize.height,
                                                                                cursorY: cursorY))
            let lastRow = oldHeight - 1 - deleted
            blankRows = lastRow - (Int64(appendedLines) - 1)
        } else {
            blankRows = 0
        }
        return Int32(clamping: newHeight - min(newHeight - 1, max(0, blankRows)))
    }
}
