//
//  TmuxScrolledLinesTracker.swift
//  iTerm2SharedARC
//

import Foundation

// Follows tmux's count of the lines that have scrolled from a pane's screen into its history
// since the screen was last cleared (hscrolled in tmux's grid). When a pane grows taller, tmux
// moves at most that many lines from history back onto the screen and leaves the rest of the new
// rows blank. iTerm2 would otherwise move as many lines back as fit, and then its screen and
// cursor would no longer match tmux's (issue 13300).
//
// After attaching, the count comes from tmux's #{history_scrolled} format. tmux versions without it
// leave the count unknown, and then nothing limits how many lines come back, as before.
//
// A line scrolls into history when the absolute line number of the top of the screen grows, so
// the tracker keeps the screen top it last saw and adds the change. A new width rewraps history
// and changes line numbers, so changes are only added up while the width stays the same, and a
// resize computes the count as tmux does (see resize(...)).
//
// This is an approximation. tmux compares the count with row numbers counted from the oldest row
// of its history, and iTerm2's history can differ from tmux's: a different scrollback limit, or
// history kept when tmux cleared its own. The scroll-on-clear option is read when the pane is set
// up, so a later change to it isn't seen.
@objc(iTermTmuxScrolledLinesTracker)
final class TmuxScrolledLinesTracker: NSObject {
    // A row of the pane's history and screen, as tmux stores it: the number of cells used and
    // whether it wraps onto the next row.
    struct Row: Equatable {
        var used: Int
        var wrapped: Bool
    }

    // Lines scrolled into history since the last clear, or nil when unknown.
    private(set) var count: Int?
    // The absolute line number of the top of the screen, and the width, as of the last update.
    private var lastScreenTop: Int64 = 0
    private var lastWidth: Int32 = 0

    // A count tmux reported for a size the pane will be resized to, as when a pane zoomed in tmux
    // is loaded at its unzoomed size and then zoomed. Growing to that size brings back as many
    // lines as fit, as when the count is unknown, which gives tmux's screen when tmux's screen
    // has something on its last row. The count is taken after that resize, if nothing scrolled
    // first.
    private struct PendingCount {
        var count: Int
        var screenTop: Int64
        var width: Int32
        var height: Int32
    }
    private var pending: PendingCount?

    // tmux's scroll-on-clear option for this pane. tmux before 3.3 has no option and behaves
    // as though it were on, which is also the default.
    @objc var scrollOnClear = true

    // Parses the value tmux gives for #{scroll-on-clear}: 1 or 0, or nothing before tmux 3.3.
    @objc func setScrollOnClear(fromFormatValue value: String?) {
        scrollOnClear = !(value == "0" || value == "off")
    }

    // Takes the value tmux gives for #{history_scrolled} when attaching, a count for tmux's main
    // screen at `tmuxSize`, as of the screen top iTerm2 has after loading the pane at
    // `loadedSize`. tmux versions without the format give nothing, and then the count is unknown.
    // So is a count for another size, except that a pane zoomed in tmux is loaded at its unzoomed
    // size and zoomed afterwards: its count is kept until then (see PendingCount). It is only
    // kept when tmux's pane is at least as large, so that any line tmux scrolls before the zoom
    // also scrolls in iTerm2 and drops it.
    @objc(setCountFromFormatValue:screenTop:loadedSize:tmuxSize:zoomed:)
    func setCount(fromFormatValue value: String?,
                  screenTop: Int64,
                  loadedSize: VT100GridSize,
                  tmuxSize: VT100GridSize,
                  zoomed: Bool) {
        pending = nil
        count = nil
        lastScreenTop = screenTop
        lastWidth = loadedSize.width
        guard let value, let tmuxCount = Int(value), tmuxCount >= 0 else {
            DLog("Count of scrolled lines unknown. tmux gave \(value ?? "nil")")
            return
        }
        if VT100GridSizeEquals(loadedSize, tmuxSize) {
            DLog("tmux reports \(tmuxCount) scrolled lines")
            count = tmuxCount
        } else if zoomed && tmuxSize.width >= loadedSize.width && tmuxSize.height >= loadedSize.height {
            DLog("tmux reports \(tmuxCount) scrolled lines for the zoomed size \(tmuxSize.width)x\(tmuxSize.height)")
            pending = PendingCount(count: tmuxCount, screenTop: screenTop,
                                   width: tmuxSize.width, height: tmuxSize.height)
        } else {
            DLog("tmux reports \(tmuxCount) scrolled lines for \(tmuxSize.width)x\(tmuxSize.height), not the loaded \(loadedSize.width)x\(loadedSize.height)")
        }
    }

