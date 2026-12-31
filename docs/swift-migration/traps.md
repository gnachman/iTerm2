# Traps

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

The trap catalogue: patterns where a straightforward port changes behavior.
[translation-rules.md](translation-rules.md) is the seed and is not repeated
here. Every unit that finds a new trap adds it before closing. A reviewer is
given this file with every `port` commit.

Each entry says:

- **Pattern:** what the Objective-C does, with a short example.
- **Naive port:** what a direct translation does, and how the behavior
  differs.
- **Write instead:** the form to use.
- **Found in:** the unit and commit where it was first seen.

## Entries

### A readonly property ported as `@objc private(set) var`

- **Pattern:** a property that Objective-C callers can only read, written
  inside the class through its ivar:
  `@property (nonatomic, readonly) NSString *name;`
- **Naive port:** `@objc private(set) var name: NSString`. `@objc` exposes
  the setter to Objective-C too: the runtime gets `-setName:` and the
  property is readwrite, so Objective-C code, key-value coding and
  `respondsToSelector:` can now set it, although Swift code cannot.
- **Write instead:** a get-only `@objc` property over private storage
  (`private var nameStorage` and `@objc var name: NSString { nameStorage }`),
  or a `let` when the value never changes after `init`. The runtime
  snapshot comparison reports the added setter and the lost `readonly` as
  failures.
- **Found in:** phase0-runtime-snapshot-2, by experiment with the port
  fixtures in `ModernTests/RuntimeSnapshotFixtures/RuntimeSnapshotPortFixtures.swift`.

### A Swift convenience initializer that delegates to a designated initializer not exposed to Objective-C allocates twice

- **Pattern:** a class depends on the object that `+allocWithZone:` returned
  being the one that is initialized and later deallocated: an override of
  `+allocWithZone:` (a singleton, an instance counter, a pool), or
  `-dealloc` balancing work done in `+allocWithZone:`.
- **Naive port:** the class becomes Swift, and an initializer becomes a
  `convenience init` that delegates with `self.init(...)` to a designated
  initializer that is not `@objc`. From any caller, Objective-C
  (`[[X alloc] initWithFoo:]`) or Swift (`X(foo:)`), Swift then frees the
  first instance without sending it `-dealloc` (a weak reference to it
  reads nil afterwards), allocates a second instance through
  `+allocWithZone:`, and returns that one. So `+allocWithZone:` runs twice
  per instance, and one of the two never receives `-dealloc`. A convenience
  initializer that delegates to an `@objc` designated initializer allocates
  once and initializes in place. Shown by a probe built with Swift 6.4: an
  `NSObject` subclass with hooked `+allocWithZone:` and `-dealloc`, whose
  `@objc` convenience initializers delegate to an `@objc` `init()` (one
  allocation, initialized at the address `+alloc` returned) and to a
  designated initializer that is not `@objc` (two allocations and one
  `-dealloc`, whether called from Objective-C after `+alloc` or from
  Swift). `TokenExecutor` has this shape:
  `initWithTerminal:slownessDetector:queue:ownsQueue:` is a convenience
  initializer delegating to `init(_:slownessDetector:queue:ownsQueue:permits:)`,
  which is not `@objc`, and the instance census counted two allocations for
  each executor `VT100ScreenMutableState` makes.
- **Write instead:** have the convenience initializer delegate to an
  `@objc` designated initializer, or do not depend on `+allocWithZone:`
  and `-dealloc` pairing. A tool that counts instances must not rely on
  `-dealloc` alone; `ModernTests/InstanceCensus.swift` also holds a weak
  reference to each counted instance for this reason.
- **Found in:** `phase0-lifetime-witnesses`, while building the instance
  census.

### A parameter typed as a bridged class raises in the thunk for a wrong-typed object

- **Pattern:** an Objective-C method takes `NSString *` (or another class
  Swift bridges to a value type) and a caller can pass an object of another
  class, for example a value read from a profile or a plist.
- **Naive port:** the Swift parameter is `String` or `String?`. The `@objc`
  thunk bridges the argument before the body runs, and an object of the
  wrong class raises there. The Objective-C raised later, after changing
  state, or not at all.
- **Write instead:** probe each such boundary with a wrong-typed object and
  declare any difference in the commit message. Keep the Foundation type
  (`NSString`) where the difference matters.
- **Found in:** `iTermCacheableImage`, the port commit (a non-string icon
  path, reachable only from a hand-edited profile).

### `-init` marked `NS_UNAVAILABLE` becomes a trapping stub

- **Pattern:** the header marks `-init` (and so `+new`) `NS_UNAVAILABLE`.
  That is a compile-time check only: at run time `-init` is `NSObject`'s,
  and a reflective caller gets an object whose ivars are zero.
- **Naive port:** the Swift class declares only its designated
  initializer. Swift then registers an `-init` stub that traps when called.
- **Write instead:** nothing, when the census finds no caller; the runtime
  snapshot comparison lists `-init` under CHECK AGAINST THE SOURCE, and the
  commit message says that `-init` and `+new` now trap.
- **Found in:** `iTermColorSuggester`, the port commit.

### A window subclass loaded from a nib traps if it declares an initializer

- **Pattern:** an `NSWindow` or `NSPanel` subclass with no initializers of
  its own is named as a window's custom class in a xib. Nib loading creates
  the window with `-initWithContentRect:styleMask:backing:defer:`, not
  `-initWithCoder:` (which `NSWindow` marks `NS_UNAVAILABLE`).
- **Naive port:** the Swift class gains a designated initializer, or a
  stored property without a default. Swift then stops inheriting
  `init(contentRect:styleMask:backing:defer:)` and registers a stub in its
  place, and nib loading dies with "Use of unimplemented initializer". Left
  without `@objc(Name)`, the class is not found by its bare name and AppKit
  quietly makes a plain `NSWindow`, so code that relies on the subclass
  (for example an `NSPanel`-only message) raises later.
