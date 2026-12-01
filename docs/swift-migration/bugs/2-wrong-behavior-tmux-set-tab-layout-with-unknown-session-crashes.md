# Setting a tmux tab’s layout with an unknown session sizes the window to zero and crashes

**Where:** `-[PTYTab setTmuxSizesFromSplitTreeNode:]` in `sources/TerminalView/PTYTab.m`, near line 6533, reached from `-[iTermAPIHelper apiServerSetTabLayout:handler:]` (near line 3761 of `sources/API/iTermAPIHelper.m`); the crash is in `iTermTmuxLayoutBuilder.layoutString` in `sources/tmux/iTermTmuxLayoutBuilder.swift`, near line 221.

**What happens:** when the split tree an API client sends names a session GUID that is not in the tab, `-layoutBuilderNodeForSplitTreeNode:` returns nil and the layout builder is made with a nil root. Unless the window is full screen, tmux is then sent `setSize:` with 0 by 0, and asking the builder for its layout string stops the app in `it_fatalError`, because a builder with no root has no layout to describe.

**Why:** the API handler checks only that the requested tree has the tab’s shape (`iTermCheckSplitTreesIsomorphic` compares link kinds and counts, not session identifiers), and `-setTmuxSizesFromSplitTreeNode:` does not check the root before using it.

**How to see it:** by reading, not run. Send set-tab-layout for a tmux tab with the tab’s own tree but one session’s unique identifier changed and a different grid size.

**Suggested fix:** when the root is nil, send nothing to tmux and return an error to the API caller, with a test first.

**Found:** 2026-11-29, reading the callers of `iTermTmuxLayoutBuilder` for its port to Swift.

**Checked against the tree:** 2026-11-30, by reading `-setTmuxSizesFromSplitTreeNode:` and `-layoutBuilderNodeForSplitTreeNode:` in `PTYTab.m`, `iTermTmuxLayoutBuilder.swift`, and `iTermAPIHelper.m`.
