# iTermActionsMenuController (full path)

Over the cap: the preparation lists each site that bridging the model
breaks, and how the owner's questions were answered.

Files: sources/Actions/iTermActionsMenuController.h (19 lines), .m (88;
61 body lines), in iTerm2SharedARC only. Checked 2026-12-12 by reading,
`git grep` outside submodules/, and that night's code database (behind
only by other units' files). The header imports
NSResponder+ApplyAction.h, which declares the category
`NSResponder (ApplyAction)` (`-applyAction:(id)sender`), implemented
elsewhere. **The owner answered Q42, Q43 and Q47 on 2026-12-12;
nothing waits on him.** The Settings typed receiver is allowed, the
extract commit declares `applyAction:`, and the file stays out of the
strict set until the port (decisions.md, 2026-12-12).

## Qualify, census, warnings
- qualify_unit.py: full (T1 58 body lines, T2 the ivar `_menu`, T6 two
  `BOOL *stop` block parameters). Light FAIL 3a (MainMenu.xib); MANUAL
  3f (shared selectors, below), 5c (all on main, Threads).
- Census: `add:` and `reload` are shared selectors whose other uses all
  target other objects; private methods are sent only by the unit. No
  KVC, scripting, plist or Swift reference.
- Strict set (warning_survey.py, this file after the Edit > Actions
  fix, arm64 and x86_64 alike, 2026-12-12): 53:58 -Wselector
  (`applyAction:` is implemented elsewhere); 64:87, 77:87 and 72:42
  -Wsign-conversion (`objectAtIndex:index` twice,
  `removeItemAtIndex:idx`); 83:29 -Wsign-compare (`i < ....count`).

## Preparation (step 4), done 2026-12-14 in three commits
- Typed receivers (`explicit`, warnings.md section 5): the Swift needs
  iTermActionsModel.h bridged, and the generated header imports the
  bridging header, so `-(NSInteger)identifier` meets the object
  `identifier` in every file that imports it; a send of `identifier` to
  `id` then fails (an error under ARC; -Wobjc-multiple-method-names, an
  error here, without it). A build with the model bridged that kept
  going after errors (`-IDEBuildingContinueBuildingAfterErrors=YES`)
  found 25 sites, then built clean: iTermFunctionCallSuggester.m, 10
  (`syntaxTree.children[n]`, typed CPIdentifierToken as
  iTermExpressionParser.m does); PseudoTerminal.m, 6; PTYTab.m, 2;
  PSMTabBarControl.m, 2 and PSMYosemiteTabStyle.m, 4 (the last two
  missing from the first search; each a tab cell's or menu item's
  represented object, typed NSTabViewItem); and
  ProfilesColorsPreferencesViewController.m, 1 (`sender`, typed
  NSMenuItem; allowed by the owner, Q42). Identical assembly, all six
  files. The header is bridged by the port.
- extract: the category `NSResponder (ApplyAction)` moved verbatim to
  sources/Actions/NSResponder+ApplyAction.h (owner, Q43), imported by
  the bridging header and by iTermActionsMenuController.h; the header
  joined iTerm2SharedARC's group and Headers phase beside the
  controller's header (a hand edit of four lines: pbxproj_swap.py adds
  no header, and the generated header's import of the bridging header
  needs the header map entry). pure_move.py: a pure move with the new
  lines declared. Swift then also sees PTYSession's own
  `applyAction:(iTermAction *)`, an NSResponder subclass: no diagnostic.
  PTYTextView+ARC.m uses iTermAction (line 2857) and imports the
  controller's header; the port makes it import iTermActionsModel.h.
- explicit: `(NSUInteger)index` at 64 and 77, `(NSInteger)idx` at 72,
  and `(NSUInteger)i < sourceIndexes.count` at 83, the conversion C
  already made (casting the count to NSInteger, as first planned, would
  make the comparison signed). Identical assembly. -Wselector at 53
  remains: clang warns because the method is declared and not
  implemented in the file, so no declaration silences it, and the file
  does not import iTermStrictWarnings.h (the owner, decisions.md,
  2026-12-12, “Option (a)”); the port removes the selector from
  Objective-C.
