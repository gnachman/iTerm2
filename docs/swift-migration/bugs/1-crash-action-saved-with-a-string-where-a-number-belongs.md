# An action saved with a string where a number belongs crashes the app at launch

**Where:** `-[iTermAction initWithDictionary:]` (`sources/Actions/iTermActionsModel.m`), called for every saved action by `-[iTermActionsModel init]`, for every action in an imported file by `iTermActionsEditingViewController`, and by the status bar's action component.

**What happens:** the initializer sends `intValue` to the dictionary's `version` and `action` and `unsignedIntegerValue` to its `escaping` and `applyMode` without checking what they are. `NSString` has `intValue` but not `unsignedIntegerValue`, so a dictionary whose `applyMode` (or, at version 2 and later, `escaping`) is a string raises an unrecognized-selector exception. When the dictionary is one of the saved actions in user defaults, the exception is raised while `MainMenu.xib` loads (the Actions menu controller reads the model in `awakeFromNib`), and the app dies on every launch until the setting is repaired by hand. Other wrong types (an array, say, for `action`) fail the same way.

**How a user gets there:** the app always writes numbers, so its own settings are safe. The routes are settings written from outside the app (a script or `defaults write`, whose brace syntax stores every number as a string), a settings file edited by hand, and Settings > Actions > Import with a JSON file that has, for example, `"applyMode": "0"`. The import path checks only that each element is a dictionary before calling the initializer.

**How to see it:** quit the app, then `defaults write <suite> Actions -array '{ action = 12; title = "T"; parameter = "x"; version = 1; applyMode = 0; }'` and launch. The app exits during nib loading with `-[__NSCFString unsignedIntegerValue]: unrecognized selector`, the stack running from `-[iTermAction initWithDictionary:]` through `-[iTermActionsModel init]` to `iTermActionsMenuController.awakeFromNib`.

**Suggested fix:** read each field through a checked cast (`[NSNumber castFrom:]`, `[NSString castFrom:]`), have the initializer return nil for a dictionary whose fields have the wrong types, and have the model skip such an entry when loading. The import path already reports an error for a nil action. Test first with a dictionary whose `applyMode` is a string.

**Found:** 2026-12-14, during hands-on QA of the `iTermActionsMenuController` port on a test VM, from test data written with `defaults write`.

**Checked against the tree:** 2026-12-14. The launch crash was seen on the VM with the stack above; the import route is from reading the code and was not run.
