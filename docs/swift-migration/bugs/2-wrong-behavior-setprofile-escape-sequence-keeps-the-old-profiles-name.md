# The SetProfile escape sequence leaves a session with the old profile's name

**Waiting on the owner:** should the SetProfile escape sequence give a session that was never renamed the new profile's name, as Open Quickly's Change Profile now does? Programs and shell integrations that switch profiles (for example on ssh) may rely on the name staying.

**Where:** `-[PTYSession screenSetProfileToProfileNamed:]` (near line 18884 of `sources/PTYSession/PTYSession.m`), which calls `-setProfile:preservingName:YES`.

**What happens:** a session that uses profile B and was never renamed receives the SetProfile escape sequence (`OSC 1337 ; SetProfile=P ST`). The session takes P's settings and follows later edits to P, but its name stays “B”, so its title names a profile it no longer uses. Open Quickly's “Change current session's profile” gives such a session P's name and keeps only a name the user gave the session.

**Why:** with `preservingName:YES`, `setProfile:preservingName:adjustWindow:` copies the current profile's `KEY_NAME` into the new profile and skips `profileDidChangeToProfileWithName:`, whether or not the name was the session's own. `PTYSession.hasNameOfItsOwn` (in `PTYSession.swift`) answers that question: a session divorced from the shared profile it came from, with a name that differs from that profile's name, was renamed for itself alone.

**How to see it:** run `printf '\e]1337;SetProfile=P\a'` in a session with profile B: the session's settings change to P's and its name stays “B”. Seen by reading the code; not run.

**Suggested fix:** if the owner wants it, pass `self.hasNameOfItsOwn` as `preservingName`, with tests that send the sequence to an unrenamed session and a renamed one and check their names.

**Found:** 2026-12-03, by reading the other callers of `setProfile:preservingName:` while fixing the same behavior in Open Quickly's Change Profile.

**Checked against the tree:** 2026-12-03: `screenSetProfileToProfileNamed:`, `setProfile:preservingName:adjustWindow:` and `hasNameOfItsOwn`.
