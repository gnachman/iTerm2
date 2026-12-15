//
//  iTermCopyModeState.swift
//  iTerm2
//
//  Created by George Nachman on 4/29/17.
//

import Foundation

/// The cursor and selection of copy mode in a terminal session.
///
/// `coord` is the copy-mode cursor and `start` is the other end of the selection. Both are
/// logical coordinates whose rows count lines from the first line of scrollback. Each move asks
/// the text view's logical movement helper where the cursor goes, updates the selection when
/// `selecting` is on, and scrolls the cursor's line into view.
@objc(iTermCopyModeState)
class iTermCopyModeState: NSObject, iTermCopyModeStateProtocol {
    @objc var coord = VT100GridCoord(x: 0, y: 0)
    @objc var start = VT100GridCoord(x: 0, y: 0)
    @objc var numberOfLines: Int32 = 0
    @objc var textView: PTYTextView?

    /// Turning selection on anchors the selection at the cursor. Setting the value it already has
    /// changes nothing.
    @objc var selecting = false {
        didSet {
            if selecting && !oldValue {
                start = coord
            }
        }
    }

    /// Switching to line mode while selecting selects the whole lines from `start` to `coord`
    /// at once. Other modes take effect at the next move.
    @objc var mode: iTermSelectionMode = .kiTermSelectionModeCharacter {
        didSet {
            guard selecting, mode == .kiTermSelectionModeLine else {
                return
            }
            let overflow = textView?.dataSource?.totalScrollbackOverflow() ?? 0
            selectLive(from: start, to: coord, overflow: overflow)
        }
    }

    @objc func moveBackwardWord() -> Bool {
        return move(.left, unit: .word)
    }

    @objc func moveForwardWord() -> Bool {
        return move(.right, unit: .word)
    }

    @objc func moveBackwardBigWord() -> Bool {
        return move(.left, unit: .bigWord)
    }

    @objc func moveForwardBigWord() -> Bool {
        return move(.right, unit: .bigWord)
    }

    @objc func moveLeft() -> Bool {
        return move(.left, unit: .character)
    }

    @objc func moveRight() -> Bool {
        return move(.right, unit: .character)
    }

    @objc func moveUp() -> Bool {
        return move(.up, unit: .character)
    }

    @objc func moveDown() -> Bool {
        return move(.down, unit: .character)
    }

    @objc func moveToStartOfNextLine() -> Bool {
        let moved = moveDown()
        if moved {
            _ = moveToStartOfLine()
        }
        return moved
    }

    @objc func moveToStartOfLine() -> Bool {
        return move(.startOfLine, unit: .character)
    }

    @objc func moveToEndOfLine() -> Bool {
        return move(.endOfLine, unit: .character)
    }

    /// The height of the screen in lines, or 0 with no text view.
    private var screenHeight: Int32 {
        return textView?.dataSource?.height() ?? 0
    }

    @objc func pageUp() -> Bool {
        var moved = false
        for _ in 0..<max(0, screenHeight) {
            if moveUp() {
                moved = true
            }
        }
        return moved
    }

    @objc func pageUpHalfScreen() -> Bool {
        var moved = false
        for _ in 0..<max(0, screenHeight / 2) {
            _ = scroll(.up)
            if moveUp() {
                moved = true
            }
        }
        return moved
    }

    @objc func pageDown() -> Bool {
        var moved = false
        for _ in 0..<max(0, screenHeight) {
            if moveDown() {
                moved = true
            }
        }
        return moved
    }

    // This moves as many lines as pageDown and scrolls the view up as it goes, unlike
    // pageUpHalfScreen, which moves half as far.
    @objc func pageDownHalfScreen() -> Bool {
        var moved = false
        for _ in 0..<max(0, screenHeight) {
            _ = scroll(.up)
            if moveDown() {
                moved = true
            }
        }
        return moved
    }

    /// Scrolls the view up one line, moving the cursor up only when it would otherwise leave the
    /// view. Returns whether the cursor moved.
    @objc func scrollUp() -> Bool {
        if (textView?.rangeOfVisibleLines.location ?? 0) == 0 {
            // The first line of scrollback is already visible, so nothing can scroll up.
            return false
        }
        if scroll(.up) {
            return false
        }
        let moved = moveUp()
        if moved {
            _ = scroll(.up)
        }
        return moved
    }

    /// Scrolls the view down one line, moving the cursor down only when it would otherwise leave
    /// the view. Returns whether the cursor moved.
    @objc func scrollDown() -> Bool {
        let visibleLines = textView?.rangeOfVisibleLines ?? VT100GridRange()
        let lineCount: Int = numericCast(textView?.dataSource?.numberOfLines() ?? 0)
        if visibleLines.upperBound == lineCount {
            // The last line is already visible, so nothing can scroll down.
            return false
        }
        if scroll(.down) {
            return false
        }
        let moved = moveDown()
        if moved {
            _ = scroll(.down)
        }
        return moved
    }

    @objc func moveToBottomOfVisibleArea() -> Bool {
        let range = textView?.rangeOfVisibleLines ?? VT100GridRange()
        let destination = range.upperBound - 1
        let n = max(0, destination - cursorRow)
        var moved = false
        for _ in 0..<n {
            if moveDown() {
                moved = true
            }
        }
        return moved
    }

    @objc func moveToMiddleOfVisibleArea() -> Bool {
        let range = textView?.rangeOfVisibleLines ?? VT100GridRange()
        let location: Int = numericCast(range.location)
        let destination = location + numericCast(range.length / 2)
        let n = destination - cursorRow
        var moved = false
        for _ in 0..<abs(n) {
            let result = n < 0 ? moveUp() : moveDown()
            if result {
                moved = true
            }
        }
        return moved
    }

