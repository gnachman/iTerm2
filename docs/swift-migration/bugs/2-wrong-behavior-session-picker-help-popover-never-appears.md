# The session picker's help popover never appears

**Waiting on the owner:** which test VM may be used to find out why the popover does not show (run the inspector's session picker with logging), and should the missing word in the hint be fixed on its own first? The cause cannot be found from the source or from a unit test: the popover hangs off a menu bar status item and is shown just before an app-modal session starts, and a guessed fix (showing it on the next turn of the run loop, or `NSPopoverBehaviorApplicationDefined`) could not be shown failing before and passing after.

**Where:** `sources/API/iTermSessionPicker.m`, `-addStatusBarItem` (near line 83).

**What happens:** when the script console's inspector asks the user to pick a session, a red stop item is added to the menu bar and a small popover is meant to appear under it saying how to leave picking mode. The stop item appears and works, and picking works, but the popover is never shown: not at once, not after a pause, not when the pointer is over the item. The user is left without the hint. The hint's own text also has a word missing: “Click the stop icon exit picker mode without making a selection.” should read “Click the stop icon to exit picker mode…” (the key `SessionPicker.StopIconHint`, in the source and in every language's entry in the string catalog).

**Why:** not established. `-addStatusBarItem` creates the status item and, in the same pass, shows a transient popover relative to the item's button. One possibility, not checked, is that the button is not yet in a window on screen at that moment, so the popover has nothing to attach to; another is that a transient popover is dismissed at once because the app is not the active one while the menu bar item is being added.

**How to see it:** Scripts > Manage > Console, click the Inspector's crosshair, then the crosshair that picks a session. Picking mode starts (a green “Click to inspect” overlay and the red stop item in the menu bar) and no popover appears. Seen on a test VM on 2026-11-30 in a build of this tree and, identically, in a build of the commit it was branched from, so it is not caused by the port of `iTermHelpMessageViewController` (whose only user this is; that class therefore could not be checked in the running app).

**Suggested fix:** find out why the popover does not show (log whether `item.button.window` is nil when `showRelativeToRect:ofView:preferredEdge:` is called, and whether the popover closes immediately); if the button is not yet on screen, show the popover on the next turn of the run loop; consider `NSPopoverBehaviorApplicationDefined` so that it stays until picking ends. Fix the hint's wording in the same change, with its translations, or on its own first if the owner prefers (the wording is a certain defect and needs only the source default and every language's entry in `xcstrings/Localizable.xcstrings`).

**Found:** 2026-11-30, by hands-on QA of the ported `iTermHelpMessageViewController` on a test VM; the missing word was found the same day by a reviewer reading the port.

**Checked against the tree:** 2026-12-03: `-[iTermSessionPicker addStatusBarItem]` (near line 84, the popover shown near line 105) and its caller, unchanged since 2026-11-30, and the string's entry in the catalog, which still lacks the word. 2026-11-30: the same.
