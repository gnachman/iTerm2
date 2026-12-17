# iTermPreferencesSearch (full path)

Files: sources/Settings/iTermPreferencesSearch.h (39 lines) and .m (408, 286 body lines), ARC,
iTerm2SharedARC; the header is in the bridging header (line 143). Classes, all NSObject subclasses:
iTermPreferencesSearchDocument (header, NSCopying), iTermPreferencesSearchEngine (header), and,
declared only in the .m, iTermPreferencesSearchKeyword, its subclass iTermPreferencesSearchIndexEntry,
and iTermPreferencesSearchCursor. The settings search of both windows: the classic Settings panel
(PreferencePanel) and the new Settings window (PagesSettingsSearch) index documents with it.
Read against the tree at 96ddb8256 on 2026-12-16. Evidence (qualify, census, strict survey and
probes, scratch patches, snapshot): lane-2 tmp/dossier-prefsearch/ (not committed).

## Qualify and census
- `qualify_unit.py --db-base 96ddb8256` for each class, from the main checkout: exit 16 for all five,
  only because the main checkout held an unrelated staged port (iTermSessionPreviewPanel and the
  bridging header), which makes the database call the unit's .m stale; nothing of this unit changed
  since the stamp. Run from the lane with the main database it is worse (no AST: the lane's paths
  differ), so the main checkout's rows are the answer. Path full for the Document (light FAIL 2: 21
  files outside the unit; FAIL 3e, below); the other four print light with no FAIL, but share the
  files, so the unit is the file. Not trivial: T1 (286 body lines), T2 (ivars of all five, and the
  local static `nextDocId`), T6 (`NSZone *` and three `BOOL *stop` block parameters).
- MANUALs settled by reading the .m in full: 3c, 4b to 4f, 5a, 5b and 7 are "none" in the tool's
  evidence and the file agrees (no NSCoding, +load, +initialize, -dealloc, atomic property,
  associated object, swizzle, lock, queue, thread API, timer, user default, file or archive).
  4g: no ivar is reached from outside (all are in `@implementation` blocks). 3d: no reflective
  site in the unit, no registry entry naming it (reflective-sites.md has no row for it).
- 3e: the only key-value site is ModernTests/SettingsLegacyPageTests.swift:287,
  `.map(\.displayName)`, a Swift key path used as a function, compiled to a direct property read,
  not key-value coding; it keeps working against a Swift `displayName`. The 529 other "mentions"
  are other classes' `displayName`. A search of sources/ and ModernTests/ for `valueForKey`,
  `valueForKeyPath`, `setValue:forKey:`, sort descriptors, predicates, `#keyPath` and observers
  naming any property of the five classes found nothing, and no xib binds to them (3a: none).
- First Responder actions: none. All five classes are NSObject subclasses with no IBAction
  and no action method, and no xib or menu names them.
