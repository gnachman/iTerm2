# Paths and other private text are written unredacted to the always-on retrospective log

**Waiting on the owner:** every remaining site is under `sources/Settings/`, which is reserved while another agent reworks the preferences UI (the owner, 2026-11-27). The sites wait for that rework, or for the owner to say who fixes them.

**Fixed outside `sources/Settings/` on 2026-12-05:** the `RLog` call sites found to put a path, host or user name, URL or web origin, command, title, terminal or program text, search query or profile name into the ring now use the redacting forms. The sites were found by reading every `RLog` call in `sources/` whose arguments were not plainly counts, flags, identifiers or enum values, and by the source scan in `RetrospectiveLogPrivacyTests` (`testNoRLogCallLogsAnUnredactedPrivateValue`), which fails for an unredacted profile name read with `KEY_NAME` or an argument whose name ends in path, directory, url, title, origin, command, host, query, filename or text, outside `sources/Settings/` and `sources/Logging/`. A private value in a variable with another name, or passed through a logging wrapper other than `RLog` itself, can still have been missed. The standard error of `op signin --raw`, which is process output rather than an error object and can name the account shorthand, sign-in address or email, is redacted like the other output of the 1Password tool (the orchestrator's call, which the owner may override). The list below was re-derived on 2026-12-05 by reading every `RLog` call with arguments under `sources/Settings/` and by running the scan's rules over that directory.

**Deliberately not redacted, by the owner's decision of 2026-12-05 (`decisions.md`); do not file these again:** error text (an error, its description or its message, logged in full even where it names a file or URL), workgroup and role names (“It is fine to log workgroup and role names”), and the descriptions of windows, tabs, `iTermGitPoller`, `iTermProfileHotKey`, `iTermFileDescriptorMultiClient`, `iTermWarning` and `URLAction`, which can show a title, a path or text from the terminal.

What follows is what is left.

**Not private, by the owner's decision of 2026-12-09; do not file these again:** file and folder paths, the user's own user name, and trigger regular expressions (“I don’t think paths or the user’s own username should be considered sensitive. Trigger regexes are borderline but I’d let those be logged as well.”). That removed from this list the sites that log only a path or file name (`ImportExport.swift`, `SecureUserDefaults.swift`, `NerdFontInstaller.swift`, the watch and reload sites of `iTermDynamicProfileManager.m`, the path sites of `iTermRemotePreferences.m` and `iTermColorPresets.m`) and the invalid trigger's dictionary in `TriggerController.m`. Sites outside `sources/Settings/` that were given the redacting forms for a path or user name on 2026-12-05 were left as they are; the owner has not asked for them to be changed back. The source scan in `RetrospectiveLogPrivacyTests` is now stricter than this decision for names ending in path, directory or filename.

**These sites wait for the Settings rework,** because `sources/Settings/` is reserved for another agent (`docs/swift-migration/reserved.md`). Line numbers are those of 2026-12-05. Each puts a value of the kind named into the ring unredacted when debug logging is off:
- `sources/Settings/Profiles/iTermDynamicProfileManager.m` 422 (a file's contents, with its name), 744 (a profile name), 920 (a profile dictionary).
- `sources/Settings/Profiles/ITAddressBookMgr.m` 897 (the text being finished, which can be a command).
- `sources/Settings/iTermRemotePreferences.m` 265 (the URL settings are loaded from).
- `sources/Settings/iTermColorPresets.m` 116 (a preset's name and colors); line of 2026-12-08.
- `sources/Settings/ProfilesGeneralPreferencesViewController.m` 557 (the URL of an icon).

**What happens:** `RLog` writes to an in-memory ring even when debug logging is off, and the last 10 MB of the ring is included in any debug log the user later creates and sends.

**Suggested fix:** the same as elsewhere: wrap each value in Swift's `\(redacted: value, or: placeholder)` or Objective-C's `RLogRedact(full, redacted)`; then drop the `Settings/` exception from the source scan in `RetrospectiveLogPrivacyTests`.

**Found:** 2026-12-03, by the reviewer of the day's fix that keeps directories, hosts and users out of the retrospective log; swept on 2026-12-04 and 2026-12-05.

**Checked against the tree:** 2026-12-05, by reading every `RLog` call in `sources/`. On 2026-12-08, after the night's closing checks, the two `sources/Settings/` files changed since then were read again: `iTermColorPresets.m` (lines moved, sites unchanged) and `TriggerController.m` (the site is still at 1282). On 2026-12-09, after the new Settings window landed, the named files it changed were read again: the computed login command in `ITAddressBookMgr.m` is now redacted and was removed from the list, the `TriggerController.m` site moved to 1297, and the `iTermRemotePreferences.m` sites are unchanged. The new Settings window's own files were not swept.
