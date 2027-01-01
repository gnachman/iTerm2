//
//  iTermStatusBarJobComponent.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/18/18.
//

import AppKit

// A status bar component (“Job Name”) showing the session's current job and,
// as space permits, the names of its parent processes up to the session's
// root process. Profiles save its class name in status bar layouts, so the
// runtime name must not change. Clicking it shows the session's job tree in a
// popover.
@objc(iTermStatusBarJobComponent)
class iTermStatusBarJobComponent: iTermStatusBarVariableBaseComponent {
    // Always zero: nothing sets it.
    @objc let pid: pid_t = 0

    // The variants shown, from the job alone to the job with all of its
    // ancestors. It is nil until the first update.
    private var variants: [String]?

    // The process names the variants were made from, deepest first.
    private var chain: [String]?

    private var jobPidRef: iTermVariableReference<AnyObject>?
    private var childPidRef: iTermVariableReference<AnyObject>?

    // The superclass's initializer sends updateTextFieldIfNeeded() to this
    // object before the references exist, so the first chain is computed
    // then. Without a scope there is nothing to watch: a reference with no
    // vendor is never told of a change.
    required init(configuration: [iTermStatusBarComponentConfigurationKey: Any],
                  scope: iTermVariableScope?) {
        super.init(path: nil, configuration: configuration, scope: scope)
        guard let scope else {
            return
        }
        let jobPidRef = iTermVariableReference<AnyObject>(path: iTermVariableKeySessionJobPid, vendor: scope)
        jobPidRef.onChangeBlock = { [weak self] in
            self?.updateTextFieldIfNeeded()
        }
        self.jobPidRef = jobPidRef

        let childPidRef = iTermVariableReference<AnyObject>(path: iTermVariableKeySessionEffectiveSessionRootPid,
                                                           vendor: scope)
        childPidRef.onChangeBlock = { [weak self] in
            self?.updateTextFieldIfNeeded()
        }
        self.childPidRef = childPidRef
    }

    // The superclass's initializer decodes the configuration and then sends
    // init(configuration:scope:) to this object.
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override class func statusBarComponentDefaultKnobs() -> [AnyHashable: Any] {
        var knobs = super.statusBarComponentDefaultKnobs()
        knobs.merge(defaultMinMaxWidthKnobValues()) { _, minMax in minMax }
        return knobs
    }

    override class var compatibleProfileTypes: ProfileType {
        .terminal
    }

    override func statusBarComponentPreferredWidth() -> CGFloat {
        return clampedWidth(super.statusBarComponentPreferredWidth())
    }

    override func statusBarComponentIcon() -> NSImage? {
        return NSImage.it_cacheableImageNamed("StatusBarIconJobs", for: type(of: self))
    }

    override func statusBarComponentShortDescription() -> String {
        return String(localized: "StatusBarJob.ShortDescription",
                      defaultValue: "Job Name",
                      comment: "Name of a status bar component")
    }

    override func statusBarComponentDetailedDescription() -> String {
        return String(localized: "StatusBarJob.DetailedDescription",
                      defaultValue: "Shows the currently running job. If space permits, parent process names are also shown.",
                      comment: "Description of the “Job Name” status bar component")
    }

    override func statusBarComponentExemplar(withBackgroundColor backgroundColor: NSColor,
                                             textColor: NSColor) -> Any {
        return "vim ◂ bash"
    }

    override func statusBarComponentCanStretch() -> Bool {
        return true
    }

    override var stringVariants: [String]? {
        guard let variants else {
            // Don't show a placeholder prior to the initial value.
            return [""]
        }
        if variants.contains(where: { !$0.isEmpty }) {
            DLog("Return valid cache: \(variants)")
            return variants
        }
        // Show a placeholder to avoid the component being hidden. In issue
        // 12514 we see that this could happen when launching a command when
        // the jobPid is stale but the process cache was updated.
        DLog("No jobs")
        return ["…"]
    }

    override func updateTextFieldIfNeeded() {
        setChain(ancestryChain(forPid: intVariable(iTermVariableKeySessionJobPid)))
        super.updateTextFieldIfNeeded()
    }

    // The value of a session variable holding a number, truncated to 32 bits
    // as a pid_t is, or 0 when the variable is unset or is not a number.
    private func intVariable(_ name: String) -> Int32 {
        return (scope?.value(forVariableName: name) as? NSNumber)?.int32Value ?? 0
    }

