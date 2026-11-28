# A browser session whose profile is deleted falls back to default settings

**Waiting on the owner:** the fix is in a file under the reserved prefix; he allowed one fix there, for the crash, and has not been asked about this one.

**Where:** `sources/Settings/iTermProfilePreferenceObserver.swift` and its readers in the browser: `iTermBrowserTriggerHandler`, `iTermBrowserExtensionManager`, `iTermBrowserManager` and `iTermBrowserViewController`.

**What happens:** if the user deletes the profile of an open browser session in Settings, the session keeps running but reads each setting's default from then on. A trigger that was loaded before the deletion still fires, with interpolated strings treated as off even if the profile had them on. At the next change to the extensions folder, every extension in that session is deactivated, because the list of active extensions reads as empty. “Reveal extensions directory” shows the shared default folder, which may not be the one the session loaded from. Nothing is written or deleted in the shared folder.

**Why:** a terminal session keeps a private copy of its profile (`_profile` in `PTYSession`; `-reloadProfile` logs that the shared profile is gone and keeps the copy). A browser session has no copy. Its observer looks the profile up in the shared model by GUID on every read, and nothing tells the session that the profile was deleted. Until the crash described below was fixed, the first such read stopped the app.

**How to see it:** seen by reading the code; not run. Open a browser session, delete its profile in Settings, and let a trigger match or change the extensions folder.

**Suggested fix:** have the observer remember the last profile it found and fall back to it when the model no longer has one, as a terminal session does.

**Found:** 2026-11-27, in the review of the fix for the crash when the observed profile is missing. That fix makes the reads return defaults instead of stopping the app.

**Checked against the tree:** 2026-11-27, by reading the observer and each reader. The file is under `sources/Settings/`, which is reserved while another agent reworks it, so a fix waits for the owner.
