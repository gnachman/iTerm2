# iTermDisclosableView (full path)

Files: sources/Infrastructure/Views/iTermDisclosableView.h (41 lines) and .m (256), ARC, iTerm2SharedARC;
checked 2026-12-16 at b0d2246c2. Classes: iTermDisclosableView (NSView), its subclass
iTermScrollingDisclosableView, and iTermAccessoryViewUnfucker (NSView), which hides Auto Layout from
NSAlert. Evidence (qualify, census, warnings, snapshot): LANE/tmp/disclosable-dossier/ (lane-1).

## Qualify and census
- qualify_unit.py iTermDisclosableView (current database): full, by T1 (198 body lines), T2, T6 (the
  two `NSScrollView **` out-parameters), T8; FAIL 2 (six users), 3f (`@selector(disclosureButtonPressed:)`
  at .m 116, the unit's own target-action); MANUAL 5c and 6, answered below. iTermAccessoryViewUnfucker:
  light, MANUAL 3e, 3f, 5c, 6. iTermScrollingDisclosableView (run in the lane against the main
  database, then 22 unrelated files behind; clang could not parse the .m against the main checkout's
  stale generated Swift header): MANUAL only, no FAIL beyond T2; callers ProfilesKeysViews.swift 84 and
  ProfilesKeysPreferencesViewController.m 352; 6 PASS.
- Census (entry_points.py class, each class; INCOMPLETE only for the same staleness and for having no
  runtime method list): no xib, sdef, plist, KVC, registry or scripting hit, and no `byname` or text hit
  for any selector of the unit. The `-init`, `-initWithFrame:`, `-initWithCoder:`, `-layout`,
  `-contentView`, `-textView`, `-scrollView`, `-intrinsicContentSize`, `-isFlipped`,
  `-viewDidMoveToWindow` and `-resizeSubviewsWithOldSize:` counts are other classes' sends of shared
  selectors. Selector references: only .m 116.
- Users (grep for the three names over sources/, ModernTests/, api/; ModernTests has none):
  - iTermDisclosableView `-initWithFrame:prompt:message:`: iTermApplicationDelegate.m 1151 (quit
    confirmation), iTermMigrationHelper.m 134 (Application Support migration), iTermPythonRuntimeDownloader.m
    955 (failed pip installs). `-setRequestLayout:`: iTermApplicationDelegate.m 1157,
    iTermMigrationHelper.m 140, iTermWarning.m 756. `-textView`: iTermMigrationHelper.m 139,
    iTermPythonRuntimeDownloader.m 959, ProfilesKeysPreferencesViewController.m 359 and 366,
    ProfilesKeysViews.swift 94. `+castFrom:`: iTermWarning.m 754.
  - iTermScrollingDisclosableView: ProfilesKeysPreferencesViewController.m 352 and ProfilesKeysViews.swift
    84 (CSI u key-binding conflicts, classic and new Settings), both through iTermWarning.
  - iTermAccessoryViewUnfucker `-initWithView:` and `-layout`: iTermWarning.m 753 (every iTermWarning
    with an accessory, of any class), iTermApplicationDelegate.m 1155, iTermMigrationHelper.m 137.
  - Header imports only: PTYSession.m 103, iTermAPIHelper.m 41; bridging header 317.
  - Comment only: ClaudeCodeOnboarding.swift 1295.

## API and runtime (runtime_snapshot.sh, Development arm64 with ASan)
Taken in the test step, before the tests were added, for the three classes: LANE/tmp/disclosable-tests/
snapshot-before.txt (lane-3), the port's before snapshot. It matches the source: the ten ivars
(`_originalWindowFrame` a struct, `_headerWidth` and `_maximumHeight` doubles, the rest strong); properties
`requestLayout` (copy), `textView` (readonly), `disclosureButton` and `scrollView` (strong, readwrite,
private) and the unfucker's readonly `contentView`; `+newTextViewWithFrame:scrollview:` (`o^@` out-parameter)
on both disclosable classes; the methods listed under “Superclasses, subclasses”.

## xibs, First Responder actions, reflective sites
None (qualify 3a, 3b, 3d, 3e; census ib, registry and kvc columns 0 for every method). The one action,
`-disclosureButtonPressed:`, has an explicit target (`_disclosureButton.target = self`, .m 115), so it
never travels the responder chain. No reflective site in the unit; none elsewhere names the classes.

## Strict-set warnings (warning_survey.py run --file, strict and everything, arm64 and x86_64)
The run against the main checkout's captured commands met one error in that checkout's stale generated
Swift header (iTermSocketUnixDomainAddress, mid-port there) and went on to diagnose the unit's lines.
- strict, both architectures: one hit, .m 60:56, `-Wnullable-to-nonnull-conversion`: `self.textView.font`
  (nullable) as a dictionary-literal value. See “nil”.
- everything adds: `-Wdouble-promotion` at .m 38, 43, 97, 99 (`FLT_MAX` is a `float`, widened to
  `CGFloat`; see “Integers and floating point”), direct ivar access, property synthesis, declarations after
  statements, `-Wexplicit-ownership-type` on the two out-parameters, and `-Wimplicit-int-enum-cast` at 33.

## Superclasses, subclasses, categories, protocols
iTermDisclosableView and iTermAccessoryViewUnfucker: NSView; iTermScrollingDisclosableView:
iTermDisclosableView. No other subclass in either language (census, grep), no category, no protocol.
NSView overrides: `-isFlipped` (YES), `-intrinsicContentSize`, `-viewDidMoveToWindow` (base);
`-resizeSubviewsWithOldSize:` (scrolling); `-layout` (unfucker, redeclared in the header, never calls
super). Private methods the subclass overrides: `+newTextViewWithFrame:scrollview:`, `-heightWhenOpen`,
`-callRequestLayout`. Private, not overridden: `-heightWhenClosed`, `-desiredContentFrame` (scrolling only),
`-disclosureButton`, `-scrollView` and their setters (class extension at .m 15).

## Stored state: none (qualify 7, 3c; no NSCoding, defaults, arrangement or file).

## Threads and locks (concurrency table)
No lock, queue, timer, atomic or volatile (qualify 5a, 5b, T3); all four properties are nonatomic. Every
entry is on the main thread:
- iTermApplicationDelegate.m 1151: `-applicationShouldTerminate:`, AppKit's main-thread delegate call.
- iTermMigrationHelper.m 134: builds and runs an NSAlert with `-runModal` (main only).
- iTermPythonRuntimeDownloader.m 955: in the completion of `-installDependencies:...`, which
  iTermCommandRunner calls on its `_callbackQueue`, the main queue by default (iTermCommandRunner.m 113,
  126; `runPip3InContainer:` sets none), reached from a `dispatch_async` to main (.m 919).
- iTermWarning.m 753 to 760 (`-makeAlert`): builds an NSAlert for `-runModal`, `-beginSheetModal...`, or
  the remote-answer descriptor; ModernTests reach it on the main thread through `gWarningHandler`.
- ProfilesKeysPreferencesViewController.m 352 and ProfilesKeysViews.swift 84: Settings UI actions.
- The NSView overrides are called by AppKit during layout and drawing of an alert's accessory.
No thread assertion exists. Every initializer and `-disclosureButtonPressed:` create or change AppKit
views and constraints, which are main-thread-only, so a main-thread beta assertion there documents an
existing requirement (concurrency.md section 9). The AppKit-called overrides (`-isFlipped`,
`-intrinsicContentSize`, `-layout`, `-resizeSubviewsWithOldSize:`, `-viewDidMoveToWindow`) get none:
AppKit calls them, and nothing shows every such call is on the main thread.

## Ownership
- iTermDisclosableView holds strongly: `_disclosureButton`, `_labelField`, `_textView`, `_scrollView`
  (scrolling only; it then holds the text view as document view), `_bottomAnchor` (base only; nil in the
  scrolling class), and the copied `requestLayout` block; also as subviews. The button's target is self
  (weak in AppKit). No block in the unit captures self.
- iTermAccessoryViewUnfucker holds its content view strongly, as `_contentView` and as a subview.
- Callers make a cycle: the `requestLayout` block they set captures the unfucker and the NSAlert, the
  unfucker holds the disclosable view, which holds the block (iTermWarning.m 756, iTermMigrationHelper.m
  140; iTermApplicationDelegate.m is compiled without ARC and never releases either view). So each
  alert with a disclosable accessory leaks it, the unfucker and the alert. Not a user-visible bug (a few
  views per alert); the port keeps it, since the block is the callers'.
- `_originalWindowFrame` is written by `-viewDidMoveToWindow` and never read.

## nil
- `-disclosureButtonPressed:` (.m 219) and `-callRequestLayout` (.m 223) call `self.requestLayout()` with
  no check: a nil block crashes. Every app path sets it before the alert shows: the three callers above,
  and iTermWarning.m 756 for any iTermDisclosableView accessory (castFrom accepts the subclass), which
  covers the Python downloader and both Settings paths. The port keeps the crash as a clear failure
  (`guard let ... else { it_fatalError(...) }`), never `requestLayout?()`.
- `-callRequestLayout` has no caller but the subclass's `super` send, and nothing calls the subclass's
  (census: one Objective-C send each, the `super` send). Dead code, ported as it is.
- Scrolling `-heightWhenOpen` (.m 60): a nil `textView.font` would raise inserting nil into the
  dictionary literal. The font is set at .m 148 and every caller's text is non-empty. Port: unwrap with
  `it_fatalError` on nil, not an `Optional` value in the dictionary.
- `prompt` (`-[NSTextField setStringValue:]`, .m 127) and `message` (`-[NSTextView setString:]`, .m 147):
  probed (test step), nil raises part way through the initializer, NSInternalInconsistencyException and
  NSInvalidArgumentException, with no nullability-sanitizer report: I2, nonnull. Recorded, not tested:
  once annotated nonnull, Swift cannot pass nil, and a port would not raise. Evidence:
  LANE/tmp/disclosable-tests/probe/probe-output.txt and nullprobe2-output.txt. No caller passes nil
  (localized literals, `componentsJoinedByString:`, `stringWithFormat:`, a Swift String).
- `-initWithView:` nil: probed (test step, the unit's .m compiled alone with a harness): no raise, a zero
  frame and no subview, but `-addSubview:nil` (.m 238) is a nullability-sanitizer report against AppKit's
  nonnull parameter, so it cannot be a test: nonnull (I2). Evidence: LANE/tmp/disclosable-tests/probe/
  (lane-3). No caller passes nil (iTermWarning checks `_accessory` first).
- Nil messaging the port must keep as a no-op: `-disclosureButtonPressed:` sends `_bottomAnchor.active =`
  (nil in the scrolling class) and `_scrollView.hidden =` (nil in the base class), and the initializer
  sends `scrollview.translatesAutoresizingMaskIntoConstraints = NO` (.m 141) and `_scrollView.hidden = YES`
  (.m 162) with a nil scroll view in the base class. The port writes these as optional chaining. Pinned
  by the press tests of both classes.
- Unfucker `-layout` with a nil content view would size itself to zero and message nil; unreachable.

## Integers and floating point
No integer arithmetic and no implicit integer conversion. All geometry is `CGFloat`. `FLT_MAX` (.m 38, 43,
97, 99) is the `float` maximum widened exactly to `CGFloat`, 3.4028234663852886e38, not
`CGFloat.greatestFiniteMagnitude`; the port writes `CGFloat(Float.greatestFiniteMagnitude)`. `MIN` (.m 65)
and `MAX` (.m 208) are `a < b ? a : b` and `a > b ? a : b`; Swift's `min` and `max` differ only for NaN and
signed zeros, which these heights and widths never are, so `min`/`max` are fine. No arithmetic table.

## Assertions worth adding
`requestLayout` non-nil when called (above); the scrolling text view's font non-nil; main thread in the
three initializers and the action (above).

## Unsafe constructs the port keeps: none
The only pointers are the two private `+newTextViewWithFrame:scrollview:` out-parameters, a unit-defined
interface whose one caller is the base initializer (.m 135). Under translation-rules.md section 9 the port
returns a Swift value, `(NSTextView, NSScrollView?)`, from a class method that is not `@objc` and still
dispatches on the receiver's class. No C library call.

## Hot path: no
Built once per alert, and `-intrinsicContentSize`, `-layout` and `-resizeSubviewsWithOldSize:` run during
an alert's layout. qualify 6's flags (iTermApplicationDelegate and iTermWarning are also used from
PTYTextView) are about those classes' other members.

## Unannotated dependencies
The unit's own header has no nullability annotation; the annotate commit below covers it. Its
dependencies are annotated: NSAttributedString(iTerm) `-heightForWidth:` (NS_ASSUME_NONNULL) and Swift
NSTextView `desiredHeight(forWidth:)`.

## Commit order
(a) `test`: characterization tests (below), against the Objective-C, through the `@objc` interface.
(b) `annotate` of iTermDisclosableView.h: step A, then step B claims: `-textView` nonnull (O3, set once in
the designated initializer from `-[NSTextView initWithFrame:]`); the three initializers' results nonnull
(O5: no `return nil`, NSView's `-initWithFrame:` is nonnull); `requestLayout` nullable both ways (default
nil; stored only); `prompt`, `message` and `-initWithView:`'s view as the (a) probes show (I1 nullable or
I2 nonnull); `-contentView` nonnull (O3) only if that view is nonnull. ProfilesKeysViews.swift 84's
`guard let` then no longer compiles: the O5 proof is airtight, so the guard is dead and becomes `let`,
said in the message (nullability.md sections 5 and 6).
(c) `port`, whole file, into sources/Infrastructure/Views/iTermDisclosableView.swift.
No `arc` (ARC already), `undynamic` (nothing dynamic), `decxx` or `explicit` commit: the one strict hit is
a nullability conversion the port resolves by the unwrap above, and the port deletes the file at once.

## Runtime verification
Tests reach every method: construction, the button press (`performClick:` or the action), intrinsic sizes,
`-layout`, `-resizeSubviewsWithOldSize:`. What the user sees, the alert growing when the triangle opens,
is the callers' block calling `-[NSAlert layout]`. Existing iTermWarning tests with accessories
(iTermWarningInitialFirstResponderTests, iTermWarningRemoteAnswerTests) also build the unfucker. VM QA
only if the orchestrator wants the alert's open-and-close seen.

## For the test step
- Base: subviews in order button, label, text view; the button's bezel (disclosure), type (on/off), state
  (off), target and action; the label's string, font (small system font), colours and flags; the text
  view's frame (width 300, height `heightForWidth:300`), flags, string, font, word-wrap paragraph style,
  `maxSize` and container size equal to `Float.greatestFiniteMagnitude` widened; both hidden at first;
  `isFlipped`; `intrinsicContentSize` closed and open; after a press, hidden states, the bottom constraint
  active, and `requestLayout` called once per press; `callRequestLayout` by selector.
- Scrolling: the text view inside a scroll view that is a subview; `heightWhenOpen` is the minimum of
  `maximumHeight` and the measured height (cases above and below); `resizeSubviewsWithOldSize:` sets the
  scroll view's frame to x 8, y `maxY(button) + 3`; the press toggles the scroll view.
- Unfucker: the initial frame equals the content's bounds size; `layout` takes the intrinsic size when
  both parts are at least 0, else the content's frame size (width -1 with height 5 too), keeps the origin,
  sets the content's frame to its bounds, and never calls `super.layout()`.
- Probes for (b): init with nil prompt, nil message, and `initWithView:` nil (Swift sees `String!` and
  `NSView!` today). A raise is I2; a crash cannot be a test and is shown once and recorded instead.

## For the port
- `@objc(iTermDisclosableView)`, `@objc(iTermScrollingDisclosableView)`, `@objc(iTermAccessoryViewUnfucker)`.
  `textView` and `contentView` are get-only over private storage (traps.md, readonly property). Keep `@objc`
  on every selector the snapshot lists except `+newTextViewWithFrame:scrollview:` (both classes), whose
  loss the commit message names (translation-rules.md section 7: no selector reference to it).
- `-init`, `-initWithFrame:`, `-initWithCoder:` and, on the subclass, `-initWithFrame:prompt:message:`
  become trapping stubs (all NS_UNAVAILABLE; traps.md, “`-init` marked NS_UNAVAILABLE”; no caller, no xib).
- The base initializer calls super first and builds subviews after; NSView's `-initWithFrame:` calls none
  of the unit's methods, so stored properties may be set before `super.init` where Swift needs it.
- Unfucker `-layout` reads `intrinsicContentSize` twice, as the Objective-C does, because any accessory
  view reaches it.
- Remove `#import "iTermDisclosableView.h"` from the seven importers and the bridging header (317); the
  Objective-C users import iTerm2SharedARC-Swift.h. Use pbxproj_swap.py.