    // Loading history from tmux makes the count unknown until tmux reports it.
    @objc func forget() {
        DLog("Forget the count of scrolled lines")
        count = nil
        pending = nil
    }

    // Lines that scroll in the alternate screen go into iTerm2's history but not tmux's, so the
    // count is brought up to date before showing the alternate screen and not again until the
    // main screen is back.
    @objc(alternateScreenWillShowWithScreenTop:width:)
    func alternateScreenWillShow(screenTop: Int64, width: Int32) {
        pending = nil
        catchUp(screenTop: screenTop, width: width)
    }

    @objc(primaryScreenDidShowWithScreenTop:width:)
    func primaryScreenDidShow(screenTop: Int64, width: Int32) {
        lastScreenTop = screenTop
        lastWidth = width
    }

    // Adds the lines that scrolled into history since the last update.
    @objc(catchUpWithScreenTop:width:)
    func catchUp(screenTop: Int64, width: Int32) {
        if let count, width == lastWidth {
            // History can also shrink, as when it is cleared.
            self.count = max(0, count + Int(screenTop - lastScreenTop))
        }
        lastScreenTop = screenTop
        lastWidth = width
    }

    // Erase in display cleared the screen, or ED 0 cleared it from the top left corner.
    // `screenTopBefore` is the top of the screen before iTerm2 moved the screen's lines into
    // history, and `screenTopAfter` after. tmux resets its count only when scroll-on-clear is on
    // and the screen had something on it. Otherwise it moves nothing into history, so the lines
    // iTerm2 moved are not counted.
    @objc(screenClearedWithContent:screenTopBefore:screenTopAfter:width:)
    func screenCleared(hadContent: Bool,
                       screenTopBefore: Int64,
                       screenTopAfter: Int64,
                       width: Int32) {
        catchUp(screenTop: screenTopBefore, width: width)
        if scrollOnClear && hadContent {
            DLog("Screen cleared. Reset the count of scrolled lines.")
            count = 0
        }
        lastScreenTop = screenTopAfter
    }

    // ED 3 or tmux's clear-history cleared history.
    @objc(historyClearedWithScreenTop:width:)
    func historyCleared(screenTop: Int64, width: Int32) {
        DLog("History cleared. Reset the count of scrolled lines.")
        count = 0
        lastScreenTop = screenTop
        lastWidth = width
    }

    // A count this large is more rows than any screen brings back, so rewrapping stops adjusting it
    // once it gets there. That keeps a resize from reading a long history.
    static let reflowWalkLimit = 1000

    // When a pane gets shorter, tmux first deletes rows below the cursor (screen_resize_y).
    @objc(rowsDeletedBelowCursorShrinkingFromHeight:toHeight:cursorY:)
    static func rowsDeletedBelowCursor(shrinkingFrom oldHeight: Int32,
                                       to newHeight: Int32,
                                       cursorY: Int32) -> Int32 {
        guard newHeight < oldHeight else {
            return 0
        }
        return min(oldHeight - newHeight, max(0, oldHeight - 1 - cursorY))
    }

    // Call before resizing. Returns how many rows at the old width tmux brings back from history
    // onto the screen, or -1 when the count is unknown. Updates the count as tmux does: first the
    // height changes at the old width, then the rows are rewrapped to the new width (see
    // screen_resize_y and grid_reflow in tmux).
    //
    // `row` gives a row of history and then the screen, counting from the oldest row of history,
    // at the old width. It returns NO past the last row. `historyRowsAtNewWidth` is how many rows
    // history has at the new width before the height changes.
    @objc(resizeWithScreenTop:fromWidth:height:toWidth:height:cursorY:historyRows:historyRowsAtNewWidth:row:)
    func resize(screenTop: Int64,
                fromWidth oldWidth: Int32,
                height oldHeight: Int32,
                toWidth newWidth: Int32,
                height newHeight: Int32,
                cursorY: Int32,
                historyRows: Int32,
                historyRowsAtNewWidth: Int32,
                row: (Int32, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<ObjCBool>) -> Bool) -> Int64 {
        let pending = self.pending
        self.pending = nil
        catchUp(screenTop: screenTop, width: oldWidth)
        guard var count else {
            if let pending {
                if pending.screenTop == screenTop && pending.width == newWidth && pending.height == newHeight {
                    // Growing to the size of tmux's count brings back as many lines as fit,
                    // which gives tmux's screen, and then the count is tmux's.
                    DLog("Resizing to the size tmux reported \(pending.count) scrolled lines for")
                    self.count = pending.count
                } else {
                    DLog("Drop the count tmux reported for \(pending.width)x\(pending.height): resizing to \(newWidth)x\(newHeight), and the screen top moved from \(pending.screenTop) to \(screenTop)")
                }
            }
            return -1
        }
        // tmux's count never exceeds its history, so neither can what a grow brings back.
        count = min(count, Int(historyRows))
        var pulled = 0
        var history = Int(historyRows)
        var historyAtNewWidth = Int(historyRowsAtNewWidth)
        if newHeight < oldHeight {
            // Rows below the cursor are deleted and the rest go into history.
            let deleted = Self.rowsDeletedBelowCursor(shrinkingFrom: oldHeight,
                                                      to: newHeight,
                                                      cursorY: cursorY)
            let pushed = Int(oldHeight - newHeight - deleted)
            count += pushed
            history += pushed
            historyAtNewWidth += pushed
        } else if newHeight > oldHeight {
            pulled = min(Int(newHeight - oldHeight), count)
            count -= pulled
            history -= pulled
            historyAtNewWidth -= pulled
        }
        // tmux never counts more lines than history has.
        count = min(count, max(0, history))
        if newWidth != oldWidth {
            count = Self.countAfterReflow(count,
                                          width: Int(newWidth),
                                          row: { i in
                var used = Int32(0)
                var wrapped = ObjCBool(false)
                guard row(Int32(i), &used, &wrapped) else {
                    return nil
                }
                return Row(used: Int(used), wrapped: wrapped.boolValue)
            })
        }
        if newWidth != oldWidth {
            // grid_reflow ends by limiting the count to the rewrapped history.
            count = min(count, max(0, historyAtNewWidth))
        }
        DLog("Pull \(pulled) rows from history. Count of scrolled lines is now \(count)")
        self.count = count
        return Int64(pulled)
    }

