# With left and right margins set, a cursor just right of the right margin and a pending wrap at that margin are the same state

**Waiting on the owner:** a fix needs a pending-wrap flag kept apart from the cursor position, which every cursor movement, save and restore would have to clear or carry. Is that change wanted?

**Reference terminal:** the owner now aims for kitty compatibility (“I think we should aim for kitty compatibility”, 2026-11-30), but kitty has no left and right margins, so it is no reference for this bug; the xterm behavior described below remains the only reference.

**Where:** `sources/VT100/VT100Grid.m`, the printing loop in `-appendCharsAtCursor:...` (the test `cursor_.x <= scrollRight + 1`, near line 1716); `-cancelPendingWrapRespectingMargins:` (near line 1751) and `-eraseCharactersAfterCursor:` (near line 2086) in `sources/VT100Screen/VT100ScreenMutableState.m`; and `-terminalInsertEmptyCharsAtCursor:` (near line 1450), `-terminalInsertBlankLinesAfterCursor:` (near line 1489), `-terminalDeleteCharactersAtCursor:` (near line 1520) and `-terminalDeleteLinesAtCursor:` (near line 1533) in `VT100ScreenMutableState+TerminalDelegate.m`.

**What happens:** with left and right margins set (DECLRMM and DECSLRM) and the right margin left of the last column, two different situations leave the cursor in the column just right of the right margin:

- A program prints up to the right margin, so the next printed character should wrap to the left margin of the next line.
- A program moves the cursor to that column with CUP, outside the margins.

iTerm2 cannot tell them apart, so each is treated as the other in turn. A character printed after the CUP wraps to the next line instead of appearing in that column. After printing up to the right margin, Delete Character and Insert Character do nothing, and Erase Character erases the column outside the margin and leaves the wrap pending. With a wrap pending at the right margin, Erase in Line mode 0 erases the columns right of the margin (with a wrap pending at the right edge of the screen it erases nothing), and Erase in Display mode 0 starts from the column right of the margin; both keep the wrap pending, which is intended (see “Erase in Line and Erase in Display keep a pending wrap on purpose” in `docs/swift-migration/bugs.md`). xterm erases, deletes or inserts starting in the right margin's column and cancels the wrap.

Insert Line and Delete Line are affected too. With a wrap pending at a right margin left of the last column, the cursor is at the right margin plus one, which is outside the scroll region: `-terminalInsertBlankLinesAfterCursor:` and `-terminalDeleteLinesAtCursor:` widen the region by one column only when it reaches the right edge of the screen. So IL and DL do nothing, where xterm inserts or deletes the line and moves the cursor to the left margin. For example, on a 10-column screen with 4 rows filled, send `CSI ?69h`, `CSI 3;8s`, `CSI 2;3H`, `abcdef` and then `CSI L`: nothing is inserted. Found by reading the code on 2026-12-01, not run.

**Why:** iTerm2 marks a pending wrap only by holding the cursor one column past where the last character was printed. xterm keeps its cursor in the last printed column and has a separate pending-wrap flag. At the right edge of the screen the two states no longer collide: absolute cursor positioning never leaves the cursor past the last column, so a cursor there always means a pending wrap, and `-cancelPendingWrapRespectingMargins:` moves it back to the last column before DCH, ICH and ECH act. That helper looks only at the screen's width, so a wrap pending at a right margin is never cancelled.

**How to see it:** on a 10-column screen print `0123456789`, send `CSI ?69h`, `CSI 3;6s`, `CSI 1;3H` and `abcd`, then `CSI X`. Column 7 is erased and the next character goes to column 3 of the next row. After `CSI 1;7H` instead of the printing, a printed `Z` goes to column 3 of the next row rather than column 7. Both seen in a test run on 2026-11-27.

**Suggested fix:** add a pending-wrap flag to the grid, set when printing stops at the right margin or the right edge and cleared by every cursor movement and edit, and have printing and these sequences consult it instead of the cursor position.

**Found:** 2026-11-27, while making Delete Character, Insert Character and Erase Character match xterm when a wrap is pending at the right edge.

**Checked against the tree:** 2026-12-01, by reading `-cursorToX:`, `-cancelPendingWrapRespectingMargins:`, `-eraseCharactersAfterCursor:`, `-eraseLineBeforeCursor:afterCursor:decProtect:`, `-eraseInDisplayBeforeCursor:afterCursor:decProtect:`, the insert and delete handlers, and the printing loop.
