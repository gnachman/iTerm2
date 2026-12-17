# CommandHistoryPopupWindowController (full path)

Files: sources/Popups/CommandHistoryPopup.h (37 lines) and .m (223), compiled WITHOUT ARC in iTerm2Shared;
checked 2026-12-16 at b0d2246c2. Classes: CommandHistoryPopupEntry (PopupEntry) and
CommandHistoryPopupWindowController (iTermPopupWindowController, an NSWindowController). One unit: the
file holds both. Evidence (qualify, census, warning survey): tmp/chp-dossier/ in the main checkout.

## Qualify and census
- qualify_unit.py CommandHistoryPopupWindowController: full by T1 (170 body lines), T2, T4 (not ARC), T7
  (two -dealloc), T8 (an Objective-C subclass, in ModernTests); FAIL 2 (four users), 3a (xib), 3f, 4c
  (-dealloc clears the table's delegate and data source); MANUAL 5c and 6, answered below.
  CommandHistoryPopupEntry: light, MANUAL 3e, 3f (`-command`, `-date`: text hits are other classes'
  selectors), 5c. The database was behind by the main checkout's staged, unrelated files (22 files; 351
  units stale), so both runs and the census print INCOMPLETE for that reason only.
- Census (entry_points.py with the runtime list, `file`): no sdef, plist, registry, scripting or by-name
  hit. KVC only in a test (`valueForKey:@"_tableView"`, PopupDateColumnWidthTests.m 59). The selector
  references (`insertNewlineIgnoringFieldEditor:` 3, `insertTab:` 9, `moveLeft:`/`moveRight:` 1) are
  other classes' uses of shared NSResponder selectors. `-init`: NS_UNAVAILABLE, no caller.
- Users (grep of sources/, ModernTests/; the census agrees):
  - PseudoTerminal.m 8 (import), 390 (ivar), 1216 and 1220 (-dealloc: `shutdown`, `release`), 13869 to
    13888 (`initForAutoComplete:NO`, `forwardKeyDown = YES`, `expand:YES`, `loadCommands:`), 13962 to 13994
    (`initForAutoComplete:YES`, `expand:NO`, `popWithDelegate:`, `loadCommands:`), `close` at 6054,
    13896, 13912, 13976, 13983.
  - iTermStatusBarLargeComposerViewController.m 10 (import), 102 (ivar), 312 and 330 (`initForAutoComplete:NO`,
    `popWithDelegate:`, `expand:YES`, `loadCommands:`), 481, 776, 817.
  - ModernTests: PopupDateColumnWidthTests.m (an Objective-C SUBCLASS), CommandHistoryAutocompleteStale
    PrefixTests.m (category `(Testing)` declaring `-insertableString`), iTermClearViewTests.swift 156 (nib).

## API and runtime (runtime_snapshot.sh, Development arm64 with ASan)
Not taken: the job (build queue 20261216-144935-86560-0) waited about 25 minutes behind other lanes
and was stopped at hand-back. Owed to the test step, before any test, as the port's before snapshot of
both classes. Expected from the source:
- CommandHistoryPopupEntry (objc, superclass PopupEntry): ivars `_command`, `_date`; properties
  `command` (copy, nonatomic) and `date` (retain, nonatomic); methods `-command`, `-setCommand:`,
  `-date`, `-setDate:`, `-dealloc`.
- CommandHistoryPopupWindowController (objc, superclass iTermPopupWindowController): ivars
  `_tableView`, `_partialCommandLength` (int), `_autocomplete` (BOOL), `_forwardKeyDown`; property
  `forwardKeyDown` (nonatomic, assign); instance methods `-initForAutoComplete:`, `-dealloc`,
  `-commandsForHost:partialCommand:expand:`, `-loadCommands:partialCommand:sortChronologically:`,
  `-tableView:objectValueForTableColumn:row:`, `-insertableString`, `-rowSelected:`,
  `-previewCurrentRow`, `-insertNewlineIgnoringFieldEditor:`, `-footerString`, `-moveLeft:`,
  `-moveRight:`, `-doCommandBySelector:`, `-insertTab:`, `-forwardKeyDown`, `-setForwardKeyDown:`;
  no class method; the overrides marked as also implemented by a superclass.

## xibs and First Responder actions
- Base.lproj/CommandHistoryPopup.xib (strings in mul.lproj/CommandHistoryPopup.xcstrings): File's Owner
  is CommandHistoryPopupWindowController; outlets `_tableView` (iTermKeyboardNavigatableTableView) and
  `window` (PopupWindow); the table's `dataSource` and `delegate` and the window's `delegate` are File's
  Owner. No action, binding or runtime attribute. Column identifiers `value` and `date`.
