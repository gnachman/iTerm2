# iTermMultiServerMessage (full path)

Files: sources/Tasks/iTermMultiServerMessage.h (20 lines) and .m (38), ARC, compiled in iTerm2SharedARC only;
checked 2026-12-17 at 4905420c1. One NSObject subclass: an immutable copy of the bytes of one message read from an
iTermServer daemon socket, and the descriptor (an NSNumber) that came with it over SCM_RIGHTS, if any. Reading
`-fileDescriptor` marks the descriptor as taken; `-dealloc` closes a descriptor nobody took. Header: assume-nonnull,
both properties and both init parameters nonnull, `-init` NS_UNAVAILABLE. Evidence: tmp/msm/ in lane-1.

## Qualify and census
- Orchestrator's run: `Path: full (not trivial: T2, T7)`; FAIL 2, 4c; MANUAL 3e, 3f, 5c. The author's rerun with
  `--db-base 96ddb8256` was refused (exit 16, no answer: annotate, test, arc, extract commits since the stamp), so
  2, 3d, 3e, 3f, 4g are settled by whole-tree greps. T2: ivars `_data`, `_fileDescriptor`, `_fileDescriptorAccessed`.
  T7, 4c: `.m:26 -dealloc` sends intValue and calls close(). Both real; the unit stays on the full path.
- 2, settled (FAIL stands): five files, all in sources/Tasks: iTermMultiServerMessageBuilder.h 15 and .m 50,
  iTermClientServerProtocolMessageBox.h 16 and .m 19 to 32, iTermFileDescriptorMultiClient.m 17, 1152 to 1228, 216.
  A grep of the tree for the name as a word finds nothing else: no Swift, no test, no string literal.
- 3e, settled: a grep for `"fileDescriptor"`, `"_fileDescriptor` and `"data"` as a KVC or KVO key finds no site on
  this class. 3f, settled: the `-data` and `-init` hits are other classes' selectors; the three methods are reached
  only by the sends under 2. 3d: no registry entry, selector string or `NSStringFromClass` names it. Ordinary.
- 5c, settled by reading: every send runs on the client's iTermThread queue (MultiClient.m 50); see the thread plan.

## Users and the descriptor's path
- Builder.m `-message` makes the message once from `_accumulator` (NSMutableData, never nil) and `_fileDescriptor`
  (`@(int)`, or **nil** when no descriptor arrived, as for most messages). The builder's `-dealloc` closes the
  descriptor only if no message was built, so building hands the descriptor to the message.
- MultiClient.m `-partialReadWithState:...` (1225) returns `builder.message` (1278); `-readMessageWithState:` (1143)
  reads a length message, then a payload. Of the length message only `.data` is read (1162, 1164), so a descriptor
  that arrived with the length bytes is closed by the message's `-dealloc`. The payload goes to
  `+[iTermClientServerProtocolMessageBox withMessage:]`, which always reads `fileDescriptor` (22; 26 when non-nil), copies the
  number into its control buffer and keeps the message (30). The box, the decoder and `-tryAttachWithState:` (216, 217:
  `state.writeFD`) own a payload's descriptor afterwards. No caller relies on the close beyond “at the last release”.

## Behavior rows (each is a test below)
1. `data` is copied at init: a later mutation of the NSMutableData passed in does not show.
2. The getter returns the stored NSNumber itself, or nil.
3. Any getter call sets the flag: with a nil value, twice, through KVC (`valueForKey:@"fileDescriptor"` calls it),
   or a debugger's `po msg.fileDescriptor`. `-description` and `-debugDescription` are NSObject's and do not.
4. Dealloc closes only when the getter was never called, the number is non-nil and `intValue >= 0`. `intValue`
   truncates to 32 bits, so 2^32 + n should close n (the test will show; unreachable: the builder stores `@(int)`). -1 and nil close nothing.
5. The close is logged with RLog “File descriptor in message never accessed. Closing %d”; a descriptor number is
   not private (RetrospectiveLogPrivacyTests 751 accepts `(int)fileDescriptor`). close(2)'s result is ignored.

## Lifetime and thread plan
- Ownership: held by the builder, iTermResult and callback blocks, and the box; it holds its data and number
  only (no delegate, block, timer or observer).
- Threads: `-whenReadable:` runs blocks from a dispatch source on the iTermThread's queue
  (iTermFileDescriptorMultiClientState.m 90), and `-[iTermCallback invokeWithObject:]` dispatches to the same queue
  (iTermThreadSafety.m 346). Init, getters and releases all run there. Only if the client is torn down with read
  blocks still queued can the last release come elsewhere; dealloc then runs on that thread, in either language.
- The flag is a plain BOOL, written by the getter and read by dealloc. The last release (an atomic decrement with
  release and acquire ordering) orders the two, even across threads. No lock, and none needed.
