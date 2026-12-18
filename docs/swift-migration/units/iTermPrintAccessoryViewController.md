# iTermPrintAccessoryViewController (full path)

Files: sources/Printing/iTermPrintAccessoryViewController.h (19), .m (44, WITHOUT ARC, iTerm2Shared only) and
Base.lproj/...xib. Checked 2026-12-17 at 2ca9112bf. An NSViewController adopting NSPrintPanelAccessorizing: the print
panel's “Black and white” checkbox, kept in the user default `Print In Black And White`.
Unannotated header: `BOOL blackAndWhite` (assign), `void (^userDidChangeSetting)(void)` (copy).

## Qualify and census
- qualify_unit.py (current database): `Path: full (not trivial: T2, T4, T7, T8)`; FAIL 3a (xib), 3f
  (ib hits on the accessors), 7 (user default); MANUAL 3c, 5c, 6, settled: the one string literal is the nib name
  (no archive); callers on the main thread (below); `-print:` runs once per print, not per frame (6, no hot path).
- Census: accessors `ib 1` (the binding); objc sends only from `-[PTYTextView printContent:]` (one inside its block)
  and the unit; protocol methods 0 (AppKit sends them); awakeFromNib/dealloc hits are other classes'; no kvc or text.

## Users (grep of every .m .h .swift .xib .py .plist outside submodules and tmp; no Swift, Python or plist user)
- One: `-[PTYTextView printContent:]` (near 5533, no ARC; imports the header at 68, the Swift header at 49). For
  attributed content (every `-print:` tag) it loads the controller from its nib, autoreleased; sets the block to put
  the text (color removed when `accessory.blackAndWhite`) in a temporary NSTextView; `addAccessoryController:`.
- xib: File's Owner of the class, outlet `view`; one checkbox (state on) bound `value` to `blackAndWhite`, no options,
  action, runtime attribute or tag; an unused shared NSUserDefaultsController. No First Responder action in the unit.

## Behavior rows (each is a test below unless marked)
1. First `-view` runs `-awakeFromNib`: registers `{Print In Black And White: YES}`, reads it, assigns it through the
   setter (row 4: key written back, block called if set), then `[super awakeFromNib]`. The caller sets the block
   before the panel loads the view, so this call strips color from the first preview when the default is YES.
2. Key absent: `blackAndWhite` YES after load; key NO: NO; key YES: YES.
3. The binding is made before `-awakeFromNib` and has already pulled the ivar's initial NO, so the checkbox shows YES
   (key YES, or absent) only through the key-value observing notification of awakeFromNib's setter call.
4. `-setBlackAndWhite:` writes the key (`-setBool:forKey:`), then the ivar, then calls the block if non-nil: once per
   call, also when the value is unchanged; inside the block property and key already hold the new value.
5. A checkbox click reaches the setter through the binding; a key-value coding set updates the checkbox.
6. `-keyPathsForValuesAffectingPreview` (optional protocol method; NSPrintPanel observes those key paths on the
   accessory to refresh its preview) returns `{"blackAndWhite"}`.
7. `-localizedSummaryItems` (the panel also observes it) returns one dictionary: ItemNameKey `blackAndWhite`,
   ItemDescriptionKey `Should the document print only in black and white?` (shown unlocalized; the port keeps it).
8. The block is copied on set and never called when nil. 9. The controller dies with its last owner; its block and
   what the block captured die with it (`-dealloc` releases the block).

## Nullability, threads, ownership, stored state
- The header claims nothing. The block is nil until set and nil-tested: the port makes it optional (safe direction,
  nullability.md §6). Other positions are BOOL or the SDK's. No annotate step. No reliance on messaging nil.
