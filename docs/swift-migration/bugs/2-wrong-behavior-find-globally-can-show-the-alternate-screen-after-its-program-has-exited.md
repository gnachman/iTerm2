# Closing the Find Globally window can show the alternate screen after its program has exited

**Where:** `sources/GlobalSearch/iTermGlobalSearchResult.swift`,
`iTermGlobalSearchResult.switchSessionToAlternateScreenIfNeeded(_:)` and
`restoreAlternateScreens(withAnnouncement:state:)`.

**What happens:** A session is running vim. The user clicks a result on the
main screen in the Find Globally window, goes to the terminal and quits vim,
and later closes the Find Globally window. The session switches to the
alternate screen although vim is gone, and the shell's output is drawn there.

The same happens if, after quitting vim, the user clicks vim's old result,
which is still listed, and then closes the window.

**Why:** The click switches the session to the main screen and records that
the alternate screen was showing. Nothing removes the record when the
program leaves the alternate screen, so closing the window restores a screen
that nobody uses any more. The session cannot tell from its own state: it
was already showing the main screen when vim exited.

**How to see it:** In a session, run `echo needle`, then open a file in vim.
Choose Edit > Find > Find Globally…, search for “needle”, click the result
from the shell prompt, quit vim in the terminal, and close the Find Globally
window. Seen by reading the code; not run in the app.

**Suggested fix:** Have the session remember that its program asked to leave
the alternate screen while the main one was showing, and skip the restore
then.

**Found:** 2026-12-11, while fixing the neighboring bug in which the second
click overwrote the record.

**Checked against the tree:** 2026-12-11 (the two methods above and
`-[PTYSession setShowAlternateScreen:announce:]`).