- 3f and the census (`entry_points.py file sources/Settings/iTermPreferencesSearch.m`, exit 3,
  INCOMPLETE only for the main checkout's staged unit): kvc, byname, registry, ib and scripting are
  0 for every method. selref hits are on shared selectors only (`compare:` 53, `description` 2,
  `identifier` 1: other classes). No caller found for -dump (debug), Document -compare:,
  -setDocuments:, Keyword -setKeyword:; the port keeps them (hidden-callers.md section 1).

## API and users
- Document: readonly `keywordPhrases`, `displayName`, `identifier` (strong NSString, not copy, but
  the initializer copies), `allKeywords` (computed), `docid` (NSNumber); readwrite strong
  `ownerIdentifier`, `queryIndependentScore` (double); readonly `profileTypes` (ProfileType, an
  NS_OPTIONS from ProfileModel.h). +documentWithDisplayName:identifier:keywordPhrases:profileTypes:
  (calls the .m's -initWithDisplayName:... on the class by name, not `self`); `-init`
  NS_UNAVAILABLE. In the .m: -description, -indexablePhrases, -allStems, -isEqual: and -hash by
  docid, -compare: by docid, -copyWithZone: returning self, -containsPhrases:, -containsPhrase:.
- Engine: -init, -addDocumentToIndex:, -documentsMatchingQuery:allowedProfileTypes:,
  -documentWithKey: (nullable); private -dump, -addToken:inDocument:toIndex:,
  -documentsWithLiteralPhrases:fromDocIDs:, -cursorsForQueryTokens:searchIndex:prefixMatch:,
  -intersectCursorDocIDs:, -documentsSortedByDisplayNameWithDocIDs:, -commonDocIDsAmongCursors:,
  -cursorIsLive:inSearchIndex:prefixMatch:, -firstIndexForKeyword:inSearchIndex:.
- Keyword: `keyword` (copy, readwrite), -initWithKeyword: (designated), -compare:. IndexEntry:
  `documents` (strong NSArray, readwrite, but backed by the declared `NSMutableArray *_documents`),
  `docids` (readonly, the live NSMutableSet), -initWithKeyword:document:, -addDocument:; marks
  -initWithKeyword: and -init NS_UNAVAILABLE. Cursor: `keyword`, `index` (NSInteger, NSNotFound
  for an empty token), `docIDs`, -initWithToken:index:, -initWithCursors: (calls
  -initWithToken:index: on self, then replaces `_docIDs`), -advance, -unionDocIDs:.
- Objective-C users: PreferencePanel.m (static `gSearchEngine` at 526, built at 1475 from every
  searchable view controller's documents; -documentWithKey: at 821; queries at 1500 and 1518;
  `ownerIdentifier` at 1610), iTermPreferencesBaseViewController.m:529 and
  iTermAdvancedSettingsViewController.m:862 (make documents and set `ownerIdentifier`;
  advanced also `queryIndependentScore = -1`), ProfilePreferencesViewController.m:946
  (`profileTypes`), iTermShortcutsViewController.m:42 (`identifier`),
  iTermPreferencesSearchEngineResultsWindowController.{h,m} (shows `displayName`), and types only
  in iTermProfilePreferencesBaseViewController.m:342, PreferencePanel.h, PreferenceInfo.h,
  ProfilePreferencesViewController.h, iTermSearchableViewController.h.
- Swift users: SettingsSearch.swift (PagesSettingsSearch: `iTermPreferencesSearchEngine()`,
  `addDocument(toIndex:)`, `documents(matchingQuery:allowedProfileTypes:)`, `docid` as a key of
  `[NSNumber: SettingsSearchEntry]`, `displayName`, `identifier`), SettingsSearchIndex.swift,
  ProfilesGeneralPage.swift:45 and SettingsHostedEditor.swift:237 (make documents with
  `iTermPreferencesSearchDocument(displayName:identifier:keywordPhrases:profileTypes:)`, the class
  factory as Swift imports it; the editor sets `queryIndependentScore = -1`), SettingsPath.swift:191
  (`allSearchDocuments().first { $0.identifier == key }?.displayName`). Tests: PreferencesSearchTests
  (7 tests of tokens, prefixes and -documentWithKey:), SettingsSearchIndexTests (`allKeywords`,
  `keywordPhrases`, `ownerIdentifier`), SettingsSearchTests, SettingsSnapshotTests,
  SettingsLegacyPageTests.
- Headers that import the unit's header: iTermSearchableViewController.h (a protocol in the bridging
  header at 144, imported by iTermPreferencesBaseViewController.h and
  iTermAdvancedSettingsViewController.h) and iTermPreferencesSearchEngineResultsWindowController.h.
  Both pass ProfileModel.h along to their importers.

## Threads (concurrency.md section 10)
No lock, queue, thread API, timer, block that escapes, or observer. Process-wide state: the local
static `nextDocId` in the Document initializer, read and incremented without synchronization.
Every caller is on the main thread, known from the call sites: the classic panel's view controllers
make documents while defining their controls and PreferencePanel builds and queries `gSearchEngine`
from window and search-field code (AppKit); the new window makes and queries its index from
PagesSettingsSearch.results(for:), called only by SettingsWindowController.updateSearch (the search
field) and its tests, and its index is dropped by a notification observed on `.main`; the pages'
`additionalSearchDocuments` run from the same index build. Tests call from the main thread. No
caller dispatches. Table: every method of the five classes runs on the main thread (call sites;
nothing asserts it). Engine and cursor state is per instance; the index is built and read by one
owner. A beta main-thread assertion is justified only in the Document initializer, whose body
depends on the unsynchronized process-wide `nextDocId` (concurrency.md section 9: the body's own
requirement); the engine's methods touch only their own state and get none.

## Ownership
Engine holds `_keywordIndex` and `_stemIndex` (NSMutableArray of IndexEntry) and `_docs`
(NSMutableDictionary from docid to Document). IndexEntry holds its documents and docids strongly.
Cursor holds its Keyword and its docid set. Documents hold their strings and arrays. Held by:
PreferencePanel's static `gSearchEngine` (replaced when another panel builds; `gSearchEnginePanel`
is weak), PagesSettingsSearch's `cachedIndex`, view controllers' `_docs` arrays, the results
window controller's `documents`, SettingsSearchEntry structs. Blocks are all passed to
non-escaping helpers (map, filter, classify, sort, binary search) and capture `self` only for
`_docs`. No delegate, back pointer, cycle, timer or observer.

