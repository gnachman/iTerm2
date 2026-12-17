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
        // tmux counts a row with any cell in use, even a space, as having content.
        let hadContent = currentGrid.numberOfNonEmptyLinesIncludingWhitespace(asEmpty: false) > 0
        let screenTopBefore = screenTopAbsLine
        clear()
        tmuxScrolledLines.screenCleared(hadContent: hadContent,
                                        screenTopBefore: screenTopBefore,
                                        screenTopAfter: screenTopAbsLine,
                                        width: currentGrid.size.width)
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
