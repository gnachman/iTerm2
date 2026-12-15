# iTermSocketAddress (full path)

Files: sources/API/iTermSocketAddress.h (33 lines) and .m (50), ARC, iTerm2SharedARC; checked 2026-12-14.
The base of a class cluster whose only member, iTermSocketUnixDomainAddress, is Swift. Evidence (census,
snapshot, warnings): /Users/gnachman/git/iterm2-migration-nightly/tmp/night-2026-12-12/sockaddr-dossier/.
## Qualify and census
qualify_unit.py: full (T2 synthesized ivars, T6 C pointers; eight users; 5c read below). The census of the
class and its seven selectors exits 3 only for the 8 unregistered reflective sites, ruled out under “The
deletion's evidence”; it finds no xib, sdef, plist, KVC, selector-reference or text hit and no category.
- +socketAddressWithPath: iTermAPIServer.m 247, SecretServer.swift 41 (`iTermSocketAddress(path:)`), 27 tests.
- +socketAddressWithSockaddr:length: iTermSocket.m 243 (accept loop), 6 tests. The result reaches iTermAPIServer.m
  261 (the accept block), 474 (into iTermHTTPConnection at 482) and SecretServer.swift 49, whose block ignores it.
- -sockaddr, -sockaddrSize: iTermSocket.m 66 (bind); -copyWithZone:: iTermSocket.m 67;
  -addressFamily: an assert at iTermAPIServer.m 575; -isEqualToSockAddr: tests only.