## Subclasses and categories
None outside the unit, in Objective-C or Swift: a search of the repository (docs left out) for a
superclass clause naming any of the five classes, an `@interface Name (` category or a Swift
`extension Name` found nothing beyond the unit's own IndexEntry, which subclasses Keyword; qualify
T8 also reports no Objective-C subclass outside the unit.

## Stored state
None: no NSCoding, user default, profile key, arrangement or file. Documents and the index live in
memory and are rebuilt per window. `docid` values are process-local.

## Behavior a port must keep
- Ordering by Foundation's collections. Results are deduplicated by identifier in
  -intersectCursorDocIDs:, which groups `docids.allObjects` (an NSSet's order) and keeps each
  group's first docid; ties in -documentsSortedByDisplayNameWithDocIDs: (equal score, and
  `localizedCaseInsensitiveCompare:` equal) keep that input order; -documentWithKey: returns the
  first match in `_docs`'s (NSMutableDictionary's) order. Several documents do share an identifier:
  every advanced setting's document is "Advanced Preferences" in both windows. NSSet and NSDictionary order is the same on
  every launch (measured: an NSSet of 5, 3, 9, 1, 7, 2 lists 7,3,9,5,1,2); Swift's Set and
  Dictionary are seeded per process (traps.md, "A bridged Swift dictionary does not keep
  NSDictionary's key order"). The port keeps NSMutableSet, NSSet, NSMutableDictionary and
  NSArray's `sortedArray(comparator:)` for these, never bridging them to Swift collections.
- String comparison stays Foundation's, on the strings the NSString categories return. The index
  is sorted by `-[NSString compare:]` (canonical, traps.md "-[NSString compare:] is not Swift's
  ..."), entries are merged by `isEqualToString:` (literal), and cursors match by `hasPrefix:`.
  Tokens are lowercased and diacritic-folded (`it_normalized`), but folding leaves canonically
  equivalent forms apart (measured: "が" U+304C folds to 1 unit, "か"+U+3099 to 2; Hangul syllable
  U+D55C against its three jamo): `compare:` calls them equal while `isEqualToString:` does not,
  so the index can hold two compare-equal entries. Probes (tmp/dossier-prefsearch/probe): Swift
  `==` and `String.hasPrefix` treat the two "が" forms as equal and prefixes of each other, which
  the Objective-C does not; and `NSString.hasPrefix(_:)` called with a Swift-native String
  argument behaved like Swift (true for the two "が" forms, false for jamo "한" with prefix "ᄒ"),
  while the same call with CFString arguments gave the Objective-C's answers (false, true). So the
  port keeps keywords and tokens as the NSString objects Foundation returns (NSArray elements, not
  `[String]`) and calls `compare(_:)`, `isEqual(to:)` and `hasPrefix(_:)` on NSString with
  NSString arguments, each with a comment naming the difference. Proposed traps.md entry, to be
  added with the port (a dossier commit may change only units/): "`NSString.hasPrefix` follows
  Swift's rules when its argument is a Swift-native string".
- Binary search: -addToken: and -firstIndexForKeyword: use `indexOfObject:inSortedRange:options:
  usingComparator:` (insertion index, last-equal in the first) with the Keyword's `compare:`;
  `NSMutableArray.index(of:inSortedRange:options:usingComparator:)` is the same call in Swift.
  -firstIndexForKeyword: steps back one when the entry before the insertion point is literally
  equal; -cursorIsLive: stops at NSNotFound, at the end, and at the first entry without the prefix.
- Query: trimmed of whitespace and newlines; literal phrases in straight double quotes also
  restrict results to documents with the phrase's normalized tokens contiguous in one indexable
  phrase (the display name or a keyword phrase); every word of the query, quoted or not, must be
  a prefix of some keyword or its stem a prefix of some stem (keyword and stem cursors are zipped
  and unioned per word, then intersected across words); a filter by `profileTypes & allowed`
  unless allowed is ProfileTypeAll; then score descending, then display name. A query with no word
  tokens ("", spaces only, "?", "-") gives no results, but by way of a nil: with no cursors
  -commonDocIDsAmongCursors: returns nil (.m 367), and -intersectCursorDocIDs: then sends
  `[NSSet setWithArray:nil]` (.m 349), whose parameter is _Nonnull (NSSet.h:272); in release builds
  it returns an empty set, so the method returns an empty set, but the nullability sanitizer reports
  it. Users reach it: clearing the classic panel's search field (PreferencePanel.m 1455-1462 and
  1516-1519) and punctuation-only queries in both windows (SettingsWindowController.swift:1059).
  No Objective-C guard is added (decisions.md, as for iTermSwiftyString); the port's Swift returns
  an empty set without the nil, and the no-word tests land with the port.
- -addDocumentToIndex: skips a document whose `profileTypes` is exactly ProfileTypeBrowser when
  `+[iTermBrowserGateway browserAllowedCheckingIfNot:NO]` is false (the advanced setting
  browserProfiles is on by default; the answer then depends on the browser plugin being installed).
  Each distinct keyword and stem is indexed once per document (NSSet), documents are appended to an
  entry in indexing order.
- Document: `docid` from a process-wide counter starting at 0, `@(NSUInteger)` (objCType `q`);
  equality and hash by docid only (two documents with the same text differ); `copy` returns self;
  -description is `<iTermPreferencesSearchDocument: 0x... docid=N identifier=I displayName=D>`
  with the receiver's class (SettingsSearch.swift prints it in an it_fatalError); the
  initializer copies the three objects; `allKeywords` is the normalized tokens of each keyword
  phrase, then of the display name, with duplicates and in that order.
- Initializers: Swift callers use the factory as `iTermPreferencesSearchDocument(displayName:...)`;
  the port gives that spelling an `@objc(initWithDisplayName:identifier:keywordPhrases:profileTypes:)`
  designated init (the .m's selector) and keeps the class method `documentWithDisplayName:...` for
  Objective-C. `-init` of Document, Keyword, IndexEntry and Cursor becomes a trapping stub
  (traps.md, NS_UNAVAILABLE), and IndexEntry gains a trapping `-initWithKeyword:`; no caller (census).
  Cursor's -initWithCursors: becomes a convenience init delegating to the `@objc` designated
  -initWithToken:index: (traps.md, convenience initializers), then unions each cursor's docids.
- Everything not in the header stays out of iTerm2SharedARC-Swift.h: Keyword, IndexEntry and
  Cursor as `@objc(Name) private` (or fileprivate) classes and the engine's and document's private
  methods `@objc private`. Their selectors (`keyword`, `index`, `documents`, `addDocument:`,
  `initWithKeyword:`, `compare:`, `advance`) are declared elsewhere with other types, and a public
  Swift declaration would reach every file that imports the generated header (traps.md, "Bridging
  a header can break `id` sends").
- Headers at the port: iTermSearchableViewController.h and the results window controller's header
  forward-declare `@class iTermPreferencesSearchDocument;` and keep `#import "ProfileModel.h"` so
  their importers lose nothing; iTermShortcutsViewController.m and
  iTermPreferencesSearchEngineResultsWindowController.m gain `#import "iTerm2SharedARC-Swift.h"`
  (the others have it); PreferencePanel.m drops its import; the bridging header loses line 143.
  Swift reads documents through `@class` declarations in bridged headers (`allSearchDocuments`,
  `searchableViewControllerDocuments`, `selectedDocument`); the port build confirms the importer
  resolves them to the Swift class.

## Nil, nullability, and the header's claims (nullability.md sections 4 and 5)
NS_ASSUME_NONNULL covers the header. Every object position:
- `keywordPhrases`, `displayName`, `identifier` (getters): nonnull. O3: the only write is the
  designated initializer's `[param copy]`; the factory's parameters are nonnull claims that every
  Objective-C caller meets (literals, an NSMutableArray, NSLocalizedString, a key or a UUID string)
  and that the nullability sanitizer checks at each Objective-C send; Swift callers pass non-optional
  values. After the port a nil from Objective-C bridges to "" or [] (probe: an `@objc` String
  parameter given nil sees "", an `[String]` one sees []), so the getters cannot return nil.
- Factory parameters: `displayName` nonnull, I2 (nil raises in `arrayByAddingObject:`, probed,
  when the document is indexed or `allKeywords`, `containsPhrase:` or `description` runs).
  `identifier` and `keywordPhrases` stay nonnull although I1 (nil is stored; `?: @[]` and
  `classifyWithBlock:`, which drops nil keys, tolerate it): no caller passes nil and no claim
  is needed. Return: nonnull, O5 (alloc and an initializer with no `return nil` over -[NSObject
  init]).
- `allKeywords`: nonnull, O1 (`flattenedArray`, unannotated, returns a local from
  `+[NSMutableArray array]` on its only path; the receiver comes from nonnull SDK and annotated
  calls).
- `docid`: nonnull, O3 (one write, a boxed expression).
- `ownerIdentifier`: getter nullable, O-default: O3 fails, since no document the new Settings window,
  its pages or the tests make ever has it set; setter nullable, I1 (stored only). Planned annotate.
- Engine: -addDocumentToIndex: `document` nonnull, I2 (`_docs[nil] = nil` raises "key cannot be nil",
  probed). -documentsMatchingQuery: `query` stays nonnull although I1 (nil gives an empty array, as
  "" does); return nonnull, O1 (`sortedArrayUsingComparator:` on a never-nil receiver: the set comes
  from `+[NSSet setWithArray:]` or `filteredSetUsingBlock:`, which returns a local NSMutableSet).
  -documentWithKey: return nullable (already); `key` stays nonnull although I1 (nil matches nothing).
- Counter-evidence searched: no Swift or Objective-C caller tests any of these for nil, apart from
  the .m's own `_keywordPhrases ?: @[]`, which is defensive code for a case the claim excludes.
- Swift ripple of the annotate: SettingsSearchIndexTests.swift:206 interpolates
  `document.ownerIdentifier`; it becomes `\(document.ownerIdentifier ?? "")`, which prints what the
  nil-bridged String printed before. No other Swift reads or writes it.
- Port signatures (section 6): `displayName` is I2 with Objective-C callers, so the Swift init takes
  `String?` and stops with `it_fatalError` on nil; this moves the failure from indexing time to
  construction time for a nil no caller passes, which the port message states. The other String
  and Array parameters keep non-optional Swift types, given the bridging above. Class-typed
  parameters that Objective-C still reaches after the port, each checked: -addDocumentToIndex:
  `document` is I2 with an Objective-C caller (PreferencePanel.m:1485), so the Swift takes
  `iTermPreferencesSearchDocument?` and stops with `it_fatalError` on nil (the Objective-C raises
  at `_docs[nil]` having indexed nothing, so no state changes first in either). Document -compare:
  (`id`, reached only by selector) raises for nil or a non-document; the Swift takes `Any?` and
  stops with `it_fatalError` when it is not a document. -isEqual: keeps the SDK's `Any?` and returns
  false. The `ownerIdentifier` setter is a String (nullable after the annotate). Every other
  class-typed parameter (Keyword -compare:, the IndexEntry and Cursor initializers, -addDocument:,
  -unionDocIDs:, the engine's private methods) belongs to a private class or method whose only
  callers after the port are the unit's own Swift, so it is non-optional.
- Tests under the sanitizer: no planned test passes nil to a nonnull position (Swift cannot). The
  tests that read `ownerIdentifier` as nil and set it to nil go in the annotate commit, after the
  claim is nullable; `isEqual(nil)` (an SDK nullable parameter) goes in the test commit.
- Dependencies (on-demand list): NSArray+iTerm.h has no NS_ASSUME_NONNULL (`flattenedArray`,
  `classifyWithBlock:`, `zip:`, `it_containsSubarray:`, `anyWithBlock:`, `allWithBlock:`); a port
  that calls them from Swift sees implicitly unwrapped results, so it annotates the members it
  calls first or writes them in Swift with the same semantics (`it_containsSubarray:` compares with
  `isEqual:`, literal for NSString). NSStringITerm.h (`it_normalizedTokens`, `it_stem`,
  `queryBySplittingLiteralPhrases`), NSArray+CommonAdditions.h, NSSet+iTerm.h, NSObject+iTerm.h
  (`castFrom:`) and iTermTuple.h (`firstObject` nullable) are annotated; iTermBrowserGateway is Swift.

## Messaging nil
- -commonDocIDsAmongCursors: with no cursors: `[nil mutableCopy]` gives nil, and
  -intersectCursorDocIDs: passes the nil on to `+[NSSet setWithArray:]`, a nonnull SDK parameter
  (a nullability report; the result is an empty set). Reached by any query with no word tokens
  (Query, above); the port returns an empty set without the nil.
- -intersectCursorDocIDs:: a nil identifier makes `classifyWithBlock:` drop the document.
- Keyword -compare: sends `keyword` to `id`; a nil other keyword gives `[s compare:nil]`, which is
  NSOrderedDescending (probed); never reached (both sides are always keywords).
- Document -compare: with nil or a non-document raises (`-[NSNumber compare:]: nil argument`,
  probed); it has no caller.
- -documentWithKey: `[identifier isEqual:nil]` is NO.

## Strict set, integers, arithmetic, unsafe
- `warning_survey.py run --mode strict` (main checkout's copy, `--out` in the lane) on both
  architectures: 20 hits, the same on arm64 and x86_64; baseline 0 on both (the x86_64 baseline
  run was added in round 2). 8 `-Wsign-conversion`
  (NSInteger and NSUInteger between `indexOfObject:` results, subscripts and `insertObject:atIndex:`,
  lines 256 to 401), 3 `-Wobjc-messaging-id` and 2 `-Wstrict-selector-match` (`compare:` and
  `keyword` sent to `id`, 119, 260, 398), 3 `-Wshadow` (263 `entry`, 296 `tuple`, 349 `docids`),
  2 `-Wnullable-to-nonnull-conversion` (297, a tuple's nullable objects in an array literal),
  1 `-Wfloat-equal` (359, exact comparison of scores, intended), 1 `-Wsign-compare` (381).
- Probe of the planned commits (scratch copies through a VFS overlay on the survey's own command,
  tmp/dossier-prefsearch/scratch): the annotated header alone leaves the unit's 20 and adds none
  to iTermPreferencesBaseViewController.m, iTermAdvancedSettingsViewController.m,
  ProfilePreferencesViewController.m or the results window controller; it adds one to
  PreferencePanel.m:1610 (`-Wnullable-to-nonnull-conversion`, the nullable `ownerIdentifier`
  passed to `viewControllerForDocumentOwnerIdentifier:`), a file that does not opt in. That send
  only sees documents the classic panel made, all of which have an owner; the port would show the
  same hit, so it is a fact the claim reveals, not one the annotate makes. The explicit patch
  (scratch/explicit.diff: casts, three renames, typed receivers, a nonnull cast on the tuple's
  objects, and a pragma with a comment around the score comparison) leaves 0 hits in the unit on
  both architectures and 0 baseline warnings on arm64 (the scratch probe ran no x86_64 baseline).
- Integers: indices are below the array's count; NSNotFound is tested before any use as an
  index; `i - 1` and `index - 1` are guarded by `> 0`; `nextDocId++` and `_index++` cannot
  overflow with real inputs. No arithmetic helper or wrapping operator: no arithmetic table.
- Unsafe: nothing remains. `BOOL *stop` parameters vanish with `for ... in`; `copyWithZone:`
  becomes `copy(with zone: NSZone?)`, the protocol's own signature; -description prints the
  address with `%p` of `self` through `String(format:)`, no pointer.

## Hot path (hot-paths.md): not hot
Settings search only: nothing under sources/VT100, VT100Screen, LineBuffer, MetalRenderer,
Drawing, CharacterSets, ScreenChar or PTYTextView* uses it (qualify 6 PASS, and a search). Work
runs per keystroke in a search field (a few binary searches and set operations over one index) and
once per window to build the index (every document's tokens, one document per control and per
advanced setting), never
per frame, line, cell or token of terminal output. No timing owed; the port keeps NSArray's
binary search over the stored NSMutableArray, so nothing is copied per query.

## Assumptions that would make good assertions
- kwCursors and stemCursors have equal counts (both map the same tokens; `it_stem` is never nil).
- Every docid in an index entry has a document in `_docs` (both are written by
  -addDocumentToIndex:), so the lookups in the filter, the classifier and the sort never miss.
- -initWithCursors: gets a non-empty array (always two cursors).
- The main-thread beta assertion in the Document initializer (Threads, above).

## Bugs
None filed. The Cursor comment says an NSNotFound cursor "can be ignored", but an empty token's
cursor has no docids and would empty the intersection; no input is known that makes a word fold to
an empty token, so no user is known to reach it. IndexEntry's `documents` setter would store an immutable array in a mutable ivar
(a later -addDocument: would raise); nothing calls it. A query typed in decomposed form ("か" plus
the combining mark) does not find the precomposed keyword; that is the behavior a port keeps.

## Planned commits, in order
1. dossier (this).
2. test: extend ModernTests/PreferencesSearchTests.swift through the `@objc` interface: the
   factory's fields (a copy test through the Swift interface would pin nothing, since Swift copies
   when it bridges the arguments, so none is planned);
   distinct increasing docids; equality and hash by docid, `isEqual(nil)`, another class; `copy()`
   is the same object; Document -compare: through `(docs as NSArray).sortedArray(using:)` with
   `NSSelectorFromString("compare:")` (the selector is in no header, and `Selector("compare:")`
   warns, which the build treats as an error); -description's format; `allKeywords` order, folding
   ("Éditer" to "editer") and duplicates; `queryIndependentScore` default and set; stems (a query
   whose stem but not its word prefixes a keyword); literal phrases (contiguous, order, quotes);
   profile-type filtering (ProfileTypeAll, a type, none matching); the browser-only skip, expected
   from `iTermBrowserGateway.browserAllowed(checkIfNo: false)`; results ordered by score then
   display name, case-insensitively; one result for several
   documents with one identifier, and the same one the engine's own operations pick on a reference
   set the test builds from the same docids (union into an empty NSMutableSet, `mutableCopy`,
   `intersect(_:)`, `allObjects`, first of each identifier's group), never a hard-coded document,
   because docids come from a process-wide counter and NSSet order depends on what ran earlier
   (the same for -documentWithKey: with an NSMutableDictionary filled in the same order); this test
   is run alone and under `-parallel` to show it is not flaky; -documentWithKey: with duplicates; the "が" pair and the Hangul
   syllable against its jamo, as the Objective-C answers them. Not pinned: Document -compare: with
   nil (raises), nil parameters (Swift cannot pass them), and queries with no word tokens ("",
   spaces, "?", "-"), which send nil to `+[NSSet setWithArray:]` and fail `-nullability`: their
   tests land with the port. Every test query has at least one word. No other planned test sends
   nil into an SDK nonnull parameter: `isEqual(nil)` is a nullable SDK parameter, and the rest pass
   values built in Swift.
3. annotate: `ownerIdentifier` nullable (getter O-default, setter I1), the
   SettingsSearchIndexTests.swift:206 ripple, and the tests that it starts nil and can be set back
   to nil. Interface snapshot: that one property changes.
4. explicit: the 20 hits by the probed patch, adding `#import "iTermStrictWarnings.h"` as the
   .m's last import (warnings.md step 4, as 4b6245245 did; the probe ran the strict set over the
   whole file, so the import adds no hit of the unit's own code); or skipped, as for
   iTermParsedExpression, since the port deletes the file next (the orchestrator's choice; the
   patch is in the evidence). If skipped, 9 of the hits are integer conversions (8
   `-Wsign-conversion`, 1 `-Wsign-compare`: the `indexOfObject:` results at 256 and 394, the
   subscripts and `insertObject:atIndex:` at 262, 263, 267, 337, 384 and 401, and `index == count`
   at 381), so the port's review checks each of them against this list.
5. port: sources/Settings/iTermPreferencesSearch.swift with the five classes, `@objc(Name)` each,
   the header's members public with the same selectors and Swift spellings
   (`addDocument(toIndex:)`, `documents(matchingQuery:allowedProfileTypes:)`, `document(withKey:)`),
   the rest private as above; deletes the .h and .m; the header and import changes above; the
   project file through pbxproj_swap.py; the traps.md entry above.
No arc, undynamic or decxx commit: ARC already, no dynamic dispatch, no C++.

## Verification
The engine and documents are reached from the test host, as are both windows' indexes
(SettingsSearchTests drives PagesSettingsSearch; SettingsSearchIndexTests reads the classic
panel's documents). The classic panel's results window and reveal flow change only by an import.
No temporary change to the app or QA is planned.

## Snapshot
Taken from the unchanged Objective-C before the test commit (`runtime_snapshot.sh`, 131 lines, Development ASan
build; lane-4 tmp/prefsearch-tests/snapshot-before.txt, not committed). Expected after the port, for the comparison:
`-init` trapping stubs on Document, Keyword, IndexEntry and Cursor, a trapping `-initWithKeyword:` on IndexEntry,
Swift ivar names, and possibly `C` (copy) on Swift String and Array properties, which are strong today
(`displayName`, `identifier`, `keywordPhrases`, `ownerIdentifier`).

## Tests (test commit)
16 tests added to PreferencesSearchTests.swift, as planned above. The duplicate-identifier tests build their
expectation with the engine's own set and dictionary operations (sending `-unionSet:`, since Swift's `union(_:)`
bridges to a Swift Set) at 64 docid offsets; the choice varies with the offset. Mutations of the .m, each test seen
failing under one: M01 `firstObject` to `lastObject` in -intersectCursorDocIDs:; M02 -documentWithKey: walks the keys
in reverse; M03 each word's stem cursor left out of its union; M04 phrase check always true; M05 profile filter always true;
M06 browser check inverted; M07 score ascending; M08 `compare:` for the name; M09 anchored (canonical) prefix test;
M10 literal `compare:` in Keyword; M11 default score 0.5; M12 docids step by 2; M13 equality by identifier; M14 hash
plus 1; M15 copy makes a new document; M16 Document -compare: by name; M17 description says `id=`; M18 display name's
words first. Run in six groups, each mutation aimed at different tests (M10 aims at the Hangul test; M09 fails it too): B1 (M01 M09 M11 M17), B2 (M02 M10 M12 M18), B3 (M03 M13 M07),
B4 (M04 M14 M08), B5 (M05 M15 M16), B6 (M06). Script and logs: lane-4 tmp/prefsearch-tests/.
