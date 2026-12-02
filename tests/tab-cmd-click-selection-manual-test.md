# Cmd-click tab selection: manual test

Everything else about Cmd- and Shift-click selection, the tint in every theme,
tab position and appearance, keyboard tab switching, closing, dragging, the
overflow menu, groups, Cmd-double-click, and the “Select tabs on mouse-down?”
setting is covered by ModernTests: PSMTabMultiSelectionTests,
TabMultiSelectionToggleTests, TabMultiSelectionGroupingTests,
TabMultiSelectionWindowTests and TabMultiSelectionTintTests. These steps need a
real mouse and window server.

Build with `make run` (it passes `-suite`). Open a window with six tabs, titled
so you can tell them apart (for example `printf '\e]0;T1\a'` in each).

1. With the Advanced setting “Select tabs on mouse-down?” on, then off (open a
   new window after changing it): click T2, Cmd-click T4 and T6, then
   Shift-click T5. Each Cmd-click toggles its tab once, the tab on show never
   changes or flickers, and the selection ends up T2 to T5.
2. Open a second window and make it key. Cmd-click a tab of the first window:
   that tab becomes active, nothing is highlighted, and the first window stays
   behind the second.
