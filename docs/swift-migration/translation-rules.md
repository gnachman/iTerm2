# The mechanical port: translation rules

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

The port reproduces behavior, in canonical Swift wherever that loses no
correctness ([README.md §4](README.md); the owner, 2026-11-25). Each rule
below names a place where a straightforward translation changes behavior,
and says what to write instead. A rule applies only where the code can reach
the difference it guards: where no input can show it, write the idiomatic
Swift, not the guarded form. Example: `isEqualToString:` against an ASCII
literal is `identifier == "en_US"`, not
`(identifier as NSString).isEqual(to: "en_US")`, because no other string is
canonically equivalent to that literal (section 4).
The trap catalogue (`docs/swift-migration/traps.md`) extends this section as
new cases are found.

## 1. Integers and floating point

**Widths are preserved in stage one.** C `int` is `Int32`, `unsigned` is
`UInt32`, `long long` is `Int64`, `NSInteger` is `Int`, `unichar` is `UInt16`.
Swift refuses to mix these without a conversion, so the port makes every
implicit C conversion explicit. That is the mechanism by which goal 7 becomes
achievable later: after the port, every conversion is a visible, searchable
expression.

**Every conversion states its intent**, chosen from what the C did:

| C behavior | Swift |
|---|---|
| Implicit widening | `numericCast(x)` |
| Narrowing or a sign change that the code relies on (a hash, a byte taken from a wider value, a bit pattern) | `init(truncatingIfNeeded:)` or `init(bitPattern:)`, with a comment saying what relies on it |
| Any other narrowing or sign change | `it_narrow`, which gives the C result and is a beta assertion when the value changes (table below). `init(clamping:)` gives a different result from C and is not a port of a C conversion |
| Float to integer | `it_floatToInteger`, which truncates as C does and clamps NaN and out-of-range values (below). Plain `Int(d)` traps on NaN, infinity and out-of-range values |
| Integer to float | A plain initializer, which the lint allows. Note precision loss above 2^53 for `Double` and 2^24 for `Float` |
| Float to float | A plain initializer. `Float(d)` rounds and gives infinity out of range, as C does |

**Arithmetic.** Swift traps on overflow where C wrapped, so a `+`, `-`,
`*`, negation, or shift on a fixed-width integer in ported code is a possible
new crash, in release builds as well as development ones, wherever its
operands can really reach the limit. Most cannot, and those are written with
the plain operator (the classification below; the owner, 2026-12-09). For
the sites where overflow is plausible, the owner's rule
(decisions.md, 2026-11-20): **in release builds the port does what the C did
in practice, and in Development, beta and nightly builds and in tests every
overflow, changed value, undefined shift and out-of-range float conversion is
a beta assertion.** At those sites a port then changes nothing for release
users, good or bad, while development builds and tests find the problems.
This replaced a rule under which overflow clamped in release, which was itself a behavior
change and could turn a loop that relied on wrapping into one that never
ends. Float-to-integer conversion is the one exception, because there what C
does is not one fixed result: `it_floatToInteger` clamps (below). Integer
wraparound, narrowing and shifts keep the C result (decisions.md,
2026-11-20).

The helpers in `sources/Infrastructure/SwiftMigrationHelpers.swift`
([phase0.md §7](phase0.md)) implement it at the sites the classification
below sends to them. Each replaces one C expression whose
operands have type `T` and whose result is stored in a `T`:

| C expression | Swift | Result, in every build | Beta assertion when |
|---|---|---|---|
| `a + b` | `it_add(a, b)` | Wraps, as `a &+ b` | The sum does not fit in `T` |
| `a - b` | `it_subtract(a, b)` | Wraps, as `a &- b` | The difference does not fit; for unsigned `T`, `b > a` |
| `a * b` | `it_multiply(a, b)` | Wraps: the low bits of the product | The product does not fit |
| `-a`, signed `T` | `it_negate(a)` | Wraps: `-T.min` is `T.min` | `a` is `T.min` |
| `a << n` | `it_shiftLeft(a, n)` | The bits shifted out are dropped. C shifts at the promoted width, 32 bits for 8, 16 and 32 bit `T` and 64 bits for 64 bit `T`; both processors use only the low 5 bits of `n` for a 32 bit shift and the low 6 bits for a 64 bit shift, and for 8 and 16 bit `T` the store keeps the low bits | `n` is negative or at least the promoted width (C leaves both undefined), or the result is not `a * 2^n` because a set bit or the sign was lost. A negative `a` that loses nothing (`-3 << 2`) is not reported |
| `(T)x`, `x` an integer | `it_narrow(x, to: T.self)` | The low bits of `x`, sign-extended or zero-extended into a wider `T` | The value changes, including -1 converted to an unsigned type |
| `(T)f`, `f` a `float`, `double` or `CGFloat` | `it_floatToInteger(f, to: T.self)` | `f` truncated toward zero when that fits in `T`; otherwise clamped: `T.max` above the range and for +infinity, `T.min` below it and for -infinity (0 for an unsigned `T`), and 0 for NaN. The same on arm64 and x86_64 | `f` is NaN or its truncation does not fit in `T`. A dropped fraction is not reported: C drops it silently and constantly |

For 8 and 16 bit types C promotes the operands to `int`, computes there, and
the store truncates. The low bits are the same as wrapping in `T`, so the `T`
overload replaces `(T)(a + b)`. Where the C uses the promoted value at `int`
width (`int x = a + b` with `uint8_t a, b`), the port widens the operands
first ("Small-type promotion" below).

**Float to integer clamps.** A float converted to an integer type whose
range does not hold its truncation is undefined in C, and what clang's code
gives for it is not one fixed value: it differs between arm64 and x86_64,
between `-O0` and `-Os`, and between a result that is stored and one the
optimizer keeps in a register or folds from a constant. No single value
reproduces C, so `it_floatToInteger` clamps (decisions.md, 2026-11-20): a
value whose truncation is above `T.max` gives `T.max`, one whose truncation
is below `T.min` gives `T.min`, and NaN gives 0, on both processors, in every
build and at every optimization level. Code that worked by accident on such
values worked only sometimes, and the clamp is the result most likely to keep
it working. A value such as -0.5 truncates to 0 and is in range even for an
unsigned `T`. `Double(Int64.max)` is 2^63, which is out of range for `Int64`
and clamps back to `Int64.max`.

In a Deployment build `it_floatToInteger` is the conversion alone: on arm64
one `fcvtzs` or `fcvtzu` instruction for a 32 or 64 bit `T` (the instruction
saturates and gives 0 for NaN, which is the clamp), and that instruction
followed by a clamp for an 8 or 16 bit `T`. On x86_64, which has no
saturating conversion, it is two comparisons before the conversion. The
conversions are C functions in `sources/Logging/DebugLogging.h`, because
Swift's own initializers trap out of range and a C cast is undefined there.