- Main thread only: `-printContent:` from MainMenu.xib's First Responder `print:` items, and from `-[PTYSession
  reallyTryToPrintString:]` (near 18156, the print escape sequence, main queue), which passes an NSString and so
  makes no accessory. Bindings and the panel run on the main thread. No lock, queue, timer or observer of its own.
- Holds its block (copy) and view; held by the autorelease pool and the panel. The caller's block captures `accessory`
  (and the text and text view); a copied block retains them without ARC, so each attributed print leaks all of them
  (a probe without ARC confirmed it). The unit's arc and port keep this caller's cycle. Filed:
  bugs/2-wrong-behavior-printing-leaks-the-printed-text-and-its-views.md.
- Stored state: key `Print In Black And White` (a setting, no NoSync, Bool, not private), default YES registered on each
  view load; every setter call (awakeFromNib's too) writes it, so one print persists it; Swift writes the same NSNumber.

## Checks that found nothing
- Strict-set warnings: 0 by `warning_survey.py file` (no strict run compiled the file) and by reading. Conversions,
  arithmetic, unsafe constructs, assertions worth adding: none. Hot path: no (once per print).
- Superclass NSViewController; no subclass, category, extension or other protocol (census, grep). Reflective: none;
  reached by name only through the xib, the binding, AppKit's protocol sends and `awakeFromNib`; no registry entry.
- Unannotated dependencies: none (iTermUserDefaults.h is inside NS_ASSUME_NONNULL; everything else is the SDK's).
- Runtime check: tests only (nib loading and direct sends reach every line; the panel's sends are snapshot selectors).

## Runtime snapshot (runtime_snapshot.sh, Development arm64)
`language objc`, arc flag clear, protocol NSPrintPanelAccessorizing; ivars `_blackAndWhite` B, `_userDidChangeSetting`
`@?` manual; `-blackAndWhite` `B16@0:8`, `-setBlackAndWhite:` `v20@0:8B16`, protocol methods `@16@0:8`, block accessors
`@?16@0:8`, `v24@0:8@?16`, `-awakeFromNib`, `-dealloc`; properties `TB,N,V_blackAndWhite`, `T@?,C,N,V_userDidChange...`.
Port (the planned declaration compiled as a probe, the reviewer's): `language swift`; the same selectors and encodings;
properties `TB,N` and `T@?,N,C` (no `V_`; `C` kept); ivars `storedBlackAndWhite` and `userDidChangeSetting` in place
of `_blackAndWhite` and `_userDidChangeSetting`; added `-initWithNibName:bundle:` `@32@0:8@16@24`, `-initWithCoder:`
`@24@0:8@16` (inherited initializers Swift emits) and `-.cxx_destruct`; `-dealloc` gone. The port's message names these.

## Plan
1. `test`: ModernTests/iTermPrintAccessoryViewControllerTests.swift. Class by `NSClassFromString`, selectors through
   a private `@objc` protocol and key-value coding (as iTermHelpMessageViewControllerTests), so it runs unchanged on
   the port. No print panel: `cls.init(nibName: "iTermPrintAccessoryViewController", bundle: Bundle(for: cls))`, then
   `.view` loads the real nib with the real owner and runs awakeFromNib; the checkbox is the view's one NSButton.
   setUp saves the key, tearDown restores it. Mutations, one build, a `TEST_RUNNER_` switch: awakeFromNib stores the
   ivar directly; the setter skips the default write, or the block; keyPaths empty; the summary another name; -dealloc
   skips releasing the block (row 9's witness). Declaration mutation, its own build: the @interface drops
   NSPrintPanelAccessorizing (the conformance test). The runtime name and superclass are exempt: changing either breaks
   nib loading, so every other test fails with it.
2. `arc`: `pbxproj_swap.py --m sources/Printing/iTermPrintAccessoryViewController.m --from-target iTerm2Shared
   --to-target iTerm2SharedARC`; delete `-dealloc` (it only releases the copied block). Ownership: `_userDidChangeSetting`
   copy, balanced; no `__block`, inner pointer, CF, `[self retain]`. 3. No `annotate`, `undynamic`, `explicit` step.
4. `port`: iTermPrintAccessoryViewController.swift in sources/Printing, .h and .m deleted with pbxproj_swap.py, xib
   untouched; PTYTextView.m drops its import of the header.
5. Declaration: `@objc(iTermPrintAccessoryViewController) class iTermPrintAccessoryViewController: NSViewController,
   NSPrintPanelAccessorizing`, no initializer of its own (inherits `init(nibName:bundle:)` and `init?(coder:)`).
   `private var storedBlackAndWhite = false` behind `@objc dynamic var blackAndWhite: Bool`, whose setter writes the
   default, then the storage, then calls the block (row 4's order; `didSet` would reverse the first two). `dynamic`
   is required: awakeFromNib's Swift assignment must go through the Objective-C setter for the binding (row 3) and
   the panel's preview observation. `@objc var userDidChangeSetting: (() -> Void)?`; `override func awakeFromNib()`
   in row 1's order; `func keyPathsForValuesAffectingPreview() -> Set<String>`; `func localizedSummaryItems() ->
   [[NSPrintPanel.AccessorySummaryKey: String]]`; the key a private static constant.

## Tests (no timing, nothing on screen)
- Runtime name, superclass, protocol. Key removed: YES, key YES; key NO: NO; key YES and removed: checkbox on (the
  cases that need the notification; rows 1 to 3). A block set before load is called once in load, sees the value.
- Key-value coding set: key written, block once per set (same value twice, two calls), block sees new property and
  key; nil block tolerated; checkbox follows; `performClick` on the checkbox (offscreen window never ordered front if
  needed) flips property and key and calls the block (rows 4, 5, 8). keyPaths and summary equal rows 6 and 7.
- Witness in an autorelease pool: weak references to a loaded controller and to an object captured only by its block
  are nil after the pool drains (row 9).
