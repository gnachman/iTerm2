# iTermWindowShortcutLabelTitlebarAccessoryViewController (full path)

Files: sources/TerminalView/iTermWindowShortcutLabelTitlebarAccessoryViewController.h (28 lines) and .m (164 lines), compiled without ARC in iTerm2Shared only; read at 720693d53. An NSTitlebarAccessoryViewController that shows a window's switching shortcut (for example ⌥⌘3) at the right of the title bar, loaded from sources/TerminalView/Base.lproj/iTermWindowShortcutAccessoryView.xib. It also has three class methods: +modifiersString (the window-switching modifier setting as text), +stringForOrdinal:deemphasized: (the label's text for a window number) and +titlebarStyleForWindowType:. Its header declares the NS_ENUM iTermTitlebarStyle (Regular, Compact, Minimal, None), used only by this class and PseudoTerminal.

Why full: a light author found that condition 9 applies (below, "Ownership"). That author's draft and probe programs are in the main checkout's tmp/n31/wslabel/ (nibrc.m, nibarc.m, nibretain.m, nibret2.m, nibkvc.m, kvcretain.m).

## Qualifying output
- tmp/q31/iTermWindowShortcutLabelTitlebarAccessoryViewController.txt in the main checkout, with `--db-base fa843208ec1f`: the database was REFUSED for the unit (20 commits behind, three of them fixes), so its lines are read as evidence, not verdicts. `refresh.sh --status` at 05:58 on 2027-01-01 still says behind (exit 4); no fresh run was possible, and authors do not refresh.
- T2 FAIL (four ivars, three synthesized properties), T7 FAIL (-dealloc), T8 MANUAL (6: PseudoTerminal is used from per-frame code; 7: reads kPreferenceKeySwitchWindowModifier). Each is settled below.
- Light conditions, settled by reading the 164 lines: 3a (xib File's Owner), 3f (-modifiersDidChange: by selector through the notification center; -awakeFromNib and -viewDidLayout called by AppKit), 4c (-dealloc removes an observer), 7 (a preference read), 9 (not ARC, with an unretained outlet ivar). None found for 3b, 3c, 3d, 3e, 4a, 4b, 4d to 4g, 5a, 5b, 8: no sdef or plist entry, archive, reflective site in the registry, KVO of its properties, C++, +load, +initialize, atomic property, associated object, swizzling, lock, queue, timer or subclass (`git grep` of the class name over sources/ and ModernTests/, and reading the file).

## Public and private API, and its callers
- `-ordinal` / `-setOrdinal:` (int). The setter stores and calls -updateLabel. Caller: PseudoTerminal.m 970 (`number_ + 1`, once, at window creation).
- `-isMain` / `-setIsMain:` (BOOL). The setter stores and calls -updateTextColor. Callers: PseudoTerminal.m 6171 (-windowDidBecomeKey:), 6699 (-windowDidBecomeMain:), 6704 (-windowDidResignMain:).
- `-titlebarStyle` / `-setTitlebarStyle:` (synthesized, no side effect; read by -viewDidLayout). Callers: PseudoTerminal.m 971, PseudoTerminal+WindowStyle.m 459.
- `+modifiersString`: nil for None; "⌘", "⌥", "⌥⌘", "^" for EitherCommand, EitherOption, CommandAndOption, LegacyRightControl; "" for every other tag. Caller: PseudoTerminal.m 4142 (-titleForWindowMenu), and the two methods below.
- `+stringForOrdinal:deemphasized:`: 0 gives "" (NO); an ordinal of 10 or more, or a nil modifier string, gives the bare number (YES); otherwise modifiers then the number with `%d` (NO); a negative ordinal below 10 with modifiers gives "⌥⌘-1". An empty modifier string is not nil, so it gives the bare number with NO. Callers: iTermRootTerminalView.m 1603, AppearanceThemePreview.swift 72, ModernTests/AppearanceThemePreviewTests.swift 203.
- `+titlebarStyleForWindowType:` (int): NORMAL, MAXIMIZED, CENTERED give Regular; the three COMPACT types give Compact; every other value, including ones that name no type, gives None. It never returns Minimal.
- Private: -awakeFromNib, -dealloc, -viewDidLayout (AppKit overrides), -updateLabel, -updateTextColor, -modifiersDidChange:, -needsFullScreenMinHeight (NO; the Swift protocol iTermTitleBarAccessoryViewController, adopted in the class extension and asked by iTermTitlebarAccessoryNanny.swift 123 with `as?`).
- Census: not run (the database is behind); `git grep` finds no other sender of -updateLabel, -updateTextColor, -modifiersDidChange: or -needsFullScreenMinHeight outside the unit and the nanny.
- -updateLabel and +stringForOrdinal: reach the class methods through self.class; the port keeps them overridable (class func, dynamic receiver).
- PseudoTerminal.m creates the controller only when the advanced setting useShortcutAccessoryViewController is on (the default, iTermAdvancedSettingsModel.m), and kPreferenceKeyShowWindowNumber hides its view.

## The xib (hidden-callers.md section 4)
iTermWindowShortcutAccessoryView.xib: File's Owner is this class (`customObjectInstantitationMethod="direct"`, `propertyAccessControl="none"`). Outlets: `_label` (the ivar, set by name) to the text field tTL-NI-Xcs, and `view` to the custom view c22-O7-iKe (65 by 22). The text field: frame (0, 3, 62, 17), right aligned, title "Label", system font, windowFrameTextColor. No actions, bindings or runtime attributes. No First Responder action in the unit. PseudoTerminal.m 966 creates the controller with `initWithNibName:@"iTermWindowShortcutAccessoryView" bundle:[NSBundle bundleForClass:self.class]`. A port must keep the outlet's key `_label` (an `@objc` property of that name) or change the xib.

## Runtime snapshot
Not taken in this commit (runtime_snapshot.sh needs its own sanitizer build, and this commit changes no code); the port takes it before and after. Expected from the source: superclass NSTitlebarAccessoryViewController, protocol iTermTitleBarAccessoryViewController, ivars `_label` (@"NSTextField"), `_ordinal` (i), `_isMain` (c or B), `_titlebarStyle` (q), the three properties, and the methods listed above.

## Strict-set warnings and conversions
`warning_survey.py` not run (database behind). By reading, every conversion is exact with real inputs: `frame.origin.y += 4`, `frame.size.width -= 6` and `yOffset = 21` (int literals into CGFloat); `[NSFont systemFontSize]` (CGFloat); `%d` and `@(ordinal)` of an int; PseudoTerminal's `number_ + 1` and its iTermWindowType (int) argument. No arithmetic helper or wrapping site.

## Messaging nil
- `+modifiersString` returns nil for None; +stringForOrdinal: tests `!mods` for that case before formatting, so "(null)" never reaches a label.
- -updateLabel sends `[self view]` first so `_label` is set; a controller whose nib failed to load would message a nil `_label` and do nothing.
- `_label.font` in the attribute dictionary is never nil after -awakeFromNib sets the title bar font (a nil would raise in the dictionary literal).
- `*deemphasized` is written unconditionally; every caller passes a real pointer.

## Stored state
Reads kPreferenceKeySwitchWindowModifier (`SwitchWindowModifier`, default kPreferencesModifierTagCommandAndOption, 6) through `+[iTermPreferences intForKey:]`; writes nothing. No NSCoding, arrangement or file. REQUIRES 7 is met by the tests that set each tag and observe +modifiersString and the label.

## Threads
No lock, queue, thread API or timer. Every caller is on the main thread: window creation and window delegate notifications in PseudoTerminal, AppKit's nib loading and layout, the settings UI that posts kPSMModifierChangedNotification (KeysPreferencesViewController.m 505, KeysPages.swift 75, from control actions), and the window menu's title. Concurrency table: all state (the four ivars) is main-thread only; nothing is dispatched.

## Ownership (condition 9)
- PseudoTerminal holds the controller strongly in `_shortcutAccessoryViewController` (alloc at 966, released in its -dealloc at 1213); the title bar nanny adds it to the window's titlebarAccessoryViewControllers, which also retain it.
- The controller holds its view strongly (NSViewController); the view holds the label as its only subview.
- `IBOutlet NSTextField *_label` is a bare ivar in a class compiled without ARC: nib loading stores it without a retain, and -dealloc does not release it. Measured by the light author (tmp/n31/wslabel/ in the main checkout): after NSNib loads the xib with the controller as owner and the pool drains, the label's retain count is 1, its superview's (nibrc.m); the same class compiled with ARC shows 2, the nib retaining a strong outlet (nibarc.m); a manual setValue:forKey:@"_label" under MRR does retain (kvcretain.m), so the nib does not store this outlet through plain KVC.
- So the label is alive only because the view holds it. The code never removes it from the view, so in practice it lives as long as the view, which lives as long as the controller. If anything did remove it, `_label` would dangle.
- The test testTheViewNotTheControllerKeepsTheLabelAlive pins this: the label survives the nib's autorelease pool while it is in the view, and is freed as soon as it is removed from the view while the controller lives on. A port that declares the outlet `weak` keeps this exactly (and turns the dangling case into nil); a strong outlet would keep the label alive past its removal, which this test reports. Which to choose is the port's decision; weak matches.
- No delegate, back pointer, timer or block. The controller registers itself with the default notification center (unretained) in -awakeFromNib.

## -dealloc (4c)
`[[NSNotificationCenter defaultCenter] removeObserver:self]` then `[super dealloc]`; it releases nothing of its own. The removal is not observable: since macOS 10.11, NSNotificationCenter does not message an observer registered with addObserver:selector:name:object: after it is deallocated, and the deployment target is macOS 13. No test can be seen failing under a mutation that drops the removal, so none is written. The port either keeps the removal in a `deinit` or drops -dealloc with a `Swift-Port-Dropped:` line giving that reason; the reviewer decides from this paragraph.

## Manual memory management (condition 9, the full list)
- `[[[NSMutableParagraphStyle alloc] init] autorelease]` and `[[[NSAttributedString alloc] initWithString:attributes:] autorelease]` in -updateLabel: owned by the pool; ARC does the same.
- `[super dealloc]` in -dealloc.
- No other retain, release or autorelease; no inner pointer kept from an autoreleased object; no Core Foundation ownership; no @autoreleasepool.
- Instance variables: `_label` unretained (above); `_ordinal`, `_isMain`, `_titlebarStyle` are scalars.
- Full path order: an `arc` commit (arc.md) moves the .m to iTerm2SharedARC before the port; under ARC the bare ivar becomes strong, which changes the label's lifetime as above, so the `arc` commit must declare the ivar `__weak` (or `__unsafe_unretained`, which keeps the dangling) to keep it.

## Behaviors the tests pin
1. The nib: File's Owner class by name; `view` and `_label` set; the label is the view's only text field; no action or target on it.
2. -awakeFromNib: layoutAttribute Right; label frame (0, 7, 56, 17) from the xib's (0, 3, 62, 17); font `titleBarFontOfSize:systemFontSize`; observer of kPSMModifierChangedNotification (object nil).
3. -setOrdinal: stores; the label shows +stringForOrdinal:'s text; setting it before the view loads loads the view; the xib's "Label" is replaced.
4. Deemphasized text: an attributed string in light gray, right aligned, in the label's font. Plain text: `stringValue`.
5. The notification re-reads the setting and updates the label without a new ordinal.
6. -viewDidLayout: label y = view height - 21, minus 3 more for Regular on macOS 26 and later; x, width and height unchanged; for any style and height.
7. -setIsMain: stores; text color windowFrameTextColor; view alpha 0.5 when the label's effective appearance is closest to DarkAqua, else 1.0, for either value of isMain. The alpha is recomputed only when isMain is set, not when the appearance changes.
8. The three class methods, every branch, the boundaries 9 and 10, 0, negatives, INT_MAX, the unset default, and type values that name no window type.
9. -needsFullScreenMinHeight is NO through the protocol, as the nanny asks.

## Tests (ModernTests/iTermWindowShortcutLabelTitlebarAccessoryViewControllerTests.swift)
Swift against the @objc interface (the header is already in the bridging header; the port keeps the names). The setting is changed only in the test host's defaults suite and restored in tearDown. No window is shown; no timing.
- testNibLoadsWithThisClassAsFilesOwnerAndSetsBothOutlets (1)
- testAwakeFromNibPutsTheAccessoryAtTheRight, testAwakeFromNibMovesTheLabelUpAndNarrowsIt, testAwakeFromNibSetsTheTitleBarFont (2)
- testTheViewNotTheControllerKeepsTheLabelAlive (ownership)
- testSettingTheOrdinalPutsTheShortcutInTheLabel, testSettingTheOrdinalLoadsTheView, testPlainShortcutReplacesTheXibText (3)
- testDeemphasizedNumberIsLightGrayAndRightAligned (4)
- testModifierChangeNotificationUpdatesTheLabel (5, and 2's observer)
- testLayoutPlacesTheLabelFromTheTop (6)
- testIsMainSetsTheTextColorAndDimsOnADarkAppearance (7)
- testModifiersStringForEachSetting, testStringForOrdinalZeroIsEmpty, testStringForOrdinalPrefixesTheModifiers, testStringForOrdinalTenAndAboveIsTheBareNumberDeemphasized, testStringForOrdinalWithNoModifierIsTheBareNumberDeemphasized, testStringForOrdinalWithEmptyModifiersIsTheBareNumber, testTitlebarStyleForEachWindowType (8)
- testDoesNotNeedTheFullScreenMinimumHeight (9)

Mutations: 38, one build behind WSL_MUTATION, pairing in the commit's record (LANE/tmp/wslabel-test/expect.txt); not staged.
## Assertion candidates

Main thread at the entry of each method (every caller is in Threads); `_label` not nil after `[self view]` in -updateLabel; `deemphasized` not NULL in +stringForOrdinal:deemphasized:.


## Hot path
Not hot. -viewDidLayout runs on title bar layout; the setters at window creation and on main-window changes; +stringForOrdinal: when a window number changes (iTermRootTerminalView.m 1603) and for the settings preview. None is per cell, per token or per line. The per-frame PseudoTerminal use the tool names (iTermNotifyOnStatusChangeController.swift 23, `terminalGuid`) does not reach this class.

## Other checks
- Unannotated dependencies: the header has no nullability annotations; +modifiersString is nil for None (nullable); +stringForOrdinal: never returns nil; NSStringITerm's +stringForModifiersWithMask: is nonnull by reading.
- Not a lightweight generic; no unsafe construct for the port to keep (the out parameter `BOOL *` is an `@objc` boundary the callers need; Swift callers see `UnsafeMutablePointer<ObjCBool>`, which the port keeps as its signature).
- Verifying runtime behavior: the tests reach the nib load, layout and drawing state without a window. What they do not reach, the label in a real title bar on macOS 26 and the nanny's full-screen handling, is checked by the orchestrator's choice of VM QA at the port.
