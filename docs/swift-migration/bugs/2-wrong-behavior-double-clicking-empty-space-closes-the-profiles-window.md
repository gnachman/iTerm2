# Double-clicking empty space closes the Profiles window

**Where:** `-[iTermProfilesWindowController profileTableRowSelected:]` in `sources/Settings/Profiles/iTermProfilesWindowController.m` (near line 462). It closes the window when “Close after opening” is on, whether or not anything was opened. `-[ProfileListView onDoubleClick:]` (near line 1106) calls it with no row check, and the list allows an empty selection.

**What happens:** with “Close after opening” on, double-clicking the empty area below the last row clears the selection, opens nothing (since 893d30dbc it beeps, as the New Tab and New Window buttons do with nothing selected), and closes the Profiles window.

**Why:** the close is not conditioned on a profile having been opened.

**How to see it:** open Profiles > Open Profiles, turn on “Close after opening”, and double-click below the last profile. Seen by reading the code (by the reviewer of the fix for `2-wrong-behavior-the-profiles-window-opens-n-squared-windows-for-n-selected-profiles-with-shift`); not run in the app.

**Suggested fix:** return early from the row action when nothing is selected (which also avoids the beep `_openBookmarkInTab:` gives), and test that an empty-selection double-click neither launches nor closes the window.

**Found:** 2027-01-01, by the reviewer of that fix.

**Checked against the tree:** 2027-01-01 at 893d30dbc (after the fix for N×N windows changed this method), by reading `iTermProfilesWindowController.m` lines 456 to 465 and `ProfileListView.m`.
