#!/usr/bin/env python3
"""The path a unit takes (trivial, light or full) and the qualifying checks
behind it, for one Objective-C class or category, or for every unit under
sources/.

Part of the Objective-C to Swift migration (docs/swift-migration/
lifecycle.md section 3, "Which path"). Each condition of that
section is printed PASS, FAIL, MANUAL or REQUIRES with its evidence and the
query or search that produced it. REQUIRES fails nothing: its first evidence
line, "requires: ...", names the check the port must carry (REQUIREMENTS).
A MANUAL condition that also has such evidence keeps that line, so a
requirement is never lost to a reading. The path line, the JSON's requires
list and --list's requires column name every condition that carries one,
for the author to meet and the reviewer to verify. Facts the compiler sees
come from the code database
(tools/swift_migration/codedb/, phase0.md section 10), read through the
entry-point census (entry_points.py), which also supplies the parsed xibs,
storyboards, sdef, property lists, Core Data models and reflective-site
registry. Text search is used only for what the database does not record (C
function calls such as dispatch_async or objc_setAssociatedObject, and
@synchronized on self), only in the unit's own files, and is labelled as
such. Where a condition cannot be decided from these, it is MANUAL, never
PASS.

Usage:

  qualify_unit.py [options] CLASS [--callers-thread TEXT]
  qualify_unit.py [options] 'CLASS(CATEGORY)'
  qualify_unit.py [options] --list
  qualify_unit.py [options] --classify

CLASS is the class whose non-category @implementation the database records.
The unit is that implementation file, the header beside it, and the files of
the class's categories named CLASS+Something. CLASS(CATEGORY) is a category
unit: the files holding @implementation CLASS (CATEGORY) and the headers
beside them; it takes the trivial or the full path (the light conditions are
written for a class and are not evaluated for it). --callers-thread records a
person's answer to the one condition no tool decides (5c, every caller on one
known thread), for example --callers-thread "main thread: called only from
-[Foo menuAction:]"; the answer is printed as the evidence and the condition
is then RECORDED.

--list checks every class with a non-category @implementation under sources/
(generated files left out) in one process and prints those with no FAIL,
sorted by implementation size, with the conditions that are MANUAL and those
that are REQUIRES for each (5c is MANUAL for all of them unless recorded, and
is not listed).

Options: --json; --root (the repository, default: this tool's); --db, --cdb,
--fragments, --swift-work, --extractor, --swift-reader (as codedb.py takes
them); --registry (default docs/swift-migration/reflective-sites.md);
--hot-paths (default docs/swift-migration/hot-paths.md); --reserved (default
docs/swift-migration/reserved.md, where a missing file reserves nothing; a
file named with --reserved must exist); --project (default
iTerm2.xcodeproj/project.pbxproj, the project file whose targets and bridging
headers T9 reads; when it cannot be read, T9 is MANUAL).

Reserved paths: a unit is not ported on any path when a file its port
moves lies under a path prefix in the first column of reserved.md's table:
one of its implementation files, or, for a class unit, a CLASS+Something
category file of another class its files implement. The table's rules and
the prefix match (whole path components, so sources/Settings/ does not
match sources/SettingsExtra/Foo.m) are in reserved_paths.py. A file
without such a table, or a line that breaks its rules, is an error (exit
2), never an empty list. For one
unit every condition is still printed, then "Path: reserved (PREFIX: not to
be ported; docs/swift-migration/reserved.md)." in place of the path line,
and the JSON's path is reserved and its reserved key names the prefix (null
when the unit is not reserved).

The conditions (ids in brackets). Every condition but 1 and 5c is judged
for each class the unit's files implement, over that class's own files (its
category files included), and the worst answer is printed, the other
classes' evidence prefixed with their names; condition 2 counts the users
of all of them together. A class whose checks cannot run makes each such
condition MANUAL, naming it:
  [1]  the implementation is 500 lines or fewer (lines of its .m/.mm files);
  [2]  ten or fewer files outside the unit use it: files with a send to a
       method of the class or with the class as receiver, a Swift reference
       to it, an access to one of its instance variables, a subclass, or a
       category of it, from the database, and files that name it as a whole
       word outside comments, strings, imports and @class (text search); the
       bridging header and the unit's own tests (test files whose name
       contains the class name) do not count; files the database does not
       parse (no unit, a stale unit, code not compiled in this
       configuration) that name the class make it MANUAL;
  [3a] named in a xib or storyboard of this project (custom class, outlet
       owner, action target, binding, delegate): REQUIRES; one under a
       directory another project builds, or a First Responder action with
       one of its selectors, is MANUAL;
  [3b] named in the sdef or a property list: REQUIRES; the class of a Core
       Data entity: FAIL;
  [3c] not archived: adopts neither NSCoding nor NSSecureCoding and defines
       neither initWithCoder: nor encodeWithCoder:; its name as a whole
       string literal outside the unit is MANUAL;
  [3d] not in the reflective-site registry (names table, an entry's names,
       an entry's site in the unit), not looked up by name (the database's
       reflective calls), and no reflective site in the unit (the database's
       dynamic reflective calls, and NSStringFromClass, NSStringFromSelector,
       NSStringFromProtocol, sel_getName, class_getName and
       object_getClassName in the unit's files, which the registry also
       registers): REQUIRES; an entry the registry classifies NOT-REFLECTIVE,
       and the reflective-call rows at its sites, are not evidence;
  [3e] not reached by key-value coding or observing: a key or key path
       naming one of its properties sent to the class (MANUAL when the
       receiver's class is not known), manual change notifications or
       keyPathsForValuesAffecting methods in the class, Swift key paths;
  [3f] the entry-point census finds nothing but ordinary sends: no method of
       the class has selector references, calls by name, key-value coding,
       registry names, Interface Builder, scripting or resource text; a hit
       on a selector another class of the repository also has is MANUAL,
       any other hit REQUIRES; no text match is evidence (in a Python file
       or under the tests or tools/ it is not the app's code; elsewhere it
       is a resource that names no selector the app resolves);
  [4a] no C++; [4b] no +load or +initialize; [4c] a -dealloc that does more
       than release (a send inside a log macro's expansion is not counted):
       REQUIRES; [4d] no atomic property; [4e] no associated object;
  [4f] no swizzling (method_exchangeImplementations and the like, in the
       unit or naming the class; condition 3d leaves these calls to it);
  [4g] no instance variable of it accessed from outside the unit (ivar_ref
       rows, object_getIvar and the like): Swift cannot express a public
       ivar;
  [5a] no lock; [5b] no dispatch queue and no thread API (a timer, a
       delayed perform or dispatch_after is MANUAL: "schedules work";
       callStackSymbols, isMainThread and the like are not thread use;
       dispatch_once alone is REQUIRES: a static let);
  [5c] every caller on one known thread: MANUAL, or RECORDED with
       --callers-thread (never PASS; RECORDED does not change the exit
       status);
  [6]  not on the hot-path list (performance.md section 2's directories, as
       inventory.py's HOT_PATH_DIRS, and hot-paths.md): FAIL; MANUAL when a
       file under those directories or named PTYTextView* uses the class;
  [7]  writes nothing to user defaults, a profile, an arrangement or a
       file: FAIL on writes in the unit (a send to a storage class whose
       selector writes, STORAGE_WRITE_SELECTOR, a send to an archiver or
       output stream or of the storage selectors, a definition of a
       selector containing "rrangement", fwrite, mkstemp, creat, fprintf
       to a stream other than stderr or stdout); MANUAL on
       a key used with no write (the profile-key macros, which are the
       string macros of any header defining at least 20 of them,
       arrangement and preference key constants), fopen, and a send to a
       repository method that itself writes (one level); REQUIRES on any
       other send to a storage class (a read);
  [8]  no Objective-C subclass outside the unit, nothing archived by a
       container that is not one of the unit's classes, and no send to Core
       Data, in any of the unit's files (what T8 forces);
  [9]  the move to ARC (the owner, 2026-12-19: a light port may include
       it, with no separate arc commit). Compiled with ARC: PASS, or FAIL on
       Core Foundation ownership (T4's retained list). Not compiled with
       ARC: PASS when nothing in it is changed by ARC (T4) and it has no
       object instance variable; REQUIRES (REQUIREMENTS: the dossier states
       every ownership and every retain and release, which the reviewer
       checks) when its manual memory management is plain: retain, release,
       autorelease, [super dealloc], a result of the alloc, copy or new
       families, a block literal, and object instance variables that are
       retained (a retaining or copying property, or the code gives them an
       owned object or releases them, ivar_ref.retain_hint) or weak; FAIL
       (arc.md's full path) on Core Foundation ownership (the retained list,
       or CFRetain, CFRelease, CFAutorelease, CFBridging*, __bridge_retained
       or __bridge_transfer in the text), NSAutoreleasePool or drain,
       retainCount, __unsafe_unretained, an associated object, Block_copy or
       Block_release, dealloc sent to anything but super, an override of
       retain, release, autorelease, retainCount or the weak-reference
       methods, a -dealloc that does more than release (4c's evidence), a
       synthesized readwrite object property that does not retain (assign,
       unsafe_unretained, or no ownership attribute; any other property is
       judged through its instance variable), and an object instance
       variable the code writes without a retain and never releases while
       the class retains another; MANUAL, with the requirement, on
       @autoreleasepool (does an object escape it?), a __block object
       variable, [self retain] or [self autorelease], a delegate, data
       source or target cleared by hand, a cast between C and Objective-C
       pointers, an ownership line of unit_ast.py not recognized as plain,
       and an object instance variable whose owner the code does not show
       (settled in the unit's favour only when this class in fact owns it;
       found unretained, it sends the unit to the full path). With nothing
       ARC changes (T4 PASS) and no object instance variable, what is left
       to read is noted and 9 PASSes.
       Without a Clang parse (--list, --classify) a unit compiled with ARC
       whose text names no Core Foundation ownership (OWNERSHIP_HINT)
       passes; a unit not compiled with ARC is parsed in every mode, so
       --list and --classify judge it as the single-unit run does.

Known limits: the read and write split of 7 is by selector name, so an
unusual writer's name can read as a read; 9's text prefilter can miss
ownership a macro hides (the single-unit run parses with Clang); 4c sets
apart every send on a line where a log macro expands, so a real send on the
same line as a DLog is missed; 1 does not add the lines of another class's
category files (CLASS+Something of a second class in the file); 7 does
not see POSIX and C writes other than fprintf, fwrite, mkstemp and creat
(write, open with O_WRONLY, unlink, rename, mkdir, fputs, fputc), nor an
NSFileManager selector that creates without starting with "create"; and every
answer is as current as the code database (--db-base, below). 9 reads
retains and releases by selector and ownership by retain_hint, so a retain
hidden behind a helper method (an ivar set from [self retainedThing]) reads
as a write without a retain; a manual break of a retain cycle is seen only
as a delegate, data source or target cleared by hand (MANUAL), or as 4c's
work when it happens in -dealloc. 9 does not see a release sent through
performSelector: (a deferred release), nor an NSAutoreleasePool that a
macro from another header spells (the AST shows only its alloc and
release, which are plain). Objects held in a C struct instance variable, a
void * instance variable or a static are not object instance variables to
9 (nor to T4), so a unit whose only object state is held that way still
PASSes when nothing else is found; a written __unsafe_unretained is the
exception, found by its text.

The trivial path's conditions (lifecycle.md section 3), each PASS, FAIL or
MANUAL; the unit is trivial only when every one is PASS (a MANUAL is never
settled by reading here):
  [T1] the method and function bodies of the implementation files total at
       most 50 lines, opening brace to closing brace, from Clang's AST
       (unit_ast.py); MANUAL when the file cannot be parsed;
  [T2] no state: no instance variable, no property with storage (a
       synthesize row), no static or global variable that is not const
       (objc_ivar, objc_property, c_static);
  [T3] no lock, queue, thread API or timer: 5a and 5b both PASS, and no
       such C function (dispatch_*, pthread_*, os_unfair_lock*, atomics)
       among the calls in Clang's AST, which sees through macros;
  [T4] compiled with ARC (objc_impl), or nothing in it that ARC changes or
       rejects (unit_ast.py's ownership list), so the port itself is the
       move to ARC and no arc commit comes first; and, with or without
       ARC, no Core Foundation ownership a Swift port cannot promise to
       Objective-C callers (unit_ast.py's retained list: a CF or CG ...Ref
       returned retained by name or attribute, a Retain, Release or Create
       Rule call, a __bridge_transfer or __bridge_retained cast);
  [T5] no C++: 4a PASS;
  [T6] no C pointer or C array (unit_ast.py's unsafe list). A borrowed CF
       or CG ...Ref that only passes through (a CGContextRef parameter
       handed to drawing calls) is not a C pointer and passes;
  [T7] no +load or +initialize, associated object, swizzling (4b, 4e, 4f
       PASS, and none of their C functions among the calls in Clang's AST)
       and no -dealloc at all;
  [T8] nothing that forces the full path whatever the size: not a hot path
       (6), writes, reads and uses no stored key (7: a read or a key use is
       not a PASS), not archived (3c), all PASS; no Objective-C
       subclass outside the unit (interop.md); nothing in the unit's files
       adopts NSCoding or defines initWithCoder:/encodeWithCoder:; no Core
       Data (a class of the unit, or a category's class, is an entity's
       class, or the unit sends to a Core Data class);
  [T9] each implementation file is compiled in one target, and that target
       has a Swift bridging header: the targets are those of the code
       database's tu rows for the file and of the project file's Sources
       phases, and the bridging header is the target's
       SWIFT_OBJC_BRIDGING_HEADER in the project file (inventory.py reads
       it). A file of iTerm2Shared counts as one of iTerm2SharedARC, where
       it moves before its port (TARGET_MOVES). FAIL for a second target or
       a target with no bridging header; MANUAL when no target is found,
       the project file cannot be read, or a target is not in it;
  [T10] no Objective-C file under a reserved path prefix (reserved.md)
       reads one of the unit's headers, directly or through another
       header, and uses something it declares: FAIL when a compiled file
       under a prefix reads it (the code database's tu_input rows) and
       sends to a method it declares (in any container, a category
       declared in a class unit's header included), refers to one of the
       unit's classes (the database, or a text search as condition 2
       makes), expands one of its macros, or calls a C function it
       declares (the names from Clang's AST of the implementation file,
       unit_ast.py; the calls from function_ref, which records inline and
       internal functions only, and otherwise a text search of the
       reader). When the port deletes the
       header, such a file has to gain an import of the generated Swift
       header, and possibly more for a macro or a C function; that edit to
       a reserved file is the surprise this condition reports. A file that
       reads the header without using anything in it needs at most an
       import line removed, which reserved.md allows; it passes and is
       counted in the evidence. MANUAL when a header under a prefix uses
       such a declaration (the database records what each compiled file
       reads, not which header imports which), when the implementation
       file cannot be parsed, or when a file under a prefix whose rows are
       not current imports the header and names a class, macro or selector
       keyword of it (text search). Protocols, typedefs, enums and extern
       constants the header declares are not linked to their uses: the
       database records no references to them.
Names in the sdef, a xib, a selector string or the registry do not stop a
trivial unit; its port carries the runtime snapshot comparison and a test
through each such door instead.

The path printed: trivial when T1 to T10 PASS (a REQUIRES counts as a FAIL
for the T conditions built from the light ones); otherwise, for a class,
light when no light condition FAILs (each MANUAL still settled by reading,
each REQUIRES met) and full when one does; for a category, full.

--classify does the same for every class unit --list considers (one per
implementation file, naming every class it implements) and every category
unit under sources/, and prints how many take each path and the trivial
units by body lines. A category in a file named for its class (Foo+Bar.m)
is part of the class's unit and is also classified alone, marked part_of
and counted apart (split_counts), since it can move alone. It runs clang
once on each implementation file that reaches T1 (about 1 to 5 seconds each).

With --json, the lines saying why the answers may be incomplete are under
database_incomplete (every line), and also split into
database_rows_incomplete (the database's own rows: the Objective-C units,
the compile database's coverage, the Swift modules), which refreshing the
database makes current, and registry_or_resources_incomplete (the
reflective-site registry and the resource files), which a refresh of the
database cannot change; codedb/refresh.sh fails only on the first.

--classify gives a reserved unit the path reserved, with its prefix under
reserved and after the file in the text, runs none of its checks, and
counts it under reserved in counts and split_counts (units includes it),
never among trivial, light or full; a file of several classes is one
reserved row when any of them is reserved. A prefix under which no
implementation file lies is listed under reserved_unmatched and printed as
a WARN line in the text. --list leaves reserved classes out of classes
and gives them under reserved_classes (class, file, reserved), with their
number under reserved; its text form lists them after the table.

--db-base COMMIT (with a CLASS only) qualifies the unit from a database
that is behind HEAD, when that is safe (decisions.md, 2026-12-09). COMMIT
is the commit the database is current with, as refresh.sh --status prints
it. The answers are accepted only when all of these hold, and otherwise
each failing check is printed and the exit status is 16:
  - the stamp refresh.sh writes beside the database (refresh.stamp, beside
    --db) records COMMIT and no uncommitted file outside docs/ and
    .claude/ (documents edited during a refresh are recorded too, and
    nothing the database holds comes from them), and no
    refresh.incomplete says a later refresh started and did not succeed;
  - --root is the top of a git checkout and COMMIT is an ancestor of HEAD;
  - every commit after COMMIT is not a merge and changes no app source, or
    is a port: with at least one `Swift-Port: ... kind=port` trailer and no
    trailer of another kind. A commit changes no app source when every path
    it changes (both paths of a rename) is under docs/ or .claude/, under a
    test folder (ModernTests/, tests/, iTerm2XCTests/, PerformanceTests/,
    UITests/, AILiveHarness/), a string catalog (.xcstrings), or under
    tools/swift_migration/ but not among the files that build the database
    (its codedb/ folder and the modules that folder imports, directly or
    through another: entry_points.py, inventory.py,
    ivar_ownership_check.py, reserved_paths.py and swift_interface.py),
    whatever its kind. The app compiles nothing from those paths: the test
    folders feed only the test targets, no code is generated from a string
    catalog, no build phase, scheme or build setting of the app runs or
    reads the migration's tools, and the rest of them do not change what a
    refresh records (qualify_unit.py itself is among them: the running
    tool is the new one whatever the database). The rest of tools/ is not
    among them, since a build phase of the app runs a script there, nor is
    the project file. Such a commit's files are still
    checked like a port's below, so a test it changes that may use the
    unit is listed to be read, and the summary names each such commit by
    subject, since the answer rests on a database older than it;
  - the checks below hold for the commits since COMMIT and also for the
    uncommitted change in the working tree (tracked changes, staged or not,
    and untracked files that are not ignored; documents left out), where
    the orchestrator holds a collected unit through its review and gate;
  - neither adds an Objective-C, C or C++ file outside the test folders,
    which a port never does;
  - no file either changed is one of the unit's files or a file one of its
    implementation files' compiles read (the database's tu_input rows:
    every header, through any other header);
  - the lines of the project file that name one of the unit's files (its
    file references and build files) are the same at COMMIT, at HEAD and in
    the working tree;
  - no Objective-C, C or C++ line added since COMMIT (an untracked file's
    every line included) names a class of the unit as a whole word: the
    database has no rows for such a line, so a subclass or category there
    (T8) would not be seen;
  - the unit's own implementation files are current in the database.
When the database is accepted, the light conditions that count other
files' uses of the unit (2, 3d, 3e, 3f and 4g) are MANUAL, never PASS,
while a file changed since COMMIT may hold a use the database has not
seen; such files are listed in the evidence and under db_base's unparsed:
  - every Swift file added or changed since COMMIT. A port's own tests are
    new Swift, and Swift can reach the unit without spelling any of its
    names the way Objective-C does (Swift drops needless words from a
    selector, NS_SWIFT_NAME renames, and a call through a property names
    neither the class nor the selector), so no text search can clear one;
  - every Objective-C, C or C++ file added or changed since COMMIT whose
    text names one of the unit's classes, selector keywords, properties or
    instance variables (init and dealloc left out: a send of either is
    recorded against the unit only through a receiver typed with its class
    name). Objective-C spells each of these where it uses them.
Why that is enough: the database keeps the rows of every file it read,
marked not current once the file changes or goes, so what it recorded at
COMMIT is still there, and what a later change could add is in the files
listed above, which a person reads. The conditions of the trivial path do
not count other files' uses, except through these: T8's subclass check,
which the added-line check guards (a subclass declaration names its
superclass); T8's hot-path condition (6), whose users from per-frame code
cannot gain a ported class, since a class used from per-frame code is a
hot path and is not ported; and T10, about reserved files, which no port
changes. A commit that changes no app source changes only files the app
does not compile, and those checks are about the app's code. Any other
fix, test or tool commit is refused because it is not bound to add
nothing but translated code and its tests. The answer can differ from a
fresh database's only in the safe direction: the rows of a deleted file
still count its uses, and the Swift that replaced it may count again, so
condition 2 can count one user twice and send a unit to the full path. The
JSON gains db_base: base, summary, reads (the repository files the unit's
compiles read), unparsed and problems. Only exit statuses 0, 1 and 15 are
answers; 16 is a refusal and 2 an error (an older qualify_unit.py without
the option exits 2). A problem that comes only from the uncommitted change
ends with "(uncommitted)", and when every problem does, db_base's
temporary is true and the text says so. Such a refusal is decided when
that change is committed or put away, not before: committed, it is checked
as a landed port, which usually refuses for the same reason, now without
the mark; put away, the problem goes. Until then it is no reason to refresh
the database. --db-base assumes that the only uncommitted code is collected
units (ports); the uncommitted change is checked like a port, but nothing
can show that it is one. Conditions 6 and T8 are MANUAL, never PASS, when a
listed file is itself per-frame or per-token code (as condition 6 judges
its users), so a use of the unit from there is read by hand. Files under
tools/ are treated like test files: a new Objective-C file there is
allowed, and none is listed to be read.

Exit status: 0 when no light condition FAILs (MANUAL ones still need a
person), 1 when any FAILs, 2 on error, 15 when the unit is reserved
(whatever its conditions say), 16 when --db-base refuses the database (the
unit is not reserved); for a category unit 0 when it is trivial, 1
otherwise, 15 when it is reserved and 16 as above. --list and --classify
exit 0.
"""