- **Write instead:** pin the name with `@objc(Name)`, declare no
  initializer and no stored property without a default, and test by
  loading the real nib with its real owner. The runtime snapshot then
  shows the inherited initializer as the class's one method, under CHECK
  AGAINST THE SOURCE.
- **Found in:** `iTermShellIntegrationPanel`, the dossier and the port.

### An override in an extension of an imported Objective-C class must be `public`

- **Pattern:** a category on an Objective-C class (one that stays in
  Objective-C) overrides a method the SDK declares on a superclass, for
  example `-valueForUndefinedKey:` from `NSObject`.
- **Naive port:** `override func value(forUndefinedKey key: String) -> Any?`
  in an `extension` of the class. It does not compile: “overriding
  instance method must be as accessible as the declaration it overrides”.
  Making it `@objc func` without `override` does not compile either
  (“conflicts with method ... from superclass”), and a parameter of another
  type than the SDK's (`Any?` for `NSString *`) is rejected the same way, so
  the bridged parameter type, and the raise in the thunk for a wrong-typed
  object (the entry above), cannot be avoided.
- **Write instead:** `public override func ...` (or `open`). The selector
  and encoding stay those of the SDK's declaration; check them with the
  runtime snapshot comparison.
- **Found in:** iTermApplication+Scripting, dossier E14 (toy probes) and
  the port.

### A non-ARC file cannot take a Swift replacement in its own target

- **Pattern:** a `.m` compiled in the non-ARC target `iTerm2Shared`.
- **Naive port:** `pbxproj_swap.py` replaces the `.m` with the `.swift` in
  the `.m`'s own target, so the Swift lands in `iTerm2Shared`, which compiles
  no Swift, has no bridging header and is set to `SWIFT_VERSION = 6.0`
  (`iTerm2SharedARC` is 5.0; Swift 6 thunks of `@MainActor` classes trap off
  the main thread).
- **Write instead:** move the `.m` to `iTerm2SharedARC` with
  `pbxproj_swap.py --m <path>.m --from-target iTerm2Shared --to-target
  iTerm2SharedARC`, then make the port's swap. On the full path the move
  is its own `arc` commit before the port. On the trivial and light
  paths, where the port is the move to ARC (lifecycle.md §3, condition
  9), the port runs the move and then the swap in the same change and
  reports both commands in that order; `batch_gate.py` takes one `--swap`
  for each.
- **Found in:** iTermApplication+Scripting, dossier E13.

### Casting a nonnull Objective-C string getter straight to `NSString` traps on nil

- **Pattern:** Objective-C that messages the result of a getter the SDK
  declares nonnull, such as `[[self localeIdentifier] isEqualToString:@"x"]`,
  where an unusual receiver (a subclass or a broken object) may still return
  nil. Messaging nil gives NO.
- **Naive port:** `(localeIdentifier as NSString).isEqual(to: "x")`. A probe
  with a receiver whose getter returns nil trapped with “Unexpectedly found
  nil while implicitly unwrapping” at `-Onone` and at `-O` (exit 133).
- **Write instead:** use the value as a `String`
  (`localeIdentifier == "x"`): a nil then bridges to an empty string at
  both optimization levels, which gives the Objective-C's NO. Pin it with a test whose receiver returns nil (a private subclass
  with the getter replaced through `class_replaceMethod`, since a Swift
  override cannot return nil). This matters only where reaching nil is
  plausible; nullability.md section 6 measured only the bound forms.
- **Found in:** NSLocale(iTerm), the author's bridging probe (2026-11-25).

### `self.class` is the receiver's class, not the class the code is written in

- **Pattern:** Objective-C that passes `self.class` or `[self class]`, for
  example to find a bundle or an image:
  `[NSImage it_imageNamed:@"NoColor" forClass:self.class]`. In a subclass
  that is the subclass.
- **Naive port:** naming the class, `for: iTermNoColorAccessoryButton.self`,
  often because a convenience initializer may not use `self` before
  `self.init` and `type(of: self)` is refused there. That gives the same
  answer today and the wrong one for a subclass, most visibly one in
  another bundle.
- **Write instead:** `Self.self`, which is the receiver's class and is
  allowed before `self.init` in a convenience initializer; elsewhere
  `type(of: self)`. Name the class only where the Objective-C did.
- **Found in:** iTermNoColorAccessoryButton (the owner, 2026-11-26: “In
  practice these are the same but the original code was robust to
  subclassing while this one is not.”).

### A shared instance made with `[[self alloc] init]` belongs to the receiver only in a class with subclasses

- **Pattern:** a class method that makes a shared instance under
  `dispatch_once` with `[[self alloc] init]` or `[self new]` and returns
  `instancetype`. In a class that has subclasses, the first class to ask,
  possibly a subclass, decides the object's class, and every later
  receiver gets that object. In a class with no subclass, `self` can only
  be the class itself, so `[self alloc]` is the same as naming the class
  (the owner, 2026-12-12: “Usually [self alloc] is just a synonym for
  [MyClass alloc] if there are no subclasses.”).
- **Naive port:** in a class with no subclass there is no trap: `static
  let shared = Foo()` is right. In a class that has subclasses, that
  `static let` always makes the base class, because a `static let`
  cannot depend on the receiver, and returning `Self` with `as! Self`
  traps when a subclass asks after the base class made the object. The
  opposite mistake, in a class with no subclass, is to reproduce the
  receiver dependence with a lock and a `required` initializer that
  nothing needs.