**Float conversions in hot paths.** A float-to-integer conversion through
`it_floatToInteger` must not sit in a hot path (decisions.md, 2026-11-20).
With `BETA` it rounds and compares before converting, and reports, which
costs about ten instructions where the C had one. A hot path is code
[performance.md §2](performance.md) defines as one: the directories it names
(which the inventory's `HOT_PATH_DIRS` extends with `sources/CharacterSets`
and `sources/ScreenChar`), and any code [hot-paths.md](hot-paths.md)
lists by its test, “What counts as a hot path” (per character, per cell,
per token, or real work per visible line of a refresh; a simple per-line
lookup or code run once per refresh is not hot by itself). A port of such code
flags each float-to-integer conversion in the unit's dossier, and a cheaper
and less safe form is used only with the owner's sign-off, decided when that
code is ported. The cheaper form is `it_floatToIntegerUnchecked`, which gives
the same clamped result for every input with no check and no report in any
build: on arm64 in optimized builds it is one instruction for a 32 or 64 bit
result, plus a clamp for an 8 or 16 bit one. It never traps and is never
undefined behavior; what it gives up is the beta assertion that would have
found a NaN or an out-of-range value.

**Development, beta, nightly and tests.** Each event in the last column is a
beta assertion ([assertions.md](assertions.md)). Development, Beta and Nightly
builds crash on it. In ModernTests it fails the running test with the
assertion's message, and the helper returns its release result so the test
goes on.

**Release.** Deployment compiles each helper to its result alone, with no
check and no log: `it_add` on `Int32` is one add instruction, and
`it_floatToInteger` from `Double` to `Int` on arm64 is one `fcvtzs`.

**Intended wraps.** Code whose C relies on wrapping or truncating does not
use the helpers, which would assert every time the code does what it was
written to do. It uses `&+`, `&-`, `&*`, `&<<` and `init(truncatingIfNeeded:)`
or `init(bitPattern:)`, with a short comment saying what relies on the wrap.
[integer-findings.md](integer-findings.md) section 4 has examples from this
tree. `&<<` masks the count to the width of `T`, which matches C for 32 and 64
bit types only; for an 8 or 16 bit value whose count can reach 8 or 16, shift
in `Int32` and convert with `truncatingIfNeeded:`.

Signs that code relies on wrapping: unsigned arithmetic (wrapping is defined
behavior for unsigned types in C, so assume reliance until shown otherwise,
except an add on a 64-bit count, index, length or size, which the table
below covers),
hashes and checksums, random number generators, counters compared by
difference, bit manipulation, and a mask or `%` applied right after.

**Each arithmetic site is classified individually.** Write the plain
operator unless there is a real way for the value to overflow. A helper call
is for a site where overflow is plausible, not for one where it is merely
not proven impossible (the owner, 2026-12-09: “There's no way it's ever
going to overflow a 64 bit counter that is only ever incremented by 1...
Code legibility is important, and + is more readable than it_add.”, and
“outside data could easily be just under the max int and paranoia is
justified there.”).

| When | What to write |
|---|---|
| Test code | The plain operator, always. A trap in a test is a failed test |
| A 64-bit `Int` or `UInt` add or subtract whose operands are counts, indexes, lengths, sizes or small constants from the program's own state: a counter stepped by 1, `count - 1` after an emptiness check, an index plus an offset inside a collection | The plain operator, with no comment |
| A guard just above, or the types, make overflow impossible (the sum of two `Int32` values computed in `Int64`; `length - 2` after `length < 2` has returned) | The plain operator. No comment when the reason is visible within a few lines; a one-line comment saying why when it is not |
| A value that comes from outside the program and is not range-checked first: terminal escape sequence parameters, file or network contents, tmux and API messages, pasteboard data, user-entered numbers | The helper. This is where C wrapped quietly and Swift would crash on hostile or broken input |
| Multiplication, shifts and negation of values not known to be small; any arithmetic in 32 bits or narrower on values not known to be small | The helper |
| Unsigned subtraction where the right side can exceed the left | An explicit check, or the helper |
| The C relies on wrapping or truncating | The wrapping operator or `init(truncatingIfNeeded:)`, with the comment above (“Intended wraps”) |
| The value should never have been 32 bits | Stage two. In stage one pick one of the rows above |

When in doubt, ask what input or state would make the site overflow. If the
answer is “nothing a running app could reach”, use the plain operator. A
reviewer challenges a plain operator only by naming such an input.

The dossier's arithmetic table ([lifecycle.md §1](lifecycle.md), step 2)
lists only the sites that use a helper or a wrapping operator, each with its
reason. The `// bounded-by-type:` and `// bounded-by-guard:` comments that
earlier rules required are no longer needed; those already written stay, and
the lint still accepts them. Helper calls already in ported code stay until
stage two removes them.

The lint (`swift_ast_lints.py`, integer-arithmetic;
[phase0.md §6](phase0.md)) does not report a `+` or `+=` on a 64-bit type,
a `-` or `-=` on a signed 64-bit type, or any arithmetic in test code (a
file under a directory named `AILiveHarness` or ending in `Tests`, such as
`ModernTests`). It still reports multiplication, shifts, negation, any
arithmetic on a type narrower than 64 bits, and subtraction on an unsigned
type, unless a `// bounded-by-type:` or `// bounded-by-guard:` comment
covers the line. In those cases a plain operator therefore carries the
comment, naming the type or the guard that bounds it, even where the table
would need none (the second and third rows); a `-` on `UInt` after an
emptiness check is one. The lint cannot tell whether a value comes from
outside the program, so the row for outside data is the reviewer's job: a
plain `+` on an escape sequence parameter passes the lint and must be caught
in review.

**The helper calls are scaffolding.** They make code hard to read, and they
exist only so that a port neither traps where C wrapped nor hides an overflow.
Every one is removed in stage two ([stage-two.md](stage-two.md)) by replacing it
with ordinary Swift once the question at that site has been answered: a plain
operator where overflow is not plausible (the classification above), an
explicit check, or a wrapping operator. The inventory's summary counts the
calls that remain (`tools/swift_migration/inventory.py summary`).

Why 64-bit intermediates help: sums and differences of 32-bit values cannot
overflow 64 bits, and the product of two cannot either. Only chains of
products, multiplication, shifts and negation of 64-bit values not known to
be small, and arithmetic on values that come from outside the program, need
the helpers.

Further cases that need individual attention:

- **Unsigned subtraction** (`a - b` where `b` can exceed `a`, and `count - 1`
  on an empty collection) wraps to a huge value in C and traps in Swift. Each
  occurrence is examined individually. The usual C consequence is a loop that
  runs off the end, which is the out-of-bounds bug the owner accepts as a
  crash; port it so the failure is a clear assertion rather than a trap in
  range construction.
- **Division and modulo** by a non-constant get an explicit zero check. C's
  result is undefined (it is 0 on Apple silicon and a crash on Intel). The
  same policy as overflow applies: a beta assertion fires on a zero divisor,
  and in release the site returns the result the dossier chooses for it.
- **Mixed signed and unsigned comparison.** C converts the signed operand to
  unsigned, so `-1 < 1u` is false. Reproduce the C result and log it as a bug
  if it looks unintended.
- **Small-type promotion.** C promotes `char` and `short` operands to `int`
  before arithmetic, so `uint8_t + uint8_t` does not overflow at 255. In Swift
  it traps. Widen explicitly.
