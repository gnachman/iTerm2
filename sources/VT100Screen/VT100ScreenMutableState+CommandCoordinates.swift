//
//  VT100ScreenMutableState+CommandCoordinates.swift
//  iTerm2
//

import Foundation

// Shell integration keeps the locations of the current prompt, the command being typed, the
// running command's output, the last command's output and the last prompt as absolute line
// numbers. Removing lines from the screen or the scrollback changes which line each absolute
// number refers to, so these locations must move with the text, as the interval tree objects do.
extension VT100ScreenMutableState {
    /// Clearing `lineCount` lines of scrollback lowers the absolute line number of every screen row
    /// by that many. This moves the shell integration locations up by the same amount. A location
    /// that was in the cleared scrollback moves to the start of the top row of the screen.
    @objc(moveCommandCoordinatesUpAfterClearingScrollbackLines:)
    func moveCommandCoordinatesUp(afterClearingScrollbackLines lineCount: Int32) {
        guard lineCount > 0 else {
            return
        }
        // The absolute line number of the top row of the screen, now that the scrollback is empty.
        let screenTop = cumulativeScrollbackOverflow
        let delta = Int64(lineCount)
        moveCommandCoordinates(replacement: VT100GridAbsCoord(x: 0, y: screenTop)) { coord in
            let y = coord.y - delta
            guard y >= screenTop else {
                return nil
            }
            return VT100GridAbsCoord(x: coord.x, y: y)
        }
    }

    /// Clearing from absolute line `absLine` to the end removes every line from `absLine` on. When
    /// the cursor was among those lines, the wrapped line holding it, which spans absolute lines
    /// `keptStart` through `keptEnd`, is put back starting at `absLine`, and the marks on it move up
    /// by `distance` lines. Locations above `absLine` stay where they are, locations on the kept
    /// line move up as its marks do, and locations on the other removed lines move to the start of
    /// `absLine`. Pass a negative `keptStart` when no line was kept.
    @objc(moveCommandCoordinatesAfterClearingFromAbsLine:keepingAbsLinesFrom:through:upBy:)
    func moveCommandCoordinates(afterClearingFromAbsLine absLine: Int64,
                                keepingAbsLinesFrom keptStart: Int64,
                                through keptEnd: Int64,
                                upBy distance: Int64) {
        moveCommandCoordinates(replacement: VT100GridAbsCoord(x: 0, y: absLine)) { coord in
            if coord.y < absLine {
                return coord
            }
            if keptStart >= 0 && coord.y >= keptStart && coord.y <= keptEnd {
                return VT100GridAbsCoord(x: coord.x, y: coord.y - distance)
            }
            return nil
        }
    }

    /// Moves each shell integration location with `move`, which returns the new location of a
    /// coordinate, or nil when the line it was on was removed.
    ///
    /// - A removed coordinate becomes `replacement`.
    /// - A range keeps whichever ends survive and replaces a removed end with `replacement`. A range
    ///   whose two ends were both removed becomes undefined (all -1).
    /// - The last prompt line becomes -1 when it was removed, since its mark was removed with it.
    /// - Unset locations (x negative) are left as they are, and so is the all-zero prompt range,
    ///   which means that a command is running.
    private func moveCommandCoordinates(replacement: VT100GridAbsCoord,
                                        _ move: (VT100GridAbsCoord) -> VT100GridAbsCoord?) {
        func movedCoord(_ coord: VT100GridAbsCoord) -> VT100GridAbsCoord {
            return move(coord) ?? replacement
        }
        func movedRange(_ range: VT100GridAbsCoordRange) -> VT100GridAbsCoordRange {
            let start = move(range.start)
            let end = move(range.end)
            if start == nil && end == nil {
                return VT100GridAbsCoordRangeMake(-1, -1, -1, -1)
            }
            return VT100GridAbsCoordRange(start: start ?? replacement, end: end ?? replacement)
        }
        if startOfRunningCommandOutput.x >= 0 {
            startOfRunningCommandOutput = movedCoord(startOfRunningCommandOutput)
        }
        if commandStartCoord.x >= 0 {
            commandStartCoord = movedCoord(commandStartCoord)
        }
        let runningCommandPromptRange = VT100GridAbsCoordRangeMake(0, 0, 0, 0)
        if currentPromptRange.start.x >= 0 &&
            !VT100GridAbsCoordRangeEquals(currentPromptRange, runningCommandPromptRange) {
            currentPromptRange = movedRange(currentPromptRange)
        }
        if lastCommandOutputRange.start.x >= 0 {
            lastCommandOutputRange = movedRange(lastCommandOutputRange)
        }
        if lastPromptLine >= 0 {
            lastPromptLine = move(VT100GridAbsCoord(x: 0, y: lastPromptLine))?.y ?? -1
        }
    }
}
