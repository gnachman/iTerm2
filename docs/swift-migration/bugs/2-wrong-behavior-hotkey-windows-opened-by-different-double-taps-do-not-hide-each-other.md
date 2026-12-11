# Hotkey windows opened by double-tapping different modifiers do not hide each other

When two hotkey windows are each opened only by double-tapping a modifier, opening one leaves the other on the screen, although a hotkey window normally hides when another window takes the keyboard.

**Where:** `sources/Hotkey/iTermHotKeyController.m`, `-siblingWindowControllersOf:`, near line 341.

**What happens:** Someone has two profiles with hotkey windows. One opens by double-tapping Control and the other by double-tapping Option; neither has a key combination recorded, and neither is pinned. They open the first window and then the second. The first should hide, as it does when the two windows have different key combinations, but it stays.

**Why:** Windows that are opened by the same hotkey are meant to stay on the screen together, and `-siblingWindowControllersOf:` finds them. It treats two windows as opened by the same hotkey if their lists of key combinations are equal or their double-tapped modifiers are equal. Two windows with no key combination both have an empty list, and two empty lists are equal, so the different modifiers are never considered. `-windowDidResignKey:`, `-windowDidResignMain:` and `-windowDidBecomeKey:` in `sources/TerminalView/PseudoTerminal.m` then leave the first window alone.

**How to see it:** Seen by reading the code; not run. Set up the two profiles above and open one window after the other.

**Suggested fix:** Count equal lists of key combinations as a match only when the list is not empty. The window itself must still be in the result, because a window that loses the keyboard is hidden through this list.

**Found:** 2026-12-11, while fixing additional hotkeys that use a dead key.

**Checked against the tree:** 2026-12-11, by reading the functions named above.