- **Write instead:** first check for subclasses in the whole tree (the
  code database's class hierarchy; a search for the class as a superclass
  in Objective-C, Swift, tests, other targets, nibs and strings naming the
  class; and the runtime snapshot). With none, a `static let` (private if
  the class method stays for Objective-C), returned by that method. Only
  with real subclasses, an optional static instance under a lock, made
  with `self.init()` from a `required` initializer, returning the class's
  own type rather than `Self`, so a later subclass receiver gets the
  existing object without a cast. A test can pin a subclass asking
  second; a subclass asking first is checked by reading, because it would
  change the process-wide instance for every later test.
- **Found in:** iTermCachingFileManager (its dossier review, 2026-12-11),
  which has no subclass and was simplified to a `static let` on
  2026-12-12 (“Make iTermCachingFileManager's shared instance a static
  let”); iTermAppHotKeyProvider kept a `static let` for the same
  reason.

### `-[NSString compare:]` is not Swift's `String.compare(_:)` or `<`

- **Pattern:** Objective-C that orders strings with `[a compare:b]` and
  no options, typically in a sort comparator.
- **Naive port:** `a < b`, or `a.compare(b)` on the Swift `String` that
  the Objective-C `NSString` imports as. Both order by Unicode scalar
  values; `-compare:` compares canonical decompositions. "Éditer"
  (U+00C9) sorts before "Fermer" under `-compare:` and after it under
  both Swift forms, also for an `NSString` bridged to `String` and for
  the decomposed "E\u{0301}diter" (measured 2026-12-11):

      let a = "\u{00C9}diter", b = "Fermer"
      a.compare(b).rawValue               // 1
      (a as NSString).compare(b).rawValue // -1
      a < b                               // false

- **Write instead:** `(a as NSString).compare(b)` when the order must
  stay the Objective-C's (it is stored, matched against another
  `-compare:` order, or documented), with a comment saying that Swift's
  `<` and `String.compare(_:)` order accented text differently. Keep the
  cast even though it looks over-literal; a port changes no behavior,
  and a change of comparison is its own commit. Where the strings are
  shown to the user in a list, ask through the orchestrator whether the
  literal order was intended: for Touch Bar labels the owner asked for
  Swift best practice, which the migration read as
  `localizedStandardCompare(_:)` (decisions.md, 2026-12-12), which
  ignores case except as a tie breaker, compares runs of digits by
  value and follows the current language's rules. A test with an
  accented label (“Éditer” against “Fermer”) tells `-compare:` from the
  Swift forms; plain ASCII labels do not.
- **Found in:** iTermTouchbarMappings (its test review, 2026-12-11).
  That class now uses `localizedStandardCompare(_:)` (decisions.md,
  2026-12-12).

### A bridged Swift dictionary does not keep `NSDictionary`'s key order

- **Pattern:** Objective-C whose result depends on the order of an
  `NSDictionary`'s keys: a stable sort over `-allKeys` that leaves equal
  items in key order, or a list built by enumerating the dictionary. For
  a dictionary made by Foundation that order comes from `NSString`'s
  hash, so it is the same on every launch.
- **Naive port:** parameters, results and stored state typed as Swift
  dictionaries. Bridging an `NSDictionary` to `[String: Any]` or
  `[AnyHashable: Any]` converts it to a native dictionary, whose key
  order comes from a hash seeded per process, and bridging it back keeps
  that order. Equal items then change places from one launch to the
  next; a helper that removes a key through a Swift dictionary does the
  same to everything stored after it.
- **Write instead:** where the order is visible, keep the state an
  `NSDictionary` and give the `@objc` entry points `NSDictionary`
  parameters and results, with their own Swift names; give Swift callers
  `@nonobjc` overloads taking Swift dictionaries (a Swift dictionary
  does not convert to `NSDictionary` implicitly, so the calls stay
  unambiguous, but two getters differing only in result type are
  ambiguous). Read stored values with `object(forKey:) as? NSDictionary`,
  not `dictionary(forKey:)`, and keep the object as it is. A test sends
  the selector an `NSDictionary` whose `-allKeys` order is checked not to
  be sorted order, and expects that order back.
- **Found in:** iTermTouchbarMappings (its dossier reviews, 2026-12-11).

### `NSRectFill` replaces pixels; `NSRect.fill()` blends

- **Pattern:** `[color set]; NSRectFill(rect);`. `NSRectFill` uses the copy
  operation.
- **Naive port:** `color.set(); rect.fill()`, which uses source-over. With
  an opaque color the pixels come out the same. With a clear or translucent
  color they do not: clear blended over anything changes nothing, so a view
  that erased itself to transparent stops doing so.
- **Write instead:** `rect.fill(using: .copy)` where the color can be
  anything but opaque, with a comment that says why in terms of the code
  as it stands. A plain `fill()` is right where the color is opaque.
- **Found in:** iTermTipRootView (2026-11-26); a test paints the view
  opaque red, draws, and expects transparent.

### A category that adopts a protocol loses clang's property copies in Swift

- **Pattern:** a category on a class that stays in Objective-C adopts a
  protocol that declares properties and inherits `NSObject`:
  `@interface iTermVariableScope (Global)<iTermGlobalScope>`, with the
  accessors written by hand in the category.
- **Naive port:** a Swift `@objc protocol` and an `extension` that declares
  the conformance. Clang copies the adopted protocol's properties into the
  category's property list, and also `NSObject`'s `description`,
  `debugDescription`, `hash` and `superclass`, once more for each such
  protocol list. A Swift extension makes none of these copies, so the
  class's runtime snapshot loses them.
- **Write instead:** the extension with the conformance declared and every
  accessor kept as an `@objc` instance method with the same selector and
  encoding; test that `conformsToProtocol:` still answers YES. The lost
  property entries are then an expected difference, behavior unchanged
  (the coordinator, 2026-11-26, accepted it for a class that stays in
  Objective-C; the comparison is to be taught this case).
