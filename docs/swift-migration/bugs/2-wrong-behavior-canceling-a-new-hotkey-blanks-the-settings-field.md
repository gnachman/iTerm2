# Canceling the recording of a hotkey blanks the field in Settings, although the old hotkey is kept

**Waiting on the owner:** every place to fix is in `sources/Settings/`, which is reserved while another agent reworks the preferences UI (the owner, 2026-11-27).

In Settings, recording a common keystroke over an existing hotkey and then answering Cancel to the confirmation leaves the field looking empty.

**Where:** `HotkeyRecorderField.refresh(in:enabled:)` in `sources/Settings/Pages/KeysHotkeyPage.swift` (the hotkey for all windows, and a profile's main hotkey) and `LeaderField.refresh(in:enabled:)` in `sources/Settings/Pages/KeyBindingsPages.swift`, both in the new Settings window; in the classic one, the leader, the hotkey for all windows and the Open Quickly hotkey in `sources/Settings/KeysPreferencesViewController.m`.

**What happens:** Someone has a hotkey for all windows, opens Settings > Keys, clicks its field, presses Option-T and answers Cancel when asked whether they really want a common keystroke. The field says “Click to Set”, but the old hotkey is still stored and still works. The field stays empty until something refreshes it.

**Why:** These fields give the `iTermShortcutInputView` only the text of the hotkey, never the hotkey itself. The view saves its hotkey, which is nil, when recording starts, and puts nil back on Cancel, which also clears the text.

**How to see it:** Seen by reading the code; not run. Follow the steps above.

**Suggested fix:** Set the view's `shortcut`, which also sets its text, as the Additional Hotkeys sheet has done since 2026-12-11.

**Found:** 2026-12-11, by the reviewer of the fix for that sheet.

**Checked against the tree:** 2026-12-11, by reading the functions named above.
