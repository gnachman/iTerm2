//
//  iTermStatusBarJobComponentTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarJobComponent, the “Job Name”
//  status bar component, which shows the session's current job and, as space
//  permits, the names of its parent processes up to the session's root
//  process. Its class name is saved in profiles (a status bar layout names
//  each component's class), so the tests also find it through each place that
//  looks a component class up by its name. They pin the texts of the setup
//  UI, the knobs and their defaults, the width, the process chain and its
//  variants as the job and root pid variables change, the popover a click
//  shows with its edge taken from the status bar position setting, and the
//  process info methods that forward to the delegate's provider.
//

import XCTest
@testable import iTerm2SharedARC

// A process info provider that answers from a table the test fills and
// records the calls it gets.
private final class JobComponentTestProvider: NSObject, ProcessInfoProvider {
    var infos: [pid_t: iTermProcessInfo] = [:]
    var dirtyPIDs = Set<pid_t>()
    var calls: [String] = []

    func processInfo(for pid: pid_t) -> iTermProcessInfo? {
        calls.append("processInfo \(pid)")
        return infos[pid]
    }

    func setNeedsUpdate(_ needsUpdate: Bool) {
        calls.append("setNeedsUpdate \(needsUpdate)")
    }

    func requestImmediateUpdate(completion: @escaping () -> ()) {
        calls.append("requestImmediateUpdate")
        completion()
    }

    func updateSynchronously() {
        calls.append("updateSynchronously")
    }

    func deepestForegroundJob(for pid: pid_t) -> iTermProcessInfo? {
        calls.append("deepestForegroundJob \(pid)")
        return infos[pid]
    }

    func displayForegroundJob(for pid: pid_t) -> iTermProcessInfo? {
        calls.append("displayForegroundJob \(pid)")
        return infos[pid]
    }

    func register(trackedPID pid: pid_t) {
        calls.append("register \(pid)")
    }

    func unregister(trackedPID pid: pid_t) {
        calls.append("unregister \(pid)")
    }

    func processIsDirty(_ pid: pid_t) -> Bool {
        calls.append("processIsDirty \(pid)")
        return dirtyPIDs.contains(pid)
    }

    func send(signal: Int32, toPID: Int32) {
        calls.append("send \(signal) \(toPID)")
    }
}

// Answers a process's name and first argument from a table, with no system
// calls, so that the tests can build a process tree.
private final class JobComponentTestDataSource: NSObject, ProcessDataSource {
    struct Entry {
        var name: String?
        var argv0: String?
    }
    var entries: [pid_t: Entry] = [:]

    func nameOfProcess(withPid thePid: pid_t,
                       // SWIFT-MIGRATION-SHIM: ProcessDataSource, an @objc protocol, returns the foreground flag through this pointer.
                       isForeground: UnsafeMutablePointer<ObjCBool>) -> String? {
        // Every process counts as a foreground job, so each one reads its
        // first argument from commandLineArguments(forProcess:execName:).
        // SWIFT-MIGRATION-SHIM: the flag is written through the pointer that ProcessDataSource's requirement passes.
        isForeground.pointee = ObjCBool(true)
        return entries[thePid]?.name
    }

    func commandLineArguments(forProcess pid: pid_t,
                              // SWIFT-MIGRATION-SHIM: ProcessDataSource, an @objc protocol, returns the executable name through this pointer.
                              execName: AutoreleasingUnsafeMutablePointer<NSString>?) -> [String]? {
        guard let argv0 = entries[pid]?.argv0 else {
            return nil
        }
        return [argv0]
    }

    func startTime(forProcess pid: pid_t) -> Date? {
        return nil
    }

    func ttyRdev(forFileDescriptor fd: Int32, ofProcess pid: pid_t) -> dev_t {
        return 0
    }
}

// A component delegate that hands out the test's process info provider.
private final class JobComponentTestDelegate: NSObject, iTermStatusBarComponentDelegate {
    var provider: JobComponentTestProvider?

    func statusBarComponentTerminalBackgroundColorIsDark(_ component: iTermStatusBarComponent) -> Bool {
        return false
    }