- **Found in:** iTermVariableScope(Global), batch of 2026-11-26.

### A switch that leaves a local uninitialized for a value it does not list

- **Pattern:** a `switch` over an `NS_ENUM` with no `default:` assigns a
  local in every case it lists, and the code after the switch reads the
  local: `Params p; switch (style) { case A: p = ...; break; ... }
  use(p);`. A value the enum does not name, for example one read from a
  profile or an archive, leaves `p` uninitialized, and the code goes on with
  whatever was on the stack.
- **Naive port:** none compiles: Swift requires `@unknown default` and
  refuses to read a `let` not assigned on every path; returning, asserting
  and choosing a case each give a different defined result.
- **Write instead:** the result translation-rules.md section 5 gives an
  unlisted value from storage: do nothing (return before the code that
  needs the local), with a comment, and state in the commit message that an
  undefined result became a defined one. Do not pin it with a test, since
  the Objective-C has no defined result to pass against.
- **Found in:** iTermStatusBarAutoRainbowController, the port
  (`enumerateColorsWithCount:block:` with a style a hand-edited profile can
  hold).

### A header put in the bridging header is also compiled without ARC

- **Pattern:** a header declares an object property with no ownership
  attribute, `@property (nonatomic) id<Foo> foo;`. Under ARC that is strong,
  and every file that imported the header so far was compiled with ARC.
- **Naive port:** add the header to the bridging header so the Swift class
  can use it. The generated `iTerm2SharedARC-Swift.h` imports the bridging
  header, and files compiled without ARC import the generated header, so
  they now compile the property too and fail on
  `-Wobjc-property-no-attribute` (“default property attribute 'assign' not
  appropriate for object”), an error here.
- **Write instead:** say `strong` explicitly in the header, which changes
  nothing under ARC, before or with the change that bridges it.
- **Found in:** ToolJobs, the port (`-[iTermJobTreeViewController
  processInfoProvider]`).
- **Also:** a header with some nullability annotations but not all fails
  the bridging-header build on `-Wnullability-completeness`, an error here.
  To bridge it for a characterization run against the Objective-C, wrap
  the import in the bridging header with `#pragma clang diagnostic ignored
  "-Wnullability-completeness"` (scratch only, reverted with the port), or
  complete the header's annotations in an `annotate` commit first. Found in
  iTermStatusBarView (2026-12-31).

### Swift requires an optional initializer of an Objective-C protocol

- **Pattern:** an Objective-C class adopts a protocol with an `@optional`
  initializer and does not implement it, and callers test for it with
  `instancesRespondToSelector:`. `ToolbeltTool` has
  `-initWithFrame:URL:identifier:`, and `-[iTermToolbeltView
  classIsDynamic:]` treats any tool class whose instances answer it as a
  dynamic tool, made only from the dynamic tools registry.
- **Naive port:** Swift refuses the conformance until the class implements
  the initializer (`final` does not help). Adding a trapping one makes the
  class answer the selector, so the toolbelt never makes the built-in tool.
- **Write instead:** implement the initializer as a trapping stub with
  optional parameter types (`URL?`, `String?`; no implicitly
  unwrapped types, which the lints report) and answer the second test the
  caller makes: `class func isDynamic() -> Bool { false }`. Pin with a test
  that mirrors the caller's check, and list the two new selectors in the
  commit message's Snapshot line.
- **Found in:** ToolJobs, the port.
### A getter-only override of an SDK read-write property gains a setter

- **Pattern:** an Objective-C subclass overrides only the getter of a
  read-write property its superclass declares, for example
  `- (BOOL)hidesOnDeactivate { return NO; }` in an NSPanel subclass.
- **Naive port:** `override var hidesOnDeactivate: Bool { false }` does not
  compile: Swift cannot override a read-write property with a read-only
  one. The port must add `set { super.hidesOnDeactivate = newValue }`, and
  then the class's method list gains `-setHidesOnDeactivate:` and a
  read-write property entry, so `compare_runtime_snapshots.sh` fails. An
  `@objc(hidesOnDeactivate)` method is rejected as a selector conflict
  with the superclass getter.
- **Write instead:** the forwarding setter, with the snapshot difference
  (the added setter and the read-write property entry) named in the commit
  message's Snapshot line as behavior unchanged, as the port of
  iTermOpenQuicklyWindow did. Check before starting a unit whether it
  overrides only one accessor of an SDK read-write property.
- **Found in:** iTermOpenQuicklyWindow (2026-11-27).

### A getter that returns a pointer to a C struct instance variable

- **Pattern:** `- (const struct sockaddr *)sockaddr { return (const struct
  sockaddr *)&_sockaddr; }`. The pointer stays valid, at one address, for as
  long as the object lives.
- **Naive port:** a stored struct property and `withUnsafePointer(to:
  address) { $0 }`, or `&address`. The pointer is good only during the call:
  it can point to a temporary copy on the stack, so the caller reads freed
  stack memory.
- **Write instead:** for a struct that never changes after `init`, keep its
  bytes in an immutable `NSData` and return a pointer into `bytes`, which
  neither moves nor goes away while the object holds the `NSData`. Not a
  Swift `Data` in a stored property, whose bytes have no fixed address.
  Build the bytes as a `[UInt8]` written at the fields' offsets
  (`MemoryLayout<T>.offset(of:)`) and wrap them with
  `NSData(data: Data(bytes))`, which needs no pointer. Keep the values the
  class works with (a path, a port) as Swift values beside it, so that only
  the getter touches the pointer
  ([translation-rules.md §9](translation-rules.md)). Test that two reads
  give the same pointer and that its contents are still there after other
  objects are made and released.
- **Found in:** iTermSocketUnixDomainAddress, the port; the byte array
  from its later improvement.

### A C string in a fixed array, compared with `strncmp` and printed with `%s`

