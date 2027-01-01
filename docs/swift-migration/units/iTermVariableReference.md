# iTermVariableReference (full path)

Files: sources/Language/iTermVariableReference.h (27 lines) and .m (87 lines), ARC, iTerm2SharedARC only; read 2027-01-01 at 45c8a3295. Two classes: the public `iTermVariableReference<ObjectType> : NSObject <iTermVariableReference>` (a lightweight generic) and the file-private `iTermVariableReferenceLink : NSObject` (a weak `variables` and a copied `localPath`). A reference names a dotted path (`currentSession.n`) and a vendor (`id<iTermVariableVendor>`, in practice an iTermVariableScope, once an iTermVariables behind `it_weakProxy`); it asks the vendor to link it (`addLinksToReference:`), reads and writes the value through the vendor, and runs `onChangeBlock` when the vendor reports a change.

## Qualify and census
- `qualify_unit.py` (tmp/q31/iTermVariableReference.txt; database REFUSED as behind, so every answer below was also read in the tree at 45c8a3295): `Path: full (not trivial: T2, T8)`; FAIL 2, 3e; MANUAL 3d, 3f, 4g, 5c, 6; REQUIRES 3d.
- T2 real: ivars `_links`, `_vendor`, `_path`, `_onChangeBlock`; the link's `_variables` (weak) and `_localPath`.
- 2 (38 files outside the unit use it). Objective-C creators: iTermAPIHelper.m 1878 (variable subscriptions), iTermExpressionParser.m 285 (path arguments), iTermGenericEvaluator.m 73 (`iTermVariableReference<NSString *> *_sourceRef`), PTYSession.m 1094 (`_jobPidRef`), iTermGitStringMaker.m 334, iTermTmuxStatusBarMonitor.m 42, iTermVariables.m 340 (the primary key reference, vendor `self.it_weakProxy`), iTermVariableScope.m 389 (`recordedReferences`), and the status bar components Clock 39, Git 86, Job 38, VariableBase 51, CPUUtilization 41 (`setOnChangeBlock:`), RPCProvidedText 214. Other Objective-C senders: iTermSessionNameController.m 189 and iTermVariables.m 338 (`removeAllLinks`), iTermFunctionCallTextFieldDelegate.m 89 (`path`), iTermVariableScope.m 294 (`value`, `valueDidChange`), iTermVariables.m 360-392 (`invalidate`, `valueDidChange` through the protocol). Swift creators, all spelled `iTermVariableReference<AnyObject>`: GlobalJobMonitor.swift 126, iTermGitState+MainApp.swift 89, WorkgroupBrowserURLBinding.swift 236, iTermWorkgroupInstance.swift 1723, iTermEventTriggerEvaluator.swift 683, iTermStatusBarJobComponent.swift 40 and 46; readers iTermParsedExpression.swift 214 and 254, iTermSwiftyStringGraph.swift 46, TmuxFormatBuiltInCommand.swift 29 and 41. Tests: VariablesScopeTests, ParentSessionTests, iTermParsedExpressionTests, NoFunctionCallsInterpolatedStringTests, ExpressionLanguageNullabilityTests, SwiftyStringTextFieldRenameTests, ToolStatusCellViewJobExitTests, iTermSwiftyStringGraphTests.
- 3e (key-value sites). The database's rows are four Swift key-path references to `path` used as functions: `map(\.path)` at SwiftyStringTextFieldRenameTests.swift 87, 111 and 171, ToolStatusCellViewJobExitTests.swift 94. They compile against the property and never look a key up by string, so they need only a `path` property visible to Swift. The other 1477 "mentions" are text hits on common words (`onChangeBlock`, `localPath`) in files the stale database has not parsed; a text search of the tree finds no `valueForKey:`/`setValue:forKey:`/`addObserver:forKeyPath:` with a reference as receiver and no `observe(\.value` or `observe(\.path`. No KVO observer of the class exists, so automatic KVO on `value` is not pinned and the port needs no `dynamic`. String KVC on `path` and `value` still works today through the synthesized accessors; testKeyValueCoding pins it with the key-path use, so the port keeps both as `@objc` properties.
- 3d (REQUIRES). The registry lists the unit once, the `NSStringFromClass(self.class)` in `-description` (.m 53). Requirement: `@objc(iTermVariableReference)` on the class and a test of the description text (testDescription). The class object is also a door: TmuxFormatBuiltInCommand.swift 29 gives `iTermVariableReference<AnyObject>.self` as a built-in function argument's required class, and iTermBuiltInFunctions.m 578-589 checks arguments with `isKindOfClass:`; testDescription pins `NSClassFromString("iTermVariableReference")` as the class and `isKindOfClass:` on an instance. The link class has no reflective site; it can be a private Swift class.
- 3f: every census hit is a common selector (`value`, `path`, `description`, `init`, `vendor`, `variables`, `localPath`) in Python, resources or NSObject; `setValue:` is sent through the protocol (iTermVariableVendor users) and from Swift by the `value` property. None names this class by string.
- 4g: no ivar of either class is read outside the unit (`->_links`, `->_vendor`, `->_path` searched: none).
- 5c: main thread. Every creator is UI, session, status bar or API-server code on the main queue; iTermVariables and iTermVariableScope, which call back into the reference, have no lock and are documented main-thread objects (their Swift users call them from the main actor). No method of the unit dispatches.
- 6: not hot. A reference is called once per change of the variable it watches (job pid, path, session name), never per character, cell or token; the work is one block call or a relink of at most a few links.

