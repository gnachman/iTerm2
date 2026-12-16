# iTermStatusBarKnobColorViewController (full path)

Over the cap: the floor of 100 lines does not hold the six conformers and the annotate
plan they need, the crash the port keeps, and the predicted snapshot changes.

Files: sources/StatusBar/Setup/Knobs/iTermStatusBarKnobColorViewController.h (17),
.m (70, 39 body lines), iTerm2SharedARC (ARC); Base.lproj .xib (iTerm2 and
iTerm2ForApplescriptTesting) and mul.lproj .xcstrings. Rechecked 2026-12-12.

## Qualify (2026-12-12; database of 2026-12-12T07:26Z, commit 969cd285)
`qualify_unit.py --db-base 969cd285` exits 16, refused for tonight's test, arc,
annotate and explicit commits: no answer. Re-qualify after the next database refresh,
owed before the unit is collected for its port. Its rows agree with what was read
(no commit since touches the unit, its readers, xib or project entries). Path full (T2:
ivars `_label`, `_well`, `_value`; T3: 5b). Light FAILs: 3a (the xib), 5b
(`callStackSymbols` inside ITAssertWithMessage in -setHelpURL:). MANUALs, by
reading: 2, 3d, 4g: one user; the 15 files changed since name none of the class,
its ivars or xib (git grep). 3e, 3f: other classes' hits; only the nib loader uses
KVC on it. 5c: main.

