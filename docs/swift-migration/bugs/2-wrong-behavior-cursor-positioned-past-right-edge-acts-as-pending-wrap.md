# Positioning the cursor past the right edge leaves it one past the edge, as if a wrap were pending

**Decided by the owner:** 2026-11-28, file and fix to match xterm. Not yet done.

**Where:** `sources/VT100Screen/VT100ScreenMutableState.m`, `-cursorToX:` (`MIN(x - 1, self.currentGrid.size.width)`), with `-[VT100Grid setCursorX:]`, which allows the width.

**What happens:** CUP, HVP or CHA with a column past the right edge (for example `CSI 1;11H` on a 10-column screen, or `CSI 999G`) leaves the cursor one column past the edge, the position that means “a wrap is pending”. The next printed character then goes to the start of the next line and the row is marked as soft-wrapped. In xterm the cursor is clamped to the last column and the character is printed there. A right-aligned prompt that moves far right and then back starts one column further right than in xterm.

**Why:** the column is limited to the width, not to the width minus one. xterm's `CursorSet` (cursor.c) clamps to the last column and clears its pending-wrap flag. The cursor-forward path in iTerm2 (`-[VT100Grid moveCursorRight:]`) already clamps to the last column.

**How to see it:** seen by reading the code and xterm's source (util.c 1.1032, cursor.c) on 2026-11-27; not run. In a test: on 10 columns feed `CSI 1;11H` then `Z`; expect `Z` in column 10 of row 1.

**Suggested fix:** clamp the column to the width minus one in `-cursorToX:` (and the equivalent paths for HVP and CHA), outside and inside origin mode.

**Found:** 2026-11-27, review of the fix for DCH, ICH and ECH with a wrap pending.

**Checked against the tree:** 2026-11-28, `-cursorToX:`.
