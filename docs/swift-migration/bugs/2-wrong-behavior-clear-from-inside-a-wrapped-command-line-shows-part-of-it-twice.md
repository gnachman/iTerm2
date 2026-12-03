# Clearing from inside the cursor's wrapped line shows part of that line twice

**Where:** `sources/VT100Screen/VT100ScreenMutableState.m`, `-reallyClearFromAbsoluteLineToEnd:` (near line 2560) and `-clearGridFromLineToEnd:` (near line 2675).

**What happens:** Clear to Start of Selection removes every line from the selection's first line to the end and puts the line holding the cursor back where the removal began. When the selection starts on a later row of a command being typed that wraps over several rows, the first rows of that command stay on the screen and the whole command is written again below them, so part of it appears twice. On a screen 5 columns wide with “$ echo hello” on rows 3 to 5, clearing from line 4 leaves “$ ech”, “$ ech”, “o hel”, “lo”. The prompt mark and the command's start stay on the leftover partial copy, so the next command is recorded across both copies.

**Why:** the method saves the cursor's whole wrapped line, which starts above the line being cleared from, and `-clearGridFromLineToEnd:` erases only from that line down, leaving the line's first rows in place with a hard line end. The saved line is then appended again starting at the line being cleared from.

**How to see it:** seen by reading the code; not run in the app. The test `ClearToEndCommandCoordinatesTests/testClearingToEndFromInsideTheCursorsWrappedLineLeavesThePromptMarkAlone` builds this case and pins that the prompt mark stays on the first copy's row; it will need revisiting with the fix.

**Suggested fix:** when the cursor's wrapped line starts above the line being cleared from, either clear from the start of the wrapped line instead, or put back only the part of the line from the cleared line on, and move the marks and shell integration locations to match.

**Found:** 2026-12-03, by the reviewer of the fix that moves shell integration locations after Clear to Last Mark and Clear to Start of Selection.

**Checked against the tree:** 2026-12-03, by reading `-reallyClearFromAbsoluteLineToEnd:` and `-clearGridFromLineToEnd:`; not run.