## API, runtime and census
NSViewController<iTermStatusBarKnobViewController>. Header, unannotated: `strong
IBOutlet NSTextField *label` (synthesized `_label`); `NSDictionary *value`, both
accessors hand-written over the declared ivar `_value` (a property, no synthesized
ivar). .m ivars `IBOutlet CPKColorWell *_well`, `_value`. Methods: -viewDidLoad,
-setValue:, -value, -setDescription:placeholder:, -sizeToFit, -controlOffset
(CGFloat), -setHelpURL:, -label, -setLabel: (encodings pinned by the tests).
Census (`entry_points.py class`, exit 3, INCOMPLETE only for tonight's files and 8
unregistered sites elsewhere): ordinary sends, protocol requirements, the xib; no sdef,
plist, archive, registry, First Responder action, subclass, category. Snapshot
(arm64, Development, ASan): ivars `_label`, `_value`, `_well` strong; 9 methods and
.cxx_destruct, -viewDidLoad also NSViewController's; `label` `T@"NSTextField",&,N,V_label`,
`value` `T@"NSDictionary",&,N` (no ivar). After the port the snapshot will show ivars
under the Swift names (`well`, `label`, the value's storage), the new methods `_well`,
`set_well:`, `initWithNibName:bundle:` and `initWithCoder:`, and no `value` property
entry; the snapshot comparison lists these for checking against the source.

## The xib (File's Owner)
Outlets: `_well` to CPKColorWell 3fd-4h-2Zt (x 81, 32 by 21), `label` to the
NSTextField CvO-6u-wa7 (width 77), `view` (113 by 21). No action, binding, runtime
attribute or First Responder action. The loader sets `_well` by KVC, which finds
the ivar today; the port keeps both names, strong: `@objc(_well) @IBOutlet private
var well: CPKColorWell?` (KVC then calls `set_well:`), `@IBOutlet var label:
NSTextField?`. `-init` loads the nib named after the runtime class, so
`@objc(iTermStatusBarKnobColorViewController)` keeps it found. Xib not edited.

## Users, and the Swift signatures in use
iTermStatusBarSetupKnobsViewController.m imports the header (:13; it imports
iTerm2SharedARC-Swift.h already: the port drops the line), sends `alloc init`
(:37), then through the protocol: setHelpURL: when the knob has a help URL
(no color knob has; only the clock's text knob), `view`, setDescription:labelText
placeholder:placeholder (nil for built-in color knobs, "" for script-provided ones),
`value =` knob.value (nil
without a default or saved value), controlOffset, and `value` in -commit. No Swift
or sources/Settings/ file uses the class. The protocol's six conformers: Action,
Checkbox, Numeric, Text (Objective-C), the unit, and StatusBarKnobFontViewController
(Swift), whose witnesses the port's must match: `value() -> Any?`,
`setValue(_ value: Any?)` (since the annotate commit), `setDescription(_ description: String, placeholder _:
String)`, `controlOffset() -> CGFloat`, `sizeToFit()`, `setHelp(_ url: URL)`.

## Nil, the nonnull protocol, and values
-value is `[_well.color dictionaryValue]`: nil for a well with no color and before
the view loads; -setValue: receives nil (above). The protocol (NS_ASSUME_NONNULL)
said `(id)value` and `setValue:(id)` were nonnull until the annotate commit made both
nullable. A Swift `value() -> Any` cannot
return nil (nil wrapped reaches Objective-C as NSNull, which -knobValues would save
into the profile), and a witness `-> Any?` for the nonnull requirement is a Swift
error: hence the annotate commit below. Before the view loads every outlet is nil
and -controlOffset is 0 (pinned); -sizeToFit reads `self.view`, which loads the
view first, so it lays out the loaded well (no caller reaches this: the setup
controller sends `view` first), and a port must not return early on nil outlets
before reading `view`. A nil description cannot reach it (every color knob has a
label); a nil placeholder reaches a Swift `String` parameter as "" and is ignored.
-[NSDictionary colorValue] gives opaque black for fewer than 3 entries (pinned),
sRGB or P3 by the `Color Space` key, else calibrated; -[NSColor dictionaryValue]
and it_defaultColorSpace follow the advanced setting `p3` (default YES). The port
calls the same methods: no string comparison, key order, file check or user default
of its own. A non-dictionary value crashes the app today (`colorValue` raises and
NSApplicationCrashOnExceptions is YES); only a hand-edited profile or a raw API
client reaches it (the Python ColorKnob sends `Color.json`). The port keeps the
crash: `it_fatalError` for a non-nil value that is not an NSDictionary (assertions.md:
no state to handle). Not pinned. Follow-up: showing no color instead would be an
`improve` commit needing the owner.

## Threads, ways in, locks, assertion
Every way in (-init, -viewDidLoad, outlet KVC, each protocol method) is on main:
the only caller is the setup knobs controller (init, -viewDidLoad, -layoutSubviews,
-viewWillDisappear), made by the configure action
(iTermStatusBarSetupDestinationCollectionViewController.m 412, 469;
ProfilePreferencesViewController.m reaches that action, on main,
unchanged). No lock, queue, timer, observer or block. Every body but -setHelpURL: touches
AppKit views, which need the main thread: a main-thread assertion documents that.
-setHelpURL: is ITAssertWithMessage(NO), fatal, unreachable: `it_fatalError`.

## Ownership, stored state, integers, unsafe, hot path
Held by the setup controller (child, array); holds label, well, `_value` strongly; no
delegate, back pointer, captured self, NSCoding, AppleScript, arrangement; stores
nothing. CGFloat frame math only: no conversion, no arithmetic table. No pointer, C
array or C library call: nothing unsafe remains. Not hot.

## Preparation, each its own commit before the port
- annotate, done (2026-12-16, its own commit): iTermStatusBarComponentKnob.h `- (nullable id)value`
  (O-default: nil color) and `setValue:(nullable id)` (I1: knob.value is nullable);
  the font controller's witnesses become `-> Any?` and `(_: Any?)` in the same
  commit (`setValue(_: Any)` becomes an error; both tolerate nil already).
  iTermStatusBarKnobActionViewController.h declares `NSDictionary *value` under
  NS_ASSUME_NONNULL, which would conflict (-Wnullability, an error here): the same
  commit marks it `nullable` (I1: its setter gets knob.value; O-default: `_value`
  starts nil). Checkbox, Numeric and Text headers have no specifiers: no change. The
  unit's own header: `label` and `value` become optionals in the Swift.
- arc: not needed (T4). undynamic: none (census). decxx: no C++. explicit: none,
  `warning_survey.py file`: 0 strict-set hits (survey 2026-11-20; file unchanged).
Unannotated dependencies: CPKColorWell.h (`color`, `colorSpace`: `NSColor!`,
`NSColorSpace!`), NSDictionary+iTerm.h (`colorValue()`: `NSColor!`); bound through
optional chaining, none force-unwrapped, so no claim is made.

## Tests (ModernTests/iTermStatusBarKnobColorViewControllerTests.swift, 18)
Runtime interface; the xib and viewDidLoad; value nil when loaded empty and before
loading, applied on load, the well's dictionaryValue (exact, for a device RGB color),
round trip, nil is no color, empty is black; controlOffset; both layouts; a nil
placeholder. Not pinned: setHelpURL:, a non-dictionary value (both crash). No QA.
