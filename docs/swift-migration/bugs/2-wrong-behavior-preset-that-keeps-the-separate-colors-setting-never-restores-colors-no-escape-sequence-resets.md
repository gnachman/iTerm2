# A color preset that keeps the separate colors setting leaves colors that no escape sequence resets for good

**Waiting on the owner:** after a color preset escape sequence that does not change the session's separate light and dark colors setting, should resetting every color a program can reset (OSC 104, 110, 111, 112, 117 and 119) also put back the profile's bold, link, match, cursor text, underline, cursor guide and badge colors, as it now does after a preset that changes the setting? Or should those colors keep the preset's values, as today?

**Where:** `sources/PTYSession/PTYSession.m`, `-screenSelectColorPresetNamed:` and `-screenResetColorWithColorMapKey:profileKey:dark:`. The restore of the colors a preset wrote happens only in `-resetColorWithBaseKey:separateColorsBaseline:dark:`, which runs only while the session's setting differs from the remembered one.

**What happens:** `OSC 1337 ; SetColors=preset=<name>` writes every color of the preset and remembers the profile's values. Each reset escape sequence puts back one of the ANSI colors or the foreground, background, cursor, selection or selected text color. No escape sequence resets bold, link, match, cursor text, underline, cursor guide or badge one at a time. After a preset that changes the setting (for example “Regular” on a profile with separate colors off), the last reset now puts back the setting and every color the preset wrote, so the session looks like the profile. After a preset that keeps the setting (for example “Regular” on a profile with separate colors on), the resets put back only their own colors, and the session keeps the preset's bold, link and the others for good. A second preset that puts the setting back (“Regular” then “Dark Background” on a profile with separate colors off) and turning the setting on in Settings while the preset's colors are in effect end the same way, because the session's setting then matches the remembered one.

**How to see it:** by reading. The test `ColorPresetResetSeparateColorsTests/testResettingAfterAPresetThatKeepsTheSetting` checks only the colors a program can reset.

**Found:** 2026-12-04, by the reviewer of the fix that puts back the separate colors setting after a preset.

**Checked against the tree:** 2026-12-04, by reading.