- **Pattern:** `char buf[N]` in a struct (imported as a tuple), filled with
  `snprintf`, compared with `strncmp(other->buf, buf, N)` against a pointer
  that may be shorter than the struct, and described with
  `[NSString stringWithFormat:@"%s", buf]`.
- **Naive port:** a pointer property into the tuple, passed to `strncmp`
  and to `String(format: "%s", ...)`. It keeps every hazard of the C. Note
  that `%s` decodes in the system's default C string encoding (MacRoman on
  an English system), not UTF-8, and a port must keep that.
- **Write instead:** keep the string's bytes as a `[UInt8]` without the
  NUL, read from any incoming pointer once. Compare against a bare pointer
  one byte at a time, stopping at the first byte that differs (the other
  string's NUL is such a byte, since the stored bytes hold none), then read
  one more byte and require NUL: that reads exactly what `strncmp` would.
  Decode with `String(bytes: bytes, encoding: String.defaultCStringEncoding)`,
  which needs no pointer and gave the same result as `%s` for every byte
  value; that was checked on one system encoding only (MacRoman), and under
  another it may return nil where `%s` gives a string. Decoding as UTF-8
  instead is a behavior change: it belongs in an `improve` commit, with the
  owner's agreement, stated in its message. Test the reads with
  the bytes placed right before an unreadable page (`mmap` and
  `mprotect`), so an overread crashes even without the address sanitizer.
- **Found in:** iTermSocketUnixDomainAddress, its improvement, where the
  owner chose UTF-8 for the description (2026-12-11).

### `-copyWithZone:` that can return nil

- **Pattern:** `-copyWithZone:` makes the copy with a failable initializer,
  `return [[Foo alloc] initWithPath:self.path];`, and so can return nil.
- **Naive port:** `copy(with:)` returns `Any`, which cannot be nil. Returning
  the optional as `Any` hands Objective-C an object (`NSNull`) instead of
  nil, and force-unwrapping adds a crash.
- **Write instead:** find whether a value that fails to copy can reach the
  method. If none can, copy the stored state without the failable
  initializer and name the difference in the commit message.
- **Found in:** iTermSocketUnixDomainAddress, the port.

### Subtracting from a coordinate that is no longer valid overflows

- **Pattern:** `MAX(0, (int)(end.y - overflow))`, where `end` is the `coord`
  of an `iTermResilientCoordinate` and `overflow` is
  `totalScrollbackOverflow`. A coordinate that is no longer valid gives
  `VT100GridAbsCoordInvalid`, whose `y` is `LLONG_MIN`. In C the subtraction
  wraps, the cast keeps the low 32 bits, which are `-overflow`, and the
  result is row 0.
- **Naive port:** `max(0, Int32(end.y - overflow))` always traps for such a
  coordinate: on the subtraction once the session has lost a line from
  scrollback, and on the conversion to `Int32` before that. `it_subtract` and
  `it_narrow` give the C result but are beta assertions, for a state the app
  can reach.
- **Write instead:** `max(0, Int32(truncatingIfNeeded: end.y &- overflow))`
  with a comment that names the invalid coordinate. Test it with a
  coordinate past the end of the session, in a session that has lost lines.
  `coord` of a nil coordinate is (0, 0) instead, and its `status` is 0, which
  is `StatusValid`.
- **Found in:** iTermGlobalSearchResult, the port (2026-12-11).

### Bridging a header can break `id` sends in files that import the generated header

- **Pattern:** a header the port needs declares a method whose selector
  other classes also declare with another type, such as
  `@property (readonly) NSInteger identifier;` in iTermActionsModel.h,
  while `NSUserInterfaceItemIdentification` and parser tokens have an
  object `identifier`. Files that send that selector to a bare `id`
  (`[syntaxTree.children[0] identifier]`) compile today because they never
  see the second declaration.
- **Naive port:** add the header to the bridging header so the Swift can
  use it. Files that import `iTerm2SharedARC-Swift.h` then see every
  bridged declaration. Each such send in a file compiled with ARC fails
  with “multiple methods named 'identifier' found with mismatched result,
  parameter type or attributes”; in a file compiled without ARC it is the
  warning `-Wobjc-multiple-method-names`, which the gate treats as an
  error. The build stops at the first such file. See also “A header put
  in the bridging header is also compiled without ARC”, the same
  mechanism with another failure.
- **Write instead:** before the commit that bridges the header, give
  those sends typed receivers in Objective-C (a preparation commit),
  rebuilding until no file fails; then bridge the header. To list every
  site at once, build with the header bridged and
  `-IDEBuildingContinueBuildingAfterErrors=YES`: a text search found only
  16 of the 22 sites for `identifier`, missing those in
  PSMTabBarControl.m and PSMYosemiteTabStyle.m (2026-12-14). A sender in a
  reserved path ([reserved.md](reserved.md)) needs the owner first.
- **Found in:** iTermActionsMenuController, the characterization tests
  (2026-12-12; senders in iTermFunctionCallSuggester.m, PTYTab.m,
  PseudoTerminal.m and ProfilesColorsPreferencesViewController.m, then
  reserved, whose typed receiver the owner allowed on 2026-12-12; the
  tests were written in Objective-C instead).

### Metal font IDs depend on the order in which tests run

- **Pattern:** a test that checks an attributed string or a cell's font
  through its metal font ID.
- **Naive port:** expecting a literal ID, such as 0 for Menlo 11.
  `-[NSFont it_metalFontID]` numbers fonts in the order the process first
  sees them and never forgets one, so any earlier test that creates a
  `PTYFontInfo` or `FontTable` (directly or through a profile helper)
  changes the IDs later tests see, and the test passes alone and fails
  in a whole suite.
- **Write instead:** compare the value with `it_metalFontID` of the font
  it belongs to.
- **Found in:** six attributed string builder tests (fixed 2026-12-12,
  “Make the attributed string builder tests independent of test order”).

### A hotkey's modifier flags are masked before a test can see them

- **Pattern:** a test that pins how a hotkey's modifier flags were read
  (for example, that all 64 bits of `NSEventModifierFlags` survive).
- **Naive port:** storing a modifier bit outside the ones hotkeys use and
  asserting that it comes back. `iTermShortcut` masks its modifiers with
  `kHotKeyModifierMask` (Shift, Control, Option, Command, the numeric
  keypad flag and the leader flag), and hotkey descriptors mask theirs
  with `iTermHotkeyModifierMask` in `NSDictionary+iTerm.m` (the first
  four only), so any other bit is dropped whatever the reading code did,
  and the test cannot fail for the reason it was written.
- **Write instead:** pin the read through a value that is stored
  unmasked, such as the key code.
- **Found in:** the fix that reads the app hotkey's settings at the width
  of their types (2026-12-12).

### `NSIntersectionRect` is not `CGRect.intersection(_:)`

- **Pattern:** `rect = NSIntersectionRect(rect, self.bounds);`, as in
  `-[iTermLegacyView drawRect:]`.
- **Naive port:** `rect.intersection(bounds)`. Where the rectangles do
  not overlap it gives `CGRect.null` (origin at infinity) where
  `NSIntersectionRect` gives `NSZeroRect`, and where they only share an
  edge it gives an empty rectangle on that edge (`(100, 0, 0, 10)`)
  where `NSIntersectionRect` gives `NSZeroRect` again. A rectangle with
  a negative width or height is standardized first by `intersection(_:)`
  (`(10, 10, -5, 10)` with `(0, 0, 100, 50)` gives `(5, 10, 5, 10)`),
  while `NSIntersectionRect` gives `NSZeroRect`. A caller that draws or
  compares the result sees a different rectangle.
- **Write instead:** keep `NSIntersectionRect(a, b)`, with a comment
  saying why, unless the code cannot reach either case.
- **Found in:** iTermLegacyView, the characterization tests and their
  mutation to `CGRectIntersection` (2026-12-14).

### A setter-only override of an SDK property gains a getter

- **Pattern:** an Objective-C view overrides only the setter of a
  property NSView declares, such as `-setHidden:` or `-setNeedsDisplay:`,
  and calls super.
- **Naive port:** none compiles without the getter: Swift overrides an
  imported property only with `override var`, which needs both accessors
  (property observers emit both as well), and an `@objc(setHidden:)`
  method conflicts with the superclass's setter. The class's method list
  then gains `-isHidden` or `-needsDisplay`, and its property list gains
  the property, so `compare_runtime_snapshots.sh` fails.
- **Write instead:** `override var` with a getter that returns
  `super`'s value, and the added getters and property entries named in
  the commit message's Snapshot line as behavior unchanged, as for the
  getter-only case above.
- **Found in:** iTermLegacyView, the port (2026-12-14).

### Clang fuses a multiply and an add into one instruction; Swift never does

- **Pattern:** a floating-point expression with a product inside a sum or
  difference, such as `_value = _alpha * _value + (1.0 - _alpha) * value;`.
  Clang's default (`-ffp-contract=on`) contracts such an expression into
  a fused multiply-add where the processor has one: on arm64 the code
  above is `fmul` then `fmadd`, so `_alpha * _value` is not rounded
  before the add, at `-O0` and `-Os` alike. The x86_64 slice has no fused
  multiply-add in its baseline and rounds each product. Contraction stays
  inside one expression; separate statements are not fused.
- **Naive port:** `value = alpha * value + (1.0 - alpha) * newValue`.
  Swift does not contract, so on arm64 the result can differ in the last
  bit (alpha 0.75, average 0.1, new value 0.3: the C gives exactly 0.15,
  the naive Swift 0.15000000000000002). Over 200,000 averages of eight
  random values the naive Swift differed from the C 374,599 times on
  arm64.
- **Write instead:** read the compiled C (`otool -tv` on the object of
  each slice) to see which products were fused, then write
  `c.addingProduct(a, b)` for each fused `a * b + c` under
  `#if arch(arm64)` and the plain expression otherwise, with a comment
  saying that each slice keeps the rounding it always had, and pin the
  result with a test whose inputs make the two differ, expecting each
  slice's own result.
- **Found in:** MovingAverage, the port (2026-12-14, `-addValue:`).

### A property whose accessors are also a protocol's methods loses its property entry

- **Pattern:** a class header declares `@property (nonatomic) NSDictionary
  *value;` and the class adopts a protocol that declares the same
  accessors as methods, `- (nullable id)value;` and `- (void)setValue:(nullable
  id)value;`, as the status bar knob controllers do.
- **Naive port:** an `@objc var value: NSDictionary?` does not satisfy the
  protocol, which Swift imports as `func value() -> Any?` and
  `func setValue(_:)`: a property cannot witness a method requirement, and
  the property and the methods cannot share the selector `value`. The
  witnesses must be methods, so the class's property list loses `value`
  and `compare_runtime_snapshots.sh` fails on the removed entry, although
  `-value` and `-setValue:` keep their encodings.
- **Write instead:** the methods, typed as the protocol declares them, and
  the lost property entry named in the commit message's Snapshot line as
  behavior unchanged after checking that nothing reads the property's
  attributes or binds to it (the census's key-value coding and Interface
  Builder columns, and the xib).
- **Found in:** iTermStatusBarKnobColorViewController, the port
  (2026-12-16).

### `NSString.hasPrefix` follows Swift's rules when the receiver is a Swift-native string

- **Pattern:** Objective-C that matches words with `[indexWord
  hasPrefix:token]` on strings Foundation made (the tokens of
  `-enumerateSubstringsInRange:options:usingBlock:` after
  `-lowercaseString` and `-stringByFoldingWithOptions:locale:`). These
  compare UTF-16 units literally: “が” as U+304C is not a prefix of “か”
  followed by U+3099, and the jamo U+1112 is a prefix of the jamo form of
  “한” (U+1112 U+1161 U+11AB) but not of the syllable U+D55C.
- **Naive port:** call the category from Swift, which imports
  `NSArray<NSString *> *` as `[String]` and `NSString *` as `String`, and
  compare with `(word as NSString).hasPrefix(token)`. Bridging does not
  keep Foundation's object: the folded tokens arrived in Swift as native
  strings (`__StringStorage`), and an immutable Foundation string kept
  its identity only in a simpler probe. Bridged back to `NSString`, a
  Swift-native string answers `-hasPrefix:` by Swift's canonical
  equivalence: true for the two forms of “が” in either order and for
  the jamo form of “한” against the syllable, and false for the jamo form
  against U+1112, where the literal answer is true. It is the receiver
  that decides: a Foundation-made receiver gave the literal answer with
  a Swift-native argument too. `-isEqualToString:` and `-compare:` gave
  the same answers for both kinds of receiver in every pair, and `-hash`
  for every string, of a set of 650 tricky strings (precomposed and decomposed letters,
  Hangul, ligatures, ß, emoji, the empty string). Measured 2026-12-17
  with compiled probes; the port's characterization tests failed on the
  naive form.
- **Write instead:** a literal prefix test on the UTF-16 units,
  `!prefix.isEmpty && word.utf16.starts(with: prefix.utf16)`, which gave
  `-hasPrefix:`'s answer for every pair in the same set (`-hasPrefix:`
  with an empty prefix is false, `starts(with:)` true). Equality, order
  and hashing may stay with `NSString` (`isEqual(to:)`, `compare(_:)`),
  which are literal for either kind of receiver. Pin the behavior with
  tests that index and query canonically equivalent forms (“が” both
  ways, and “한” against its jamo), with documents made from Swift.