- A Swift `deinit` of an NSObject subclass runs inside `-dealloc` at the last release, on the same thread and at
  the same moment as the Objective-C body, before the stored properties are destroyed (as `.cxx_destruct` ran
  after `-dealloc`). Every holder stays Objective-C, so release points do not move; the port's bodies retain and
  autorelease nothing. No thread assertion: the class does not know its queue.

## Checks that found nothing
- Strict-set warnings: 0 (warning_survey.py strict, --file, arm64 and x86_64). NSObject; no subclass, category, protocol.
- Stored state, xibs, sdef, archives: none (qualify 7, 3a, 3b, 3c). Unannotated dependencies: none. Messaging
  nil: none in the unit; callers send `.fileDescriptor.intValue` only after a nil test.
- Conversions: `intValue` (row 4) and `%d`; no arithmetic, so no helper table. No assumption worth an assertion.
- Hot path: no. One message per length read and per payload of the daemon protocol (launch, termination, wait).

## Nullability: an annotate step is needed
`fileDescriptor` is declared nonnull, but the builder passes nil (Builder.m 50) and the getter returns it. The
sanitizer would report both (nullability.md §7, not run); no baseline entry names the unit. Claims:
the init's fileDescriptor nullable (the code tests it for nil; nil is passed today) and `-fileDescriptor` nullable
(outward; nil returned today). `data` stays nonnull (the builder's accumulator is made in its init).

## Unsafe constructs the port keeps
None needing a marker: close(2) is a system call on an integer, which translation-rules.md §9 allows (“System
calls are fine”); no pointer or C library function (CommandLinePasswordDataSource.swift 429 calls `close` bare).

## Runtime snapshot (runtime_snapshot.sh, Development arm64 ASan), tmp/msm/before.txt
`language objc`, superclass NSObject; ivars `_data` `@"NSData"` and `_fileDescriptor` `@"NSNumber"` strong,
`_fileDescriptorAccessed` `B`; methods `-.cxx_destruct`, `-data`, `-dealloc`, `-fileDescriptor`, `-initWithData:
fileDescriptor:` (`@32@0:8@16@24`); properties `data` (R,N,V_data), `fileDescriptor` (R,N). After the port expect
`language swift`, the Swift property names as ivars, the same selectors and encodings, and `fileDescriptor` nullable.

## Plan
1. `test`: the tests below with non-nil arguments (Swift cannot pass nil to the nonnull parameter yet).
2. `annotate`: the two nullable claims, with the nil tests (nothing closed; the getter returns nil), which cannot
   compile before the claim and show no report under `-nullability` after. No `arc`, `undynamic` or `explicit`.
3. `port`: iTermMultiServerMessage.swift in sources/Tasks, .h and .m deleted, users import iTerm2SharedARC-Swift.h
   (`@class` in two headers), pbxproj_swap.py. `@objc(iTermMultiServerMessage) class iTermMultiServerMessage:
   NSObject`: `@objc let data: NSData` (`data.copy() as! NSData`, row 1), `private let storedFileDescriptor:
   NSNumber?`, `private var fileDescriptorAccessed = false`, `@objc init(data: NSData, fileDescriptor: NSNumber?)`, `@objc var
   fileDescriptor: NSNumber? { fileDescriptorAccessed = true; return storedFileDescriptor }`, and a `deinit` that,
   when unread and `let number = storedFileDescriptor` with `number.int32Value >= 0` (Swift's `intValue` is
   `integerValue`), RLogs row 5's message with `\(number.int32Value)` and calls `close(number.int32Value)`; no `-init`.

## Tests (ModernTests, Swift)
`pipe()`, the read end given to the message, `F_SETNOSIGPIPE` on the write end: the read end is closed exactly
when a one-byte write fails with EPIPE, true even if another thread reuses the number (`fcntl(F_GETFD)` is not).
Each message is made and dropped in `autoreleasepool`, a weak reference then nil (lifetimes.md witness). No timing. Teardown closes the write end always and the read end only in tests where it is expected open.
- unread, dropped: closed. Read once, twice, or by `value(forKey: "fileDescriptor")`: open (rows 3, 4).
- `description`, `debugDescription`, `data` read: closed (row 3). 2^32 + fd: closed. -1 (step 1) and nil (after annotate): nothing closed and no crash (close(-1) cannot be observed, so the `>= 0` guard has no test).
- The last reference dropped in `queue.async` on a serial DispatchQueue, the block leaving a DispatchGroup after dropping it and the test waiting on the group: closed (thread plan).
- NSMutableData mutated after init: the getter's bytes unchanged; the same NSNumber object returned (rows 1, 2).
Runtime verification: these tests reach every line; the multi-client path is not driven (no app change or VM).
