# After the scrollback is cleared during a command, its first cursor move saves and erases the screen

**Where:** `sources/VT100Screen/VT100ScreenMutableState.m`, `-clearScrollbackBuffer` (near line 2397); `sources/VT100Screen/VT100ScreenMutableState+TerminalDelegate.m`, `-saveScreenToScrollbackIfCursorMovedAboveCommandOutput` (near line 499).

**What happens:** with shell integration, when a running command that has not printed anything yet moves the cursor above the start of its output, iTerm2 first moves the screen into the scrollback, so that full-screen programs that repaint without the alternate screen do not destroy what the user could see (the advanced setting “Save the screen to scrollback when an app moves the cursor above the prompt”, on by default). After the scrollback is cleared, by `CSI 3 J` or by Edit > Clear Scrollback Buffer while a command runs, that check thinks the output starts as many lines lower as the scrollback held. Any cursor position on the screen is then “above the output”, so the command's first cursor move, even to the row where its output begins, moves the whole screen into the just-cleared scrollback and erases it.

**Why:** `-clearScrollbackBuffer` moves every interval tree object up by the number of lines that were in the scrollback, because the absolute line of every screen row drops by that much, but it does not move `startOfRunningCommandOutput`, nor `commandStartCoord`, `currentPromptRange` or `lastCommandOutputRange`, which are absolute too. The check computes the output's screen row from `startOfRunningCommandOutput` and now gets a row below the screen.

**How to see it:** with shell integration, a full screen with some scrollback above it (any amount), and clearing the scrollback by control sequence allowed (iTerm2 asks first), run `printf '\e[3J\e[999;1Hhi'`: the cursor goes to the last row, which is not above the command's output, yet the screen is moved into the scrollback and erased before `hi` is printed. Seen by reading the code; not run. The other stale coordinates may misplace the command's mark and the prompt's range in the same way; that was not traced.

**Suggested fix:** in `-clearScrollbackBuffer`, move `startOfRunningCommandOutput`, `commandStartCoord`, `currentPromptRange` and `lastCommandOutputRange` up by the same number of lines (clamping or clearing those that were in the scrollback), as the interval tree objects are moved.

**Found:** 2026-12-02, while fixing kitty images in that save (the commit “Keep kitty images when a command moves the cursor above its output” notes it as not fixed).

**Checked against the tree:** 2026-12-02: `-clearScrollbackBuffer` and `-saveScreenToScrollbackIfCursorMovedAboveCommandOutput`.