import argparse
import collections
import json
import os
import re
import sqlite3
import subprocess
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import entry_points as ep  # noqa: E402  (puts codedb on the path)
import inventory  # noqa: E402
import reserved_paths  # noqa: E402
import unit_ast  # noqa: E402

codedb = ep.codedb

MAX_TRIVIAL_BODY_LINES = 50
TRIVIAL_CONDITIONS = collections.OrderedDict([
    ('T1', 'The method and function bodies total at most %d lines (Clang\'s AST).' % MAX_TRIVIAL_BODY_LINES),
    ('T2', 'No instance variable, property with storage, or static or global variable that is not const.'),
    ('T3', 'No lock, dispatch queue, thread API or timer (5a and 5b).'),
    ('T4', 'Compiled with ARC, or nothing in it that ARC changes or rejects.'),
    ('T5', 'No C++ (4a).'),
    ('T6', 'No C pointer or C array.'),
    ('T7', 'No +load, +initialize, associated object, swizzling or -dealloc.'),
    ('T8', 'Nothing that forces the full path: hot path (6), stored state (7, 3c, NSCoding, Core Data), an '
           'Objective-C subclass.'),
    ('T9', 'Compiled in one target, which has a Swift bridging header (the code database and the project file).'),
    ('T10', 'No Objective-C file under a reserved path prefix reads the unit\'s header, directly or through another '
            'header, and uses what it declares (the code database).'),
])
# The order the trivial checks run in, cheapest first; the clang run last.
TRIVIAL_ORDER = ('T2', 'T5', 'T7', 'T3', 'T8', 'T9', 'T10', 'T1', 'T4', 'T6')
# The main Xcode project, relative to the repository root, whose targets'
# Swift bridging headers T9 reads (codedb.project_file names the same file).
PROJECT = os.path.join('iTerm2.xcodeproj', 'project.pbxproj')
# A file of the target on the left is moved to the target on the right
# before its Swift replaces it, so its Swift is compiled there. The non-ARC
# target compiles no Swift and has no bridging header; traps.md, "A non-ARC
# file cannot take a Swift replacement in its own target", gives the move.
TARGET_MOVES = {'iTerm2Shared': 'iTerm2SharedARC'}
# At most this many lines of T10's evidence name files; the rest are counted.
T10_EVIDENCE_MAX = 10
# Core Data classes: a send to one is stored state (T8).
CORE_DATA_CLASSES = ('NSManagedObjectContext', 'NSEntityDescription', 'NSPersistentContainer', 'NSFetchRequest',
                     'NSPersistentStoreCoordinator', 'NSManagedObjectModel', 'NSPersistentStore')
# The C functions T3 and T7 look for in Clang's AST, as the light
# conditions' text searches do in the unit's own text.
AST_THREAD_FUNCTIONS = re.compile(r'^(?:dispatch_(?!after)\w+|pthread_\w+|os_unfair_lock\w*|OSAtomic\w*|'
                                  r'OSSpinLock\w*|atomic_\w+|objc_sync_\w+)$')
AST_TIMER_FUNCTIONS = re.compile(r'^dispatch_after\w*$')
AST_STATE_FUNCTIONS = re.compile(r'^(?:%s)$' % '|'.join(re.escape(x) for x in ('objc_setAssociatedObject',
                                 'objc_getAssociatedObject', 'objc_removeAssociatedObjects', 'method_exchangeImplementations',
                                 'method_setImplementation', 'class_replaceMethod', 'class_addMethod',
                                 'imp_implementationWithBlock', 'object_setClass', 'objc_allocateClassPair',
                                 'object_getIvar', 'object_setIvar', 'class_getInstanceVariable', 'ivar_getOffset',
                                 'object_getInstanceVariable', 'object_setInstanceVariable')))
_CATEGORY_UNIT = re.compile(r'^([A-Za-z_]\w*)\(([A-Za-z_]\w*)\)$')
MAX_LINES = 500
MAX_USERS = 10
HOT_PATHS = os.path.join('docs', 'swift-migration', 'hot-paths.md')
RESERVED = reserved_paths.RESERVED
# The exit status of a single unit under a reserved path prefix, a number no
# other migration tool gives a meaning.
EXIT_RESERVED = 15
# The exit status of a single unit qualified with --db-base when the
# database is not current enough for it: refresh the database first.
EXIT_DB_BEHIND = 16
# Every path a unit can be given, in the order --classify sorts and counts.
PATHS = ('trivial', 'light', 'full', 'reserved')
# Paths under these prefixes are documents: neither the build nor the code
# database reads them. qualify_unit.py reads three files under docs/ (the
# registry, hot-paths.md and reserved.md), but from the tree as it is, not
# through the database, so a change to them never makes the database wrong.
DOCUMENT_PREFIXES = ('docs/', '.claude/')
# The extensions of the files the code database extracts from Objective-C, C
# and C++ (sources and headers), where a subclass, a category or another use
# of a class that the database has not seen could be.
C_FAMILY_EXTENSIONS = ('.m', '.mm', '.h', '.c', '.cc', '.cpp', '.hpp')
# The light conditions that read other files' uses of the unit from the
# database (users, reflective sites, key-value coding, the entry-point census,
# outside instance-variable accesses). With --db-base each is MANUAL, never
# PASS, while a file the database has not read as it now is may hold such a
# use.
DB_BASE_USE_CONDITIONS = ('2', '3d', '3e', '3f', '4g')
# Member names left out of the --db-base mention scan of Objective-C files.
# Nearly every file sends init, and a send of it is recorded against a class
# only when its receiver is typed with that class, which takes the class name
# (`[[iTermFoo alloc] init]`) or a subclass declaration that names it; dealloc
# is sent only to super. Both are found through the class names instead.
DB_BASE_COMMON_MEMBERS = frozenset(['init', 'dealloc'])
# The conditions about per-frame and per-token code (6, and T8, which needs 6
# to PASS). With --db-base they are MANUAL, never PASS, when a listed file is
# itself a hot file, since a use of the unit from there may be one the
# database has not seen.
DB_BASE_HOT_CONDITIONS = ('6', 'T8')
# The end of a --db-base problem that comes only from the uncommitted change.
UNCOMMITTED = ' (uncommitted)'
# The words that mark a --db-base problem about a changed file the unit owns
# or reads.
OVERLAP_MARK = ' changed since '
_IDENT = re.compile(r'[A-Za-z_]\w*')
_SWIFT_PORT_TRAILER = re.compile(r'^Swift-Port:\s*(.*?)\s+kind=(\S+)\s*$')
CONDITIONS = collections.OrderedDict([
    ('1', 'The unit\'s implementation is %d lines or fewer.' % MAX_LINES),
    ('2', 'Ten or fewer files outside the unit use it (code database). The bridging header and the unit\'s own '
          'tests do not count.'),
    ('3a', 'Its classes named in a xib or a storyboard: one of this project is a requirement; one another project '
           'builds, or a First Responder action, is read.'),
    ('3b', 'Its classes named in the sdef or a property list (a requirement) or as a Core Data entity\'s class (full '
           'path).'),
    ('3c', 'No class in it is named in an archive.'),
    ('3d', 'Its classes named in the reflective-site registry, and its reflective sites: a requirement.'),
    ('3e', 'No class in it is named in a key-value coding or observing site.'),
    ('3f', 'What the entry-point census finds beyond ordinary sends: a requirement, or read when another class '
           'shares the selector.'),
    ('4a', 'It has no C++.'),
    ('4b', 'It has no +load or +initialize.'),
    ('4c', 'A -dealloc that does more than release: a requirement.'),
    ('4d', 'It has no atomic property.'),
    ('4e', 'It has no associated object.'),
    ('4f', 'It has no swizzling.'),
    ('4g', 'No instance variable of it is accessed from outside the unit (Swift cannot express a public ivar).'),
    ('5a', 'It takes no lock.'),
    ('5b', 'It uses no dispatch queue and no thread API; a timer is read, and dispatch_once is a requirement.'),
    ('5c', 'Every caller is on one known thread.'),
    ('6', 'It is not on the hot-path list (performance.md section 2).'),
    ('7', 'It writes nothing to user defaults, a profile, an arrangement or a file; a key used with no write is '
          'read, and a read is a requirement.'),
    ('8', 'No Objective-C subclass outside the unit, and no Core Data, in any of the unit\'s files.'),
    ('9', 'No Core Foundation ownership (T4); not compiled with ARC is a requirement when its manual memory '
          'management is plain retain and release (the port is the move to ARC), and the full path when it does '
          'more.'),
])
# The status of a condition that does not stop the light path but names a
# check the author performs and the reviewer verifies (lifecycle.md section
# 3). Worse than PASS, better than MANUAL.
REQUIRES = 'REQUIRES'
# What the author does for each condition that can be REQUIRES.
REQUIREMENTS = {
    '3a': '@objc(Name) on the class, and a nib-loading test of each file listed: the object is of the class, every '
          'outlet the file lists is non-nil, and every action target responds to its action',
    '3b': '@objc(Name) on the class, and a test through each entry listed (a unit named in the sdef also gets the '
          'Apple event comparison)',
    '3d': '@objc(Name) on each class, one test through each door the registry or a reflective site names, and a '
          'test of the -description text where the unit converts its own name',
    '3f': 'the selectors kept (@objc), and one test through each door listed: any census hit on a selector no '
          'other class has (a selector reference, a selector by name, key-value coding, the registry, Interface '
          'Builder or scripting)',
    '4c': 'a deinit that does the same non-release work, and a lifetime witness test of each side effect '
          '(lifetimes.md)',
    '5b': 'dispatch_once becomes a static let',
    '7': 'reads use the same key constants, and a test sets each value and observes the read',
    '9': 'the port is the move to ARC (no separate arc commit): the dossier states the ownership of every instance '
         'variable and property (strong, weak or copy: one found unretained sends the unit to the full path), every '
         'retain, release and autorelease of the old file, and every inner pointer kept from an autoreleased '
         'object (UTF8String, bytes and the like, arc.md step 6), and the reviewer checks each against the deleted '
         'Objective-C; a test for each instance variable the old code deliberately released early or kept alive '
         'past a callback',
}
CONDITION_IDS = tuple(CONDITIONS)
# The conditions light() does not judge again for each class of the unit's
# files: 1 counts the lines of the unit's implementation files, and 5c is
# answered by a person for the unit. Every other condition is judged for
# each class over that class's own files (its category files included), as
# a port moves them all.
UNIT_WIDE_CONDITIONS = ('1', '5c')
# The order --list evaluates them in, cheapest first, stopping at a FAIL.
# The ARC condition (9) runs last: it may need Clang.
LIST_ORDER = ('1', '6', '2', '4a', '4b', '4d', '4c', '4e', '4f', '4g', '5a', '5b', '7', '8', '3a', '3b', '3c', '3d',
              '3e', '3f', '5c', '9')

CONVERSIONS = ('NSStringFromClass', 'NSStringFromSelector', 'NSStringFromProtocol', 'sel_getName', 'class_getName',
               'object_getClassName')
SWIZZLE_FUNCTIONS = ('method_exchangeImplementations', 'method_setImplementation', 'class_replaceMethod',
                     'class_addMethod', 'imp_implementationWithBlock', 'object_setClass', 'objc_allocateClassPair')
ASSOCIATED_FUNCTIONS = ('objc_setAssociatedObject', 'objc_getAssociatedObject', 'objc_removeAssociatedObjects')
ASSOCIATED_SELECTORS = ('it_setAssociatedObject:forKey:', 'it_associatedObjectForKey:')
LOCK_CLASSES = ('NSLock', 'NSRecursiveLock', 'NSCondition', 'NSConditionLock', 'NSDistributedLock')
LOCK_TEXT = re.compile(r'@synchronized|\bos_unfair_lock\w*|\bpthread_(?:mutex|rwlock|cond)\w*|\bOSSpinLock\w*|'
                       r'\bdispatch_semaphore\w*|\bstd::(?:mutex|recursive_mutex|lock_guard|unique_lock)\b|'
                       r'\bOSAtomic\w*|\batomic_\w+|\b_Atomic\b|\bstd::atomic\b')
THREAD_CLASSES = ('NSThread', 'NSOperationQueue', 'NSOperation', 'NSBlockOperation', 'iTermThread')
THREAD_SELECTOR = re.compile(r'^performSelector(?:OnMainThread|InBackground|:onThread)|^detachNewThread')
# NSThread is found through the database's sends, where a send of
# callStackSymbols or isMainThread (NSTHREAD_NOT_THREADS) is set apart; its
# bare name in the text is not evidence. dispatch_once is lazy
# initialization (ONCE_TEXT), not a queue.
THREAD_TEXT = re.compile(r'\bdispatch_(?!after\b|once\b|once_t\b|once_f\b)\w+|\bDispatchQueue\b|'
                         r'\bNSOperationQueue\b|\bpthread_create\b|'
                         r'\biTermGCD\b|\biTermThread\b')
NSTHREAD_NOT_THREADS = ('callStackSymbols', 'callStackReturnAddresses', 'isMainThread')
ONCE_TEXT = re.compile(r'\bdispatch_once\b')
TIMER_CLASSES = ('NSTimer', 'CADisplayLink')
TIMER_SELECTOR = re.compile(r'^performSelector:withObject:afterDelay:|^performSelector:afterDelay:')
TIMER_TEXT = re.compile(r'\bdispatch_after\b|\bCADisplayLink\b|\bNSTimer\b')
IVAR_FUNCTIONS = ('object_getIvar', 'object_setIvar', 'class_getInstanceVariable', 'ivar_getOffset',
                  'object_getInstanceVariable', 'object_setInstanceVariable')
# Per-frame and per-token code (performance.md section 2): the hot
# directories, and PTYTextView, whose per-frame parts the section names.
HOT_SENDER_PREFIXES = ('PTYTextView',)
# Test code: a mention there is not an app caller (the census counts test
# callers apart), so it does not make 3e or 3f MANUAL.
TEST_LIKE_DIRS = ep.TEST_DIRS + ('AILiveHarness/',)
# Folders whose files the app does not compile as app code, for --db-base:
# the test folders, and the migration's own tools, whose fixtures include
# Objective-C and Swift. A new Objective-C file there is not a sign of a
# change other than a port, and files under tools/ are not listed to be read
# for uses of the unit.
DB_BASE_NOT_APP_DIRS = TEST_LIKE_DIRS + ('tools/',)
# String catalogs. The app's targets generate no Swift symbols from them
# (the project file does not turn STRING_CATALOG_GENERATE_SYMBOLS on, and a
# change to it is a project file change), so a change to one changes no code
# the database records.
NOT_APP_SOURCE_EXTENSIONS = ('.xcstrings',)
# The migration's own tools. No build phase, scheme or build setting of the
# app runs or reads anything here, so a change to them changes no app build.
MIGRATION_TOOLS = 'tools/swift_migration/'
# The part of MIGRATION_TOOLS that decides what a database refresh records:
# codedb/ (refresh.sh, the capture build, codedb.py and the extractors it
# builds) and every module that a file there imports, directly or through
# another. A change to one of these can make a fresh database differ from
# the one built before it, so it is app source here. The tests check that
# the imports are all listed.
DB_BUILDER_PATHS = tuple(MIGRATION_TOOLS + x for x in (
    'codedb/', 'entry_points.py', 'inventory.py', 'ivar_ownership_check.py', 'reserved_paths.py',
    'swift_interface.py'))
STALE_EVIDENCE_MAX = 10
# Text the census's search finds in a file that is not code of the app is
# not a caller, so it does not count toward 3f. Such a file is Python, or
# lies under one of DB_BASE_NOT_APP_DIRS (the tests and the tools). The app
# compiles no Python and runs none in its own process: a Python script talks
# to the app only through the scripting API, whose requests name menu items
# by identifier, properties and built-in functions by entries in tables of
# their own, and never a selector, so a selector's name in Python text
# cannot reach the method.
#
# Test code here is the folders TEST_LIKE_DIRS names, at the top of the
# repository. swift_lints.py's is_test_path is wider (any directory whose
# name ends in "Tests"). This narrower definition is the cautious one for
# 3f: a match it does not set apart still counts, so it can only add a
# MANUAL or a FAIL, never hide a caller.
NOT_APP_TEXT_EXTENSIONS = ('.py',)
NOT_APP_TEXT_REASONS = (
    ('Python, which reaches the app only through the scripting API, and that API never resolves a selector from '
     'a name', lambda path: path.endswith(NOT_APP_TEXT_EXTENSIONS)),
    ('under tools/, which is not part of the app', lambda path: path.startswith('tools/')),
    ('test code, which is not part of the app', lambda path: path.startswith(TEST_LIKE_DIRS)),
)


def not_app_text_reason(path):
    """Why a text match in path is outside the app's code, or None when it is
    not."""
    return next((reason for reason, applies in NOT_APP_TEXT_REASONS if applies(path)), None)


def is_not_app_text(path):
    """Whether a text match in path is outside the app's code."""
    return not_app_text_reason(path) is not None


# Profile and arrangement keys. Key macros are derived from the database:
# the string-literal macros of every header that defines at least
# KEY_HEADER_MIN of them (today ITAddressBookMgr.h: KEY_, COLORS_,
# KEYTEMPLATE_). Arrangement and preference keys are constants, matched by
# name.
KEY_HEADER_MIN = 20
STORED_CONSTANT = re.compile(r'ARRANGEMENT|^kPreferenceKey')
_STRING_MACRO_BODY = re.compile(r'^\s*@"(?:\\.|[^"\\])*"\s*$')
_ENCLOSING = re.compile(r'^([-+])\[([A-Za-z_]\w*)(?:\([^)]*\))? ([^\]]+)\]$')
_USR_METHOD = re.compile(r'\(cs\)([A-Za-z_]\w*)\((im|cm)\)(\S+)$')
_IMPORT_LINE = re.compile(r'^[ \t]*(?:#[ \t]*(?:import|include)\b|@class\b|@import\b|import\b)[^\n]*', re.M)
CXX_TEXT = re.compile(r'\bstd::|\bnamespace\s+\w|\btemplate\s*<|#\s*include\s*<(?:vector|map|set|string|memory|'
                      r'unordered_map|unordered_set|algorithm|functional|atomic|mutex)>')
STORAGE_CLASSES = ('NSUserDefaults', 'iTermUserDefaults', 'iTermPreferences', 'iTermProfilePreferences',
                   'NSKeyedArchiver', 'NSKeyedUnarchiver', 'NSFileManager', 'NSFileHandle', 'NSOutputStream',
                   'ProfileModel', 'iTermProfileModel')
STORAGE_SELECTORS = ('writeToFile:atomically:', 'writeToFile:atomically:encoding:error:', 'writeToURL:atomically:',
                     'writeToURL:atomically:encoding:error:', 'writeToFile:options:error:', 'writeToURL:options:error:',
                     'writeToURL:error:', 'encodeObject:forKey:', 'archivedDataWithRootObject:',
                     'archivedDataWithRootObject:requiringSecureCoding:error:')
# C calls that write a file: fprintf counts unless it prints to stderr or
# stdout, which are logging.
STORAGE_TEXT = re.compile(r'\b(?:fwrite|mkstemp|creat)\s*\(|\bfprintf\s*\(\s*(?!std(?:err|out)\b)')
# fopen may read: MANUAL.
OPEN_TEXT = re.compile(r'\bfopen\s*\(')
# A send to a storage class whose selector writes (condition 7). Any other
# send to one of them reads, which a port does with the same keys. A send
# to NSKeyedArchiver or NSOutputStream always writes.
STORAGE_WRITE_SELECTOR = re.compile(r'^(?:set|remove|register|synchronize|write|create|copy|move|replace|link|trash|'
                                    r'encode|archive|save|add|insert|update|truncate|flush|delete|change)|'
                                    r'ForWriting|ForUpdating')
STORAGE_WRITE_CLASSES = ('NSKeyedArchiver', 'NSOutputStream')
# Text that may be Core Foundation ownership (T4's retained list): a call
# of a Create, Copy, Retain or Release function, a bridging transfer, a
# retained-result attribute, or a ...Ref type. Condition 9 asks Clang only
# when this matches.
OWNERSHIP_HINT = re.compile(r'\w*(?:Create|Copy|Retain|Release)\w*\s*\(|__bridge_(?:transfer|retained)|'
                            r'_RETURNS_RETAINED|CFBridging\w+|\b[A-Z][A-Za-z0-9]*Ref\b')
# Condition 9 for a unit not compiled with ARC (lifecycle.md section 3):
# manual memory management that is more than plain retain and release, so
# that the move to ARC is not folded into a light port. Each is searched in
# the unit's files with comments and strings left out. An associated object
# is found in Clang's AST instead (arc_signals), which sees through macros.
#   ARC_FULL_TEXT: what sends the unit to the full path.
#   ARC_READ_TEXT: what may be more than plain and is settled by reading.
ARC_FULL_TEXT = (
    (re.compile(r'\b(?:CFRetain|CFRelease|CFAutorelease|CFBridgingRetain|CFBridgingRelease)\b|'
                r'\b__bridge_(?:retained|transfer)\b'), 'Core Foundation ownership'),
    (re.compile(r'\bNSAutoreleasePool\b'), 'a manual autorelease pool'),
    (re.compile(r'\bretainCount\b'), 'reads a retain count'),
    (re.compile(r'\b__unsafe_unretained\b'), 'an unretained reference'),
    (re.compile(r'\b_?Block_(?:copy|release)\b'), 'a block kept with Block_copy or Block_release'),
    (re.compile(r'\[\s*(?!super\b)[A-Za-z_]\w*\s+dealloc\s*\]'), 'sends dealloc to an object other than super'),
)
ARC_READ_TEXT = (
    (re.compile(r'@autoreleasepool\b'), 'an autorelease pool: does an object made inside it escape?'),
    (re.compile(r'\b__block\s+(?:__\w+\s+)*(?:id\b|[A-Za-z_]\w*\s*(?:<[^;>]*>)?\s*\*)'),
     'a __block object variable, which ARC retains and manual counting does not: was it breaking a cycle?'),
    (re.compile(r'\[\s*self\s+(?:retain|autorelease)\s*\]'),
     'keeps itself alive by hand: for how long, and across which call?'),
    (re.compile(r'\.\s*(?:delegate|dataSource|target)\s*=\s*nil\b|\bset(?:Delegate|DataSource|Target):\s*nil\b'),
     'clears a delegate, data source or target by hand: does a release order depend on it?'),
)
# Lines of unit_ast.py's ownership list (moving the file to ARC changes or
# rejects them) that are plain manual memory management: a retain, release,
# autorelease, [super dealloc] (another receiver is ARC_FULL_TEXT's), a
# retained result of the alloc, copy, mutableCopy or new families, sent or
# defined, and a block literal. Any other line is not plain.
ARC_PLAIN_OWNERSHIP = re.compile(r' sends (?:retain|release|autorelease|dealloc)$|, whose result the caller owns$|'
                                 r' family \(returns a retained object\)$| a block literal$')