    @objc func moveToTopOfVisibleArea() -> Bool {
        let range = textView?.rangeOfVisibleLines ?? VT100GridRange()
        let n = max(0, cursorRow - numericCast(range.location))
        var moved = false
        for _ in 0..<n {
            if moveUp() {
                moved = true
            }
        }
        return moved
    }

    @objc func previousMark() -> Bool {
        return move(.left, unit: .mark)
    }

    @objc func nextMark() -> Bool {
        return move(.right, unit: .mark)
    }

    @objc func moveToStart() -> Bool {
        return move(.top, unit: .character)
    }

    @objc func moveToEnd() -> Bool {
        return move(.bottom, unit: .character)
    }

    @objc func moveToStartOfIndentation() -> Bool {
        return move(.startOfIndentation, unit: .character)
    }

    @objc func swap() {
        (coord, start) = (start, coord)
    }
}

private extension iTermCopyModeState {
    /// The cursor's row as an Int, so that arithmetic on rows cannot overflow.
    var cursorRow: Int {
        return numericCast(coord.y)
    }

    /// Scrolls the view one line up or down unless the cursor is on the visible line that the
    /// scroll would push out of view. Returns whether it scrolled.
    func scroll(_ direction: PTYTextViewSelectionExtensionDirection) -> Bool {
        let visibleLines = textView?.rangeOfVisibleLines ?? VT100GridRange()
        switch direction {
        case .up:
            if cursorRow + 1 == visibleLines.upperBound {
                return false
            }
            textView?.lockScroll()
            textView?.scrollLineUp(nil)
            return true

        case .down:
            if coord.y == visibleLines.location {
                return false
            }
            textView?.lockScroll()
            textView?.scrollLineDown(nil)
            return true

        case .left, .right, .startOfLine, .endOfLine, .top, .bottom, .startOfIndentation:
            it_fatalError("Copy mode scrolls only up or down, not in direction \(direction.rawValue)")

        @unknown default:
            return false
        }
    }

    /// Selects from `from` to `to` the way a mouse drag does, so that line and box modes expand
    /// the range to whole lines or to column bounds.
    func selectLive(from: VT100GridCoord, to: VT100GridCoord, overflow: Int64) {
        guard let selection = textView?.selection else {
            return
        }
        selection.begin(at: VT100GridAbsCoordFromCoord(from, overflow),
                        mode: mode,
                        resume: false,
                        append: false)
        selection.moveEndpoint(to: VT100GridAbsCoordFromCoord(to, overflow))
        selection.endLive()
    }

    /// Moves the cursor one `unit` in `direction`, updates the selection if selecting, and
    /// scrolls the cursor's line into view. Returns whether the cursor moved.
    func move(_ direction: PTYTextViewSelectionExtensionDirection,
              unit: PTYTextViewSelectionExtensionUnit) -> Bool {
        let before = coord
        guard let textView, let dataSource = textView.dataSource else {
            // Without a text view or a data source there is no text to move through, so the
            // cursor goes to the origin, (0, 0). Nothing is selected or scrolled.
            coord = VT100GridCoord(x: 0, y: 0)
            return before != coord
        }

        let extractor = iTermTextExtractor(dataSource: dataSource)
        extractor.restrictToLogicalWindow(including: coord)
        // Only the start of this range matters, because the movement helper moves the
        // range's start. Its end is left at (0, 0).
        let windowedRange = VT100GridWindowedRange(coordRange: VT100GridCoordRangeMake(coord.x, coord.y, 0, 0),
                                                   columnWindow: extractor.logicalWindow)
        let overflow = dataSource.totalScrollbackOverflow()
        let absWindowedRange = VT100GridAbsWindowedRangeFromWindowedRange(windowedRange, overflow)
        let helper = textView.logicalMovementHelper(forCursorCoordinate: textView.cursorCoord)
        let range = helper?.absRange(byExtending: absWindowedRange,
                                     endpoint: .start,
                                     direction: direction,
                                     extractor: extractor,
                                     unit: unit) ?? VT100GridAbsWindowedRange()
        // A row before the first line still in scrollback, or beyond what a 32-bit row can hold,
        // puts the cursor at the origin.
        coord = range.coordRange.start.relative(overflow: overflow) ?? VT100GridCoord(x: 0, y: 0)

        // start and coord are logical coordinates.
        if selecting {
            if mode == .kiTermSelectionModeCharacter {
                // Commit a logical range rather than driving a character-mode live selection,
                // which with bidi on would treat these as visual columns and select the wrong
                // cells on right-to-left lines.
                let absStart = VT100GridAbsCoordFromCoord(start, overflow)
                let absEnd = VT100GridAbsCoordFromCoord(coord, overflow)
                textView.selection?.setSelectedLogicalRange(
                    VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(absStart.x, absStart.y, absEnd.x, absEnd.y), 0, 0),
                    mode: mode)
            } else {
                // Line and box modes expand a range to whole lines or column bounds only while
                // it is a live selection. They are not character mode, so the live range is
                // never treated as visual.
                selectLive(from: start, to: coord, overflow: overflow)
            }
        }
        textView.scrollLineNumberRange(intoView: VT100GridRangeMake(coord.y, 1))
        return before != coord
    }
}

private extension VT100GridRange {
    /// One past the last line of the range, computed as an Int so that it cannot overflow.
    var upperBound: Int {
        let start: Int = numericCast(location)
        let count: Int = numericCast(length)
        return start + count
    }
}
