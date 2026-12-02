# Acting on several selected tabs: manual test

Build with `make run` (it passes `-suite`). Open a window with six tabs, titled
so you can tell them apart (for example `printf '\e]0;T1\a'` in each). To
select tabs, click one end of the range and Shift-click the other. When a step
names the active tab, make it active: if Shift-click switches to the clicked
tab in your build, Shift-click that tab; otherwise click it first.

## Moving

1. Select T2 through T4 with T4 active. Right-click T3.
   The menu shows “Move 3 Tabs to New Window” and no “Move to New Window”.
   Choose it.
   - A new window opens and becomes key, holding T2, T3, T4 in that order,
     with T4 active.
   - The old window keeps T1, T5, T6. No tab is highlighted in either window.
2. Right-click a tab that is not selected while a selection exists: the menu
   shows the usual “Move to New Window” for that tab only.
3. Select every tab and right-click one: “Move 6 Tabs to New Window” is shown
   disabled, and there is no “Move to New Window”.
4. Pin T1, select T1 and T2, and right-click either: “Move 2 Tabs to New
   Window” is shown disabled (pinned tabs do not move, as for one tab), and
   there is no “Move to New Window”.
5. Window > Move Tab > “Move Selected Tabs to New Window” is disabled with no
   selection. Select three tabs: it reads “Move 3 Tabs to New Window” and is
   enabled; choosing it does the same as the context menu.
6. While the tab bar is filtered by a search, the item is disabled in both
   menus.
7. Check a language with more plural forms (`open Build/Development/iTerm2.app
   --args -suite multitab -AppleLanguages '(ru)'`): 2, 3 and 5 tabs read
   correctly.

## Groups

1. Put T2 and T3 in group A. Select T2 through T4 and move them. In the new
   window A holds T2 and T3 (same name and color); T4 is ungrouped. A no
   longer exists in the old window.
2. Put T1, T2 and T3 in group B. Select T3 through T4 and move them. T3 leaves
   B (no chip, no color in the new window); T1 and T2 stay in B, in one block.
3. Make group P with T1, and sub-group S of P with T2 and T3. Select T2
   through T3 and move them: in the new window S is a top-level group with T2
   and T3; P keeps T1.
4. Select all of P (T1, T2, T3) plus T4 and move: P moves with S nested in it.
5. Collapse a group: its hidden tabs drop out of the selection and are never
   moved.

## Other actions on the selection

Start each step from six fresh tabs T1 to T6, none pinned or grouped, and
select T3 through T5 (T5 active) unless the step says otherwise.

1. Right-click T4. The menu shows “Close 3 Tabs”, “Duplicate 3 Tabs”, “Close
   Other Tabs”, “Pin 3 Tabs”, “Save 3 Tabs as Window Arrangement…” and the Tab
   Color swatches. Rename Tab…, Edit Session…, New Tab to the Right and Close
   Tabs to the Right still name only T4 (check by choosing Rename Tab…).
2. Right-click T2 (not selected): every item acts on T2 alone, as before
   (“Close Tab”, “Duplicate Tab”, “Pin Tab”, …).
3. With no selection, right-click any tab: the menu is the same as on master.
4. Close: choose “Close 3 Tabs”. T3, T4 and T5 close; T1, T2, T6 stay.
   - Run `sleep 100` in T4 first: one warning lists it, Cancel keeps all
     three open and still selected, Close closes all three.
   - Turn on the Settings > General option to confirm closing multiple
     sessions: one warning for all three tabs, with “Don’t ask again”.
   - Pin T1, select T1 and T2, close: the warning says a pinned tab is closing.
5. Close Other Tabs: choose it. Only T3, T4, T5 are left, in that order.
   Pin T1 first: T1 is kept as well. Pin T1, T2 and T6, then select T3
   through T5: every other tab is pinned, so the item is absent.
6. Duplicate: choose “Duplicate 3 Tabs”. Copies of T3, T4, T5 appear right
   after T5, in that order: T1 T2 T3 T4 T5 T3 T4 T5 T6.
   - Put T5 and T6 in group G first: the copies go after G (after T6), and the
     copy of T5 joins G, so it ends up next to T6.
   - Pin T1 and T2, select them, duplicate: both copies are pinned, after T2.
     Select T2 (pinned) and T3: the copies are unpinned.
   - Turn off the Advanced setting “When you duplicate a tab, should the copy
     open immediately to the right of the original tab?”: the copies go where
     new tabs go, in the same order.
   - In a tmux window, a selection with a tmux tab has no Duplicate item.
7. Pin: choose “Pin 3 Tabs”. T3, T4, T5 move to the front pinned, in that
   order. Right-click a pinned selected tab: “Unpin 3 Tabs” unpins them in
   order. A selected tab in a group pins the whole group, as Pin Tab does,
   and the item counts the group’s other tabs too: put T5 and T6 in a group
   and it reads “Pin 4 Tabs”. Pin T3 first: it reads “Pin 3 Tabs”.
   The item is disabled during a tab bar search and when the bar is sorted.
8. Tab Color: click a swatch. T3, T4 and T5 take the color; the others don’t.
   Click the color picker swatch, pick a color: all three change while you
   pick. Then open the picker from a single tab’s menu: only that tab changes.
9. Save: choose “Save 3 Tabs as Window Arrangement…”, name it. Window >
   Restore Window Arrangement opens one window with T3, T4, T5 in order, and
   T5 active.
   - Put T2 and T3 in group A, select T3 through T5, save: in the restored
     window T3 is not in a group (only part of A was saved).
   - Put T4 and T5 in group B, select T3 through T5, save: T4 and T5 are in B.
10. Lock the layout (Window > Lock Layout): Close N Tabs, Duplicate N Tabs and
    Close Other Tabs are disabled.

## A selection without the tab on show

This needs a build where Cmd-clicking the active tab takes it out of the
selection. Click T1, Cmd-click T3 and T5, then Cmd-click T1: T3 and T5 are
selected and T1 is still on show.

1. Right-click T3: every item counts 2 tabs (“Close 2 Tabs”, “Move 2 Tabs to
   New Window”, …). Right-click T1: every item acts on T1 alone, and T3 and
   T5 stay selected.
2. Move 2 Tabs to New Window: the new window holds T3 and T5 with T3 on show;
   the old window keeps T1, T2, T4, T6 with T1 still on show.
3. Close 2 Tabs: T3 and T5 close; T1 stays on show.
4. Close Other Tabs: only T3 and T5 are left, and T3 is on show. Pin T1
   first: T1 is kept and stays on show. Pin T1 and show T2 instead: T2
   closes and T3 (not the pinned T1) is on show. Also put the pinned T1 in a
   group, collapse it, and turn on the Advanced setting “Select the tab to the
   left when closing a tab?”: the group stays collapsed. In a tmux window, do
   the same with tmux tabs: T3 is on show while they close and after.
5. Duplicate 2 Tabs: copies of T3 and T5 go after T5; T1 stays on show.
6. Pin 2 Tabs: T3 and T5 move to the front pinned; T1 stays on show. With
   T1 pinned and on show, right-clicking an unpinned selected tab still
   offers “Pin 2 Tabs”.
7. Tab Color: only T3 and T5 take the color.
8. Save 2 Tabs as Window Arrangement…: the restored window holds T3 and T5
   with T3 on show.

## Undo

Moving tabs is not undoable (as with Move to New Window for one tab). Drag the
tabs back, or use Window > Move Tab. Check that nothing offers “Undo Move” in
the Edit menu afterwards.
