# Cmd-click tab selection: manual test

Build with `make run` (it passes `-suite`). Open a window with six tabs, titled
so you can tell them apart (for example `printf '\e]0;T1\a'` in each).

## Selecting

1. Click T2, then Cmd-click T4 and T6. T2, T4 and T6 are highlighted; T6 is
   active (it looks like the active tab and its contents show).
2. Cmd-click T4 again. It loses the highlight; T2 and T6 stay selected.
3. Cmd-click T6 (the active tab). It leaves the selection and T2 becomes
   active. With one tab left, the selection ends: no tab is highlighted.
4. Cmd-click the active tab with nothing else selected. Nothing changes.
5. Click T1, Shift-click T3: T1 to T3 are selected, T3 active. Cmd-click T5:
   T1, T2, T3 and T5 are selected, T5 active.
6. Cmd-click T2, then Shift-click T4: the range runs from T2 (the last
   Cmd-clicked tab) to T4.
7. Cmd-Shift-click behaves like Shift-click.
8. A plain click on any tab ends the selection and selects only that tab.
9. With a selection, switch tabs with Cmd-Shift-] (or Ctrl-Tab): the selection
   ends. Closing a selected tab leaves the others selected. Dragging a tab ends
   the selection.
10. Repeat 1 with the Advanced setting “Select tabs on mouse-down?” both on and
    off (open a new window after changing it). Each Cmd-click toggles once.
11. Open a second window and make it key. Cmd-click a tab of the first window:
    that tab becomes active, nothing is highlighted, and the first window stays
    behind the second.
12. Click T2 and Cmd-click T4, then Cmd-double-click T4 (the active tab). The
    window to edit the tab’s title opens (the Advanced setting “Should
    double-clicking a tab open a window to edit its title?” is on by default),
    and T2 and T4 are still selected, with T4 active.
13. Right-click one of several Cmd-clicked tabs and choose Add Tabs to Group:
    every selected tab joins the group.

## Highlight in every theme

For each of Settings > Appearance > General > Theme: Regular, Minimal,
Compact, Light, Dark, Light High Contrast, Dark High Contrast, and the Tahoe
style on macOS 26 or later, with the tab bar on top, at the bottom, and on the
left: Cmd-click to select three tabs that are not next to each other and check
that the non-active selected tabs have a visible tint that differs from the
active tab, in both light and dark mode.
