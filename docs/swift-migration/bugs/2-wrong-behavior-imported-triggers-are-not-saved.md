# Triggers imported by opening a .it2triggers file are lost when the app quits

**Waiting on the owner:** the fix would change `sources/Settings/TriggerController.m`, which is under the reserved prefix `sources/Settings/`.

**Where:** `+[TriggerController importTriggersFromFile:]` (near line 647 of `sources/Settings/TriggerController.m`) and `+addTriggers:toProfileWithGUID:inModel:` (near line 706), reached by opening a `.it2triggers` file (`-[iTermApplicationDelegate application:openFile:]`, near line 862 of `sources/AppKit/iTermApplicationDelegate.m`).

**What happens:** after the user opens a `.it2triggers` file and picks the profiles to import into, the triggers work in the running app, but they are never written to the user defaults. After quitting, the profiles' triggers are as they were before the import. If the user happens to change some other profile setting before quitting, that later save writes the whole profile list and the imported triggers survive by accident.

**Why:** `addTriggers:toProfileWithGUID:inModel:` puts the new array in the in-memory model with `-[ProfileModel setObject:forKey:inBookmark:]`, and `importTriggersFromFile:` then posts `kReloadAllProfiles`. Neither calls `-[ProfileModel flush]`, which is what writes the profile list to the user defaults. The normal paths do: when the triggers editor's sheet closes after an edit, `-[ProfilesAdvancedPreferencesViewController closeTriggersSheet]` calls `+[iTermProfilePreferences commitModel:]`, which flushes and then posts `kReloadAllProfiles`, and every other setting goes through `+setObject:forKey:inProfile:model:withSideEffects:`, which commits the same way when side effects are asked for.

**How to see it:** open a `.it2triggers` file holding a trigger with regex `^IMP_`, import it into the Default profile, check that it fires, quit with Cmd-Q, and read the profile's `Triggers` array from the user defaults: it has no `^IMP_` entry. Seen on a test VM on 2026-11-30 in a build of this tree and, identically, in a build of origin/master.

**Suggested fix:** after adding the triggers to the chosen profiles, commit the model as the other paths do (`[iTermProfilePreferences commitModel:model]`, or `[model flush]` before the existing notification), with a test that importing into a model leaves the triggers in that model's saved data.

**Not the same path:** the Import button in the triggers editor (Settings > Profiles > Advanced > Triggers > Edit, and the same editor under Edit Session) goes through `-importTriggersFromFileURL:` and the editor's delegate, and is saved when the sheet is closed with its Close button. From reading `-closeTriggersSheet` and `-triggerChanged:newValue:`, quitting with that sheet still open would lose the import and any other trigger edit made in the sheet; not run. The owner saw an import through that button lost once and saved once on 2026-12-01, and reproduced this bug's own path the same day.

**Found:** 2026-11-30, by hands-on QA of the ported trigger classes on a test VM.

**Checked against the tree:** 2026-11-30: `importTriggersFromFile:`, `addTriggers:toProfileWithGUID:inModel:`, `-[ProfileModel setObject:forKey:inBookmark:sideEffects:]`, `-setBookmark:atIndex:sideEffects:`, `-flush`, `+[iTermProfilePreferences commitModel:]`, and the editor's `-triggerChanged:newValue:` and `-closeTriggersSheet` in `ProfilesAdvancedPreferencesViewController.m`.
