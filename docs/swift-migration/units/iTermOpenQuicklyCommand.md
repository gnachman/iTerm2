# iTermOpenQuicklyCommand (full path)

Unit: sources/OpenQuickly/iTermOpenQuicklyCommands.{h,m}, 323 implementation lines (197 body
lines): the protocol iTermOpenQuicklyCommand, the base class iTermOpenQuicklyCommand and 12
subclasses (ActionCommand, BookmarkCommand, ColorPresetCommand, CreateTabCommand,
InTabsWindowArrangementCommand, NoCommand, ScriptCommand, SearchSessionsCommand,
SearchWindowsCommand, SnippetCommand, SwitchProfileCommand, WindowArrangementCommand).

## Why the full path

qualify_unit.py (run with `--db-base 96ddb8256`; the tool refused that database because it was
21 commits behind, none of them touching this unit) printed `Path: full`:

```
FAIL    T1   The method and function bodies total at most 50 lines (Clang's AST).
FAIL    T2   No instance variable, property with storage, or static or global variable that is not const.
PASS    T3   No lock, dispatch queue, thread API or timer (5a and 5b).
FAIL    T4   Compiled with ARC, or nothing in it that ARC changes or rejects.
PASS    T5   No C++ (4a).
FAIL    T6   No C pointer or C array.
FAIL    T7   No +load, +initialize, associated object, swizzling or -dealloc.
FAIL    T8   Nothing that forces the full path: hot path (6), stored state (7, 3c, NSCoding, Core Data), an Objective-C subclass.
PASS    T9   Compiled in one target, which has a Swift bridging header (the code database and the project file).
PASS    T10  No Objective-C file under a reserved path prefix reads the unit's header, directly or through another header, and uses what it declares (the code database).
PASS    1    The unit's implementation is 500 lines or fewer.
MANUAL  2    Three or fewer files outside the unit use it (code database). The bridging header and the unit's own tests do not count.
PASS    3a   No class in it is named in a xib or a storyboard.
PASS    3b   No class in it is named in the sdef, a property list or a Core Data model.
PASS    3c   No class in it is named in an archive.
MANUAL  3d   No class in it is named in the reflective-site registry, and it has no reflective site.
MANUAL  3e   No class in it is named in a key-value coding or observing site.
MANUAL  3f   The entry-point census finds nothing but ordinary sends.
PASS    4a-4f  No C++, +load, +initialize, -dealloc beyond releases, atomic property, associated object, swizzling.
MANUAL  4g   No instance variable of it is accessed from outside the unit (Swift cannot express a public ivar).
PASS    5a   It takes no lock.
PASS    5b   It uses no dispatch queue and no thread API.
MANUAL  5c   Every caller is on one known thread.
PASS    6    It is not on the hot-path list (performance.md section 2).
FAIL    7    It stores nothing in user defaults, a profile, an arrangement or a file.
             defines -supportsOpenArrangement: (an arrangement)
```

The unit takes the full path for two reasons:

- **FAIL 7, a false positive that is not overridden.** The evidence is a text match of
  "rrangement" in the selector `supportsOpenArrangement:`. That method returns a Boolean and
  writes a caller's BOOL; nothing in the unit touches user defaults, a profile, an
  arrangement, a file or an archive (the .m calls only NSLocalizedStringWithDefaultValue,
  stringWithFormat: and its own methods). A FAIL is never overridden (lifecycle.md section 3).
- **T4: the .m is compiled without ARC**, in iTerm2Shared, and its -dealloc releases `_text`.
  arc.md asks for an `arc` commit before the port.

## The MANUAL conditions, settled by reading

- **2 (users).** One file outside the unit: sources/OpenQuickly/iTermOpenQuicklyModel.m. A text
  search of sources/, ModernTests/, the xibs, plists, the sdef and the project file for every
  class name, the protocol name and the header name finds nothing else. The tool also lists
  files changed since its database that send `command` or `text`; those sends go to other
  classes that use the same common selectors. No other file can hold one of these objects: the model makes a command in
  -commandForQuery: and keeps it only in a local of -updateWithQuery:.