- `[self window]` in `-initForAutoComplete:` loads the nib and runs the superclass's `-awakeFromNib`,
  which calls `[self footerString]`, so `_autocomplete` is set first (.m 40, 41); the port sets it
  before `super.init`.
- The outlet connects by KVC key `_tableView`: Swift needs `@objc var _tableView` (setter
  `set_tableView:`). Unretained today (no ARC); strong under ARC and in Swift, which only keeps the
  table as long as the controller.
- First Responder actions, NSResponder overrides reached through the responder chain from the table
  (its `-keyDown:` calls `-interpretKeyEvents:`, iTermKeyboardNavigatableTableView.m 15; PopupWindow.m 45
  forwards `keyDown:` to its controller): `moveLeft:`, `moveRight:`, `insertTab:`,
  `insertNewlineIgnoringFieldEditor:` (option-return), `-doCommandBySelector:`. No menu or xib names
  them (BindingFirstResponderTable.swift lists none here). Each stays an `override`, same selector.

## Reflective sites: none (qualify 3d). `-insertTab:` passes `_cmd` on to the delegate's
`-popupHandleSelector:...`; the port passes `#selector(insertTab(_:))`.

## Strict-set warnings (warning_survey.py run --file, strict and everything, arm64 and x86_64)
Identical on both architectures. Strict, in the .m: `-Wobjc-messaging-id` 72, 76 (on `id obj`);
`-Wshorten-64-to-32` 69, 103, 118; `-Wsign-conversion` 103, 118, 142; `-Wsign-compare` 139 (all under
“Integers”). iTermPopupWindowController.h 56: `-Wobjc-property-assign-on-object-type` (`delegate`).
Everything adds direct ivar access, declarations after statements, property synthesis, and
`-Wimplicit-int-enum-cast` at 133 and 154 (option and modifier masks).

## Superclasses, subclasses, categories, protocols
- CommandHistoryPopupEntry: PopupEntry (NSObject; `prefix`, `mainValue`, `score`). Adds `command`
  (copy) and `date` (retain). No subclass.
- CommandHistoryPopupWindowController: iTermPopupWindowController (non-ARC, stays). Overrides
  `-tableView:objectValueForTableColumn:row:`, `-rowSelected:`, `-previewCurrentRow`, `-footerString`,
  `-dealloc` and the five responder methods above. Uses the superclass's
  `initWithWindowNibName:tablePtr:model:` (`tablePtr` nil), `setTableView:`, `unfilteredModel`, `model`,
  `convertIndex:`, `reloadData:`, `closePopupWindow`, `passKeyEventToDelegateForSelector:string:` and
  `delegate` (`assign`); of PopupDelegate, `popupTypedCommand`, `popupInsertText:popup:`, `popupPreview:`,
  `popupKeyDown:`.
