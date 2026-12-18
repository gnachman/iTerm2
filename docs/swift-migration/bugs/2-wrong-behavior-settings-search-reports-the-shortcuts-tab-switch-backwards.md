# Settings search reports the Shortcuts pane's inner tab switch backwards, so the highlight lingers for the wrong length of time

**Where:** `-[iTermShortcutsViewController searchableViewControllerRevealItemForDocument:forQuery:willChangeTab:]` in `sources/Settings/iTermShortcutsViewController.m`, near lines 45 and 51. Only the classic settings window has this pane; the new Settings window shows Actions and Snippets as pages of their own and is not affected.

**What happens:** when a settings search result for Actions or Snippets is chosen while the classic settings window already shows the Shortcuts pane, the method tells the window that the inner tab changed when it did not, and that it did not change when it did. The window uses that answer to decide how long to keep the search highlight (the dimmed scrim with a cutout around the list) before fading it: 2 seconds after a tab switch, 1 second otherwise. So:

- On the Snippets tab, choosing the Actions result switches to the Actions tab, but the highlight fades after 1 second instead of 2.
- On the Actions tab, choosing the Actions result switches nothing, but the highlight stays for 2 seconds instead of 1.

The same happens for the Snippets result with the tabs swapped. When the search also changes the outer pane (from General to Shortcuts, say), the outer switch already gives 2 seconds and the inner answer does not matter.

**Why:** the method sets `*willChangeTab` to whether the selected tab's identifier already equals the target's identifier, before it selects the target. That is the opposite of what the parameter means: every other implementation (`-[iTermPreferencesBaseViewController searchableViewControllerRevealItemForDocument:...]`, which returns `-revealControl:`'s “any tab selection changed”, and `-[iTermProfilePreferencesBaseViewController ...]`) reports YES when it changed the selection. `-[PreferencePanel delayToWaitForTabToSwitch:waitForInnerTabToSwitch:]` turns the answer into the delay. The line has read this way since the pane was added.

**How to see it:** Seen by reading the code; not run. In the classic settings window, open Shortcuts > Snippets, type “actions” in the search field and choose the Actions result; the highlight around the Actions list fades a second sooner than it does for a search that switches panes.

**Suggested fix:** compare with `!isEqualToString:` (or record the selected item before selecting and compare it after), in both branches, with a test that loads the settings window without showing it, selects one tab, reveals the other tab's document, and checks the flag.

**Found:** 2026-12-17, by reading the Shortcuts pane's search code.

**Checked against the tree:** 2026-12-17: iTermShortcutsViewController.m, PreferencePanel.m (`-revealDocument:switchingTabs:switchingInnerTabs:`, `-delayToWaitForTabToSwitch:waitForInnerTabToSwitch:`, `-fadeOutScrimAfterDelay:`), iTermPreferencesBaseViewController.m, and the new window's `ActionsPage` and `SnippetsPage` in sources/Settings/Pages/SettingsHostedEditor.swift.
