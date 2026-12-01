# Selective Erase in Line mode 1 with a wrap pending overwrites the line's end-of-line code

**Where:** `-terminalSelectiveEraseInLine:` in `sources/VT100Screen/VT100ScreenMutableState+TerminalDelegate.m`, case 1 (near line 4022); `-mutateCharactersInRange:dwcFree:block:` in `sources/VT100/VT100Grid.m` (near line 1311); `-selectiveEraseRange:eraseAttributes:` and `VT100ScreenEraseCell` in `sources/VT100Screen/VT100ScreenMutableState.m` (near line 2151).

**What happens:** after a character is printed in the last column, iTerm2 holds the cursor one column past the right edge until the next character wraps. In that state `CSI ? 1 K` (DECSEL 1) erases the row and then also writes one cell past the last column. Each row stores one cell more than the screen is wide, and that extra cell holds the row's end-of-line code (hard end of line, soft wrap, or the double-width filler mark). DECSEL 1 overwrites it with the default character whose code is a space, and stores the fill external attribute, if there is one, at that index. Code that moves rows into the scrollback (`-appendLines:...` near line 865 and `-fastPathScrollLinesAtAndAboveCursorIntoLineBuffer:` near line 955) treats any code other than the hard end of line as a soft wrap, so the row would probably be joined to the next one in the scrollback, in copied text and when the window is resized.

**Why:** case 1 builds the range from column 0 to `cursorX + 1`, which is the width plus one while a wrap is pending. `-mutateCharactersInRange:dwcFree:block:` takes the end column of the last row as given, without clamping it to the width, and visits every column below it, so it reaches the cell at index width. `-selectiveEraseRange:eraseAttributes:` erases every cell it is given that is not protected, and `VT100ScreenEraseCell` copies the default character over the cell and sets its code to a space. Erase in Line mode 1 (`CSI 1 K`) is safe because it clamps its last column to the width minus one.

**How to see it:** seen by reading the code; not run. In a test: on 10 columns print `abcdefghij`, send `CSI ? 1 K`, then CR LF, and inspect the code of the extra cell of row 0 (index 10): it is a space instead of an end-of-line code.

**Suggested fix:** clamp case 1's end column to the width (as `MIN(cursorX + 1, width)`), with a test first. Clamping the end column in `-mutateCharactersInRange:dwcFree:block:` would also protect other callers.

**Found:** 2026-11-30, by the reviewer of the change that made erases keep a pending wrap, by reading.

**Checked against the tree:** 2026-12-01, by reading `-terminalSelectiveEraseInLine:`, `-mutateCharactersInRange:dwcFree:block:`, `-selectiveEraseRange:eraseAttributes:`, `VT100ScreenEraseCell`, `-lineOfWidth:filledWithChar:`, `-setContinuationMarkOnLine:to:`, `-appendLines:...` and `-fastPathScrollLinesAtAndAboveCursorIntoLineBuffer:`.