- Declarations: iTermSocket.h 13 (@class), 22 (-bindToAddress:), 24 (the accept block's parameter);
  iTermSocket.m 18 (`_boundAddress`); iTermHTTPConnection.h 11 (@class), 16, 27 and .m 65, 71
  (stores clientAddress); bridging header 193. iTermLSOF.h 12 (@class) and .m 93 (an ivar) are unused.
  iTermSocket.h is in the bridging header (192); after the port its @class names a Swift class.
## API and runtime (runtime_snapshot.sh, Development arm64 with ASan)
- Superclass NSObject; adopts NSCopying only; no category. The three ivars are synthesized and never set,
  so a direct instance answers NULL, 0, 0. Swift imports the factories as initializers. The Swift subclass
  overrides all five instance methods. Nothing makes a direct instance (grep: alloc, new,
  `iTermSocketAddress()`), so the base's own bodies run on no app path.
## xibs, First Responder actions, reflective sites: none in the unit (qualify 3a, 3b, 3d, 3e, census); elsewhere, see “The deletion's evidence”.
## Strict-set warnings: none on arm64 or x86_64; `everything` adds only property-synthesis notes.
## Preparation: no annotate, arc, undynamic or explicit commit; the others are under “Commit order”.
## Threads and locks (concurrency table)
No lock, queue, atomic or volatile (5a, 5b); instances never change, so they may cross threads.
- +socketAddressWithPath: on main as far as traced: -listenOnUnixSocket under iTermAPIHelper
  -initWithExplicitUserAction: (sharedInstance's ~30 callers not each traced), and SecretServer.listen
  in -applicationWillFinishLaunching: (near 1582), whose -bindToAddress: reads -sockaddr, -sockaddrSize, -copy.
- +socketAddressWithSockaddr:length: on each socket's accept queue, `com.iterm2.accept` (iTermSocket.m
  125, 243); then iTermAPIServer's `_queue` (474) and main, where -addressFamily is read (575).
No thread assertion: main-only is not proven for every caller of the path factory (concurrency.md
section 9), and the sockaddr factory has no single queue to assert on.
## Ownership: holds no object; iTermSocket and iTermHTTPConnection hold instances. No delegate or block.
## nil
- socketAddressWithPath: gives nil for 103 UTF-8 bytes or more before the first NUL; iTermAPIServer
  passes that nil to -bindToAddress:, so bind(fd, NULL, 0) fails and is logged. SecretServer throws.
- socketAddressWithSockaddr:length: gives nil below 2 bytes or for another family; iTermAPIServer's
  assert would then read 0, but a Unix-domain listener accepts only AF_UNIX peers.
- No caller passes a nil path. The Swift factory takes String? and passes it to initWithPath:, so a
  nil path from Objective-C still reaches that initializer's it_fatalError. A non-optional String
  parameter would turn nil into an empty string and make an address with an empty path instead.
## Integers and assertions
Every integer conversion widens without loss (socklen_t to size_t in the length check, uint8_t to size_t
in memcmp's length), so there is no arithmetic table. The one assumption worth stating is that nothing
makes a direct instance, whose getters are abstract; the port's traps in them are that assertion.
## Commit order
(a) `improve`, landed immediately before (b), in the same batch. The Objective-C sockaddr factory copies
the valid bytes once, `[NSData dataWithBytes:sockaddr length:length]`, after its length and family
checks, and calls a new `@objc(initWithSockaddrData:)` initializer of iTermSocketUnixDomainAddress taking
`Data`, whose body is today's bounded-buffer logic of init(sockaddr:length:) over the Data. No behavior
changes; the sockaddr-factory tests cover it. Its message says that the markers at .swift 63 and 67 name
a caller this commit removes, and that (b), next, deletes the initializer with them.
(b) Deletion: -isEqualToSockAddr: (base and override) and the pointer initializer, with their tests,
on a census rerun on a current database after (a). It finds the code by name: the base method (.h 29,
.m 42 to 48), the override (.swift 128 to 152), the equality tests and their two helpers, the two
isEqual asserts in testCopyHasTheSameBytesAndComparesEqual (its byte checks stay), and, of
testShortAddressesAreReadOnlyUpToTheirEnd, only the `nothing` block and its assertion.
(c) The port. The Swift base factory copies once at the boundary, `Data(bytes: sockaddr, count: Int(length))`,
checks its count, reads `sa_family` from the copy at its `MemoryLayout` offset, and calls the Data initializer.
## Unsafe constructs the port keeps
- The factory's `UnsafePointer<sockaddr>`: SWIFT-MIGRATION-SHIM, “-[iTermSocket listenWithBacklog:accept:]
  passes accept()'s buffer by pointer”. The base's `var sockaddr: UnsafePointer<sockaddr>`, as the
  subclass's override (.swift 102): SHIM, “-[iTermSocket bindToAddress:] passes it to bind()”.
- `copy(with zone: NSZone?)`: NSCopying's signature forces the pointer type; it is never read.
No string decoding changes: the base passes the path String through, and NSString becomes a String once,
as today; testPathLimitCountsBytes, testPathBytesAreNotNormalized and testPathEndsAtAnEmbeddedNul pin it.
## The deletion's evidence
decisions.md, 2026-12-12: NSObject alone is no framework ancestor, and no framework object holds an
iTermSocketAddress as delegate, data source or target. No SDK header or framework class knows either
selector (census, 0 weak). The 5 open registry sites cannot reach them: 722 (Python API MenuItemRequest),
739 (NSMenu it_selectMenuItemWithTitle:identifier:) and 799 (Open Quickly) send a main-menu item's
action; 1246 is iTermScriptingWindow, which forwards to an NSWindow; 1872 replays a selector between
browser web views. Nor can the 8 unregistered ones (reflective_registry.py check): iTermImageWell and
iTermManualAIModelsPanelController use their own actions, PseudoTerminal's tab menu two tab-closing ones,
the Metal test helper its delegate protocol, and TmuxGateway a tmux command's callback. bugs.md 1492
records -isEqualToSockAddr: as uncalled; its last caller, in iTermLSOF's
+getProcessIDsWithConnectionFromAddress:queue:completion:, went in “Delete TCP websocket server support” (2020).
## Stored state, hot path and unannotated dependencies: none (qualify 7, 3c and 6; it calls only RLog).
## Runtime verification: after the test step, tests reach everything, bind() and the accept loop included.
## For the test step: add that a 16-byte `internetFamily` address gives nil, that lengths 0 and 1 at a guard
page give nil, and that a direct `iTermSocketAddress()` has sockaddrSize 0 and addressFamily 0.
Route the 33 factory calls through two private helpers, which the port respells.
## For the port
- An initializer cannot return a subclass, so each factory becomes a class func, such as `@objc(socketAddressWithPath:)
  class func socketAddress(withPath:) -> iTermSocketAddress?`; SecretServer.swift 41 and the two helpers respell.
- The base's `sockaddr` traps (it_fatalError) where the Objective-C gave NULL, copy(with:) where it
  raised; sockaddrSize and addressFamily keep 0. An optional base property would keep NULL but make the
  header's nonnull claim nullable for every caller, for a path nothing reaches; the message names both.
- Use pbxproj_swap.py and drop bridging header line 193. Delete `#import "iTermSocketAddress.h"` from
  iTermAPIServer.m 20, iTermHTTPConnection.m 11 and iTermLSOF.m 15, and replace it with
  iTerm2SharedARC-Swift.h in iTermSocket.m 12. iTermLSOF.m needs no Swift header: its unused ivar
  compiles against the @class at iTermLSOF.h 12 (that ivar is dead code for another commit). The build
  confirms AF_UNIX (iTermAPIServer.m 575) stays visible without the header's <sys/socket.h>.
- The ten test markers “iTermSocketAddress takes and returns addresses by pointer” (93, 152, 154, 159,
  161, 171, 192, 194, 216, 385) name the iTermSocket method that forces each, or go; the one at 179
  (mmap's MAP_FAILED) becomes SWIFT-MIGRATION-UNSAFE(system).
- Expected snapshot changes: the ivars and `V_` attributes go, the zone encodes as `^v`, and `-init` (`@16@0:8`) appears.