- **`NSNotFound`.** It is `NSIntegerMax`. Stored into an `int` it becomes -1
  and later comparisons with `NSNotFound` fail. Reproduce what the code
  actually does and log it. No compiler warning reports this, even with every
  warning enabled, so the dossier tool searches for it.
- **`BOOL` parameters and assignments.** See [nullability.md §10](nullability.md). The Intel slice
  truncates an integer to its low byte; an object pointer passed as `BOOL` is
  rejected on Intel and means `!= nil` on Apple silicon.

**Discovery runs.** Before porting units that do arithmetic on external data,
run the suite and the stress harness with the integer sanitizers in
[phase0.md §4](phase0.md) enabled on the Objective-C. The reports are a list of places where
truncation, sign change, overflow, or bad float casts actually occur with real
inputs. That is the evidence for "does the code depend on overflow", and it is
far more reliable than reading.

## 2. Messaging nil

In Objective-C a message to nil returns zero and does nothing. In Swift there
is no equivalent unless you write it.

- A receiver that the dossier or the header says can be nil is an optional, and
  the call is an optional chain. The zero result is written out: `?? 0`,
  `?? false`, `?? nil`, or an empty struct. Do not use `!`.
- A struct-returning call on nil gives a zeroed struct. Write that explicitly
  (`?? .zero` or the equivalent for the type).
- A chain `[[a b] c]` where `a` can be nil becomes `a?.b?.c` with one explicit
  default at the end.
- Where the nil case is plainly a bug (the method cannot do anything sensible
  afterwards), still port the no-op, and add an assertion per [assertions.md](assertions.md) so the
  case is detected.

## 3. Things that trap in Swift

Each of these needs a deliberate choice, recorded in the port commit or
covered by a lint:

- Array and string index out of range. Swift's own bounds check crashes in
  every build, which the owner accepts. Where a message would make the crash
  log more useful, add an `it_betaAssert` of the bound just before the
  subscript, with a message that identifies the site, but not in a loop that
  runs per character, per cell, or per token ([assertions.md](assertions.md)).
- Forming a range with `a..<b` or `a...b` where `a > b`.
- `removeFirst`, `removeLast`, `remove(at:)`, `first!` on an empty collection.
- `Dictionary(uniqueKeysWithValues:)` with duplicate keys. Use
  `init(_:uniquingKeysWith:)`.
- `stride` with a zero step.
- **Overlapping access.** Swift enforces exclusive access to a variable at
  runtime. A mutating method on a struct property, or an `inout` argument,
  that re-enters and touches the same property (a delegate callback that calls
  back in, for example) traps. Objective-C had no such rule. The dossier's
  re-entrancy notes drive this: where a method can be re-entered, do not hold
  `inout` or mutating access across the call that re-enters.
- `NSException` cannot be caught in Swift and must not unwind through Swift
  frames. Code that sat inside `@try` and calls something that raises
  (`NSKeyedUnarchiver`, `NSFileHandle`, `NSTask`, key-value coding with an
  unknown key) goes through `ObjCTry`.

## 4. Foundation types

In stage one, keep the Foundation class where a caller can reach a
difference in behavior, as the items below say. For collections, write the
Swift type everywhere else (the first item); the other items (`NSString`
indexing, `NSURL`, `NSNumber` and the rest) are unchanged by it. Switching
a type that Objective-C sees, or one whose difference a caller can reach,
is a stage-two change with its own tests.

