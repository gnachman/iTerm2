# Cmd-click tab selection: manual test

Build with `make run` (it passes `-suite`). Open a window with six tabs, titled
so you can tell them apart (for example `printf '\e]0;T1\a'` in each).

## Selecting

Throughout, the active tab (the one that looks active and whose contents show)
must not change unless a step says so.

1. Click T2, then Cmd-click T4 and T6. T2, T4 and T6 are highlighted; T2 is
   still active.
2. Cmd-click T4 again. It loses the highlight; T2 and T6 stay selected.
3. Cmd-click T2 (the active tab). Nothing changes.
4. Cmd-click T6. With only T2 left, the selection ends: no tab is highlighted
   and T2 is still active.
5. Cmd-click the active tab with nothing else selected. Nothing changes.
6. Click T1, Shift-click T3: T1 to T3 are selected, T1 still active.
   Shift-click T5: the range now runs from T1 to T5. Cmd-click T6: T1 to T6
   are selected.
7. Click T3, Cmd-click T6, then Shift-click T1: the range runs from T3 (the
   active tab) to T1 and replaces the Cmd-clicked tabs, so T1 to T3 are
   selected.
8. Cmd-Shift-click behaves like Shift-click.
9. A plain click on any tab ends the selection and switches to that tab.
10. With a selection, switch tabs with Cmd-Shift-] (or Ctrl-Tab): the
    selection ends. Closing a selected tab other than the active one leaves the
    others selected. Dragging a tab ends the selection.
11. Repeat 1 and 6 with the Advanced setting “Select tabs on mouse-down?” both
    on and off (open a new window after changing it). Each Cmd-click toggles
    once, and no click switches tabs.
12. Open a second window and make it key. Cmd-click a tab of the first window:
    that tab becomes active, nothing is highlighted, and the first window stays
    behind the second.
13. Click T2 and Cmd-click T4, then Cmd-double-click T4. The window to edit the
    tab’s title opens (the Advanced setting “Should double-clicking a tab open
    a window to edit its title?” is on by default), and T2 and T4 are still
    selected, with T2 active.
14. Right-click one of several Cmd-clicked tabs and choose Add Tabs to Group:
    every selected tab joins the group.

## Highlight in every theme

For each of Settings > Appearance > General > Theme: Regular, Minimal,
Compact, Light, Dark, Light High Contrast, Dark High Contrast, and the Tahoe
style on macOS 26 or later, with the tab bar on top, at the bottom, and on the
left: Cmd-click to select three tabs that are not next to each other and check
that the non-active selected tabs have a visible tint that differs from the
active tab, in both light and dark mode.
