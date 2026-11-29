# After the browser onboarding switches a session's profile, the session keeps following the old profile

**Where:** `browserViewControllerOnboardingSwitchToProfile` in `sources/PTYSession/PTYSession+Browser.swift`; `reloadProfile`, `sharedProfileDidChange` and `sessionProfileDidChange` in `sources/PTYSession/PTYSession.m`.

**What happens (by reading, not run):** the onboarding gives the session's divorced copy the contents of the new profile B through `setProfilePreservingGuidWithGuid`, so its `KEY_ORIGINAL_GUID` names B, but the session's `_originalProfile` stays the old profile A. `reloadProfile` then goes on following A: edits to A merge into the B-based copy for keys not overridden, edits to B never reach the session, and most keys count as overridden because they are compared with A.

**Suggested fix:** switch through the same route as Edit Session > Use Selected Profile (`setProfile:preservingName:adjustWindow:`), with a test first that edits B after the switch and expects the session to see it.

**Found:** 2026-11-28, by a reviewer reading the write path of the browser profile observer change.

**Checked against the tree:** 2026-11-28, by reading only.
