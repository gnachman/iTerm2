# A color reset after a color preset escape sequence gives colors the profile does not show

**Waiting on the owner:** what should a reset (OSC 110, 111, 112 and the like) show after the preset escape sequence changed the session's separate light and dark colors setting: the colors the profile shows now, with the profile's setting put back, or something else? The options are listed below.

**Where:** `-screenSelectColorPresetNamed:` in `sources/PTYSession/PTYSession.m` (near line 19670), which remembers the profile's colors before a preset; `-screenResetColorWithColorMapKey:profileKey:dark:` (near line 19400), which puts them back and, after the last remembered color, puts back the setting; and `-hasRemainingColorBaselines`.

**What happens:** `OSC 1337 ; SetColors=preset=<name>` applies a color preset. A preset can turn separate light and dark colors on or off for the session (“Regular” has them, “Dark Background” does not). The session remembers only the color variants of the format in use before the preset, and remembers the setting. A later reset of one color restores only those variants, and the setting is put back only when no remembered color is left.

**Why the setting is never put back:** the preset changes colors no escape sequence can reset one at a time (bold, link, match, cursor text, underline, cursor guide, badge, tab), so their remembered values are never used up, `-hasRemainingColorBaselines` stays YES, and the session keeps the preset's setting for good.

**Scenarios** (from the review of an attempted fix, 2026-12-03):
- A: a profile with separate colors off, base cursor color only. A preset with separate colors (“Regular”) turns them on and writes the Light and Dark cursor colors. OSC 112 restores only the base key, so the session keeps drawing the preset's Light or Dark cursor color.
- A, mirrored: a profile with separate colors on and a preset without them (“Dark Background”). OSC 112 restores the Light and Dark keys and makes the base key from the Light baseline, so the session, now drawing from the base key, shows the profile's Light color in dark mode as well.
- B: remembering all three variants (the attempted fix) does not help while the setting stays changed. With separate colors off in the profile and on in the session, the reset puts the profile's Light value where the session reads it; for a profile with only base keys it removes the Light and Dark keys the preset wrote, and the session falls back to iTerm2's stock colors instead of the profile's.

**Options:**
1. Put the setting back once the colors the preset changed have all been reset, counting only colors an escape sequence can reset, or put it back on the first reset.
2. On a reset, write the color the profile displays into the variants the session reads under its current setting.
3. At least, never remove a Light or Dark key while the session's separate colors setting differs from its remembered one.

**How to see it:** by reading and by unit tests of the attempted fix (not kept); not run in the app. In a session whose profile has separate colors off, print `\e]1337;SetColors=preset=Regular\a`, then `\e]112\a`: the cursor keeps the preset's color.

**Found:** 2026-11-28, by the author and reviewer of an earlier color reset fix; the scenarios on 2026-12-03, by the reviewer of the fix for the Settings toggle route, which is fixed.

**Checked against the tree:** 2026-12-03: the three methods above.
