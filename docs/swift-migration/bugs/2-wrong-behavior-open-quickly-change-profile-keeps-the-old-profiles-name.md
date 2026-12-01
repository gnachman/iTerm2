# After Open Quickly's “Change current session's profile”, the session keeps the old profile's name

**Where:** `-[iTermOpenQuicklyWindowController openSelectedRow]`'s change-profile branch (near line 488 of `sources/OpenQuickly/iTermOpenQuicklyWindowController.m`), which calls `-[PTYSession setProfile:preservingName:YES]` (near line 18854 of `sources/PTYSession/PTYSession.m`).

**What happens:** a session that uses profile B and was never renamed is switched to profile P through Open Quickly (“/p P”). The session takes P's settings and follows later edits to P, but its name stays “B”, so its title names a profile it no longer uses. Keeping a name the user gave the session is reasonable; keeping the old profile's name, which the user never chose, is not.

**Why:** with `preservingName:YES`, `setProfile:preservingName:adjustWindow:` copies the current profile's `KEY_NAME` into the new profile dictionary and skips `profileDidChangeToProfileWithName:`, without asking whether that name was the session's own. Open Quickly always passes YES. The browser onboarding path already makes the distinction (`PTYSession+Browser.swift`, near line 238): it preserves the name only when the session is divorced and its name differs from the name of the shared profile it came from, and otherwise lets the session take the new profile's name. The key binding action Change Profile (near line 13562 of `PTYSession.m`) and the SetProfile escape sequence (`screenSetProfileToProfileNamed:`, near line 18839) also pass YES unconditionally and probably behave the same; they were not tried.

**How to see it:** open a session with profile B, choose Open Quickly, type “/p P” and pick P: the session's settings change to P's and its name stays “B”. Seen on a test VM on 2026-11-30 in a build of this tree; the code is the same in origin/master.

**Suggested fix:** in the Open Quickly branch, decide `preservingName` the way the browser onboarding path does (preserve only a name that differs from the originating shared profile's name), ideally through one shared helper that the key binding and escape sequence paths can use too. A test can switch an unrenamed session and a renamed one and check their names.

**Found:** 2026-11-30, by hands-on QA of browser sessions on a test VM.

**Checked against the tree:** 2026-12-01: the Open Quickly change-profile branch, `setProfile:preservingName:adjustWindow:`, `profileNameDidChangeTo:`, the profile switch in `PTYSession+Browser.swift`, and the other callers that pass `preservingName:YES`.