    func statusBarComponentEffectiveBackgroundColor(_ component: iTermStatusBarComponent) -> NSColor? {
        return nil
    }

    func statusBarComponentDefaultTextColor() -> NSColor? {
        return nil
    }

    func statusBarComponentKnobsDidChange(_ component: iTermStatusBarComponent, updatedKeys: Set<String>) {
    }

    func statusBarComponentIs(inSetupUI component: iTermStatusBarComponent) -> Bool {
        return false
    }

    func statusBarComponentPreferredSizeDidChange(_ component: iTermStatusBarComponent) {
    }

    func statusBarComponentIsVisible(_ component: iTermStatusBarComponent) -> Bool {
        return true
    }

    func statusBarComponentTerminalFont(_ component: iTermStatusBarComponent) -> NSFont {
        return NSFont.systemFont(ofSize: 12)
    }

    func statusBarComponent(_ component: iTermStatusBarComponent, write string: String) {
        XCTFail("unexpected")
    }

    func statusBarComponentOpenStatusBarPreferences(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponentPerform(_ action: iTermAction) {
        XCTFail("unexpected")
    }

    func statusBarComponentEditActions(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponentEditSnippets(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponentResignFirstResponder(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponent(_ component: iTermStatusBarComponent,
                            reportScriptingError error: Error,
                            forInvocation invocation: String,
                            origin: String) {
        XCTFail("unexpected")
    }

    func statusBarComponentComposerRevealComposer(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarComponentActivityInfo(_ component: iTermStatusBarComponent) -> iTermActivityInfo {
        return iTermActivityInfo()
    }

    func statusBarComponentTriggersDataSource(_ component: iTermStatusBarComponent) -> TriggersDataSource {
        it_fatalError("The job component never asks for triggers")
    }

    func statusBarRemoveTemporaryComponent(_ component: iTermStatusBarComponent) {
        XCTFail("unexpected")
    }

    func statusBarSetFilter(_ query: String?) {
        XCTFail("unexpected")
    }

    func statusBarComponentProcessInfoProvider() -> ProcessInfoProvider? {
        return provider
    }

    func statusBarComponent(_ component: iTermStatusBarComponent, performNaturalLanguageQuery query: String) {
        XCTFail("unexpected")
    }

    func statusBarComponentFindDriver(_ component: iTermStatusBarComponent) -> iTermFindDriver? {
        return nil
    }
}

// The component's process info methods, which it implements without
// declaring the protocol. This protocol only names their selectors, so that
// the tests can send them through AnyObject's dynamic lookup.
@objc private protocol JobComponentProviderMethods {
    @objc(processInfoForPid:)
    func processInfo(for pid: pid_t) -> iTermProcessInfo?

    @objc(setNeedsUpdate:)
    func setNeedsUpdate(_ needsUpdate: Bool)

    @objc(requestImmediateUpdateWithCompletionBlock:)
    func requestImmediateUpdate(completion: @escaping () -> ())

    @objc
    func updateSynchronously()

    @objc(deepestForegroundJobForPid:)
    func deepestForegroundJob(for pid: pid_t) -> iTermProcessInfo?

    @objc(registerTrackedPID:)
    func register(trackedPID pid: pid_t)

    @objc(unregisterTrackedPID:)
    func unregister(trackedPID pid: pid_t)

    @objc(processIsDirty:)
    func processIsDirty(_ pid: pid_t) -> Bool
}

// What a popover was asked to show, recorded in place of showing it.
private struct JobComponentShownPopover {
    var popover: NSPopover
    var rect: NSRect
    var view: NSView
    var edge: NSRectEdge
    var contentSize: NSSize
}

extension NSPopover {
    fileprivate static var jobComponentTestShown: [JobComponentShownPopover] = []

    // Exchanged with -showRelativeToRect:ofView:preferredEdge: while a test
    // clicks the component, so that nothing is shown on screen.
    @objc fileprivate func jobComponentTestShow(relativeTo rect: NSRect,
                                                of view: NSView,
                                                preferredEdge: NSRectEdge) {
        NSPopover.jobComponentTestShown.append(JobComponentShownPopover(popover: self,
                                                                       rect: rect,
                                                                       view: view,
                                                                       edge: preferredEdge,
                                                                       contentSize: contentSize))
    }
}

// The process info provider protocol is isolated to the main actor, and so
// is the test provider that adopts it.
@MainActor
final class iTermStatusBarJobComponentTests: XCTestCase, @preconcurrency iTermObject {
    private let unitClassName = "iTermStatusBarJobComponent"
    private let jobPidKey = "jobPid"
    private let rootPidKey = "effective_root_pid"

    // login(100) -> bash(200) -> vim(300) -> less(400).
    private let loginPID: pid_t = 100
    private let bashPID: pid_t = 200
    private let vimPID: pid_t = 300
    private let lessPID: pid_t = 400

    private var variables: iTermVariables!
    private var scope: iTermVariableScope!
    private var dataSource: JobComponentTestDataSource!
    private var collection: ProcessCollection!
    private var provider: JobComponentTestProvider!
    private var delegate: JobComponentTestDelegate!
    private var savedPosition: Any?

    override func setUp() {
        super.setUp()
        variables = iTermVariables(context: [], owner: self)
        scope = iTermVariableScope()
        scope.add(variables, toScopeNamed: nil)
        dataSource = JobComponentTestDataSource()
        dataSource.entries = [
            loginPID: .init(name: "login", argv0: "login"),
            bashPID: .init(name: "bash", argv0: "-bash"),
            vimPID: .init(name: "vim", argv0: "vim"),
            lessPID: .init(name: "less", argv0: nil),
        ]
        collection = ProcessCollection(dataSource: dataSource)
        collection.addProcess(withProcessID: loginPID, parentProcessID: 1)
        collection.addProcess(withProcessID: bashPID, parentProcessID: loginPID)
        collection.addProcess(withProcessID: vimPID, parentProcessID: bashPID)
        collection.addProcess(withProcessID: lessPID, parentProcessID: vimPID)
        collection.commit()
        provider = JobComponentTestProvider()
        for pid in [loginPID, bashPID, vimPID, lessPID] {
            provider.infos[pid] = collection.info(forProcessID: pid)
        }
        delegate = JobComponentTestDelegate()
        delegate.provider = provider
        // The raw stored value, nil when the setting is unset, so that
        // tearDown removes the key rather than writing the default.
        savedPosition = iTermUserDefaults.userDefaults().object(forKey: kPreferenceKeyStatusBarPosition)
        NSPopover.jobComponentTestShown = []
    }

    override func tearDown() {
        iTermPreferences.setObject(savedPosition, forKey: kPreferenceKeyStatusBarPosition)
        NSPopover.jobComponentTestShown = []
        delegate = nil
        provider = nil
        collection = nil
        dataSource = nil
        scope = nil
        variables = nil
        super.tearDown()
    }

    // The tests own the variables of the scope they make; they offer no
    // methods and no scope of their own.
    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    // MARK: - Helpers

    private func component(knobs: [String: Any]? = nil) -> iTermStatusBarJobComponent {
        var configuration: [iTermStatusBarComponentConfigurationKey: Any] = [:]
        if let knobs {
            configuration[.knobValues] = knobs
        }
        return iTermStatusBarJobComponent(configuration: configuration, scope: scope)
    }

    // A component with the test's delegate, showing the job `jobPid` in a
    // session whose root process is `rootPid` (nil leaves the variable unset).
    private func attachedComponent(jobPid: pid_t,
                                   rootPid: pid_t?,
                                   knobs: [String: Any]? = nil) -> iTermStatusBarJobComponent {
        if let rootPid {
            scope.setValue(NSNumber(value: rootPid), forVariableNamed: rootPidKey)
        }
        let made = component(knobs: knobs)
        made.delegate = delegate
        scope.setValue(NSNumber(value: jobPid), forVariableNamed: jobPidKey)
        return made
    }

    // The component as AnyObject, to which Swift sends any known selector,
    // answering nil when the object does not implement the method.
    private func forwarding(_ component: iTermStatusBarJobComponent) -> AnyObject {
        return component
    }

    private func savedComponents(_ layout: iTermStatusBarLayout) throws -> [[String: Any]] {
        return try XCTUnwrap(layout.dictionaryValue()["components"] as? [[String: Any]])
    }

    // Clicks the component in a view whose first subview is the one the
    // popover should point at, and returns what the popover was asked to show.
    private func click(_ component: iTermStatusBarJobComponent,
                       position: iTermStatusBarPosition) throws -> (JobComponentShownPopover, NSView) {
        iTermPreferences.setUnsignedInteger(position.rawValue, forKey: kPreferenceKeyStatusBarPosition)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 22))
        let inner = NSView(frame: NSRect(x: 3, y: 2, width: 150, height: 18))
        view.addSubview(inner)
        view.appearance = NSAppearance(named: .darkAqua)
        try withExchangedMethod(NSPopover.self,
                                #selector(NSPopover.show(relativeTo:of:preferredEdge:)),
                                #selector(NSPopover.jobComponentTestShow(relativeTo:of:preferredEdge:))) {
            component.statusBarComponentDidClick(with: view)
        }
        XCTAssertEqual(NSPopover.jobComponentTestShown.count, 1)
        let shown = try XCTUnwrap(NSPopover.jobComponentTestShown.first)
        XCTAssertTrue(shown.view === inner)
        return (shown, inner)
    }

    // MARK: - The class name

    func testTheClassIsFoundByItsSavedName() throws {
        let found: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(found == iTermStatusBarJobComponent.self)
        XCTAssertEqual(NSStringFromClass(iTermStatusBarJobComponent.self), unitClassName)
        XCTAssertTrue(class_getSuperclass(found) == iTermStatusBarVariableBaseComponent.self)
        let checked: AnyClass = try XCTUnwrap(StatusBarComponentClass.named(unitClassName))
        XCTAssertTrue(checked == iTermStatusBarJobComponent.self)
    }

    func testTheIdentifierNamesTheClass() {
        XCTAssertEqual(component().statusBarComponentIdentifier,
                       "com.iterm2.iTermStatusBarJobComponent")
        XCTAssertEqual(iTermStatusBarJobComponent.statusBarComponentIdentifier(),
                       "com.iterm2.iTermStatusBarJobComponent")
    }

    // The base class's description names the class.
    func testTheDescriptionNamesTheClass() {
        let description = component().description
        XCTAssertTrue(description.hasPrefix("<iTermStatusBarJobComponent: 0x"), description)
        XCTAssertTrue(description.hasSuffix(" priority=5>"), description)
    }

    // Dragging a component in the status bar setup archives its factory,
    // which saves the class name and finds the class by that name when
    // unarchived. The factory's default knobs are the class's.
    func testTheFactoryArchiveFindsItByName() throws {
        let factory = iTermStatusBarBuiltInComponentFactory(with: iTermStatusBarJobComponent.self)
        let data = try NSKeyedArchiver.archivedData(withRootObject: factory, requiringSecureCoding: true)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        XCTAssertTrue(objects.contains { ($0 as? String) == unitClassName })

        let decoded = try XCTUnwrap(NSKeyedUnarchiver.unarchivedObject(ofClass: iTermStatusBarBuiltInComponentFactory.self,
                                                                       from: data))
        XCTAssertEqual(decoded.componentDescription(), unitClassName)
        XCTAssertEqual(decoded.defaultKnobs()[iTermStatusBarMinimumWidthKey] as? Double, 0)
        let made = decoded.newComponent(withKnobs: [iTermStatusBarMaximumWidthKey: 77],
                                        layoutAlgorithm: .stable,
                                        scope: scope)
        let job = try XCTUnwrap(made as? iTermStatusBarJobComponent)
        let knobs = try XCTUnwrap(job.configuration[.knobValues] as? [String: Any])
        XCTAssertEqual(knobs[iTermStatusBarMaximumWidthKey] as? Int, 77)
    }

    // A profile's status bar layout names the class and gives its knobs; the
    // layout writes the same name and knobs back.
    func testALayoutLoadsItByNameAndSavesTheName() throws {
        let saved: [String: Any] = [
            "components": [["class": unitClassName,
                            "configuration": ["knobs": [iTermStatusBarMaximumWidthKey: 120]]]]
        ]
        let layout = iTermStatusBarLayout(dictionary: saved, scope: scope)
        XCTAssertEqual(layout.components.count, 1)
        XCTAssertTrue(layout.components.first is iTermStatusBarJobComponent)

        let components = try savedComponents(layout)
        XCTAssertEqual(components.first?["class"] as? String, unitClassName)
        let configuration = components.first?["configuration"] as? [String: Any]
        let knobs = configuration?["knobs"] as? [String: Any]
        XCTAssertEqual(knobs?[iTermStatusBarMaximumWidthKey] as? Int, 120)
    }

    // The component is archived under its class name, and unarchiving it
    // gives one of the same class with the same knobs.
    func testAKeyedArchiveRoundTrip() throws {
        let data = try NSKeyedArchiver.archivedData(withRootObject: component(knobs: [iTermStatusBarMaximumWidthKey: 66]),
                                                    requiringSecureCoding: false)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let objects = try XCTUnwrap(plist["$objects"] as? [Any])
        let classNames = objects.compactMap { ($0 as? [String: Any])?["$classname"] as? String }
        XCTAssertTrue(classNames.contains(unitClassName), "\(classNames)")

        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
        let restored = try XCTUnwrap(decoded as? iTermStatusBarJobComponent)
        let knobs = try XCTUnwrap(restored.configuration[.knobValues] as? [String: Any])
        XCTAssertEqual(knobs[iTermStatusBarMaximumWidthKey] as? Int, 66)
    }

    // The initializer, which the metatype reaches as the layout does, keeps
    // the scope and the configuration it is given and watches the job pid in
    // that scope.
    func testTheInitializerThroughTheMetatype() throws {
        let componentClass = try XCTUnwrap(NSClassFromString(unitClassName) as? iTermStatusBarBaseComponent.Type)
        let made = componentClass.init(configuration: [.knobValues: [iTermStatusBarMaximumWidthKey: 88]], scope: scope)
        XCTAssertTrue(made.scope === scope)
        let knobs = try XCTUnwrap(made.configuration[.knobValues] as? [String: Any])
        XCTAssertEqual(knobs[iTermStatusBarMaximumWidthKey] as? Int, 88)
        let job = try XCTUnwrap(made as? iTermStatusBarJobComponent)
        job.delegate = delegate
        scope.setValue(NSNumber(value: vimPID), forVariableNamed: jobPidKey)
        XCTAssertEqual(job.stringVariants, ["vim"])
    }

    // MARK: - What the setup UI shows

    func testTheShortDescription() {
        XCTAssertEqual(component().statusBarComponentShortDescription(), "Job Name")
    }

    func testTheDetailedDescription() {
        XCTAssertEqual(component().statusBarComponentDetailedDescription(),
                       "Shows the currently running job. If space permits, parent process names are also shown.")
    }

    func testTheExemplar() {
        let exemplar = component().statusBarComponentExemplar(withBackgroundColor: .black, textColor: .white)
        XCTAssertEqual(exemplar as? String, "vim ◂ bash")
    }

    func testItCanStretch() {
        XCTAssertTrue(component().statusBarComponentCanStretch())
    }

    func testTheIcon() throws {
        let icon = try XCTUnwrap(component().statusBarComponentIcon())
        XCTAssertTrue(icon === NSImage.it_cacheableImageNamed("StatusBarIconJobs", for: iTermStatusBarJobComponent.self))
    }

    // Only terminal profiles offer the component.
    func testOnlyTerminalProfilesOfferIt() {
        XCTAssertEqual(iTermStatusBarJobComponent.compatibleProfileTypes, .terminal)
    }

    // The default knobs are the base class's with the minimum and maximum
    // widths added.
    func testTheDefaultKnobs() {
        let knobs = iTermStatusBarJobComponent.statusBarComponentDefaultKnobs()
        XCTAssertEqual(knobs[iTermStatusBarMaximumWidthKey] as? Double, .infinity)
        XCTAssertEqual(knobs[iTermStatusBarMinimumWidthKey] as? Double, 0)
        XCTAssertEqual(knobs[iTermStatusBarPriorityKey] as? Double, 5)
        // The base class's compression resistance key, which no header declares.
        XCTAssertEqual(knobs["base: compression resistance"] as? Double, 1)
        XCTAssertEqual(knobs.count, 4)
    }

    // The preferred width is kept within the minimum and maximum width knobs.
    func testThePreferredWidthIsClamped() {
        let wide = component(knobs: [iTermStatusBarMinimumWidthKey: 500])
        XCTAssertEqual(wide.statusBarComponentPreferredWidth(), 500)
        let narrow = attachedComponent(jobPid: vimPID, rootPid: bashPID, knobs: [iTermStatusBarMaximumWidthKey: 1])
        XCTAssertEqual(narrow.statusBarComponentPreferredWidth(), 1)
    }

    func testItHandlesClicks() {
        XCTAssertTrue(component().statusBarComponentHandlesClicks())
    }

    // MARK: - The process chain

    // Before it has a provider to ask, the component has no jobs and shows
    // an ellipsis so that it is not hidden.
    func testWithNoJobsItShowsAnEllipsis() {
        XCTAssertEqual(component().stringVariants, ["…"])
        let attached = attachedComponent(jobPid: 999, rootPid: bashPID)
        XCTAssertEqual(attached.stringVariants, ["…"])
    }

    // The chain runs from the job up to and including the session's root
    // process, each process shown by its first argument, and the variants
    // add one ancestor at a time.
    func testTheChainRunsUpToTheRootProcess() {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        XCTAssertEqual(made.stringVariants, ["vim", "vim ◂ -bash"])
    }

    // A root process named login is left out.
    func testLoginIsLeftOut() {
        let made = attachedComponent(jobPid: vimPID, rootPid: loginPID)
        XCTAssertEqual(made.stringVariants, ["vim", "vim ◂ -bash"])
    }

    // With no root pid only the job itself is shown.
    func testWithNoRootPidOnlyTheJobIsShown() {
        let made = attachedComponent(jobPid: vimPID, rootPid: nil)
        XCTAssertEqual(made.stringVariants, ["vim"])
    }

    // A process with no first argument is shown by its name, and one with
    // neither by a question mark.
    func testTheNameAndTheQuestionMarkStandIn() {
        dataSource.entries[bashPID] = .init(name: nil, argv0: nil)
        let made = attachedComponent(jobPid: lessPID, rootPid: bashPID)
        XCTAssertEqual(made.stringVariants, ["less", "less ◂ vim", "less ◂ vim ◂ ?"])
    }

    // A new job pid is read at once, and the provider is asked for it.
    func testTheVariantsFollowTheJobPid() {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        XCTAssertEqual(made.stringVariants, ["vim", "vim ◂ -bash"])
        scope.setValue(NSNumber(value: lessPID), forVariableNamed: jobPidKey)
        XCTAssertEqual(made.stringVariants, ["less", "less ◂ vim", "less ◂ vim ◂ -bash"])
        XCTAssertEqual(provider.calls.last, "processInfo \(lessPID)")
    }

    // A new root pid is read at once.
    func testTheVariantsFollowTheRootPid() {
        let made = attachedComponent(jobPid: lessPID, rootPid: bashPID)
        XCTAssertEqual(made.stringVariants, ["less", "less ◂ vim", "less ◂ vim ◂ -bash"])
        scope.setValue(NSNumber(value: vimPID), forVariableNamed: rootPidKey)
        XCTAssertEqual(made.stringVariants, ["less", "less ◂ vim"])
    }

    // The header's pid is never set.
    func testThePidIsZero() {
        XCTAssertEqual(attachedComponent(jobPid: vimPID, rootPid: bashPID).pid, 0)
    }

    // MARK: - Clicking

    // A click shows the session's job tree in a popover above a status bar
    // at the top of the window.
    func testAClickShowsTheJobTreeAboveATopStatusBar() throws {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        let (shown, inner) = try click(made, position: .top)
        XCTAssertEqual(shown.edge, .maxY)
        XCTAssertEqual(shown.rect, NSRect(x: 0, y: 0, width: made.statusBarComponentMinimumWidth(), height: inner.bounds.height))
        XCTAssertEqual(shown.popover.behavior, .semitransient)
        XCTAssertEqual(shown.popover.appearance?.name, .darkAqua)
        let controller = try XCTUnwrap(shown.popover.contentViewController as? iTermJobTreeViewController)
        XCTAssertEqual(controller.pid, bashPID)
        XCTAssertTrue(controller.processInfoProvider === provider)
        XCTAssertEqual(controller.font, made.font())
        XCTAssertTrue(controller.useGlassEffectView)
        XCTAssertEqual(shown.contentSize, controller.view.frame.size)
    }

    // Below a status bar at the bottom of the window.
    func testAClickShowsTheJobTreeBelowABottomStatusBar() throws {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        let (shown, _) = try click(made, position: .bottom)
        XCTAssertEqual(shown.edge, .minY)
    }

    // MARK: - Process info methods

    func testProcessInfoForPidAsksTheProvider() {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        XCTAssertTrue(forwarding(made).processInfo?(for: lessPID) === provider.infos[lessPID])
        XCTAssertEqual(provider.calls.last, "processInfo \(lessPID)")
    }

    func testSetNeedsUpdateTellsTheProvider() {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        forwarding(made).setNeedsUpdate?(true)
        XCTAssertEqual(provider.calls.last, "setNeedsUpdate true")
        forwarding(made).setNeedsUpdate?(false)
        XCTAssertEqual(provider.calls.last, "setNeedsUpdate false")
    }

    func testRequestImmediateUpdatePassesTheCompletion() {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        var completed = 0
        forwarding(made).requestImmediateUpdate?(completion: {
            completed += 1
        })
        XCTAssertEqual(provider.calls.last, "requestImmediateUpdate")
        XCTAssertEqual(completed, 1)
    }

    func testUpdateSynchronouslyTellsTheProvider() {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        forwarding(made).updateSynchronously?()
        XCTAssertEqual(provider.calls.last, "updateSynchronously")
    }

    func testDeepestForegroundJobAsksTheProvider() {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        XCTAssertTrue(forwarding(made).deepestForegroundJob?(for: vimPID) === provider.infos[vimPID])
        XCTAssertEqual(provider.calls.last, "deepestForegroundJob \(vimPID)")
    }

    func testRegisterTrackedPIDTellsTheProvider() {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        forwarding(made).register?(trackedPID: 1234)
        XCTAssertEqual(provider.calls.last, "register 1234")
    }

    func testUnregisterTrackedPIDTellsTheProvider() {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        forwarding(made).unregister?(trackedPID: 4321)
        XCTAssertEqual(provider.calls.last, "unregister 4321")
    }

    func testProcessIsDirtyAsksTheProvider() {
        let made = attachedComponent(jobPid: vimPID, rootPid: bashPID)
        provider.dirtyPIDs = [vimPID]
        XCTAssertEqual(forwarding(made).processIsDirty?(vimPID), true)
        XCTAssertEqual(forwarding(made).processIsDirty?(lessPID), false)
        XCTAssertEqual(provider.calls.last, "processIsDirty \(lessPID)")
    }

    // With no delegate there is no provider, and each method does nothing
    // and answers nil or false.
    func testWithNoProviderTheMethodsAnswerNothing() {
        let made = component()
        // A nil answer means nothing if the method is missing, so check
        // that the component implements the two that answer an object.
        XCTAssertTrue(made.responds(to: NSSelectorFromString("processInfoForPid:")))
        XCTAssertTrue(made.responds(to: NSSelectorFromString("deepestForegroundJobForPid:")))
        XCTAssertNil(forwarding(made).processInfo?(for: vimPID))
        XCTAssertNil(forwarding(made).deepestForegroundJob?(for: vimPID))
        XCTAssertEqual(forwarding(made).processIsDirty?(vimPID), false)
        var completed = 0
        forwarding(made).requestImmediateUpdate?(completion: {
            completed += 1
        })
        XCTAssertEqual(completed, 0)
        forwarding(made).setNeedsUpdate?(true)
        forwarding(made).updateSynchronously?()
        forwarding(made).register?(trackedPID: 1)
        forwarding(made).unregister?(trackedPID: 1)
        XCTAssertEqual(provider.calls, [])
    }
}
