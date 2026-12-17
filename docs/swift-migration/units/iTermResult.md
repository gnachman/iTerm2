# iTermResult (full path)

Files: sources/Infrastructure/iTermResult.h (19 lines) and .m (50), ARC, iTerm2SharedARC only; checked 2026-12-17 at
e86a6bedc. One NSObject subclass with an Objective-C lightweight generic parameter `T`: an immutable holder of either
an object or an NSError, made by `+withObject:` or `+withError:`, read only through `-handleObject:error:`, which
calls one of two blocks. Header: assume-nonnull, no properties, `-init` not hidden; the private `-initWithObject:
error:` and the `-description` override are in the .m. Evidence: tmp/res/ in lane-2.

## Qualify and census
- Orchestrator's run: `Path: full (not trivial: T2)`; FAIL 2, 3d; MANUAL 3f, 5c. The database is behind (refresh.sh
  --status exit 4, 82 files since 96ddb8256; neither unit file changed since), so the census is by whole-tree
  `git grep -w iTermResult` and reading. T2: ivars `_object` and `_error`. Real.
- 2, settled (FAIL stands): eleven Objective-C files, all but one in sources/Tasks: iTermFileDescriptorMultiClient.m
  (import 22; 20 constructor sends, 7 handler sends) and .h 76; iTermFileDescriptorMultiClientChild.h 11 (import),
  40, 41 and .m 14, 133 to 145; iTermFileDescriptorMultiClientPendingLaunch.h 15 (typedef) and .m 36;
  iTermMultiServerConnection.h 51, 55 and .m 76 to 447; iTermMultiServerJobManager.m 178 to 565;
  iTermOrphanServerAdopter.m 203, 204; PTYSession/PTYSession+ARC.m 27, an import nothing in that file uses.
- No Swift user: no `.swift` file, test or xib names the class, and no header that names it is in a bridging
  header, so Swift cannot see the class today.
- 3d, settled: `.m:36` is `NSStringFromClass(self.class)` in `-description` (rows 5, 6), reached only through `%@`
  in three DLog lines (MultiServerConnection.m 262, JobManager.m 179, 565); nothing parses it. No registry,
  `NSClassFromString`, selector string or archive names the class; reflective-sites.md lists iTermResult.m only in
  its whole-tree `NSStringFromClass` count (line 1624), this site. `@objc(iTermResult)` keeps the runtime name.
- 3f, settled: `-handleObject:error:` is sent at 12 sites, all on a static `iTermResult *`; the constructors only
  by name on the class. No `performSelector`, KVC, `respondsToSelector:`, `alloc`, `new` or `-initWithObject:error:`
  outside the .m. 5c, settled by reading: see Threads.
- Users write `iTermResult<NSNumber *> *` and the like (with `iTermClientServerProtocolMessageBox`,
  `iTermMultiServerMessage`, `iTermMultiServerConnection`, `iTermFileDescriptorMultiClientChild`), mostly nested in
  `iTermCallback<id, iTermResult<...> *> *`; MultiServerConnection.m 221, 258 write bare `iTermResult *`. Handler
  blocks declare the specific class (`^(NSNumber * _Nonnull statusNumber)`). The argument is compile-time only; dropping it loses the `invokeWithObject:` and handler-block type checks, so the port's reviewer checks by reading that each of the 12 handler blocks names the class its producer stores.

## Behavior rows (each is a test below unless marked)
1. `+withObject:` returns a new instance holding the object itself (no copy); 2. `+withError:` likewise the error.
3. `-handleObject:error:` on an object result calls the object block once with the stored pointer and never the
   error block; on an error result the reverse. Synchronous, before it returns.
4. The block for the arm not taken may be nil and is never called (Objective-C test only). A nil block for the arm
   taken crashes (a nil block called); no caller does it; not tested.
5, 6. `-description`: `<iTermResult: %p object=%@>` or `<iTermResult: %p error=%@>`, `%p` the address, `%@` the value.
7. The arm is chosen by whether the object is nil; only the private initializer could make both. Not tested.
8. `+withObject:nil` and `+withError:nil` fail the C `assert`; NDEBUG is defined in no configuration of the project
   file or any xcconfig, so the assert is in every build. Not tested (a crash).
9. NSObject's `-init` (no caller) gives an empty result whose handler passes nil to the error block. Not tested. After the port `-init` and `+new` trap.

## Nullability
- Inward `object` and `error` nonnull. Every `+withObject:` argument is non-nil (`@(wait.status)`, a new child, a
  connection after `assert(result)` at MultiServerConnection.m 204, the builder's message, `encodedBox` after a nil
  test at MultiClient.m 1192); every `+withError:` argument is `+[NSError errorWithDomain:...]`, a factory in
  MultiClient.m 1416 to 1462, or an error block's argument. Counter-evidence: `-waitError:` returns nil for 0
  (MultiClient.m 1438), but it is passed 2, 1, or `wait.resultType` only when that is not `StatusIsValid` (0).
