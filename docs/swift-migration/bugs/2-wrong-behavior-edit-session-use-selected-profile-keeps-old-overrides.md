# After Edit Session > Use Selected Profile, later edits to the chosen profile do not reach the session

**Waiting on the owner:** the fix would change `sources/Settings/ProfilesGeneralPreferencesViewController.m`, which is under the reserved prefix `sources/Settings/`. The owner said on 2026-12-04 that the prefix is still reserved and that the fix is to be coordinated with the session reworking `sources/Settings/` (either side may make it, so long as neither steps on the other's work). That session was asked on 2026-12-04 and has not answered yet; do not start the fix without its agreement.

**Where:** `-changeProfile:` in `sources/Settings/ProfilesGeneralPreferencesViewController.m` (near line 1124), reached from the Use Selected Profile button and from double-clicking a profile in that list; `-setProfilePreservingGuidWithGuid:fromProfile:overrides:` in `sources/Settings/Profiles/ProfileModel.m`; `reloadProfile` and `sessionProfileDidChange` in `sources/PTYSession/PTYSession.m`.

**What happens:** after the user picks profile B for a session that was using profile A, the session takes B's settings, but for every setting where A and B differ (font, zoom, colors, name and so on) the session treats B's value as a change made for this session alone. Later edits to those settings in B, in Settings > Profiles, never reach the session. Settings that A and B already shared do follow B.

**Why:** `-changeProfile:` replaces the session's own copy of its profile with B's contents and points that copy's original-profile GUID at B, then posts the reload notification. The session's window calls `-[PTYSession reloadProfile]`, which still has A as the profile the session follows, so `sessionProfileDidChange` compares the new copy with A and marks every key that differs as overridden. Only afterwards does `-[PTYSession setProfile:]` start following B. When B is edited later, `sharedProfileDidChange` skips the overridden keys. Switching with `-[PTYSession setProfile:preservingName:]`, as Automatic Profile Switching and Open Quickly do, makes B the followed profile before anything is compared.

**How to see it:** open Edit Session for a session using profile A, select profile B whose font size differs, and press Use Selected Profile. Then change B's font size in Settings > Profiles. The session keeps B's old font size. Seen by reading the code, and reproduced by the owner in the app on 2026-12-01 with these steps (it shows only for a setting where A and B already differ when the button is pressed). The browser onboarding's profile switch used the same model call and reload path and failed the same way in a test before it was fixed.

**Suggested fix:** have `-changeProfile:` switch the session through `-[PTYSession setProfile:preservingName:]`, keeping the Prevent Automatic Profile Switching override it applies today and the rule that keeps a name the user gave the session, with a test that edits B after the switch and expects the session to see it.

**Found:** 2026-11-30, while fixing the same bug in the browser onboarding's profile switch.

**Checked against the tree:** 2026-12-01, by reading `-changeProfile:`, `-setProfilePreservingGuidWithGuid:fromProfile:overrides:`, `-[PseudoTerminal reloadBookmarks]` and the session’s `reloadProfile` and `sessionProfileDidChange`.
