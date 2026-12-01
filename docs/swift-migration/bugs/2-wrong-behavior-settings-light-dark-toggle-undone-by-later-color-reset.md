# Toggling separate light and dark colors in Settings is undone when a program resets a color

**Decided by the owner:** 2026-11-28, “fix both”: fix colors set one at a time, and also make the preset escape sequence (`OSC 1337 ; SetColors=preset=<name>`, `-screenSelectColorPresetNamed:`) remember all three variants of each color it replaces, as the single-color path does, so that a reset gives the profile's colors whichever way the setting was toggled. Not yet done.

**Where:** `sources/PTYSession/PTYSession.m`: `-setEscapeSequenceProfileValues:baselineKeys:` near line 19469 (remembers the setting), `-screenResetColorWithColorMapKey:profileKey:dark:` near line 19353 (writes it back near line 19447), and `-updateColorBaselinesFromSharedProfile:toSharedProfile:` near line 6293, called from `-sharedProfileDidChange` (skips the setting).

**What happens:** a program sets a color with an escape sequence (for example the cursor color with OSC 12). While that color is in effect, the user turns “Use separate colors for light and dark mode” on or off for the session's profile in Settings. When the program later resets the color (OSC 112), the session goes back to the old setting, and from then on that session ignores the setting in the profile.

**Why:** when the escape sequence runs, the session remembers the profile's light and dark mode setting in `_preEscapeSequenceColors` next to the color it replaces. When the last remembered color is used up by a reset, the reset writes the remembered setting back through `-setSessionSpecificProfileValues:`. That value now differs from the edited profile, so the setting is marked as overridden for the session. A change to the shared profile updates the remembered colors in `-updateColorBaselinesFromSharedProfile:toSharedProfile:` but skips this setting, because `-isColorBaselineKey:` excludes it.

**How to see it:** shown by two failing tests on 2026-11-28 (kept outside the tree by the migration's orchestrator). In a test: set the cursor color through `screenSetColor`, change the setting in the session's shared profile and let the session reload, call `screenResetColor`, and expect the session to have the edited setting.

**Suggested fix:** when the shared profile changes, update the remembered setting too, or forget it when the profile's setting changes. The reset compares the remembered setting with the current one to decide how to restore the light and dark variants, so the fix needs care there.

**Found:** 2026-11-28, by the author and the reviewer of the fix for a color edited in Settings being undone by a later reset.

**Checked against the tree:** 2026-12-01, by reading the methods named above and `-screenSelectColorPresetNamed:` (near line 19623).

**Why one fix does not fit all cases:** the remembered setting does two jobs. The reset uses it to know which variants (base, Light, Dark) the remembered colors were captured in, and it is also the value written back after the last reset. A single-color escape remembers all three variants, so the value to write back can follow the profile. The preset escape (`-screenSelectColorPresetNamed:`) remembers only the variants of the format in use at the time; if the user then toggles the setting, the other variants have no remembered value and no reset can produce the profile's colors. Read from the code; the preset case was not run.