    // The names of the process `pid` and its ancestors, deepest first, ending
    // with the session's root process. A root process named login is left
    // out. With no root pid only the process itself is named.
    @objc(newAncestryChainForPid:)
    private func ancestryChain(forPid pid: Int32) -> [String] {
        let sessionTaskPid = intVariable(iTermVariableKeySessionEffectiveSessionRootPid)
        var current = delegate?.statusBarComponentProcessInfoProvider()?.processInfo(for: pid)
        var chain = [String]()
        while let info = current {
            if info.processID == sessionTaskPid && info.name == "login" {
                // Don't include login.
                DLog("Exclude login")
                break
            }
            DLog("Add \(info)")
            chain.append(info.argv0 ?? info.name ?? "?")
            if info.processID == sessionTaskPid || sessionTaskPid == 0 {
                DLog("Stop with sessionTaskPid=\(sessionTaskPid)")
                break
            }
            current = info.parent
        }
        return chain
    }

    @objc(setChain:)
    private func setChain(_ newChain: [String]) {
        // Process names come from the system and may be in either Unicode
        // normalization form. NSArray compares them literally, where Swift's
        // == would find two spellings of the same name equal and keep
        // showing the old one.
        if let chain, (newChain as NSArray).isEqual(to: chain) {
            return
        }
        DLog("setChain:\(newChain)")
        chain = newChain
        variants = variants(ofChain: newChain)
    }

    // The chain's first name, then the first two joined, and so on.
    @objc(variantsOfChain:)
    private func variants(ofChain chain: [String]) -> [String] {
        return chain.indices.map { i in
            chain[...i].joined(separator: " ◂ ")
        }
    }

    override func statusBarComponentHandlesClicks() -> Bool {
        return true
    }

    // Clicks are handled by statusBarComponentDidClick(with:) alone.
    override func statusBarComponentMouseDown(with view: NSView) {
    }

    // Shows the session's job tree in a popover pointing at the component,
    // above a status bar at the top of the window and below one at the
    // bottom.
    override func statusBarComponentDidClick(with view: NSView) {
        let popover = NSPopover()
        popover.appearance = view.effectiveAppearance
        let viewController = iTermJobTreeViewController(processID: intVariable(iTermVariableKeySessionEffectiveSessionRootPid),
                                                        processInfoProvider: delegate?.statusBarComponentProcessInfoProvider())
        // Must be set before font, which loads the view and reads this in
        // awakeFromNib.
        viewController.useGlassEffectView = true
        viewController.font = font()
        popover.contentViewController = viewController
        popover.contentSize = viewController.view.frame.size
        popover.behavior = .semitransient
        // A stored position that is neither top nor bottom opens the popover
        // below the component, as for a status bar at the bottom.
        let preferredEdge: NSRectEdge
        switch iTermStatusBarPosition(rawValue: iTermPreferences.unsignedInteger(forKey: kPreferenceKeyStatusBarPosition)) {
        case .top?:
            preferredEdge = .maxY
        case .bottom?:
            preferredEdge = .minY
        default:
            preferredEdge = .minY
        }
        let relativeView = view.subviews.first ?? view
        var rect = relativeView.bounds
        rect.size.width = statusBarComponentMinimumWidth()
        popover.show(relativeTo: rect, of: relativeView, preferredEdge: preferredEdge)
        viewController.sizeOutlineViewToFit()
    }

    // MARK: - ProcessInfoProvider

    // These forward to the delegate's process info provider and do nothing,
    // or answer nil or false, when there is none.

    @objc(processInfoForPid:)
    func processInfo(for pid: pid_t) -> iTermProcessInfo? {
        return delegate?.statusBarComponentProcessInfoProvider()?.processInfo(for: pid)
    }

    @objc(setNeedsUpdate:)
    func setNeedsUpdate(_ needsUpdate: Bool) {
        delegate?.statusBarComponentProcessInfoProvider()?.setNeedsUpdate(needsUpdate)
    }

    @objc(requestImmediateUpdateWithCompletionBlock:)
    func requestImmediateUpdate(completion: @escaping () -> Void) {
        delegate?.statusBarComponentProcessInfoProvider()?.requestImmediateUpdate(completion: completion)
    }

    @objc
    func updateSynchronously() {
        delegate?.statusBarComponentProcessInfoProvider()?.updateSynchronously()
    }

    @objc(deepestForegroundJobForPid:)
    func deepestForegroundJob(for pid: pid_t) -> iTermProcessInfo? {
        return delegate?.statusBarComponentProcessInfoProvider()?.deepestForegroundJob(for: pid)
    }

    @objc(registerTrackedPID:)
    func registerTrackedPID(_ pid: pid_t) {
        delegate?.statusBarComponentProcessInfoProvider()?.register(trackedPID: pid)
    }

    @objc(unregisterTrackedPID:)
    func unregisterTrackedPID(_ pid: pid_t) {
        delegate?.statusBarComponentProcessInfoProvider()?.unregister(trackedPID: pid)
    }

    @objc(processIsDirty:)
    func processIsDirty(_ pid: pid_t) -> Bool {
        return delegate?.statusBarComponentProcessInfoProvider()?.processIsDirty(pid) ?? false
    }
}
