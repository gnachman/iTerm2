# On a line with right-to-left text, the copy-mode cursor decides its width from the wrong cell

**Where:** `sources/Drawing/iTermTextDrawingHelper.m`, `-drawCopyModeCursorWithBackgroundColor:virtualOffset:` (near line 4350), which calls `-reallyDrawCursor:backgroundColor:at:coordIsLogical:outline:virtualOffset:` (near line 4541) with `coordIsLogical:NO`; `-cursorInfoWithoutUpdatingFindCursorForCoord:logicalColumn:` (near line 4312).

**What happens:** in copy mode, the copy-mode cursor is drawn one cell wide or two cells wide depending on whether the character under it is double width. On a line with right-to-left text that also has double-width characters (for example Hebrew mixed with Chinese or emoji), the character it looks at can be a different one from the character it is drawn over. The cursor can then be drawn two cells wide over a single-width letter, or one cell wide over half of a double-width character. The legacy renderer is affected; the regular cursor no longer has this problem.

**Why:** a line is stored in logical order, and on a right-to-left line the column where a cell is displayed differs from the column where it is stored. `-reallyDrawCursor:...` takes the column to read the character from as `coordIsLogical ? nominalCursorCoord.x : cursorCoord.x`. The copy-mode cursor passes its visual coordinate with `coordIsLogical:NO`, so the visual column is used as an index into the logical-order line. `-cursorInfoWithoutUpdatingFindCursorForCoord:logicalColumn:` reads the character there and widens the rect when that character is double width.

**How to see it:** seen by reading the code; not run. Print a line that mixes Hebrew letters and a double-width character, for example `printf 'אב中גד\n'`, enter copy mode, and move the copy-mode cursor across the line with the legacy renderer.

**Suggested fix:** pass the copy-mode cursor's logical column as well, for example by mapping its visual column back with the line's bidi information (`+logicalColumnForVisualColumn:info:` in `BidiDisplayInfo.swift`, near line 643) before calling `-cursorInfoForCoord:logicalColumn:`, as the regular cursor now does through `coordIsLogical:YES`.

**Found:** 2026-12-03, by a reviewer of the day's fix that draws the regular cursor with its own character on right-to-left lines.

**Checked against the tree:** 2026-12-03, by reading `-drawCopyModeCursorWithBackgroundColor:virtualOffset:`, `-reallyDrawCursor:...`, `-cursorInfoForCoord:logicalColumn:` and `-cursorInfoWithoutUpdatingFindCursorForCoord:logicalColumn:`. The GPU renderer's copy-mode cursor is given only a coordinate (`-populateCursorRendererTransientStateWithFrameData:` in `iTermMetalDriver.m`, near line 1589) and reads no cell, so it does not have this problem.
