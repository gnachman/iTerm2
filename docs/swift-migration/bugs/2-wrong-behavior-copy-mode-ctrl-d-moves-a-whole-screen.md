# In copy mode, Control-D moves down a whole screen instead of half a screen

**Where:** `pageDownHalfScreen` of `iTermCopyModeState` (`sources/CopyMode/iTermCopyModeState.swift`), bound to `^d` by `OtherResources/iTermCopyModeKeyBindings.dict`.

**What happens:** Control-U in copy mode moves the cursor up half a screen, as in vi. Control-D, which should move it down half a screen, moves it down a whole screen (as many lines as Page Down). While doing so it also scrolls the view up a line at a time, the direction of Control-U, so the view and the cursor move in opposite directions until the cursor's line is scrolled back into view.

**Why:** the method loops over the screen's full height where `pageUpHalfScreen` loops over half of it, and it calls the scroll-up helper (`scroll(.up)`, `scrollUpIfPossible` in the Objective-C) where the down direction is meant.

**How to see it:** in a session with a screenful of output above the prompt, enter copy mode, move the cursor to the top of the screen and press Control-D: the cursor lands on the bottom row instead of the middle. `iTermCopyModeStateTests.testPageDownHalfScreen` records the current result: from line 0 on a 4-line screen the cursor moves to line 4. That test pins only where the cursor lands, not which way the view scrolls.

**Suggested fix:** loop `height / 2` times and scroll down (`scroll(.down)`), mirroring `pageUpHalfScreen`, then change the test's expectation to two lines.

**Found:** 2026-12-14, characterizing `iTermCopyModeState` for its port.

**Checked against the tree:** 2026-12-14, by reading the method and the key binding file and by the test above.