ARC_FULL_OWNERSHIP = re.compile(r' sends (?:retainCount|drain)$| calls \w+$')
ARC_READ_OWNERSHIP = re.compile(r' a cast between C and Objective-C pointers ')
# How an instance variable whose owner the code does not show is read.
IVAR_READING = ('this settles in the unit\'s favour only if this class in fact owns the object (retained by a route '
                'the tool does not see, such as a helper that returns a retained object); found unretained, '
                'deliberately or because another object keeps it alive, it sends the unit to the full path')
# Overriding one of these takes over reference counting itself.
REFCOUNT_SELECTORS = ('retain', 'release', 'autorelease', 'retainCount', 'allowsWeakReference',
                      'retainWeakReference', '_tryRetain', '_isDeallocating')
# Property attributes, as written, that say who owns the value.
OWNING_ATTRIBUTES = ('retain', 'strong', 'copy')
UNRETAINED_ATTRIBUTES = ('assign', 'unsafe_unretained')
# ivar_ref.retain_hint values: the ivar is given an owned object, or
# released.
OWNED_HINTS = ('assigned-owned', 'retain', 'copy')
RELEASE_HINTS = ('release', 'autorelease')
# Log macros whose expansion sends messages (stringWithFormat: and the like):
# a send inside one of them in -dealloc is not work the dealloc does.
LOG_MACROS = ('DLog', 'RLog', 'NSLog', 'XLog', 'DebugLog', 'ELog')
KVO_SELECTORS = ('willChangeValueForKey:', 'didChangeValueForKey:', 'willChange:valuesAtIndexes:forKey:',
                 'didChange:valuesAtIndexes:forKey:', 'willChangeValueForKey:withSetMutation:usingObjects:',
                 'didChangeValueForKey:withSetMutation:usingObjects:')
KVO_CLASS_METHOD = re.compile(r'^(?:keyPathsForValuesAffecting\w+|automaticallyNotifiesObserversForKey:|'
                              r'automaticallyNotifiesObserversOf\w+)$')
DEALLOC_ALLOWED_SENDS = ('release', 'autorelease', 'dealloc')
DEALLOC_ALLOWED_CALLS = re.compile(r'^(?:DLog|RLog|NSLog|\w+Release)$')
C_KEYWORDS = frozenset(('if', 'for', 'while', 'switch', 'return', 'sizeof', 'do', 'else', '__typeof__', 'typeof',
                        '@synchronized', 'super', 'self'))
CENSUS_COLUMNS = ('selector_refs', 'by_name', 'kvc', 'registry', 'ib', 'scripting', 'text')
_COMMENTS_AND_STRINGS = re.compile(r'/\*.*?\*/|//[^\n]*|@?"(?:\\.|[^"\\\n])*"', re.S)
_RECEIVER = re.compile(r'^(?:const\s+|__kindof\s+)*([A-Za-z_]\w*)')
_USR_CLASS = re.compile(r'\(cs\)([A-Za-z_]\w*)')
_STRING_LITERAL = re.compile(r'"([A-Za-z_]\w*)"')
_IDENTIFIER = re.compile(r'[A-Za-z_]\w*')
NOT_CLASSES = frozenset(('id', 'Class', 'instancetype', 'SEL', 'void'))


class QualifyError(Exception):
    pass


Condition = collections.namedtuple('Condition', 'id status evidence how')


def receiver_class(rtype):
    """The class a receiver type names ('Foo *', 'Foo * _Nonnull', 'Foo' for
    a class receiver), or None for id, Class and unknown types."""
    if not rtype:
        return None
    m = _RECEIVER.match(rtype)
    if not m or m.group(1) in NOT_CLASSES:
        return None
    return m.group(1)


def strip_comments(text):
    """text with comments and string literals blanked (line numbers kept)."""
    return _COMMENTS_AND_STRINGS.sub(lambda m: re.sub(r'[^\n]', ' ', m.group(0)), text)


def worst(statuses):
    for status in ('FAIL', 'MANUAL', REQUIRES):
        if status in statuses:
            return status
    return 'PASS'


def requires(cid, evidence):
    """evidence led by the line naming what condition cid requires."""
    return ['requires: %s' % REQUIREMENTS[cid]] + list(evidence)


def with_requirement(cid, status, evidence, required):
    """evidence led by condition cid's requirement line when required holds
    and the status is not FAIL. A MANUAL keeps the line: what is read is
    settled by reading, and the requirement is still met by the port."""
    return requires(cid, evidence) if required and status != 'FAIL' else list(evidence)


def carries_requirement(status, evidence):
    """Whether a condition with this status and evidence names a check the
    port must carry: a requirement line leads its evidence and it does not
    FAIL. The status may be REQUIRES or MANUAL."""
    return status != 'FAIL' and bool(evidence) and str(evidence[0]).startswith('requires: ')


def required_ids(conditions):
    """The ids of the conditions (Condition tuples or their JSON dicts) that
    carry a requirement."""
    out = []
    for c in conditions:
        status, evidence, cid = (c['status'], c['evidence'], c['id']) if isinstance(c, dict) else (
            c.status, c.evidence, c.id)
        if carries_requirement(status, evidence):
            out.append(cid)
    return out


class Facts:
    """What every class's checks read, gathered once: the census (code
    database, resources, registry), indexes of class users, implementations
    and selectors, and the files the database does not parse."""

    def __init__(self, census, hot_paths_path=None, clang=None, reserved_path=None, project_path=None):
        self.census = census
        self.con = census.con
        self.root = census.root
        self.clang = clang
        self._ast = {}
        self._objc_classes = None
        con = self.con
        self.impls = collections.defaultdict(set)  # class: {(file, line)} of non-category @implementations
        self.categories = collections.defaultdict(set)  # class: {(category, file)}
        for cls, cat, f, line in con.execute('SELECT DISTINCT class_name, category, file, line FROM objc_impl'):
            if os.path.isabs(f):
                continue
            if cat:
                self.categories[cls].add((cat, f))
            else:
                self.impls[cls].add((f, line))
        self.selector_classes = collections.defaultdict(set)  # selector: classes that declare or define it
        for sel, cls in con.execute("SELECT DISTINCT selector, class_name FROM objc_method WHERE class_name IS NOT "
                                    "NULL AND container_kind != 'protocol'"):
            self.selector_classes[sel].add(cls)
        if census.swift_tables:
            for sel, cls in con.execute('SELECT DISTINCT selector, class_name FROM swift_objc_decl WHERE selector IS '
                                        'NOT NULL AND class_name IS NOT NULL'):
                self.selector_classes[sel].add(cls)
        self.users = self._users()
        self.file_classes = collections.defaultdict(set)  # file: classes it implements (or has categories of)
        for cls, fl in self.impls.items():
            for f, _ in fl:
                self.file_classes[f].add(cls)
        for cls, cats in self.categories.items():
            for _, f in cats:
                self.file_classes[f].add(cls)
        self.key_macros, self.key_families = self._key_macros()
        self._writer_methods = None
        self._type_index = None
        # The files whose facts the database may lack: units that are not
        # current (their main files) and Swift modules that are not current.
        self.unit_state = collections.defaultdict(list)  # file: [state] of units whose main file it is
        for s in census.q.states.values():
            self.unit_state[s.file].append('%s%s' % (s.state, ' (parse errors)' if s.errors else ''))
        tests = census.test_targets
        self.test_files = set(s.file for s in census.q.states.values() if s.target in tests)
        if census.q.swift_states is not None:
            for m in census.q.swift.modules:
                if m.target in tests:
                    self.test_files.update(ep.swiftdb.stored_path(f, self.root) for f in m.files)
        stale = set(s.file for s in census.q.not_current())
        if census.q.swift_states is not None:
            current = codedb.CURRENT
            for m in census.q.swift.modules:
                st = census.q.swift_states.get(m.name) if hasattr(m, 'name') else None
                if st is not None and st.state != current:
                    stale.update(ep.swiftdb.stored_path(f, self.root) for f in m.files)
        self.stale_files = sorted(f for f in stale if f and not os.path.isabs(f))
        self._stale_index = None
        self._lines = {}
        self._texts = {}
        self._literals = None
        self.hot_listed = self._hot_paths(hot_paths_path or os.path.join(self.root, HOT_PATHS))
        self.reserved = read_reserved(reserved_path or os.path.join(self.root, RESERVED),
                                      required=reserved_path is not None)
        self.project_path = project_path or os.path.join(self.root, PROJECT)
        self._project = None

    def project(self):
        """({file: set of targets that compile it}, {target: [Swift bridging
        header]}, None) from the project file, read once; or ({}, None, the
        reason) when it cannot be read. Paths are relative to the
        repository; the bridging headers are each target's
        SWIFT_OBJC_BRIDGING_HEADER in any build configuration, read by
        inventory.py's reading of the project."""
        if self._project is None:
            path = self.project_path
            shown = os.path.relpath(path, self.root)
            # A project's file paths are relative to the directory that holds
            # its .xcodeproj.
            project_dir = os.path.relpath(os.path.dirname(os.path.dirname(os.path.abspath(path))), self.root)
            project_dir = '' if project_dir == '.' else project_dir

            def read_file(rel):
                full = os.path.join(self.root, rel)
                if not os.path.isfile(full):
                    return None
                with open(full, 'r', encoding='utf-8', errors='replace') as fh:
                    return fh.read()
            try:
                membership, targets, _ = inventory.compute_target_membership(
                    codedb.read_pbxproj(path), project_dir=project_dir, read_file=read_file)
            except (OSError, codedb.CodeDBError, ValueError, KeyError, IndexError, TypeError, AttributeError) as e:
                self._project = ({}, None, 'the project file %s cannot be read (%s)' % (shown, e))
            else:
                members = collections.defaultdict(set)
                for f, entries in membership.items():
                    members[f].update(e['target'] for e in entries)
                bridging = dict((name, t['bridging_headers']) for name, t in targets.items())
                self._project = (members, bridging, None)
        return self._project

    # --- Indexes built once.

    def _users(self):
        """{class: {file: first evidence}}: files with a send to a method of
        the class or with the class as receiver, a Swift reference to a
        member of it, a subclass declaration, or a category of it."""
        users = collections.defaultdict(dict)

        def add(cls, f, what):
            if cls and f and not os.path.isabs(f):
                users[cls].setdefault(f, what)
        for f, line, sel, usr, rtype in self.con.execute(
                'SELECT file, line, selector, target_usr, receiver_type FROM send ORDER BY file, line'):
            m = _USR_CLASS.search(usr or '')
            if m:
                add(m.group(1), f, '%s:%d sends %s' % (f, line, sel))
            rc = receiver_class(rtype)
            if rc:
                add(rc, f, '%s:%d sends %s to %s' % (f, line, sel, rtype))
        if self.census.swift_tables:
            for f, line, kind, cls, usr, sel, prop in self.con.execute(
                    'SELECT file, line, kind, class_name, usr, selector, property FROM swift_ref ORDER BY file, line'):
                m = _USR_CLASS.search(usr or '')
                for c in set(x for x in (cls, m.group(1) if m else None) if x):
                    add(c, f, '%s:%d Swift %s %s' % (f, line, kind, sel or prop or ''))
            for f, line, cls, usr in self.con.execute(
                    'SELECT file, line, class_name, overrides_usr FROM swift_objc_decl WHERE is_override = 1 AND '
                    'overrides_usr IS NOT NULL'):
                m = _USR_CLASS.search(usr or '')
                if m and m.group(1) != cls:
                    add(m.group(1), f, '%s:%d Swift subclass %s overrides a member' % (f, line, cls))
        for f, line, cls, name in self.con.execute(
                'SELECT file, min(line), ivar_class, ivar_name FROM ivar_ref GROUP BY file, ivar_class, ivar_name'):
            add(cls, f, '%s:%d accesses the instance variable %s' % (f, line, name))
        for name, sup, f, line in self.con.execute('SELECT DISTINCT name, superclass, file, line FROM objc_class WHERE '
                                                   'superclass IS NOT NULL'):
            add(sup, f, '%s:%d declares the subclass %s' % (f, line, name))
        for cls, container, f, line in self.con.execute(
                "SELECT DISTINCT class_name, container_name, file, min(line) FROM objc_method WHERE container_kind IN "
                "('category', 'category-implementation') AND class_name IS NOT NULL GROUP BY 1, 2, 3"):
            add(cls, f, '%s:%d category %s' % (f, line, container))
        return users

    def _key_macros(self):
        """({macro name: header}, [family prefix]): the string-literal
        macros of every header that defines at least KEY_HEADER_MIN of
        them, and the prefixes (up to the first _) they use."""
        by_header = collections.defaultdict(set)
        for name, f, body in self.con.execute("SELECT DISTINCT name, file, body FROM macro_def WHERE file LIKE "
                                              "'%.h'"):
            if f and not os.path.isabs(f) and _STRING_MACRO_BODY.match(body or ''):
                by_header[f].add(name)
        keys = {}
        for f, names in by_header.items():
            if len(names) >= KEY_HEADER_MIN:
                for n in names:
                    keys[n] = f
        families = sorted(set(n.split('_')[0] + '_' for n in keys if '_' in n))
        return keys, families

    def writer_methods(self):
        """{(class, '-' or '+', selector): first evidence}: the repository
        methods that store directly (condition 7's direct uses: a write sent
        to a storage class, a storage selector, a key macro, an arrangement
        or preference key constant), one level, from the database."""
        if self._writer_methods is None:
            out = {}

            def add(enclosing, what):
                m = _ENCLOSING.match(enclosing or '')
                if m:
                    out.setdefault((m.group(2), m.group(1), m.group(3)), what)
            for f, line, sel, rtype, enc in self.con.execute(
                    'SELECT file, line, selector, receiver_type, enclosing_name FROM send WHERE enclosing_name LIKE '
                    "'_[%'"):
                rc = receiver_class(rtype)
                if (rc in STORAGE_WRITE_CLASSES or (rc in STORAGE_CLASSES and STORAGE_WRITE_SELECTOR.search(sel)) or
                        sel in STORAGE_SELECTORS):
                    add(enc, '%s:%d sends %s to %s' % (f, line, sel, rtype or 'an object'))
            marks = ','.join('?' * len(self.key_macros))
            for part in ep.chunks(sorted(self.key_macros)):
                marks = ','.join('?' * len(part))
                for f, line, name, enc in self.con.execute(
                        'SELECT file, line, name, enclosing_name FROM macro_expansion WHERE name IN (%s)' % marks,
                        part):
                    add(enc, '%s:%d uses the key %s' % (f, line, name))
            for f, line, name, enc in self.con.execute('SELECT file, line, name, enclosing_name FROM static_ref'):
                if STORED_CONSTANT.search(name):
                    add(enc, '%s:%d uses the key %s' % (f, line, name))
            self._writer_methods = out
        return self._writer_methods

    def type_index(self, names):
        """{class name: [(file, line)]}: the first line of each C-family or
        Swift file of the repository that names the class as a whole word
        outside comments, string literals, imports and @class lines (text
        search, one pass for all names; prime with every name first)."""
        names = set(names)
        if self._type_index is None or not names <= self._type_index[0]:
            found = collections.defaultdict(list)
            for f in self.census.source_files:
                text = self.text(f, keep=False)
                if not text:
                    continue
                text = _IMPORT_LINE.sub('', strip_comments(text))
                seen = set()
                for m in _IDENTIFIER.finditer(text):
                    tok = m.group(0)
                    if tok in names and tok not in seen:
                        seen.add(tok)
                        found[tok].append((f, text.count('\n', 0, m.start()) + 1))
            self._type_index = (frozenset(names), found)
        return dict((n, self._type_index[1].get(n, [])) for n in names)

    def stale_index(self):
        """{identifier: [file]} of the stale files (read once)."""
        if self._stale_index is None:
            index = collections.defaultdict(list)
            for f in self.stale_files:
                for tok in set(_IDENTIFIER.findall(self.text(f))):
                    index[tok].append(f)
            self._stale_index = index
        return self._stale_index

    def string_literals(self, names):
        """{name: [(file, line)]}: lines of the repository's C-family and
        Swift files holding one of names as a whole string literal; one pass
        over the files for all names (prime with every name first)."""
        names = set(names)
        if self._literals is None or not names <= self._literals[0]:
            found = collections.defaultdict(list)
            for f in self.census.source_files:
                text = self.text(f, keep=False)
                if '"' not in text:
                    continue
                for n, line in enumerate(text.split('\n'), 1):
                    for m in _STRING_LITERAL.finditer(line):
                        if m.group(1) in names:
                            found[m.group(1)].append((f, n))
            self._literals = (frozenset(names), found)
        return dict((n, self._literals[1].get(n, [])) for n in names)

    def _hot_paths(self, path):
        """Cells of the first column of hot-paths.md's table."""
        out = []
        try:
            with open(path, 'r', encoding='utf-8') as f:
                for line in f:
                    if line.startswith('|') and not line.startswith('|---'):
                        cell = line.strip('|\n').split('|')[0].strip().strip('`')
                        if cell and cell != 'Unit':
                            out.append(cell)
        except OSError as e:
            raise QualifyError('the hot-path list %s cannot be read (%s)' % (path, e.strerror or e))
        return out

    # --- Files.

    def text(self, f, keep=True):
        if f in self._texts:
            return self._texts[f]
        try:
            with open(os.path.join(self.root, f), 'r', encoding='utf-8', errors='replace') as fh:
                text = fh.read()
        except OSError:
            text = ''
        if keep:
            self._texts[f] = text
        return text

    def lines(self, f):
        if f not in self._lines:
            self._lines[f] = self.text(f, keep=False).count('\n')
        return self._lines[f]

    def objc_classes(self):
        """Every Objective-C class name the database knows: the repository's
        (objc_class), the SDK's (sdk_class) and Swift's @objc classes; a
        pointer to one of them is not a C pointer (unit_ast.py)."""
        if self._objc_classes is None:
            tables = codedb.table_names(self.con)
            names = set(n for (n,) in self.con.execute('SELECT DISTINCT name FROM objc_class'))
            if 'sdk_class' in tables:
                names.update(n for (n,) in self.con.execute('SELECT DISTINCT name FROM sdk_class'))
            if self.census.swift_tables:
                names.update(n for (n,) in self.con.execute('SELECT DISTINCT class_name FROM swift_objc_decl WHERE '
                                                            'class_name IS NOT NULL'))
            names.update(self.impls)
            self._objc_classes = names
        return self._objc_classes

    def ast(self, f, arc):
        """unit_ast.py's facts of the implementation file f (relative), or an
        ASTError; computed once."""
        if f not in self._ast:
            try:
                args, main_abs = unit_ast.compile_command(self.root, f, self.census.paths.cdb)
                self._ast[f] = unit_ast.file_facts(self.clang or unit_ast.default_clang(), args, main_abs,
                                                   self.objc_classes(), arc, cwd=self.root)
            except unit_ast.ASTError as e:
                self._ast[f] = e
        return self._ast[f]

    def unit(self, cls, category=None):
        """(implementation files, unit files): the non-category
        implementation file, the header beside each implementation file, and
        the files of categories named CLASS+Something; for a category unit,
        the files of @implementation CLASS (CATEGORY) and their headers."""
        if category:
            impl = sorted(set(f for cat, f in self.categories.get(cls, ()) if cat == category))
            if not impl:
                raise QualifyError('the code database records no @implementation %s (%s)' % (cls, category))
            impl_files = set(impl)
        else:
            impl = sorted(set(f for f, _ in self.impls.get(cls, ())))
            if not impl:
                raise QualifyError('the code database records no Objective-C @implementation of %s (is it a Swift '
                                   'class, misspelled, or in a file no unit compiles?)' % cls)
            impl_files = set(impl)
            for cat, f in self.categories.get(cls, ()):
                if os.path.basename(f).startswith(cls + '+'):
                    impl_files.add(f)
        unit = set(impl_files)
        for f in impl_files:
            h = os.path.splitext(f)[0] + '.h'
            if os.path.exists(os.path.join(self.root, h)):
                unit.add(h)
        return sorted(impl_files), sorted(unit)


def read_reserved(path, required=False):
    """The prefixes of the reserved-path list (reserved_paths.read_reserved),
    with its errors as QualifyError."""
    try:
        return reserved_paths.read_reserved(path, required=required)
    except reserved_paths.ReservedError as e:
        raise QualifyError(str(e))


reserved_prefix = reserved_paths.reserved_prefix
unmatched_prefixes = reserved_paths.unmatched_prefixes


