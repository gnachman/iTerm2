# The Python API documents the badge’s maximum size in points, but the app uses a fraction

**Waiting on the owner:** whether to change the Python API's documented type and meaning for these two settings.

**Where:** `api/library/python/iterm2/gen_profile.py` (near line 882, `badge_max_width` and `badge_max_height`) types both as `int` and says “The value is in points.”, and the generated `api/library/python/iterm2/iterm2/profile.py` repeats it (`set_badge_max_width` near line 2546, `async_set_badge_max_width` near line 5740, the getter near line 9300, and the same for the height). The app stores a fraction of the session’s size: the badge sheet writes `MIN(0.95, percent / 100.0)` (`sources/Settings/iTermBadgeConfigurationWindowController.m`, near line 387), and `-[iTermBadgeLabel maxSize]` (`sources/Drawing/iTermBadgeLabel.m`, near line 145) clamps the value to between 0.01 and 1 (width) or 0 and 1 (height) and multiplies it by the session’s size.

**What happens:** a script that follows the documentation, for example `await profile.async_set_badge_max_width(200)`, gets a badge as wide as the whole session; a value of 0 makes it as narrow as allowed. The right and top margins really are in points, so only the two sizes are wrong.

**Why:** the schema entries were written as points; the app has used a fraction since the badge sheet was added.

**How to see it:** seen by reading the code (by the reviewer of the fix for `2-wrong-behavior-the-api-refuses-badge-font-and-size-settings-on-a-session`, checked by the orchestrator); not run. Once that fix lands, sessions accept the setter too, not only shared profiles.

**Suggested fix:** in `gen_profile.py`, type both as `float` and document them as a fraction of the session’s width or height, from 0 to 1 (the Settings sheet caps it at 0.95); regenerate with `make iterm2/profile.py`. Changing a type hint is a change to the Python API’s documented interface, so check it with the owner.

**Found:** 2026-12-30, by the reviewer of the fix for `2-wrong-behavior-the-api-refuses-badge-font-and-size-settings-on-a-session`.

**Checked against the tree:** 2026-12-30, by reading `gen_profile.py`, `profile.py`, `iTermBadgeConfigurationWindowController.m` and `iTermBadgeLabel.m`.
