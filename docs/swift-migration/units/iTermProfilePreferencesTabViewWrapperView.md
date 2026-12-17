# iTermProfilePreferencesTabViewWrapperView (full path)

Files: sources/Settings/iTermProfilePreferencesTabViewWrapperView.h (16 lines) and .m (21), ARC, compiled in
iTerm2SharedARC; checked 2026-12-17 at a3c8311b4. One class, an NSView subclass with one ivar
(`IBOutlet NSView *_tabView`) and one override, `-resizeWithOldSuperviewSize:`, which sets the outlet's
frame to the wrapper's bounds widened to at least 565 points. The header declares nothing beyond the class.
Evidence (qualify output, warning survey, snapshot): tmp/wrap/ in lane-2.

## Qualify and census
- Orchestrator's run: `Path: full (not trivial: T2)`; FAIL 3a; MANUAL 3f, 5c. The author's rerun with
  `--db-base 96ddb8256` was refused (exit 16, no answer under lifecycle.md §3; annotate, test, arc commits since the stamp);
  its MANUAL 2, 3d, 3e, 4g (changed files unread) are settled below by whole-tree greps for the class name and for `"_tabView"`.
- T2: `.m:11 instance variable _tabView`. 3a: `PreferencePanel.xib:111 customClass on customView
  id=P2y-de-Vwq` and `PreferencePanel.xib:206 outlet _tabView owned by customView id=P2y-de-Vwq`.
