# The Python API’s title function setter never works

**Waiting on the owner:** which wire format the title function setter should use: the two-string list the Python library sends, or the stored form the app reads.

**Where:** `Profile.async_set_title_function` in `api/library/python/iterm2/iterm2/profile.py` (near line 3591) sends `"Title Function"` as a list of two strings, `[display_name, identifier]`. The app validates `KEY_TITLE_FUNC` as a string (it is in the `string` type list near line 302 of `sources/Settings/iTermProfilePreferences.m`), and stores it as an `iTermTuple` plist, which Settings writes with `-setTuple:forKey:` (`sources/Settings/ProfilesGeneralPreferencesViewController.m`, near line 1494) and `PTYSession` reads with `+[iTermTuple fromPlistValue:]` (`sources/PTYSession/PTYSession.m`, near line 26376).

**What happens:** on a session the request is refused with RequestMalformed, because a list is not a string. On a shared profile it was stored as given until the fix for `1-crash-a-script-that-sets-a-profiles-tags-to-a-non-list-crashes-the-app`, and then made the session’s reader raise once Title Components was Custom; that fix refuses it too. So the documented setter has no working target, and the Python library does not report the refusal: only the script console shows it.

**Why:** the Python setter, the app’s validation and the app’s storage format disagree.

**How to see it:** seen by reading the code (by the reviewer of the fix for `1-crash-a-script-that-sets-a-profiles-tags-to-a-non-list-crashes-the-app`, checked by the orchestrator); not run.

**Suggested fix:** decide the wire format with the owner. Either the app accepts a two-string list for this key (validating it as such and converting it to the tuple plist Settings writes), or the Python setter sends what the app stores. Test both the session and the shared-profile path.

**Found:** 2026-12-30, by the reviewer of the fix for `1-crash-a-script-that-sets-a-profiles-tags-to-a-non-list-crashes-the-app`.

**Checked against the tree:** 2027-01-01 at 78a8589b7 (after tonight’s ports that touched `PTYSession.m` and `ProfilesGeneralPreferencesViewController.m`), by reading `iTermProfilePreferences.m` line 307, `ProfilesGeneralPreferencesViewController.m` line 1493 and `PTYSession.m` line 26371; unchanged.