## Public and private API
Header: `vendor` (readonly, strong), `value` (nullable, strong; getter and setter forward to the vendor), `initWithPath:vendor:` (designated), `init` unavailable. Protocol `iTermVariableReference` (iTermVariables.h 108): `onChangeBlock` (copy, nullable), `path` (readonly), `value`, `addLinkToVariables:localPath:`, `invalidate`, `valueDidChange`, `removeAllLinks`. Private: `-description` (`<iTermVariableReference: %p path=%@ numlinks=%@>`), `+[iTermVariableReferenceLink linkToVariables:localPath:]`.

## Behavior rows (each is a test below)
1. init copies the path, keeps the vendor strongly and calls `[vendor addLinksToReference:self]` once. A scope with no frame for the path keeps it weakly as dangling; a later `addVariables:toScopeNamed:` links it and calls `valueDidChange` when the value is non-nil.
2. `value`/`setValue:` read and write `path` through the vendor with no caching; a missing path reads nil; setting nil removes the variable.
3. `addLinkToVariables:localPath:` appends a link; iTermVariables calls it once per path component it links (two for `currentSession.n`), resolved or not.
4. `removeAllLinks` asks each link's variables (if still alive) to `removeLinkToReference:path:` with the link's local path, then empties the list.
5. `invalidate` = removeAllLinks, `addLinksToReference:` again, valueDidChange. iTermVariables calls it when a nonterminal (an intermediate iTermVariables) changes, or when an unresolved name gets its first value.
6. `valueDidChange` runs `onChangeBlock` if set (nil tolerated).
7. The reference is held only weakly by the variables' link tables and the scope's dangling list; releasing it stops notifications with no cleanup (there is no -dealloc).

## Ownership
The reference holds its vendor strongly (the scope), its links strongly, and the block (copy). Links hold variables weakly. iTermVariables and iTermVariableScope hold references weakly (NSPointerArray weak). iTermVariables' own primary key reference uses `it_weakProxy` as vendor to avoid the cycle variables, reference, variables. Callers' blocks capture their owner weakly (PTYSession, components); the unit captures nothing.

## Messaging nil, conversions, arithmetic, assertions
- `link.variables` can be nil (variables freed): the removal send does nothing, which is correct. `onChangeBlock` is checked. `_vendor` is never nil (nonnull, set once).
- `@(_links.count)` boxes an NSUInteger for the description; no other conversion, no arithmetic table rows.
- Assumption worth an assertion: none beyond nonnull parameters.

## Concurrency table
No lock, queue, atomic or volatile. State (`_links`, `_onChangeBlock`) is touched on the main thread only (5c). The port may add a main-thread beta assertion at the entry of `invalidate` and `removeAllLinks` on that evidence.

## Lightweight generic
Declared `iTermVariableReference<ObjectType>`; uses with a type argument: Objective-C iTermGenericEvaluator.m 30 (`<NSString *>`); Swift, all `<AnyObject>`, at the Swift sites in condition 2 and in the tests. Per the owner's decision of 2026-12-31 the port is a generic Swift core with no @objc plus an `@objc(iTermVariableReference)` wrapper, unless instances cross the language boundary, which they do (Objective-C creates them and Swift reads them, and back, through recordedReferences, parsed expressions and built-in arguments), so erase-and-mark (translation-rules.md section 10) is the expected form. The tests spell the class once, in a typealias, so the port changes one line.
Under either form the test file's one generic spelling must change, since no spelling compiles against both the Objective-C generic and a non-generic Swift class: line 17 becomes `private typealias Reference = iTermVariableReference  // SWIFT-MIGRATION-GENERIC: iTermVariableReference<AnyObject>`; no assertion changes, and the port's message states it.

## Other checks
- xib, sdef, property lists, Core Data, archives (3a-3c): none (qualify_unit.py parsed 86 xibs and storyboards).
- Stored state: none; the unit writes nothing but variables through its vendor.
- Subclasses, categories: none (qualify 8). Protocol: conforms to `iTermVariableReference`.
- Unsafe constructs: none now; the port's description writes the address with plain `String(format: "%p", self)`, as the test's expected string does: no pointer API is needed.
- Not done in this step: the runtime snapshot (taken before the port) and the strict-set warning report.

## Tests
ModernTests/iTermVariableReferenceTests.swift, 12 tests with real iTermVariables and iTermVariableScope objects; every change is delivered synchronously, so none waits. Each was seen passing against the Objective-C and failing under its own mutations of the .m, behind `VARREF_MUT` (record: tmp/varref-test/mut4/, not committed):
- testInitKeepsPathVendorAndLinksToTheVariable (row 1): initPath, initNoLink.
- testReferenceInScopeWithoutFramesBindsWhenAFrameIsAdded (row 1, dangling): initNoLink.
- testDescription (3d, row 3, class door): descriptionWrong, addLinkSkip.
- testValueReadsThroughTheVendor (row 2): valueWrong.
- testSetValueWritesThroughTheVendor (row 2): setValueWrong.
- testOnChangeBlockFiresOnlyForItsVariable (row 6): valueDidChangeSkip.
- testRemoveAllLinksStopsNotifications (rows 3, 4): removeAllLinksSkip, removeAllLinksKeepArray, linkWrongPath, addLinkSkip.
- testInvalidateRelinksAndNotifies (row 5): invalidateNoRemove, invalidateNoRelink, invalidateNoNotify, valueDidChangeSkip.
- testPathThatDoesNotExistBindsWhenTheVariableIsSet (row 5): the three invalidate mutations.
- testNestedPathFollowsAChangeOfTheIntermediateObject (rows 3, 5): the three invalidate mutations.
- testReleasedReferenceIsNotKeptAliveOrNotified (row 7, weak witness): initRetainSelf (init adds self to a static array).
- testKeyValueCoding (3e): initPath, valueWrong, setValueWrong.
Existing tests that also cover the unit: VariablesScopeTests (five reference tests).
