# Cmd-click tab selection: manual test

Everything else about Cmd- and Shift-click selection, the tint in every theme,
tab position and appearance, keyboard tab switching, closing, dragging, the
overflow menu, groups, Cmd-double-click, clicks delivered through the window
with the “Select tabs on mouse-down?” setting on and off, and a Cmd-click in a
window that isn't key is covered by ModernTests: PSMTabMultiSelectionTests,
TabMultiSelectionToggleTests, TabMultiSelectionGroupingTests,
TabMultiSelectionWindowTests and TabMultiSelectionTintTests. The step below
needs the window server: whether a click raises a window is decided there, and
tests can't post real mouse events.

Build with `make run` (it passes `-suite`). Open a window with six tabs.

1. Open a second window and make it key. Cmd-click a tab of the first window:
   the first window stays behind the second.
