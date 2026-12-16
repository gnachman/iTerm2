# A script's poly-modal alert crashes the app when a combo box item or checkbox default has the wrong type

**Where:** `iTermGetPolyModalAlertBuiltInFunction.addComboBox(items:defaultItem:stackViews:polyModalItems:)` and `iTermGetPolyModalAlertBuiltInFunction.integerValue(of:)`, called from `addAccessory(to:...)` (`sources/Language/BuiltInFunctions/iTermAlertBuiltInFunction.swift`), for `iterm2.get_poly_modal_alert`.

**What happens:** the registry checks only that `comboboxItems` and `checkboxDefaults` are arrays, not what they hold. A combo box item that is not a string, or a checkbox default that is neither a number nor a string (a null, a list, a dictionary), ends the whole app with `it_fatalError` in those two functions, closing every window and session. Before the code moved to Swift the same inputs raised an unrecognized-selector exception (`isEqualToString:` and `integerValue`) that nothing caught, and the app registers `NSApplicationCrashOnExceptions`, so it crashed the same way.

**How a user gets there:** a Python script that builds the alert with `iterm2.PolyModalAlert`, for example `alert.add_combobox([8080, 8081])` to offer port numbers, or `alert.add_checkboxes(["A"], [None])`. Python does not enforce the `str` and `int` hints, and `async_run` sends the lists with `json.dumps`, so the numbers arrive as numbers and `None` as a null. A script that calls `iterm2.get_poly_modal_alert` through `async_invoke_function` with an array literal reaches it the same way.

**How to see it:** seen by reading the code and by probing the Objective-C calls with each element type; not run in the app.

**Suggested fix:** check the element types in the registered block before showing anything, and complete with an `NSError` in the `iTermPolyModalAlertError` domain, as the check that the checkbox and default counts match already does. Test first with a number as a combo box item and a null as a checkbox default, each expecting the error.

**Found:** 2026-12-16, while porting `iTermAlertBuiltInFunction` to Swift, by probing what each array element type did in the Objective-C.

**Checked against the tree:** 2026-12-16, `iTermAlertBuiltInFunction.swift` as ported and `api/library/python/iterm2/iterm2/alert.py`.