def targets_condition(targets, bridging, project_error=None):
    """(status, evidence) of T9 for one implementation file. targets is
    {target: [where it was found: 'code database', 'project file']} of the
    targets that compile the file; bridging is {target: [Swift bridging
    header]} of the project file's targets, or None when the project file
    could not be read (project_error says why).

    A Swift replacement is compiled in every target that compiled the file.
    In a second target it must be public for that target's generated header
    to list it, and callers shared between the targets need a conditional
    import of the generated header; in a target with no bridging header it
    cannot see the project's Objective-C. Either makes the port more than a
    trivial one. A target in TARGET_MOVES counts as the target its files
    move to."""
    ev = []
    effective = collections.OrderedDict()
    for t in sorted(targets):
        where = ', '.join(sorted(set(targets[t])))
        moved = TARGET_MOVES.get(t)
        if moved:
            ev.append('%s compiles it (%s); a file moves from %s to %s before its port (traps.md, "A non-ARC file '
                      'cannot take a Swift replacement in its own target"), so its Swift is compiled in %s' % (
                          t, where, t, moved, moved))
        else:
            ev.append('%s compiles it (%s)' % (t, where))
        effective.setdefault(moved or t, None)
    if not targets:
        return 'MANUAL', ['no target compiles it, by the code database or the project file']
    if bridging is None:
        return 'MANUAL', ev + [project_error or 'the project file was not read']
    fail, manual = [], []
    if len(effective) > 1:
        fail.append('compiled in %d targets (%s): its Swift must build in each of them' % (
            len(effective), ', '.join(effective)))
    for t in effective:
        if t not in bridging:
            manual.append('%s is not a target of the project file read, so its bridging header is not known (a '
                          'target of another project?)' % t)
        elif not bridging[t]:
            fail.append('%s has no Swift bridging header, so Swift compiled there cannot see the project\'s '
                        'Objective-C through one' % t)
        else:
            ev.append('%s has the Swift bridging header %s' % (t, ', '.join(bridging[t])))
    return ('FAIL' if fail else 'MANUAL' if manual else 'PASS'), ev + fail + manual