- Subclass: ModernTests/PopupDateColumnWidthTests.m 15, `PopupDateColumnWidthTestPopup`, overrides
  `numberOfRowsInTableView:` and `tableView:objectValueForTableColumn:row:`. Objective-C cannot
  subclass a Swift class (interop.md), so the test step moves that test to Swift (with
  `@testable import`, so the port's class must not be `final` and those two methods stay overridable).
- Category: `CommandHistoryPopupWindowController (Testing)` in
  CommandHistoryAutocompleteStalePrefixTests.m 34, declaring the private `-insertableString`. The port
  keeps `@objc func insertableString() -> String?`.
- No protocol is declared; the data source and delegate methods come through the superclass.

## Shared with DirectoriesPopup (ported in the owner's checkout; do not touch it)
- No file of either unit is shared (own .h, .m, xib and string catalog). Both subclass
  iTermPopupWindowController and use PopupEntry, PopupModel, PopupWindow and
  iTermKeyboardNavigatableTableView, which stay in Objective-C; neither port changes them.
- Both ports need the same three headers in sources/iTerm2SharedARC-Bridging-Header.h, none there
  today: iTermPopupWindowController.h, PopupEntry.h, PopupModel.h. Whichever lands second must not add
  them again. Every object property in them names its ownership (`assign`, `copy`), so the trap
  “A header put in the bridging header is also compiled without ARC” does not fire.
- Both are compiled in iTerm2Shared, so both need the ARC-target move first (traps.md, “A non-ARC file
  cannot take a Swift replacement in its own target”). Their project-file entries are adjacent
  (project.pbxproj 3558 and 3559, Sources of iTerm2Shared): collect them one after another.
- PseudoTerminal.m imports both headers (8, 10) and holds both (ivars 390, 391; -dealloc 1216 to 1221):
  neighbouring edits, so the second port to land rebases on the first.

## Stored state: none (qualify 7, 3c). It only reads the shell history (iTermShellHistoryController).

## Threads and locks (concurrency table)
No lock, queue, timer, atomic or volatile (qualify 5a, 5b, T3; nonatomic properties). Every entry is
on the main thread:
- PseudoTerminal.m 13865 (`-openCommandHistoryWithPrefix:...`): from `-openCommandHistory:` (an
  IBAction) and PTYSession.m 27590 (`-composerManagerOpenHistory:...`, a composer UI callback).
- PseudoTerminal.m 13952 (`-updateAutoCommandHistoryForPrefix:...`): from PTYSession.m 21068, in
  `-screenCommandDidChangeTo:...`, a side effect whose block asserts the main thread
  (VT100ScreenMutableState.m 4511), and from PseudoTerminal.m 14032 (`-reallyShowAutoCommandHistory...`,
  a delayed perform on the main run loop).
- iTermStatusBarLargeComposerViewController.m 309 (`-openCommandHistory:`): a UI action.
- PseudoTerminal.m 1216 (-dealloc of a window controller); the overrides: AppKit, main thread.
No thread assertion exists. `-initForAutoComplete:` (nib) and `-loadCommands:...` (table reload) do
main-thread-only AppKit work, so an assertion documents an existing requirement; `-commandsForHost:...`
has only those three main-thread callers and no other route. The AppKit-called overrides get none.

## Ownership
- Held strongly by PseudoTerminal (released in -dealloc after `shutdown`) and the composer (nil in
  `-popupWillClose:`, 481). Through the superclass it holds both models (which hold the entries) and the
  table; the window through NSWindowController; `delegate` unretained. Entries hold `command`, `date`.
- The blocks at .m 70 and 89 capture `partialCommand` only (not self) and run synchronously.
- `-dealloc` sets the table's delegate and data source to nil before the superclass does the same
  for its own `tableView_` (the same table); the port keeps both in `deinit`.

## nil
- `partialCommand` may be nil: PTYSession's `currentCommand` is nullable (PTYSession.h 671) and
  reaches `-openCommandHistoryWithPrefix:` and `-updateAutoCommandHistoryForPrefix:`. Then
  `_partialCommandLength` is 0 (.m 69) and each string entry's `prefix` is nil. Port: `String?`.
- `host` may be nil (`currentHost`, `host` are nullable); it is only passed on. Port: optional.
- `commands`: the history controller's results (unannotated, never nil in its code); a nil array would
  map to nil and load nothing. Port: take `[Any]` only if the annotate step proves it, else optional.
- `entry.command` may be nil (Core Data, `nullable`). In `-insertableString` a nil command gives nil on
  every branch: with `typed`, `rangeOfString:` on nil returns {0, 0}, not NSNotFound, and
  `substringFromIndex:` on nil is nil; without it, length 0 then nil. The port must return nil, not
  crash, on a nil command. `-setMainValue:` gets nil too.
- `commandUse.time` / `entry.timeOfLastUse` nil: `doubleValue` 0, so the date is 2001-01-01.
- `self.delegate` nil: `popupTypedCommand` is nil, so the length from the last load is used.
- `NSApp.currentEvent` nil: `.type` is 0, not key-down, so `moveLeft:` and the others do nothing and
  `-doCommandBySelector:` calls super. Port: `NSApp.currentEvent?.type == .keyDown`.
- The sort (.m 90) meets nil dates only for string entries, which no caller in the app passes.
- The else branch (.m 81) treats any object that is neither a command use nor a string as an
  iTermCommandHistoryEntryMO and only sends it `-command` and `-timeOfLastUse`. The stale-prefix test
  passes a plain NSObject stand-in (CommandHistoryStalePrefixEntryStandIn). A Swift `as!` cast would
  trap on it; the port must reach those two properties without a class check (for example by
  `value(forKey:)`, which raises as the Objective-C does for an object without them), or the test step
  replaces the stand-in with a real entry. The orchestrator chooses; the port then says which.

## Integers and floating point
- .m 69: `NSUInteger` length into `int _partialCommandLength`. A typed command is far below 2^31 UTF-16
  units, so no truncation is reachable. The ivar is private: the port may store `Int`.
- .m 103, 118: `NSInteger` row into `-convertIndex:(int)` and the `int` result into `objectAtIndex:`.
  Rows are below the model's count; -1 is excluded by the callers' `selectedRow >= 0` checks
  (`-insertableString` has no check of its own; its callers make it). A negative index raises in
  Objective-C and traps in Swift; both crash. Plain `Int32(row)` and `UInt(index)`.
- .m 139, 142: the length comparison and `substringFromIndex:` in UTF-16 units. The port keeps
  `NSString` lengths and `substring(from:)`, and NSString's `range(of:options:)` with
  `[.anchored, .caseInsensitive]` and `NSMaxRange` at .m 132 to 137, because case folding can change
  the length (the comment there says so) and Swift's `String` counts characters.
- .m 154: modifier masks, plain `&` on `NSEvent.ModifierFlags`. No arithmetic table: no site needs a
  helper.

## Assertions worth adding: main thread in the three methods above; nothing else.

## Unsafe constructs the port keeps: none (the superclass initializer's `NSTableView **` gets nil).

## Hot path: no. qualify 6 flags PseudoTerminal's other members; the unit runs per popup open and per
command change at the prompt (a keystroke), never per frame or per line.

## Unannotated dependencies: CommandHistoryPopup.h, iTermPopupWindowController.h, PopupEntry.h,
PopupModel.h, iTermShellHistoryController.h (NSDateFormatterExtras.h, Core Data headers: annotated).

## Commit order
(a) `test`: characterization tests through the `@objc` interface (below); PopupDateColumnWidthTests
moved to Swift with the same three tests and assertions, the subclass in Swift; and
CommandHistoryAutocompleteStalePrefixTests.m changed to declare the class locally instead of importing
CommandHistoryPopup.h (lifecycle.md step 3).
(b) `annotate` of CommandHistoryPopup.h by nullability.md: `partialCommand` and `host` nullable (shown
above); the rest as the step proves.
(c) `arc`: `pbxproj_swap.py --m sources/Popups/CommandHistoryPopup.m --from-target iTerm2Shared
--to-target iTerm2SharedARC`, removing the `release`, `autorelease` and `[super dealloc]` calls.
(d) `port`, whole file, into sources/Popups/CommandHistoryPopup.swift; add the three superclass
headers to the bridging header unless DirectoriesPopup's port already has.
No `undynamic`, `decxx` or `explicit` commit (nothing dynamic, no C++, the hits above die with the file).

## Runtime verification
Tests reach construction with the real nib, `-footerString` (the footer label after load),
`-commandsForHost:...` against the shared history (empty in the test host), `-loadCommands:...`, the
table data source, `-insertableString`, and `-rowSelected:` and `-previewCurrentRow` with a recording
delegate. The key-down branches of `moveLeft:`, `moveRight:` and `-doCommandBySelector:` need
`NSApp.currentEvent` to be a key-down; if sending a synthesized key-down through
`-[NSApplication sendEvent:]` to the popup reaches them in the test host, a test covers them,
otherwise a temporary change to the app, as lifecycle.md step 5 says. VM QA only if the orchestrator
wants the auto command history seen.

## For the test step
- Entry: `command` copies (a mutable string mutated after setting does not change it); `date` kept.
- `-loadCommands:` with command uses (dates from `time`), with entries (dates from `timeOfLastUse`), with
  strings (prefix set, date nil), with nil `time`; `mainValue` equals `command`; `sortChronologically`
  orders newest first; the unfiltered model is cleared first.
- Data source: the `date` column gives `@""` for a nil date and `dateDifferenceStringFromDate:` otherwise;
  the `value` column gives the superclass's attributed string.
- `-insertableString`: string entry with prefix returns the whole command; typed matching
  case-insensitively, including a case fold that changes the length (German “ß” against “SS”); no
  match gives nil; without a delegate, the stored length; nil command gives nil.
- `-rowSelected:` in each mode with no modifier, Shift, Option (`it_modifierFlags`); no selection: “\n”.
- `-footerString` nil unless auto; `-insertTab:` passes `insertTab:` and “\t” to the delegate only in
  auto mode; `forwardKeyDown` default NO.

## For the port
- `@objc(CommandHistoryPopupEntry)`, `@objc(CommandHistoryPopupWindowController)`; not `final`.
- `-init` NS_UNAVAILABLE becomes a trapping stub (traps.md); `initWithCoder:` too (no caller, nib uses
  File's Owner). Name them in the message's Snapshot line.
- Keep the `CommandHistoryPopup.Footer` key, default value and comment so `make extract-strings` finds
  it unchanged.
- Replace `#import "CommandHistoryPopup.h"` in PseudoTerminal.m and
  iTermStatusBarLargeComposerViewController.m (both already import iTerm2SharedARC-Swift.h) and
  forward-declare nothing else. Use pbxproj_swap.py.