- Blocks nonnull in the header; row 4 shows Objective-C tolerates nil for the arm not taken. Outward positions
  (the new instance, the blocks' arguments) are never nil. Claims hold; no annotate step; no baseline entry.
- Messaging nil: MultiClient.m 207 and 1152 declare the callback's `result` `_Nullable`; a nil result makes the
  handler send a no-op. Callers' code, unchanged by the port.
- Threads (5c): made on the multi-client's iTermThread queue or the connection's thread, passed through
  `-[iTermCallback invokeWithObject:]` to the callback's thread (main for iTermOrphanServerAdopter.m 203). Ivars
  written once in the initializer, before publication, never mutated: no lock needed, no thread assertion.
- Ownership: holds its object or error strongly; no delegate, block, timer or observer. Held by callback
  invocations, a block capture (MultiClient.m 667) and the child's wait callbacks.

## Checks that found nothing
- Strict-set warnings: 0 by `warning_survey.py file` on the main checkout's survey, which warns that no strict run
  compiled this file; by reading, no integer, float or BOOL conversion. Not established by a compile.
- Superclass NSObject; no subclass, category, protocol, xib, sdef, stored state or user defaults (grep).
- Conversions, arithmetic table, unannotated dependencies: none (Foundation only). Assertion worth adding: exactly
  one of object and error non-nil (the port's constructors check it).
- Hot path: no. One result per daemon message read, launch, wait or connection; nothing per character or line.
- Unsafe constructs the port keeps: none. `%p` is formatted by `String(format:)`; no pointer stored or returned.

## Runtime snapshot (runtime_snapshot.sh, Development arm64 ASan), tmp/res/before.txt
`language objc`, superclass NSObject; ivars `_error` `@"NSError"`, `_object` `@`, strong; `+withError:`,
`+withObject:` (`@24@0:8@16`); `-.cxx_destruct`, `-description`, `-handleObject:error:` (`v32@0:8@?16@?24`),
`-initWithObject:error:` (`@32@0:8@16@24`). After the port expect `language swift`, Swift property names as ivars,
the three public selectors with the same encodings, `-initWithObject:error:` gone (private, no caller), and `-init`, a stub that traps (row 9), which the port's message must name.

## Plan
1. `test`: ModernTests/iTermResultTests.m, Objective-C, declaring the class locally as a non-generic `@interface
   iTermResult : NSObject` (blocks typed `id`) so the file compiles against both implementations and can pass nil
   for row 4. No `annotate`, `arc`, `undynamic` or `explicit` step (claims hold, ARC, no dynamic send, no warning).
2. `port`: sources/Infrastructure/iTermResult.swift, .h and .m deleted, pbxproj_swap.py. An `@objc` Swift class
   cannot be generic, so, as in the iTermBijection and iTermChangeTrackingDictionary ports, every user loses its
   type arguments in the same commit (`iTermResult<X *> *` becomes `iTermResult *`). Handler blocks keep their specific
   parameter types (a clang `-Wall -Wextra` probe accepts a block taking `X *` for a nullable `void (^)(id)`).
   MultiClientChild.h and the other headers use `@class iTermResult;`;
   iTermOrphanServerAdopter.m and PendingLaunch.m import iTerm2SharedARC-Swift.h; PTYSession+ARC.m drops its import.
3. Declaration: `@objc(iTermResult) final class iTermResult: NSObject`, `private let object: AnyObject?`, `private
   let error: NSError?`; `@objc(withObject:) static func withObject(_ object: AnyObject?) -> iTermResult` and
   `@objc(withError:) static func withError(_ error: NSError?) -> iTermResult`, each failing with `it_fatalError` on
   nil (nullability.md §6, row 8). `AnyObject`, not `Any`, so the object crosses unbridged and keeps its identity.
   `@objc(handleObject:error:) func handleObject(_ objectHandler: ((AnyObject) -> Void)?, error errorHandler:
   ((NSError) -> Void)?)` calls the taken arm, `it_fatalError` if that block is nil (row 4). `override var
   description` is `String(format: "<%@: %p %@=%@>", NSStringFromClass(type(of: self)), self, ...)`, keeping `%p`
   and `%@`. A private Swift initializer, so `-init` is unavailable to Objective-C (row 9, no caller).
   `instancetype` becomes `iTermResult *`; with no subclass nothing sees it.

## Tests (ModernTests/iTermResultTests.m; no timing; they reach every line the port keeps; daemon paths not driven)
- withObject: an NSMutableString: object block once with the identical pointer, error block not called (rows 1, 3).
- withError: an NSError: error block once with the identical error, object block not called (rows 2, 3).
- A flag set in the block is set when the call returns (row 3); nil block for the other arm (row 4); two
  `+withObject:` calls give distinct instances of class name `iTermResult`.
- `description` equals `[NSString stringWithFormat:@"<iTermResult: %p object=%@>", r, @5]`, and the error form.
