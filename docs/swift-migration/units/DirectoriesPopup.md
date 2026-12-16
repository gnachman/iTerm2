# DirectoriesPopup (full path)

Unit: sources/Popups/DirectoriesPopup.{h,m}, 100 implementation lines, 62 body lines; classes DirectoriesPopupEntry and DirectoriesPopupWindowController. Compiled without ARC in iTerm2Shared. The recent directories popup (Edit > Open Recent Directories): loads DirectoriesPopup.xib, fills its model from iTermShellHistoryController's directories for a host, shows each one's last use in the "date" column, abbreviates paths to fit the "value" column, and inserts the chosen path through its delegate.

Path: full. qualify_unit.py (2026-12-16, run on a database it refused as behind) printed FAIL for light conditions 3a (named in a xib) and 4c (-dealloc does more than release). The code database is still behind (refresh.sh --status: behind, 314 files), so the census rows below come from that run and were checked by text search of sources/ and ModernTests/.

## Public and private API, with the census
- DirectoriesPopupEntry `entry` (retain, nonatomic; -entry, -setEntry:): set only in the unit. No key-value coding, binding or selector string names it.
- `-loadDirectoriesForHost:` (header): one caller, a typed send in -[PseudoTerminal openDirectories:] (PseudoTerminal.m near line 13905).
- `-init` (not declared; overrides NSWindowController's -init, before.txt: also-implemented-by=-NSWindowController): one caller, `[[DirectoriesPopupWindowController alloc] init]` in -[PseudoTerminal openDirectories:].
- Overrides of iTermPopupWindowController, whose selectors the superclass and its other subclasses share (why the census marked 3f MANUAL): `-tableView:objectValueForTableColumn:row:` (AppKit's table data source and the superclass's -sizeDateColumnToFit); `-rowSelected:` (the superclass's -insertNewline: sends it to self; Autocomplete, CommandHistoryPopup and PasteboardHistory send it to super); `-shrunkToFitAttributedString:inEntry:baseAttributes:` and `-truncatedMainValueForEntry:` (sent to self by the superclass's -attributedStringForEntry:isSelected: and -reloadData:); `-shouldEscapeShellCharacters` (typed sends in PTYSession.m near lines 23291 and 23302 and iTermStatusBarLargeComposerViewController.m near line 463).
- PseudoTerminal.m's other uses, all inherited: -[PseudoTerminal openPopupWindow:] (near 13904, before 13905 loads the data) calls -popWithDelegate:inWindow:; -shutdown (near 1217), -close (6055), -window (6644), -delegate and -setDelegate: (19228), release and autorelease (1221, 1505), and an identity comparison in -popupWillClose: (1504).
- No private methods. In ModernTests only iTermClearViewTests loads the nib, with a nil owner, which does not touch the class.

## Runtime snapshot (before)
tmp/dirpopup/before.txt in lane-1 (runtime_snapshot.sh, 2026-12-16), with iTermPopupWindowController and PopupEntry for reference.
- DirectoriesPopupEntry: objc, superclass PopupEntry, ARC flag clear; ivar `_entry` (@"iTermRecentDirectoryMO", manual); -dealloc, -entry, -setEntry:; property entry `T@"iTermRecentDirectoryMO",&,N,V_entry`.
- DirectoriesPopupWindowController: objc, superclass iTermPopupWindowController, ARC flag clear; ivars `_mainColumn` (@"NSTableColumn") and `_tableView` (@"NSTableView"), both manual; -dealloc, -init, -loadDirectoriesForHost:, -rowSelected:, -shouldEscapeShellCharacters (B16@0:8), -shrunkToFitAttributedString:inEntry:baseAttributes: (@40@0:8@16@24@32), -tableView:objectValueForTableColumn:row: (@40@0:8@16@24q32), -truncatedMainValueForEntry:; no properties, protocols or duplicates.

## xib and First Responder
DirectoriesPopup.xib (Base.lproj; strings in mul.lproj/DirectoriesPopup.xcstrings), owner the controller. -init calls -initWithWindowNibName:@"DirectoriesPopup" tablePtr:nil model:, which only records the nib name; then `[self window]` loads the nib at once, inside -init (the superclass's -awakeFromNib runs then, with its tableView_ still nil); then `[self setTableView:_tableView]` hands the outlet to the superclass, which retains it (iTermPopupWindowController.m near line 142). A port that loads the nib lazily or skips -setTableView: leaves the popup doing nothing, because PseudoTerminal opens it before loading data.
- File's Owner: customClass DirectoriesPopupWindowController.
- Outlets of File's Owner: `_mainColumn` to the "value" column (U7W-FQ-kpa); `_tableView` to the iTermKeyboardNavigatableTableView (rth-ty-ln9); `window` to the PopupWindow (Cui-Xs-cZu), NSWindowController's own outlet. `_mainColumn` and `_tableView` are instance variables that key-value coding sets directly (retaining them under manual reference counting; -dealloc never releases them). They are strong in effect: in Swift they stay strong, keep their names and are optional.
- The table's dataSource and delegate outlets and the window's delegate outlet are File's Owner. They reach the superclass's numberOfRowsInTableView:, tableViewSelectionDidChange:, windowDidResignKey: and windowDidBecomeKey:, and the unit's override of tableView:objectValueForTableColumn:row:. No class declares NSTableViewDataSource or NSTableViewDelegate conformance; the superclass declares the methods in its header.
- -[DirectoriesPopupWindowController dealloc] sets the table's delegate and dataSource to nil before [super dealloc]; the superclass does the same to its tableView_, which is the same table.
- Columns "value" and "date" are found by identifier in the unit ("date") and the superclass (-sizeDateColumnToFit). No actions, bindings, user-defined runtime attributes or tags.
- First Responder: the unit implements no MainMenu action; the menu item's openDirectories: is PseudoTerminal's.

## Reflective sites
None in the unit (text search of the .m for NSSelectorFromString, performSelector, respondsToSelector, NSStringFromClass and runtime functions). None elsewhere reaches it: reflective-sites.md has no row naming either class or its selectors. Nearby sites (-[PopupWindow keyDown:] asking the controller for keyDown:, -[PopupEntry isEqual:] asking for mainValue, the NSSortDescriptor key `score` in -[PopupModel sortByScore], which reaches only the inherited PopupEntry `score`, the superclass's popupHandleSelector: and validateMenuItem: checks) reach inherited or delegate methods only.

## Strict-set warnings
warning_survey.py file sources/Popups/DirectoriesPopup.m: 4 hits, in the two convertIndex: calls (lines 62 and 74): -Wshorten-64-to-32 for the NSInteger row passed as `int`, and -Wsign-conversion for the `int` result passed to NSUInteger objectAtIndex:.

## Superclass, subclasses, categories, protocols
Superclasses iTermPopupWindowController (NSWindowController; stays Objective-C, without ARC, declares no NS_DESIGNATED_INITIALIZER) and PopupEntry (NSObject). No subclass of either unit class in Objective-C, Swift, tests or nibs (text search). No categories. No declared protocols; the data source and delegate methods come through the superclass (above).

## Stored state
None: no NSCoding, user defaults, arrangement or file (qualify 3c and 7 PASS; text search). The history it reads is stored by iTermShellHistoryController, outside the unit.

## Concurrency
No lock, queue, timer, atomic, volatile or dispatched block (qualify 5a and 5b PASS; text search). Every method runs on the main thread: -init and -loadDirectoriesForHost: from PseudoTerminal's menu action; the overrides from AppKit's table and nib loading or the superclass's key handling. All touch AppKit views. Nothing reaches the class from another thread.

## Ownership
PseudoTerminal holds the controller strongly in `_directoriesPopupWindowController` (released in its -dealloc, autoreleased when the popup closes). The controller holds its PopupModel through the superclass, the table a second time through the superclass's tableView_ (retained by -setTableView:), the two outlets (retained by key-value coding and never released, a small leak) and the window as NSWindowController does. The model holds the entries; each entry retains its iTermRecentDirectoryMO. The delegate is the superclass's assign property. No block captures self; no observer or timer.

## Messaging nil
- An entry with no directory: the date column shows the reference date, 2001-01-01 (`dateWithTimeIntervalSinceReferenceDate:` of `lastUse.doubleValue`, which is 0 for nil), shrink-to-fit returns nil, truncatedMainValue returns nil, rowSelected: inserts nil. loadDirectoriesForHost: sets every entry, so only a hand-made entry reaches this.
- `[self.delegate popupInsertText:popup:]` with no delegate does nothing.
- -dealloc's sends to a nil `_tableView` (nib never loaded) do nothing.

## Integer and floating-point conversions
NSInteger row to `int` for convertIndex: (twice) and its `int` result to NSUInteger for objectAtIndex: (the warnings above). Rows are small and never negative there (rowSelected: checks selectedRow >= 0; AppKit passes valid rows). No floating-point conversion.

## Arithmetic table
No arithmetic site in the unit.

## Assumptions worth asserting
- Every model object is a DirectoriesPopupEntry (the casts in -tableView:... and -rowSelected:).
- The table and column outlets are connected once -init has loaded the nib, and after -init the superclass's table (tableView_) is the `_tableView` outlet.
- The main thread for every method; concurrency.md section 9 decides whether to assert it, since AppKit protocols reach the overrides.

## Unsafe constructs
None: the superclass's `tablePtr:` (NSTableView **) is passed nil.

## Hot path
Not hot: nothing runs per character, cell or token. -tableView:objectValueForTableColumn:row: runs per visible row of the popup's table (at most about 20 per reload, one reload per keystroke in the popup), only while a person has the popup open. PseudoTerminal's per-token users never touch the class.

## Unannotated dependencies
iTermPopupWindowController.h, PopupEntry.h, PopupModel.h, DirectoriesPopup.h, iTermRecentDirectoryMO+Additions.h, and the two iTermShellHistoryController.h methods used (directoriesSortedByScoreOnHost:, abbreviationSafeIndexesInRecentDirectory:) have no nullability annotations. iTermRecentDirectoryMO+CoreDataProperties.h is annotated (all nullable).

## Verifying runtime behavior
Tests reach it: ModernTests load the real nib with the real owner through -init and drive loading, the date and value columns, rowSelected:, shrink-to-fit, truncation and shouldEscapeShellCharacters, with +[iTermShellHistoryController sharedInstance] pointed at a controller in a temporary directory. Opening the popup from the menu with real focus is not tested; the unit has no First Responder action, so no hand check is planned unless the orchestrator has a concern.
