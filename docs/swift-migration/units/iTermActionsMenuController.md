# iTermActionsMenuController (full path)

Over the cap: the preparation lists each site that bridging the model
breaks, and how the owner's questions were answered.

Files: sources/Actions/iTermActionsMenuController.h (23 lines), .m (88;
61 body lines), in iTerm2SharedARC only. Checked 2026-12-12 by reading,
`git grep` outside submodules/, and that night's code database (behind
only by other units' files). The header also declares the category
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

## Preparation (step 4)
- Typed receivers (this unit's, warnings.md section 5, typed-receiver
  bullet): the Swift needs iTermActionsModel.h bridged, and the generated
  header imports the bridging header, so `-(NSInteger)identifier` meets
  the object `identifier` in every file that imports it. These sends of
  `identifier` to `id` then fail (error under ARC; in non-ARC files
  -Wobjc-multiple-method-names, an error at the gate):
  iTermFunctionCallSuggester.m 112, 117, 118, 167, 173, 179, 184, 554,
  558, 563 (`syntaxTree.children[n]`, ARC); PTYTab.m 9678, 9719
  (`draggedCell representedObject`, ARC); PseudoTerminal.m 10992, 18022,
  18031, 18120, 18243 (`[sender representedObject]`) and 18367
  (`representedObject`, an `id`; type it NSTabViewItem *), non-ARC; and
  Settings/ProfilesColorsPreferencesViewController.m 901
  (`[sender identifier]`, ARC; sender is the preset NSMenuItem made at
  line 633; allowed by the owner, Q42). Found by building with the
  header bridged, which stopped at the first file, and by a search of
  every `identifier` send. One full build after typing them confirms
  the list; in non-ARC files the hit is only a warning, so that build's
  warnings must be read, or it is run under the gate. Then the port
  bridges the header.
- explicit, one commit: `(NSUInteger)index` at 64 and 77,
  `(NSInteger)idx` at 72, `(NSInteger)sourceIndexes.count` at 83.
  -Wselector at 53 has no
  cast or typed receiver, and a declaration does not silence it (clang
  warns because the method is declared but not implemented in the
  file), so the commit makes the four casts and does not import
  iTermStrictWarnings.h, as the owner chose (decisions.md, 2026-12-12);
  the port removes the selector from Objective-C.
- extract: no Objective-C file needs the category once the header goes
  (PTYTextView+ARC.m implements `-applyAction:` and sees PTYSession.h's
  declaration). Only the Swift `#selector` needs one: the extract
  commit moves the category `NSResponder (ApplyAction)` verbatim to its
  own header in the bridging header (the owner's Q43 answer), and
  iTermActionsMenuController.h imports the new header, so the .m still
  sees the declaration until the port deletes it.
  PTYTextView+ARC.m line 13 then imports iTermActionsModel.h directly
  (it uses iTermAction at 2857), or relies on the bridged header.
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
