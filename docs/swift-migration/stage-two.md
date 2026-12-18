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
- **Swift-native types**: `URL`, `String`-based APIs, value-type collections,
  `Codable` only for new formats.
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
