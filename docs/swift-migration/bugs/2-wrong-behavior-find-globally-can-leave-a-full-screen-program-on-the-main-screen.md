# Closing the Find Globally window can leave a full-screen program's session showing the main screen

**Where:** `sources/GlobalSearch/iTermGlobalSearchResult.swift`,
`iTermGlobalSearchResult.switchSessionToAlternateScreenIfNeeded(_:)`.

**What happens:** A session is running a full-screen program such as vim, so
it shows the alternate screen. The user clicks a result in the Find Globally
window that is on the main screen, then one that is on the alternate screen,
and then closes the window. The session switches to the main screen although
vim is still running, and vim's output is drawn there.

**Why:** Revealing a result switches the session to the screen that holds it
and records which screen was showing, so that closing the window can switch
back. Each switch overwrites the record. The first click records the
alternate screen. The second click records the main screen, because the first
click had switched to it, and closing the window restores that.

**How to see it:** In a session, run `echo needle`, then open a file that
contains “needle” in vim. Choose Edit > Find > Find Globally…, search for “needle”,
click the result from the shell prompt, click the one from vim, and close the
window. Seen by reading the code; not run in the app. The unit test
`testRevealSwitchesToTheScreenThatHoldsTheResult` shows the record being
overwritten.

**Suggested fix:** Record the screen only if the session has no record yet.

**Found:** 2026-12-11, while porting `iTermGlobalSearchResult` to Swift.

**Checked against the tree:** 2026-12-11 (the method above,
`restoreAlternateScreens(withAnnouncement:state:)`, and the window
controller's `-windowWillClose:`).