    // Call after resizing.
    @objc(finishResizeWithScreenTop:width:)
    func finishResize(screenTop: Int64, width: Int32) {
        lastScreenTop = screenTop
        lastWidth = width
    }

    // Rewraps rows as tmux's grid_reflow does and returns the count it ends with. tmux adjusts
    // the count by comparing it with the index of a row counted from the oldest row of history,
    // so only the first rows can change it and the walk stops once no later row can.
    static func countAfterReflow(_ initialCount: Int,
                                 width sx: Int,
                                 row: (Int) -> Row?) -> Int {
        var count = initialCount
        // Rows whose remaining cells changed when a join took some of them.
        var changed = [Int: Row]()
        var dead = Set<Int>()
        func get(_ i: Int) -> Row? {
            if let r = changed[i] {
                return r
            }
            return row(i)
        }
        // Rows added to the new grid so far.
        var targetCount = 0

        func join(_ yy: Int, width startWidth: Int, already: Bool) {
            let to: Int
            if already {
                to = targetCount - 1
            } else {
                to = targetCount
                targetCount += 1
            }
            var width = startWidth
            var lines = 0
            var wrapped = true
            var from: Int?
            var want = 0
            while true {
                let line = yy + 1 + lines
                guard let next = get(line) else {
                    break
                }
                if !next.wrapped {
                    wrapped = false
                }
                if next.used == 0 {
                    // tmux 3.6 and later also take an empty row that carries shell integration
                    // marks. Those marks aren't known here.
                    if !wrapped {
                        break
                    }
                    from = line
                    want = 0
                    lines += 1
                    continue
                }
                if width + 1 > sx {
                    break
                }
                want = min(next.used, sx - width)
                width += want
                from = line
                lines += 1
                if !wrapped || want != next.used || width == sx {
                    break
                }
            }
            guard lines > 0, let from, let fromRow = get(from) else {
                return
            }
            let left = fromRow.used - want
            if left != 0 {
                changed[from] = Row(used: left, wrapped: fromRow.wrapped)
                lines -= 1
            }
            for i in (yy + 1)..<(yy + 1 + lines) {
                dead.insert(i)
            }
            if count > to + lines {
                count -= lines
            } else if count > to {
                count = to
            }
        }

        var yy = 0
        while count <= reflowWalkLimit, let current = get(yy) {
            if yy > count && targetCount >= count {
                // A split only changes the count at a row index up to it, and a join only when
                // the count is past the row it joins onto.
                break
            }
            if dead.contains(yy) {
                yy += 1
                continue
            }
            if current.used == sx {
                targetCount += 1
            } else if current.used > sx {
                let lines = 1 + (current.used - 1) / sx
                targetCount += lines
                if yy <= count {
                    count += lines - 1
                }
                let lastWidth = current.used - (lines - 1) * sx
                if lastWidth < sx && current.wrapped {
                    join(yy, width: lastWidth, already: true)
                }
            } else if current.wrapped {
                join(yy, width: current.used, already: false)
            } else {
                targetCount += 1
            }
            yy += 1
        }
        return count
    }
}