class Checker:
    """The conditions for one class."""

    def __init__(self, facts, cls, callers_thread=None, other_class=False):
        self.f = facts
        # A checker for another class of a class unit's files, whose light
        # conditions are merged into the unit's (light()).
        self.other_class = other_class
        self._others = None
        self._other_errors = []
        self.c = facts.census
        self.con = facts.con
        m = _CATEGORY_UNIT.match(cls)
        self.name = cls
        self.cls, self.category = (m.group(1), m.group(2)) if m else (cls, None)
        self.container = '%s(%s)' % (self.cls, self.category) if self.category else None
        self.callers_thread = callers_thread
        self.impl, self.unit = facts.unit(self.cls, self.category)
        self.unit_set = set(self.unit)
        # A port moves every implementation file of the unit, and with a
        # file every class it implements, each with its CLASS+Something
        # category files; one of those under a reserved prefix reserves the
        # whole unit.
        moved = set(self.impl)
        if not self.category:
            for f in self.impl:
                for other in facts.file_classes.get(f, ()):
                    if other != self.cls and other in facts.impls:
                        moved.update(facts.unit(other)[0])
        self.reserved = reserved_prefix(sorted(moved), facts.reserved)
        self.impl_lines = sum(facts.lines(f) for f in self.impl if f.endswith(('.m', '.mm')))
        # Units of the implementation files that are not current: rows from
        # them may be missing or wrong, so a database PASS is MANUAL.
        self.stale = ['%s: %s' % (f, ', '.join(s)) for f in self.impl for s in [facts.unit_state.get(f, ['NOT IN '
                      'THE COMPILE DATABASE'])] if any(x != codedb.CURRENT for x in s)]
        self._methods = None
        self._sends = None

    # --- Helpers.

    def db_status(self, status, evidence):
        """A PASS from the unit's own database rows is MANUAL when its units
        are not current."""
        if status != 'FAIL' and self.stale:
            evidence.append('the unit\'s rows may be missing or wrong, so this is not a PASS: %s' %
                            '; '.join(self.stale))
            return 'MANUAL'
        return status

    def unit_sends(self):
        """[(file, line, selector, receiver type, enclosing)] of every send in
        the unit's files."""
        if self._sends is None:
            marks = ','.join('?' * len(self.unit))
            self._sends = self.con.execute(
                'SELECT DISTINCT file, line, selector, receiver_type, enclosing_name FROM send WHERE file IN (%s) '
                'ORDER BY file, line' % marks, self.unit).fetchall()
        return self._sends

    def unit_text_hits(self, pattern):
        """['file:line: match'] of pattern in the unit's files, comments and
        string literals left out."""
        out = []
        for f in self.unit:
            text = strip_comments(self.f.text(f))
            for m in pattern.finditer(text):
                out.append('%s:%d: %s (text)' % (f, text.count('\n', 0, m.start()) + 1, m.group(0)))
        return out

    def stale_mentions(self, tokens):
        """['file mentions TOKEN ...'] for the app files outside the unit
        whose unit or module is not current and that mention one of tokens:
        the database may lack references there. (Code that is not compiled
        is the census's own heading; test files are counted apart.)"""
        out = collections.OrderedDict()
        tokens = sorted(set(t for t in tokens if t))
        index = self.f.stale_index()

        def app_file(f):
            return f not in self.unit_set and not f.startswith(TEST_LIKE_DIRS) and f not in self.f.test_files
        for tok in tokens:
            for f in index.get(tok, ()):
                if app_file(f):
                    out.setdefault((f, tok), '%s mentions %s, and its unit or module is not current' % (f, tok))
        found = list(out.values())
        if len(found) > STALE_EVIDENCE_MAX:
            found = found[:STALE_EVIDENCE_MAX] + ['and %d more such mentions' % (len(found) - STALE_EVIDENCE_MAX)]
        return found

    def methods(self):
        if self._methods is None:
            if self.category:
                # Only the category's own methods, in the shape of
                # Census.class_methods.
                out = collections.OrderedDict()
                for sel, is_cls, f, line, kind, container, prop, definition in self.con.execute(
                        "SELECT DISTINCT selector, is_class_method, file, line, container_kind, container_name, "
                        "property_usr IS NOT NULL, is_definition OR is_synthesized_accessor FROM objc_method WHERE "
                        "class_name = ? AND container_name = ? ORDER BY selector, is_class_method, file, line",
                        (self.cls, self.container)):
                    d = out.setdefault((is_cls, sel), {'objc': [], 'swift': [], 'property': False, 'defined': False})
                    d['objc'].append((f, line, kind, container))
                    d['property'] = d['property'] or bool(prop)
                    d['defined'] = d['defined'] or bool(definition)
                self._methods = out
            else:
                self._methods = self.c.class_methods(self.cls)
        return self._methods

    def selectors(self):
        return sorted(set(sel for _, sel in self.methods()))

    def properties(self):
        if self.category:
            return self.con.execute('SELECT DISTINCT name, attributes, file, line FROM objc_property WHERE class_name '
                                    '= ? AND container_name = ? ORDER BY file, line',
                                    (self.cls, self.container)).fetchall()
        return self.con.execute('SELECT DISTINCT name, attributes, file, line FROM objc_property WHERE class_name = ? '
                                'ORDER BY file, line', (self.cls,)).fetchall()

    # --- The conditions.

    def check_1(self):
        ev = ['%s: %d lines' % (f, self.f.lines(f)) for f in self.impl]
        others = sorted(set(c for c, fl in self.f.impls.items() if c != self.cls for f, _ in fl if f in self.impl))
        if others:
            ev.append('the implementation files also implement: %s' % ', '.join(others))
        ev.append('total: %d' % self.impl_lines)
        return Condition('1', 'PASS' if self.impl_lines <= MAX_LINES else 'FAIL', ev,
                         'line count of the implementation files (objc_impl rows of %s without a category, and its '
                         'categories in files named %s+*)' % (self.cls, self.cls))

    def check_2(self):
        users = dict(self.f.users.get(self.cls, {}))
        for f, line in self.f.type_index([self.cls])[self.cls]:
            users.setdefault(f, '%s:%d names the class (text search: a type, a cast or a variable)' % (f, line))
        counted, own, bridging = [], [], []
        for f in sorted(users):
            if f in self.unit_set:
                continue
            if f.endswith('-Bridging-Header.h'):
                bridging.append(f)
            elif f.startswith(ep.TEST_DIRS) and self.cls in os.path.basename(f):
                own.append(f)
            else:
                counted.append(f)
        ev = ['%d file%s outside the unit use it%s' % (len(counted), '' if len(counted) == 1 else 's',
                                                       ':' if counted else '')]
        ev += ['  %s' % users[f] for f in counted]
        ev += ['not counted: %s (the unit\'s own tests)' % f for f in own]
        ev += ['not counted: %s (the bridging header)' % f for f in bridging]
        self.counted_users = counted
        self.user_evidence = users
        known = self.unit_set | set(counted) | set(own) | set(bridging)

        def not_counted_kind(f):
            if f.endswith('-Bridging-Header.h'):
                return 'the bridging header'
            if f.startswith(ep.TEST_DIRS) and self.cls in os.path.basename(f):
                return 'the unit\'s own tests'
            return None
        unparsed = collections.OrderedDict()
        for f, n, where in self.c.uncompiled_index().get(self.cls, ()):
            if f not in known and not not_counted_kind(f):
                unparsed.setdefault(f, '%s:%d names it, in %s' % (f, n, where))
        for f in self.f.stale_index().get(self.cls, ()):
            if f not in known and not not_counted_kind(f):
                unparsed.setdefault(f, '%s names it, and its unit or module is not current' % f)
        if len(counted) > MAX_USERS:
            status = 'FAIL'
        elif unparsed:
            status = 'MANUAL'
            ev.append('files the database does not parse (or not as they are now) name the class; read them:')
            ev += ['  %s' % x for x in unparsed.values()]
        else:
            status = 'PASS'
        ev.append('a mention that is no send, Swift reference, ivar access, subclass or category (a variable\'s '
                  'type, a cast) is found by a text search of the C-family and Swift files for the class name as a '
                  'whole word (comments, string literals, imports and @class lines left out)')
        return Condition('2', status, ev,
                         'code database: send rows whose target_usr names (cs)%s or whose receiver type is %s; '
                         'swift_ref rows of class %s or a USR naming it; objc_class rows with superclass %s and Swift '
                         'overrides of its members; categories of it (objc_method); ivar_ref rows of its instance '
                         'variables; a text search for the name as a whole word; then the census\'s index of code not '
                         'compiled and the text of stale units\' files for the name' % ((self.cls,) * 4))

    def check_3a(self):
        res = self.c.resources
        cls = self.cls
        fail, manual = [], []
        for c in res.classes:
            if c.cls == cls:
                (manual if c.file in res.other_project else fail).append(
                    '%s:%d customClass on %s' % (c.file, c.line, c.desc))
        for o in res.outlets:
            if o.owner.cls == cls:
                (manual if o.file in res.other_project else fail).append(
                    '%s:%d outlet %s owned by %s' % (o.file, o.line, o.property, o.owner.desc))
            if o.property in ('delegate', 'dataSource') and o.dest.cls == cls:
                (manual if o.file in res.other_project else fail).append(
                    '%s:%d the %s of %s' % (o.file, o.line, o.property, o.owner.desc))
        sels = set(self.selectors())
        for a in res.actions:
            if a.target.cls == cls:
                (manual if a.file in res.other_project else fail).append(
                    '%s:%d action %s targeting %s' % (a.file, a.line, a.selector, a.target.desc))
            elif a.target.kind == 'first-responder' and a.selector in sels:
                manual.append('%s:%d First Responder action %s, a selector of the class: it reaches the class if an '
                              'instance is in the responder chain' % (a.file, a.line, a.selector))
        for k in res.keyed:
            if k.target.cls == cls:
                (manual if k.file in res.other_project else fail).append(
                    '%s:%d %s %s on %s' % (k.file, k.line, k.kind, k.key_path, k.target.desc))
        if manual:
            manual = [m + ('' if 'First Responder' in m else ' (in a directory another project builds)')
                      for m in manual]
        # A file of this project naming the class is a requirement; one under
        # another project, or a First Responder action, is read.
        status = 'MANUAL' if manual else REQUIRES if fail else 'PASS'
        ev = fail + manual or ['none (%d xibs and storyboards parsed)' % res.counts['ib']]
        return Condition('3a', status, with_requirement('3a', status, ev, fail),
                         'entry_points.py Resources: every xib and storyboard parsed as XML (custom classes, outlets, '
                         'actions with their resolved targets, bindings and runtime attributes)')

    def check_3b(self):
        res = self.c.resources
        cls = self.cls
        fail, named = [], []
        for item in res.sdef:
            if item.cocoa_class == cls or (item.kind in ('class', 'class-extension') and
                                           cls in self.c.sdef_receivers(item.cocoa_class)):
                named.append('%s:%d sdef %s "%s" (cocoa class %s)' % (
                    item.file, item.line, item.kind, item.name, item.cocoa_class))
        for p in res.plist:
            if p.kind != 'services message' and p.value == cls:
                named.append('%s:%s %s' % (p.file, p.line or '?', p.kind))
        for c in res.coredata:
            if c.kind == 'entity' and c.cls == cls:
                fail.append('%s:%d Core Data entity %s' % (c.file, c.line, c.entity))
        # A Core Data entity is stored state; a name in the sdef or a property
        # list is a door a test goes through.
        status = 'FAIL' if fail else REQUIRES if named else 'PASS'
        ev = fail + named or ['none']
        return Condition('3b', status, with_requirement('3b', status, ev, named),
                         'entry_points.py Resources: the sdef, property lists, project files (Info.plist build '
                         'settings) and Core Data models, parsed')

    def coding(self):
        """Evidence that the class is archived with NSCoding."""
        out = []
        if self.category:
            where, params = 'class_or_category = ?', (self.container,)
        else:
            where, params = '(class_or_category = ? OR class_or_category LIKE ?)', (self.cls, self.cls + '(%')
        for proto, f, line in self.con.execute(
                "SELECT DISTINCT protocol, file, line FROM objc_adoption WHERE %s AND protocol IN ('NSCoding', "
                "'NSSecureCoding')" % where, params):
            out.append('%s:%d adopts %s' % (f, line, proto))
        for (is_cls, sel), info in self.methods().items():
            if not is_cls and sel in ('initWithCoder:', 'encodeWithCoder:') and info['defined']:
                out.append('defines -%s (%s)' % (sel, ', '.join('%s:%d' % (x[0], x[1]) for x in info['objc'])))
        return out

    def check_3c(self):
        fail = self.coding()
        # A category is not archived by its own name; the class's archive does
        # not change when one of its categories moves.
        manual = [] if self.category else [
            '%s:%d the class name as a whole string literal (an archive key, a lookup by name, or a log?)' % fl
            for fl in self.f.string_literals([self.cls])[self.cls] if fl[0] not in self.unit_set]
        ev = fail + manual or ['none']
        status = self.db_status('FAIL' if fail else 'MANUAL' if manual else 'PASS', ev)
        return Condition('3c', status, ev,
                         'code database: objc_adoption of NSCoding or NSSecureCoding by %s or its categories, and '
                         'definitions of initWithCoder: and encodeWithCoder:; text: "%s" as a string literal in the '
                         'repository\'s C-family and Swift files' % (self.cls, self.cls))

    def check_3d(self):
        cls = self.cls
        fail, manual = [], []
        reg = self.c.registry
        if reg is None:
            manual.append('the registry cannot be read: %s' % self.c.registry_error)
        else:
            reg_file = os.path.relpath(self.c.registry_path, self.c.root)
            # An entry the registry classifies NOT-REFLECTIVE is an extractor
            # false positive: neither it nor the reflective-call rows at its
            # sites are evidence.
            not_reflective = set((s.file, s.line) for e in reg.entries if e.classification == 'NOT-REFLECTIVE'
                                 for s in e.sites)
            for nr in reg.names:
                how = ep.name_matches_class(nr.name, cls)
                if how:
                    fail.append('%s:%d names table: %s (%s)' % (reg_file, nr.line, nr.name, how))
            for e in reg.entries:
                if e.classification == 'NOT-REFLECTIVE':
                    continue
                if any(ep.name_matches_class(n, cls) for n in e.names):
                    fail.append('%s:%d section %d entry names the class (%s)' % (
                        reg_file, e.line, e.section, e.classification))
                for s in e.sites:
                    if s.file in self.unit_set:
                        fail.append('%s:%d section %d entry for a site in the unit: %s:%d (%s)' % (
                            reg_file, e.line, e.section, s.file, s.line, e.classification))
                        break
        for f, line, call, arg in self.con.execute(
                "SELECT DISTINCT file, line, function_or_selector, argument_text FROM reflective_call WHERE kind = "
                "'class' AND (argument_text = ? OR resolved_class = ?) ORDER BY file, line", (cls, cls)):
            fail.append('%s:%d %s looks the class up by name' % (f, line, call))
        marks = ','.join('?' * len(self.unit))
        for f, line, call, arg in self.con.execute(
                "SELECT DISTINCT file, line, function_or_selector, argument_text FROM reflective_call WHERE "
                "argument_kind = 'dynamic' AND file IN (%s) ORDER BY file, line" % marks, self.unit):
            if call in SWIZZLE_FUNCTIONS + IVAR_FUNCTIONS:
                continue  # conditions 4f and 4g
            if reg is not None and (f, line) in not_reflective:
                continue
            fail.append('%s:%d dynamic reflective call %s on %s' % (f, line, call, arg))
        for hit in self.unit_text_hits(re.compile(r'\b(?:%s)\b' % '|'.join(CONVERSIONS))):
            fail.append('%s: a conversion between names and classes or selectors in the unit (the registry '
                        'registers every one, harmless ones included)' % hit)
        # Each name or site is a door a test goes through, with the runtime
        # names kept by @objc(Name).
        ev = fail + manual or ['none']
        status = self.db_status('MANUAL' if manual else REQUIRES if fail else 'PASS', ev)
        return Condition('3d', status, with_requirement('3d', status, ev, fail),
                         'entry_points.py parse_registry of %s (names table, entries\' Names lines and sites); code '
                         'database: reflective_call rows of kind class naming %s, and dynamic reflective_call rows in '
                         'the unit\'s files; text: %s in the unit\'s files' % (
                             ep.REGISTRY_PATH, cls, ', '.join(CONVERSIONS)))

    def check_3e(self):
        cls = self.cls
        props = set(p[0] for p in self.properties())
        fail, manual = [], []
        if props:
            for f, line, call, kind, arg, rtype in self.con.execute(
                    "SELECT DISTINCT file, line, function_or_selector, kind, argument_text, receiver_type FROM "
                    "reflective_call WHERE kind IN ('key', 'key-path') AND argument_text IS NOT NULL ORDER BY file, "
                    "line"):
                if arg.split('.')[0] not in props:
                    continue
                rc = receiver_class(rtype)
                if rc == cls:
                    fail.append('%s:%d %s "%s" sent to %s' % (f, line, call, arg, rtype))
                elif rc is None or rc in ('NSObject',):
                    manual.append('%s:%d %s "%s" sent to %s, whose class is not known' % (
                        f, line, call, arg, rtype or 'an unknown type'))
        for f, line, sel, rtype, enclosing in self.unit_sends():
            if sel in KVO_SELECTORS:
                fail.append('%s:%d %s sends %s' % (f, line, enclosing, sel))
        for (is_cls, sel), info in self.methods().items():
            if is_cls and KVO_CLASS_METHOD.match(sel) and info['defined']:
                fail.append('defines +%s' % sel)
        if self.c.swift_tables:
            for f, line, kind, member in self.con.execute(
                    "SELECT DISTINCT file, line, kind, coalesce(property, selector) FROM swift_ref WHERE "
                    "class_name = ? "
                    "AND kind IN ('keypath', 'dynamic') ORDER BY file, line", (cls,)):
                (fail if kind == 'keypath' else manual).append('%s:%d Swift %s reference to %s' % (
                    f, line, kind, member))
        manual += self.stale_mentions(props)
        ev = fail + manual or ['none (properties: %s)' % (', '.join(sorted(props)) or 'none')]
        status = self.db_status('FAIL' if fail else 'MANUAL' if manual else 'PASS', ev)
        return Condition('3e', status, ev,
                         'code database: reflective_call rows of kind key or key-path whose key names a property of '
                         '%s (objc_property), judged by their receiver type; sends of %s in the unit; +%s methods; '
                         'swift_ref rows of kind keypath or dynamic of class %s' % (
                             cls, ', '.join(KVO_SELECTORS[:2]) + ' and the like',
                             'keyPathsForValuesAffecting*', cls))

    def check_3f(self):
        table, _, _ = ep.method_table(self.c, self.cls)
        fail, manual, ignored = [], [], []
        hit_methods = [m for m in table if any(m[k] for k in CENSUS_COLUMNS)]
        sdk = self.c.sdk_declarations(m['method'][1:] for m in hit_methods)
        # The census counts text matches outside the test folders; those in
        # files that are not the app's code are set apart here.
        text_hits = self.c.resources.text_search(m['method'][1:] for m in hit_methods if m['text'])
        for m in hit_methods:
            sel = m['method'][1:]
            counts = dict((k, m[k]) for k in CENSUS_COLUMNS)
            outside = [h.file for h in text_hits.get(sel, ())
                       if not h.file.startswith(ep.TEST_DIRS) and is_not_app_text(h.file)]
            if outside:
                counts['text'] = max(0, counts['text'] - len(outside))
                by_reason = collections.OrderedDict((reason, []) for reason, _ in NOT_APP_TEXT_REASONS)
                for f in sorted(set(outside)):
                    by_reason[not_app_text_reason(f)].append(f)
                ignored.append('not evidence: %s: text %d in files that are not the app\'s code (%s)' % (
                    m['method'], len(outside), '; '.join(
                        '%s: %s%s' % (reason, ', '.join(files[:5]),
                                      ' and %d more' % (len(files) - 5) if len(files) > 5 else '')
                        for reason, files in by_reason.items() if files)))
            nsobject_declares = any(d.container == 'NSObject' and d.kind in ('class', 'protocol')
                                    for d in sdk.get((m['method'][0] == '+', sel), ()))
            # A text match in the app's other resources (json, strings, js,
            # proto and the like) cannot reach a method: the formats that can
            # name a selector are parsed into their own columns (ib,
            # scripting; property lists in 3b).
            if counts['text'] and not nsobject_declares:
                ignored.append('not evidence: %s: text %d in resource files, which name no selector the app resolves'
                               % (m['method'], counts['text']))
                counts['text'] = 0
            hits = [(k, counts[k]) for k in CENSUS_COLUMNS if counts[k]]
            if not hits:
                continue
            others = sorted(self.f.selector_classes.get(sel, set()) - {self.cls})
            text = '%s: %s' % (m['method'], ', '.join('%s %d' % kv for kv in hits))
            if nsobject_declares:
                ignored.append('not evidence: %s (NSObject declares the selector, so every object answers it and the '
                               'hit is not about this class)' % text)
            elif others:
                manual.append('%s (the selector is also a method of %s%s, so the hit may be theirs)' % (
                    text, ', '.join(others[:5]), ' and %d more' % (len(others) - 5) if len(others) > 5 else ''))
            else:
                fail.append(text + ' (no other class in the repository has the selector)')
        all_sdk = self.c.sdk_declarations(m['method'][1:] for m in table)
        nsobject = set(sel for (is_cls, sel), decls in all_sdk.items()
                       if any(d.container == 'NSObject' and d.kind in ('class', 'protocol') for d in decls))
        manual += self.stale_mentions(tok for m in table if m['method'][1:] not in nsobject
                                      for tok in ep.search_tokens(m['method'][1:]))
        status = 'MANUAL' if manual else REQUIRES if fail else 'PASS'
        ev = fail + manual + ignored or ['none: only Objective-C sends and Swift references (%d methods)' % len(table)]
        return Condition('3f', status, with_requirement('3f', status, ev, fail),
                         'entry_points.py method_table for %s (the census\'s per-method counts: %s); a selector '
                         'shared with another class (objc_method, swift_objc_decl) makes a hit MANUAL; a hit on a '
                         'selector the SDK\'s NSObject class or protocol declares is not evidence (sdk_method); no '
                         'text match is evidence (in a Python file or under %s it is not the app\'s code; elsewhere '
                         'it is a resource that names no selector the app resolves)' % (
                             self.cls, ', '.join(CENSUS_COLUMNS), ', '.join(DB_BASE_NOT_APP_DIRS)))

    def check_4a(self):
        fail = ['%s is Objective-C++' % f for f in self.impl if f.endswith('.mm')]
        marks = ','.join('?' * len(self.impl))
        for f, args in self.con.execute('SELECT DISTINCT main_file, arguments FROM tu WHERE main_file IN (%s)' % marks,
                                        self.impl):
            if 'objective-c++' in args and not f.endswith('.mm'):
                fail.append('%s is compiled as Objective-C++ (tu arguments)' % f)
        fail += self.unit_text_hits(CXX_TEXT)
        return Condition('4a', 'FAIL' if fail else 'PASS', fail or ['none'],
                         'file names, the code database\'s tu arguments of the implementation files, and a text '
                         'search of the unit\'s files for C++ constructs')

    def check_4b(self):
        fail = []
        for (is_cls, sel), info in self.methods().items():
            if is_cls and sel in ('load', 'initialize') and info['defined']:
                fail.append('defines +%s at %s' % (sel, ', '.join('%s:%d' % (x[0], x[1]) for x in info['objc'])))
        ev = fail or ['none']
        status = self.db_status('FAIL' if fail else 'PASS', ev)
        return Condition('4b', status, ev,
                         'code database: objc_method definitions of +load and +initialize of %s' % self.cls)

    def dealloc_body_calls(self, f, line):
        """C function and macro calls in the body of a method starting at
        f:line (text, comments and strings left out)."""
        text = strip_comments(self.f.text(f))
        lines = text.split('\n')
        start = sum(len(x) + 1 for x in lines[:max(line - 1, 0)])
        i = text.find('{', start)
        if i < 0:
            return []
        depth, j = 0, i
        while j < len(text):
            if text[j] == '{':
                depth += 1
            elif text[j] == '}':
                depth -= 1
                if depth == 0:
                    break
            j += 1
        body = text[i + 1:j]
        out = []
        for m in re.finditer(r'(@?[A-Za-z_]\w*)\s*\(', body):
            name = m.group(1)
            if name in C_KEYWORDS or DEALLOC_ALLOWED_CALLS.match(name):
                continue
            out.append('%s:%d calls %s()' % (f, text.count('\n', 0, i + 1 + m.start()) + 1, name))
        return out

    def dealloc_work(self):
        """(rows, work): the -dealloc definitions of the class as (file,
        line, container), and a line for each thing one of them does beyond
        releasing (condition 4c, which condition 9 also reads). A send a log
        macro's expansion makes is not counted."""
        rows = self.con.execute(
            "SELECT DISTINCT file, line, container_name FROM objc_method WHERE class_name = ? AND selector = 'dealloc' "
            "AND is_class_method = 0 AND is_definition = 1 ORDER BY file, line", (self.cls,)).fetchall()
        fail = []
        marks = ','.join('?' * len(LOG_MACROS))
        for f, line, container in rows:
            name = '-[%s dealloc]' % container
            # A send a log macro's expansion makes (stringWithFormat: in a
            # DLog) is logging, not work the dealloc does.
            logged = set()
            sends = self.con.execute('SELECT DISTINCT selector, file, line FROM send WHERE enclosing_name = ? '
                                     'ORDER BY 1', (name,)).fetchall()
            if sends:
                send_files = sorted(set(x[1] for x in sends))
                logged = set(self.con.execute(
                    'SELECT DISTINCT file, line FROM macro_expansion WHERE name IN (%s) AND file IN (%s)' % (
                        marks, ','.join('?' * len(send_files))), tuple(LOG_MACROS) + tuple(send_files)).fetchall())
            for sel in sorted(set(sel for sel, sf, sl in sends if sel not in DEALLOC_ALLOWED_SENDS and
                                  (sf, sl) not in logged)):
                fail.append('%s sends %s' % (name, sel))
            fail += self.dealloc_body_calls(f, line)
        return rows, fail

    def check_4c(self):
        rows, fail = self.dealloc_work()
        if not rows:
            ev = ['no -dealloc']
            return Condition('4c', self.db_status('PASS', ev), ev,
                             'code database: objc_method definitions of -dealloc of %s' % self.cls)
        # Teardown that does more than release is translated to a deinit
        # doing the same work, with a witness test of each side effect.
        ev = fail or ['-dealloc at %s only releases' % ', '.join('%s:%d' % (r[0], r[1]) for r in rows)]
        status = self.db_status(REQUIRES if fail else 'PASS', ev)
        return Condition('4c', status, with_requirement('4c', status, ev, fail),
                         'code database: the sends in -dealloc (send rows by enclosing_name; allowed: %s); text: C '
                         'function and macro calls in its body (allowed: DLog, RLog, NSLog, *Release)' % ', '.join(
                             DEALLOC_ALLOWED_SENDS))

    def check_4d(self):
        fail = ['%s:%d @property %s (%s): atomic' % (f, line, name, attrs) for name, attrs, f, line in
                self.properties() if 'nonatomic' not in attrs.split(',')]
        ev = fail or ['none (%d properties)' % len(self.properties())]
        status = self.db_status('FAIL' if fail else 'PASS', ev)
        return Condition('4d', status, ev,
                         'code database: objc_property rows of %s whose attributes lack nonatomic' % self.cls)

    def check_4e(self):
        fail = ['%s:%d %s sends %s' % (f, line, enc, sel) for f, line, sel, rtype, enc in self.unit_sends()
                if sel in ASSOCIATED_SELECTORS]
        fail += self.unit_text_hits(re.compile(r'\b(?:%s)\b' % '|'.join(ASSOCIATED_FUNCTIONS)))
        ev = fail or ['none']
        status = self.db_status('FAIL' if fail else 'PASS', ev)
        return Condition('4e', status, ev,
                         'code database: sends of %s in the unit; text: %s in the unit\'s files' % (
                             ', '.join(ASSOCIATED_SELECTORS), ', '.join(ASSOCIATED_FUNCTIONS)))

    def check_4f(self):
        fail = []
        marks = ','.join('?' * len(SWIZZLE_FUNCTIONS))
        for f, line, call, arg in self.con.execute(
                'SELECT DISTINCT file, line, function_or_selector, argument_text FROM reflective_call WHERE '
                'function_or_selector IN (%s) ORDER BY file, line' % marks, SWIZZLE_FUNCTIONS):
            if f in self.unit_set or re.search(r'\b%s\b' % re.escape(self.cls), arg or ''):
                fail.append('%s:%d %s on %s' % (f, line, call, arg))
        for f, line, sel, rtype, enc in self.unit_sends():
            if receiver_class(rtype) == 'iTermSelectorSwizzler' or 'swizzle' in sel.lower():
                fail.append('%s:%d %s sends %s' % (f, line, enc, sel))
        ev = fail or ['none']
        status = self.db_status('FAIL' if fail else 'PASS', ev)
        return Condition('4f', status, ev,
                         'code database: reflective_call rows of %s in the unit or naming %s; sends to '
                         'iTermSelectorSwizzler or of a selector containing "swizzle" in the unit' % (
                             ', '.join(SWIZZLE_FUNCTIONS), self.cls))

    def check_4g(self):
        fail = []
        for f, line, name, enc in self.con.execute(
                'SELECT file, min(line), ivar_name, enclosing_name FROM ivar_ref WHERE ivar_class = ? GROUP BY file, '
                'ivar_name ORDER BY file', (self.cls,)):
            if f not in self.unit_set and not os.path.isabs(f):
                fail.append('%s:%d %s accesses the instance variable %s' % (f, line, enc or '(file scope)', name))
        marks = ','.join('?' * len(IVAR_FUNCTIONS))
        for f, line, call, arg in self.con.execute(
                'SELECT DISTINCT file, line, function_or_selector, argument_text FROM reflective_call WHERE '
                'function_or_selector IN (%s) ORDER BY file, line' % marks, IVAR_FUNCTIONS):
            if f in self.unit_set or re.search(r'\b%s\b' % re.escape(self.cls), arg or ''):
                fail.append('%s:%d %s on %s' % (f, line, call, arg))
        ev = fail or ['none']
        status = self.db_status('FAIL' if fail else 'PASS', ev)
        return Condition('4g', status, ev,
                         'code database: ivar_ref rows of the instance variables of %s in files outside the unit; '
                         'reflective_call rows of %s in the unit or naming the class' % (
                             self.cls, ', '.join(IVAR_FUNCTIONS)))

    def check_5a(self):
        fail = ['%s:%d %s sends %s to %s' % (f, line, enc, sel, rtype) for f, line, sel, rtype, enc in
                self.unit_sends() if receiver_class(rtype) in LOCK_CLASSES]
        marks = ','.join('?' * len(self.unit))
        for f, line, lock in self.con.execute(
                'SELECT DISTINCT file, line, sync_lock FROM ivar_ref WHERE sync_lock IS NOT NULL AND file IN (%s) '
                'ORDER BY file, line' % marks, self.unit):
            fail.append('%s:%d an ivar used inside @synchronized (%s)' % (f, line, lock))
        fail += self.unit_text_hits(LOCK_TEXT)
        ev = fail or ['none']
        status = self.db_status('FAIL' if fail else 'PASS', ev)
        return Condition('5a', status, ev,
                         'code database: sends to %s in the unit, ivar_ref rows inside @synchronized; text: '
                         '@synchronized, os_unfair_lock, pthread mutexes, dispatch semaphores, atomics in the unit\'s '
                         'files' % ', '.join(LOCK_CLASSES))

    def check_5b(self):
        # A stack trace or a main-thread check (NSTHREAD_NOT_THREADS) is not
        # concurrency.
        fail = ['%s:%d %s sends %s to %s' % (f, line, enc, sel, rtype) for f, line, sel, rtype, enc in
                self.unit_sends() if (receiver_class(rtype) in THREAD_CLASSES and sel not in NSTHREAD_NOT_THREADS) or
                THREAD_SELECTOR.match(sel)]
        fail += self.unit_text_hits(THREAD_TEXT)
        once = self.unit_text_hits(ONCE_TEXT)
        timers = ['schedules work: timer: %s:%d %s sends %s to %s' % (f, line, enc, sel, rtype)
                  for f, line, sel, rtype, enc in self.unit_sends()
                  if receiver_class(rtype) in TIMER_CLASSES or TIMER_SELECTOR.match(sel)]
        timers += ['schedules work: timer: %s' % x for x in self.unit_text_hits(TIMER_TEXT)]
        ev = fail + timers + once or ['none']
        status = self.db_status('FAIL' if fail else 'MANUAL' if timers else REQUIRES if once else 'PASS', ev)
        if timers and not fail:
            ev.append('a timer, a delayed perform or dispatch_after is neither a dispatch queue nor a thread API, but '
                      'it runs the work later on a run loop: read it')
        return Condition('5b', status, with_requirement('5b', status, ev, once),
                         'code database: sends to %s and of performSelectorOnMainThread:/InBackground:/onThread: and '
                         'detachNewThread* in the unit; text: dispatch_* (not dispatch_after), DispatchQueue, '
                         'NSOperationQueue, NSThread, pthread_create, iTermGCD, iTermThread in the unit\'s files; '
                         'MANUAL for sends to %s, performSelector:withObject:afterDelay: and dispatch_after' % (
                             ', '.join(THREAD_CLASSES), ', '.join(TIMER_CLASSES)))

    def check_5c(self):
        if self.callers_thread:
            return Condition('5c', 'RECORDED', ['recorded by a person: %s' % self.callers_thread],
                             '--callers-thread (a person\'s answer; no tool decides this)')
        ev = ['no tool decides this; read the callers (condition 2) and record the answer with --callers-thread']
        users = getattr(self, 'user_evidence', {})
        ev += ['  %s' % users[f] for f in getattr(self, 'counted_users', [])]
        return Condition('5c', 'MANUAL', ev, 'none: a person reads the call sites')

    def check_6(self):
        fail = ['%s is under %s' % (f, d) for f in self.unit for d in inventory.HOT_PATH_DIRS if f.startswith(d)]
        names = set([self.cls] + [os.path.basename(f) for f in self.unit] +
                    [os.path.splitext(os.path.basename(f))[0] for f in self.unit] + self.unit)
        fail += ['hot-paths.md lists %s' % x for x in self.f.hot_listed if x in names]
        hot_list = '%s, and files named %s*' % (', '.join(inventory.HOT_PATH_DIRS), '*, '.join(HOT_SENDER_PREFIXES))

        def hot(f):
            return f.startswith(inventory.HOT_PATH_DIRS) or os.path.basename(f).startswith(HOT_SENDER_PREFIXES)
        if self.category:
            # A category's callers are the senders of its own selectors.
            sels = self.selectors()
            manual = []
            for part in ep.chunks(sels):
                for f, line, sel in self.con.execute(
                        'SELECT DISTINCT file, line, selector FROM send WHERE selector IN (%s) ORDER BY file, line' %
                        ','.join('?' * len(part)), part):
                    if f not in self.unit_set and hot(f):
                        manual.append('used from per-frame or per-token code: %s:%d sends %s' % (f, line, sel))
        else:
            manual = ['used from per-frame or per-token code: %s' % what
                      for f, what in sorted(self.f.users.get(self.cls, {}).items())
                      if f not in self.unit_set and hot(f)]
        if not manual and not self.category:
            # One level: a user file's own class is used from hot code.
            for f, what in sorted(self.f.users.get(self.cls, {}).items()):
                if f in self.unit_set:
                    continue
                for other in sorted(c for c in self.f.file_classes.get(f, set()) - {self.cls}
                                    if any(g == f for g, _ in self.f.impls.get(c, ()))):
                    hot_uses = sorted((g, w) for g, w in self.f.users.get(other, {}).items()
                                      if hot(g) and other not in self.f.file_classes.get(g, ()))
                    for g, w in hot_uses[:3]:
                        manual.append('used from %s (%s), and %s is used from per-frame or per-token code: %s' % (
                            f, what, other, w))
        if manual:
            manual.append('read whether these run per frame, per cell or per token (performance.md section 2)')
        ev = fail + manual or ['not under %s; not in hot-paths.md; not sent to from per-frame or per-token code '
                               '(list: %s)' % (', '.join(inventory.HOT_PATH_DIRS), hot_list)]
        return Condition('6', 'FAIL' if fail else 'MANUAL' if manual else 'PASS', ev,
                         'inventory.py HOT_PATH_DIRS (performance.md section 2), the first column of hot-paths.md\'s '
                         'table, and the database\'s users of the class in per-frame or per-token files (%s)' %
                         hot_list)

    def check_7(self):
        # Writes FAIL. A read of a stored value is a requirement (the same key
        # constants, a test that sets the value and observes the read). A key
        # constant or macro used with no write is MANUAL: reading says
        # whether it builds something that is saved.
        fail, manual, reads = [], [], []
        for f, line, sel, rtype, enc in self.unit_sends():
            rc = receiver_class(rtype)
            if rc in STORAGE_WRITE_CLASSES or (rc in STORAGE_CLASSES and STORAGE_WRITE_SELECTOR.search(sel)):
                fail.append('%s:%d %s sends %s to %s' % (f, line, enc, sel, rtype))
            elif rc in STORAGE_CLASSES:
                reads.append('%s:%d %s sends %s to %s (a read)' % (f, line, enc, sel, rtype))
            elif sel in STORAGE_SELECTORS:
                fail.append('%s:%d %s sends %s' % (f, line, enc, sel))
        # Defining a selector about arrangements defines a saved form; sending
        # one (drawArrangementPreview:) stores nothing by itself.
        for (is_cls, sel), info in self.methods().items():
            if 'rrangement' in sel and info['defined']:
                fail.append('defines %s%s (an arrangement)' % ('+' if is_cls else '-', sel))
        marks = ','.join('?' * len(self.unit))
        for f, line, name in self.con.execute(
                'SELECT DISTINCT file, line, name FROM static_ref WHERE file IN (%s) ORDER BY file, line' % marks,
                self.unit):
            if STORED_CONSTANT.search(name):
                manual.append('%s:%d uses %s (an arrangement or preference key)' % (f, line, name))
        keys = self.f.key_macros
        for f, line, name in self.con.execute(
                'SELECT DISTINCT file, line, name FROM macro_expansion WHERE file IN (%s) ORDER BY file, line' % marks,
                self.unit):
            if name in keys:
                manual.append('%s:%d uses the profile key %s (defined in %s)' % (f, line, name, keys[name]))
        if self.f.key_families:
            family = re.compile(r'\b(?:%s)[A-Z0-9_]+\b' % '|'.join(re.escape(x) for x in self.f.key_families))
            seen = set(x.split(':')[0] + ':' + x.split(':')[1] for x in manual if x.count(':') >= 2)
            for hit in self.unit_text_hits(family):
                if hit.split(':')[0] + ':' + hit.split(':')[1] not in seen:
                    manual.append('%s: a profile key by name (text fallback)' % hit)
        fail += self.unit_text_hits(STORAGE_TEXT)
        manual += ['%s (it may only read)' % x for x in self.unit_text_hits(OPEN_TEXT)]
        writers = self.f.writer_methods()
        for f, line, sel, usr, enc in self.con.execute(
                'SELECT DISTINCT file, line, selector, target_usr, enclosing_name FROM send WHERE file IN (%s) '
                'ORDER BY '
                'file, line' % marks, self.unit):
            m = _USR_METHOD.search(usr or '')
            if not m or m.group(1) == self.cls:
                continue
            key = (m.group(1), '+' if m.group(2) == 'cm' else '-', m.group(3))
            if key in writers:
                manual.append('%s:%d %s sends %s%s to %s, which stores (%s)' % (
                    f, line, enc, key[1], sel, key[0], writers[key]))
        if manual and not fail:
            manual.append('it may store through these uses or methods (one level of helper): read them')
        ev = fail + manual + reads or ['none (direct uses in the unit and sends to methods that store directly)']
        status = self.db_status('FAIL' if fail else 'MANUAL' if manual else REQUIRES if reads else 'PASS', ev)
        return Condition('7', status, with_requirement('7', status, ev, reads),
                         'code database: writes in the unit (sends to %s whose selector writes, to %s, of %s; '
                         'definitions of a selector containing "rrangement"), FAIL; other sends to those classes are '
                         'reads, REQUIRES; '
                         'macro_expansion rows of the profile keys (string macros of headers defining at least %d: '
                         '%s); static_ref rows of arrangement and preference keys; MANUAL: sends to repository methods '
                         'that themselves store directly (one level); text: the key families and fopen, fwrite, '
                         'mkstemp, creat and fprintf to a stream other than stderr or stdout in the unit\'s files. Archiving with NSCoding is condition 3c' % (
                             ', '.join(STORAGE_CLASSES), ', '.join(STORAGE_WRITE_CLASSES),
                             ', '.join(STORAGE_SELECTORS), KEY_HEADER_MIN, ', '.join(self.f.key_families) or 'none found'))

    def check_8(self):
        """What forces the full path whatever the size, as T8 finds it in the
        unit's files: an Objective-C subclass outside the unit (a Swift class
        cannot be subclassed in Objective-C), a send to Core Data, and
        archiving by a container that is not one of the unit's classes (3c
        covers those, and 3b a class that is a Core Data entity's)."""
        fail = []
        classes = set(self.unit_classes())
        for cls in sorted(classes):
            for name, f, line in self.con.execute('SELECT DISTINCT name, file, line FROM objc_class WHERE superclass '
                                                  '= ? ORDER BY file, line', (cls,)):
                if f not in self.unit_set:
                    fail.append('%s:%d declares the Objective-C subclass %s of %s (interop.md)' % (f, line, name, cls))
        marks = ','.join('?' * len(self.unit))
        for who, proto, f, line in self.con.execute(
                "SELECT DISTINCT class_or_category, protocol, file, line FROM objc_adoption WHERE file IN (%s) AND "
                "protocol IN ('NSCoding', 'NSSecureCoding') ORDER BY file, line" % marks, self.unit):
            if who.split('(')[0] not in classes:
                fail.append('%s:%d %s adopts %s (archived)' % (f, line, who, proto))
        for x in self.unit_definitions("selector IN ('initWithCoder:', 'encodeWithCoder:') AND is_class_method = 0"):
            m = re.search(r'[-+]\[(\w+)', x)
            if not m or m.group(1) not in classes:
                fail.append('defines %s (archived)' % x)
        fail += ['%s:%d %s sends %s to %s (Core Data)' % (f, line, enc, sel, rtype)
                 for f, line, sel, rtype, enc in self.unit_sends() if receiver_class(rtype) in CORE_DATA_CLASSES]
        ev = fail or ['no Objective-C subclass outside the unit and no Core Data; nothing archived but by the '
                      'unit\'s classes (condition 3c)']
        return Condition('8', self.db_status('FAIL' if fail else 'PASS', ev), ev,
                         'code database: objc_class rows whose superclass is a class of the unit, in files outside '
                         'it; objc_adoption of NSCoding or NSSecureCoding and definitions of initWithCoder: and '
                         'encodeWithCoder: in the unit\'s files by another container; sends to %s' % ', '.join(
                             CORE_DATA_CLASSES))

    def check_9(self):
        """The move to ARC on the light path (the owner, 2026-12-19). A unit
        compiled with ARC passes unless it holds Core Foundation ownership
        (T4's retained list), which FAILs. A unit not compiled with ARC is
        moved to ARC by its port: REQUIRES when its manual memory management
        is plain (retain, release, autorelease, [super dealloc], retained or
        copied instance variables released in -dealloc), FAIL when it shows
        anything more (arc_signals), and MANUAL, still with the requirement,
        when something may be more and is read. One with nothing that ARC
        changes and no object instance variable passes, as T4 does: its port
        is the move to ARC with no ownership to state. When Clang has not
        already parsed the unit (--list, --classify), a unit compiled with
        ARC whose text names no Core Foundation ownership passes without
        Clang; anything else is judged from the AST."""
        arc = self.arc_files()
        parsed = all(f in self.f._ast for f in self.impl)
        all_arc = bool(arc) and all(arc.get(f) for f in self.impl)
        if all_arc and not parsed and not any(
                OWNERSHIP_HINT.search(strip_comments(self.f.text(f))) for f in self.unit):
            ev = ['compiled with ARC, and the unit\'s text names no Core Foundation ownership (%s)' %
                  OWNERSHIP_HINT.pattern]
            return Condition('9', self.db_status('PASS', ev), ev, 'code database: objc_impl.arc; text of the unit')
        t4 = self.check_T4()
        if all_arc:
            return Condition('9', t4.status, list(t4.evidence), t4.how)
        how = ('code database: objc_impl.arc; Clang\'s AST (unit_ast.py\'s ownership, retained and functions '
               'lists); the unit\'s text, comments and strings left out (ARC_FULL_TEXT, ARC_READ_TEXT); objc_ivar, '
               'ivar_ref.retain_hint and the synthesize rows of objc_property of %s; objc_method definitions of %s; '
               'condition 4c\'s -dealloc work' % (self.cls, ', '.join(REFCOUNT_SELECTORS)))
        if t4.status == 'MANUAL':
            ev = ['not compiled with ARC, and Clang could not parse it, so its manual memory management was not '
                  'judged: read it'] + list(t4.evidence)
            return Condition('9', 'MANUAL', requires('9', ev), how)
        fail, manual, plain, state, ivars = self.arc_signals()
        if not (fail or manual or plain or state):
            ev = list(t4.evidence) + ['no object instance variable, so there is no ownership to state']
            return Condition('9', self.db_status('PASS', ev), ev, how)
        if not fail and t4.status == 'PASS' and not ivars:
            # Nothing ARC changes and no object state: what is left to read
            # cannot change an ownership the port carries, so the port is
            # the move to ARC with nothing to state, as T4 says.
            ev = list(t4.evidence) + ['no object instance variable, so there is no ownership to state'] + [
                'noted, not a requirement: %s' % x for x in manual]
            return Condition('9', self.db_status('PASS', ev), ev, how)
        if fail:
            ev = fail + ['manual memory management beyond plain retain and release: the move to ARC takes the full '
                         'path (arc.md)'] + ['read: %s' % x for x in manual]
            return Condition('9', 'FAIL', ev, how)
        ev = ['read: %s' % x for x in manual] + ['plain: %s' % x for x in plain + state]
        status = self.db_status('MANUAL' if manual else REQUIRES, ev)
        return Condition('9', status, requires('9', ev), how)

    def arc_signals(self):
        """(fail, manual, plain, state, ivars) for a class whose files are
        not compiled with ARC: lines naming what sends it to the full path,
        what is read, the plain manual memory management in its files
        (Clang's AST), how each of its object instance variables is owned,
        and how many object or block instance variables it has."""
        fail, manual, plain = [], [], []
        for f, facts in self.asts():
            if isinstance(facts, unit_ast.ASTError):
                manual.append('%s: not parsed: %s' % (f, facts))
                continue
            fail += ['%s: Core Foundation ownership: %s' % (f, x) for x in facts['retained']]
            for x in facts['ownership']:
                line = '%s: %s' % (f, x)
                if ARC_PLAIN_OWNERSHIP.search(x):
                    plain.append(line)
                elif ARC_FULL_OWNERSHIP.search(x):
                    fail.append(line)
                elif ARC_READ_OWNERSHIP.search(x):
                    manual.append(line + ': who owns the object on each side?')
                else:
                    manual.append(line + ': not recognized as plain')
            fail += ['%s:%s calls %s (an associated object)' % (f, line, name) for line, name in facts['functions']
                     if name in ASSOCIATED_FUNCTIONS]
        for pattern, what in ARC_FULL_TEXT:
            fail += ['%s: %s' % (x, what) for x in self.unit_text_hits(pattern)]
        for pattern, what in ARC_READ_TEXT:
            manual += ['%s: %s' % (x, what) for x in self.unit_text_hits(pattern)]
        fail += ['%s overrides reference counting' % x for x in self.unit_definitions(
            'is_class_method = 0 AND selector IN (%s)' % ','.join('?' * len(REFCOUNT_SELECTORS)),
            REFCOUNT_SELECTORS)]
        _, work = self.dealloc_work()
        fail += ['%s: work in -dealloc beyond releasing, whose order relative to the releases ARC changes (4c)' % x
                 for x in work]
        ivar_fail, ivar_manual, state, ivars = self.ivar_ownership()
        return (unit_ast.unique(fail + ivar_fail), unit_ast.unique(manual + ivar_manual), unit_ast.unique(plain),
                state, ivars)

    def ivar_ownership(self):
        """(fail, manual, state, count) about the object and block
        instance variables of the class, as a unit without ARC records them
        (count is how many there are). A synthesized readwrite property
        that does not retain (assign, unsafe_unretained, or no ownership
        attribute, which is assign without ARC) FAILs; any other property
        is judged through the instance variable that backs it. (Without
        ARC the database records no __unsafe_unretained on an instance
        variable; ARC_FULL_TEXT finds the qualifier.) An instance variable
        is retained when a property it backs retains or copies, or when the
        code gives it an owned object or releases it
        (ivar_ref.retain_hint), and the code never writes it without a
        retain unless it also releases it; such a write is named. Weak
        stays weak. One the code writes without a retain and never releases
        is deliberately unretained when the class retains another instance
        variable (FAIL); otherwise it is read, and so is one the code never
        writes, retains or releases (a nib outlet, or never set). The
        reading settles in the unit's favour only when this class in fact
        owns the object by a route the tool does not see."""
        ivars = self.con.execute(
            "SELECT DISTINCT name, type_class, ownership, file, line FROM objc_ivar WHERE class_name = ? AND arc = 0 "
            "AND type_class IN ('object', 'block') ORDER BY file, line, name", (self.cls,)).fetchall()
        props = collections.defaultdict(list)
        for pname, attrs, readonly, ivar, f, line in self.con.execute(
                "SELECT DISTINCT name, attributes, is_readonly, ivar_name, file, line FROM objc_property WHERE "
                "class_name = ? AND kind = 'synthesize' AND ivar_name IS NOT NULL ORDER BY file, line", (self.cls,)):
            props[ivar].append((pname, attrs.split(',') if attrs else [], readonly, f, line))
        marks = ','.join('?' * len(self.unit))
        refs = collections.defaultdict(list)
        unretained_writes = collections.defaultdict(list)
        for name, kind, access, hint, rf, rline, enclosing in self.con.execute(
                'SELECT DISTINCT ivar_name, kind, access, retain_hint, file, line, enclosing_name FROM ivar_ref WHERE '
                'ivar_class = ? AND file IN (%s) ORDER BY file, line' % marks, (self.cls,) + tuple(self.unit)):
            refs[name].append((kind, access, hint))
            if kind == 'direct' and access == 'write' and not hint:
                unretained_writes[name].append('%s:%d in %s' % (rf, rline, enclosing or '(file scope)'))
        fail, state, unsure = [], [], []
        for name, type_class, ownership, f, line in ivars:
            where = '%s:%d %s %s' % (f, line, 'block' if type_class == 'block' else 'object', name)
            backing = props.get(name, [])
            hints = set(h for _, _, h in refs.get(name, ()) if h)
            unhinted_writes = any(k == 'direct' and a == 'write' and not h for k, a, h in refs.get(name, ()))
            owning = [p for p in backing if set(p[1]) & set(OWNING_ATTRIBUTES)]
            weak = ownership == 'weak' or any('weak' in p[1] for p in backing)
            not_owning = [p for p in backing if not p[2] and not owning and not weak]
            if not_owning:
                fail += ['%s:%d @property %s (%s) is synthesized with a setter that does not retain %s: an '
                         'unretained reference' % (pf, pline, pname, ','.join(attrs) or 'no attributes', name)
                         for pname, attrs, _, pf, pline in not_owning]
                continue
            if weak:
                state.append('%s is weak' % where)
                continue
            released = hints & set(RELEASE_HINTS)
            retained = owning or hints & set(OWNED_HINTS) or released
            if retained and (released or not unhinted_writes):
                state.append('%s is retained (%s)%s' % (where, ', '.join(
                    ['property %s (%s)' % (p[0], ','.join(p[1])) for p in owning] + sorted(hints)),
                    '; also written without a retain at %s: say what each such write holds and who releases it' %
                    '; '.join(unretained_writes[name]) if unhinted_writes else ''))
            else:
                unsure.append((where, unhinted_writes, bool(retained)))
        retains_another = any(' is retained ' in s for s in state)
        manual = []
        for where, written, retained in unsure:
            if written and not retained and retains_another:
                fail.append('%s is written without a retain and never released, while the class retains another '
                            'instance variable: deliberately unretained' % where)
            elif written:
                manual.append('%s is written without a retain%s and never released: %s' % (
                    where, ' in some places' if retained else '', IVAR_READING))
            else:
                manual.append('%s is never written, retained or released by the unit\'s code (a nib outlet, or set '
                              'some other way): %s' % (where, IVAR_READING))
        return fail, manual, state, len(ivars)

    # --- The trivial path's conditions.

    def light(self, cid):
        """The light condition cid, computed once, for every class of the
        unit's files: a port moves them all."""
        if not hasattr(self, '_light'):
            self._light = {}
        if cid not in self._light:
            c = getattr(self, 'check_' + cid)()
            if cid not in UNIT_WIDE_CONDITIONS and not self.category and not self.other_class:
                c = self.merge_other_classes(c)
            self._light[cid] = c
        return self._light[cid]

    def other_checkers(self):
        """Checkers for the other classes the unit's files implement."""
        if self._others is None:
            self._others = []
            for other in self.unit_classes():
                if other == self.cls:
                    continue
                try:
                    self._others.append(Checker(self.f, other, other_class=True))
                except QualifyError as e:
                    self._other_errors.append((other, str(e)))
        return self._others

    def merge_other_classes(self, c):
        """Condition c, judged over every class of the unit's files: the
        worst status, with each other class's evidence after the unit's own;
        for condition 2, the users of any of them counted once."""
        others = [(o, o.light(c.id)) for o in self.other_checkers()]
        # A class whose checks could not run is not judged: the condition
        # is MANUAL and names it, so that a person reads that class.
        extra_ev = ['%s: not judged, because its checks could not run (%s): read it' % (cls, err)
                    for cls, err in self._other_errors]
        extra_status = ['MANUAL'] if extra_ev else []
        if not others and not extra_ev:
            return c
        if c.id == '2':
            files = set(self.unit_set)
            for o, _ in others:
                files |= o.unit_set
            counted = list(self.counted_users)
            own_lines = set('  %s' % self.user_evidence[f] for f in self.counted_users)
            evidence = dict(self.user_evidence)
            for o, _ in others:
                for f in o.counted_users:
                    if f not in counted:
                        counted.append(f)
                        evidence.setdefault(f, o.user_evidence[f])
            counted = [f for f in counted if f not in files]
            self.counted_users = counted
            self.user_evidence = evidence
            statuses = [c.status] + [oc.status for _, oc in others] + extra_status
            status = 'FAIL' if len(counted) > MAX_USERS else 'MANUAL' if 'MANUAL' in statuses else 'PASS'
            ev = ['%d file%s outside the unit use one of its classes (%s)%s' % (
                len(counted), '' if len(counted) == 1 else 's', ', '.join([self.cls] + [o.cls for o, _ in others]),
                ':' if counted else '')] + ['  %s' % evidence[f] for f in counted]
            ev += ['%s: %s' % (o.cls, e) for o, oc in others if oc.status == 'MANUAL' for e in oc.evidence]
            # The unit's own lines after its user list are kept: what it
            # reads by hand when MANUAL, and what it did not count.
            rest = [e for e in c.evidence[1:] if e not in own_lines and (
                c.status == 'MANUAL' or e.startswith('not counted'))]
            return c._replace(status=status, evidence=ev + extra_ev + rest)
        status = worst([c.status] + [oc.status for _, oc in others] + extra_status)
        required = any(carries_requirement(x.status, x.evidence) for x in [c] + [oc for _, oc in others])
        ev = [e for e in c.evidence if not e.startswith('requires: ')]
        for o, oc in others:
            if oc.status != 'PASS':
                # The file-wide parts of a condition (text searches of the
                # same files) are the same for each class: listed once.
                ev += ['%s: %s' % (o.cls, e) for e in oc.evidence if not e.startswith('requires: ') and e not in ev]
        return c._replace(status=status, evidence=with_requirement(c.id, status, ev + extra_ev, required))

    def from_light(self, tid, cids, extra_fail=(), extra_ev=()):
        """A trivial condition that holds when the light conditions cids all
        PASS (and extra_fail is empty)."""
        found = [self.light(c) for c in cids]
        ev = ['%s %s: %s' % (c.id, c.status, '; '.join(c.evidence[:3])) for c in found] + list(extra_ev)
        ev += list(extra_fail)
        # The trivial path names no requirements: a REQUIRES stops it as a
        # FAIL does.
        status = worst(['FAIL' if c.status == REQUIRES else c.status for c in found] +
                       (['FAIL'] if extra_fail else []))
        return Condition(tid, status, ev, 'the light conditions %s%s' % (
            ', '.join(cids), ' and the extra checks listed' if extra_ev or extra_fail else ''))

    def arc_files(self):
        """{implementation file: True when every unit compiles it with ARC}."""
        out = {}
        marks = ','.join('?' * len(self.impl))
        for f, arc in self.con.execute('SELECT DISTINCT file, arc FROM objc_impl WHERE file IN (%s)' % marks,
                                       self.impl):
            out[f] = out.get(f, True) and bool(arc)
        return out

    def asts(self):
        """[(file, facts or ASTError)] of the implementation files."""
        arc = self.arc_files()
        return [(f, self.f.ast(f, arc.get(f, False))) for f in self.impl]

    def ast_condition(self, tid, judge, how):
        ev, statuses = [], []
        for f, facts in self.asts():
            if isinstance(facts, unit_ast.ASTError):
                ev.append('%s: not measured: %s' % (f, facts))
                statuses.append('MANUAL')
                continue
            status, lines = judge(f, facts)
            statuses.append(status)
            ev += lines
        return Condition(tid, worst(statuses), ev, how)

    def check_T1(self):
        total = [0]

        def judge(f, facts):
            total[0] += facts['body_lines']
            return 'PASS', ['%s: %d body lines: %s' % (f, facts['body_lines'], ', '.join(
                '%s %d' % (b['name'], b['lines']) for b in facts['bodies']) or 'no bodies')]
        c = self.ast_condition('T1', judge, 'Clang\'s AST of each implementation file (unit_ast.py): every method '
                                            'and C function body, opening brace line to closing brace line')
        self.body_lines = total[0] if c.status != 'MANUAL' else None
        if c.status == 'MANUAL':
            return c
        ev = c.evidence + ['total: %d (at most %d)' % (total[0], MAX_TRIVIAL_BODY_LINES)]
        return Condition('T1', 'PASS' if total[0] <= MAX_TRIVIAL_BODY_LINES else 'FAIL', ev, c.how)

    def check_T2(self):
        fail = []
        for cls in self.unit_classes():
            for name, container, f, line in self.con.execute(
                    'SELECT DISTINCT name, container_kind, file, line FROM objc_ivar WHERE class_name = ? ORDER BY '
                    'file, line', (cls,)):
                fail.append('%s:%d instance variable %s of %s (%s)' % (f, line, name, cls, container))
            for name, f, line in self.con.execute(
                    "SELECT DISTINCT name, file, line FROM objc_property WHERE class_name = ? AND kind = 'synthesize' "
                    "ORDER BY file, line", (cls,)):
                fail.append('%s:%d property %s of %s has storage (synthesized)' % (f, line, name, cls))
        marks = ','.join('?' * len(self.unit))
        for name, kind, f, line in self.con.execute(
                "SELECT DISTINCT name, kind, file, line FROM c_static WHERE file IN (%s) AND kind IN ('file-static', "
                "'global', 'local-static') AND is_const = 0 ORDER BY file, line" % marks, self.unit):
            fail.append('%s:%d %s variable %s is not const' % (f, line, kind, name))
        ev = fail or ['none']
        return Condition('T2', self.db_status('FAIL' if fail else 'PASS', ev), ev,
                         'code database: objc_ivar rows and synthesize rows of objc_property of %s (none for a '
                         'category, which cannot add storage; associated objects are T7); c_static rows in the unit\'s '
                         'files that are file-static, global or local-static and not const' % (
                             ', '.join(self.unit_classes()) or 'no class'))

    def ast_function_hits(self, pattern):
        """['file:line calls NAME (Clang's AST)'] of the C functions the
        implementation files refer to whose name matches pattern, macro
        expansions included (the text search misses a call a macro from
        another header makes)."""
        out = []
        for f, facts in self.asts():
            if not isinstance(facts, unit_ast.ASTError):
                out += ['%s:%s calls %s (Clang\'s AST)' % (f, line, name) for line, name in facts['functions']
                        if pattern.match(name)]
        return out

    def check_T3(self):
        fail = self.ast_function_hits(AST_THREAD_FUNCTIONS)
        manual = self.ast_function_hits(AST_TIMER_FUNCTIONS)
        c = self.from_light('T3', ('5a', '5b'), extra_fail=fail)
        if manual and c.status == 'PASS':
            return Condition('T3', 'MANUAL', c.evidence + ['schedules work: %s' % x for x in manual], c.how)
        return c

    def check_T4(self):
        def judge(f, facts):
            bad = ['%s: Core Foundation ownership: %s' % (f, x) for x in facts['retained']]
            if not facts['arc']:
                bad = ['%s: not ARC, and ARC changes or rejects: %s' % (f, x) for x in facts['ownership']] + bad
            if bad:
                return 'FAIL', unit_ast.unique(bad)
            if facts['arc']:
                return 'PASS', ['%s: compiled with ARC, and no Core Foundation ownership' % f]
            return 'PASS', ['%s: not ARC, but nothing in it that ARC changes or rejects, so the port is the move '
                            'to ARC' % f]
        return self.ast_condition('T4', judge, 'code database: objc_impl.arc; Clang\'s AST (unit_ast.py\'s '
                                               'ownership list for a file without ARC, and its retained list for '
                                               'every file)')

    def check_T5(self):
        return self.from_light('T5', ('4a',))

    def check_T6(self):
        def judge(f, facts):
            if facts['unsafe']:
                return 'FAIL', ['%s: %s' % (f, x) for x in facts['unsafe']]
            return 'PASS', ['%s: none' % f]
        return self.ast_condition('T6', judge, 'Clang\'s AST of each implementation file (unit_ast.py\'s unsafe '
                                               'list)')

    def unit_definitions(self, where, params=()):
        """['file:line +[Container sel]'] of the method definitions in the
        unit's files that match where."""
        marks = ','.join('?' * len(self.unit))
        return ['%s:%d %s[%s %s]' % (f, line, '+' if is_cls else '-', container, sel)
                for f, line, is_cls, container, sel in self.con.execute(
                    'SELECT DISTINCT file, line, is_class_method, container_name, selector FROM objc_method WHERE '
                    'is_definition = 1 AND file IN (%s) AND (%s) ORDER BY file, line' % (marks, where),
                    tuple(self.unit) + tuple(params))]

    def check_T7(self):
        # In the unit's files, so that every class of a file counts.
        fail = ['defines %s' % x for x in self.unit_definitions(
            "(selector = 'dealloc' AND is_class_method = 0) OR (selector IN ('load', 'initialize') AND "
            "is_class_method = 1)")]
        fail += self.ast_function_hits(AST_STATE_FUNCTIONS)
        return self.from_light('T7', ('4b', '4e', '4f'), extra_fail=fail,
                               extra_ev=[] if fail else ['no -dealloc, +load or +initialize in the unit\'s files'])

    def check_T8(self):
        extra = []
        for cls in self.unit_classes():
            for name, f, line in self.con.execute('SELECT DISTINCT name, file, line FROM objc_class WHERE superclass '
                                                  '= ? ORDER BY file, line', (cls,)):
                if f not in self.unit_set:
                    extra.append('%s:%d declares the Objective-C subclass %s of %s (interop.md)' % (f, line, name, cls))
        marks = ','.join('?' * len(self.unit))
        for who, proto, f, line in self.con.execute(
                "SELECT DISTINCT class_or_category, protocol, file, line FROM objc_adoption WHERE file IN (%s) AND "
                "protocol IN ('NSCoding', 'NSSecureCoding') ORDER BY file, line" % marks, self.unit):
            extra.append('%s:%d %s adopts %s (archived)' % (f, line, who, proto))
        extra += ['defines %s (archived)' % x for x in self.unit_definitions(
            "selector IN ('initWithCoder:', 'encodeWithCoder:') AND is_class_method = 0")]
        # Core Data is stored state too.
        for c in self.c.resources.coredata:
            if c.kind == 'entity' and c.cls in set(self.unit_classes()) | {self.cls}:
                extra.append('%s:%d %s is the class of the Core Data entity %s' % (c.file, c.line, c.cls, c.entity))
        extra += ['%s:%d %s sends %s to %s (Core Data)' % (f, line, enc, sel, rtype)
                  for f, line, sel, rtype, enc in self.unit_sends() if receiver_class(rtype) in CORE_DATA_CLASSES]
        return self.from_light('T8', ('6', '7', '3c'), extra_fail=extra,
                               extra_ev=[] if extra else ['no Objective-C subclass outside the unit; nothing in the '
                                                          'unit\'s files adopts NSCoding or uses Core Data'])

    def check_T9(self):
        members, bridging, error = self.f.project()
        ev, statuses = [], []
        for f in self.impl:
            targets = collections.defaultdict(list)
            for (t,) in self.con.execute('SELECT DISTINCT target FROM tu WHERE main_file = ? ORDER BY target', (f,)):
                targets[t].append('code database')
            for t in members.get(f, ()):
                targets[t].append('project file')
            status, lines = targets_condition(targets, bridging, error)
            statuses.append(status)
            ev += ['%s: %s' % (f, x) for x in lines]
        return Condition('T9', self.db_status(worst(statuses), ev), ev,
                         'code database: the targets of the tu rows whose main file is an implementation file of the '
                         'unit; the project file %s: the targets whose Sources phase lists it, and each target\'s '
                         'SWIFT_OBJC_BRIDGING_HEADER (inventory.py\'s reading of the project)' % (
                             os.path.relpath(self.f.project_path, self.f.root)))

    def header_methods(self, headers):
        """({usr}, [selector]) of the Objective-C methods the unit's headers
        declare, whatever their container (a category declared in a class
        unit's header counts). The rows are found through decl_source, which
        names the units that recorded each header's declarations, because
        objc_method has no index on file."""
        heads = set(headers)
        tus = set()
        for h in headers:
            tus.update(tu for (tu,) in self.con.execute('SELECT DISTINCT tu FROM decl_source WHERE path = ?', (h,)))
        usrs, sels = set(), set()
        for part in ep.chunks(sorted(tus)):
            for usr, sel, f in self.con.execute(
                    'SELECT DISTINCT usr, selector, file FROM objc_method WHERE usr IS NOT NULL AND tu IN (%s)' %
                    ','.join('?' * len(part)), part):
                if f in heads:
                    usrs.add(usr)
                    sels.add(sel)
        return usrs, sorted(sels)

    def header_uses(self, headers):
        """{file: first evidence} of the files that use a declaration of the
        unit's headers, by the database: a send to an Objective-C method one
        of them declares (found through the selector, since send has no
        index on target_usr), a database reference to a class of the unit
        (Facts.users: sends, receiver types, ivar accesses, subclasses,
        categories), and an expansion of a macro one of them defines; and,
        by a text search as condition 2 makes, a file that names a class of
        the unit outside comments, strings, imports and @class lines. Swift
        files are left out: Swift sees a ported class without a header. C
        functions are check_T10's, since they need Clang's AST."""
        uses = {}
        heads = set(headers)

        def add(f, what):
            if f and not os.path.isabs(f) and f not in self.unit_set and not f.endswith('.swift'):
                uses.setdefault(f, what)
        usrs, sels = self.header_methods(headers)
        for part in ep.chunks(sels):
            for f, line, sel, usr in self.con.execute(
                    'SELECT DISTINCT file, line, selector, target_usr FROM send WHERE selector IN (%s) ORDER BY file, '
                    'line' % ','.join('?' * len(part)), part):
                if usr in usrs:
                    add(f, '%s:%d sends %s' % (f, line, sel))
        for cls in self.unit_classes():
            for f, what in self.f.users.get(cls, {}).items():
                add(f, what)
            for f, line in self.f.type_index([cls])[cls]:
                add(f, '%s:%d names %s (text search)' % (f, line, cls))
        for part in ep.chunks(self.header_macros(headers)):
            for f, line, name, def_file in self.con.execute(
                    'SELECT DISTINCT file, line, name, def_file FROM macro_expansion WHERE name IN (%s) ORDER BY file, '
                    'line' % ','.join('?' * len(part)), part):
                if def_file in heads:
                    add(f, '%s:%d expands the macro %s' % (f, line, name))
        return uses

    def header_macros(self, headers):
        """The names of the macros the unit's headers define."""
        return sorted(set(n for (n,) in self.con.execute('SELECT DISTINCT name FROM macro_def WHERE file IN (%s)' %
                                                         ','.join('?' * len(headers)), headers)))

    def header_functions(self, headers):
        """(names, problems): the C functions declared or defined at the top
        level of the header beside each implementation file, from Clang's
        AST (unit_ast.py's header_functions); problems names the files that
        could not be parsed."""
        names, problems = set(), []
        for f, facts in self.asts():
            if isinstance(facts, unit_ast.ASTError):
                problems.append('%s: the C functions its header declares are not known: %s' % (f, facts))
            elif os.path.splitext(f)[0] + '.h' in headers:
                names.update(facts.get('header_functions', ()))
        return sorted(names), problems

    def check_T10(self):
        headers = [f for f in self.unit if f.endswith('.h')]
        prefixes = self.f.reserved
        how = ('code database: tu_input rows (every file each compiled file reads, through any header) naming the '
               'unit\'s headers, and the main files of those units, against the prefixes of reserved.md; the uses of '
               'the headers\' declarations under those prefixes (sends to the methods they declare, references to the '
               'unit\'s classes, expansions of their macros, calls of the C functions they declare (names from '
               'Clang\'s AST, calls from function_ref or a text search of the reader); a text search for the class '
               'names). '
               'Protocols, typedefs, enums and extern constants the headers declare are not linked to their uses')
        if not headers or not prefixes:
            return Condition('T10', 'PASS', ['the unit has no header' if not headers else 'no path is reserved'], how)
        readers = collections.defaultdict(set)  # main file under a prefix: the unit's headers it reads
        reader_tus = collections.defaultdict(set)  # the same main file: its units
        for h in headers:
            for tu, main in self.con.execute('SELECT DISTINCT t.id, t.main_file FROM tu_input i JOIN tu t ON t.id = '
                                             'i.tu WHERE i.path = ? ORDER BY t.main_file', (h,)):
                if main not in self.unit_set and reserved_prefix([main], prefixes):
                    readers[main].add(h)
                    reader_tus[main].add(tu)
        fail, manual = collections.OrderedDict(), collections.OrderedDict()
        uses = self.header_uses(headers)
        if readers and not any(f in readers for f in uses):
            # A call of a C function the header declares. function_ref
            # records calls of inline and internal functions only, per unit
            # rather than per file, so a call made inside another of the
            # header's own functions is not counted for the reader; a call of
            # an extern function is found by a text search of the reader.
            functions, problems = self.header_functions(headers)
            for p in problems:
                manual.setdefault(p, p)
            names = set(functions)
            for main in sorted(readers) if names else ():
                tus = sorted(reader_tus[main])
                for callee, enclosing in self.con.execute(
                        'SELECT DISTINCT callee, enclosing_name FROM function_ref WHERE tu IN (%s) ORDER BY callee' %
                        ','.join('?' * len(tus)), tus):
                    if callee in names and enclosing not in names:
                        # function_ref has no file column: the call is in the
                        # reader or in a header the reader includes.
                        uses.setdefault(main, '%s: its unit calls the C function %s (in %s), in the file or in a '
                                              'header it includes' % (main, callee, enclosing))
                        break
                if main in uses:
                    continue
                text = _IMPORT_LINE.sub('', strip_comments(self.f.text(main, keep=False)))
                for m in _IDENTIFIER.finditer(text):
                    if m.group(0) in names:
                        uses.setdefault(main, '%s:%d names the C function %s (text search)' % (
                            main, text.count('\n', 0, m.start()) + 1, m.group(0)))
                        break
        for f in sorted(uses):
            prefix = reserved_prefix([f], prefixes)
            if not prefix:
                continue
            if f in readers:
                # When the port deletes the header, the file has to gain an
                # import of the generated Swift header (and possibly more for
                # a macro or a C function) to keep what it uses: an edit to a
                # reserved file that the unit's port would force.
                fail[f] = '%s, under %s, reads %s and uses it: %s' % (f, prefix, ', '.join(sorted(readers[f])),
                                                                     uses[f])
            elif f.endswith('.h'):
                manual[f] = ('%s, under %s, uses a declaration of the unit (%s); if it imports %s, a port that deletes '
                             'that header has to change it; read it' % (f, prefix, uses[f], ', '.join(headers)))
        # A file under a prefix whose rows are not current may read and use
        # the header now. Its text is searched for an import of the header
        # and for a name the header declares (a class of the unit, the first
        # keyword of a selector, a macro).
        stale = [f for f in self.f.stale_files if f not in self.unit_set and f not in fail and
                 reserved_prefix([f], prefixes)]
        if stale and not fail:
            imports = re.compile(r'[/"<](?:%s)[">]' % '|'.join(re.escape(os.path.basename(h)) for h in headers))
            tokens = set(self.unit_classes()) | set(self.header_macros(headers))
            tokens.update(sel.split(':')[0] for sel in self.header_methods(headers)[1])
            for f in stale:
                raw = self.f.text(f, keep=False)
                # The import is looked for in the import lines of the raw
                # text, since stripping comments and strings would also blank
                # the quoted name in #import "Foo.h".
                if not any(imports.search(line) for line in _IMPORT_LINE.findall(raw)):
                    continue
                named = sorted(tokens & set(_IDENTIFIER.findall(_IMPORT_LINE.sub('', strip_comments(raw)))))
                if named:
                    manual.setdefault(f, '%s, under %s, imports the header and names %s (text search), and its unit '
                                         'or module is not current' % (f, reserved_prefix([f], prefixes), named[0]))
        found = list(fail.values()) or list(manual.values())
        if len(found) > T10_EVIDENCE_MAX:
            found = found[:T10_EVIDENCE_MAX] + ['and %d more' % (len(found) - T10_EVIDENCE_MAX)]
        quiet = sorted(f for f in readers if f not in fail and f not in manual)
        if quiet:
            found.append('%d compiled file%s under a reserved prefix read%s %s but use%s nothing it declares that the '
                         'database links, so a port that deletes it changes at most their import lines, as '
                         'reserved.md allows: %s%s' % (
                             len(quiet), '' if len(quiet) == 1 else 's', 's' if len(quiet) == 1 else '',
                             ', '.join(headers), 's' if len(quiet) == 1 else '', ', '.join(quiet[:3]),
                             ' and %d more' % (len(quiet) - 3) if len(quiet) > 3 else ''))
        ev = found or ['no compiled file under a reserved prefix reads %s' % ', '.join(headers)]
        return Condition('T10', 'FAIL' if fail else 'MANUAL' if manual else 'PASS', ev, how)

    def unit_classes(self):
        """The classes whose non-category @implementation is in the unit's
        files (none for a category unit): a port moves every one."""
        if self.category:
            return []
        return sorted(c for c, fl in self.f.impls.items() if any(f in self.unit_set for f, _ in fl))

    def trivial(self, stop=False):
        """{id: Condition} of the trivial conditions in TRIVIAL_ORDER; with
        stop, nothing after the first that is not PASS."""
        out = collections.OrderedDict()
        self.body_lines = None
        for tid in TRIVIAL_ORDER:
            out[tid] = getattr(self, 'check_' + tid)()
            if stop and out[tid].status != 'PASS':
                break
        return out

    def run(self, stop_on_fail=False):
        """{id: Condition}, in LIST_ORDER; with stop_on_fail, nothing after
        the first FAIL."""
        out = {}
        for cid in LIST_ORDER:
            c = self.light(cid)
            out[cid] = c
            if stop_on_fail and c.status == 'FAIL':
                break
        return out


