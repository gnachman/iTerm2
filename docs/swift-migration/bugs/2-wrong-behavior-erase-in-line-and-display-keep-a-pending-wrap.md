# Erase in Line and Erase in Display do not clear a pending wrap, and CSI K erases nothing after a full line

**Decided by the owner:** 2026-11-28, file and fix to match xterm. Not yet done.

**Where:** `sources/VT100Screen/VT100ScreenMutableState.m`, `-eraseLineBeforeCursor:afterCursor:` and `-eraseInDisplayBeforeCursor:afterCursor:...`.

**What happens:** after a character is printed in the last column, iTerm2 holds the cursor one past the edge until the next character wraps. In that state `CSI K` (EL 0) erases nothing and the wrap stays pending; `CSI J` (ED 0) erases the last column and the rows below but leaves the wrap pending, so the next character still goes to the next line. In xterm, EL 0 erases the last column and clears the wrap, ED 0 does the same and clears below, and EL 1, EL 2, ED 1 and ED 2 also clear the wrap.

**Why:** the erase computes a run from the cursor column (the width) to the last column, which is empty, and nothing moves the cursor back. xterm's `ClearRight` uses the last column and calls `ResetWrap`; `ClearInLine2` calls `ResetWrap` whenever it erases.

**How to see it:** seen by reading the code and xterm's source (util.c 1.1032) on 2026-11-27; not run. In a test: on 10 columns print `abcdefghij`, send `CSI K`, print `Z`; xterm shows `abcdefghiZ` on row 1, iTerm2 shows `abcdefghij` with `Z` on row 2.

**Suggested fix:** in these erase paths cancel the pending wrap as the DCH, ICH and ECH fix does (`-cancelPendingWrapRespectingMargins:`), for every EL and ED variant, matching xterm case by case. This is very visible to programs that erase after printing a full line, so each variant needs a test.

**Found:** 2026-11-27, by the author and reviewer of the fix for DCH, ICH and ECH with a wrap pending.

**Checked against the tree:** 2026-11-28, both methods.
