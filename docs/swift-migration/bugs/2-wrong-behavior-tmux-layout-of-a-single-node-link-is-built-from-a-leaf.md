# Setting a tmux tab’s layout from a split tree mishandles a node with a single link

**Where:** `-[PTYTab layoutBuilderNodeForSplitTreeNode:]` in `sources/TerminalView/PTYTab.m`, near line 6500, and `-layoutBuilderLeafNodeForLink:` near line 6490.

**What happens:** a split tree node whose only link is of the Node kind (a nested node) is handed to `-layoutBuilderLeafNodeForLink:`, which reads the link’s `session`. For a Node link that is the protobuf default, so no session matches, the method returns nil, and the tab’s layout cannot be built from that tree. A node whose only link is of the Session kind (a tab with one pane) is not caught by the special case: it takes the interior path and is sent to tmux as a split with one child.

**Why:** the special case tests for `ITMSplitTreeNode_SplitTreeLink_Child_OneOfCase_Node`, where `ITMSplitTreeNode_SplitTreeLink_Child_OneOfCase_Session` was probably meant, since the branch builds a leaf from the link’s session.

**How to see it:** by reading, not run. Only an API client that sends a split tree to a tmux tab (set-tab-layout) reaches this code. How tmux treats a layout with a one-child split was not checked.

**Suggested fix:** test for the Session kind in the special case, with a test that builds the layout of a one-pane tmux tab from its split tree first.

**Found:** 2026-11-29, reading the callers of `iTermTmuxLayoutBuilder` for its port to Swift.

**Checked against the tree:** 2026-11-30, by reading `-layoutBuilderNodeForSplitTreeNode:` and `-layoutBuilderLeafNodeForLink:` in `PTYTab.m` and `-[iTermAPIHelper apiServerSetTabLayout:handler:]` in `sources/API/iTermAPIHelper.m`.
