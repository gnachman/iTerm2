# Canceling the recording of an additional hotkey blanks its row, although the old hotkey is kept

In a hotkey window's Additional Hotkeys sheet, recording a new key over an existing hotkey and then answering Cancel to the confirmation leaves the row looking empty.

**Where:** `-setObjectValue:` in `sources/Hotkey/iTermAdditionalHotKeyTableCellView.m`, together with `-becomeFirstResponder` and `-revert` in `sources/Infrastructure/Views/iTermShortcutInputView.m`.

**What happens:** Someone opens the sheet with an additional hotkey already set, clicks its row and presses Option-T. iTerm2 asks whether they really want to use a common keystroke as a hotkey, and they click Cancel. The row now says “Click to Set”, as if the hotkey were gone. The old hotkey is still stored and still works after the sheet closes.

**Why:** The table cell gives the input view only the text of the hotkey, never the hotkey itself. When recording starts, the input view saves its hotkey, which is nil, and on Cancel it puts nil back, which also clears the text.

**How to see it:** Seen by reading the code; not run. Follow the steps above.

**Suggested fix:** Have the cell set the input view's `shortcut`, which also sets its text. The cell records a new key by changing the same `iTermShortcut` object in place, so check that the saved one is not the object being changed, or save a copy.

**Found:** 2026-12-11, by the reviewer of the fix for additional hotkeys that use a dead key.

**Checked against the tree:** 2026-12-11, by reading the functions named above.
