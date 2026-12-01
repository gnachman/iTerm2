# The Reload After Delay trigger's description ends with a stray parenthesis

**Where:** `sources/Triggers/ReloadBrowserTrigger.swift`, the `description` property (near line 11).

**What happens:** a Reload After Delay trigger describes itself as “Reload After Delay)”, with a closing parenthesis that has no opening one. A user sees this text when importing triggers: opening a `.it2triggers` file shows an alert that asks which profiles to import the triggers into and lists each trigger as “On “regex”, ” followed by the trigger's description (`+[TriggerController importDescriptionForTrigger:]`, `sources/Settings/TriggerController.m`, near line 659).

**Why:** the string literal is `"Reload After Delay)"`; the trigger's `title`, a few lines below, is `"Reload After Delay"` without the parenthesis.

**How to see it:** seen by reading the code; not run. Importing a `.it2triggers` file holding a ReloadBrowserTrigger with regex `x` should list “On “x”, Reload After Delay)” in the alert.

**Suggested fix:** drop the parenthesis in `ReloadBrowserTrigger.swift` and pin the text with a test of `description`. The string is not localized, like most other trigger descriptions, so no translation changes.

**Found:** 2026-12-01, by reading the trigger descriptions next to the Annotate trigger's.

**Checked against the tree:** 2026-12-01: `ReloadBrowserTrigger.swift` (`description` and `title`) and `+[TriggerController importDescriptionForTrigger:]`.