- **3d (registry, reflective sites).** reflective-sites.md names none of the classes; the .m has
  no performSelector, NSClassFromString, valueForKey: or runtime call.
- **3e (KVC, KVO).** No key path, binding or observer names `text` on these classes (text
  search of the model and the xibs of Open Quickly).
- **3f (entry points).** The model reaches the classes only by ordinary sends: `[X class]` in
  -commands, then +command, +tipTitle, +tipDetail and +alloc sent to a `Class`, -init,
  -setText:, -text and the 13 supports methods sent to `id<iTermOpenQuicklyCommand>`. The
  sends through `Class` are dynamic (objc_msgSend on the class object), so the class methods
  must stay Objective-C class methods and overridable.
- **4g (ivars).** `_text` is used only in the .m (@synthesize and -dealloc).
- **5c (thread).** Main thread only: -[iTermOpenQuicklyModel updateWithQuery:] and
  -addTipsToItems: run from iTermOpenQuicklyWindowController's search field and table
  callbacks; the classes hold no state but `text`, which is written once by the model right
  after -init, before the object is used.

## Superclass, subclasses, categories, protocols

NSObject; the 12 subclasses are all in the .m; no category on any of them anywhere; no Swift
subclass. The classes adopt the unit's own protocol iTermOpenQuicklyCommand <NSObject>, which
Swift imports as iTermOpenQuicklyCommandProtocol because it shares the class's name.

## Stored state, nil, integers, assumptions, hot path

- Stored state: none (see FAIL 7 above).
- Messaging nil: +tipTitle and +tipDetail format `[self command]` and
  `[self restrictionDescription]` with %@, which prints "(null)" for the base class and
  NoCommand. The model asks only its 11 lettered classes for tips, so "(null)" is never shown;
  the port keeps it.
- Integers: none. Assertions: none needed (no ranges, no collections).
- Hot path: no. The supports methods run once per query change, the tips once per empty query.

## Ownership (for the arc step)

| Member | Retained by | Released by | Balanced |
|---|---|---|---|
| `text` (copy, synthesized) | the synthesized setter's copy | the setter on reassignment, and -dealloc | yes |

No other ivar, block, `__block`, Core Foundation crossing, inner pointer or `[self retain]`.
Under ARC the copy property and the ivar's release at destruction do what the -dealloc did, so
-dealloc is deleted and nothing else changes. Lifetime witness (arc.md step 1):
testCommandIsFreedWhenItsLastReferenceGoes. `text` is an NSString with no observable teardown,
so the class is the only object that needs a witness.

## Nullability (the header is unannotated)

The port's declarations, each with its rule (nullability.md section 5):

```
+[iTermOpenQuicklyCommand tipTitle]               nonnull   O1  every path returns -stringWithFormat:, nonnull in the SDK; no override
+[iTermOpenQuicklyCommand tipDetail]              nonnull   O1  same
+[iTermOpenQuicklyCommand command]                nullable  O-default (the base returns nil; overridden)
+[iTermOpenQuicklyCommand restrictionDescription] nullable  O-default (the base returns nil; overridden)
-[iTermOpenQuicklyCommand text]                   nullable  O-default (nil until set)
-[iTermOpenQuicklyCommand setText:] text          nullable  I1  stored by the copy setter only; copy of nil is nil
-supportsOpenArrangement: tabsOnlyPtr             null_unspecified (kept)  written without a check; the only caller passes &local
```

These are the claims an `annotate` commit would make. No separate annotate commit is planned:
the header is deleted by the port, every Objective-C caller is in one file, and the two
nonnull claims are outward positions proven by O1. The orchestrator may ask for one; it would
add exactly the table above to the header.

## Unsafe constructs the port keeps

