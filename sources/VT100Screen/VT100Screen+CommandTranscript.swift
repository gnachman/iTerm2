//
//  VT100Screen+CommandTranscript.swift
//  iTerm2SharedARC
//
//  Captures prompt mark geometry for Advanced Copy. See CommandTranscript.swift.
//

import Foundation

extension VT100Screen: CommandTranscriptSource {
    var hasTranscriptPrompts: Bool {
        it_assert(Thread.isMainThread)
        // transcriptCommands finds none in the alternate screen.
        return !showingAlternateScreen() && hasSeenPromptMark()
    }

    func transcriptCommands(absLineRange: ClosedRange<Int64>, tidy: Bool) -> AnyIterator<TranscriptCommand> {
        it_assert(Thread.isMainThread)
        if showingAlternateScreen() {
            DLog("No transcript commands in the alternate screen")
            return AnyIterator { nil }
        }
        // A right prompt the shell hid as the command grew leaves an exclusion
        // over cells that now hold command text. Drop it the way Select Current
        // Command does.
        if tidy {
            dropStaleExcludedSubrangesOfLastPromptMark()
        }

        let overflow = totalScrollbackOverflow()
        let firstLine = Int32(clamping: max(0, absLineRange.lowerBound - overflow))
        // The prompt that begins at or before the first line. If none does,
        // the first prompt in the buffer is the first one after it.
        var mark = commandMarkAtOr(beforeLine: firstLine) ?? firstPromptMark()
        return AnyIterator { [self] in
            it_assert(Thread.isMainThread)
            guard let current = mark else {
                return nil
            }
            let start = promptStart(current)
            if start.y > absLineRange.upperBound {
                mark = nil
                return nil
            }
            // The next prompt ends this command even if it is past the range.
            let next = promptMark(afterScreenMark: current)
            mark = next
            let end: VT100GridAbsCoord
            if let next {
                end = promptStart(next)
            } else {
                // No later prompt, so the output runs to the end of the content.
                end = VT100GridAbsCoordFromCoord(rangeOfOutput(forCommandMark: current).end, overflow)
            }
            return transcriptCommand(current, promptStart: start, end: end)
        }
    }

    private func promptStart(_ mark: VT100ScreenMarkReading) -> VT100GridAbsCoord {
        return absCoordRange(for: mark.entry?.interval).start
    }

    private func transcriptCommand(_ mark: VT100ScreenMarkReading,
                                   promptStart: VT100GridAbsCoord,
                                   end: VT100GridAbsCoord) -> TranscriptCommand {
        let commandRange = mark.commandRange
        let commandStart = commandRange.start.isValidAbsCoord ? commandRange.start : nil
        // outputStart is set when the command runs (FTCS C), at which point
        // commandRange's end becomes meaningful.
        let outputStart = mark.outputStart.isValidAbsCoord ? mark.outputStart : nil
        let commandEnd = (outputStart != nil && commandRange.end.isValidAbsCoord) ? commandRange.end : nil
        let excluded = (mark.excludedSubranges ?? []).compactMap { range -> VT100GridAbsCoordRange? in
            guard range.start.status == .valid, range.end.status == .valid else {
                return nil
            }
            return range.absRange
        }
        return TranscriptCommand(promptStart: promptStart,
                                 commandStart: commandStart,
                                 commandEnd: commandEnd,
                                 outputStart: outputStart,
                                 end: end,
                                 excludedRanges: excluded)
    }
}

private extension VT100GridAbsCoord {
    var isValidAbsCoord: Bool {
        return x >= 0 && y >= 0
    }
}
