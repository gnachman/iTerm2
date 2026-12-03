# Saving the screen before a program repaints erases text without saving it under ISO protection, and leaves kitty images behind at a fold

**Where:** `sources/VT100Screen/VT100ScreenMutableState+TerminalDelegate.m`, `-saveScreenToScrollbackIfCursorMovedAboveCommandOutput` (near line 499) and `-saveScreenToScrollbackIfCursorMovedAboveFold` (near line 560); `sources/VT100Screen/VT100ScreenMutableState.m`, `-eraseScreenKeepingKittyImages` and `-eraseInDisplayBeforeCursor:afterCursor:decProtect:erasingKittyPlacements:` (near line 1969).

**What happens:** two smaller gaps in the feature that moves the screen into the scrollback when a program that does not use the alternate screen moves the cursor up to repaint (the advanced setting “Save the screen to scrollback when an app moves the cursor above the prompt”, on by default):
- **ISO protected mode.** The save is done as an erase of the whole screen. When a program has left ISO protected mode on (`ESC V`, Start of Protected Area, without the `ESC W` that ends it), that erase honors the protection: it moves nothing into the scrollback and then erases every unprotected character, which is all the text written before the `ESC V`. So the feature meant to preserve the user's text destroys the unprotected part of it and saves nothing.
- **Folds and kitty images.** The variant that protects a fold of command output scrolls the screen into the scrollback only through the fold's row. A kitty image whose rows extend below that row is left half in the scrollback and half on the screen, where the program then draws over and under it. The command-output variant counts every screen row an image covers and removes a placement that still reaches the screen; the fold variant does neither.

**Why:** `-saveScreenToScrollbackIfCursorMovedAboveCommandOutput` calls `-eraseScreenKeepingKittyImages`, which calls the ED 2 path with `decProtect:NO`; that path skips the move into the scrollback when the protected mode is ISO (`shouldHonorProtected`) but still erases. `-saveScreenToScrollbackIfCursorMovedAboveFold` scrolls `bottommostFoldRow + 1` lines with `scrollWholeScreenUpIntoLineBuffer:` and never consults the kitty image store.

**How to see it:** for the first, with shell integration and some output on the screen, run `printf '\eV'` (protection stays on for everything written after it, until `ESC W` or a reset), then `printf '\e[1;1H'`: the text that was on the screen before the first command is erased and none of it is in the scrollback. Seen by reading the code; not run.

**Suggested fix:** for the save, move the screen into the scrollback directly (as `-scrollScreenIntoHistory` does) without honoring protection, since nothing is being erased on the program's behalf, or skip the save when protected text is present. In the fold variant, count the screen rows of kitty placements as `-lastGridLineWithKittyImage` does, or remove those still reaching the screen afterwards.

**Found:** 2026-12-02, while fixing kitty images in the command-output variant.

**Checked against the tree:** 2026-12-02: the methods named above.
