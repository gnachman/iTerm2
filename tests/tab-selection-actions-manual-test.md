# Acting on several selected tabs: manual test

Everything else about the selected-tab context menu and Move N Tabs to New
Window (titles and counts, Russian plurals, enabling, closing and its
warnings, including one for a running job, Close Other Tabs, tmux tabs,
Duplicate, Pin and Unpin, Tab Color, saving and restoring an arrangement,
groups, collapsed groups, the Window menu, a tab bar search or sort, a locked
layout, a selection without the tab on show, that the new window comes to the
front, and that nothing can be undone) is covered by ModernTests:
MultiTabSelectionActionsTests, MultiTabMoveToNewWindowTests,
TabSelectionTargetsTests, TabsToNewWindowPlanTests and
TmuxTabSelectionEndToEndTests. The step below needs a real app: only the
active app has a key window, and the test host can't make itself active.

Build with `make run` (it passes `-suite`). Open a window with six tabs.

1. Click T2, Shift-click T4, right-click T3 and choose “Move 3 Tabs to New
   Window”. The new window becomes key.
