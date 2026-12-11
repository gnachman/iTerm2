# No warning when a recorded hotkey is already another profile's additional hotkey

The warning that another profile already uses a hotkey looks only at the other profiles' main hotkeys, not at their additional ones.

**Where:** `-descriptorsForProfileHotKeysExcept:` in `sources/Hotkey/iTermHotKeyController.m`, near line 315.

**What happens:** Profile A has a hotkey window with F5 as an additional hotkey. Someone records F5 as the hotkey of profile B's window. No warning appears, and F5 then acts on both windows. If F5 were profile A's main hotkey, the warning would appear.

**Why:** The function builds its list from the key code and modifiers of each profile's main hotkey and its double-tapped modifier. It never reads the profile's list of additional hotkeys (`KEY_HOTKEY_ALTERNATE_SHORTCUTS`).

**How to see it:** Seen by reading the code; not run. Set up the two profiles above.

**Suggested fix:** Add the descriptor of each of the profile's additional hotkeys. `+[iTermShortcut shortcutsForProfile:]` already returns the main and the additional hotkeys that are assigned.

**Found:** 2026-12-11, by the reviewer of the fix for additional hotkeys that use a dead key.

**Checked against the tree:** 2026-12-11, by reading the function named above.
