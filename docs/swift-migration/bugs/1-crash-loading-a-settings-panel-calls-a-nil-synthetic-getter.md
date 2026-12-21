# Loading a settings panel can crash by calling a nil synthetic getter

**Where:** `-[iTermPreferencesBaseViewController syntheticObjectForKey:]` in `sources/Settings/iTermPreferencesBaseViewController.m`, reached from the observer block of the Automatic checkbox in `-[GeneralPreferencesViewController defineMaximumConcurrentTokenExecutionsControls]` in `sources/Settings/GeneralPreferencesViewController.m`.

**What happens:** the app crashes reading address 0x10 (a call through a nil block). The stack, the same in every report:

- `-[PreferencePanel window]` posts `kPreferencePanelDidLoadNotification`.
- `-[PreferenceInfo preferencePanelDidLoad:]` runs the Automatic checkbox's `observer`, which calls `[weakSelf updateValueForInfo:sliderInfo]`.
- `-updateValueForInfo:` calls `-floatForKey:`, which finds the slider's key in `_keysWithSyntheticGetters` and calls `-syntheticObjectForKey:`.
- `-syntheticObjectForKey:` calls `[self infoForKey:key].syntheticGetter()`. `-infoForKey:` searches `_keyMap` and returns nil, so the getter is nil.

**Why `-infoForKey:` returns nil (read from the code, not yet proved by a test):** the notification is posted with no object filter, so every live `PreferenceInfo` with an observer hears every panel's load. `-preferencePanelWillClose:` empties `_keyMap` in a block dispatched to the main queue, but never empties `_keysWithSyntheticGetters`. A General view controller whose panel has closed, and whose Automatic checkbox's `PreferenceInfo` is still alive when another panel loads, therefore asks an empty `_keyMap` for the slider's info. What keeps that `PreferenceInfo` alive after `_keyMap` is emptied has not been found; the observer block holds the slider's info strongly, which keeps the slider's info alive but not the checkbox's.

**Whether a user can hit it:** not established. It needs a closed panel's checkbox info to outlive the emptying of `_keyMap` and then any settings panel (the classic window, the new Settings window, Edit Session) to load. In the test suite it happens when one test host builds several panels in a row.

**Seen:** three times on 2026-12-20, all in sanitizer runs of the whole suite, never in the plain whole suite:

- The thread run after the night, 07:45, in a crash report whose stack is the one above.
- The same thread run's second attempt, 08:08 (a crash report of the test host; its stack was not read).
- A combined run by day, 15:55, in `SettingsKeysGeneratorTests.testTypesSuitTheirControls`, which had passed in the other runs of the day.

**Cost to the migration:** after the crash, xcodebuild waited over seven minutes for the system's crash report before it started a new test host, longer than the stall watchdog's 420 seconds, so the run was recorded as a stall and the closing checks failed.

**A fix would at least:** make `-syntheticObjectForKey:` and `-setSyntheticValue:forKey:` tolerate a missing info or block, and stop a closed panel's infos from answering another panel's load (filter the notification by panel, or empty the two key sets with `_keyMap`). The test should fail first for the bug's reason: build a panel, close it, let the main queue run, then load a second panel while the first panel's General view controller is alive.

**Found:** 2026-12-20, reading why the closing checks stalled.

**Checked against the tree:** 2026-12-20, by reading and from the sanitizer report and the crash report.
