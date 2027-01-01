# The pointer-binding editor may record a three-finger swipe as a three-finger click

**Where:** `sources/Settings/EventMonitorView.swift`. The view forwards `touchesBegan(with:)`, `touchesEnded(with:)` and `touchesCancelled(with:)` to its ThreeFingerTapGestureRecognizer, but not `touchesMoved(with:)`. The deleted EventMonitorView.m (before 7a9066164) did not either. PTYTextView.m (near line 1407) does forward it.

**What happens:** the recognizer rules out a tap when the fingers move, but it never hears about movement in this view. So in Settings > Profiles > Pointer, a quick three-finger swipe (under one second, with no click) in the binding editor may be recorded as a three-finger click.

**Why:** the missing `touchesMoved(with:)` forward.

**How to see it:** open the pointer-binding editor, then swipe quickly with three fingers on a trackpad without clicking. Seen by reading the code (by the reviewer of the ThreeFingerTapGestureRecognizer test commit); not reproduced.

**Suggested fix:** forward `touchesMoved(with:)` to the recognizer as PTYTextView does, and test with a fake touch event that movement cancels the tap in this view.

**Found:** 2027-01-01, by the reviewer of the ThreeFingerTapGestureRecognizer test commit.

**Checked against the tree:** 2027-01-01, by reading `EventMonitorView.swift` and `PTYTextView.m`.