- **Found in:** iTermPreferencesSearch, the port (2026-12-17).
  translation-rules.md §4 states the rule for `-hasPrefix:` and
  `-hasSuffix:`; this entry adds that bridging a Foundation string into
  Swift can make it Swift-native, so casting it back is not enough.

### `-[NSNumber intValue]` is Swift's `int32Value`, not `intValue`

- **Pattern:** Objective-C that takes a C `int` from a number, such as a
  file descriptor kept in an `NSNumber`: `close(_fileDescriptor.intValue)`
  after testing `_fileDescriptor.intValue >= 0`. `-intValue` keeps the low
  32 bits of a wider value, so 2^32 + 5 gives 5 and 2^31 gives a negative
  number, which the test rejects.
- **Naive port:** `number.intValue`. Swift imports `-intValue` as
  `int32Value` and gives `intValue` to `-integerValue`, an `Int`. The
  result does not compile against `close(_: Int32)`, and converting it
  afterwards keeps 2^31 as a positive `Int` where the Objective-C test saw
  a negative `int`, and traps or asserts on 2^32 + 5 where the
  Objective-C gave 5.
- **Write instead:** `number.int32Value` wherever the Objective-C sent
  `-intValue`, and `intValue` only where it sent `-integerValue`. Pin the
  truncation with a test that passes a number wider than 32 bits.