def condition_dicts(conditions, texts):
    return [collections.OrderedDict([('id', c.id), ('condition', texts[c.id]), ('status', c.status),
                                     ('evidence', c.evidence), ('how', c.how)]) for c in conditions]


def path_of(trivial, light_fails, category):
    if all(c.status == 'PASS' for c in trivial):
        return 'trivial'
    return 'full' if category or light_fails else 'light'


def path_and_status(trivial, light_fails, category, reserved):
    """(path, exit status) of a single unit; reserved is its reserved
    prefix or None, and a reserved unit takes no path whatever its
    conditions say."""
    if reserved:
        return 'reserved', EXIT_RESERVED
    path = path_of(trivial, light_fails, category)
    return path, (0 if path == 'trivial' else 1) if category else (1 if light_fails else 0)


def path_counts(units):
    """{path: number of units} for every path in PATHS."""
    return collections.OrderedDict((p, sum(1 for u in units if u['path'] == p)) for p in PATHS)


def qualify(facts, cls, callers_thread=None, db_base=None, stamp_dir=None, project=PROJECT):
    ch = Checker(facts, cls, callers_thread)
    trivial = ch.trivial()
    trivial = [trivial[tid] for tid in TRIVIAL_CONDITIONS]
    if ch.category:
        conditions = []
    else:
        found = ch.run()
        conditions = [found[cid] for cid in CONDITION_IDS]
    base = []
    if db_base is not None:
        reads = unit_reads(facts.con, ch.impl)
        classes = sorted(set([ch.cls]).union(*[facts.file_classes.get(f, ()) for f in ch.impl]))
        problems, summary, unparsed = db_base_problems(facts.root, db_base, ch.unit, reads, classes, stamp_dir,
                                                       project=project, members=unit_members(ch))
        # The unit's own rows go out of date when a file its compiles read
        # changes, on disk and so also while the change is uncommitted. When
        # the only such changes are uncommitted, so is the cause.
        overlap = [p for p in problems if OVERLAP_MARK in p]
        own_cause_uncommitted = bool(overlap) and all(p.endswith(UNCOMMITTED) for p in overlap)
        problems += ['%s is not current in the database: %s%s' % (f, ', '.join(st),
                                                                  UNCOMMITTED if own_cause_uncommitted else '')
                     for f in ch.impl for st in [facts.unit_state.get(f, ['NOT IN THE COMPILE DATABASE'])]
                     if any(x != codedb.CURRENT for x in st)]
        conditions = [db_base_manual(c, unparsed) for c in conditions]
        trivial = [db_base_manual(c, unparsed) for c in trivial]
        base = [('db_base', collections.OrderedDict([('base', db_base), ('summary', summary),
                                                     ('reads', reads), ('unparsed', unparsed),
                                                     ('problems', problems),
                                                     ('temporary', db_base_refusal_is_temporary(problems))]))]
    fails = any(c.status == 'FAIL' for c in conditions)
    path, status = path_and_status(trivial, fails, ch.category, ch.reserved)
    if base and base[0][1]['problems'] and not ch.reserved:
        status = EXIT_DB_BEHIND
    return collections.OrderedDict([
        ('class', cls), ('unit_files', ch.unit), ('implementation_lines', ch.impl_lines),
        ('body_lines', ch.body_lines), ('path', path), ('reserved', ch.reserved),
    ] + list(incompleteness(facts.census).items()) + base + [
        ('conditions', condition_dicts(conditions, CONDITIONS)),
        ('requires', required_ids(conditions)),
        ('trivial_conditions', condition_dicts(trivial, TRIVIAL_CONDITIONS)),
        ('exit_status', status),
    ])


