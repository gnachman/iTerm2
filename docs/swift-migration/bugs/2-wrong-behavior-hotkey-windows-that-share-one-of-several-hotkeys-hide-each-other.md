# Hotkey windows that share only one of their hotkeys hide each other

**Waiting on the owner:** should windows count as opened by the same hotkey when they have any hotkey in common? Then two windows that share F5 would also stay together when they were opened separately, with F1 and F2. The double-tap rule already behaves that way.

Windows opened together by one hotkey are meant to stay on the screen together, but they do so only if their whole lists of hotkeys are the same.

**Where:** `-siblingWindowControllersOf:` in `sources/Hotkey/iTermHotKeyController.m`, near line 341.

**What happens:** Profile A's window has the hotkey F1 and the additional hotkey F5; profile B's window has F2 and F5. Pressing F5 opens both windows. Clicking from one to the other then hides the first.

**Why:** The function compares the two windows' complete lists of key combinations, in order, instead of asking whether they have one in common. Two windows with the same two hotkeys recorded in the opposite order do not match either.

**How to see it:** Seen by reading the code; not run. Set up the two profiles above, press F5, and click one window and then the other.

**Suggested fix:** If the answer is yes, count two windows as opened by the same hotkey when any key combination is in both lists.

**Found:** 2026-12-11, by the author and the reviewer of the fix for windows opened by different double taps.

**Checked against the tree:** 2026-12-11, by reading the function named above.