- **Swift collections unless a caller can reach a difference.** The owner,
  2026-12-31: “We should use idiomatic Swift types when it is safe to do
  so”. A port's private storage, its locals, and its members that
  Objective-C does not see are `Set`, `Dictionary` and `Array`, not
  `NSMutableSet`, `NSMutableDictionary` and `NSMutableArray`, and a
  lightweight generic class's logic is a Swift generic type by section
  10. This is a translation, not an improvement ([README.md §4](README.md)):
  where no caller can reach a difference, the two give the same result
  for every input the code sees. A Foundation
  collection stays only for a difference a real caller can reach. The
  known cases, for example:
  - string elements or keys that can be non-ASCII held as `String` or
    `AnyHashable`, where canonical equivalence against literal comparison
    matters (“String equality and hashing”, below); `Set<NSString>` and
    `[NSString: V]` keep the literal comparison, so an
    `NSMutableDictionary` keyed by `NSString` paths becomes
    `[NSString: V]`, unless a mutable key can change after insertion (the
    last item);
  - `NSNumber` elements or keys held as Swift numbers or `AnyHashable`,
    which compare differently: an `NSMutableSet` holds `@1`, `@1.0` and
    `@YES` as one element, a `Set<AnyHashable>` of the same three as two;
  - a mutable instance shared with or handed to Objective-C, or captured
    and changed elsewhere (“Mutable collections are references”, below);
  - a collection from outside whose elements are converted one by one
    (“Collections from outside”, below);
  - an enumeration order some caller observes ([traps.md](traps.md), “A
    bridged Swift dictionary does not keep `NSDictionary`'s key order”);
  - a bridging cost measured, or a member marked frequently called, under
    [performance.md §1](performance.md);
  - an element or key whose `-hash` or `-isEqual:` result can change after
    insertion: `NSMutableSet` tolerates it, while a Swift `Set<NSObject>`
    can trap when it rehashes (“Duplicate elements of type 'NSObject' were
    found in a Set”, seen in an unoptimized build) or lose the element;
  - a mutable key, such as an `NSMutableString`, changed after insertion:
    `NSMutableDictionary` copies its keys and a Swift `Dictionary` does
    not, so the Swift dictionary then finds the entry under the new text
    and not the old.

  A difference outside this list counts too, when a real caller can reach
  it; the comment names it.

  A Swift `Set`, or a `Dictionary` key, whose type is an `NSObject`
  subclass (`Set<NSObject>`, `Set<SomeNSObjectSubclass>`, and also
  `Set<NSString>` or `Set<NSNumber>`) is hashed with `-hash` and compared
  with `-isEqual:`, because `NSObject`'s `Hashable` conformance calls
  them; so is an instance of a class Swift does not bridge to a value
  type held as `AnyHashable`. Only a bridged class's object held as
  `String`, a number type or `AnyHashable` is converted and compared by
  Swift's rules: a `Set<AnyHashable>` holds the precomposed and decomposed
  “é” as one element where `NSMutableSet` and `Set<NSString>` hold two.
  (Checked by a compiled Swift program on macOS, 2026-12-31.) “The
  Objective-C did it this way”, or a difference that only a test's inputs
  can show, is not a reason. A Foundation collection that stays carries a
  one-line comment naming the reachable difference. Example: the port of
  `iTermDirectedGraph` kept its vertexes and edges in `NSMutableSet` and
  `NSMutableDictionary` so that vertexes were compared with `-isEqual:`.
  No Objective-C used the class, its one caller was Swift with
  `NSObject`-subclass vertexes, which a Swift `Set` already compares with
  `-isEqual:`, and only the tests used strings and numbers, so Swift
  collections were right.
- **`NSString` and string indexing.** Terminal code indexes strings by UTF-16
  unit and does `NSRange` arithmetic. Swift `String` counts grapheme clusters,
  `count` is linear, and its indices are not integers. Code that uses `length`,
  `characterAtIndex:`, `substringWithRange:`, or `NSRange` stays on `NSString`
  or uses the `utf16` view deliberately.
- **String equality and hashing.** `isEqualToString:` compares UTF-16 units.
  Swift `==` on `String` uses Unicode canonical equivalence, so precomposed
  and decomposed forms of the same text compare equal in Swift and unequal in
  Objective-C. This changes dictionary keys, set membership, and comparisons
  of file paths. Where the data can be non-ASCII and the distinction matters,
  compare as `NSString`. Where it cannot matter, as in a comparison with an
  ASCII literal, use `==` (the owner, 2026-11-25, of
  `(identifier as NSString).isEqual(to: "en_US")` in the `NSLocale(iTerm)`
  port: “The idiomatic port would be identifier == "en_US". Is there a good
  reason to call isEqual(to:)?” There was none).
- **Ordering.** `compare:` and Swift `<` do not sort the same way.
- **Categories on `NSString`.** Port one as an `@objc extension NSString`,
  not as an extension of `String`, so that Objective-C callers keep the
  methods and the receiver is not bridged. Inside, keep working on
  `NSString`: do not move a method's body to `String` APIs because it reads
  better. For every method, the author's notes and the reviewer's check say
  what it does with UTF-16 units against grapheme clusters, with lone
  surrogates, with precomposed against decomposed text in comparisons and
  searches, with `NSRange` and `NSNotFound`, with the empty string, and
  whether an argument or a result can be nil. This holds on the trivial path
  too (the owner, 2026-12-07: “Take care with NSString categories. Swift's
  strings are quite different from ObjC's.”). `-hasPrefix:` and
  `-hasSuffix:` compare literally for a string made by Foundation but by
  canonical equivalence for a native Swift string bridged to `NSString`
  (U+2329 against U+3008), so a Swift body keeps both behaviors only by
  calling them on the receiver as `NSString` (found by the port of
  `NSString(CommonAdditions)`; the owner agreed on 2026-12-08).
- **`NSURL`.** Keep `NSURL` in stage one. `URL` differs in parsing, in what it
  rejects, in bridging of file reference URLs, and in which properties are
  cached. Any switch is a stage-two change that needs tests with the URLs the
  feature really sees.
- **`NSNumber`.** Call `intValue`, `boolValue`, `doubleValue` and so on, as the
  Objective-C did. `as? Int` fails for a number holding 3.5 where `intValue`
  gave 3; `as? Bool` fails for 2 where `boolValue` gave true.
- **Collections from outside.** `as? [String: String]` succeeds or fails for
  the whole collection. Objective-C took the dictionary and failed, or did
  not, per element as each was used. Cast to `[AnyHashable: Any]` or
  `NSDictionary` and convert elements individually, reproducing what the
  Objective-C did with a wrong-typed element.
- **Mutable collections are references.** An `NSMutableArray` ivar that is
  handed to other objects, returned from a getter, or captured by a block is
  shared. A Swift `Array` is copied. If the dossier shows the instance
  escaping, it stays `NSMutableArray` in stage one.
- **`copy` properties** copy on assignment. A Swift `String` or `Array`
  property has value semantics already; an `NSMutableString` passed in from
  Objective-C must still be copied.
- **A strong array property becomes a plain Swift array** (exported to
  Objective-C as `copy`), unless something is meant to write to the array
  from outside: a caller that keeps the array it set, or the one it got,
  and mutates it to change the object's state. Only then does the port
  keep `strong`, with one `@objc` member typed `NSArray` or
  `NSMutableArray` as the Objective-C was. The owner, 2026-12-12: “A
  strong array (i.e., not copy) is usually a bug, unless it's meant to be
  written to externally.” The census of callers says which. A port does
  not add an `NSArray` member beside the Swift one to keep `strong`, and a
  characterization test that pinned `strong` is changed to expect `copy`
  (decisions.md, 2026-12-12).
- **Bridging cost.** See [performance.md §1](performance.md).

## 5. Control flow and declarations

- C `switch` falls through unless there is a `break`. Check every case.
- A C `switch` without `default` silently does nothing for an unlisted value.
  The Swift version must do the same for values that can arrive from storage
  or from Objective-C (`@unknown default` with no action), unless it is an
  internal invariant, in which case assert. A Swift `switch` over an imported
  `NS_ENUM` needs `@unknown default` in any case; that is a Swift requirement
  and does not conflict with the rule that an Objective-C `switch` over an
  enum has no `default:`.
- Function-like macros are invisible to Swift. Provide a `static inline`
  function or a Swift equivalent with identical semantics, including argument
  evaluation count (a macro may evaluate an argument twice).
- `static` locals, and `static` and global variables, become static
  properties of a type (`static let` or `static var`). Migration Swift
  declares no file-scope `var`, stored or computed (decisions.md,
  2026-11-20); the lint `file-scope-var` in [phase0.md §6](phase0.md)
  reports one. A file-scope `let` constant is not reported until the owner
  confirms whether it is banned too.
- `+load` and `+initialize` have no Swift equivalent. Keep a small Objective-C
  shim or replace with an explicit call from a known startup point, as an
  `undynamic`-style prep commit. The port that then drops the method names
  the replacement in a `Swift-Port-Dropped` line of its message
  ([lifecycle.md §1](lifecycle.md), step 5, “Methods Swift cannot
  carry”).
- C structs with bitfields, unions, or packing (for example `screen_char_t`)
  stay in C headers.
- Atomic properties (about 270 are atomic by default, and about 190 more are
  declared atomic explicitly). Swift properties are not atomic. See
  [concurrency.md §3](concurrency.md). If the dossier shows the property is read and written on different
  threads, the port needs an explicit lock. If it is only used on one thread,
  note that and move on. A property relied upon across threads is stored in
  a private `MutableAtomicObject` (`sources/Infrastructure/Mutex.swift`) and
  exposed as an `@objc` computed property whose getter returns its `value`
  and whose setter is `_ = storage.getAndSet(newValue)`, so the old value is
  released after the lock is dropped ([concurrency.md §3](concurrency.md)).

## 6. Threads and locks

[concurrency.md](concurrency.md) covers concurrency in full and must be read before porting any code
that takes a lock, dispatches a block, or is called from more than one thread.
In brief:

- `@synchronized(obj)` is ported with the same runtime functions,
  `objc_sync_enter` and `objc_sync_exit`, not with a different lock.
- Queue and thread affinity is preserved exactly. No `async`/`await`, actors,
  or new `@MainActor` in stage one.
- A `dispatch_once` with a function-level `static` token becomes a
  `static let`, also when its block makes the shared instance with
  `[[self alloc] init]` or `[self new]` in a class that has no subclass,
  where `self` can only be that class. Only a class that really has
  subclasses keeps the receiver-dependent form of
  [traps.md](traps.md), “A shared instance made with `[[self alloc]
  init]`” (the owner, 2026-12-12). A token stored in an ivar or a struct
  has no Swift equivalent; see [concurrency.md §5](concurrency.md).
- A Swift closure captures variables, where an Objective-C block copied
  values; see [concurrency.md §6](concurrency.md).

## 7. Shape of a stage-one Swift class

- `@objc(OriginalName) class OriginalName: OriginalSuperclass`.
- Every member that was in the header is `@objc` with the same selector, set
  explicitly with `@objc(selector:name:)` where Swift's default spelling would
  differ.
- Members that are swizzled, observed with key-value observing, or used with
  key-value coding are `@objc dynamic`.
- Not `final`, not `private`, where Objective-C or a xib reaches it.
- Private Objective-C methods become `private` Swift methods only after the
  census shows no selector-based reference to them.
- Initializers keep their designated and convenience structure. Swift's
  two-phase initialization forbids calling methods on `self` before all stored
  properties are set, which Objective-C `init` methods do freely. Where that
  forces a property to be optional or implicitly unwrapped, prefer a default
  value; if an implicitly unwrapped property is unavoidable, list it in the
  commit message.
- An implicitly unwrapped type outside a property (a parameter type, a
  result type, a local or file-scope variable's declared type, `init!`) is
  allowed when it is the best way to proceed, for example to match an
  unannotated Objective-C signature, but not indefinitely
  (decisions.md, 2026-11-20). Each such site carries
  `// SWIFT-MIGRATION-IUO: <reason>`, with a non-empty reason, on the line
  above it or at the end of the same line, and is removed once it is no
  longer needed. A marker covers the one line it is on (at the end of a line)
  or the line below it (alone on its line), so declarations on consecutive
  lines need one marker each. The lint in [phase0.md §6](phase0.md) reports
  unmarked sites, `swift_lints.py --list-iuo` lists the marked ones, and the
  inventory counts the markers. A property, including one of a function-local
  type, is covered by the item above, not by this one.
- `deinit` reproduces the `dealloc` audit from [arc.md](arc.md) step 3.

## 8. Unsafe pointers

Goal 1 is to reduce unsafe code. A port of C code can easily turn into
`UnsafeMutablePointer` arithmetic, which keeps every out-of-bounds hazard of
the C. So unsafe pointers are used sparingly, and only for one of three
reasons (section 9 says what each allows):

- **A performance need in a hot path**, shown by a measurement.
- **A temporary need** at the boundary of Objective-C that is not yet
  ported, until that code is ported, after which the use is removed.
- **A system or C API with no Swift equivalent** (`bind`, `ioctl`, a
  struct the kernel reads or fills, the Objective-C runtime's C
  functions, and a method of Apple's own Objective-C frameworks that takes
  a pointer, such as `NSBitmapImageRep`'s `getPixel(_:atX:y:)` or an
  enumeration block's `stop`), which no port will remove. The app's own C
  that stays in C by decision counts as such an API: a function or type
  that [performance.md §2](performance.md) names as staying in C, or
  that the owner decided stays in C (`decisions.md`), such as the `screen_char_t` helpers in
  `sources/ScreenChar/ScreenChar.h` (`ScreenCharSetDWC_RIGHT` takes a
  cell by pointer). The app's C or Objective-C that nothing so names is
  not yet ported, and a pointer it forces is a temporary need (previous
  bullet).

Each use carries a marker comment on the line above it, and the lint in
[phase0.md §6](phase0.md) rejects any use without one:

- `// SWIFT-MIGRATION-UNSAFE(hot): <reason>` for a performance need. The
  reason names the measurement that justified it. These may be permanent.
- `// SWIFT-MIGRATION-SHIM: <reason>` for a temporary need. This is the
  existing shim marker from [objc-state.md §1](objc-state.md), so these are removed along with the
  other shims and count against the file being finished.
- `// SWIFT-MIGRATION-UNSAFE(system): <reason>` for a system or C API,
  including the app's own C that stays in C by decision. The reason
  names the API and why Swift has no equivalent, or, for the app's own
  C, the function and the decision that keeps it in C. These may be
  permanent and do not count against the file being finished, since the
  owner's rule of 2026-12-11 accepts such a boundary (section 9), and
  his answer of 2026-12-12 makes a pointer passed to the app's C that
  stays permanent too (“For Q46, Treat it as permanent.”; decisions.md).

Calling an existing Objective-C or C API whose imported signature takes a
pointer, such as an out-parameter, is not a new use of unsafe code. It still
gets a marker, so that the lint stays simple: `SWIFT-MIGRATION-SHIM` when
the API is the app's own Objective-C or C that is not yet ported, and
`SWIFT-MIGRATION-UNSAFE(system)` when it is a system framework, a C API,
or the app's own C that stays in C by decision (above). The lint cannot detect such a
call when it names no unsafe pointer API (`&x` passed to a pointer looks the
same as `&x` passed to an `inout` parameter), so it does not enforce the
marker there.

A pointer type in the signature of an `override` (its parameter types,
result or property type, and where clause) needs no marker, because the
overridden declaration already contains it, as in `NSFormatter`'s
`isPartialStringValid(_:newEditingString:errorDescription:)`. A pointer in
the body, an accessor or a default argument value still needs one.

The pointer-returning ivar accessors in [objc-state.md §2](objc-state.md) fall under this rule, as
do `Unmanaged` conversions for C callback contexts.

Swift's own safety checks stay on in release builds ([performance.md §1](performance.md)).

## 9. Safe Swift, not C mirrored into Swift

The owner, 2026-12-11, of a port that mirrored its C line for line: “I'd
like to get things into safer swift constructs when possible. Sometimes
you have a C array - that's life with a Unix system - but we want to avoid
holding on to those or using the C standard library when possible, because
it is so fraught with peril”. A port keeps the C's behavior, not its
pointers.

**Pointers and C arrays only where something forces them.** A pointer, or
a C array (a `char *`, a struct field Swift imports as a tuple, a buffer a
system call fills), is accepted in one of three cases, each with its
marker (section 8):

- an Objective-C interface that is not yet ported and passes, takes or
  returns a pointer (a parameter, a result, a block's parameter, a
  property): `SWIFT-MIGRATION-SHIM`;
- a system or C API with no Swift equivalent (`bind`, `read`, `ioctl`,
  `getsockname`, a struct the kernel reads or fills, the Objective-C
  runtime's C functions, a method of Apple's Objective-C frameworks that
  takes a pointer, the app's own C that stays in C by decision, as
  section 8 says): `SWIFT-MIGRATION-UNSAFE(system)`;
- a hot path where a measurement justifies the pointer or the C call
  ([performance.md §2](performance.md)): `SWIFT-MIGRATION-UNSAFE(hot)`.
  This section does not change that case; the measurement decides it.

An interface the unit itself defines does not force a pointer; only a
caller that uses the pointer does. A pointer parameter no caller uses (a
block's `BOOL *stop` that no block sets) is left out of the Swift
interface (decisions.md, 2026-12-14).

In the first two cases the pointer or array is converted, once, at the
boundary, to a Swift value (`[UInt8]`, `Data`, `String`, a Swift struct, a
number), and that value is what the class keeps and works with. A pointer
is not stored and not returned, unless an unported Objective-C caller
requires exactly that; the storage that backs it then exists only for that
caller ([traps.md](traps.md), “A getter that returns a pointer to a C
struct instance variable”), and the class's own logic reads its Swift
value, not the storage.

**The C standard library is not used where Swift can do the job.** System
calls are fine. The string, memory and number-parsing functions are not,
outside a measured hot path; nor is a printf-style `%s` given a pointer,
nor offset arithmetic on a raw pointer where a typed or bounded buffer
works. Each row below states what the C does that the Swift must
reproduce; every row was checked against the C function by a compiled
Swift program on macOS (2026-12-11). Where a row says there is no drop-in
equivalent, or the code's inputs reach a case the row does not cover, the
author stops and reports (below).

| C | What the C does | Swift |
|---|---|---|
| `strlen`, `strnlen` over a buffer of known size | Counts the bytes before the first NUL; `strnlen` stops at its bound | At the boundary, a view bounded to the bytes the boundary says are valid (`UnsafeRawBufferPointer(start:count:)`, `.prefix(n)` for the bound) and `prefix(while: { $0 != 0 }).count`; on a Swift value, `count`, or `firstIndex(of: 0) ?? count` |
| A C string of unknown length (the result of `strerror`, `getenv`, a runtime function) | Ends at its NUL, with no stated size | `String(cString:)`, which repairs bad UTF-8 with U+FFFD, or `String(validatingUTF8:)`, which gives nil for it, as `stringWithUTF8String:` does; choose the one that matches the C, by the decoding note below |
| `strcmp`, `strncmp`, `memcmp` | Compare bytes as unsigned values; the `str` forms stop at the first NUL, `strncmp` after `n` bytes | Equality: `==` or `elementsEqual` on the bytes, bounded first with `prefix(while: { $0 != 0 })` and `prefix(n)` where the C stopped. Order: `lexicographicallyPrecedes` on `UInt8`, which gives the C's sign |
| `strcasecmp`, `strncasecmp` | Compare after folding A to Z to a to z, one byte at a time, in the C locale, which the app does not change; bytes above 127 are not folded | `elementsEqual(_:by:)`, or `lexicographicallyPrecedes` on the folded bytes, with a fold of only A to Z. Not `caseInsensitiveCompare` or `lowercased()`, which fold Unicode: `strcasecmp` finds “É” and “é” in UTF-8 different, `caseInsensitiveCompare` finds them equal |
| `strchr`, `memchr` | `strchr` searches up to the first NUL and finds the NUL itself when asked for 0; `memchr` searches exactly `n` bytes | `firstIndex(of:)`, on the bytes bounded at the NUL for `strchr` (unbounded, it finds bytes past the NUL) and on the `n` bytes for `memchr`. `strchr(s, 0)` is the bounded count |
| `strstr`, `memmem` | `strstr` searches up to the NUL and finds an empty needle at the start; Darwin's `memmem` finds no empty needle | `firstRange(of:)` on the bytes (bounded at the NUL for `strstr`). It finds no empty needle, as `memmem` does here; for `strstr`, an empty needle is position 0, written out |
| `strcpy`, `memcpy`, `memmove`, `strdup`, `strcat` | Copy or append bytes | Assignment of a Swift value, `Array(bytes)`, `Data(bytes)`, `append(contentsOf:)`, `replaceSubrange` (which also gives `memmove`'s result for overlapping ranges) |
| `strncpy` into a zeroed struct field of size `n` | Copies the source up to its first NUL, at most `n` bytes, and fills the rest with zeros; a source of `n` bytes or more leaves no NUL | `withUnsafeMutableBytes(of: &field) { $0.copyBytes(from: source.prefix(while: { $0 != 0 }).prefix(n)) }` under `SWIFT-MIGRATION-UNSAFE(system)` when the struct goes to a system call. A C source has no NUL before its end, but a Swift `String`'s `utf8` can, so the `prefix(while:)` is needed for the same bytes |
| `strlcpy` into a field of size `n` | The same up to the first NUL, at most `n - 1` bytes, always ending with a NUL; returns the source's length, which C compares with `n` to detect truncation | The same with `.prefix(n - 1)` into a zeroed field; the source's `count` (up to its first NUL) replaces the return value |
| `memset`, `bzero` to zero | Zero the bytes | A zero-initialized value: `sockaddr_un()`, `[UInt8](repeating: 0, count: n)` |
| `snprintf`, `sprintf` | Format; `%s` copies the C string's bytes unchanged; `snprintf` keeps at most `n - 1` bytes, which can cut a UTF-8 character in two, and returns the length it would have written; with `n` of 0 it writes nothing | String interpolation gives the same text: for `%d` of an `Int32`, and for `%s` of a C string that holds UTF-8, as that string. `String(format:)` gives it only with `%@` and a Swift `String`, and with `%d` only for an `Int32` (`%d` reads 32 bits, so an `Int` above that range prints wrong; `%ld` reads an `Int`); its `%s` decodes in the default C string encoding (next row), and it must never be given a Swift `String`, which reaches it as an object pointer. Where the C truncated into a buffer of `n` bytes, keep at most the first `n - 1` bytes of the UTF-8 (`utf8.prefix(n - 1)`), cutting a character as the C did, and use `utf8.count` where the C used the return value. For `n` of 0 nothing is written and only `utf8.count` is used |
| `%s` or `%S` in a format string, given a pointer | Decodes in the system's default C string encoding, not UTF-8 | `String(bytes:encoding: String.defaultCStringEncoding)` gave the same string as `%s` for every one-byte and sampled two-byte input on this machine, where that encoding is Mac OS Roman and decodes every byte. It follows the system's settings, so a port that changes `%s` to it names the difference it could make elsewhere; `String(decoding:as: UTF8.self)` changes the result for any byte above 127 |
| `atoi`, `atol`, `strtol` and the other `strto` integer parsers | Skip leading white space, take a sign, read digits up to the first other character, give 0 when there are none; `strtol` also takes a base (`0x` with base 0 or 16) and clamps on overflow with `errno`, and `atoi` is undefined on overflow | No drop-in equivalent: stop and report, unless the code's inputs are shown to be plain decimal digits, optionally signed, within range, where `Int32(text)` and the like give the same value. `Int32(" 12")` and `Int32("12abc")` are nil where `atoi` gives 12 |
| `atof`, `strtod`, `strtof` | Also read exponents, `inf`, `nan` and hexadecimal floats, and a leading prefix | No drop-in equivalent: stop and report |
| `ptr.advanced(by: offset)` from a struct's start, then a cast | Reads a field at a byte offset | `MemoryLayout<T>.offset(of: \.field)` and a bounded buffer, or the struct's own typed field |

**Behavior is still preserved exactly.** Where the safe construct would
change behavior, the author stops and reports it instead of either keeping
the C or changing behavior silently, and the orchestrator decides or asks
the owner. String decoding is the usual case: `%s` and `-[NSString
stringWithFormat:]` decode in the system's default C string encoding,
`String(cString:)` and `String(decoding:as:)` repair bad UTF-8 with U+FFFD,
and `stringWithUTF8String:` and `String(bytes:encoding: .utf8)` give nil for
it. The number parsers are the other common case.

**A marker names what forces it.** Every unsafe construct that remains
keeps its marker (section 8). A `SWIFT-MIGRATION-SHIM` reason names the
unported Objective-C member and what it passes or expects
([objc-state.md §1](objc-state.md)); a `SWIFT-MIGRATION-UNSAFE(system)`
reason names the system API and why Swift has no equivalent, or the
app's own C function and the decision that keeps it in C; a
`SWIFT-MIGRATION-UNSAFE(hot)` reason names the measurement. “The
Objective-C did it this way”, or a restatement of what the line does, is
not a reason; neither is a reason that names another call this section
replaces (“strncmp takes the path by pointer”). The reviewer checks every
marker in a port against this, and one that nothing forces is a blocking
finding. The dossier, or on the trivial path the unit notes in the
hand-back, lists each unsafe construct that remains with what forces it.

**The lint.** `swift_lints.py` reports a call of a C library string,
memory or number-parsing function and a `%s` or `%S` in a literal format
string (`c-library-call`, [phase0.md §6](phase0.md)). Any of the three
markers on the line above exempts the call; whether its reason is real is
the reviewer's question. It reads a format literal with its interpolated
segments and the literals joined to it with `+`. Its known gaps: a format
held in a variable is not seen; an interpolation is read as if it were
absent, so a conversion split by one (`"%\(w)s"`) is reported, and rarely
a false one too (`"100%\(x)sure"`); a C function reached under another
name is not seen; and an argument labeled `format:` that is not a printf
format is reported anyway.

**Example**, from the port of `iTermSocketUnixDomainAddress`. It kept the
`sockaddr_un` in an immutable `NSData`, which the pointer that
`iTermSocket`, still in Objective-C, passes to `bind()` requires. It also
compared and printed the path through that storage:

```swift
// SWIFT-MIGRATION-SHIM: strncmp and the %s format take the path by pointer.
private var path: UnsafePointer<CChar> {
    // SWIFT-MIGRATION-SHIM: strncmp and the %s format take the path by pointer.
    storage.bytes.advanced(by: Self.pathOffset).assumingMemoryBound(to: CChar.self)
}

override var description: String {
    String(format: "%s", path)
}

override func isEqual(toSockAddr other: UnsafeMutablePointer<sockaddr>) -> Bool {
    // (the family check)
    // SWIFT-MIGRATION-SHIM: iTermSocketAddress, which is in Objective-C, declares the parameter as a pointer.
    let otherPath = UnsafeRawPointer(other).advanced(by: Self.pathOffset).assumingMemoryBound(to: CChar.self)
    return strncmp(otherPath, path, Self.pathCapacity) == 0
}
```

The marker on `path` names no boundary: `strncmp` and `%s` are what this
section replaces. Converted at the boundary, the class keeps the path as
bytes, and only the `NSData` behind `sockaddr` stays:

```swift
// The path's bytes, without the NUL byte that ends them in sun_path.
private let pathBytes: [UInt8]

override func isEqual(toSockAddr other: UnsafeMutablePointer<sockaddr>) -> Bool {
    // (the family check)
    // SWIFT-MIGRATION-SHIM: iTermSocketAddress, which is in Objective-C, declares the parameter as a pointer.
    let otherPath = UnsafeRawBufferPointer(start: UnsafeRawPointer(other).advanced(by: Self.pathOffset),
                                           count: Self.pathCapacity)
    // Nothing past the NUL byte that ends the other path is read.
    return otherPath.prefix { $0 != 0 }.elementsEqual(pathBytes)
}
```

`copy(with:)` then makes the copy from `pathBytes` instead of passing its
own storage back through the pointer initializer. `description` is the
case that stops: `String(decoding: pathBytes, as: UTF8.self)` would print a
path that is not ASCII differently from `%s`. `String(bytes: pathBytes,
encoding: String.defaultCStringEncoding)` matched `%s` in the check of the
table's rows, but only on one machine's settings, so the author reports it
and the orchestrator decides.

## 10. Lightweight generic classes

The owner, 2026-12-18: “When we port a class with lightweight generics to
swift that still has objective C callers, we lose type information ... Once
the objc callers are all in Swift, we'll need to go back and reinstate that
type info. But since it is just being deleted we're losing that info, which
in some cases might not be obvious.” A Swift class that Objective-C can see
cannot be generic ([interop.md](interop.md)), so a port of `@interface
iTermResult<T>` turns `iTermResult<NSNumber *> *` in every Objective-C user
into `iTermResult *`, and Swift users lose `iTermResult<NSNumber>` too.

The owner, 2026-12-31: “When you port a class like iTermDoublyLinkedList,
which used generics in ObjC, you currenty remove the generics. What about
creating a proper swift class and then layering an ObjC interface on top of
it?” Asked whether this is the rule for every port of a generic class,
with the erase-and-mark form kept only where instances cross the boundary
or the timing fails, he answered “Yes”, and “You should do it now for the
already-ported classes.” The rest of this section also applies the
orchestrator's readings of that answer (decisions.md, 2026-12-31):
crossing the boundary is judged per Swift site, the wrapper keeps the
class's superclass, elements are erased to `AnyObject` unless the core
needs `Hashable` or `Equatable`, an existing Swift generic that behaves
the same is reused, and a class whose logic calls methods subclasses
override, a generic subclass that reaches its superclass's state, or an
`NSProxy` subclass keeps its logic in the `@objc` class.

**A generic Swift core under a thin Objective-C wrapper.** The port of a
lightweight generic class writes two types:

- **The core**, a Swift generic type with the class's type parameters,
  which holds all of the logic, keeps its state in Swift types by
  section 4, and has no `@objc`. Before writing one, look for an existing
  Swift generic in the tree that behaves the same and reuse it,
  extending it where it lacks a member, provided its existing users keep
  their behavior. The tree already has `DoublyLinkedList<T>` and
  `DLLNode<T>` (`sources/DataStructuresAlgorithms/DoublyLinkedList.swift`),
  which `LRUDictionary` uses; today it lacks prepend, last and count, and
  does not check that a removed node is in the list. Otherwise choose a
  name that collides with no existing type. A type whose state is shared class instances, such as
  the nodes of a linked structure, is a `final class`, not a struct,
  because a copied struct would share its nodes with the original. A node
  is a class (only a class reference can be `weak`). Each link is strong
  or weak as the Objective-C had it; for a list that is usually strong to
  the next node and weak back.
- **The wrapper**, `@objc(OriginalName) class OriginalName`, a subclass of
  the Objective-C superclass the class had (usually `NSObject`), which
  holds one instance of the core, `private var impl: Core<AnyObject>`, and
  forwards every member its Objective-C users and the Swift sites that
  hold it use, with the same selectors. It holds no logic of its own. It
  may wrap what the core returns (a method that returns a new instance of
  the class returns a new wrapper around the core's result): that
  wrapping is forwarding, not logic. Where the Objective-C interface hands
  out helper objects (a list's entries), the wrapper has its own `@objc`
  helper class over the core's node, holding no logic either. The wrapper
  returns the same helper object for a node every time, and a helper's
  references to the list return the wrapper.
- **The erased argument.** A wrapper takes whatever Objective-C passes, so
  the author first reads what the Objective-C callers really pass, then
  chooses the erased argument and the core's storage by section 4, so
  that the core compares and hashes as the Objective-C did. Elements are
  `AnyObject`, since Objective-C can pass an `NSProxy` (the tree has
  `iTermWeakProxy` and `iTermWeakReference`); `NSObject` only where the
  core needs `Hashable` or `Equatable`. Keys are `NSObject`, which keeps
  `-isEqual:` and `-hash` for strings and numbers too, unless no caller
  can reach the difference that `AnyHashable` makes for a bridged string
  or number. Where a caller can reach a difference that only a Foundation
  collection keeps (section 4, for example a key whose `-hash` changes
  after insertion, or a mutable key that `NSMutableDictionary` copies),
  that is one of section 4's reasons: the core keeps that Foundation
  storage, with the comment naming the difference.

`LRUDictionary<Key, Value>` and its wrapper `iTermUntypedLRUDictionary`
(`sources/DataStructuresAlgorithms/LRUDictionary.swift`) have this shape:
the wrapper's every method is one call to `impl`. Its wrapper holds
`AnyHashable` keys, which is all right there because its one Objective-C
user keys it by `iTermAttributedStringProxy`, not a bridged class; a new
port with callers that pass strings or numbers would choose `NSObject`.
(Its core is a struct that holds a class, which the first item above
would now make a `final class`.)

**Where each Swift site holds what.** A Swift site whose instance stays in
Swift holds the core, with its real type arguments
(`DoublyLinkedList<iTermCacheEntry>`), chosen by section 4 as the erased
argument is. A Swift site whose instance is handed to Objective-C, or
received from it, holds the wrapper, with the marker below. Objective-C
users still see a class that is not generic, so they keep their type
arguments with the macro below. The behavior rules are unchanged: the
characterization tests through the Objective-C door keep passing against
the wrapper, and the core gets its own tests through its Swift interface.
Since the wrapper forwards every member to the same logic, this is a
translation ([README.md §4](README.md)); an `improve` commit that moves a
class ported earlier to this form follows the rules for one, its new tests
seen failing under a named mutation.

**Exceptions.** The erased form, one `@objc` class holding the logic with
no core, stays in these cases, the second and third being the
orchestrator's readings, each recorded with its reason in the commit
message:

- The wrapper's extra indirection or allocation fails the timing on a
  path that [hot-paths.md](hot-paths.md) or
  [performance.md](performance.md) requires a timing for.
- The class's own logic calls methods that a subclass overrides, so the
  logic must dispatch through the `@objc` class, or the class is an
  `NSProxy` subclass. The commit message names the overriding subclasses.
  Where only part of the logic is overridable, the rest may still go to a
  core if that is simpler; the author judges, and the reviewer checks.
- A generic subclass reaches its superclass's state or initializers
  (`iTermRenegablePromise<T>` reads `iTermPromise`'s protected instance
  variables and is made by the inherited class constructor). The class and
  its subclass keep the `@objc` form for now, unless the author can give
  the subclass a core of its own simply.

**A port never deletes a type argument.** Whichever form the class takes,
in the commit that ports it:

- **Every Objective-C use** of the class with type arguments is written with
  the macro `iTermSwiftErasedGeneric` (`sources/Logging/DebugLogging.h`,
  which a header using it imports): `iTermResult<NSNumber *> *result`
  becomes `iTermSwiftErasedGeneric(iTermResult, NSNumber *) *result`. The
  macro expands to the bare class, so nothing changes at compile or run
  time, and the arguments stay verbatim, with their commas, nested
  generics and nullability: `iTermCallback<id,
  iTermSwiftErasedGeneric(iTermResult, NSNumber *) *> *`,
  `iTermSwiftErasedGeneric(iTermBijection, NSNumber *, NSFont *) *`,
  `iTermSwiftErasedGeneric(iTermResult, iTermMultiServerMessage *)
  *_Nullable result` in a block's parameters. A use that had no type
  argument stays bare; no argument is guessed.
- **Every Swift use of the `@objc` class** (the wrapper, or the erased
  class of an exception) that had type arguments carries the marker, in
  the form `// SWIFT-MIGRATION-GENERIC: <class><<arguments>>`, at the end
  of its line: `let bijection = iTermBijection()  // SWIFT-MIGRATION-GENERIC:
  iTermBijection<NSNumber, NSString>`. A Swift use of the core writes its
  real type arguments in the type and needs no marker.
- **The `@objc` class** carries, at the top of its Swift declaration, the
  marker with its type parameters, a sentence saying what the erased
  members are typed as instead, and, verbatim from the deleted header, the
  generic `@interface` line and the declaration of every member that used
  a type parameter (`iTermResult.swift` is the example).
- **The `@objc` class is listed** in [stage-two.md](stage-two.md), “Erased
  generics”.
- A prose comment saying what a result holds is kept only where it says
  more than the type argument (“the number is the integer status”).

A Swift port of a user turns its macro uses into uses of the core with
those type arguments, or, where the user's instance crosses to or from
Objective-C, into uses of the wrapper with the marker. The lint below sees
a type argument dropped within one file only, so a reviewer checks that a
user's port carries each argument across.

**When the last Objective-C user is gone**, one `improve` commit finishes
the class. For a wrapper it only deletes the wrapper (and its helper
classes) and points the remaining users at the core, with the type
arguments their markers record. For a class kept erased under an
exception, the class takes its type parameters for the members its marker
block lists, and the arguments are restored at every Swift site from its
marker. Either way the markers, the stage-two entry and any `@objc` that
only Objective-C needed are removed.
Objective-C tests that only name the class do not count as users (they
are changed or removed with the class in that commit). When no listed
class has an Objective-C user and nothing uses the macro, the macro is
deleted from `DebugLogging.h`.

**The checks.** `tools/swift_migration/erased_generics.py`, which
`gate_lints.py` runs at every gate (README.md §5, step 4):

- `lint`: a class is erased when the change removes its generic
  `@interface Foo<...>` line from any `.h`, `.m` or `.mm` file (a deleted
  header, a header that stays, or a private class in an implementation
  file) and adds no such line back elsewhere, or when the change removes a
  use of the macro naming it. A staged hunk that removes a type argument
  of an erased class and adds a bare use of it (`Foo *` in Objective-C;
  `Foo` without a marker naming `Foo<...>` in Swift) fails the gate, and
  so does an erased class that the staged stage-two list does not name.
  It reads text, not types: a class message such as `[Foo make]` is not a
  use, and `//` and `/* */` comments are skipped.
- `due`: for each listed class, the Objective-C uses of it outside the
  tests (`ModernTests` and directories ending in `Tests`), in the index. A
  use is a line that names the class in code: a line that names it only in
  a comment, or only in a `@class` forward declaration, is not one, and
  neither is a comment that names the macro. A class with no use is
  printed as a notice, `due: make Foo generic
  again`, which fails nothing, at every gate and at the orchestrator's cold
  start ([orchestration.md §1](orchestration.md)), until the `improve`
  commit above is made; and when no class has a user and the macro has no
  use, `due: delete the iTermSwiftErasedGeneric macro`. For a wrapper the
  notice means that the wrapper is to be deleted and its users moved to
  the core, as above.
- `swift_lints.py` accepts the marker only in its documented form
  (`marker-format`).
