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
- **Write instead:** first an `arc` commit that moves the `.m` to
  `iTerm2SharedARC` with `pbxproj_swap.py --m <path>.m --from-target
  iTerm2Shared --to-target iTerm2SharedARC`, then the port's swap.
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
