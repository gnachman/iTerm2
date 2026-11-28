# With left and right margins set, a cursor just right of the right margin and a pending wrap at that margin are the same state

**Waiting on the owner:** a fix needs a pending-wrap flag kept apart from the cursor position, which every cursor movement, save and restore would have to clear or carry. Is that change wanted?

**Where:** `sources/VT100/VT100Grid.m`, the printing loop in `-appendCharsAtCursor:...` (the test `cursor_.x <= scrollRight + 1`), and the handlers for Delete Character, Insert Character and Erase Character in `sources/VT100Screen/VT100ScreenMutableState.m` and `VT100ScreenMutableState+TerminalDelegate.m`.

**What happens:** with left and right margins set (DECLRMM and DECSLRM) and the right margin left of the last column, two different situations leave the cursor in the column just right of the right margin:

- A program prints up to the right margin, so the next printed character should wrap to the left margin of the next line.
- A program moves the cursor to that column with CUP, outside the margins.

iTerm2 cannot tell them apart, so each is treated as the other in turn. A character printed after the CUP wraps to the next line instead of appearing in that column. After printing up to the right margin, Delete Character and Insert Character do nothing, and Erase Character erases the column outside the margin and leaves the wrap pending. xterm erases, deletes or inserts in the right margin's column and cancels the wrap.

**Why:** iTerm2 marks a pending wrap only by holding the cursor one column past where the last character was printed. xterm keeps its cursor in the last printed column and has a separate pending-wrap flag. When the wrap is pending at the last column of the screen, DCH, ICH and ECH act on the last column. That is also right when a cursor movement past the edge left the cursor there, because xterm clamps such a movement to the last column. That case now matches xterm.

**How to see it:** on a 10-column screen print `0123456789`, send `CSI ?69h`, `CSI 3;6s`, `CSI 1;3H` and `abcd`, then `CSI X`. Column 7 is erased and the next character goes to column 3 of the next row. After `CSI 1;7H` instead of the printing, a printed `Z` goes to column 3 of the next row rather than column 7. Both seen in a test run on 2026-11-27.

**Suggested fix:** add a pending-wrap flag to the grid, set when printing stops at the right margin or the right edge and cleared by every cursor movement and edit, and have printing and these three sequences consult it instead of the cursor position.

**Found:** 2026-11-27, while making Delete Character, Insert Character and Erase Character match xterm when a wrap is pending at the right edge.

**Checked against the tree:** 2026-11-27, by the test run described above.
