# Paths and other private text are written unredacted to the always-on retrospective log

**Waiting on the owner:** every remaining site is under `sources/Settings/`, which is reserved while another agent reworks the preferences UI (the owner, 2026-11-27). The sites wait for that rework, or for the owner to say who fixes them.

**Fixed outside `sources/Settings/` on 2026-12-05:** the `RLog` call sites found to put a path, host or user name, URL or web origin, command, title, terminal or program text, search query or profile name into the ring now use the redacting forms. The sites were found by reading every `RLog` call in `sources/` whose arguments were not plainly counts, flags, identifiers or enum values, and by the source scan in `RetrospectiveLogPrivacyTests` (`testNoRLogCallLogsAnUnredactedPrivateValue`), which fails for an unredacted profile name read with `KEY_NAME` or an argument whose name ends in path, directory, url, title, origin, command, host, query, filename or text, outside `sources/Settings/` and `sources/Logging/`. A private value in a variable with another name, or passed through a logging wrapper other than `RLog` itself, can still have been missed. The standard error of `op signin --raw`, which is process output rather than an error object and can name the account shorthand, sign-in address or email, is redacted like the other output of the 1Password tool (the orchestrator's call, which the owner may override). The list below was re-derived on 2026-12-05 by reading every `RLog` call with arguments under `sources/Settings/` and by running the scan's rules over that directory.

**Deliberately not redacted, by the owner's decision of 2026-12-05 (`decisions.md`); do not file these again:** error text (an error, its description or its message, logged in full even where it names a file or URL), workgroup and role names (“It is fine to log workgroup and role names”), and the descriptions of windows, tabs, `iTermGitPoller`, `iTermProfileHotKey`, `iTermFileDescriptorMultiClient`, `iTermWarning` and `URLAction`, which can show a title, a path or text from the terminal.

What follows is what is left.

**These sites wait for the Settings rework,** because `sources/Settings/` is reserved for another agent (`docs/swift-migration/reserved.md`). Line numbers are those of 2026-12-05. Each puts a value of the kind named into the ring unredacted when debug logging is off:
- `sources/Settings/ImportExport.swift` 56 (the path settings are exported to), 1176 (the path of a script being imported).
- `sources/Settings/Profiles/iTermDynamicProfileManager.m` 110 and 289 (the dynamic profile files and folders being watched), 323 (the folder being reloaded), 422 (a file name and its contents), 744 (a profile name), 881 (a file name), 920 (a profile dictionary).
- `sources/Settings/Profiles/ITAddressBookMgr.m` 897 (the text being finished, which can be a command or a path).
- `sources/Settings/SecureUserDefaults.swift` 557, 624, 628 and 639 (the paths of the secure settings files and their attributes, which include the owner's user name).
- `sources/Settings/iTermRemotePreferences.m` 265 (the URL settings are loaded from), 375 and 597 (the path settings are loaded from and saved to).
- `sources/Settings/iTermColorPresets.m` 34 (the path of an imported preset file), 116 (a preset's name and colors); lines of 2026-12-08, moved by one by the import the NSString(CommonAdditions) port added.
- `sources/Settings/NerdFontInstaller.swift` 166 (download and destination paths), 224 (a font file name).
- `sources/Settings/ProfilesGeneralPreferencesViewController.m` 557 (the URL of an icon).
- `sources/Settings/TriggerController.m` 1297 (an invalid trigger's dictionary, with its regular expression and parameter text; line of 2026-12-09).

**What happens:** `RLog` writes to an in-memory ring even when debug logging is off, and the last 10 MB of the ring is included in any debug log the user later creates and sends.

**Suggested fix:** the same as elsewhere: wrap each value in Swift's `\(redacted: value, or: placeholder)` or Objective-C's `RLogRedact(full, redacted)`; then drop the `Settings/` exception from the source scan in `RetrospectiveLogPrivacyTests`.

**Found:** 2026-12-03, by the reviewer of the day's fix that keeps directories, hosts and users out of the retrospective log; swept on 2026-12-04 and 2026-12-05.

**Checked against the tree:** 2026-12-05, by reading every `RLog` call in `sources/`. On 2026-12-08, after the night's closing checks, the two `sources/Settings/` files changed since then were read again: `iTermColorPresets.m` (lines moved, sites unchanged) and `TriggerController.m` (the site is still at 1282). On 2026-12-09, after the new Settings window landed, the named files it changed were read again: the computed login command in `ITAddressBookMgr.m` is now redacted and was removed from the list, the `TriggerController.m` site moved to 1297, and the `iTermRemotePreferences.m` sites are unchanged. The new Settings window's own files were not swept.
