# Hotkey windows that share only one of their hotkeys hide each other

Windows opened together by one hotkey are meant to stay on the screen together, but they do so only if their whole lists of hotkeys are the same.

**Where:** `-siblingWindowControllersOf:` in `sources/Hotkey/iTermHotKeyController.m`, near line 341.

**What happens:** Profile A's window has the hotkey F1 and the additional hotkey F5; profile B's window has F2 and F5. Pressing F5 opens both windows. Clicking from one to the other then hides the first, so two windows that opened together do not stay open together.

**Why:** The function compares the two windows' complete lists of key combinations, in order, instead of asking whether they have one in common. Two windows with the same two hotkeys recorded in the opposite order do not match either.

**How to see it:** Seen by reading the code; not run. Set up the two profiles above, press F5, and click one window and then the other.

**Suggested fix:** Count two windows as opened by the same hotkey when any key combination is in both lists. The owner said on 2026-12-12 what matters: “The most important behavior is that they both open together and they both close together. If one is open and one is closed, I don't think it matters much what we do.” So the side effect of this fix, that two windows sharing F5 also stay together when they were opened separately with F1 and F2, is acceptable; windows with the same double-tapped modifier already behave that way. Tests pin the F5 case above and two windows with the same two hotkeys in opposite order.

**Found:** 2026-12-11, by the author and the reviewer of the fix for windows opened by different double taps.

**Checked against the tree:** 2026-12-12, by reading the function named above.
