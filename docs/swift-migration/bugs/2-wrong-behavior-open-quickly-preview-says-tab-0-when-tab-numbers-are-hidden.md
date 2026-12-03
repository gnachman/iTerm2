# Open Quickly's preview labels every session “Tab 0” when tab numbers are hidden

**Where:** `-[iTermOpenQuicklyWindowController previewDetailForSession:]` (near line 345 of `sources/OpenQuickly/iTermOpenQuicklyWindowController.m`).

**What happens:** the preview beside Open Quickly's list has a detail line of the form “Tab N · window title”. When the user has turned off tab numbers in the tab bar (the `HideTabNumber` setting), N is always 0, whichever tab the session is in, as in “Tab 0 · Default (-zsh)”. The window title part is correct: it is the title of the window that holds the session, which shows its selected tab, so it can name a different session.

**Why:** the label uses `tab.objectCount`, and `-[PTYTab objectCount]` (near line 1671 of `sources/TerminalView/PTYTab.m`) returns 0 when `kPreferenceKeyHideTabNumber` is on, because its job is to tell the tab bar what number to draw. The tab's real position is in `-[PTYTab tabNumber]`, which returns the stored count regardless of the setting (set from the tab's position by `assignTabObjectCounts` in `PseudoTerminal+TabNumbers.swift`).

**How to see it:** turn off tab numbers in the tab bar, open two tabs, open Open Quickly and highlight a session in the second tab: the preview says “Tab 0”. Seen on a test VM on 2026-11-30 (whose settings had `HideTabNumber` on) in a build of this tree and, identically, in a build of origin/master.

**Suggested fix:** use the tab's real number in `previewDetailForSession:` (`-tabNumber` is defined in `PTYTab.m` but not declared in `PTYTab.h`, so it would need declaring), with a test that the label names the tab's position with the setting on and off.

**Found:** 2026-11-30, by hands-on QA of browser sessions on a test VM (the session previewed was a browser session, but the label does not depend on that).

**Checked against the tree:** 2026-11-30: `previewDetailForSession:`, `-[PTYTab objectCount]`, `-tabNumber` and `-setObjectCount:`, `assignTabObjectCounts`, and the settings used on the test VM.
