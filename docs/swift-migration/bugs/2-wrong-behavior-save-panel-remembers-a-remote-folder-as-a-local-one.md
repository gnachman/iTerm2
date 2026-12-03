# A save panel remembers a folder on a remote host as a local folder

**Where:** `-[iTermSavePanel accept:]` near line 219 of `sources/OpenSavePanels/iTermSavePanel.m`, which stores `[savePanel.item.filename stringByDeletingLastPathComponent]` under `kInitialDirectoryKey`; read back by `+newSavePanelWithOptions:identifier:initialDirectory:defaultFilename:allowedFileTypes:delegate:` near line 81 of the same file, which gives it to `iTermModernSavePanel` as a local file URL.

**What happens:** after a save over SSH (for example Save Contents to `/home/bob/out.txt` on a remote host, chosen in the SSH file panel), the next save panel of the same kind is given `/home/bob` as its directory with no host. With `preferredSSHIdentity` set to localhost (Save Contents, the profile, arrangement and recording exports), `iTermModernSavePanel.applyDirectory(toSystemPanel:)` hands that path to the local `NSSavePanel`, which ignores it if it does not exist and otherwise opens a local folder that happens to have the same path. The remote host is lost, so the user is not taken back to where they saved.

**Why:** `iTermSavePanelItem` knows its host, but `-accept:` stores only the path. Until the fix of 2026-12-03 (`2-wrong-behavior-modern-save-panel-ignores-the-suggested-directory`) the stored folder was never applied, because `iTermModernSavePanel`'s `directoryURL` setter dropped its argument; that fix makes this reachable.

**How to see it:** seen by reading the code; not run. Save Contents to a folder on a remote host through the SSH file panel, then choose Save Contents again: the local save panel is given the remote path.

**Suggested fix:** store the host with the folder and apply the folder only when the panel opens for that host (the SSH file panel's `initialDirectory` for a remote host, the system panel for localhost), or store nothing for a remote save. Whether to remember remote folders at all is a behavior choice.

**Found:** 2026-12-03, by the night's reviewer of the save panel directory fix (round 1 on 2026-12-02 raised it too).

**Checked against the tree:** 2026-12-03: `iTermSavePanel.m` (`-accept:`, `+newSavePanelWithOptions:...`), `iTermModernSavePanel.swift` (`applyDirectory(toSystemPanel:)`, `makePanel`).