def unit_members(ch):
    """The names through which code can use the unit without naming its
    class: the keywords of its classes' selectors, and their properties and
    instance variables (with and without the leading underscore), less
    DB_BASE_COMMON_MEMBERS."""
    names = set()
    classes = ch.unit_classes() or [ch.cls]
    for cls in classes:
        methods = ch.methods() if ch.category else ch.c.class_methods(cls)
        for _, sel in methods:
            names.update(x for x in sel.split(':') if x)
        for (name,) in ch.con.execute('SELECT DISTINCT name FROM objc_property WHERE class_name = ?', (cls,)):
            names.add(name)
        for (name,) in ch.con.execute('SELECT DISTINCT name FROM objc_ivar WHERE class_name = ?', (cls,)):
            names.update([name, name.lstrip('_')])
    return sorted(n for n in names if n and n not in DB_BASE_COMMON_MEMBERS)


def _is_hot_file(path):
    """Whether path is per-frame or per-token code, as condition 6 judges
    its users: under inventory.HOT_PATH_DIRS or named PTYTextView*."""
    return path.startswith(inventory.HOT_PATH_DIRS) or os.path.basename(path).startswith(HOT_SENDER_PREFIXES)


def db_base_manual(condition, unparsed):
    """condition, made MANUAL with the reason when it PASSes and unparsed
    lists files the database has not read as they now are that may use the
    unit: for DB_BASE_USE_CONDITIONS any such file, for
    DB_BASE_HOT_CONDITIONS a hot one."""
    if condition.status not in ('PASS', REQUIRES) or not unparsed:
        return condition
    if condition.id in DB_BASE_USE_CONDITIONS:
        listed = unparsed
    elif condition.id in DB_BASE_HOT_CONDITIONS:
        listed = [u for u in unparsed if _is_hot_file(u.rsplit(' (', 1)[0])]
    else:
        listed = []
    if not listed:
        return condition
    ev = list(condition.evidence) + ['files changed since the database was refreshed may use the unit, and the '
                                     'database has not read them as they are now; read them:']
    ev += ['  %s' % u for u in listed]
    return condition._replace(status='MANUAL', evidence=ev)


def unit_reads(con, impl):
    """The repository files (relative paths) that the compiles of the
    implementation files impl read, through any header: tu_input rows."""
    if not impl:
        return []
    rows = con.execute('SELECT DISTINCT i.path FROM tu_input i JOIN tu t ON t.id = i.tu WHERE t.main_file IN (%s) '
                       'ORDER BY i.path' % ','.join('?' * len(impl)), list(impl)).fetchall()
    return [r[0] for r in rows if r[0] and not os.path.isabs(r[0])]


def _git(root, *args):
    """(exit status, standard output) of git in root. Optional locks are off,
    so asking never takes the index lock a concurrent git command needs."""
    env = dict(os.environ, GIT_OPTIONAL_LOCKS='0')
    proc = subprocess.run(['git', '-C', root] + list(args), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          universal_newlines=True, env=env)
    return proc.returncode, proc.stdout


def _is_document(path):
    return path.startswith(DOCUMENT_PREFIXES)


def _is_not_app_source(path):
    """Whether a commit may change path and still leave the database valid
    for --db-base: a document, a file under a test folder (compiled, if at
    all, only into the test bundles, never into the app), a string catalog
    (no code is generated from one), or one of the migration's tools that
    does not build the database. Anything else, the project file included,
    is app source here."""
    if path.startswith(MIGRATION_TOOLS) and not path.startswith(DB_BUILDER_PATHS):
        return True
    return _is_document(path) or path.startswith(TEST_LIKE_DIRS) or path.endswith(NOT_APP_SOURCE_EXTENSIONS)


def _names_file(line, name):
    """Whether a project file line names the file whose last path component
    is name, as a whole name (QU.m is not named by MyQU.m or QU.mm)."""
    return re.search(r'(?<![\w.+-])%s(?![\w.+-])' % re.escape(name), line) is not None