- 3f, settled: the evidence is `... mentions resize, and its unit or module is not current` (93 text hits).
  The one method is NSView's `resizeWithOldSuperviewSize:`; the only sends of it in the tree are `[super
  resizeWithOldSuperviewSize:oldSize]` in other NSView subclasses (iTermDynamicProfileManager.m 1000,
  iTermOpenQuicklyView.m 70, iTermToolWrapper.m 87, iTermFlexibleView.m 85, NSTableView+iTerm.m 70). AppKit's
  autoresizing (the superview's `-resizeSubviewsWithOldSize:`) is the only caller. Ordinary.
- 5c, settled: `ProfilePreferencesViewController.m:332 sends superview to
  iTermProfilePreferencesTabViewWrapperView *`, in `-layoutSubviewsForEditCurrentSessionMode`, reached from
  PreferencePanel.m 657 (`-windowDidLoad`) and 702; the override runs inside AppKit layout. Main thread only.
- 2, 3d, 3e, 4g: one user file; no reflective site; no KVC or KVO site but the nib's outlet. The other
  `_tabView` names (PreferencePanel.m, ProfilesKeysPreferencesViewController.m, iTermShortcutsViewController.m,
  two tests' `value(forKey: "_tabView")`) are other classes' own ivars.

## Users
- PreferencePanel.xib 111: the wrapper (“Wrapper view”, frame 327,0,608,454, width and height sizable) in the
  Profiles tab item's view (1946), holding the hidden “No Profile Selected view” (F3K-0d-Q7D) and the
  “Profiles Tab View” NSTabView (2100, frame -7,0,612,450). 206: outlet `_tabView` -> 2100. 683: the Profiles
  View Controller's `_tabViewWrapperView` -> the wrapper. No action, binding or runtime attribute.
- ProfilePreferencesViewController.m 39 (import), 80 (`IBOutlet iTermProfilePreferencesTabViewWrapperView
  *_tabViewWrapperView`), 332 and 338 (`superview`, `setFrame:`: NSView API only). It already imports
  iTerm2SharedARC-Swift.h (32, 33), so the port only removes line 39.
- project.pbxproj: the .m in iTerm2SharedARC's Sources (19364); the .h in two Headers phases (15795, 16106).

## Outlet, nib loading and nil
- The nib sets the outlet by key-value coding with the key `_tabView`: KVC looks for `set_tabView:`, then an
  ivar named `_tabView`. A Swift property `tabView` with no Objective-C rename matches neither, and nib
  loading would raise NSUnknownKeyException. The port writes `@IBOutlet var _tabView: NSView?` (getter
  `_tabView`, setter `set_tabView:`, runtime ivar `_tabView`), as CommandHistoryPopup.swift 30 does for
  `_tableView`; `@IBOutlet @objc(_tabView) var tabView` would also connect, but the xib, KVC and the tests
  all use the plain name.
- Nib loading decodes views with `-initWithCoder:`, then connects outlets, then sends `-awakeFromNib`. The
  Swift class declares no initializer and defaults the property to nil, so it inherits `init(frame:)` and
  `init(coder:)` (traps.md, “A window subclass loaded from a nib traps ...”: the same mechanism).
- `_tabView` is nil in an instance not made from the nib, and possibly if AppKit resizes the Profiles item
  view before the outlet is connected (not verified by running). The send to nil does nothing; super still
  sets the wrapper's frame. Port: `_tabView?.frame = frame`.

## Behavior rows (each is a test below)
1. `super` first: it applies the wrapper's autoresizing mask to its own frame, so `bounds` read afterwards
   is the new size. Super called after, or not at all, reads the old bounds.
2. `self.bounds`, not `self.frame`: the tab view gets the bounds origin (0,0 unless moved; nothing in the app
   moves it) and the bounds height, not the wrapper's position in its superview.
3. `MAX(frame.size.width, 565)`: the int 565 is promoted to CGFloat (double on both architectures); no
   narrowing. Above 565 the width is kept; at or below, 0 and negative included, it is 565 and the tab view
   overhangs the wrapper. Port `max(frame.size.width, 565)` in that order: for NaN both MAX and Swift's
   `max(x, y)` (`y >= x ? y : x`) return the width, `max(565, width)` would not. NaN is unreachable here.
4. Only the outlet view is re-framed; the sibling “No Profile Selected view” keeps its autoresized frame.
5. `-setFrame:` on the wrapper (ProfilePreferencesViewController.m 338) does not call this method.

## Checks that found nothing
- Strict-set warnings: 0 (warning_survey.py run --mode strict --file on the .m, arm64 and x86_64).
- Superclass NSView; no subclass, category or protocol (grep of the tree; qualify T8).
- Stored state: none (qualify 7, 3c). Unannotated dependencies: none (it uses only NSView).
- Ownership: held by its superview and the Profiles View Controller; holds `_tabView` (its subview) strongly; nothing else.
- Threads and locks: none (qualify 5a, 5b, T3); main thread only. No assertion: AppKit calls the override.
- Arithmetic table: no helper site; the one conversion is row 3. No assumption worth an assertion.
- Unsafe constructs the port keeps: none (qualify T6).
- Hot path: no. Once per size change of the settings window's Profiles view, three assignments.

## Runtime snapshot (runtime_snapshot.sh, Development arm64 ASan), tmp/wrap/before.txt
`language objc`, superclass NSView, `ivar _tabView types=@"NSView" ownership=strong`, instance methods
`-.cxx_destruct` and `-resizeWithOldSuperviewSize: types=v32@0:8{CGSize=dd}16 also-implemented-by=-NSView`;
no property or class method. After the port expect `language swift`, the same ivar name, added `-_tabView`,
`-set_tabView:` and inherited initializers, and `-resizeWithOldSuperviewSize:` unchanged.

## Plan
1. `test`: the tests below. No `annotate` (the header declares nothing and the port deletes it), `arc`,
`undynamic` or `explicit` (ARC, no dynamic dispatch, no strict warning). 2. `port`: add
iTermProfilePreferencesTabViewWrapperView.swift in sources/Settings, delete the .h and .m, drop
ProfilePreferencesViewController.m 39, project file by pbxproj_swap.py. Declaration:
`@objc(iTermProfilePreferencesTabViewWrapperView) class iTermProfilePreferencesTabViewWrapperView: NSView`,
`@IBOutlet var _tabView: NSView?`, `override func resize(withOldSuperviewSize oldSize: NSSize)` (super,
`var tabFrame = bounds`, `tabFrame.size.width = max(tabFrame.size.width, 565)`, `_tabView?.frame = tabFrame`).

## Tests (ModernTests, Swift). A wrapper from `init(frame:)` in a superview, outlet set with
`setValue(tab, forKey: "_tabView")`, then `resize(withOldSuperviewSize:)`:
- 800 x 400: tab frame equals bounds; 300 x 200: (0, 0, 565, 200); exactly 565; zero and negative width:
  565, the negative case recording what AppKit's bounds report (row 3).
- bounds origin (10, 20), frame origin (327, 0): tab origin (10, 20) (row 2).
- width-sizable wrapper, superview widened from 1000 to 1200: tab width is the wrapper's new width (row 1).
- nil outlet: no crash, the wrapper still autoresized. A sibling subview keeps its frame (row 4).
- the real nib, loaded with `SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel())`
  (SettingsTestSupport.swift 197; a private model, window closed after): `_profilesViewController`'s
  `_tabViewWrapperView` has class name `iTermProfilePreferencesTabViewWrapperView`, its
  `value(forKey: "_tabView")` is the controller's `_tabView`, and narrowing its superview (or, if AppKit does not call it, a direct call) gives width 565.
Runtime verification: these tests, including the real nib with its real owner; no app change or VM.
