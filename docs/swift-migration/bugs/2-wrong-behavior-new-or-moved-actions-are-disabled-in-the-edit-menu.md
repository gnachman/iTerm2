# A newly added or reordered action is greyed out in Edit > Actions until relaunch

**Where:** sources/Actions/iTermActionsMenuController.m, `-insertAtIndex:`
(near line 68) and `-reloadIndex:` (near line 55).

**What happens:** After the user adds an action (Settings > Actions, or
the + button of the toolbelt's Actions tool), the new action appears in
the Edit > Actions menu but is disabled, so it cannot be chosen there. The
same happens to every action dragged to a new position in either list,
and a Select Menu Item key binding that names such an action beeps,
while a pointer action does nothing. Actions present at launch, or
edited in place, keep working. The menu is right again after relaunch,
or after anything that replaces the whole list (an undo in the actions
editor, for example).

**Why:** `-insertAtIndex:` inserts a bare `[[NSMenuItem alloc] init]` and
calls `-reloadIndex:`, which sets only the title and the represented
object, never the action `applyAction:` that `-add:` gives items built at
launch. The Actions submenu enables its items automatically, and AppKit
disables an item with no action. Select Menu Item
(`-[NSMenu it_selectMenuItemWithTitle:identifier:]`, NSMenu+iTerm.m) only
considers enabled items, so it does not find the disabled item: a key
binding that names it beeps, and a pointer action does nothing; if
another enabled item has the same title, that item fires instead. A
move is handled as a deletion followed by insertions, so moved items
lose their action too.

**How to see it:** Open Settings > Actions, add an action, then open
Edit > Actions with a terminal focused: the new item is grey while the
older ones are enabled. A compiled program confirmed that NSMenu disables
an item with a nil action. Six unit tests in
ModernTests/iTermActionsMenuControllerTests.m pin the nil action and
change with the fix: testInsertionAddsAnItemWithoutAnAction,
testInsertionNotificationInTheMiddle, testMoveTowardTheEnd,
testMoveTowardTheStart, testPostedNotificationsDriveTheSubmenu and
testMainMenuActionsSubmenuMirrorsTheModel.

**Suggested fix:** In `-reloadIndex:` (or `-insertAtIndex:`), also set
`item.action = @selector(applyAction:)`, as `-add:` does.

**Found:** 2026-12-12, by reading the code while writing its tests.

**Checked against the tree:** 2026-12-12: iTermActionsMenuController.m,
iTermActionsModel.m, PTYTextView+ARC.m, NSMenu+iTerm.m, PTYSession.m,
MainMenu.xib, and iTermOpenQuicklyModel.m (Open Quickly is unaffected).
