# iterm2.move_tab_to_window() fails with “No such tab” when a key binding invokes it

**Where:** `iTermMoveTabToWindowBuiltInFunction.register()` in `sources/Language/BuiltInFunctions/iTermMoveTabToWindowBuiltInFunction.swift` (near line 16), whose `tab_id` default is the variable `id`; `-[iTermBuiltInFunctions callFunctionWithName:namespace:parameters:scope:sideEffectsAllowed:completion:]` in `sources/Language/iTermBuiltInFunctions.m` (near line 295), which fills defaults from the caller's scope; and the `KEY_ACTION_INVOKE_SCRIPT_FUNCTION` case of `-[PTYSession performKeyBindingAction:event:]` (near line 13703 of `sources/PTYSession/PTYSession.m`), which passes the session's scope.

**What happens:** a key binding (or any other “Invoke Script Function” site that evaluates in a session's scope) set to `iterm2.move_tab_to_window()` shows “Key Binding Function Call Failed” with “No such tab” instead of moving the tab to a new window. The user cannot work around it by naming the tab: the function declares no arguments, so `iterm2.move_tab_to_window(tab_id: tab.id)` is rejected as a call to an unregistered function. The function works when invoked in a tab's scope, which is what the Python library's `Tab.async_move_to_window()` does.

**Why:** the function takes `tab_id` only as a default, from the variable path `id` (`iTermVariableKeyTabID`). In a tab's scope `id` is the tab's ID, but in a session's scope `id` is the session's ID (`iTermVariableKeySessionID` is also `id`), so `-[iTermController tabWithID:]` finds no tab. Before the “No such tab” check was corrected on 2026-11-28 the same call reported “Tab has no window”, so the call has never worked from a key binding.

**How to see it:** add a global key binding with the action Invoke Script Function and the call `iterm2.move_tab_to_window()`, open a window with two tabs, and press the key. Seen on a test VM on 2026-11-30 in a build of this tree; the code is the same in origin/master.

**Suggested fix:** a session's scope reaches its tab's ID as `tab.id` (`iTermVariableKeySessionTab` is `tab`, which holds the tab's variables), and a tab's scope has no `tab` variable, so `tab.id` resolves only from a session. Add a second default, for example `"session_tab_id": "tab.id"`, and use it in preference to `tab_id` when it is present; or, when no tab has the given ID, look for a session with that ID and use its tab. Consider also declaring `tab_id` as an optional argument so callers can name a tab. Tests can call the function with a session scope and with a tab scope.

**Found:** 2026-11-30, by hands-on QA of built-in functions through key bindings on a test VM.

**Checked against the tree:** 2026-12-01: `iTermMoveTabToWindowBuiltInFunction.swift`, the default-filling and argument matching in `iTermBuiltInFunctions.m`, the variable keys in `sources/Language/iTermVariables.m`, and the key binding case in `PTYSession.m`.
