# The save panel never opens in the suggested directory the first time

**Where:** `iTermModernSavePanel.setDirectoryURL(_:)`, the `iTermDirectoryURLSetting` conformance near line 530 of `sources/OpenSavePanels/iTermModernSavePanel.swift`; reached from `+[NSSavePanel(iTerm) setDirectoryURL:onceForID:savePanel:]` in `sources/Categories/NSSavePanel+iTerm.m`.

**What happens:** `+setDirectoryURL:onceForID:savePanel:` is meant to suggest a directory the first time a kind of save panel is shown and then let the panel remember the user's choice. Four of its five callers pass an `iTermModernSavePanel`: Save Contents (`-[PTYTextView saveDocumentAs:]`), the context menu's image save (`-[PTYTextView contextMenu:saveImage:]`), the attributed string save (`AttributedStringSaver.save(defaultName:window:)`) and the screenshot panel's Save As. For all four the suggestion is thrown away: the panel opens wherever the system save panel last was, or the SSH file panel opens with no initial directory, and because the category has already recorded the identifier as used in the user defaults, the suggestion is never offered again. Only the terminal file download, which passes a plain `NSSavePanel`, gets its directory.

**Why:** the conformance's body is `_directoryURL = directoryURL`, and `directoryURL` is the computed property that returns `_directoryURL`, so it assigns the stored value to itself and ignores its `url` argument.

**How to see it:** seen by reading the code; not run. In a fresh user defaults domain, choose Save Contents (which sets `preferredSSHIdentity` to localhost, so `runSystem(window:handler:)` would apply a directory): the panel does not open in the Documents folder the code suggests.

**Suggested fix:** assign the argument, `_directoryURL = url`, with a test that the panel's `directoryURL` is the URL given. Check whether the callers that leave `preferredSSHIdentity` nil (the image save) should also see the directory in the system panel, since `runSystem(window:handler:)` applies it only for localhost; the SSH file panel gets it as `initialDirectory` either way (`makePanel`, near line 353).

**Found:** 2026-11-30, by reading the callers of `NSSavePanel(iTerm)` while preparing to port it to Swift.

**Checked against the tree:** 2026-11-30: `iTermModernSavePanel.swift` (the conformance, `directoryURL`, `runSystem(window:handler:)`, `makePanel`), `NSSavePanel+iTerm.m`, and the five callers of `setDirectoryURL:onceForID:savePanel:`.
