# The Python API refuses None for the underline color and the custom window title

**Waiting on the owner:** what None should mean for each key (remove the key so the default applies, or, for the underline color, the profile’s “no custom color” flag), and whether the app or the Python setters change.

**Where:** `Profile.async_set_underline_color` (and its light and dark variants) and `Profile.async_set_custom_window_title` in `api/library/python/iterm2/iterm2/profile.py` document None as a value. `_async_color_set(None)` sends the JSON string `"null"`, and the window title sends JSON `null`. `+[iTermProfilePreferences valueIsLegal:forKey:]` (`sources/Settings/iTermProfilePreferences.m`) refuses both: a color must be a color dictionary and the title a string.

**What happens:** the request is answered RequestMalformed on a session, and (since the fix for `1-crash-a-script-that-sets-a-profiles-tags-to-a-non-list-crashes-the-app`) on a shared profile. The Python library ignores the status, so the script believes it cleared the value; only the script console shows the refusal. Before that fix, on a shared profile the title’s null crashed the app at the next save of the profiles, and the color’s `"null"` was stored, which rendering ignored and the Settings color well asserts on.

**Why:** the Python setters’ None values have no representation the app accepts.

**How to see it:** seen by reading the code (by the reviewer of the fix for `1-crash-a-script-that-sets-a-profiles-tags-to-a-non-list-crashes-the-app`); not run.

**Suggested fix:** decide with the owner what None means for each key (remove the key so the default applies, or the profile’s “no custom color” flag for the underline color), and make the app accept that form or the Python setters send it. Test both targets.

**Found:** 2026-12-30, by the reviewer of the fix for `1-crash-a-script-that-sets-a-profiles-tags-to-a-non-list-crashes-the-app`.

**Checked against the tree:** 2026-12-30, by reading `profile.py` and `iTermProfilePreferences.m`.