supportsOpenArrangement:'s `UnsafeMutablePointer<ObjCBool>!`: forced by
-[iTermOpenQuicklyModel updateWithQuery:], in Objective-C, which passes the address of a local
BOOL and reads it (SWIFT-MIGRATION-SHIM; SWIFT-MIGRATION-IUO to keep the unannotated
declaration and the crash on NULL). The tests pass `&flag` under SHIM; they send
class methods by name through Swift's dynamic lookup, which needs no unsafe construct.

## Step plan

1. `dossier`: this file.
2. `test`: ModernTests/iTermOpenQuicklyCommandTests.swift (32 tests) and the header in the
   bridging header, which the port removes.
3. `arc`: move the .m to iTerm2SharedARC (`pbxproj_swap.py --m
   sources/OpenQuickly/iTermOpenQuicklyCommands.m --from-target iTerm2Shared --to-target
   iTerm2SharedARC`) and delete -dealloc.
4. `port`: sources/OpenQuickly/iTermOpenQuicklyCommands.swift; deletes the .h, the .m, the
   bridging-header line and this dossier.

Skipped: `annotate` (above); `undynamic` (no dynamic dispatch in the unit; the model's sends
through `Class` are kept, and the port keeps them working as class methods); `explicit` (no
integer or float conversion); `extract` (no function over a few lines; nothing another header
needs from this one).

## Tests

32 tests: class members of all 13 classes from Swift and by selector through the Class object;
the letters of the model's 11 classes; capabilities of all 13 (12 flags sent through the
runtime, plus supportsOpenArrangement:'s result and what it leaves in a flag starting true and
false); superclass and protocol conformance by runtime name; alloc and init through Class
objects; text default, set, nil, and copied when set through -setText:; the lifetime witness.
72 scripted mutations of the Objective-C, behind one switch in one build, each returning a wrong
value: each test failed under its own method's mutation, except the runtime-shape test, which
pins the class hierarchy, has no mutation of its own and is covered by the snapshot comparison;
it failed in the mutation build's switch-off run on an assertion since corrected, and the
committed file passes in that build with the switch off.

Runtime verification: the tests reach everything the model does (alloc and init through Class
objects, the class methods sent to Class objects, -setText:, every supports method). No
temporary app change or VM QA is planned.

## Runtime snapshot before the port

From runtime_snapshot.sh of the 13 classes. Every subclass also has the lines `language objc`,
`image iTerm2.debug.dylib`, `ivar-arc-flag unknown` and empty ivar layouts, left out below.