- **Found in:** iTermMultiServerMessage, the dossier's plan and the port
  (2026-12-17).

### An `+alloc` override that guards an abstract class cannot be written in Swift

- **Pattern:** an abstract root class overrides `+alloc` to fail when the
  receiver is the root class itself, so that only subclasses are made:
  `+ (instancetype)alloc { if ([self class] == [Root class]) { assert(NO); } return [super alloc]; }`.
- **Naive port:** `override class func alloc()` or a method with
  `@objc(alloc)`. Neither compiles: Swift marks `alloc()` unavailable and
  refuses any Swift method that defines the Objective-C class method
  `alloc`. Dropping the override silently removes the check.
- **Write instead:** the check in the designated initializer, after
  `super.init()`: `it_assert(type(of: self) != Root.self, ...)`. It now
  fires at initialization rather than allocation, and for a root instance
  made from Swift too, whose allocation goes through `+allocWithZone:`
  and not `+alloc`. The runtime snapshot loses `+alloc`, which the
  commit message names.
- **Found in:** iTermStatusBarLayoutAlgorithm, the dossier's probe and the
  port (2026-12-18).

### `import Quartz` breaks an unrelated file's override

- **Pattern:** a ported class needs a Quick Look panel type
  (`QLPreviewPanel`, `QLPreviewPanelDataSource`) and the Objective-C got
  it from `#import <Quartz/Quartz.h>`.
- **Naive port:** `import Quartz` in the Swift file. Quartz brings in
  ImageKit, whose informal protocol adds `isSelectable: Bool` to every
  NSObject; that becomes visible across the whole iTerm2SharedARC module,
  and `iTermOpenPanel.swift`'s `isSelectable` override stops compiling
  (“cannot override a property with type 'Bool'”).
- **Write instead:** `import QuickLookUI`, which declares the panel types
  without ImageKit.
- **Found in:** iTermQuickLookController, the port's first mutation build
  (2026-12-30).

### A Swift subclass of a specialized Objective-C lightweight generic class is left out of the generated header

- **Pattern:** `@interface Foo : iTermPublisher<NSNumber *>`, and
  Objective-C code names `Foo` (sends it a class method, declares a
  variable of its type).
- **Naive port:** `@objc(Foo) class Foo: iTermPublisher<NSNumber>`. The
  runtime still registers the class under its name (`NSClassFromString`
  finds it), but `iTerm2SharedARC-Swift.h` leaves it out, so Objective-C
  that names it stops compiling, and Swift refuses `@objc` on any member
  typed as `Foo` (“cannot be represented in Objective-C”). A member typed
  as the generic superclass is accepted.
