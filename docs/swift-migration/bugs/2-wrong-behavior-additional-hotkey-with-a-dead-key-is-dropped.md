# An additional hotkey that uses a dead key disappears when the sheet closes

In a hotkey window's settings, an additional hotkey recorded with a dead key is shown in the table, and is then dropped without a message when the sheet is closed.

**Where:** `sources/Hotkey/iTermHotkeyPreferencesWindowController.m`, `-editAdditionalHotKeysInWindow:completion:`, near line 173.

**What happens:** A dead key is one that waits for the next letter to put an accent on it. Someone with a German keyboard opens the additional hotkeys sheet, adds a row and presses Option and the ` key. The row shows the shortcut. After the sheet is closed, the hotkey does not work, and the row is gone when the sheet is opened again. The same key works as the window's main hotkey.

**Why:** When the sheet closes, the code keeps only the shortcuts whose `charactersIgnoringModifiers` is not empty, to leave out rows that were added and never recorded. A comment in `-[iTermShortcut stringValue]` (`sources/Hotkey/iTermShortcut.m`, near line 204) explains that a dead key pressed with Option has `characters` but no `charactersIgnoringModifiers`, and is still a valid shortcut. `-[iTermShortcut isAssigned]`, which the main hotkey and the code that loads a profile's hotkeys use, accepts such a shortcut; this filter does not.

A smaller effect of the same kind: `-[iTermShortcut descriptor]` is nil for these shortcuts, so the warning that another profile already uses the hotkey never appears for them, for the main hotkey either.

**How to see it:** Seen by reading the code; not run. With the German keyboard layout selected, follow the steps above.

**Suggested fix:** Filter on `shortcut.isAssigned`, which is false for a row that was never recorded. Changing `-descriptor` to use the same test would also fix the missing warning, but it is compared with the descriptors of other profiles and needs a look at its other callers first.

**Found:** 2026-12-10, by the reviewer of the port of `iTermAdditionalHotKeyObjectValue`.

**Checked against the tree:** 2026-12-10, by reading the functions named above.
