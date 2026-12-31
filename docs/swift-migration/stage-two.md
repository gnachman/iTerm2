# Stage two: improvement

Part of the Objective-C to Swift migration process. Read
[README.md](README.md) first.

Begins for a type only when no Objective-C refers to it. Every change is its
own commit with a test first.

- **Integer widening.** Introduce distinct types for the things that are
  currently bare `int`: an absolute line number, a row on screen, a column, a
  pixel offset. Change one field or one signature at a time. Because Swift has
  no implicit conversions, the compiler lists every place that mixes them,
  which is precisely what could not be done in C.
- **Arithmetic helper calls** (`it_add` and the others of
  [translation-rules.md §1](translation-rules.md)) are replaced with
  ordinary Swift: the plain operator where overflow is not plausible, by
  the classification in that section, an explicit check, or a wrapping
  operator. Calls written before that classification (2026-12-09) are the
  first candidates, since many guard counters and indexes that cannot
  overflow.
- **Bug fixes** from the ledger.
- **Swift-native types**: `URL`, `String`-based APIs, value-type collections
  in interfaces Objective-C saw and where stage one kept a Foundation
  collection for a reachable difference
  ([translation-rules.md §4](translation-rules.md)), `Codable` only for new
  formats.
- **Removing `@objc`**, adding `final` and `private`, converting classes to
  structs where identity is not needed.
- **Refactoring** the large classes into smaller ones, which is goal 2.
- **Concurrency annotations**, as a separate, deliberate project.

## Noted for stage two

Improvements someone asked for by name, kept here until their type is free
of Objective-C users. Remove an entry when its change lands.

- **`IntRange` becomes a native Swift range.** `IntRange`
  (`sources/DataStructuresAlgorithms/IntervalMap.swift`) is a class that
  stands for a half-open range of ints; replace it with `Range<Int32>` (or
  the width its users settle on) and delete the class. The owner,
  2026-11-30: “Make a note to come back later and replace the new IntRange
  class with a native swift range”. Waiting on: its Objective-C users
  (`PTYTab.m` builds ranges for `IntervalMap`), and `IntervalMap`'s own
  `@objc` interface. `IntervalMap` needs a subtraction that can split a
  range into two pieces, which a native range does not have, so the
  replacement needs its own.

### Erased generics

Classes that Objective-C declared as lightweight generics and that are now
Swift, which cannot give Objective-C a generic class
([translation-rules.md §10](translation-rules.md)). An entry is the
`@objc` class Objective-C sees. Where that class is a wrapper over a Swift
generic core (the usual form since 2026-12-31), the entry stands for the
wrapper: once no Objective-C outside the tests uses it, the wrapper is
deleted and its remaining users hold the core with the type arguments
their `SWIFT-MIGRATION-GENERIC` markers record. Where the class kept the
older erased form (translation-rules.md §10, “Exceptions”), it is made a
Swift generic again from its markers at that point.
`tools/swift_migration/erased_generics.py due`, which
`gate_lints.py` runs at every gate and the orchestrator runs at cold start
([orchestration.md §1](orchestration.md)), says when that is; the entry is
removed in the commit that does it. The owner, 2026-12-18: “We need to
remember to remove them once no legacy callers remain”. The tool reads the
class name from each line below that begins with a hyphen and a name in
backquotes.

- `iTermResult<T>` (`sources/Infrastructure/iTermResult.swift`). Once no
  Objective-C uses it, its users hold Swift's own `Result<T, NSError>`
  instead.
- `iTermWeakBox<T>` (`sources/Infrastructure/iTermWeakBox.swift`). Once no
  Objective-C uses it, its users hold the generic Swift `WeakBox<T>`
  (`sources/Infrastructure/WeakBox.swift`) instead.
- `iTermChangeTrackingDictionary<KeyType, ObjectType>`
  (`sources/DataStructuresAlgorithms/iTermChangeTrackingDictionary.swift`).
  Once no Objective-C uses it, its users hold the generic Swift
  `ChangeTrackingDictionary<Key, Value>` in the same file instead.
- `iTermBijection<Left, Right>`
  (`sources/DataStructuresAlgorithms/iTermBijection.swift`). Once no
  Objective-C uses it, its users hold the generic Swift
  `Bijection<Left, Right>`
  (`sources/DataStructuresAlgorithms/Bijection.swift`) instead.
- `iTermOrderedDictionary<KeyType, ObjectType>`
  (`sources/DataStructuresAlgorithms/iTermOrderedDictionary.swift`). Once no
  Objective-C uses it, its users hold the generic Swift
  `OrderedDictionary<Key, Value>` in the same file instead.
- `iTermUntypedLRUDictionary<KeyType, ValueType>`
  (`sources/DataStructuresAlgorithms/LRUDictionary.swift`). Once no
  Objective-C uses it, its users hold the generic Swift
  `LRUDictionary<Key, Value>` in the same file instead.
- `iTermDoublyLinkedList<T>`
  (`sources/DataStructuresAlgorithms/iTermDoublyLinkedList.swift`). Once
  no Objective-C uses it, its users hold the generic Swift
  `IntrusiveDoublyLinkedList<Node>` in the same file instead, with a node
  type that carries `T`.
- `iTermDoublyLinkedListEntry<T>`
  (`sources/DataStructuresAlgorithms/iTermDoublyLinkedList.swift`). It is
  the list's node class, not a wrapper: it is made generic over `T` from
  its markers, or replaced by a node class of the user's own.