- **Write instead:** port the generic superclass first, or leave the
  subclass in Objective-C; a file holding it and other classes can move
  the others alone (`pbxproj_swap.py --add-swift`).
- **Found in:** iTermCPUUtilization, whose `iTermLocalCPUUtilizationPublisher`
  stays in Objective-C (2026-12-30); a probe confirmed it.

### A no-copy NSString read into a Swift String is copied

**Pattern:** an Objective-C property returns an NSString made with `-initWithBytesNoCopy:...freeWhenDone:NO` over memory its owner frees (iTermStringLine's `stringValue`, made by CharArrayToString), and the caller stores it past the owner's life.

**Naive port:** `stringLine.stringValue ?? ""` in Swift, described as passing the same string. Bridging a non-owning NSString to a Swift String calls CFStringCreateCopy, which copies its characters, so the Swift holds valid text where the Objective-C held a dangling string: a behaviour difference (here an accidental bug fix).

**Write instead:** fix the Objective-C first in its own `fix` commit (copy where the string leaves the owner's life), then port; or, if the Objective-C is not fixed first, declare the difference in the port's message with a probe. A test that releases the owner before checking catches it on either side.

**Found in:** iTermRPCTrigger (2026-12-31).


### Splitting a Swift String at a separator follows grapheme clusters

**Pattern:** the Objective-C splits text with `-componentsSeparatedByString:` (a space, " | ", a comma), and the text can come from a user or a program.

**Naive port:** `text.components(separatedBy: " ")` on a native Swift `String`. That method splits between whole characters, so a separator that forms one grapheme cluster with its neighbour is not a split point: a space followed by U+200D (zero-width joiner) or a spacing mark such as U+093E, or a Prepend character (U+0600 to U+0605, U+06DD) followed by a space. NSString splits there on UTF-16 units. Strings Foundation made still go through NSString's own split when bridged, so the difference shows only for Swift-native strings, which makes it depend on where the caller's string came from. A combining mark after the separator stops the split in both.

**Write instead:** `(text as NSString).components(separatedBy: separator)`, with a comment naming the joiner case, and a test with `"a \u{200D}b"` from a Swift caller.

**Found in:** iTermProfileSearchToken and iTermStatusBarLayout(tmux) (2026-12-31).

### `NSEqualRects` is not `CGRect ==`

- **Pattern:** `if (!NSEqualRects(child.frame, rect)) { child.frame = rect; }`, as in
  `-[TextViewWrapper resizeSubviewsWithOldSize:]`.
- **Naive port:** `if child.frame != rect`. Swift's `==` on `CGRect` is `CGRectEqualToRect`,
  which compares standardized rectangles: `(0, 2, 10, -2)` equals `(0, 0, 10, 2)`, where
  `NSEqualRects` compares each field and says they differ. A view frame with a negative height
  (a container shorter than a margin subtracted from it) is then not replaced.
- **Write instead:** keep `NSEqualRects(a, b)`, with a comment saying why, unless neither
  rectangle can have a negative width or height.
- **Found in:** TextViewWrapper, the characterization tests and their mutation to
  `CGRectEqualToRect` (2027-01-01).

### A property named like an NSObject category member must override it, with its type

- **Pattern:** an Objective-C class declares a property whose name an `NSObject` category in the SDK
  already declares, such as `@property (nonatomic, readonly) NSString *className;` (Foundation's
  `NSScriptClassDescription.h` declares a nonnull `-className` on every `NSObject`), and the getter
  can return nil (`iTermReflectionMethodArgument` leaves it nil for arguments that are not objects).
  Objective-C overrides the category's method silently.
- **Naive port:** `@objc let className: String?`, or the same getter under another Swift name with
  `@objc(className)`. Neither compiles: Swift calls the first an override with the wrong type and the
  second a selector conflict with the superclass.
- **Write instead:** `override var className: String` over private storage, returning a value for
  the nil case (the empty string, which `NSClassFromString` treats as it treats nil), and declare the
  difference for Objective-C callers in the commit message, after checking what they read. Swift
  callers saw the empty string before the port too, since a nil in a nonnull `NSString` bridges to it.
- **Found in:** iTermReflection, the port (2027-01-01), with compiled probes of both naive forms.

### Casting an optional to a generic parameter that is `AnyObject` turns nil into `NSNull`

- **Pattern:** a generic Swift type stores an `AnyObject?` (a weak reference, say) and gives it back as its type parameter with `stored as? T`, and an Objective-C wrapper instantiates it with `T` = `AnyObject` (or `Any`) because its own interface is erased.
- **Naive port:** keep `stored as? T`. Casting a nil optional to `T` then succeeds for some `T`. When `T` is `AnyObject` or a protocol that `NSNull` adopts (such as `NSObjectProtocol`), nil is bridged to `NSNull` in an unoptimized build (probes built with `-Onone` gave `NSNull`, with `-O` nil), so Objective-C receives `NSNull` where it used to receive nil. When `T` is `Any` the cast gives a non-nil optional wrapping nil in both builds. With a class, a Swift class-only protocol, an `@objc` protocol or a protocol that is not class-bound and that `NSNull` does not adopt, the cast gives nil, which is why existing Swift users never saw it.
- **Write instead:** unwrap first, `guard let object = stored else { return nil }; return object as? T`, and test the wrapper's nil case (a box made with nil, and one whose object was freed) in a Development build.
- **Found in:** iTermWeakBox's generic core, `WeakBox<AnyObject>` (2026-12-31); the existing Objective-C test of a freed referent failed against the wrapper until `WeakBox.value` unwrapped first.