- annotate: none. The class declares no member; the category method is
  in NS_ASSUME_NONNULL. Unannotated dependencies: none, so Swift
  force-unwraps nothing (iTermActionsModel.h, iTermNotificationCenter.h
  wholly NS_ASSUME_NONNULL; NSMenu, NSMenuItem annotated). One claim is
  wrong: `indexSet` is nonnull but nil except for deletion and move; the
  port reads it only in those two cases, never before the switch.
- arc: already ARC. decxx: not .mm. undynamic: none (a literal on self).

## The xib (sources/MainMenu/Base.lproj/MainMenu.xib)
Top-level customObject EJt-fO-K8I "Actions Menu Controller" (line 2525);
outlet `_menu` (bare ivar name, strong) to item 8Ja-GB-Waf "Actions"
(identifier Edit.Actions, also read by the menu tips in
iTermApplicationDelegate.swift); its submenu w4F-uL-QPB autoenables its
items (line 765). Nothing else targets the object. Nib loading sets the
outlet by KVC key "_menu". Swift: `@objc(_menu) @IBOutlet private var
menu: NSMenuItem?`, strong, so KVC finds `set_menu:`. Xib not edited.

## API, snapshot, First Responder
NSObject subclass; no protocol, subclass or category. Snapshot (arm64):
`-awakeFromNib` "v16@0:8", `-actionsDidChange:` "v24@0:8@16" (performed
by name: stays `@objc`), ivar `_menu` @"NSMenuItem" strong. Private
methods leave the runtime; the Swift ivar is `menu` with methods `_menu`
and `set_menu:` (expected). No Swift uses the class: no fixed signature.
Items: action `applyAction:`, no target, key equivalent or identifier,
the title, the iTermAction as represented object. Sole implementer:
-[PTYTextView(ARC) applyAction:] (`arcValidateMenuItem:` enables it).
Select Menu Item bindings find an item by identifier, then title
(NSMenu+iTerm.m), and send its action.

## Users
MainMenu.xib. PTYTextView+ARC.m imports the header (see extract).
reflective-sites.md line 1397 (+[iTermBaseNotification
subscribe:selector:], CLOSED) names the .m; the port updates it. No
reserved file imports the header (T10). No other target.

## Threads, locks, ownership
Main only. -awakeFromNib: nib loading at launch. -actionsDidChange:
runs synchronously on the posting thread (observer queue nil); every
post comes from an iTermActionsModel mutator called by button actions,
table drags or undo in iTermActionsEditingViewController.m and
iTermToolActions.m. Both bodies edit an NSMenu, which needs the main
thread: assert main at both entries. No lock, queue or timer. The nib
keeps the controller; the observer holds it weakly; it holds the item.

## Messaging nil, range, integers, unsafe, hot path
- A nil `_menu` or submenu makes every menu call a no-op (`itemAtIndex:`
  gives nil); the model is still read. The port uses optional chaining.
- An index past the model or submenu raises; Swift traps (accepted).
  `destinationIndex + i` stays below the model's count: plain `+`.
- The `BOOL *stop` parameters go with `for` loops; deletion stays from
  the highest index down (`reversed()`). No pointer or C library call
  remains. Not hot.
- Move re-reads each moved item at its new index; no super call.

## Fixed bug (formerly bugs/2-wrong-behavior-new-or-moved-actions-are-disabled-in-the-edit-menu.md)
-itemForAction: builds every item, so inserted and moved items get
applyAction: like reloaded ones; an edit keeps the existing item.

## Tests (ModernTests/iTermActionsMenuControllerTests.m, 18)
Objective-C, since Swift cannot see the model: runtime interface, outlet,
real main menu, awake, each mutation, posted notifications, no menu.
