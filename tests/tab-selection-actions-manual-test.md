# Acting on several selected tabs: manual test

Everything else about the selected-tab context menu and Move N Tabs to New
Window (titles and counts, Russian plurals, enabling, closing and its
warnings, Close Other Tabs, Duplicate, Pin and Unpin, Tab Color, saving and
restoring an arrangement, groups, collapsed groups, the Window menu, a tab
bar search or sort, a locked layout, a selection without the tab on show,
and that nothing can be undone) is covered by ModernTests:
MultiTabSelectionActionsTests, MultiTabMoveToNewWindowTests,
TabSelectionTargetsTests and TabsToNewWindowPlanTests. These steps need a
real app, real processes, or a tmux server.

Build with `make run` (it passes `-suite`). Open a window with six tabs, titled
so you can tell them apart (for example `printf '\e]0;T1\a'` in each). To
select tabs, click one end of the range and Shift-click the other.

1. Select T2 through T4, right-click T3 and choose “Move 3 Tabs to New
   Window”. The new window comes to the front and becomes key.
2. Run `sleep 100` in T4, select T3 through T5 and choose “Close 3 Tabs”: one
   warning names T4’s job.
3. In a tmux window (`tmux -CC`) with six tmux tabs, select three and
   right-click one: there is no Duplicate item. In a build where
   Cmd-clicking the active tab takes it out of the selection, click T1,
   Cmd-click T3 and T5, then Cmd-click T1, right-click T3 and choose Close
   Other Tabs: T3 is on show while the other tabs close and after.
