# Canceling a status bar component's configuration keeps the edits

**Where:** `-[iTermStatusBarSetupKnobsViewController viewWillDisappear]` and `-commit` in `sources/StatusBar/Setup/iTermStatusBarSetupKnobsViewController.m`, shown by the Configure Component sheet (`iTermStatusBarSetupConfigureComponentWindowController`).

**What happens:** in Settings > Profiles > Session > Configure Status Bar, select a component, choose Configure Component, change a knob (for example a spacer's width or an interpolated string's text) and press Cancel. The change is kept: `-viewWillDisappear` calls `-commit`, which writes every knob's value into the component whichever button closed the sheet. After Cancel the Configure Component button also stays disabled until the selection changes.

**Expected:** Cancel discards the edits made in the sheet and leaves the button usable.

**Found:** 2026-12-19, in a hands-on smoke test on a test VM of the status bar classes ported that week. The knobs view controller is still Objective-C and no port changed this behavior; the ported window controller and knob view controllers match the Objective-C they replaced.

**Checked against the tree:** 2026-12-19, by reading `-viewWillDisappear` and `-commit`; not compared against a build from before the ports.
