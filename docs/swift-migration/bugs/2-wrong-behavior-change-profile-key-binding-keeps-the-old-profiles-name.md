# The Change Profile key binding action leaves a session with the old profile's name

**Where:** the `KEY_ACTION_SET_PROFILE` case of `-[PTYSession reallyPerformKeyBindingAction:event:]` (near line 13596 of `sources/PTYSession/PTYSession.m`), which calls `-setProfile:preservingName:YES`.

**What happens:** a session that uses profile B and was never renamed is switched to profile P by a key bound to the Change Profile action. The session takes P's settings and follows later edits to P, but its name stays “B”, so its title names a profile it no longer uses. Open Quickly's “Change current session's profile” gives such a session P's name and keeps only a name the user gave the session, so the two ways of switching a profile by hand disagree.

**Why:** with `preservingName:YES`, `setProfile:preservingName:adjustWindow:` copies the current profile's `KEY_NAME` into the new profile and skips `profileDidChangeToProfileWithName:`, whether or not the name was the session's own. `PTYSession.hasNameOfItsOwn` (in `PTYSession.swift`) answers that question: a session divorced from the shared profile it came from, with a name that differs from that profile's name, was renamed for itself alone. Open Quickly and the browser onboarding switch pass it as `preservingName`.

**How to see it:** bind a key to Change Profile with profile P, open a session with profile B, press the key: the session's settings change to P's and its name stays “B”. Seen by reading the code; not run.

**Suggested fix:** pass `self.hasNameOfItsOwn` as `preservingName`, with tests that switch an unrenamed session and a renamed one and check their names. `-changeProfileInArrangement` (near line 26940) also passes YES, but it reapplies the profile an arrangement already names for the session, so keeping the name there is arguably intended.

**Found:** 2026-12-03, by reading the other callers of `setProfile:preservingName:` while fixing the same behavior in Open Quickly's Change Profile.

**Checked against the tree:** 2026-12-03: the `KEY_ACTION_SET_PROFILE` case, `changeProfileInArrangement`, `setProfile:preservingName:adjustWindow:` and `hasNameOfItsOwn`.
