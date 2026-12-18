# Settings window rewrite: design doc

Status: design agreed 2026-11-27; implementation started (phase 0).
Committed under docs/ with the user's permission. Keep this file up to date as work
progresses; it is the hand-off document after context compaction.

## Goals

1. Settings UI built entirely in code: no XIB/NIB files in the end.
2. Presentation independent of content: e.g. switch to a macOS-style sidebar window
   without touching any individual setting.
3. Faster opening: build pages lazily (today every pane's awakeFromNib runs on open).
4. Small units: one page object per navigable page (today GeneralPreferencesViewController.m
   is 5,016 lines, 116 outlets, ~1,750-line awakeFromNib covering 10 sub-tabs + AI's 3).
5. First-class concepts for things that are ad hoc today: help buttons, conditional
   enabling/visibility, visual hierarchy (refinement).
6. Never break the app while partially ported; no duplicated code between old and new.

## Research summary (2026-11-26)

- `sources/Settings/Base.lproj/PreferencePanel.xib`: 11,606 lines, ~1,000 views, 966 outlet
  and 407 action connections (296 to `settingChanged:`), 313 `tag=` values, 1,126 localized
  strings x 43 locales keyed by object ID (e.g. `0BQ-Y1-sdD.title`), 48 tab items, ~24
  controllers instantiated inside it. 14 smaller XIBs in the same folder; ~16k lines total
  including Hotkey and StatusBar setup XIBs.
- Layout is all fixed frames + autoresizing; 0 constraints except the search results window.
  Frame-shifting code: `OptionalEnclosure.swift` (enclosures by profile type),
  `SettingsSectionGrower.swift`, `iTermSizeRememberingView`.
- Logic is already mostly code: ~330 `defineControl:key:relatedView:type:` calls fill a
  control->`PreferenceInfo` map (17 types; blocks for shouldBeEnabled, onChange, observer,
  onUpdate, customSettingChangedHandler...). Default tables in `iTermPreferences.m:732`,
  `iTermProfilePreferences.m:978`.
- Search index reads live controls at defineControl time
  (`iTermPreferencesBaseViewController.m:619-722`); reveal + scrim at `PreferencePanel.m:1379,1559`.
  `allSettings` (`PreferencePanel.m:~877`) is used by `ProfileBoolSettingCatalog.swift`,
  `SetProfileBooleanTrigger.swift`, `SettingPopupView.swift`, `toggleSetting:`.
- Odd IB features in Settings XIBs: 3 bindings (all `enabled` <- `hasSelection` on
  ContextMenuActionPrefsController, PointerPrefsController, TriggerController), 2 unused
  NSUserDefaultsController objects, 15 runtime attributes in PreferencePanel.xib
  (`helpText` x9 on iTermPopoverHelpButton, unlocalized; `alphaAllowed` x3 on
  iTermSettingsColorWell; `hiddenFromActions` x2 read by SettingPopupView/ProfileBoolSettingCatalog;
  `shiftsViewsBeneath` x1 read by OptionalEnclosure.swift:340). All windows set
  `autorecalculatesKeyViewLoop="NO"`; 138 hand-wired `nextKeyView` in PreferencePanel.xib.
  36 accessibility overrides, 137 identifiers, 42 tooltips. No formatters, array controllers,
  first-responder actions, or outlet collections.
- Custom controls of note: iTermSettingsCheckbox x75, iTermSettingsColorWell/CPKColorWell x31
  (keep CPK; use `initWithFrame:colorSpace:`, set alphaAllowed), iTermSlider x11 (inner slider
  only found in awakeFromNib: needs a code init), ModalEnclosure family, iTermBadgeConfigurationBadgeView,
  EventMonitorView, iTermImageWell, iTermPlaygroundTextView (TextKit 1),
  iTermStatusIndicatingTextFieldCell x7, SearchableComboView.xib (framework nib).
  77 popups store selection in the item tag; 2 legacy NSMatrix radio groups.
  macOS 26: keep `prefersCompactControlSizeMetrics` (PreferencePanel.m:~1641).
- Help buttons: ~25, six different behaviors (PopoverHelpButton helpText ->
  it_showWarning(withMarkdown:), it_showWarningWithMarkdown in IBActions, open docs URL
  (csiuHelp:, titleHelp:, pythonAPIAuthHelp:), modal iTermWarning (emulateUsKeyboardHelp:,
  snippet help:), iTermTextPopoverViewController (showLeaderHelp:), bundled .md (aiPromptHelp:)),
  three control sizes, ad hoc placement.
- Enabled state: 31 shouldBeEnabled blocks with hand-maintained
  `addShouldBeEnabledDependencyOnSetting:` lists (can drift: AppearancePreferencesViewController.m:311
  depends on `isUIElement` and advanced `statusBarIcon` with no registered dependency: a real
  pre-existing bug, user may want it fixed separately), ~230 setEnabled and ~277 setHidden calls.
- VC overrides in pane VCs: awakeFromNib everywhere; viewWillAppear in 4 (Keys, ProfilesAdvanced,
  ProfilesColors, ProfilesTerminal), viewWillDisappear in Colors, keyDown in WindowArrangements
  (Delete), validateMenuItem in ProfilesGeneral/ProfilesText/Snippets. Base-class hooks overridden:
  layoutSubviewsForEditCurrentSessionMode 8, reloadProfile 7, keysForBulkCopy 7, windowWillClose 6,
  minimumWidth 5, preferenceDidChangeFromOtherPanel 2, willReloadProfile/willDeselectTab/
  saveDeferredUpdates/updateBrowserSpecific/amendedKey (Colors light/dark) 1 each.
- ~11 ModernTests depend on XIB internals (e.g. HotkeySettingsLabelLayoutTests.m,
  XibCatalogGapLocalizationTests.swift); 18 test files reference PreferencePanel.
- Swift migration rules (docs/swift-migration/hidden-callers.md §4): ports keep `@objc(Name)` and
  never edit XIBs in a port commit. Check docs/swift-migration/claims.md before touching an old
  Settings controller.
- Original research reports were in a session scratchpad and may be gone.

## Decisions

### Toolkit
AppKit, in code. Not SwiftUI (search highlight needs a real NSView per control; AppKit-only
custom controls; macOS 13 SwiftUI gaps such as @Observable needing 14, focus/Tab bugs, Table
lacking onMove; iTerm2 Buddy only understands iTermWarning). SwiftUI allowed only as a leaf
inside NSHostingView, never for searchable controls, prompts, or the profile list.

### Declarative tree, plain initializers (no result builders)
User finds result builders nearly impossible to analyze/debug. Use initializers taking array
literals typed `[any SettingsNode]` (fast type checking, errors on the right element,
breakpoints work). Build-time conditions must be explicit (`cond ? [...] : []` or `.only(if:)`).

```swift
TerminalOnly([
  Section("Cursor", [
    Row("Cursor boost:", Slider(.cursorBoost, range: 0...80)),
    Checkbox("Use HDR cursor when available", .hdrCursor)
      .help("…")
      .hiddenFromActions()
      .refinedBy([
        Row("Brightness:", Slider(.hdrCursorBrightness, range: 0...16)),
      ]),
  ]),
  Section("Cursor Shape", [
    Popup(.cursorType, [
      Item("Box", tag: CURSOR_TYPE_BOX),
      Item("Vertical Bar", tag: CURSOR_TYPE_VERTICAL),
    ]),
  ]),
])
```

- The tree is DATA, not views. Consumers: the AppKit renderer (NSGridView/NSStackView, calls
  the existing defineControl: through one adapter), and non-visual readers (search index,
  allSettings, ProfileBoolSettingCatalog, setting picker, tests).
- Nodes are semantic: Category / Page / Section / Row / Toggle(Checkbox) / Popup / Slider /
  TextField / Table / Custom. Presenter decides widgets (checkbox vs switch) and layout.
- Typed keys `GlobalKey<T>` / `ProfileKey<T>`: GENERATED from the existing default-value
  tables; a test fails if a key lacks a wrapper.
- Popup tags explicit in source (they are stored values).
- Titles take a localized type only (unlocalized String won't compile).
- Modifiers for formerly-IB attributes: `.hiddenFromActions()`, `.alphaAllowed()`, `.help(...)`,
  `.keepsSpaceWhenHidden()` (old shiftsViewsBeneath = NO).
- Escape hatches: `.ref(ControlRef<T>)` typed handle filled at build time; `.onChange {}`;
  `.onBuild {}`; `Custom { makeView() }` (must size itself with Auto Layout, no width assumptions).
- Identity: a setting is identified by its KEY (+ scope), never by location; breadcrumb paths
  computed for display only. Keyless controls get a stable node id.

### Help (first-class)
`.help(localizedMarkdown, learnMore: URL?)`, `.help(markdownResource: "ai-prompt-help")`,
works on any node including Section. One presentation: transient popover anchored to the
button, markdown, optional "Learn more" link. Presenter owns placement (trailing help column
in the grid, uniform size). Help text feeds search (low weight) and the picker. XIB mode
retargets the existing XIB help button (match by action selector or helpText) so content
lives only in define(); old …Help: IBActions get deleted.
OPEN: should link-only help open the URL directly instead of a popover?

### Conditions (first-class)
`.enabled(when: Condition, because: "…")`, `.visible(when: Condition)`.
Condition is data: `.setting(key, .isOn | .equals(tag) | .in([...]) | .isEmpty | .greaterThan(n))`,
`.state(.accessibilityTrusted | .isUIElement | .gpuAvailable | …)` from a registry of named
observable state sources (each declares how to read + how to observe), `.profileType(.terminal)`,
`&&`, `||`, `!`, escape `.custom(name, evaluate:, changes: [notifications])`.
Dependencies are DERIVED from the condition (no hand-maintained lists).
Disabled reason shown consistently (dim secondary text + tooltip; optional fix action).
`.whenDisabled(showValue:)` for forced values (menu bar item pattern).
`TerminalOnly([...])` = `.visible(when: .profileType(.terminal))`.
XIB mode compiles to shouldBeEnabled + auto dependency registration.

### Refinement / visual hierarchy (first-class)
`.refinedBy([...])`, `.refinedBy(when: predicate, [...])`. Children render below and inset
(child aligns with parent's title text). Children implicitly enabled only when a checkbox
parent is on; `.independent` opts out; disabled not hidden by default. 1 level typical, 2 max.
Search/picker show "Parent › Child". In XIB mode the implicit condition may change old-window
behavior: the conversion test flags it and each case is decided explicitly.

### Window and navigation (new presenter)
- Fixed width like System Settings; height user-resizable. Pages always scroll vertically.
  Labels wrap. A per-page, per-locale test enforces that every page fits its real width.
  Drop per-pane sizing (iTermSizeRememberingView, iTermPreferencePanelSizing).
- (Superseded 2026-12-01, see below: an accordion outline.) Sidebar shows ONE list at a time.
  Choosing an item with children REPLACES the list with that level; the path is shown as
  stacked clickable "‹ Parent" rows at the top of the sidebar. User HATES fully expanded
  outline views here (too dense) and rejected side-by-side Miller columns (wasted space).
- Profiles exception: two vertical lists. Setting categories in the sidebar (same push/breadcrumb
  behavior; e.g. Keys › pushes General / Key Bindings), plus a second column of profiles
  (reuse ProfileListView: filter, tags, + − ⋯, bulk), then the page. Selections persist
  independently. Page title names the profile. Pages under Profiles get ~200pt less width.
- Two presenters from the start (classic tabs + sidebar) to keep content/presentation honest.
- Search/deep links build the breadcrumb stack for the destination; presenter implements
  `reveal(path)`. Scrim cutout must update on resize/scroll; call layoutSubtreeIfNeeded first.
- DECIDED 2026-11-30 (user): grouped form, like System Settings (rounded boxes of rows,
  title leading, control trailing, a group's title above its box; a row of checkboxes becomes
  a group titled by the row label, its colon dropped); page width 715pt (sidebar extra).
  Sidebar icons via the SFSymbol enum.
- DECIDED 2026-11-30 (user): boxes are set apart by a shade, not a border, as in System
  Settings; separators between a box's rows stay. A border comes back only with Increase
  Contrast. Not yet seen toggling Increase Contrast live with the window open (check in VM QA).
- DECIDED 2026-11-30 (user): checkboxes, not switches: the box leads and its title follows
  (clicking the title clicks the box). Scroll bars hide when there's nothing to scroll.
- DECIDED 2026-11-30 (user): search field at the top of the sidebar; while it has a query the
  results replace the navigation, each with its page's path. Choosing one shows its page and
  tints the setting's row for a moment; for a page not converted yet, its placeholder's button
  opens the classic window to the setting. Clearing the field returns to the navigation where
  the page shown is. Find focuses the field. Results use the default profile's type.
  - DECIDED 2026-12-08 (user): search doesn't load the classic window. PagesSettingsSearch
    indexes documents made from the pages (SettingsSearchIndex) with the classic window's
    engine (iTermPreferencesSearchEngine). A document has the control's title or row label,
    its tooltip and help, its choices, the page and section titles, and the words the classic
    window found it by where they differ (searchKeywords, searchDocument; the classic panes'
    hand-added documents). SettingsSearchIndexTests checks that every classic document's words
    find the same setting in the new window, with listed exceptions (tooltips the classic XIBs
    copied from other controls, placeholder items, filler words). Edit Session indexes its own
    tree, leaving out controls hidden while editing a session; Settings leaves out controls
    shown only then. Search keywords that only repeat a control's own text were pruned
    (2026-12-09), and their translator comments say what each finds, not where it came from.
  - 2026-12-09: classic-parity checks (SettingsToolTipTests and audits): every classic tooltip
    is shown as a tooltip or help unless listed as rewritten or copied by mistake; menus,
    ranges, placeholders, help buttons and enabled/hidden rules were compared and match.
- DECIDED 2026-11-30 (user): the donate message is in the title bar, as in the classic window.
- DECIDED 2026-12-01 (user): the sidebar is an outline after all, but only the way to the
  selection is expanded (an accordion), so the whole hierarchy is visible without the density
  of a fully expanded outline. This replaces the one-level-at-a-time list and its “‹ Parent”
  rows (they looked un-Mac-like, and going up left a page from elsewhere showing). No
  disclosure triangles: selecting is the only way to expand. Choosing a category selects the
  page last visited in it, or else its first, at every level. Back and forward buttons in the
  title bar (a navigational toolbar item) go through the pages selected, as in System Settings.
  The page's path is the window's subtitle, as plain text (clickable breadcrumbs were tried and
  dropped as unnecessary with the outline).
- DECIDED 2026-12-01 (user): under the profile list, the tag toggle (SF Symbol tag) is at the
  left and +, − and the actions menu are one segmented control at the right, clear of the
  window's bottom corners. The list has no table header. Its filter field is moved out of
  ProfileListView (searchFieldPlacedElsewhere), sits on Liquid Glass, and is lined up with the
  sidebar's search field.
- DECIDED 2026-12-01 (user): Edit Session stays a separate window, so it and Settings can be
  open at once (an exception to one Settings window at a time). It edits the session's own
  profile (ProfileModel.sessionsInstance), has no profile list, and lists only Profiles places.
  Its General page is a separate page (name, badge, titles, change profile, title lock), not
  Profiles › General with parts hidden. Steps: route the classic panel's bookkeeping (follow
  the current session, its profile's guid, refresh, close) through SettingsRouter
  with no visible change; then the new window behind the advanced setting, unconverted pages
  opening the classic Edit Session panel; then its General page; then following, and VM QA.

### Lazy initialization
- define() must be side-effect free and view-free (just returns the tree); VC/page init does no
  work. Debug assertion that no view loads during define().
- Open builds the shell + selected page only; other pages on first show, then cached.
  Profile switch rebinds values, never rebuilds. Search index built from the tree text on first
  keystroke or at idle, cached per locale.
- Expensive in-page content lazy by default (encoding/font menus, ProfileListView, AI models,
  CPKColorWell setup), e.g. `items: .lazy { … }`.
- Verify with work-count tests (opening builds exactly one page), never timing tests.

### Pages are lightweight objects (DECIDED)
`final class StartupPage: SettingsPage` with `define()`, optional hooks `pageWillAppear()`,
`pageWillDisappear()`, `commitPendingEdits()` (replaces windowWillClose/saveDeferredUpdates/
willDeselectTab), `profileDidChange()`, and a `PageContext` (window for sheets/iTermWarning,
current scope, `reveal(settingKey:)`, show help, open URL). One generic host VC owns the
NSViewController lifecycle. Mapping of old hooks: layoutSubviewsForEditCurrentSessionMode ->
`.visible(when: !.state(.editingCurrentSession))`; updateBrowserSpecific -> profileType
condition; keysForBulkCopy -> derived from page keys (+ `.excludedFromBulkCopy()`);
minimumWidth -> gone; popup check marks -> `Item(..., checked: {})`; Delete key -> table
`.onDelete {}`; Colors amendedKey -> an "appearance variant" scope concept.
One page per navigable leaf (tab, sub-tab, sub-sub-tab). Categories with children are plain
nodes. Cross-page coupling only via setting keys/named state. Shared logic (e.g. AI models)
goes into non-VC helper objects.

### No duplication: one define() drives both windows (user's design)
- XIB mode: the old VC (instantiated by PreferencePanel.xib) acts as a container. In
  awakeFromNib it creates its page objects and runs each page's define() through the Legacy
  adapter, which finds the XIB control for each node via `.xib("outletName")` (a STRING
  resolved by KVC on the container's ivar, e.g. "enableRTL" -> _enableRTL), then calls
  defineControl:. Declared labels/tags/attributes are asserted equal to the XIB control
  (this replaces a separate parity test). A node with no XIB control gets inserted in code
  (SettingsSectionGrower precedent) so XIBs stay frozen.
- Code mode: the new window's renderer creates controls and lays out the tree.
- IBOutlets NEVER move. They stay in the old .m until the XIB is deleted; new Swift pages have
  no IBOutlets. What moves per sub-tab: defineControl setup, actions (adapter retargets
  target/action of every claimed control to the page; container IBActions then deleted),
  delegates/data sources (retargeted), state and helpers. Non-control outlets (other VCs,
  panels) stay on the container and feed PageContext. Container ends as outlet ivars +
  awakeFromNib, deleted with the XIB. Assert container doesn't disable
  accessInstanceVariablesDirectly.
- XIB-connected things without outlets (labels, boxes, help buttons, enclosures) are no-ops in
  XIB mode; a test asserts every XIB control/label in a converted pane is claimed by a node.

### Quarantine and end state
- All XIB-mode code lives in `sources/Settings/Legacy/`; a lint/pre-commit check forbids
  references from outside. Pages never call defineControl:/PreferenceInfo directly (one adapter).
- After the old window is deleted: delete Legacy/, XIBs, facade setting, snapshot tests, old
  string keys; compile errors drive cleanup; replace PreferenceInfo/defineControl/
  iTermPreferencesBaseViewController with a native Swift binding layer without touching pages.

### Process decisions (DECIDED 2026-11-27)
- Folders: `sources/Settings/Framework/`, `Pages/`, `Window/`, `Legacy/`; target iTerm2SharedARC.
- Strings (REVISED 2026-11-28, user): the build's extraction (tools/extract_strings.sh) collects
  all Swift String(localized:)/LocalizedStringResource into the single
  xcstrings/Localizable.xcstrings, so the new Settings strings go there too, with `Settings.` key
  prefixes (no separate catalog). Originally: one `Settings.xcstrings`, keys `Settings.<settingKey>.title` / `.help` /
  `.item.<tag>`; a script copies translations from old XIB object-ID keys (check
  docs/localization.md; run `make extract-strings` per CLAUDE.md).
- Landing: make each change directly on master. For EVERY change: have a fresh subagent review
  it; add tests that validate each finding; fix valid findings and make the tests pass;
  re-review and iterate until findings are trivial or none. (Commit only when user asks? The
  user said "make a change on master"; confirm commit/push expectations if unclear.)
- Advanced setting: visible in Settings > Advanced, marked experimental/incomplete, default off.
- Snapshots: enabled/hidden state per dependency setting on and off (found from
  shouldBeEnabled blocks and enclosures) plus once per profile type; not all combinations.
- New code in Swift; avoid new ObjC (CLAUDE.md): only minimal call sites in existing .m files.

## Rollout plan

Invariants: old window is the default and unchanged except reviewed snapshot diffs; stored
values never change (both windows use the same keys/values); every commit leaves both windows
working; new window behind the advanced setting; only one Settings window open at a time.

0. Measure + safety net (no behavior change)
   a. Signposts + DLog timings around window load (nib + all awakeFromNib), show, and
      search-index build. Capture a baseline.
   b. Snapshot tool: per-pane golden files from the current XIB build: keys, titles,
      popup items/tags, alphaAllowed, hiddenFromActions, helpText, a11y ids, tooltips,
      enabled/hidden under dependency on/off + per profile type, search docs, allSettings
      paths, key-view order. Stored under ModernTests/Resources/ (e.g. SettingsSnapshots/);
      env var to regenerate. Tests must not mutate the user's real defaults.
1. Entry-point facade: every way of opening Settings (menu, Edit Session, open profile, search,
   openToPreferenceWithKey:, API, URL schemes, possibly Buddy) goes through one facade that
   still opens the old window. Inventory entry points at the start of this phase.
2. Core library, unused: nodes, typed-key generator, Condition + state registry, help,
   refinement, SettingsPage/PageContext. Unit tests on pure data.
3. Legacy XIB adapter; convert ONE small pane (Pointer or Profiles › Terminal) in the OLD
   window. Snapshots must be identical.
4. New window shell behind the advanced setting: sidebar + breadcrumbs + profile column +
   renderer; unconverted pages show a placeholder with "Open in Classic Settings" (opens old
   window at that page via the facade). Do NOT embed old panes or split the old XIB.
5. Convert pages one per commit, simplest first; Profiles › Colors and General › AI last.
   Big VCs move one sub-tab per commit. Per commit: snapshots unchanged or diffs approved;
   width test in all locales; opening builds only that page; every XIB control claimed.
   Occasional VM QA per docs/vm-qa.md (ask user which VM).
6. Consumers (search, allSettings, ProfileBoolSettingCatalog, toggleSetting:, SettingPopupView)
   use the union of tree (converted pages) + old panel (rest); a test checks the union equals
   the snapshot list. Tree-only once complete (also removes the cost of loading the old panel
   just to list settings).
7. Dogfood; flip the default explicitly with release notes (never silently); keep old window a
   release or two; delete Legacy/ etc.

Rules during the transition: a new setting on a converted page goes only in define(); on an
unconverted page add it the old way or convert the page first; update snapshots in the same
commit. Check swift-migration claims before touching old Settings controllers.

Biggest risk: conversions change the old window's wiring, which all users run. Snapshots must
exist before the first conversion.

## Progress log

- 2026-11-27: On master (fast-forwarded to b406bea66). Started phase 0a.
  - Created `sources/Settings/Framework/SettingsSignposts.swift` (git-added): ObjC-visible
    `iTermSettingsSignposts` with `measureWindowLoad:`, `measureShow:`,
    `measureBuildSearchIndex:` (OSSignposter subsystem com.googlecode.iterm2.Settings +
    DLog of ms). NOT yet in project.pbxproj and call sites NOT yet added.
  - `tools/add_file_to_xcodeproj.rb` falls back to full re-serialization (a ~590-line
    unrelated diff) when it must create a group; adding a hand-made Framework PBXGroup first
    did not help. Plan: hand-edit pbxproj following SettingsSectionGrower.swift's four
    entries (PBXBuildFile line ~4842, PBXFileReference ~9138, group child ~13397, Sources
    phase ~20908), with a new `Framework` PBXGroup as a child of the Settings group
    (A6B14FF42F9852CB006C7417, next to Profiles A6B14FF52F98532E006C7417).
  - Planned call sites in PreferencePanel.m: wrap `[super window]` in `-window` when not yet
    loaded (line ~836) with measureWindowLoad:; wrap body of `runAndShow:` (~855) with
    measureShow:; wrap body of `buildSearchEngineIfNeeded` (~1433) with
    measureBuildSearchIndex:.
  - DONE: pbxproj hand-edited (Framework group + 4 entries); call sites added in
    PreferencePanel.m (-window when not loaded, runAndShow:, buildSearchEngineIfNeeded).
  - DONE: `ModernTests/SettingsOpenPerformanceTests.swift`, opt-in via
    `TEST_RUNNER_ITERM2_SETTINGS_PERF=1 tools/run_tests.expect ModernTests/SettingsOpenPerformanceTests`.
    BASELINE (2026-11-27, nib load only, measured with manual start/stop):
      - No ASan (Benchmark test plan): 0.318 s average (0.31 to 0.33 s, RSD 2.6%).
      - ASan (normal ModernTests): 0.575 s average.
    To get the no-ASan number: temporarily add SettingsOpenPerformanceTests to
    ModernTests/Benchmark.xctestplan selectedTests and run
    `TEST_RUNNER_ITERM2_SETTINGS_PERF=1 xcodebuild test -project iTerm2.xcodeproj -scheme ModernTests -testPlan Benchmark -only-testing:ModernTests/SettingsOpenPerformanceTests CODE_SIGN_IDENTITY= CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO`
    then restore the plan.
  - CORRECTION: the "leak" reported during phase 0a was NOT real. A closed
    panel's VCs and controls are freed once the run loop turns (deferred release; in the app
    the run loop always turns). Two test artifacts made it look like a leak: measure()
    iterations never turned the run loop, and reading weak pointers from NSPointerArray
    autoreleased the survivors into the test's outer pool. Fixed in the follow-up commit:
    tests turn the run loop (bounded by turns, not time) and check survivors inside an
    autoreleasepool; XCTExpectFailure removed. The earlier rising times (2.3 to 4.3 s) were
    the same artifact.
  - Tip: `leaks` does not work under ASan; use the Benchmark plan to run a probe without
    ASan (`leaks <pid> --traceTree=<addr>` from inside the test process).
  - Phase 0a, the correction and Phase 0b commit 1 were later squashed (user request) into
    14bb7b058 "Add a Settings load benchmark and snapshot tests for the Settings window".
- 2026-11-27: Phase 0b, commit 1 (structural snapshot): DONE after 7 review rounds.
  - `ModernTests/SettingsTestSupport.swift`: SettingsPanes.viewControllers(under:) (walks view
    tree incl. unselected tab items via nextResponder), otherTabViewControllers(under:) (non-base
    pane VCs such as Advanced/Arrangements), children(of:), turnRunLoop(until:maxTurns:).
  - `ModernTests/SettingsSnapshotTests.swift` + golden files in
    `ModernTests/Resources/SettingsSnapshots/*.json` (one per pane + `_allSettings.json`).
    Regenerate: `TEST_RUNNER_ITERM2_UPDATE_SETTINGS_SNAPSHOTS=1 tools/run_tests.expect ModernTests/SettingsSnapshotTests`.
    On mismatch the actual output is written to `tmp/<folder>-actual/` (e.g. `tmp/SettingsSnapshots-actual/`) for diffing.
  - Declared existing `-[ProfilePreferencesViewController tabViewControllers]` in its header
    (the Web sub-tab's tab item is removed for non-browser profiles, so the view walk misses it).
  - Nondeterminism found and normalized (keep in mind for the new system's tests too):
    keyless searchable controls get a NEW UUID a11y identifier + search doc identifier on every
    load (`addViewToSearchIndex:` in iTermPreferencesBaseViewController.m:~524) -> "<uuid>";
    allSettings order comes from hash tables -> sorted; AppKit inserts private views
    (_NSCoreHostingView, NSVisualEffectView) into key view loops on some runs -> Tab order is
    recorded only between focusable controls; a placeholder contains the test app's per-run
    Application Support folder -> normalized; iTermSlider's inner stepper copies the slider's
    range at a varying time (blur radius slider max is 64 in code vs 100 in the XIB; the
    stepper sometimes still has 100: a small pre-existing quirk) -> iTermSlider internals skipped.
  - Machine/user-data/value-dependent popup items recorded as "dynamic": keys KeyboardLocale,
    Character Encoding, Bell Sound, Screen, Title Components; font pickers (Affordance,
    FontFamilyMemberPickerView); popups whose first item is "Color Presets…" or "Add Preset";
    actions ollamaRegularModelChanged:, ollamaBudgetModelChanged:, defaultAIModelPopupDidChange:,
    profileChanged:, usageProviderChanged:. The semantic history editor list is deterministic
    (every editor is always listed; only enabled state depends on installed apps), so it IS
    recorded.
  - Review round 1 fixes: Tab-order names never use a popup's selected title (class + action
    instead); otherControls sorted (view order changes when a pane moves to code; Tab order
    records what users see); Profiles pane's aggregated search docs not recorded twice;
    menu items record representedObject (stringPopup stores it) and hidden state; sliders record
    isContinuous; controls record formatter class and key equivalent; image-only buttons'
    placeholder titles and image-derived a11y labels (SF Symbol descriptions vary by OS) are
    dropped; numbers formatted by the test; fixed marker if JSON fails.
    testSnapshotsDoNotDependOnSettingValues changes settings between two snapshots and asserts
    equality (verified it fails if popups are named by title).
  - Contracts/caveats: Tab order is the key view loop as wired in nib or code; the window is
    never shown, so panes relying on AppKit's recalculation record none (a converted pane that
    changes this will diff; decide per pane). Anything populated in viewWillAppear or async
    (e.g. General's AI plugin status label "Checking plugin status…") is captured in its
    initial state. The Workgroups editor lives under Arrangements, so Workgroups UI changes
    diff WindowArrangements.json. Target objects are deliberately NOT recorded (they move from
    old VCs to page objects during the rewrite).
  - Review round 2 fixes: labels/tooltips normalized when they reflect a value or the
    machine ("LANG=..." custom locale guess, "Authorizes with ..." AI key hint); image-derived
    a11y labels detected by removing the image and checking whether the label goes away
    (catches bundle images such as WarningSign/CheckMark that reflect setting values);
    non-editable NSImageViews not counted as focusable; Advanced's search docs recorded; the
    value-independence test now flips the AI vendor (the AI model is ignored while "use
    recommended model" is on) and restores raw defaults values (unset stays unset), asserting
    the restore.
  - Review round 3 fixes: popup accessibility labels equal to the popup's title or selected
    item are dropped (Title Components pull-down showed the profile's components, e.g. "Job");
    iTermImageWell internals skipped (overlay says whether the profile has an image); the
    value-independence test also flips KEY_TITLE_COMPONENTS on every profile (restored after).
    Known residual risks: the Workgroups editor's "50%" readout assumes nothing is selected;
    label normalization rules are global prefixes.
  - Review round 4 fixes: replaced the global "LANG=" / "Authorizes with " prefix rules with
    SettingsSnapshotter.outletsWithTextSetInCode, an explicit list (pane class -> outlet names)
    of views whose text/tooltip the code sets from values or the machine; they record
    "<set in code>". Outlets are read with object_getIvar (not KVC: a same-named method can
    shadow the ivar, e.g. -alwaysOpenLegend), and a missing outlet fails the test. Current
    list: General alwaysOpenLegend, mainAIAPIKeyHint, aiPromptWarning; ProfilesGeneral
    reasonShellIntegrationDisabledLabel; ProfilesTerminal localeName; ProfilesWindow
    backgroundImageLabel; ProfilesSession sleepStatus. KEY_SHORTCUT items are "dynamic"
    (renamed to include profile names). The profile restore is asserted too.
    WHEN CONVERTING A PANE: if one of these outlets moves, update the list.
  - Review round 5 fix (the big one): snapshots now use a PRIVATE ProfileModel
    (`-[ProfileModel initWithName:]`, newly declared in ProfileModel.h; non-shared models have
    no prefs_ and are never saved) holding one profile with only a guid and name, so all profile
    values are defaults. This removes dependence on the test domain's profiles and on test
    order; profile-dependent text (command placeholder, unit items, icon item, semantic history
    caveat, title components) is now deterministic and recorded as coverage. The
    value-independence test flips only GLOBAL settings (which still come from the shared test
    domain). Also: search keywords of keysWithDynamicItems recorded as "dynamic" (bell sounds
    from an async scan, OS encodings); key mapping preset popups ("Presets…") dynamic
    (dictionary order); outlet lookup supports Swift @objc properties as well as ObjC _ivars.
  - Review round 6 fix: after loading, the snapshot explicitly selects its private profile
    (loading selects the SHARED model's default guid, which isn't in the private model, so
    nothing was selected; the real window fixes that in runAndShow:) and asserts it. Key
    mapping preset items are recorded sorted instead of "dynamic". Known differences from the
    real window with a private model (none affect recorded values today): shared-profile
    enclosure hidden, title components routed to the edit-session popup, repair-bindings button
    hidden; the panel writes NoSyncFrame_SettingsSnapshotTestsPreferences to the test domain.
    Snapshots assume a Development build (DEBUG-only advanced settings).
  - Test skips unless the app's preferred localization is English.

- 2026-11-27: Phase 0b, commit 2 (enabled/hidden state): DONE after 3 review rounds.
  - DECISION (user, 2026-11-27): only 14 settings are registered via
    addShouldBeEnabledDependencyOnSetting: (most enabled logic is hand-written setEnabled: in
    handlers), so instead of "toggle registered dependencies" we toggle ALL profile checkboxes
    (they write to the private profile model) plus an explicit allowlist of global checkboxes
    (SettingsStateSnapshotTests.globalKeysToToggle: FocusFollowsMouse,
    PreserveWindowSizeWhenTabBarVisibilityChanges, ShowPaneTitles, UseLionStyleFullscreen).
    Risky globals (HideFromDockAndAppSwitcher, UIElementRequiresHotkeys, ShowMenuBarItem, API
    server, hotkeys) are deliberately excluded.
  - PreferenceInfo now records `shouldBeEnabledDependencies` (keys passed to
    addShouldBeEnabledDependencyOnSetting:); useful later for checking converted conditions.
  - `ModernTests/SettingsStateSnapshotTests.swift` + goldens in
    `ModernTests/Resources/SettingsStateSnapshots/*.state.json` (the ".state" suffix is required:
    the test bundle copies all resource folders into one flat Resources folder, so names must not
    collide with SettingsSnapshots). Regenerate with
    `TEST_RUNNER_ITERM2_UPDATE_SETTINGS_STATE_SNAPSHOTS=1`. Per pane: baseline (disabled/hidden
    control IDs, tab labels per tab view) and, per toggle ("Key=on|off") and for a browser
    profile (second panel load), what changed. `_toggles.state.json` lists toggles and notes
    (warnings shown, failed restores). Toggles use the user path (set state, settingChanged:);
    an iTermWarning handler answers the first button and records the text.
  - The baseline applies every shouldBeEnabled rule once (controls with custom update blocks,
    e.g. smooth-blink fade fields in Profiles > Text, only get their enabled state when a
    dependency changes, never at load). After that, state changes only through the real wiring,
    so a conversion that drops a dependency registration changes the result. Each pane's document
    also records its registered dependencies.
  - Review round 1 fixes: pin EVERY global setting to its default during the test
    (iTermPreferences.defaultValueMap, newly declared in iTermPreferences.h; also needed later
    for typed-key generation) and restore raw values; don't toggle KEY_SEND_ALERTS_TO_COMPANION
    (writes a global "alerts ever enabled" flag) or KEY_HAS_HOTKEY (opens the hotkey sheet);
    machine-dependent state not recorded (AI controls enabled by an async plugin check, browser
    plugin buttons, preferIntegratedGPU); set-in-code labels named without their text; popup
    names without item counts; deterministic tie-breaks; the browser pass settles first.
  - Review round 2 fixes: window-restoration warning + restoreWindowsToSameSpaces (follow the
    system setting NSQuitAlwaysKeepsWindows) and shell-integration autoload checkbox + reason label
    (follow the login shell) are machine-dependent outlets; the control walk no longer descends
    into NSButton (AppKit's NSButtonTextField internals vary by OS; removed one entry from the
    structural goldens too); globals are restored exactly from the suite's persistent domain
    (unset keys become unset again even if a toggle wrote them); the state test skips before
    macOS 26. Residual: advanced settings (e.g. generativeAIAllowed) aren't pinned.
  - FOUND AND FIXED (separate commit 12de4a319, user chose "fix it first"): profile panes'
    shouldBeEnabled dependencies were observed via an iTermProfilePreferenceObserver bound to the
    guid current at nib load (or nil, depending on awake order), so dependent controls went stale
    for other profiles; reloadProfile didn't refresh enabled state for infos whose onUpdate
    returns YES (e.g. bell sound); associated steppers never followed their field. Now each
    profile pane has one observer that checks the selected guid (via the new delegate method
    profilePreferencesCurrentProfileGuid, O(1)) and updates its dependent infos; reloadProfile
    calls updateEnabledState; updateEnabledStateForInfo sets associatedStepper.enabled. Test:
    ModernTests/SettingsProfileDependencyTests.swift.
  - Shared test helpers moved to SettingsTestSupport.swift: SettingsPanes.panes(of:),
    entries(of:), controls(in:owner:paneViews:), stable(_:); SettingsTestPanel
    (makeProfileModel(values:), withPanel(profileModel:_:)); SettingsGoldenFiles (check, json).

- 2026-11-27: Phase 1 (entry-point facade): DONE after 2 review rounds.
  - `sources/Settings/Window/SettingsRouter.swift` (`@objc(iTermSettingsRouter)`): showSettings,
    showSettingsInFrontOfOtherApps, showProfiles, revealSetting(key:), editProfile(guid:),
    revealSetting(key:profileGuid:editSession:makeKey:), editStatusBarComponent(...),
    editSessionProfile(...). Each forwards to PreferencePanel exactly as its callers did.
  - Inventory (2026-11-27) of PreferencePanel users outside the window itself:
    A. Showing Settings (now routed): Settings… menu (`showPrefWindow:`), order-front-regardless
       variant, Profiles window Edit Profiles (Profiles tab) and edit selected profile, 12
       reveal-by-key sites (PTYSession x4, PseudoTerminal Actions/Snippets, app delegate
       click-to-select-command, API auth, remote prefs custom folder, ToolCodecierge,
       AITermGatekeeper x2), auto-log notification and PTYSession revealProfileSettingWithKey
       (shared or Edit Session panel), PTYSession status bar component editing, PseudoTerminal
       editSession (Edit Session panel).
    B. Edit Session panel bookkeeping, routed 2026-12-01 (see the progress log):
       PseudoTerminal's "follow the current session" gates, its reads of the panel's profile
       guid, closing and refreshing the panel, and PTYSession's refresh. Still direct:
       PTYSession toggleSettingWithKey opens the sessions panel with showWindow:NO to toggle a
       profile setting (phase 6). PTYTextView's font panel forwarding was removed, not routed.
    C. Not about showing (NOT routed): allSettings (SettingPopupView, ProfileBoolSettingCatalog),
       toggleSetting:/toggleProfileSetting:, arrangements (WindowArrangements), sheets on the
       Settings window (PointerPrefsController), configureHotkeyForProfile (KeysPreferences), debug
       truncation check.
  - Bridging header now imports iTermVariableScope+Session.h (iTermSessionScope) so Swift can call
    PreferencePanel methods that take a session scope. PreferencePanel.h marks the status bar
    component identifier nullable (nil already worked: no component matches).
  - `ModernTests/SettingsRouterUsageTests.swift` fails if code outside SettingsRouter.swift and
    PreferencePanel.m shows the classic window directly or holds it in a variable (regexes over
    sources/, bracket and dot syntax, Swift). Legitimate non-showing uses carry
    `// settings-router-ok: <reason>` on the line (now only PTYSession toggleSettingWithKey,
    replaced in phase 6; ProfileBoolSettingCatalog and SettingPopupView read the pages through
    SettingsToggleCatalog since 2026-12-08). A second test
    checks the patterns against the old call-site spellings.
  - Review round 1: confirmed every call site is behavior-identical; hardened the usage test;
    corrected group B above. Round 2: patterns also catch a declaration and assignment on
    separate lines (`PreferencePanel *panel;` then `panel = [PreferencePanel ...]`) and ObjC
    `.window` dot syntax. Follow-up (user question): the new window won't be a
    PreferencePanel, so code asking about the window the user is looking at must go through the
    router. iTermAppHotKey's "is the app hotkey being recorded" check moved to
    SettingsRouter.isRecordingAppHotkey (unchanged logic; it must also ask the new window later).
    The marker is now only for code that keeps working whichever window the user has open.
    KeysPreferencesViewController used [PreferencePanel sharedInstance].window to end editing
    in the hotkey field; it now uses self.view.window (the Edit Session panel has its own Keys
    pane, which used to reach for, and load, the shared window). Router guid/key params are
    non-optional String (a nil guid would become ""; both match no profile, so behavior is the
    same).

- 2026-11-28: Phase 2 split into 2a typed keys, 2b conditions + state registry, 2c nodes (help,
  refinement), 2d SettingsPage/PageContext; each its own reviewed commit.
- Phase 2a (typed keys): DONE after 2 review rounds.
  - `sources/Settings/Framework/SettingsKey.swift`: phantom-typed `GlobalKey<Value>` and
    `ProfileKey<Value>` (just a name).
  - `sources/Settings/Framework/SettingsKeys.generated.swift` (572 keys): static members in
    `extension GlobalKey where Value == Bool { static var quitWhenAllWindowsClosed: Self ... }`,
    grouped by type, so `.blinkingCursor` infers where a `ProfileKey<Bool>` is expected.
  - Generated by `ModernTests/SettingsKeysGeneratorTests.swift` from
    iTermPreferences.defaultValueMap and iTermProfilePreferences.defaultValueMap/allKeys;
    regenerate with `TEST_RUNNER_ITERM2_UPDATE_SETTINGS_KEYS=1`. Types: Bool (CFBoolean), Int
    (signed NSNumber), UInt (unsigned), Double, String, [Any], [String: Any]; null defaults and
    profile keys without defaults use `explicitTypes` (a new such key fails the test). Names:
    words split at spaces/punctuation/case changes, first lowercased ("AICustomHeaders" ->
    aiCustomHeaders, "Ansi 12 Color (Light)" -> ansi12ColorLight); reserved words backticked.
  - testTypesSuitTheirControls cross-checks each key's type against its Settings control
    (skipping custom-handler and synthetic keys). Found Idle Period: default written as an
    integer but edited/stored as a double -> explicit Double.
  - Review round 1: explicit types fixed for keys whose integer-looking default hides a double
    (Browser Zoom, Composer Top Offset, LeftTabBarWidth, Default Toolbelt Width) and Special
    Font Config (String); all integers are Int (no UInt: unsignedness followed C enum
    declarations, not readers); sliders must be Double; 10 deprecated global keys excluded via
    `deprecatedKeys` (TabStyle, Control, ...); a test fails if deprecatedKeys/explicitTypes name
    a key that no longer exists. Round 2: Width/Height Percentage and AI Timeout explicit Double
    (read as doubles; written as integers by Settings, so the control check couldn't see it);
    keys only in iTermProfilePreferences.computedObjectDictionary (newly declared in the header)
    are included, with explicit types for the badge keys (Badge Top/Right Margin, Max
    Width/Height: Double; Badge Font: String). Now 572 keys. Note: some existing code reads keys
    with the wrong accessor (e.g. boolForKey: on StatusBarPosition); don't infer types from call
    sites. Possible later: a rename table for names that
    follow stored strings but read oddly (.copySelection = SelectionCopiesText, .tabViewType =
    TabPosition, .promptBeforeClosing2 = KEY_PROMPT_CLOSE).

- Phase 2b (conditions + state registry): DONE after 2 review rounds.
  - `sources/Settings/Framework/SettingsCondition.swift`: `SettingReference` (scope + name, from
    a GlobalKey/ProfileKey); `SettingPredicate<Value>` typed by key value type (Bool: isOn/isOff;
    Int: equals/oneOf/greaterThan; Double: greaterThan/lessThan; String: isEmpty/isNotEmpty/
    equals); `indirect enum SettingsCondition` (.setting via `setting(_:_:)`, .state, .profileType,
    .custom(name:changes:evaluate:), .all/.any/.not, .always; `&&`, `||`, `!`), with
    `evaluate(in: SettingsConditionContext)` and `dependencies` (settings, states, profileType,
    notifications) derived from the condition; `SettingsValueConversion` turns stored
    NSNumber/NSString into the key's type. A profile-type condition with no profile shown is true.
  - `sources/Settings/Framework/SettingsState.swift`: `SettingsStateID`, `SettingsStateSource`
    (read + change notifications), `SettingsStateRegistry` (shared; register, isTrue, observe ->
    `SettingsStateObservation`). No real states registered yet; they come with the pages that
    need them.
  - Tests: ModernTests/SettingsConditionTests.swift (fake context).
  - Fixed compiler warnings left in SettingsKeysGeneratorTests by phase 2a (casts that always
    succeed / may fail).
  - Review round 1: `.functionKey` was ambiguous (GlobalKey "FunctionKey" and ProfileKey
    "Function Key"); generator now has `identifierOverrides` (FunctionKey -> functionKeyRemapping)
    and a test that no name is shared by global and profile keys. With no profile shown, a
    negated profile-type condition is also true (neither hides anything). `&&`/`||` chains
    flatten. A missing value counts as off/empty and fails numeric/equality tests. Profile types described by name. Registry
    documents main-thread use and register-before-observe, and DLogs unregistered states.
    Round 2: the cross-scope name test covers every emitted profile key; the negation rule holds
    only for `.profileType` and its direct `.not` (keep profile-type tests at the top level).

- Phase 2c (nodes, help, refinement): DONE after 3 review rounds.
  - DESIGN CHANGE vs the "Declarative tree" sketch: nodes are ONE struct, `SettingsNode`, made
    with static factory functions, so pages read `[.section("Cursor", [.checkbox(…), .row(…,
    .slider(…))])]`. Module-level types named Section/Slider/Row would clash with SwiftUI types
    in the module's SwiftUI files, and one concrete type type-checks faster than
    `[any SettingsNode]`.
  - `sources/Settings/Framework/SettingsNode.swift` (first version; superseded by the review
    rounds below, which describe the current model).
  - Page strings: LocalizedStringResource("Settings.…", defaultValue:, comment:) in app code (a
    bare literal also compiles, with the English as key; avoid it). Tests use literals.
  - Tests: ModernTests/SettingsNodeTests.swift; FakeSettingsConditionContext moved to
    SettingsTestSupport.swift.
  - Review round 1 (big): reworked the model. Controls bind via `SettingsBinding` (.setting or
    .synthetic(id:get:set:), for General's synthetic getters/setters). Rows hold [controls] and
    are layout only: modifiers live on controls; `bindingVisits` lists controls (title = display
    name, own title, or row label; `rowLabel` on the visit). New kinds: comboBox, tokenField,
    popover(buttonTitle, children), sheet(buttonTitle, children); custom(make, edits:) declares
    what it edits. Popups: storesTags vs strings, style (menu/segmented/radioButtons), items with
    separators and action items, lazy(rebuildOn:) for Int and String, verbatim tag items. Text
    fields: secure/multiline strings, integer(range, unsigned:), double. Callbacks take a
    `SettingsNodeContext` (window; SettingsPage's context will conform): onChange, button action,
    custom make, onBuild(view, context), onClamp, willChange(context, newValue) -> Bool. New
    modifiers: whenDisabled(showValue:), stepper, appearanceVariants (editedSettings adds
    “(Light)”/“(Dark)”), allowsUnlistedValue, updatesWhenEditingEnds, displayName, unsearchable,
    toolTip, xib(_:label:helpButton:), only(if:). enabledConditions keep (condition, reason)
    pairs. `.independent()` clears refinement conditions for its whole subtree. `validate()`
    reports misuse (refinedBy on a node that edits nothing / non-checkbox without a condition /
    predicate type vs setting type, popup item value type vs popup, alphaAllowed/stepper/
    allowsUnlistedValue on the wrong kind, control modifiers on a row). Planned later: a test
    that every page string key starts with "Settings." (on real pages).
  - Review round 2: `.independent()` now also drops the refined control's OWN enabled conditions
    (menu bar item string stays enabled while its forced checkbox is disabled); refinements
    inherit the refined control's conditions otherwise. `.range({ ... }, dependsOn:)` for integer
    fields whose range follows other settings (progress bar height vs top/bottom margins).
    `.edits(_:)` on any node (status bar configure button writes Status Bar Layout); custom's
    edits are the same storage. `.hasDefaultValue { }` overrides the changed-setting indicator.
    `.refinedBy(enabledWhen:_:)` (explicit condition; usable by synthetic checkboxes).
    `editedSettings` de-duplicated; `bulkCopySettings` drops settings of nodes marked
    excludedFromBulkCopy. Flag properties now share their modifier's name (modifiers take a Bool
    defaulting to true): independent, hiddenFromActions, alphaAllowed, keepsSpaceWhenHidden,
    excludedFromBulkCopy, appearanceVariants, allowsUnlistedValue, updatesWhenEditingEnds,
    unsearchable (hasStepper/stepper and disabledValue/whenDisabled differ). Variant suffixes use
    COLORS_LIGHT_MODE_SUFFIX/COLORS_DARK_MODE_SUFFIX. `SettingReference(scope:name:)` is public.
    validate() flags control-only modifiers on nodes that edit nothing (rows, sections, groups,
    labels), displayName on rows, updatesWhenEditingEnds/onClamp/range/appearanceVariants on the
    wrong kind; help, conditions and visibility ARE allowed on rows (conditions reach controls).
  - Review round 3: fixed nested `.independent()` (A refines B refines C.independent(): C keeps
    A's conditions; only B's are dropped); doc comment on independent says conditions on a
    row/section/group around the refined control still apply; xib outlets allowed on any node
    (labels/sections need them in XIB mode); onChange/hasDefaultValue allowed on nodes with
    edits(_:); onClamp/range only on integer fields.
  - Known limits to address when converting the panes that need them: a refined checkbox shown
    forced via whenDisabled(showValue:) still enables refinements by its stored value;
    refinedBy(when:) isn't type-checked at compile time (validate() catches it); placeholders must
    be localized (use onBuild for computed ones, e.g. the archive folder path); no popup item
    check marks yet; synthetic popups take Int tags only and synthetic checkboxes can't be
    inverted; the renderer must set its own text-field delegate before onBuild so pass-through
    delegates (function-call completion) work; custom views refresh only through page hooks +
    ControlRef.

- Phase 2d (SettingsPage, PageContext, categories): DONE after 2 review rounds.
  - `sources/Settings/Framework/SettingsPage.swift`:
    - `PageContext: SettingsNodeContext`: profileIdentifier, reveal(_ setting:),
      reveal(nodeIdentifier:), showHelp(_:from:), open(_:).
    - `SettingsNodeContext` (in SettingsNode.swift) now extends `SettingsConditionContext`
      (value(of:), isTrue, profileType) and adds set(_:for:), isEditingCurrentSession,
      isEditingTmuxSession. Page code reads and writes settings ONLY through it, so Edit Current
      Session writes go to the sessions model with the usual side effects and the dynamic-profile
      warning. Every computing closure takes it: synthetic get/set, lazy items, range,
      hasDefaultValue, and `.custom` conditions (`evaluate: (SettingsConditionContext) -> Bool`).
    - `SettingsPage`: static identifier/title (LocalizedStringResource, no verbatim)/scope,
      `init()`; each host (Settings window, Edit Session panel, classic window in XIB mode)
      makes its own instance, so pages may keep view state. Lifecycle documented on the
      protocol: pageWillAppear, commitPendingEdits (before a profile switch, while the context
      still reports the old profile), profileDidChange, settingsDidChange(_:context:) (any
      cause, for derived content such as warnings), pageWillDisappear (also on window close;
      tear down here). All default to no-ops. Main thread only (no @MainActor: test call sites
      would warn under the project's settings).
    - `SettingsCategory`: holds page TYPES (factories), identifier, title, optional SFSymbol icon,
      visible(when:), isProfileScoped. `pages` gives `Location`s (categories above, page type,
      identifierPath for deep links, titlePath, isProfileScoped inherited from any ancestor).
      Identifiers should match the existing tab identifiers used by openToPreferenceWithKey:,
      the API and URL schemes when real pages are added.
    - `SettingsPageValidation.problems(in: tree, context:)`: duplicate identifiers, global pages
      in a profile-scoped category, category title keys, then per page: validate(), define()
      returning a different tree on a second call, and every localized string's key must start
      with "Settings." (page title, nodes, popup items and combo box suggestions; lazy items
      when a context is given to build them).
  - Tests: ModernTests/SettingsPageTests.swift. The shared FakeSettingsConditionContext in
    SettingsTestSupport.swift is now a full PageContext.
  - Review round 2: isEditingCurrentSession/isEditingTmuxSession moved to
    SettingsConditionContext, with condition cases `.editingCurrentSession` and
    `.editingTmuxSession` (no dependencies: fixed per host and profile; hosts re-evaluate on
    show and profile change). `.custom` gained `reads:` (settings it reads through the context,
    added to dependencies); changes and reads default to empty. `Location` keeps the page's own
    place (icon, combined visibleCondition of all places, isProfileScoped including the leaf).
    The define() stability summary includes each node's kind, fixed items, enabled and visible
    condition descriptions and help key. Node identifiers and synthetic ids must be unique
    within a page and across the tree. A page type listed twice is validated once. init() must
    be cheap and side-effect free. Swift 6.4 crashes in SILGen on a key path through a page
    type's static property (`pages.map(\.page.identifier)`); use a closure.
  - XIB enclosures (sources/Settings/OptionalEnclosure.swift) map to nodes:
    iTermTerminalModeEnclosure -> `.terminalOnly`, iTermBrowserModeEnclosure -> `.browserOnly`,
    iTermSharedProfileEnclosure -> `.sharedProfileOnly` (`!.editingCurrentSession`),
    iTermHiddenModeEnclosure -> visible(when: a state for the browserProfiles advanced setting,
    to register when the first page needs it). shiftsViewsBeneath=NO -> keepsSpaceWhenHidden.
    neighborToGrowRight is a frame-layout artifact the grid renderer doesn't need. A sub-tab left
    with no visible controls is removed today; in the new window, give its page a
    visible(when:) on its place.

- Phase 3 (Legacy adapter + first conversion: Pointer > General): DONE after 2 review rounds (round 2: popup item titles checked per tag).
  - `sources/Settings/Pages/PointerGeneralPage.swift`: the first real page. Rows “Clicks:”,
    “Focus:” (Focus follows mouse refinedBy “…even to views”), “Mouse Reporting:”, and “Preview
    links on hover:” (popup + Configure… button, node id `configureQuickLook`). The Quick Look
    sheet's state moved from the view controller to the page. Pointer > Bindings (a table,
    PointerPrefsController) is unchanged.
  - `sources/Settings/Pages/SettingsPageCatalog.swift`: every converted page type, looked up by
    identifier (Objective-C can't pass Swift metatypes).
  - `sources/Settings/Legacy/SettingsLegacyPageHost.swift` (`iTermSettingsLegacyPageHost`):
    `initWithPageIdentifier:container:` + `bind` in awakeFromNib. For each node with a binding
    it finds the XIB control by `.xib("name")` (ivar `_name`, read with object_getIvar, not KVC),
    calls defineControl:key:relatedView:type:, wires onChange, and turns the enabled condition
    into shouldBeEnabled + addShouldBeEnabledDependencyOnSetting (sorted) + state/notification
    observations, then updateEnabledStateForInfo. Asserts popup tags equal the XIB's. Buttons
    have no outlets: the container's IBAction forwards to
    `performActionForNodeWithIdentifier:` (convention: node id == selector name without the
    colon; tested). It is the node's PageContext (global values via iTermPreferences, reveal via
    SettingsRouter). Supports only what Pointer uses (global scope, checkbox, tag/string popup
    with .menu style, button, onChange, enabled conditions); everything else stops with
    it_fatalError/it_assert so the next conversion knows what to add. Not yet: profile scope,
    synthetic bindings, visible conditions, help, displayName/unsearchable/hiddenFromActions,
    text fields, page lifecycle hooks (Pointer needs none).
  - PointerPreferencesViewController.m is now outlets + awakeFromNib + the forwarding IBAction.
  - Snapshot tests (structure and enabled state) pass unchanged.
  - Tests: ModernTests/SettingsLegacyPageTests.swift: catalog pages validate and every catalog
    page has a conversion entry; every settingChanged: control in the tab is claimed by a node
    bound to the same key, and every other XIB button has a button node named after its action;
    English strings of page and XIB tab are equal sets (catches drift either way); clicking the
    XIB checkboxes posts the page's notifications.
  - Strings: 18 `Settings.Pointer.*` keys in Localizable.xcstrings. New
    `tools/copy_settings_translations.py` copies translations from the XIB catalogs (and other
    code strings) with identical English when all sources agree; `--prefer KEY=SOURCE` settles
    conflicts (used for “General” in Russian: the Pointer tab's own label). It writes the
    catalog in xcstringstool's serialization (`" : "` separators, no trailing newline):
    `make extract-strings` does NOT renormalize a catalog it has nothing to sync. The three
    Quick Look strings had no translations anywhere (they're also untranslated in the XIB
    catalog, so the classic window still shows them in English); translations were written
    from the QuickLookSettings.* terminology. In XIB mode the XIB's own strings are what users
    see; the page's strings matter once the new window exists.
  - Review round 1: the host now stops on every unsupported modifier (on bound and unbound
    nodes: visible, help, helpButton outlet, displayName, unsearchable, hiddenFromActions,
    willChange, onBuild, onClamp, hasDefaultValue, whenDisabled, appearanceVariants,
    allowsUnlistedValue, ref, edits; enabled/onChange on nodes that edit nothing; kinds other
    than checkbox/popup/button/containers; popups other than fixed tag items). `.xib(label:)`
    becomes defineControl's relatedView. Tooltips are allowed (the XIB has its own) and the
    page now declares all five of this tab's; the strings test compares tooltips and each
    control's title and tooltip individually (straight vs curly apostrophes are treated as
    equal, here and in the translation script, since some XIB strings use straight ones).
    The catalog diff must contain only the page's keys: `make extract-strings` also picks up
    unrelated untranslated keys from other commits (SpacesRestorationNotice.* here), which
    were removed from this commit.

- Phase 4 (new window shell): DONE after 3 review rounds (round 1: sidebar keys, hidden-but-clickable rows, VoiceOver labels, retain cycles, Open in Classic closing first; round 2: re-entering two levels deep, nested checkbox rows, leftover nodes, app activation).
  - Preceded by 44ad0245f: the classic window's XIB catalog lacked the Pointer > General link
    preview strings (English everywhere); testXibStringsAreTranslated now requires every string
    in a converted tab (found through the page's outlets) to be in the XIB catalog with current
    English and translated (catalog-driven too, so any string kind counts). Xcode never extracts
    popUpButtonCell titles, menu titles or table data cells. Known gaps for later conversions: 6
    placeholder “Item n” menu items in AI > General lack 6 locales; profile tabs are empty in
    the XIB (their views attach at runtime), so the test needs another way to find them.
  - `SettingsCategory.Content.classic(SettingsClassicLocation)`: a place whose page is still
    only in the classic window, located by a searchable setting key (openToPreferenceWithKey)
    or a pane (show…TabView). Validation checks placeholder titles' keys and empty categories.
  - `sources/Settings/Window/SettingsNavigation.swift`: the full tree mirroring the classic
    window (General with AI's sub-pages, Appearance, Profiles (profileScoped), Keys, Pointer,
    Arrangements, Shortcuts, Advanced), icons from SFSymbol. Titles are
    `Settings.Navigation.*`, translations copied from the XIB's toolbar/tab labels with --prefer
    (zsh note: write `${P}:id`, since `$P:c…`/`:A`/`:w`/`:g` are history modifiers).
  - `SettingsFormRenderer.swift`: grouped form (see Window decisions). Checkboxes (box
    leading, wrapping title after it), NSPopUpButton for fixed .menu popups, push buttons, labels; refinements inset 20pt in the
    same box; rows hide by visit.visibleCondition (keepsSpaceWhenHidden hides the controls but
    keeps the row), groups hide when all rows are hidden; enabled conditions dim the row's labels. Nodes are built in walk order
    so each control gets its full SettingsNodeVisit (asserted). Stops on anything else (help,
    sliders, text fields, lazy/segmented popups, action items, disabled reasons, …).
  - `SettingsPageViewController.swift`: builds the page on first show, is its PageContext
    (global only so far; writes via iTermPreferences and posts
    kPreferenceDidChangeFromOtherPanel for the classic panes), refreshes the whole form on
    iTermPreferenceDidChangeNotification for keys it depends on and on state/notification
    dependencies, and calls the lifecycle hooks.
  - `SettingsWindowController.swift`: fixed width (220pt sidebar + 715pt page), resizable
    height; sidebar shows one level with “‹ Parent” back rows (going back keeps the page),
    chevrons on categories; content caches built pages; placeholders offer “Open in Classic
    Settings”. Subtitle is the path. Selection saved in NoSyncSettingsWindowSelection.
  - Advanced setting `useNewSettingsWindow` (Experimental; off at this phase, now on by
    default in betas and off in releases). SettingsRouter at this phase: Settings… opens the
    new window when it's on (closing the classic one if loaded); every other entry point
    (reveal key, profiles, status bar, Edit Session excepted) closes the new window and opens
    the classic one. Not yet: profile column, search, Edit Session, help. Every page and entry
    point has since moved to the new window.
- Phase 5a (Appearance > Panes, the second conversion; chosen for number fields with steppers):
  - `AppearancePanesPage`: “Per-pane UI” checkboxes (title bars refined by “…even if there is
    only one pane”), side and top/bottom margins as integer fields with steppers.
  - DECIDED 2026-11-30 (user): margins are 0–100 in both windows (the classic fields accepted
    up to INT_MAX while their steppers stopped at 100). A stored value over 100 shows as is
    until edited. Release note added.
  - Legacy host: integer text fields (signed, no placeholder) with `xib(stepper:)`; sets
    PreferenceInfo.range and the XIB stepper's limits from the page's range and associates the
    stepper. The snapshot golden changed only in the margins' ranges.
  - Renderer: integer fields (56pt, right-aligned) with an optional stepper as the item's
    companion (enabled and hidden with the field, named by the row's title for VoiceOver).
    Stored as typed: non-digits dropped and a number over the range clamped, both shown
    (classic behavior); a number under the range is stored clamped but left as typed (it may be
    on its way to one in range); when editing ends the field shows the stored number; a refresh
    while editing leaves the text alone if it already says the stored number. Tab order between
    fields not yet checked on a real screen. Not yet: updatesWhenEditingEnds, onClamp,
    dynamic ranges, string/double fields.

- Phase 5b (Profiles > Web, the first profile page; the profile list):
  - DECIDED 2026-11-30 (user): the profile list is on the left of the content area, for places
    under Profiles; the page is 200pt (+1 separator) narrower beside it. Web is hidden from the
    sidebar for terminal profiles (choosing one on Web moves to Profiles › General). The Web
    tab's slider had another slider's tooltip (“How much of the background image is
    visible…”): removed (it also stopped search finding the slider for “background image”).
    The list gets +, − and the actions menu now too (separate commit).
  - `ProfilesWebPage`: page zoom slider (5–500, display name “Browser page zoom” for search),
    /dev/null mode, Instant Replay. Navigation: `.page(ProfilesWebPage.self).visible(when:
    .profileType(.browser))`.
  - Legacy host: profile pages in profile panes (value/set through the pane, which edits the
    profile it has selected), sliders (XIB range asserted equal), displayName passed to
    defineControl, and Swift containers' @IBOutlet ivars (no underscore).
  - New window: `SettingsPageViewController` edits a profile (`select(profileGuid:)`, commits
    edits first; reads/writes through iTermProfilePreferences on the chosen profile; refreshes
    on kReloadAllProfiles/reloadAddressBook). Renderer sliders as in the classic window
    (iTermSlider): slider + field + stepper, percentage for ranges within 0–1, typed values
    stored once valid. `SettingsProfileListViewController` wraps ProfileListView (filter,
    tags) with the selection saved in NoSyncSettingsWindowProfile (default profile first);
    `SettingsProfileConditionContext` evaluates places' visible conditions for the profile
    chosen; the sidebar filters places by them and moves off a place that disappears. Search
    finds settings for the chosen profile's type. Placeholders under Profiles open the classic
    window at the chosen profile (`SettingsClassicLocation.inProfile`). “No profile selected.”
    when the filter leaves none. Not yet: Edit Session, page title naming the profile.
  - Profile list actions (second commit): `ProfileListActions` (Swift, shared) does add,
    remove (confirmation), duplicate, set as default, bulk copy, import JSON, save one/all as
    JSON, moved from ProfilePreferencesViewController, whose IBActions now call it (add still
    selects the General tab and focuses the name field there). The new window's list has +, −
    and the same actions menu; bulk copy gets its window controller from the classic panel
    (`bulkCopyControllerForProfileWithGuid:`, all categories, since the classic panel's tabs
    reflect its own profile). Strings keep their ProfilePreferences.* keys, as Swift
    String(localized:) so extraction still finds them.
- Phase 5c (navigation and profile list polish, after on-screen review):
  - Sidebar is an accordion outline (see DECIDED 2026-12-01): SettingsSidebarOutlineView hides
    the triangles via frameOfOutlineCell (the delegate's shouldShowOutlineCellForItem would
    also block programmatic collapse) and reclaims their room in frameOfCell. Expansion only
    through syncOutline (shouldExpand/Collapse gated). lastVisited per category; history of
    pages with repeats removed when a place goes; arrows skip categories holding the
    selection. Rebuilds only when the listed places change (profile type), unanimated.
  - Profile list: tag toggle left, segmented + − ⋯ right (SettingsKeyEquivalentView forwards
    ⌘= to the segment's menu), search field on NSGlassEffectView aligned with the sidebar's,
    no header, overlay scroller, tags above (ProfileListView.tagsAbove). ProfileListView fixes
    for every user: no divider while tags are hidden, tags reopen after closing.
  - Donate link uses NSColor.linkColor. VM QA on vm2 (4 passes): layout and toggle verified;
    whether sidebar rows animate couldn't be judged from screenshots.
  - Sidebar animation is custom, not NSOutlineView's: recorded on vm2 (qa.sh video), the
    outline's expand slides new rows ~31pt while rows below travel the full distance on the
    same curve, so they cross, and its collapse isn't animated; batching or sequencing doesn't
    help. Now rows stay listed while a Timer steps heightOfRowByItem: arriving runs are
    uncovered from the top and leaving runs covered from the bottom as blocks (one partial
    row per block), content pinned to the top and clipped, cubic ease-out over 15 frames,
    stepping per frame and catching up at most two frames' worth (a stall neither skips nor
    drags it out). The page is built and drawn before it starts. Leaving categories collapse
    at the end. A new selection or arrow key finishes the animation first. Reduce Motion
    skips it. About 2 to 5 ms per step locally; vm2 takes 35 to 50 ms (row layers redrawing
    on its virtual GPU), so smoothness is judged on real hardware.
  - Closed categories show a chevron. Search fields made in code didn't scroll to follow
    typing (cell not scrollable); iTermSearchField now has iTermBorderlessSearchFieldCell
    (scrollable, optional bezel drawing, used without bezel on the glass), and the sidebar's
    field is scrollable. Tags reopen at the size the user left them, clamped to leave the list
    60pt; the new window hides the tags header.
- Edit Session, step 1 (bookkeeping through the router; no visible change): SettingsRouter has
  editSessionIsLoaded, editSessionIsVisible, editSessionProfileGuid,
  editSessionProfileDidChange and closeEditSession, used by PseudoTerminal (following the
  current session, refreshing, closing) and PTYSession (refreshing after a profile change).
  SettingsRouterUsageTests rejects those calls on PreferencePanel outside the router.
  PTYSession's toggleSettingWithKey still opens the classic panel unseen (phase 6). PTYTextView
  forwarded font panel changes to a PreferencePanel changeFont: that was removed in July 2025
  (525cd615c), which would raise an unrecognized selector; the forward is gone.
- Edit Session, step 2 (the new window, behind the advanced setting): SettingsWindowController
  has a Kind (.settings, .editSession). Edit Session's tree is SettingsNavigation.editSessionTree:
  Profiles' places at the top level, all profile scoped, with session.general (a placeholder at
  the new SettingsClassicLocation.profilesGeneral, the classic panel's General tab) in place of
  profiles.general. The content controller has no profile list (showsProfileList false; the
  list's view is never loaded) and edits the guid given to edit(profileGuid:selectGeneral:).
  Its own selection and frame defaults; title is the classic panel's (same string key, so its
  translations). Search was EditSessionSettingsSearch, filtering the classic index; superseded
  (2026-12-09, see the 2026-12-08 search decision): it's PagesSettingsSearch(editingSession:
  true) over Edit Session's own tree. The router makes it
  on the first editSessionProfile with the new window in use, discards it when it closes (as
  the classic panel's instance is), and opens the classic Edit Session panel from its
  placeholders and search results (with the session's tmux flag and scope) and closes it then.
  A classic panel the user is looking at (shown or minimized) keeps following the current
  session; Edit Session commands (makeKey) open the new window instead, closing any classic
  panel, even one loaded unseen by toggleSettingWithKey, which would otherwise keep Edit Session
  following after the new window closes. Bookkeeping answers for whichever is open. Not yet:
  the session's General page (needs Profiles › General's settings and custom controls for
  changing the profile and the title lock); page contexts still say isEditingCurrentSession and
  isEditingTmuxSession are false (no converted page uses them yet, but sharedProfileOnly will).
- Edit Session VM QA (vm3, 972dcd953): opening, following tab switches without taking focus
  (Web appears and Text and Terminal go for a browser session), staying closed, placeholders
  to the classic panel and back with ⌘I, session-only edits, the setting off, and tmux (the
  classic panel opened from a placeholder disables the status bar controls) all pass. Fixed
  after: ⌘W (closeCurrentSession:) and Shell › Close Terminal Window (closeTerminalWindow:; the
  classic window's closeWindow: is dead code, nothing sends it) did nothing in either new
  window; Edit Session's placeholders said they open classic Settings; Settings and Edit Session
  opened at the same frame, so the second now steps down and right if their top-left corners
  are within 24 points (up and left if that leaves the screen's visible frame, else not at all);
  Edit Session's top-level places got SF Symbol icons, as Settings' have. Left alone: a
  placeholder found by a setting (Colors by Use Tab Color) opens the classic tab scrolled to
  that setting.
- Edit Session, step 3 (its General page): EditSessionGeneralPage (session.general) replaces
  the placeholder, with the classic Edit Session view's parts: session name (a tmux pane's title
  when there is one, stored as KEY_NAME while typing and to the pane title when editing ends,
  so the server isn't sent each keystroke; typing adds the name to the title components and
  locks the name if autoLockSessionNameOnEdit), the name's lock (Allow Title Setting, terminal
  only), badge (terminal only), session title components, tab and window titles (the session's
  tab's and window's own, through its scope: iterm2.set_title for the tab, as the classic view
  does for tmux), a profile list with Use Selected Profile (also on double-click) and Copy
  Current Settings to Selected Profile, Prevent Automatic Profile Switching (terminal only), and
  the session hotkey. Name, badge and titles complete interpolated strings. The components menu
  is Profiles › General's full list (the classic Edit Session view's copy lacked Job Name with
  Arguments and Columns × Rows). Framework additions: string text fields (also synthetic,
  textField(synthetic:)), custom views (SettingsFormCustomView, refreshed with the form; alone
  on a row they take its width), willEndEditing on SettingsFormTextField, and a string field
  isn't overwritten while being edited. Pages get the session through
  PageContext.editedSession (scope, tmux flag), so isEditingCurrentSession and
  isEditingTmuxSession are now true in Edit Session (sharedProfileOnly works there). Shared
  with the classic panel, which now calls them: TitleComponentsMenu (choosing a component, the
  sample title, components showing the session name, whether AI is offered) and
  EditSessionProfileActions (use a profile, copy to a profile; its dynamic profile warning now
  names the profile being replaced, not the session's). SettingsClassicLocation.profilesGeneral
  is gone (nothing opens it). Review fixes: a name being typed is finished (tmux pane renamed,
  session told) when the page is left or the window closes, through commitPendingEdits, which
  the window now calls from windowWillClose; a tmux tab's typed title stays in the field until
  the server renames the window; iTermCallMethodByIdentifier's completion parameters are
  _Nullable (Swift crashed on its nil error); TitleComponentsMenu.nameGroup repeats the
  iTermTitleComponentsNameGroup macro, with a test that they match; the components menu and
  the profile list rebuild only when what they show changes; ending editing finishes the name
  only after typing (tabbing through a tmux session's name would store the profile's name as
  the pane title). VM QA (vm3): everything passed; a new tmux tab showed stale values because
  the pane title (written with reload:NO) and the window name change without notification, so
  PTYSession's title monitor and PTYTab's setTmuxWindowName: now call
  SettingsRouter.editSessionValuesDidChange, which refreshes the General page, if shown, at
  most five times a second. Not checked: dark mode.
- Edit Session General page, after the user's look: a group's stretching controls (string text
  fields, and custom views marked SettingsFormStretchingView, such as the title components
  menu) in titled rows start at the same place, after the widest of those rows' titles plus
  12 points, and reach the row's trailing edge (SettingsFormGroup.alignStretchingControls; a
  lone string field elsewhere keeps its 320-point width). Subtitle added (the classic Edit
  Session view never had it, an oversight): the profile's Subtitle, shown only when tabs can
  show subtitles, else “Subtitle support requires a taller tab bar.” with Enable Tall Tab Bar,
  the rule shared with Profiles › General through SubtitleSupport. Review fixes: aligned
  controls hug at 200, under the trailing stack's own hugging (just under defaultLow), or a
  pop-up keeps its intrinsic width; the tall tab bar request lines up like a field; the subtitle
  condition also re-evaluates on iTermAdvancedSettingsDidChange (the tab bar height changed in
  Advanced), which the classic tab never did.
- Polish after the user's look: the profile filter field says “Filter Profiles”; the profile
  and tag lists keep the inset style without a border or table background (the source list
  style sets each row's font, which enlarged a profile's tags line and pushed it out of the
  row); Profiles › Web's zoom
  slider is in a “Page Zoom” section, its row now “Zoom Level:”, like the checkbox rows'
  headers; a sidebar category's chevron stays and turns (SettingsSidebarChevron) from right to
  down as its rows open, and back as they close, in step with the row animation. The tags
  toggle and the +, − and actions buttons sit after the filter field on its line (the profile
  column is 320 points wide), and a drawn line (SettingsVerticalSeparator; the NSBox separator
  didn't show) divides the column from the page. Settings is wider to keep profile pages 514
  points wide (contentWidth(.settings)); Edit Session keeps 715. A saved frame of another
  width keeps its place and height. The filter row fills its width (an NSStackView's default
  gravity squeezed the field, which has no width of its own). With legacy scroll bars the
  sidebar keeps the scroll bar's room while it's hidden (SettingsSidebarScrollView.tile), so
  chevrons don't move when the list starts to scroll. Windows open 740 points tall
  (defaultHeight), enough for Edit Session's General page without scrolling. The profile and
  tag lists follow the system's scroll bar setting (autohiding) rather than forcing overlay
  scroll bars, which some users dislike.
- Profile list redesign: the column is 270 points (the window narrows with it). The filter
  field grows over the tags toggle and buttons while it's first responder (the window's
  firstResponder, observed and checked a main-queue turn later, once the field editor knows its
  field): its trailing constraint animates while the controls fade, then they're hidden. The
  tags/profiles split view has a thin divider. Every ProfileListView now draws its rows with
  ProfileListCellView (Swift, made from the MRC list through the Swift header): the name, and
  under it, indented 4 points, a tag symbol and each tag in a capsule of the accent color at
  half strength (white at a quarter on a selected row, where the accent is the background),
  filter matches in bold, a tag that doesn't fit cut short when there's room, then “…”. Only
  Settings sets defaultStarAtTrailingEdge, putting the default profile's star at the right;
  other lists keep it before the name. Defaults come from the list's own model.
- The title bar path names the chosen profile after Profiles (“Profiles › Default › General”),
  in Settings only, and follows a change of profile or a rename.
- Profiles › Colors (new window only, by the user's choice; the classic pane keeps its own code).
  Framework additions it needed:
  - Color wells: SettingsFormColorWell (the classic expression-bindable well) for profile colors,
    storing continuously with the color's color space; bindings are read and written under the
    color's stored name, and choosing a color drops a palette-owned binding of it.
  - Light and dark variants: SettingsNodeContext.storedSetting(_:) maps a setting marked
    appearanceVariants (on a control, or a custom view with edits) to “Name (Light)”/“Name
    (Dark)” while the profile uses separate colors. SettingsPageViewController collects those
    settings, resolves them in value(of:) and set(_:for:) (so conditions follow the edited mode
    too), keeps PageContext.editedAppearance (the Editing menu; it follows the app's appearance),
    and turns separate colors on or off through ProfileColorModes.
  - PageContext.profileModel, for code that writes a profile in bulk (presets).
  - A row of color wells leads with its wells and puts its title after them, like a checkbox
    (the user's call: no wide gap); disabled wells draw at half opacity.
  - inlineRefinement(_:): a control just after a checkbox's title, in its row, enabled while the
    checkbox is on (“[✓] Use custom tab color [■]”).
  - beside(_:): a custom view at the right of a section's box, beside its rows (the hue and
    chroma chart, with a caption, next to the ANSI colors).
  - Sliders stretch like string fields, lining up after the widest title in their group.
  - Expression bindings for any bindable control (the form's checkbox is now the classic
    SettingsCheckbox), wired in one place (bindExpression), per variant.
  Layout differs from the classic pane by design: one color per row, checkbox-gated colors
  inline after their checkbox (the cursor guide color now needs the guide on), the theme warnings as text rather
  than a ⚠️ popover button, ANSI colors as rows of two wells under a Normal/Bright header. Presets
  are ported to Swift (ColorPresetsButton) with iTermWarning for Save As and Delete.
- Profiles › Text (new window only, like Colors). Framework additions it needed: segmented
  pop-ups (cursor shape), popover nodes (smooth blink's Configure…, built into the form so its
  controls refresh and follow conditions), decimal number fields, whenDisabled (a ligature
  checkbox shows off for a font that can't use ligatures), sliders shown as percentages
  (showsPercentage, for cell spacing), and inline refinements that are buttons or popovers.
  Fonts are custom views wrapping BetterFontPicker, each on a row of its own so the options
  button (stylistic sets, contextual alternates) fits; Manage Special Exceptions opens the
  classic sheet. The ambiguous-width confirmation is a willChange.
- Profiles › General (new window only). Framework additions: token fields (tags, with
  completions from onBuild), expandable text fields (a button grows a one-line field to ten
  wrapping lines in place, replacing the classic popup-style expanding field), and rows shown
  only when they have something to say (the shell integration reason). Custom views: the command
  field (login shell shown, per-type placeholder and remembered command line, not-found warning,
  SSH's Configure… sheet), the shortcut menu (taking a key from another profile), the icon
  chooser, URL schemes, and the browser plugin status. The badge appearance, SSH and advanced
  directory sheets are the classic ones. The title menu, subtitle rule and tall tab bar request
  are shared with Edit Session's General page.
- Profiles › Window (new window only). Framework additions: lazy menu pop-ups in the new
  window (the screen list, rebuilt when displays change), and storedValue(of:) on the condition
  context, for settings whose meaning depends on whether they were ever stored (a window's
  width or height is a percentage only when a non-negative percentage is stored). Custom views:
  the size control (cells or a percentage of the screen, each with its units, or fixed columns
  and rows for maximized and full screen styles) and the background image preview (click to
  choose, drop an image or folder). Edge styles show once in the style menu; the units decide
  whether the cells or percentage variant is stored. Browser profiles get width and height in
  points as two rows. The settings for new windows and tabs are left out of Edit Session. Rich
  tab content's Configure… opens the classic editor sheet, applying edits as they're made and
  reverting on Cancel. Not ported: completion of interpolated strings in the title and path
  fields (iTermFunctionCallTextFieldDelegate) and its context-mistake warnings.
- Layout rules added while polishing Window (DECIDED 2026-12-03, from the author's review):
  pop-ups at the ends of rows and buttons on rows of their own are as wide as the widest in their
  section, so their leading edges line up (custom views opt in with
  SettingsFormWidthMatchingView); a text field with no title (one a checkbox turns on) starts at
  the dependent-control indent and stretches; sliders say what their ends mean
  (sliderLabels(_:_:), small text under the ends, the row barely taller), except where a
  percentage makes it obvious; a tall row (an expanded field, a custom view of several lines,
  SettingsFormFirstLineView) puts its title beside the first line, as System Settings does, and
  an expand button stays beside the first line; a note about the row above has no divider
  between them (attachedToPreviousRow). Expanding a field animates.
- Profiles › Terminal (new window only). Framework additions: combo boxes in the new window
  (terminal type). Custom views: the bell sound menu (installed sounds, a file the profile names,
  Other…, played when chosen), the locale summary with Change…, the paired phone's alert status,
  and the shell integration note. Filter Alerts is a popover from Notification Center alerts
  rather than the classic sheet. Edit Session can't change the terminal type or locale, which are
  set when a session starts. Scrollback lines are stored when editing ends (updatesWhenEditingEnds
  on number fields, now supported), since open sessions follow it (issue 6606). Popovers refresh
  their contents as they open. In a section with stretching controls, pop-ups on titled rows
  line up with them.
- Profiles › Session (new window only). Framework additions: number fields with ranges read from
  other settings (the progress bar height, no taller than the top margin, with onClamp's
  message). Custom views: the jobs that don't need a prompt before closing (an editable list),
  folder choosers that show whether the folder can be written to (logs, archives), how many
  sessions are keeping the Mac awake, and the status bar editor (the classic sheet, its colors
  computed as the classic pane does; iTermTheme's tab color argument is now nullable, as callers
  already passed nil). The classic help buttons are tooltips. Edit Session can't change logging,
  archiving, locked panes or buffered input; tmux sessions can't change the status bar.
- Profiles › Keys › General (new window only; Key Bindings stays classic for now). Option keys
  (with “Apps can change this” refining each), control/command/fn as Hyper, Meta or Super, key
  reporting (turning on CSI u offers to remove preset bindings that conflict with it, with a link
  to its documentation), delete sends ^H (stored as a key binding, a synthetic checkbox), movement
  keys, repairing damaged bindings when there are some, and the hotkey window (the classic sheet;
  turning it on with no hotkey asks for one). Framework addition: inlineRefinement(_:enabledWhen:)
  for a synthetic checkbox's inline button. The classic help buttons are tooltips; the classic
  pane's bold and blue modifier labels aren't ported.
- Help buttons (DECIDED 2026-12-03): the new window shows a node's help (.help) as a ? button
  after the title of its checkbox, row or section, opening the classic Markdown popover with a
  Learn More link when there's one. The help buttons turned into tooltips or links while porting
  (title, shell integration, archive, buffer input, snippets filter, CSI u, extended modifiers,
  treat option as Alt) are help buttons again. Help on a checkbox with an inline refinement isn't
  supported yet.
## Phase 0b notes (snapshot tool research)

- Panes: PreferencePanel `searchableViewControllers` (PreferencePanel.m:~1432; not in the
  header: general, appearance, keys, profiles, pointer, advanced, shortcuts) and
  ProfilePreferencesViewController `tabViewControllers` (.m:528; the 9 profile sub-tab VCs).
  Expose both in headers (declaration only) for the test. Arrangements (WindowArrangements)
  is not searchable; check whether it defines controls.
- Per VC: `keyMap` (public NSMapTable control -> PreferenceInfo; PreferenceInfo has key, type
  (PreferenceInfoType enum, 17 cases), control, range, relatedView, associatedStepper,
  searchKeywords, shouldBeEnabled...). Search docs: `searchableViewControllerDocuments`
  (iTermPreferencesSearchDocument: displayName, identifier, keywordPhrases, allKeywords,
  ownerIdentifier, profileTypes). `allSettings` on PreferencePanel.
- Record per control: key, type, control class, title/placeholder/tooltip, a11y id/label,
  popup items (title, tag), segment/matrix cells, alphaAllowed (CPKColorWell),
  hiddenFromActions (NSButton+iTerm.swift), integer range, related view text, nextKeyView
  descriptor. Also walk each pane's view tree (including unselected NSTabViewItem views) for
  controls NOT in keyMap: class, title/stringValue, action selector, a11y id, tooltip,
  PopoverHelpButton helpText. No frames (font/OS dependent).
- Environment-dependent popups (fonts, encodings, bell sounds, profiles, AI models, scripts)
  must be excluded from item lists via a skip list; find them from a first run.
- Test host runs with `-suite iterm2-tests` (own defaults domain, but other tests may mutate
  it), so enabled/hidden snapshots (second commit) must set dependency values explicitly and
  restore them. First commit: structural snapshot only.
- Golden files: ModernTests/Resources/SettingsSnapshots/<Pane>.json via #filePath; env var
  (e.g. ITERM2_UPDATE_SETTINGS_SNAPSHOTS=1) rewrites them. English UI assumed.
