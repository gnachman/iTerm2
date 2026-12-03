# Scroll Up (CSI S) in the alternate screen adds its lines to the scrollback even when saving them is off

**Where:** `sources/VT100Screen/VT100ScreenMutableState+TerminalDelegate.m`, `-terminalScrollUp:` (near line 1634); also `sources/VT100Screen/VT100ScreenMutableState.m`, `-softWrapCursorToNextLineScrollingIfNeeded` (near line 3289).

**What happens:** with the profile setting “Save lines to scrollback in alternate screen mode” turned off (it is on by default), lines that scroll off the top of the alternate screen are discarded when a line feed or printed text scrolls the screen. But a full-screen program that scrolls with `CSI n S` and no scroll region sends each line it scrolls off into the main scrollback, where it stays after the program exits. The same happens when a tab wraps to the next line at the bottom of the screen, which only the advanced setting that makes tabs wrap around enables.

**Why:** `-appendLineFeed` and the code that appends printed text pass the scrollback only when `-gridKeepsScrollback:` allows it, which is false for the alternate screen with saving off. `-terminalScrollUp:` and `-softWrapCursorToNextLineScrollingIfNeeded` pass `self.linebuffer` to `-[VT100Grid scrollUpIntoLineBuffer:...]` unconditionally, and with no scroll region that call appends the top line to the line buffer.

**How to see it:** with saving in the alternate screen off, run `printf '\e[?1049h'; seq 1 50; printf '\e[5S'; sleep 1; printf '\e[?1049l'` and scroll back: the five lines scrolled by `CSI 5 S` are in the scrollback. Seen by reading the code; not run.

**Suggested fix:** in both methods, pass the line buffer only when `[self gridKeepsScrollback:self.currentGrid]`, as `-appendLineFeed` does, and check that the selection and kitty placements still move as they do for a line feed in the alternate screen.

**Found:** 2026-12-02, while making kitty images follow scrolling in the alternate screen (suspected then, confirmed by reading for this file).

**Checked against the tree:** 2026-12-02: `-terminalScrollUp:`, `-softWrapCursorToNextLineScrollingIfNeeded`, `-appendLineFeed`, `-gridKeepsScrollback:` and `-[VT100Grid scrollUpIntoLineBuffer:unlimitedScrollback:useScrollbackWithRegion:softBreak:sentToLineBuffer:]`.
