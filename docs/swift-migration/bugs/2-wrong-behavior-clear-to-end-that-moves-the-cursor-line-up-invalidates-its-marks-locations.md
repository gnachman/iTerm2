# Clearing to the end above the cursor's line makes the locations kept in that line's marks read as unknown

**Where:** `sources/VT100Screen/VT100ScreenMutableState.m`, `-reallyClearFromAbsoluteLineToEnd:`, where it posts `iTermRCClearToEndNotification` (and `-screenDidClearFromAbsoluteLineToEnd:` posts it again for the main thread); `sources/VT100/ResilientCoordinate.swift`, `didClearFromLineToEnd`, which invalidates every coordinate at or below the line it is given.

**What happens:** Clear to Last Mark and Clear to Start of Selection, started above the wrapped line holding the cursor, remove every line from the given line down and put the cursor's line back starting at that line, moving the marks on it up with it. The notification is posted with the first removed line, so every resilient coordinate at or below it is invalidated, including the prompt range, command range and output start kept in the marks that were just moved up with the kept line. Those then read as -1, for example in the Python API's prompt information for the current prompt.

**Why it is not a one-line fix:** the locations on the kept line would have to move up by the same distance as its marks (a converter like the one a resize posts), and the notification would have to start below the kept line's new position. But putting the line back can itself set a new prompt range on the mark, through `-commandRangeDidChange`, already in the moved coordinates, so a converter posted after the line is put back would move or invalidate that new range. The notifications would have to be posted before the line is put back, and fold and porthole marks on the kept line would then be judged at their old positions.

**How to see it:** by reading. A unit test can take `ClearToEndCommandCoordinatesTests/testClearingToEndWithTheCursorOnAWrappedRowMovesThePromptWithItsText` and check the prompt mark's `promptRange` after the clear.

**Found:** 2026-12-04, by the reviewer of the fix for Clear to Start of Selection inside the cursor's wrapped line.

**Checked against the tree:** 2026-12-04, by reading.
