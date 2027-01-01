# The window number keeps its old brightness after switching light and dark mode

**Where:** `-[iTermWindowShortcutLabelTitlebarAccessoryViewController updateTextColor]` in `sources/TerminalView/iTermWindowShortcutLabelTitlebarAccessoryViewController.m`. It sets the view’s alpha to 0.5 on a dark appearance and 1.0 otherwise, and only `-setIsMain:` calls it.

**What happens:** when the system switches between light and dark mode while a terminal window stays main, the window number in its title bar keeps the alpha of the old appearance (full brightness on dark, or dimmed on light) until the window loses and regains main status.

**Why:** nothing recomputes the alpha when the effective appearance changes.

**How to see it:** show the window number in the title bar, keep a terminal window main, and switch System Settings > Appearance between Light and Dark. Seen by reading the code, and `ModernTests/iTermWindowShortcutLabelTitlebarAccessoryViewControllerTests.swift` shows the alpha changes only through `-setIsMain:` (by the reviewer of the unit’s test commit); not run in the app.

**Suggested fix:** recompute the text color when the view’s effective appearance changes (for example from `-viewDidChangeEffectiveAppearance` on the view, or by observing `effectiveAppearance`), and test that changing `view.appearance` updates the alpha.

**Found:** 2027-01-01, by the reviewer of the test commit for iTermWindowShortcutLabelTitlebarAccessoryViewController.

**Checked against the tree:** 2027-01-01, by reading `iTermWindowShortcutLabelTitlebarAccessoryViewController.m`.