```
# Objective-C runtime snapshot, format 3
architecture arm64
build-configuration Development
build-variant ASan
class iTermOpenQuicklyActionCommand
  superclass iTermOpenQuicklyCommand
  class-method +command types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  class-method +restrictionDescription types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  instance-method -supportsAction types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklyActionCommand
class iTermOpenQuicklyBookmarkCommand
  superclass iTermOpenQuicklyCommand
  class-method +command types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  class-method +restrictionDescription types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  instance-method -supportsBookmarks types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklyBookmarkCommand
class iTermOpenQuicklyColorPresetCommand
  superclass iTermOpenQuicklyCommand
  class-method +command types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  class-method +restrictionDescription types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  instance-method -supportsColorPreset types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklyColorPresetCommand
class iTermOpenQuicklyCommand
  language objc
  superclass NSObject
  image iTerm2.debug.dylib
  ivar-arc-flag clear
  strong-ivar-layout
  weak-ivar-layout
  protocol iTermOpenQuicklyCommand
  ivar _text types=@"NSString" ownership=manual layout=
  class-method +command types=@16@0:8
  class-method +restrictionDescription types=@16@0:8
  class-method +tipDetail types=@16@0:8
  class-method +tipTitle types=@16@0:8
  instance-method -dealloc types=v16@0:8 also-implemented-by=-NSObject
  instance-method -setText: types=v24@0:8@16
  instance-method -supportsAction types=B16@0:8
  instance-method -supportsBookmarks types=B16@0:8
  instance-method -supportsChangeProfile types=B16@0:8
  instance-method -supportsColorPreset types=B16@0:8
  instance-method -supportsCreateNewTab types=B16@0:8
  instance-method -supportsMenuItems types=B16@0:8
  instance-method -supportsNamedMarks types=B16@0:8
  instance-method -supportsOpenArrangement: types=B24@0:8o^B16
  instance-method -supportsScript types=B16@0:8
  instance-method -supportsSessionLocation types=B16@0:8
  instance-method -supportsSnippet types=B16@0:8
  instance-method -supportsURLs types=B16@0:8
  instance-method -supportsWindowLocation types=B16@0:8
  instance-method -text types=@16@0:8
  instance-property debugDescription type=@"NSString" ownership=copy atomic readonly optional ivar= raw=T@"NSString",?,R,C
  instance-property description type=@"NSString" ownership=copy atomic readonly ivar= raw=T@"NSString",R,C
  instance-property hash type=Q ownership=assign atomic readonly ivar= raw=TQ,R
  instance-property superclass type=# ownership=unrecorded atomic readonly ivar= raw=T#,R
  instance-property text type=@"NSString" ownership=copy nonatomic ivar=_text raw=T@"NSString",C,N,V_text
end class iTermOpenQuicklyCommand
class iTermOpenQuicklyCreateTabCommand
  superclass iTermOpenQuicklyCommand
  class-method +command types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  class-method +restrictionDescription types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  instance-method -supportsCreateNewTab types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklyCreateTabCommand
class iTermOpenQuicklyInTabsWindowArrangementCommand
  superclass iTermOpenQuicklyCommand
  class-method +command types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  class-method +restrictionDescription types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  instance-method -supportsOpenArrangement: types=B24@0:8o^B16 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklyInTabsWindowArrangementCommand
class iTermOpenQuicklyNoCommand
  superclass iTermOpenQuicklyCommand
  instance-method -supportsAction types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsBookmarks types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsChangeProfile types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsColorPreset types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsCreateNewTab types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsMenuItems types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsNamedMarks types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsOpenArrangement: types=B24@0:8o^B16 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsScript types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsSessionLocation types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsSnippet types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsURLs types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
  instance-method -supportsWindowLocation types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklyNoCommand
class iTermOpenQuicklyScriptCommand
  superclass iTermOpenQuicklyCommand
  class-method +command types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  class-method +restrictionDescription types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  instance-method -supportsScript types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklyScriptCommand
class iTermOpenQuicklySearchSessionsCommand
  superclass iTermOpenQuicklyCommand
  class-method +command types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  class-method +restrictionDescription types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  instance-method -supportsSessionLocation types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklySearchSessionsCommand
class iTermOpenQuicklySearchWindowsCommand
  superclass iTermOpenQuicklyCommand
  class-method +command types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  class-method +restrictionDescription types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  instance-method -supportsWindowLocation types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklySearchWindowsCommand
class iTermOpenQuicklySnippetCommand
  superclass iTermOpenQuicklyCommand
  class-method +command types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  class-method +restrictionDescription types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  instance-method -supportsSnippet types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklySnippetCommand
class iTermOpenQuicklySwitchProfileCommand
  superclass iTermOpenQuicklyCommand
  class-method +command types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  class-method +restrictionDescription types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  instance-method -supportsChangeProfile types=B16@0:8 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklySwitchProfileCommand
class iTermOpenQuicklyWindowArrangementCommand
  superclass iTermOpenQuicklyCommand
  class-method +command types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  class-method +restrictionDescription types=@16@0:8 also-implemented-by=+iTermOpenQuicklyCommand
  instance-method -supportsOpenArrangement: types=B24@0:8o^B16 also-implemented-by=-iTermOpenQuicklyCommand
end class iTermOpenQuicklyWindowArrangementCommand
```