def db_base_problems(root, base, unit_files, reads, classes, stamp_dir, project=PROJECT, members=()):
    """([problem], summary, [unparsed]): why the database, current with the
    commit base, cannot be trusted for the unit (no problem: it can); one line
    saying what was checked; and the files changed since base that the
    database has not read as they now are and that may use the unit (every
    added or modified Swift file, and every added or modified Objective-C, C
    or C++ file whose text names one of classes or members), each with why.
    The checks are those of --db-base in this file's header."""
    problems = []
    status, top = _git(root, 'rev-parse', '--show-toplevel')
    if status != 0 or os.path.realpath(top.strip()) != os.path.realpath(root):
        return ['%s is not the top of a git checkout' % root], 'not checked', []
    status, out = _git(root, 'rev-parse', '--verify', '--quiet', '%s^{commit}' % base)
    if status != 0:
        return ['%s does not name a commit' % base], 'not checked', []
    base_sha = out.strip()
    status, out = _git(root, 'rev-parse', 'HEAD')
    head = out.strip()
    if _git(root, 'merge-base', '--is-ancestor', base_sha, head)[0] != 0:
        return ['%s is not an ancestor of HEAD %s' % (base, head)], 'not checked', []

    # The stamp of the last successful refresh, beside the database.
    stamp = os.path.join(stamp_dir, 'refresh.stamp')
    try:
        with open(stamp) as f:
            lines = f.read().splitlines()
    except OSError as e:
        problems.append('cannot read %s: %s' % (stamp, e.strerror))
        lines = None
    if lines is not None:
        recorded = [x[len('commit='):] for x in lines if x.startswith('commit=')]
        if recorded != [base_sha]:
            problems.append('%s records commit %s, not %s' % (stamp, ', '.join(recorded) or 'none', base_sha))
        # A dirty line is "dirty=CONTENT PATH". Documents edited during the
        # refresh (claims.md, bug files) are recorded too, but neither the
        # build nor the database reads them, so only code counts here.
        dirty = [x[len('dirty='):] for x in lines if x.startswith('dirty=')]
        dirty = [x for x in dirty if not _is_document(x.split(' ', 1)[-1])]
        if dirty:
            problems.append('%s describes a tree with uncommitted code (%d dirty lines, first: %s)' % (
                stamp, len(dirty), dirty[0]))
    incomplete = os.path.join(stamp_dir, 'refresh.incomplete')
    if os.path.exists(incomplete):
        problems.append('%s exists: a refresh started after the stamp and did not succeed' % incomplete)

    # Each commit after the base: documents only, no app source at all, or a
    # port. With --no-renames a renamed file is listed under both its old
    # and its new path, so both are judged.
    _, out = _git(root, 'rev-list', '--reverse', '--parents', '%s..%s' % (base_sha, head))
    commits = [x.split() for x in out.splitlines() if x.strip()]
    tolerated = []
    for c in commits:
        sha, parents = c[0], c[1:]
        if len(parents) != 1:
            problems.append('commit %s is a merge' % sha[:12])
            continue
        _, files = _git(root, 'diff-tree', '--no-commit-id', '--name-only', '-r', '--no-renames', sha)
        files = [f for f in files.splitlines() if f]
        if all(_is_document(f) for f in files):
            continue
        _, message = _git(root, 'log', '-1', '--format=%B', sha)
        subject = message.strip().split('\n')[0]
        if all(_is_not_app_source(f) for f in files):
            tolerated.append('“%s”' % subject)
            continue
        kinds = [m.group(2) for m in (_SWIFT_PORT_TRAILER.match(x.strip()) for x in message.splitlines()) if m]
        if not kinds:
            problems.append('commit %s (%s) changes code and has no Swift-Port trailer' % (sha[:12], subject))
        elif any(k != 'port' for k in kinds):
            problems.append('commit %s (%s) is not only a port: kind=%s' % (
                sha[:12], subject, ', kind='.join(sorted(set(k for k in kinds if k != 'port')))))

    # Two change sets are checked the same way: the commits since the base,
    # and the uncommitted change in the working tree (tracked changes, staged
    # or not, and untracked files that are not ignored), which is where the
    # orchestrator holds a collected unit through its review and gate. A
    # problem that comes only from the second ends with UNCOMMITTED: it is
    # decided when that change is committed (then usually refused for the
    # same reason, without the mark) or put away (then gone), and until then
    # it is no reason to refresh the database.
    def names(*args):
        return set(x for x in _git(root, *args)[1].splitlines() if x and not _is_document(x))
    committed = names('diff', '--name-only', '--no-renames', base_sha, head)
    untracked = names('ls-files', '--others', '--exclude-standard')
    uncommitted = names('diff', '--name-only', '--no-renames', 'HEAD') | untracked
    added = {
        False: names('diff', '--name-only', '--no-renames', '--diff-filter=A', base_sha, head),
        True: names('diff', '--name-only', '--no-renames', '--diff-filter=A', 'HEAD') | untracked,
    }
    changed = committed | uncommitted

    def mark(text, only_uncommitted):
        return text + UNCOMMITTED if only_uncommitted else text

    # A port adds Swift and deletes Objective-C; new Objective-C, C or C++
    # outside the test folders belongs to some other kind of change.
    for is_uncommitted in (False, True):
        for f in sorted(added[is_uncommitted]):
            if f.endswith(C_FAMILY_EXTENSIONS) and not f.startswith(DB_BASE_NOT_APP_DIRS):
                problems.append(mark('%s is a new Objective-C, C or C++ file outside the test and tool folders, so '
                                     'the change '
                                     'adding it is not the change set of a port' % f, is_uncommitted))

    # The changed files, against the unit and what it reads.
    unit_set, read_set = set(unit_files), set(reads)
    for f in sorted(changed & (unit_set | read_set)):
        problems.append(mark(('%s' + OVERLAP_MARK + '%s, and it is %s') % (
            f, base_sha[:12], 'one of the unit\'s files' if f in unit_set else 'read by the unit\'s compiles'),
            f not in committed))

    # The unit's entries in the project file.
    if project in changed:
        unit_names = sorted(set(os.path.basename(f) for f in unit_files))

        def entries(text):
            if text is None:
                return None
            return dict((n, [x.strip() for x in text.splitlines() if _names_file(x, n)]) for n in unit_names)

        def at(rev):
            status, text = _git(root, 'show', '%s:%s' % (rev, project))
            return text if status == 0 else None
        try:
            with open(os.path.join(root, project), errors='replace') as fh:
                now = fh.read()
        except OSError:
            now = None
        before, after, current = entries(at(base_sha)), entries(at(head)), entries(now)
        if before is None or after is None or current is None:
            problems.append('%s cannot be read at %s, at HEAD and in the working tree' % (project, base_sha[:12]))
        else:
            for n in unit_names:
                if before[n] != after[n]:
                    problems.append('%s: the lines naming %s changed since %s' % (project, n, base_sha[:12]))
                elif after[n] != current[n]:
                    problems.append(mark('%s: the lines naming %s changed' % (project, n), True))

    # Objective-C, C and C++ lines added since the base that name a class of
    # the unit: committed ones, then uncommitted ones (an untracked file's
    # every line is added).
    if classes:
        pattern = re.compile(r'\b(?:%s)\b' % '|'.join(re.escape(c) for c in classes))

        def scan(lines, is_uncommitted):
            for f, line in lines:
                m = pattern.search(line)
                if m:
                    problems.append(mark('%s gained a line naming %s, which the database has not seen: %s' % (
                        f, m.group(0), line.strip()), is_uncommitted))
        c_committed = sorted(f for f in committed if f.endswith(C_FAMILY_EXTENSIONS))
        scan(_added_lines(root, [base_sha, head], c_committed), False)
        c_tracked = sorted(f for f in uncommitted - untracked if f.endswith(C_FAMILY_EXTENSIONS))
        scan(_added_lines(root, ['HEAD'], c_tracked), True)
        for f in sorted(x for x in untracked if x.endswith(C_FAMILY_EXTENSIONS)):
            try:
                with open(os.path.join(root, f), errors='replace') as fh:
                    scan([(f, x) for x in fh.read().splitlines()], True)
            except OSError:
                problems.append(mark('%s cannot be read' % f, True))

    # Files the database has not read as they now are. Swift is listed
    # whenever it changed: Swift names an Objective-C method differently
    # (needless words are dropped, NS_SWIFT_NAME renames), so a search for the
    # unit's names cannot show that a Swift file does not use it.
    unparsed = []
    present = names('diff', '--name-only', '--no-renames', '--diff-filter=AM', base_sha) | untracked
    tokens = set(classes) | set(members)
    for f in sorted(x for x in present if not x.startswith('tools/')):
        if f.endswith('.swift'):
            unparsed.append('%s (Swift, added or changed)' % f)
        elif f.endswith(C_FAMILY_EXTENSIONS) and tokens:
            try:
                with open(os.path.join(root, f), errors='replace') as fh:
                    found = sorted(tokens.intersection(_IDENT.findall(fh.read())))
            except OSError:
                found = ['(unreadable)']
            if found:
                unparsed.append('%s (added or changed; names %s)' % (f, ', '.join(found[:5]) + (
                    ' and %d more' % (len(found) - 5) if len(found) > 5 else '')))

    summary = '%d commits after %s, %d files changed (%d of them uncommitted)' % (
        len(commits), base_sha[:12], len(changed), len(uncommitted - committed))
    if tolerated:
        summary += '; the database is older than %d commit%s that change%s no app source: %s' % (
            len(tolerated), '' if len(tolerated) == 1 else 's', 's' if len(tolerated) == 1 else '',
            ', '.join(tolerated))
    return problems, summary, unparsed


def _added_lines(root, revs, files):
    """[(file, text)] of the lines `git diff REVS -- FILES` adds."""
    if not files:
        return []
    _, diff = _git(root, 'diff', '--no-renames', '--no-color', '--unified=0', *(list(revs) + ['--'] + list(files)))
    out, current = [], None
    for line in diff.splitlines():
        if line.startswith('+++ '):
            current = line[6:] if line.startswith('+++ b/') else None
        elif line.startswith('+') and current:
            out.append((current, line[1:]))
    return out


def db_base_refusal_is_temporary(problems):
    """Whether every one of problems comes only from the uncommitted change.
    Such a refusal is decided when that change is committed (it is then
    usually refused for the same reason) or put away, and until then it is
    no reason to refresh the database."""
    return bool(problems) and all(p.endswith(UNCOMMITTED) for p in problems)


def incompleteness(census):
    """Why the answers may be incomplete (the runtime method lists are not
    used here), under three keys: database_incomplete, every line;
    database_rows_incomplete, the lines about the database's own rows (the
    Objective-C units, the compile database's coverage, the Swift
    modules), which refreshing the database makes current; and
    registry_or_resources_incomplete, the lines about the reflective-site
    registry and the resource files, which a refresh of the database
    cannot change."""
    rows = census.objc_incomplete() + census.swift_incomplete()
    other = census.registry_incomplete() + ['INCOMPLETE: %s: %s' % p for p in census.resources.problems]
    return collections.OrderedDict([('database_incomplete', rows + other), ('database_rows_incomplete', rows),
                                    ('registry_or_resources_incomplete', other)])


def database_incomplete(census):
    """Every line of incompleteness(census)."""
    return incompleteness(census)['database_incomplete']


def list_classes(facts):
    """Every class with a non-category @implementation under sources/
    (generated files left out) that no condition FAILs, sorted by size."""
    census = facts.census
    classes = sorted(c for c, fl in facts.impls.items() if any(
        f.startswith('sources/') and not census.is_generated(f) for f, _ in fl))
    sels = set()
    for c in classes:
        sels.update(sel for _, sel in census.class_methods(c))
    census.prepare_whole_tree(sels)
    facts.string_literals(classes)
    facts.type_index(classes)
    out = []
    reserved = []
    for c in classes:
        try:
            ch = Checker(facts, c)
        except QualifyError:
            continue
        if ch.reserved:
            reserved.append(collections.OrderedDict([('class', c), ('file', ch.impl[0]), ('reserved', ch.reserved)]))
            continue
        found = ch.run(stop_on_fail=True)
        if any(x.status == 'FAIL' for x in found.values()):
            continue
        manual = sorted(cid for cid, x in found.items() if x.status == 'MANUAL' and cid != '5c')
        required = sorted(required_ids(found.values()))
        out.append(collections.OrderedDict([('class', c), ('file', ch.impl[0]), ('lines', ch.impl_lines),
                                            ('users', len(ch.counted_users)), ('manual', manual),
                                            ('requires', required)]))
    out.sort(key=lambda d: (d['lines'], d['class']))
    return collections.OrderedDict([('considered', len(classes)), ('qualifying', len(out)),
                                    ('reserved', len(reserved)),
                                    ] + list(incompleteness(census).items()) + [('classes', out),
                                    ('reserved_classes', reserved), ('exit_status', 0)])


def classify(facts):
    """Every class unit --list considers, and every category unit under
    sources/ whose file belongs to no class unit, with its path."""
    census = facts.census
    classes = sorted(c for c, fl in facts.impls.items() if any(
        f.startswith('sources/') and not census.is_generated(f) for f, _ in fl))
    covered = {}  # category file inside a class unit: that class
    for c in classes:
        try:
            impl = facts.unit(c)[0]
        except QualifyError:
            continue
        mains = set(f for f, _ in facts.impls[c])
        for f in impl:
            if f not in mains:
                covered.setdefault(f, c)
    cats = sorted(set('%s(%s)' % (c, cat) for c, cl in facts.categories.items() for cat, f in cl
                      if f.startswith('sources/') and not census.is_generated(f)
                      and not any(f == g for g, _ in facts.impls.get(c, ()))))
    sels = set()
    for c in classes:
        sels.update(sel for _, sel in census.class_methods(c))
    census.prepare_whole_tree(sels)
    facts.string_literals(classes)
    facts.type_index(classes)
    out = []
    seen_files = {}
    for name in classes + cats:
        try:
            ch = Checker(facts, name)
        except QualifyError:
            continue
        main = ch.impl[0] if ch.category else min(f for f, _ in facts.impls[ch.cls])
        if main in seen_files:
            # Another class of a file already classified: one unit per file,
            # reserved when any of its classes is.
            row = seen_files[main]
            row['classes'].append(name)
            if ch.reserved and not row['reserved']:
                row.update([('path', 'reserved'), ('reserved', ch.reserved), ('body_lines', None),
                            ('not_trivial_because', []), ('stop_status', None)])
            continue
        if ch.reserved:
            # Not to be ported: none of its checks is run.
            path, blocked, body_lines, stop_status = 'reserved', [], None, None
        else:
            trivial = ch.trivial(stop=True)
            blocked = [t for t, c in trivial.items() if c.status != 'PASS']
            if blocked:
                fails = bool(ch.category) or any(x.status == 'FAIL' for x in ch.run(stop_on_fail=True).values())
                path = 'full' if fails else 'light'
            else:
                path = 'trivial'
            body_lines = ch.body_lines
            stop_status = trivial[blocked[0]].status if blocked else None
        part_of = covered.get(main) if ch.category else None
        out.append(collections.OrderedDict([('unit', name), ('classes', [name]), ('file', main), ('path', path),
                                            ('reserved', ch.reserved), ('part_of', part_of),
                                            ('body_lines', body_lines), ('implementation_lines', ch.impl_lines),
                                            ('not_trivial_because', blocked[:1]),
                                            ('stop_status', stop_status)]))
        seen_files[main] = out[-1]
    implementation_files = set(f for fl in facts.impls.values() for f, _ in fl)
    implementation_files.update(f for cl in facts.categories.values() for _, f in cl)
    unmatched = unmatched_prefixes(sorted(implementation_files), facts.reserved)
    counts = path_counts([u for u in out if not u['part_of']])
    split_counts = path_counts([u for u in out if u['part_of']])
    out.sort(key=lambda u: (PATHS.index(u['path']), u['body_lines'] or 0, u['implementation_lines'], u['unit']))
    return collections.OrderedDict([('units', sum(counts.values())), ('counts', counts),
                                    ('split_counts', split_counts),
                                    ] + list(incompleteness(census).items()) + [('reserved_unmatched', unmatched),
                                    ('classified', out),
                                    ('exit_status', 0)])


def write_classify(d, out):
    out.write('Paths of %d units under sources/ (lifecycle.md section 3): %s\n' % (
        d['units'], ', '.join('%s %d' % kv for kv in d['counts'].items())))
    out.write('Categories in files named for their class, which are part of the class\'s unit and may also move '
              'alone: %s\n' % ', '.join('%s %d' % kv for kv in d['split_counts'].items()))
    out.write('(light means no light condition FAILs; each MANUAL is still settled by reading)\n')
    if 'reserved' in d['counts']:
        out.write('(reserved means under a path prefix of docs/swift-migration/reserved.md, named after the file: '
                  'not to be ported on any path)\n')
    for p in d.get('reserved_unmatched', []):
        out.write('WARN: the reserved prefix %s in docs/swift-migration/reserved.md matches no implementation file '
                  '(a typo, the wrong case or a renamed directory?), so it reserves nothing\n' % p)
    for line in d['database_incomplete']:
        out.write(line + '\n')
    out.write('%-8s %5s %5s  %-50s  %-4s  %s\n' % ('path', 'body', 'lines', 'unit', 'stop', 'file'))
    for u in d['classified']:
        out.write('%-8s %5s %5d  %-50s  %-4s  %s%s\n' % (
            u['path'], '-' if u['body_lines'] is None else u['body_lines'], u['implementation_lines'],
            ', '.join(u['classes']) + (' (in %s\'s unit)' % u['part_of'] if u['part_of'] else ''),
            ','.join(u['not_trivial_because']) or '-', u['file'],
            '  (reserved: %s)' % u['reserved'] if u.get('reserved') else ''))


def write_conditions(conditions, out):
    for c in conditions:
        out.write('\n%-7s %-4s %s\n' % (c['status'], c['id'], c['condition']))
        for e in c['evidence']:
            out.write('             %s\n' % e)
        out.write('             how: %s\n' % c['how'])


def write_text(d, out):
    out.write('Qualifying checks (lifecycle.md section 3) for %s\n' % d['class'])
    out.write('Unit: %s (%d implementation lines, %s body lines)\n' % (
        ' '.join(d['unit_files']), d['implementation_lines'],
        'unmeasured' if d['body_lines'] is None else d['body_lines']))
    for line in d['database_incomplete']:
        out.write(line + '\n')
    base = d.get('db_base')
    if base and base['problems'] and base.get('temporary'):
        out.write('Database: REFUSED for now with --db-base %s (%s), only because of the uncommitted change: '
                  'wait for it to be committed or put away, then qualify again, and if it is still refused, '
                  'handle it as no answer; until then this is no reason to refresh the database:\n' % (
                      base['base'], base['summary']))
        for p in base['problems']:
            out.write('  %s\n' % p)
    elif base and base['problems']:
        out.write('Database: REFUSED for this unit with --db-base %s (%s); refresh it first:\n' % (
            base['base'], base['summary']))
        for p in base['problems']:
            out.write('  %s\n' % p)
    elif base:
        out.write('Database: current with %s, and HEAD is ahead of it only by ports, documents and commits that '
                  'change no app source, which leave this unit\'s files, the files it reads and its project entries '
                  'alone (%s).\n' % (base['base'],
                                                                                              base['summary']))
        if base['unparsed']:
            out.write('Files changed since then may use the unit and are not in the database as they are now, so '
                      'conditions %s are MANUAL rather than PASS: %d files (listed under those conditions).\n' % (
                          ', '.join(DB_BASE_USE_CONDITIONS), len(base['unparsed'])))
    out.write('\nTrivial path:\n')
    write_conditions(d['trivial_conditions'], out)
    if d['conditions']:
        out.write('\nLight path:\n')
        write_conditions(d['conditions'], out)
    else:
        out.write('\nLight path: not evaluated for a category unit (trivial or full).\n')
    fails = [c['id'] for c in d['conditions'] if c['status'] == 'FAIL']
    manual = [c['id'] for c in d['conditions'] if c['status'] == 'MANUAL']
    required = required_ids(d['conditions'])
    not_trivial = [c['id'] for c in d['trivial_conditions'] if c['status'] != 'PASS']
    if d.get('reserved'):
        out.write('\nPath: reserved (%s: not to be ported; docs/swift-migration/reserved.md).\n' % d['reserved'])
    else:
        out.write('\nPath: %s%s%s.\n' % (
            d['path'], ' (not trivial: %s)' % ', '.join(not_trivial) if not_trivial else '',
            '; requires: %s' % ', '.join(required) if required and d['path'] != 'full' else ''))
    refused = ' The database was refused for this unit (see "Database" above): refresh it, then qualify again.' if (
        d['exit_status'] == EXIT_DB_BEHIND) else ''
    if d['conditions']:
        verdict = 'FAIL: ' + ', '.join(fails) if fails else 'no condition FAILs'
        out.write('Result: %s; MANUAL: %s; REQUIRES: %s. Exit %d.%s\n' % (
            verdict, ', '.join(manual) or 'none', ', '.join(required) or 'none', d['exit_status'], refused))
    else:
        out.write('Exit %d.%s\n' % (d['exit_status'], refused))


def write_list(d, out):
    out.write('Classes under sources/ that no automatic condition FAILs, by implementation size: %d of %d%s\n' % (
        d['qualifying'], d['considered'],
        '; %d reserved, listed after the table' % d['reserved'] if d.get('reserved') else ''))
    out.write('(every one needs 5c, the callers\' thread, answered by a person; "manual" lists the other conditions '
              'a person must still read, and "requires" the conditions whose named check the author performs)\n')
    for line in d['database_incomplete']:
        out.write(line + '\n')
    out.write('%6s  %-5s  %-50s  %-8s  %-8s  %s\n' % ('lines', 'users', 'class', 'manual', 'requires', 'file'))
    for c in d['classes']:
        out.write('%6d  %-5d  %-50s  %-8s  %-8s  %s\n' % (c['lines'], c['users'], c['class'],
                                                          ','.join(c['manual']) or '-',
                                                          ','.join(c.get('requires', [])) or '-', c['file']))
    if d.get('reserved_classes'):
        out.write('\nReserved, not to be ported on any path (docs/swift-migration/reserved.md): %d\n' %
                  len(d['reserved_classes']))
        out.write('%-50s  %-20s  %s\n' % ('class', 'prefix', 'file'))
        for c in d['reserved_classes']:
            out.write('%-50s  %-20s  %s\n' % (c['class'], c['reserved'], c['file']))


def build_parser():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('--root', default=os.path.abspath(os.path.join(HERE, '..', '..')))
    for opt in ('--db', '--cdb', '--fragments', '--extractor', '--swift-work', '--swift-reader', '--registry',
                '--hot-paths', '--reserved', '--project'):
        p.add_argument(opt)
    p.add_argument('--json', action='store_true')
    p.add_argument('--clang', help='the clang for the AST checks (default: upstream clang 22, as unit_ast.py finds it)')
    p.add_argument('--list', action='store_true', help='every class under sources/ with no FAIL, by size')
    p.add_argument('--classify', action='store_true', help='the path of every unit under sources/')
    p.add_argument('--callers-thread', metavar='TEXT', help='a person\'s answer to condition 5c')
    p.add_argument('--db-base', metavar='COMMIT', help='the commit the database is current with: qualify from a '
                   'database behind HEAD only by ports that leave the unit alone, documents and commits that '
                   'change no app source (tests, string catalogs, the migration\'s tools other than those that '
                   'build the database); exit 16 otherwise')
    p.add_argument('cls', metavar='CLASS', nargs='?')
    return p


def main(argv=None, out=None):
    out = out or sys.stdout
    args = build_parser().parse_args(sys.argv[1:] if argv is None else argv)
    if int(bool(args.list)) + int(bool(args.classify)) + int(bool(args.cls)) != 1:
        print('qualify_unit: error: give a CLASS, --list or --classify', file=sys.stderr)
        return 2
    if args.db_base is not None and not args.cls:
        print('qualify_unit: error: --db-base is given with a CLASS only', file=sys.stderr)
        return 2
    try:
        paths = codedb.Paths(args.root, db=args.db, cdb=args.cdb, fragments=args.fragments, extractor=args.extractor,
                             swift_reader=args.swift_reader, swift_work=args.swift_work)
        census = ep.Census(paths, registry_path=args.registry)
        try:
            facts = Facts(census, args.hot_paths, clang=args.clang, reserved_path=args.reserved,
                          project_path=args.project)
            if args.list:
                d = list_classes(facts)
            elif args.classify:
                d = classify(facts)
            else:
                project = PROJECT
                if args.project:
                    project = os.path.relpath(os.path.abspath(args.project), os.path.abspath(args.root))
                d = qualify(facts, args.cls, args.callers_thread, db_base=args.db_base,
                            stamp_dir=os.path.dirname(os.path.abspath(paths.db)), project=project)
        finally:
            census.close()
    except (QualifyError, ep.CensusError, codedb.CodeDBError, sqlite3.Error, OSError) as e:
        print('qualify_unit: error: %s' % e, file=sys.stderr)
        return 2
    if args.json:
        json.dump(d, out, indent=1)
        out.write('\n')
    elif args.list:
        write_list(d, out)
    elif args.classify:
        write_classify(d, out)
    else:
        write_text(d, out)
    return d['exit_status']


if __name__ == '__main__':
    sys.exit(main())
