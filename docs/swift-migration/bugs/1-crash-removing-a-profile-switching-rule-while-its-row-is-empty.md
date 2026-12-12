# Removing an automatic profile switching rule whose row is still empty crashes the new Settings window

In the new Settings window, adding a rule under Automatic Profile Switching and then clicking the remove button before typing anything can quit the app.

**Where:** `AutomaticSwitchingRulesEditor.removeRule()` in `sources/Settings/Pages/ProfilesAutomaticSwitchingPage.swift`, near line 238.

**What happens:** Click + to add a rule; its empty row opens for editing. Click − without typing. When the new row is the last one, the app stops with an index out of range.

**Why:** `removeRule()` checks the selected row against `rules.count`, then ends editing, then calls `rules.remove(at: row)`. Ending editing calls `commit(_:at:)` with the empty text, which beeps and removes the row itself. The index checked before is then past the end of the array. When the empty or repeated row is not the last one, no crash follows, but the rule after it is removed as well.

**How to see it:** Add a rule and click − at once. A crash report from a development build on 2026-12-10 at 22:00 shows `removeRule()` calling `Array.remove(at:)` out of range from a click on the buttons; that the row was empty is inferred from the code, not recorded in the report.

**Suggested fix:** Note the number of rules before ending editing, and after it remove the row only if the count is unchanged and the row is still in range. The classic settings edit these rules with their own code; the fix checks whether that editor has the same fault and fixes it there too if so.

**Found:** 2026-12-11, from the crash report.

**Checked against the tree:** 2026-12-11, by reading `removeRule()`, `commit(_:at:)` and `removeEmptyRules()`. On 2026-12-12 the owner ended the reservation of `sources/Settings/`, so the fix no longer waits on him.
