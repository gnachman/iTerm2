//
//  ToolStatus.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/5/26.
//

import Foundation

@objc
class ToolStatus: NSView {
    private var scrollView: NSScrollView?
    private var _tableView: NSTableView?
    private var measuringCell: ToolStatusCellView?
    private var token: NotifyingDictionaryObserverToken!
    private var disableSelectionCount = 0
    private var helpButton: PopoverHelpButton!
    private var settingsButton: NSButton!
    private var notifyButton: NSButton!
    private var snoozeButton: NSButton!
    private static let buttonHeight: CGFloat = 23
    private static let margin: CGFloat = 5
    static let statusToolLastUseUserDefaultsKey = "NoSyncStatusToolLastUseDate"

    private struct Status: Comparable {
        var tabStatus: iTermSessionTabStatus {
            didSet {
                lastChanged = NSDate.it_timeSinceBoot()
            }
        }
        var sessionID: String
        var lastChanged = NSDate.it_timeSinceBoot()
        // Snoozed rows sink to the bottom of the list and render dimmed.
        // This is transient per-tool UI state, not part of the session's
        // tab status, so it lives here rather than in iTermSessionTabStatus.
        var snoozed = false

        static func < (lhs: ToolStatus.Status, rhs: ToolStatus.Status) -> Bool {
            if lhs.snoozed != rhs.snoozed {
                // Snoozed entries always sort after un-snoozed ones,
                // regardless of priority or recency.
                return !lhs.snoozed
            }
            if lhs.tabStatus.priority != rhs.tabStatus.priority {
                return lhs.tabStatus.priority < rhs.tabStatus.priority
            }
            if lhs.lastChanged != rhs.lastChanged {
                // Let stale ones rise to the top
                return lhs.lastChanged < rhs.lastChanged
            }
            return lhs.sessionID < rhs.sessionID
        }
    }

    // The full per-session model, kept sorted. This is the source of truth and
    // is what the merge-off code path animates directly.
    private var statuses = [Status]()
    // What the table actually renders. Equal to `statuses` when workgroup
    // merging is off; otherwise each workgroup collapses to one representative
    // row here while `statuses` keeps every session.
    private var displayedStatuses = [Status]()
    // The table's rows: each displayed status, followed by its OSC 7501
    // records when it has more than one (see childRows). Every row knows
    // which session it belongs to, so selection, snooze and the bell act on
    // that session whichever of its rows was clicked.
    private var displayedRows = [Row]()

    /// One record (or, in a merged workgroup, one member's plain status)
    /// listed under its session's row.
    struct ChildRow {
        /// The session the record belongs to. In a merged workgroup that
        /// may be a member other than the one the row above stands for.
        var sessionID: String
        /// Identifies the record within its session (its id path; empty for
        /// the root record). Labels can repeat, since siblings may share a
        /// title, so this is what tells rows apart. A merged member listed by
        /// its plain status has no records and uses the empty key.
        var recordKey: String
        var label: String
        /// The status text, as StatusPrioritySettings matches it.
        var statusText: String
        var indicatorColor: iTermSRGBColor?
        var statusTextColor: iTermSRGBColor?
        var progress: Int?
        var detail: String?
        /// Seconds since boot.
        var updatedAt: TimeInterval
        /// Whether the session it belongs to is snoozed. In a merged
        /// workgroup each peer can be snoozed on its own.
        var snoozed = false
    }

    private enum Row {
        case session(Status, hasChildren: Bool)
        case child(Status, ChildRow)
        // Records past the cap, named in a tooltip.
        case more(Status, hidden: [ChildRow])

        var status: Status {
            switch self {
            case .session(let status, _), .child(let status, _), .more(let status, _):
                return status
            }
        }

        /// The session the row is about. A child row is about the session
        /// its record came from, so clicking it reveals that member.
        var sessionID: String {
            switch self {
            case .child(_, let child):
                return child.sessionID
            case .session(let status, _), .more(let status, _):
                return status.sessionID
            }
        }
    }

    /// How many records a session lists before the rest are summarized.
    static let maximumChildRows = 4

    /// Identifies a child row across reloads, which rebuild every row.
    struct ChildKey: Equatable {
        var sessionID: String
        var recordKey: String
    }

    // The child row the user last clicked. It keeps the selection for as long
    // as its session is the active one, so the click visibly took; otherwise
    // the selection would snap back to the session's own row and the click
    // would look like it did nothing.
    private var selectedChild: ChildKey?
    // Coalesce bursts of status changes from the controller. Triggers can fire
    // several times in quick succession (e.g. an Idle match followed immediately
    // by a Working match when an interactive TUI repaints); collecting them and
    // applying the net effect avoids spurious row-slide animations.
    private static let debounceInterval: TimeInterval = 0.05
    private var pendingKeys = Set<String>()
    private var pendingFlush: DispatchWorkItem?
    // Some session's records changed since the last flush.
    private var recordsChanged = false
    // Coalesce the shortcut reloads one user action triggers. A single tab
    // switch posts three of them: iTermSessionBecameKey from both
    // -[PTYTab setActiveSession:updateActivityCounter:] and
    // -[PseudoTerminal tabView:didSelectTabViewItem:], plus
    // iTermSelectedTabDidChange from the latter. They all want the same
    // thing, so do it once at the end of the current runloop pass rather
    // than rebuilding every row three times. The async joiner (not the
    // debounce interval above) keeps the shortcut labels landing in the
    // same frame as the switch.
    private let shortcutReloadJoiner = IdempotentOperationJoiner.asyncJoiner(.main)
    // Set when a shortcut reload was skipped because the tool is not
    // visible (the toolbelt is hidden, or its window is miniaturized or
    // ordered out), so it can be honored as soon as it is visible again.
    var missedShortcutReloadWhileHidden = false
    // Counts reloads that reached the table, so tests can pin the
    // coalescing contract. Internal (not private) for the same reason
    // resolveSessionForReload is.
    var shortcutReloadCount = 0
    // Snooze is shared with the tab bar and kept by SessionStatusController:
    // snoozed rows sink to the bottom and render dimmed, and wake when their
    // status next changes.
    private func isSnoozed(_ sessionID: String) -> Bool {
        return SessionStatusController.instance.isSnoozed(sessionID: sessionID)
    }
    // Holds the memoized lookup result weakly, so a key present with a
    // now-nil session means "was resolved, but that session has since
    // died" — which resolveSessionForReload reports the same as a miss
    // (nil), blanking the cell. This makes the memo self-healing for
    // session deaths: even if some reload path forgets to drop it, a
    // dead session can never be rendered as alive, and a terminated
    // session isn't retained for the rest of the cycle.
    private final class WeakSessionBox {
        weak var session: PTYSession?
        init(_ session: PTYSession?) { self.session = session }
    }
    // Per-reload session-resolution memo. configureCell runs twice per
    // row per reload (height pass + view pass) and an unresolvable
    // GUID pays the full five-leg session-lookup walk on every miss,
    // so each reload entry point drops the memo and the passes share
    // one resolution per GUID. The box records known misses too. The
    // weak box bounds correctness on deaths; the explicit clears (one
    // per reload entry point) handle the opposite direction, where a
    // previously-unresolvable GUID becomes resolvable.
    private var resolvedSessionsForReload: [String: WeakSessionBox] = [:]

    // Internal (not private) so tests can pin the memo/invalidate
    // contract without standing up the whole toolbelt table pipeline.
    func resolveSessionForReload(guid: String) -> PTYSession? {
        if let box = resolvedSessionsForReload[guid] {
            return box.session
        }
        let session = iTermController.sharedInstance()?.anySession(withGUID: guid)
        resolvedSessionsForReload[guid] = WeakSessionBox(session)
        return session
    }

    // Seeds one row per session ID. The real path goes through
    // windowContains(sessionGUID:), which needs a toolbelt delegate a test
    // cannot provide. The IDs need not resolve to live sessions:
    // configureCell(_:for:) blanks a row whose session is gone.
    func setStatusesForTesting(sessionIDs: [String]) {
        statuses = sessionIDs.map { sessionID in
            makeStatus(tabStatus: iTermSessionTabStatus(sessionID: sessionID), sessionID: sessionID)
        }.sorted()
        rebuildDisplayed()
        _tableView?.reloadData()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        // Help button
        // Made when clicked: it names a place in Settings, and finding that may load the Settings window.
        helpButton = PopoverHelpButton(makeHelpText: { Self.helpMarkdown })
        helpButton.controlSize = .small
        helpButton.sizeToFit()
        helpButton.autoresizingMask = [.minXMargin]
        addSubview(helpButton)

        // Settings button
        settingsButton = NSButton(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        settingsButton.bezelStyle = .regularSquare
        settingsButton.isBordered = false
        settingsButton.image = NSImage(systemSymbolName: "gearshape",
                                       accessibilityDescription: String(localized: "ToolStatus.SettingsAccessibility", defaultValue: "Settings", comment: "Accessibility description for the settings button"))
        settingsButton.imagePosition = .imageOnly
        settingsButton.target = self
        settingsButton.action = #selector(showSettings(_:))
        settingsButton.autoresizingMask = []
        addSubview(settingsButton)

        // Notify toggle — bottom-left. When armed, the next time any visible
        // session's waiting/idle/busy status text changes we show an alert and
        // disarm ourselves.
        notifyButton = NSButton(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        notifyButton.bezelStyle = .regularSquare
        notifyButton.setButtonType(.toggle)
        notifyButton.isBordered = false
        notifyButton.imagePosition = .imageOnly
        notifyButton.target = self
        notifyButton.action = #selector(toggleNotify(_:))
        notifyButton.autoresizingMask = []
        updateNotifyButtonAppearance()
        addSubview(notifyButton)

        // Snooze toggle — right of the notify button. Enabled only when a row
        // is selected; toggles snooze on the selected session's workgroup,
        // exactly like the row's right-click Snooze menu item.
        snoozeButton = NSButton(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        snoozeButton.bezelStyle = .regularSquare
        snoozeButton.setButtonType(.toggle)
        snoozeButton.isBordered = false
        snoozeButton.imagePosition = .imageOnly
        snoozeButton.target = self
        snoozeButton.action = #selector(toggleSnoozeButton(_:))
        snoozeButton.autoresizingMask = []
        updateSnoozeButtonAppearance()
        addSubview(snoozeButton)

        scrollView = NSScrollView.scrollViewWithTableViewForToolbelt(container: self,
                                                                     insets: NSEdgeInsets(),
                                                                     rowHeight: 0,
                                                                     keyboardNavigable: false)
        _tableView = scrollView!.documentView! as? NSTableView
        _tableView!.allowsMultipleSelection = false
        _tableView!.reloadData()
        _tableView!.backgroundColor = .clear
        // Right-click menu for snoozing rows. Populated per right-click in
        // menuNeedsUpdate from the table's clickedRow.
        let rowMenu = NSMenu()
        rowMenu.delegate = self
        _tableView!.menu = rowMenu
        relayout()
        token = SessionStatusController.instance.addObserver { [weak self] key, value, change in
            self?.didChange(key: key, value: value, change: change)
        }
        let nc = NotificationCenter.default
        nc.addObserver(self,
                       selector: #selector(activeSessionDidChange(_:)),
                       name: NSNotification.Name(iTermSessionBecameKey),
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(needsShortcutReload(_:)),
                       name: .psmModifierChanged,
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(needsShortcutReload(_:)),
                       name: .init("iTermNumberOfSessionsDidChange"),
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(needsShortcutReload(_:)),
                       name: .init(iTermSelectedTabDidChange),
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(needsShortcutReload(_:)),
                       name: .iTermTabDidChangePositionInWindow,
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(snoozeDidChange(_:)),
                       name: SessionStatusController.snoozeDidChangeNotification,
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(prioritiesDidChange(_:)),
                       name: StatusPrioritySettings.didChangeNotification,
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(statusColorsDidChange(_:)),
                       name: StatusPrioritySettings.colorsDidChangeNotification,
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(programStatusRecordsDidChange(_:)),
                       name: ProgramStatusController.recordsDidChangeNotificationName,
                       object: nil)
        // The armed state now lives in the centralized controller (so the
        // Window menu and Cockpit share it); keep the bell in sync when it
        // changes from anywhere.
        nc.addObserver(self,
                       selector: #selector(notifyArmedDidChange(_:)),
                       name: NotifyOnStatusChangeController.armedDidChangeNotification,
                       object: nil)
    }

    required init!(frame: NSRect, url: URL!, identifier: String!) {
        it_fatalError()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }
}

extension ToolStatus: ToolbeltTool {
    func minimumHeight() -> CGFloat {
        return 36.0
    }

    static func isDynamic() -> Bool {
        return false
    }

    static var supportedProfileTypes: ProfileType {
        ProfileType(rawValue: ProfileType.terminal.rawValue | ProfileType.browser.rawValue)
    }

    @objc func shutdown() {
    }

    @objc func relayout() {
        let m = Self.margin
        let bh = Self.buttonHeight

        // Help button — bottom-right
        helpButton.frame = NSRect(x: frame.width - helpButton.frame.width,
                                  y: 2,
                                  width: helpButton.frame.width,
                                  height: helpButton.frame.height)

        // Settings button — left of help
        settingsButton.frame = NSRect(x: helpButton.frame.origin.x - settingsButton.frame.width - m,
                                      y: 0,
                                      width: settingsButton.frame.width,
                                      height: settingsButton.frame.height)

        // Notify toggle — bottom-left
        notifyButton.frame = NSRect(x: 0,
                                    y: 0,
                                    width: notifyButton.frame.width,
                                    height: notifyButton.frame.height)

        // Snooze toggle — right of the notify button
        snoozeButton.frame = NSRect(x: notifyButton.frame.maxX + m,
                                    y: 0,
                                    width: snoozeButton.frame.width,
                                    height: snoozeButton.frame.height)

        // Scroll view — above buttons
        let scrollY = bh + m
        scrollView!.frame = NSRect(x: 0, y: scrollY, width: frame.width, height: frame.height - scrollY)
        let contentSize = self.contentSize()
        _tableView!.frame = NSRect(origin: .zero, size: contentSize)
        if it_isVisible {
            iTermUserDefaults.userDefaults().set(Date.timeIntervalSinceReferenceDate,
                                                 forKey: Self.statusToolLastUseUserDefaultsKey)
        }
    }
}

// MARK: - NSView overrides
extension ToolStatus {
    @objc override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        relayout()
    }

    override func viewDidMoveToWindow() {
        let delegate = toolWrapper()?.delegate?.delegate
        RLog("ToolStatus viewDidMoveToWindow: window=\(window.d), delegate=\(delegate.d), statuses in controller=\(SessionStatusController.instance.statuses.keys.map { $0 })")
        // The fresh reload below is authoritative — drop any in-flight debounced work.
        resolvedSessionsForReload.removeAll()
        pendingFlush?.cancel()
        pendingFlush = nil
        pendingKeys.removeAll()
        // The joiner has no transient cancel (invalidate() is permanent), so
        // a shortcut reload already queued for this runloop pass still fires
        // after the reload below. That costs one redundant pass over a
        // toolbelt-sized table on a cold path (the tool entering or leaving a
        // window), which is not worth a new primitive. Same bargain
        // ChatInputView.layout() makes with its layoutJoiner.
        missedShortcutReloadWhileHidden = false
        registerWindowVisibilityObserver()
        statuses = SessionStatusController.instance.statuses.values.compactMap { status in
            let contains = windowContains(sessionGUID: status.sessionID)
            DLog("ToolStatus viewDidMoveToWindow: sessionID=\(status.sessionID) contains=\(contains) hasActive=\(status.hasActiveStatus)")
            if contains {
                return makeStatus(tabStatus: status, sessionID: status.sessionID)
            } else {
                return nil
            }
        }.sorted()
        DLog("ToolStatus viewDidMoveToWindow: populated \(statuses.count) statuses")
        rebuildDisplayed()
        _tableView?.reloadData()
        updateSelectionWithoutChangingFirstResponder()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        payBackMissedShortcutReload()
    }

    // viewDidUnhide() covers the toolbelt being shown again, but not the
    // window itself coming back from being miniaturized or ordered out.
    // The window's occlusion state changes in both cases. Scoped to our
    // own window so other windows' changes don't wake this tool.
    private func registerWindowVisibilityObserver() {
        let nc = NotificationCenter.default
        nc.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        guard let window else {
            return
        }
        nc.addObserver(self,
                       selector: #selector(windowOcclusionStateDidChange(_:)),
                       name: NSWindow.didChangeOcclusionStateNotification,
                       object: window)
    }

    @objc
    private func windowOcclusionStateDidChange(_ notification: Notification) {
        payBackMissedShortcutReload()
    }

    // Pays back a reload that was skipped while the tool was not visible.
    private func payBackMissedShortcutReload() {
        guard missedShortcutReloadWhileHidden, it_isVisible else {
            return
        }
        missedShortcutReloadWhileHidden = false
        setNeedsShortcutReload()
    }
}

// MARK: - Actions
extension ToolStatus {
    @objc func showSettings(_ sender: Any?) {
        StatusPrioritySettings.shared.showSettingsPopover(
            relativeTo: settingsButton.bounds,
            of: settingsButton,
            preferredEdge: .maxY)
    }

    /// A color override changed. This follows a color picker live and
    /// colors do not affect order, so redraw the visible rows without
    /// re-sorting. prioritiesDidChange re-sorts once the change is saved.
    @objc func statusColorsDidChange(_ notification: Notification) {
        guard let tableView = _tableView else {
            return
        }
        let visible = tableView.rows(in: tableView.visibleRect)
        guard visible.length > 0 else {
            return
        }
        tableView.reloadData(forRowIndexes: IndexSet(integersIn: visible.lowerBound..<visible.upperBound),
                             columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
    }

    @objc func prioritiesDidChange(_ notification: Notification) {
        // Fires for priority-order edits and for toggling workgroup merging.
        // Re-sort the full model, recompute the rendered view, and reload.
        resolvedSessionsForReload.removeAll()
        statuses.sort()
        rebuildDisplayed()
        _tableView?.reloadData()
        updateSelectionWithoutChangingFirstResponder()
    }

    static var helpMarkdown: String { String(localized: "ToolStatus.HelpMarkdownIn", defaultValue: """
    ## Session Status

    The **Session Status** tool shows the status of sessions across all tabs. Each entry displays the \
    session name, a colored indicator dot, status text, and a keyboard shortcut to jump to that session.

    ### Setting Status

    **Triggers:** Add a **Set Tab Status** trigger in “\(SettingsPathReference.triggers.path)”. \
    It lets you set the status text, dot color, and text color when a regex matches terminal output.

    **Control Sequence (OSC 21337):** Programs can set tab status directly:

    `printf '\\e]21337;status=Working;indicator=#ffa500\\a'`

    Supported keys (separated by `;`):

    * `status=TEXT` — Sets the status text (e.g., \u{201c}Working\u{201d}, \u{201c}Waiting\u{201d}).
    * `indicator=COLOR` — Sets the dot color.
    * `status-color=COLOR` — Sets the status text color.
    * `detail=TEXT` — Sets optional detail text shown below the status (wraps up to 3 lines).

    Colors use xterm format: `rgb:RR/GG/BB` (hex, 1–4 digits per component) or `#RRGGBB`.

    Set a key to empty to clear it: `status=` clears the status text.

    **Clear all status:** `printf '\\e]21337;status=;indicator=\\a'`

    **Program Status Protocol (OSC 7501):** A program can report that it is idle, working, \
    waiting on you, done, or failed, and can report on several tasks at once. A session with \
    more than one lists up to four of them, most urgent first, under its own row.

    ### Priority Sorting

    Sessions are sorted by priority. Click the ⚙ button to configure which status \
    keywords have the highest priority. The default order is: waiting, done, error, working, idle.

    ### Snoozing

    Right-click a row and choose **Snooze** to move it to the bottom of the list and \
    dim it, either until its status changes or for a fixed time. A snoozed entry \
    automatically un-snoozes the next time its status changes, or when its time is up.
    """, comment: "Help text shown for the Session Status toolbelt tool. %@ is the path to a setting in Settings, such as “Settings › Profiles › Triggers”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”).") }
}

// MARK: - Private methods
private extension ToolStatus {
    @objc
    func activeSessionDidChange(_ notification: Notification) {
        if window == nil {
            return
        }
        updateSelectionWithoutChangingFirstResponder()
        needsShortcutReload(notification)
        // The window guid is derived from the active session, so refresh
        // the bell once the window is established (e.g. the toolbelt was
        // opened for a window that was already armed elsewhere).
        updateNotifyButtonAppearance()
    }

    @objc
    func needsShortcutReload(_ notification: Notification) {
        setNeedsShortcutReload()
    }

    // Schedules one reload for the end of the current runloop pass,
    // collapsing the burst of notifications a single tab switch produces.
    func setNeedsShortcutReload() {
        shortcutReloadJoiner.setNeedsUpdate { [weak self] in
            self?.reloadShortcuts()
        }
    }

    private func reloadShortcuts() {
        // Hiding the toolbelt sets its `hidden` flag rather than taking it
        // out of the window, so this tool keeps receiving notifications and
        // `window` stays non-nil - which is why the window check in
        // activeSessionDidChange(_:) does not cover this case. Neither does
        // it cover a miniaturized or ordered-out window. Rebuilding rows
        // nobody can see is pure cost, so remember the debt and pay it in
        // payBackMissedShortcutReload() once the tool is visible again.
        if !it_isVisible {
            missedShortcutReloadWhileHidden = true
            return
        }
        missedShortcutReloadWhileHidden = false
        guard let tableView = _tableView, !displayedRows.isEmpty else {
            return
        }
        shortcutReloadCount += 1
        // Session/tab topology changed (these notifications include
        // session creation/destruction), so resolvability may have too.
        resolvedSessionsForReload.removeAll()
        // Active-session changes can shift many rows at once (every
        // peer-of-focus row gains or loses its ⌥⇧⌘N shortcut), so
        // reload all rows rather than chase a per-row diff that has
        // to stay in sync with the active-session computation. The
        // toolbelt is small so the cost is trivial;
        // reloadData(forRowIndexes:) preserves selection/scroll,
        // unlike full reloadData().
        let allRows = IndexSet(integersIn: 0..<displayedRows.count)
        tableView.reloadData(forRowIndexes: allRows,
                             columnIndexes: IndexSet(integer: 0))
    }

    func updateSelectionWithoutChangingFirstResponder() {
        disableSelectionCount += 1
        defer {
            disableSelectionCount -= 1
        }
        let guid = toolWrapper()?.delegate?.delegate?.toolbeltCurrentSessionGUID()
        let activeGroup = guid.map { Self.groupKey(forSessionID: $0) }
        let selectable: [SelectableRow] = displayedRows.map { row in
            switch row {
            case .session(let status, _):
                let matches: Bool
                if mergeWorkgroups {
                    // The active session may be a non-representative peer
                    // that has no row of its own, so match by workgroup.
                    matches = activeGroup != nil && Self.groupKey(forSessionID: status.sessionID) == activeGroup
                } else {
                    matches = status.sessionID == guid
                }
                return .session(matchesActive: matches)
            case .child(_, let child):
                return .child(ChildKey(sessionID: child.sessionID, recordKey: child.recordKey))
            case .more:
                return .more
            }
        }
        let i = Self.rowToSelect(selectable, activeSessionID: guid, clickedChild: selectedChild)
        // Forget the clicked child once the selection has moved off it.
        var stillOnClickedChild = false
        if let i, case .child(let key) = selectable[i] {
            stillOnClickedChild = key == selectedChild
        }
        if !stillOnClickedChild {
            selectedChild = nil
        }
        if let i {
            _tableView?.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        } else {
            _tableView?.selectRowIndexes(IndexSet(), byExtendingSelection: false)
        }
        // This programmatic change skips tableViewSelectionDidChange (it's
        // suppressed by disableSelectionCount), so refresh the buttons here.
        updateNotifyButtonAppearance()
        updateSnoozeButtonAppearance()
    }

    // MARK: - Status-change notifications

    // What the bell acts on: the selected session if a row is selected,
    // otherwise the whole window.
    private enum NotifyTarget {
        case session(String)
        case window(String)
    }

    // Note: the session target is NOT gated on the GUID resolving via
    // anySession(withGUID:). NotifyOnStatusChangeController arms and
    // fires purely off the status dictionary keyed by GUID, so arming
    // works even for a session the lookup can't reach (the blank-row
    // shape); only a genuinely exited session leaves the bell armed
    // forever, which is harmless and less surprising than silently
    // rescoping the click to the whole window.
    private var notifyTarget: NotifyTarget? {
        if let row = _tableView?.selectedRow, row >= 0, row < displayedRows.count {
            return .session(displayedRows[row].sessionID)
        }
        if let windowGuid {
            return .window(windowGuid)
        }
        return nil
    }

    // The bell toggles the centralized armed state for the current target.
    // The button's visual state is driven by the controller (via
    // notifyArmedDidChange) and the selection, not by the click itself.
    @objc private func toggleNotify(_ sender: NSButton) {
        let controller = NotifyOnStatusChangeController.instance
        switch notifyTarget {
        case .session(let guid):
            controller.toggleSessionArmed(forGuid: guid)
        case .window(let guid):
            controller.toggleWindowArmed(forGuid: guid)
        case nil:
            break
        }
        updateNotifyButtonAppearance()
    }

    @objc private func notifyArmedDidChange(_ notification: Notification) {
        // This is a reload entry point like the others, so it must
        // drop the session memo too: a session can exit between
        // topology notifications, and rendering this reload from the
        // stale hit would resurrect the recycled-row symptom (and
        // retain the dead session) until the next flush.
        resolvedSessionsForReload.removeAll()
        updateNotifyButtonAppearance()
        // Per-session bell indicators may have changed; refresh visible
        // rows (preserves selection/scroll, unlike full reloadData()).
        if let tableView = _tableView, !displayedRows.isEmpty {
            tableView.reloadData(forRowIndexes: IndexSet(integersIn: 0..<displayedRows.count),
                                 columnIndexes: IndexSet(integer: 0))
        }
    }

    // The terminal guid of the window hosting this toolbelt, derived from
    // its current session (works even when the toolbelt is detached into
    // its own window).
    private var windowGuid: String? {
        guard let sessionGuid = toolWrapper()?.delegate?.delegate?.toolbeltCurrentSessionGUID(),
              !sessionGuid.isEmpty else {
            return nil
        }
        return iTermController.sharedInstance()?
            .windowForSession(withGUID: sessionGuid)?.terminalGuid
    }

    private func updateNotifyButtonAppearance() {
        // Resolve the target once; computing it involves table and
        // window lookups and this runs on every status flush.
        let target = notifyTarget
        let controller = NotifyOnStatusChangeController.instance
        let armed: Bool
        let targetingSession: Bool
        switch target {
        case .session(let guid):
            armed = controller.isSessionArmed(forGuid: guid)
            targetingSession = true
        case .window(let guid):
            armed = controller.isWindowArmed(forGuid: guid)
            targetingSession = false
        case nil:
            armed = false
            targetingSession = false
        }
        let symbol: SFSymbol = armed ? .bellBadge : .bell
        notifyButton.state = armed ? .on : .off
        notifyButton.image = NSImage(systemSymbolName: symbol.rawValue,
                                     accessibilityDescription: String(localized: "ToolStatus.NotifyAccessibility", defaultValue: "Notify on status change", comment: "Accessibility description for the notify button"))
        if armed {
            notifyButton.toolTip = targetingSession
                ? String(localized: "ToolStatus.WatchingTooltipSession", defaultValue: "Watching the selected session for a status change. An alert will appear on the next change, then turn this off.", comment: "Tooltip for the notify button when armed and targeting the selected session")
                : String(localized: "ToolStatus.WatchingTooltipWindow", defaultValue: "Watching this window for a session status change. An alert will appear on the next change, then turn this off.", comment: "Tooltip for the notify button when armed and watching the whole window")
        } else {
            notifyButton.toolTip = targetingSession
                ? String(localized: "ToolStatus.NotifyTooltipSession", defaultValue: "Notify with an alert when the selected session’s status changes.", comment: "Tooltip for the notify button when disarmed and targeting the selected session")
                : String(localized: "ToolStatus.NotifyTooltipWindow", defaultValue: "Notify with an alert when any session in this window changes status.", comment: "Tooltip for the notify button when disarmed and watching the whole window")
        }
    }

    // A session's records changed. That need not change its tab status, which
    // is what the controller reports, so it is queued like a status change but
    // without touching the model: the session keeps its place and its snooze.
    @objc private func programStatusRecordsDidChange(_ notification: Notification) {
        guard let guid = notification.object as? String,
              displayedStatuses.contains(where: { $0.sessionID == guid }) || mergeWorkgroups else {
            return
        }
        recordsChanged = true
        if pendingFlush != nil {
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.flushPendingChanges() }
        pendingFlush = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounceInterval, execute: work)
    }

    func didChange(key: String, value: iTermSessionTabStatus?, change: NotifyingDictionaryChange) {
        DLog("ToolStatus didChange enqueue: key=\(key) change=\(change) window=\(window.d)")
        pendingKeys.insert(key)
        if pendingFlush != nil {
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.flushPendingChanges() }
        pendingFlush = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounceInterval, execute: work)
    }

    private func flushPendingChanges() {
        resolvedSessionsForReload.removeAll()
        pendingFlush = nil
        let keys = pendingKeys
        pendingKeys.removeAll()
        if keys.isEmpty && !recordsChanged {
            return
        }
        // Some changes can't be animated row by row, so update the model and
        // rebuild the view in one reload instead:
        // - In merge mode a single session change can add, remove, or move a
        //   workgroup's representative row, and which row is representative
        //   depends on the group's other members. Those reorderings can't be
        //   derived locally.
        // - Rows that list records come and go with the records, and their
        //   positions follow from the session's.
        if mergeWorkgroups || displayedRows.count != displayedStatuses.count || recordsChanged {
            recordsChanged = false
            for key in keys {
                applyModelChange(forKey: key)
            }
            rebuildDisplayed()
            _tableView?.reloadData()
            updateSelectionWithoutChangingFirstResponder()
            return
        }
        // The session's iTermSessionTabStatus is a stable per-session reference
        // whose state accumulates across partial updates, so the canonical
        // current state is whatever the controller holds right now. Compare
        // local presence to controller presence to derive the effective change:
        // [.removed, .added] collapses to .updated, [.added, .removed] to a no-op.
        // Merge off: animate each row. Wrap the whole loop so multi-key bursts
        // coalesce into one animation instead of N cascading ones (the inner
        // begin/endUpdates inside animateRowMutation become harmless nested
        // calls).
        _tableView?.beginUpdates()
        for key in keys {
            let mutation = applyModelChange(forKey: key)
            // displayedStatuses mirrors statuses exactly while merging is off;
            // sync it before animating so the indices the mutation reports line
            // up with what the table reads back.
            displayedStatuses = statuses
            displayedRows = statuses.map { .session($0, hasChildren: false) }
            animateRowMutation(mutation)
        }
        _tableView?.endUpdates()
        // A change can give a session a second record to list.
        rebuildDisplayed()
        if displayedRows.count != displayedStatuses.count {
            _tableView?.reloadData()
        }
        // A status change can auto-un-snooze a row, shifting the snoozed/active
        // boundary onto a row the per-row animation above didn't reload. Refresh
        // the separator on every row so the divider lands in the right place.
        refreshSeparators()
        updateSelectionWithoutChangingFirstResponder()
    }

    /// Re-renders every row so each cell's snoozed-group divider reflects the
    /// current ordering. Cheap (the toolbelt is small) and preserves selection
    /// and scroll, unlike a full reloadData(). No-op when nothing is snoozed.
    private func refreshSeparators() {
        guard statuses.contains(where: { $0.snoozed }),
              let tableView = _tableView,
              !displayedRows.isEmpty else {
            return
        }
        tableView.reloadData(forRowIndexes: IndexSet(integersIn: 0..<displayedRows.count),
                             columnIndexes: IndexSet(integer: 0))
    }

    /// Describes how a single key's change moved the corresponding row within
    /// the full `statuses` model, so the merge-off path can animate the table.
    private enum RowMutation {
        case none
        case inserted(at: Int)
        case removed(from: Int)
        case moved(from: Int, to: Int)
    }

    /// Reconciles `statuses` with the controller's current state for one key and
    /// returns how the corresponding row moved. Mutates the model only; never
    /// touches the table.
    @discardableResult
    private func applyModelChange(forKey key: String) -> RowMutation {
        let inLocal = statuses.contains { $0.sessionID == key }
        let current = SessionStatusController.instance.statuses[key]
        switch (inLocal, current) {
        case (false, .some(let v)):
            return mutateModel(key: key, value: v, change: .added)
        case (true, .some(let v)):
            return mutateModel(key: key, value: v, change: .updated)
        case (true, .none):
            return mutateModel(key: key, value: nil, change: .removed)
        case (false, .none):
            return .none
        }
    }

    private func mutateModel(key: String,
                             value: iTermSessionTabStatus?,
                             change: NotifyingDictionaryChange) -> RowMutation {
        DLog("ToolStatus mutateModel: key=\(key) change=\(change) window=\(window.d)")
        switch change {
        case .added:
            let contains = windowContains(sessionGUID: key)
            DLog("ToolStatus didChange .added: contains=\(contains)")
            guard contains else {
                return .none
            }
            var updated = statuses
            updated.append(makeStatus(tabStatus: value!, sessionID: key))
            updated.sort()
            guard let j = updated.firstIndex(where: { $0.sessionID == key }) else {
                return .none
            }
            statuses = updated
            return .inserted(at: j)
        case .removed:
            guard let i = statuses.firstIndex(where: { $0.sessionID == key }) else {
                return .none
            }
            statuses.remove(at: i)
            return .removed(from: i)
        case .updated:
            guard windowContains(sessionGUID: key) else {
                return .none
            }
            guard let i = statuses.firstIndex(where: { $0.sessionID == key }) else {
                it_assert(false, "mutateModel(.updated) for \(key) but session is not in statuses; applyModelChange should only route here when inLocal is true")
                return .none
            }
            // SessionStatusController has already woken a snoozed session,
            // so makeStatus gives snoozed == false.
            var updated = statuses
            updated[i] = makeStatus(tabStatus: value!, sessionID: key)
            updated.sort()
            guard let j = updated.firstIndex(where: { $0.sessionID == key }) else {
                return .none
            }
            statuses = updated
            return .moved(from: i, to: j)
        }
    }

    private func animateRowMutation(_ mutation: RowMutation) {
        switch mutation {
        case .none:
            break
        case .inserted(let j):
            _tableView?.beginUpdates()
            _tableView?.insertRows(at: IndexSet(integer: j))
            _tableView?.endUpdates()
        case .removed(let i):
            _tableView?.beginUpdates()
            _tableView?.removeRows(at: IndexSet(integer: i))
            _tableView?.endUpdates()
        case .moved(let i, let j):
            _tableView?.beginUpdates()
            if i != j {
                _tableView?.moveRow(at: i, to: j)
            }
            _tableView?.reloadData(forRowIndexes: IndexSet(integer: j), columnIndexes: IndexSet(integer: 0))
            // reloadData reloads cell content but keeps the cached row height;
            // detail text can wrap 1–3 lines so height must be recomputed
            // whenever tabStatus changes.
            _tableView?.noteHeightOfRows(withIndexesChanged: IndexSet(integer: j))
            _tableView?.endUpdates()
        }
    }

    private var mergeWorkgroups: Bool {
        StatusPrioritySettings.shared.mergeWorkgroups
    }

    /// Recomputes the table-facing `displayedStatuses` from the full model.
    func rebuildDisplayed() {
        if mergeWorkgroups {
            displayedStatuses = Self.mergeByWorkgroup(statuses)
        } else {
            displayedStatuses = statuses
        }
        displayedRows = []
        for status in displayedStatuses {
            let candidates = childCandidates(for: status)
            guard candidates.count > 1 else {
                displayedRows.append(.session(status, hasChildren: false))
                continue
            }
            let split = Self.childRows(candidates,
                                       limit: Self.maximumChildRows,
                                       priority: { StatusPrioritySettings.shared.priority(for: $0) })
            displayedRows.append(.session(status, hasChildren: true))
            displayedRows.append(contentsOf: split.shown.map { .child(status, $0) })
            if !split.hidden.isEmpty {
                displayedRows.append(.more(status, hidden: split.hidden))
            }
        }
    }

    /// What to list under a displayed status: its session's records, or in a
    /// merged workgroup every member's. A merged member with no records is
    /// listed by its plain status so the row accounts for everyone, but only
    /// when some member has records: a workgroup that uses none looks as it
    /// always has.
    private func childCandidates(for status: Status) -> [ChildRow] {
        let members = groupMemberSessionIDs(forRepresentative: status.sessionID)
        let prefixWithMember = members.count > 1
        var fromRecords = [ChildRow]()
        var fromStatuses = [ChildRow]()
        for memberID in members {
            guard let session = resolveSessionForReload(guid: memberID) else {
                continue
            }
            let memberName = prefixWithMember ? Self.memberName(session) : nil
            let records = session.programStatusControllerIfPresent?.displayRecords ?? []
            if !records.isEmpty {
                fromRecords.append(contentsOf: records.map {
                    Self.childRow($0, sessionID: memberID, memberName: memberName)
                })
            } else if let memberName,
                      let memberStatus = statuses.first(where: { $0.sessionID == memberID }),
                      memberStatus.tabStatus.hasActiveStatus {
                fromStatuses.append(Self.childRow(memberStatus, label: memberName))
            }
        }
        guard !fromRecords.isEmpty else {
            return []
        }
        return (fromRecords + fromStatuses).map { child in
            var child = child
            child.snoozed = isSnoozed(child.sessionID)
            return child
        }
    }

    private static func memberName(_ session: PTYSession) -> String {
        if let peer = session.peerDisplayLabel, !peer.isEmpty {
            return peer
        }
        return session.name.removingHTMLFromTabTitleIfNeeded()
    }

    private static func childRow(_ record: ProgramStatusDisplayRecord,
                                 sessionID: String,
                                 memberName: String?) -> ChildRow {
        let ownLabel: String? = record.isRoot ? nil : record.label
        let label: String
        switch (memberName, ownLabel) {
        case let (member?, own?):
            // Localization unneeded
            label = "\(member) \u{203A} \(own)"
        case let (member?, nil):
            label = member
        case let (nil, own?):
            label = own
        case (nil, nil):
            label = record.label ?? String(localized: "ToolStatus.RootRecordLabel",
                                           defaultValue: "Overall",
                                           comment: "Label in the Session Status tool for the status a program reports about itself as a whole, as opposed to one of the tasks it reports on")
        }
        return ChildRow(sessionID: sessionID,
                        recordKey: record.key,
                        label: label,
                        statusText: record.statusText,
                        indicatorColor: record.indicatorColor,
                        statusTextColor: record.statusTextColor,
                        progress: record.progress,
                        detail: record.detail,
                        updatedAt: record.updatedAt)
    }

    private static func childRow(_ status: Status, label: String) -> ChildRow {
        let tabStatus = status.tabStatus
        return ChildRow(sessionID: status.sessionID,
                        recordKey: "",
                        label: label,
                        statusText: tabStatus.statusText ?? "",
                        indicatorColor: tabStatus.hasIndicator ? tabStatus.indicatorColor : nil,
                        statusTextColor: tabStatus.hasStatusTextColor ? tabStatus.statusTextColor : nil,
                        progress: nil,
                        detail: tabStatus.detailText,
                        updatedAt: status.lastChanged)
    }

    /// Groups sessions by workgroup, keeping one representative per group, then
    /// sorts the representatives by the standard table order. Solo sessions (not
    /// in any workgroup) each remain their own entry.
    private static func mergeByWorkgroup(_ all: [Status]) -> [Status] {
        // The currently visible peer of a multi-peer switcher represents its
        // group outright (see mergeRepresentativePrefers). Resolve that set once
        // up front rather than re-walking each candidate's peer port inside the
        // pairwise reduce below.
        let visibleSessionIDs = visiblePeerSessionIDs(among: all)
        var representatives = [GroupKey: Status]()
        for status in all {
            let key = groupKey(forSessionID: status.sessionID)
            if let existing = representatives[key] {
                if mergePrefers(status, over: existing, visibleSessionIDs: visibleSessionIDs) {
                    representatives[key] = status
                }
            } else {
                representatives[key] = status
            }
        }
        return representatives.values.sorted()
    }

    /// The GUIDs that are the currently visible (active) peer of a peer switcher
    /// holding *more than one* realized peer. Such a session represents its
    /// merged workgroup row: it's the pane the user is actually looking at, so
    /// the row should mirror what they see rather than a buried sibling's stale
    /// status. A single-peer port is not a switcher and is left to the existing
    /// recency/priority rules.
    private static func visiblePeerSessionIDs(among all: [Status]) -> Set<String> {
        guard let controller = iTermController.sharedInstance() else {
            return []
        }
        var result = Set<String>()
        for status in all {
            guard let session = controller.anySession(withGUID: status.sessionID),
                  let port = session.peerPort,
                  port.realizedPeerSessions.count > 1,
                  let active = port.activeSession,
                  active.guid == status.sessionID else {
                continue
            }
            result.insert(status.sessionID)
        }
        return result
    }

    private static func groupKey(forSessionID sessionID: String) -> GroupKey {
        guard let session = iTermController.sharedInstance()?.anySession(withGUID: sessionID) else {
            return .solo(sessionID)
        }
        let workgroupInstanceID = iTermWorkgroupController.instance
            .workgroupInstance(on: session)?.instanceUniqueIdentifier
        let peerPortIdentity = session.peerPort.map { ObjectIdentifier($0) }
        return groupKey(sessionID: sessionID,
                        workgroupInstanceID: workgroupInstanceID,
                        peerPortIdentity: peerPortIdentity)
    }

    /// Within a workgroup, the representative is chosen in this order:
    ///
    /// 1. A non-snoozed member beats a snoozed one, so a snoozed member *loses*
    ///    representation and the merged row surfaces a live sibling rather than
    ///    one snoozed peer's stale status. A workgroup renders as snoozed
    ///    (dimmed, at the bottom) only when *every* member is snoozed.
    /// 2. Among equally-snoozed members, the currently visible peer of a
    ///    peer switcher wins: it's the pane the user is looking at, so the row
    ///    mirrors what they see. This is the reliable signal, unlike recency:
    ///    a busy code-review peer that's holding a stable status string stops
    ///    bumping `lastChanged`, so recency would wrongly promote a sibling
    ///    chat peer the moment it flips to idle even while the review keeps
    ///    working. (Sitting below snooze keeps a snoozed visible peer from
    ///    hiding a freshly-active buried sibling.)
    /// 3. Otherwise (no visible switcher peer, e.g. every member is buried, or
    ///    the group isn't a multi-peer switcher) fall back to recency, then
    ///    priority, then sessionID. `lastChanged` is a proxy for "last genuine
    ///    transition" because the status pipeline only notifies on real changes
    ///    (screenSetTabStatus bails when iTermSessionTabStatus.apply reports no
    ///    change), so repaint spam never bumps it.
    ///
    /// Note the representative choice is independent of the table's overall row
    /// ordering, which still sorts the chosen representatives by priority.
    private static func mergePrefers(_ candidate: Status,
                                     over current: Status,
                                     visibleSessionIDs: Set<String>) -> Bool {
        return mergeRepresentativePrefers(
            candidateVisible: visibleSessionIDs.contains(candidate.sessionID),
            candidateSnoozed: candidate.snoozed,
            candidateLastChanged: candidate.lastChanged,
            candidatePriority: candidate.tabStatus.priority,
            candidateSessionID: candidate.sessionID,
            currentVisible: visibleSessionIDs.contains(current.sessionID),
            currentSnoozed: current.snoozed,
            currentLastChanged: current.lastChanged,
            currentPriority: current.tabStatus.priority,
            currentSessionID: current.sessionID)
    }

    func contentSize() -> NSSize {
        var size = scrollView!.contentSize
        size.height = _tableView!.intrinsicContentSize.height
        return size
    }

    // Mirrors WorkgroupModeSwitcherItem's segment labels: a peer with a
    // configured custom peerSwitchShortcut shows that shortcut; otherwise
    // peers 1..8 get their numeric digit, the *last* peer gets ⌥⇧⌘9
    // (which is what activatePeer(byShortcutDigit: 9) does), and peers
    // between 9 and count-1 get nothing.
    func peerSwitchShortcutLabel(port: iTermWorkgroupPeerPort,
                                 peerID: String) -> String? {
        if let custom = port.customShortcutLabel(forPeerID: peerID) {
            return custom
        }
        let position = port.position(forPeerID: peerID)
        guard position > 0 else {
            return nil
        }
        if position <= 8 {
            // Localization unneeded
            return "⌥⇧⌘\(position)"
        }
        if position == port.peerCount {
            // Localization unneeded
            return "⌥⇧⌘9"
        }
        return nil
    }

    func shortcutString(for sessionID: String) -> String? {
        guard let controller = iTermController.sharedInstance() else {
            return nil
        }
        guard let session = controller.anySession(withGUID: sessionID) else {
            return nil
        }

        // Peer-of-focus sessions get their ⌥⇧⌘<digit> peer-switch
        // shortcut, which always wins over pane/tab shortcuts: the
        // user wants the keystroke that switches *the focused pane*
        // to this peer, not the keystroke that focuses some other
        // split. This also applies to the row for the currently
        // active peer — the shortcut still identifies which peer the
        // row represents (and pressing it is a harmless no-op).
        // Non-visible peers are reached via anySession(withGUID:)'s
        // peer-port fallback; their delegate may not match this tab
        // but their peerPort reference survives.
        if let activeGUID = toolWrapper()?.delegate?.delegate?.toolbeltCurrentSessionGUID(),
           let activeSession = controller.anySession(withGUID: activeGUID),
           let activePort = activeSession.peerPort as? iTermWorkgroupPeerPort,
           activePort.contains(session: session),
           let peerID = activePort.identifier(for: session),
           let label = peerSwitchShortcutLabel(port: activePort, peerID: peerID) {
            return label
        }

        // For pane/tab shortcuts we need a session that's actually in
        // a tab. If `session` itself isn't (e.g. it's a non-visible
        // workgroup peer of some other pane), use its port's active
        // peer instead — that's the in-tab representative of the
        // group, and clicking the row activates this peer into that
        // pane, so "Pane N" of the active peer is the right shortcut.
        let visible: PTYSession
        if controller.terminal(with: session) != nil {
            visible = session
        } else if let activePeer = session.peerPort?.activeSession,
                  controller.terminal(with: activePeer) != nil {
            visible = activePeer
        } else {
            return nil
        }
        guard let terminal = controller.terminal(with: visible) else {
            return nil
        }
        guard let sessionTab = visible.delegate as? PTYTab else {
            return nil
        }
        let currentTab = terminal.currentTab()

        if sessionTab === currentTab && sessionTab.sessions().count > 1 {
            // Session (or its in-tab peer) is in the current tab —
            // show pane shortcut.
            let ordinal = visible.view?.ordinal ?? 0
            if ordinal != 0 {
                let paneTag = iTermPreferencesModifierTag(
                    rawValue: iTermPreferences.int(forKey: kPreferenceKeySwitchPaneModifier))
                if let paneTag, paneTag.rawValue != iTermPreferencesModifierTag.preferenceModifierTagNone.rawValue {
                    let mask = iTermPreferences.mask(for: paneTag)
                    let modString = NSString.modifierSymbols(mask: mask)
                    return "\(modString)\(ordinal)"
                }
                return String(localized: "ToolStatus.PaneShortcut", defaultValue: "Pane \(ordinal)", comment: "Shortcut label showing which pane a session is in")
            }
        }
        // Session is in a different tab — show tab shortcut
        // Numbered as the tab bar shows them, which may be sorted.
        guard let position = terminal.tabsInShortcutOrder().firstIndex(of: sessionTab) else {
            return nil
        }
        let tabIndex = position + 1  // 0-based to 1-based
        if tabIndex > 9 {
            return nil
        }
        guard let tabTag = iTermPreferencesModifierTag(
            rawValue: iTermPreferences.int(forKey: kPreferenceKeySwitchTabModifier)) else {
            return nil
        }
        if tabTag.rawValue == iTermPreferencesModifierTag.preferenceModifierTagNone.rawValue {
            return String(localized: "ToolStatus.TabShortcut", defaultValue: "Tab \(tabIndex)", comment: "Shortcut label showing which tab a session is in")
        }
        let mask = iTermPreferences.mask(for: tabTag)
        let modString = NSString.modifierSymbols(mask: mask)
        return "\(modString)\(tabIndex)"
    }

    // iTermController's generic unresolvable-session topology dump plus
    // the one line only this tool can add: the status-controller keys.
    // A status row whose GUID resolves to nothing renders as a blank
    // cell and its click does nothing, so when that happens this dump
    // should show which link in the lookup chain is broken (e.g. an
    // alive session that is in no tab, not buried, and in no reachable
    // peer port).
    static func diagnosis(unresolvableGUID guid: String) -> String {
        let base = iTermController.sharedInstance()?.diagnosis(unresolvableGUID: guid)
            ?? "Diagnosis for unresolvable session \(guid): no iTermController"
        return "\(base)\n  status controller keys: \(SessionStatusController.instance.statuses.keys.sorted())"
    }

    // A status belongs in this toolbelt's window iff the session has a
    // *live home* there. The window is authoritative: it walks its
    // tabs and asks each in-tab session's peer port whether it owns
    // the GUID. So a workgroup peer's status surfaces in the window
    // hosting any of its peers — whether the queried peer is in a
    // tab, properly buried, or orphaned (i.e. addBuriedSession failed
    // to register it). Solo buried sessions have no peer port and so
    // surface nowhere — they're orphans without a live home.
    func windowContains(sessionGUID guid: String) -> Bool {
        return toolWrapper()?.delegate?.delegate?
            .toolbeltWindowContainsSession(withGUID: guid) == true
    }

    // True for the topmost snoozed row, which draws the divider separating
    // the snoozed group from the active rows above it. Snoozed rows always
    // sort to the end, so this is the first snoozed entry whose predecessor
    // is not snoozed. A snoozed row at index 0 has no active rows above it
    // (everything is snoozed), so it draws no divider.
    private func isFirstSnoozedRow(_ row: Int) -> Bool {
        guard row > 0,
              row < displayedRows.count,
              case .session(let status, _) = displayedRows[row],
              status.snoozed else {
            return false
        }
        return !displayedRows[row - 1].status.snoozed
    }

    // Builds a Status carrying the session's current snooze state.
    private func makeStatus(tabStatus: iTermSessionTabStatus, sessionID: String) -> Status {
        return Status(tabStatus: tabStatus,
                      sessionID: sessionID,
                      snoozed: isSnoozed(sessionID))
    }

    /// Pass `measuring` for a cell that only measures a row's height and is
    /// never shown.
    func configureCell(_ cell: ToolStatusCellView, for row: Int, measuring: Bool = false) {
        let hasChildren: Bool
        switch displayedRows[row] {
        case .session(_, let children):
            hasChildren = children
        case .child(_, let child):
            configureChildCell(cell, child: child, dimmed: child.snoozed)
            return
        case .more(let status, let hidden):
            configureMoreCell(cell, hidden: hidden, dimmed: status.snoozed)
            return
        }
        let status = displayedRows[row].status
        guard let session = resolveSessionForReload(guid: status.sessionID) else {
            // One dump per GUID per debug-logging session: configureCell
            // runs on every reload and height pass, and undeduped repeats
            // would rotate the dump out of the capped log. The dedup
            // lives in DebugLogging (global across windows, re-armed
            // when a new logging session starts, untouched while logging
            // is off), and the message block only runs when it will log.
            // Clicking the row emits an undeduped on-demand dump.
            DLogOncePerLoggingSession("ToolStatus.unresolvableGUID.\(status.sessionID)") {
                "ToolStatus configureCell: anySession(withGUID:) failed for guid=\(status.sessionID) statusText=\(status.tabStatus.statusText.d) detail=\(status.tabStatus.detailText.d); blanking the cell\n\(Self.diagnosis(unresolvableGUID: status.sessionID))"
            }
            // This path skips configure() (which is self-clearing), so
            // blank the cell directly: it may be a recycled cell or
            // the manually reused measuring cell, either of which
            // would otherwise keep a previous row's content.
            cell.clear()
            return
        }
        let tabStatus = status.tabStatus

        var dotImage: NSImage?
        if tabStatus.hasIndicator {
            let c = tabStatus.displayIndicatorColor
            let color = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
            dotImage = iTermSessionTabStatus.dotImage(color: color, size: 10, dotDiameter: 6)
        }

        var statusColor: NSColor?
        if tabStatus.hasDisplayStatusTextColor {
            let c = tabStatus.displayStatusTextColor
            statusColor = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
        }

        cell.configure(scope: session.genericScope,
                       dotImage: dotImage,
                       peerLabel: session.peerDisplayLabel,
                       shortcut: shortcutString(for: status.sessionID),
                       statusText: SetTabStatusTrigger.localizedStatusForDisplay(tabStatus.statusText),
                       statusColor: statusColor,
                       // When the records set the status, one of the child
                       // rows already carries its message. When something
                       // else did (OSC 21337, a trigger, the API), no child
                       // has it, so the row keeps it.
                       detail: hasChildren && session.programStatusControllerIfPresent?.isShowingStatus == true
                           ? nil
                           : tabStatus.detailText,
                       armed: NotifyOnStatusChangeController.instance.isSessionArmed(forGuid: status.sessionID),
                       dimmed: status.snoozed,
                       showSeparator: isFirstSnoozedRow(row),
                       liveName: !measuring)
    }
}

extension ToolStatus {
    private static func dotImage(_ color: iTermSRGBColor?) -> NSImage? {
        guard let c = color else {
            return nil
        }
        let color = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
        return iTermSessionTabStatus.dotImage(color: color, size: 10, dotDiameter: 6)
    }

    /// The status as a child row shows it, with the record's progress.
    static func childStatusText(_ child: ChildRow) -> String {
        let status = SetTabStatusTrigger.localizedStatusForDisplay(child.statusText) ?? child.statusText
        guard let progress = child.progress else {
            return status
        }
        let percent = NumberFormatter.localizedString(from: NSNumber(value: Double(progress) / 100.0),
                                                      number: .percent)
        // Localization unneeded
        return "\(status) \u{00B7} \(percent)"
    }

    private func configureChildCell(_ cell: ToolStatusCellView, child: ChildRow, dimmed: Bool) {
        let settings = StatusPrioritySettings.shared
        let indicatorColor = child.indicatorColor.map {
            settings.dotColorOverride(for: child.statusText) ?? $0
        }
        // Status text is always drawn, so its override applies even when
        // the program sent no text color. The dot's applies only to a dot.
        let statusTextColor = settings.textColorOverride(for: child.statusText) ?? child.statusTextColor
        cell.configureChild(dotImage: Self.dotImage(indicatorColor),
                            label: child.label,
                            statusText: Self.childStatusText(child),
                            statusColor: statusTextColor.map {
                                NSColor(srgbRed: $0.r, green: $0.g, blue: $0.b, alpha: 1)
                            },
                            detail: child.detail,
                            dimmed: dimmed)
    }

    private func configureMoreCell(_ cell: ToolStatusCellView, hidden: [ChildRow], dimmed: Bool) {
        // Localization unneeded
        let label = "+\(hidden.count)"
        let tooltip = hidden.map { child in
            // Localization unneeded
            "\(child.label): \(Self.childStatusText(child))"
        }.joined(separator: "\n")
        cell.configureChild(dotImage: nil,
                            label: label,
                            statusText: nil,
                            statusColor: nil,
                            detail: nil,
                            dimmed: dimmed)
        cell.toolTip = tooltip
    }
}

extension ToolStatus: NSTableViewDataSource {
    @objc
    func numberOfRows(in tableView: NSTableView) -> Int {
        return displayedRows.count
    }
}

extension ToolStatus: NSTableViewDelegate {
    @objc(tableView:viewForTableColumn:row:)
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("ToolStatusCell")
        let cell: ToolStatusCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? ToolStatusCellView {
            cell = reused
        } else {
            cell = ToolStatusCellView(frame: .zero)
            cell.identifier = identifier
        }
        configureCell(cell, for: row)
        return cell
    }

    @objc(tableView:heightOfRow:)
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if measuringCell == nil {
            measuringCell = ToolStatusCellView(frame: .zero)
        }
        configureCell(measuringCell!, for: row, measuring: true)
        measuringCell!.frame = NSRect(x: 0, y: 0, width: tableView.frame.width, height: 0)
        measuringCell!.needsLayout = true
        measuringCell!.layoutSubtreeIfNeeded()
        return measuringCell!.fittingSize.height
    }

    @objc
    func tableViewSelectionDidChange(_ notification: Notification) {
        if disableSelectionCount > 0 {
            return
        }
        // The bell and snooze buttons target the selected session, so keep
        // them in sync.
        updateNotifyButtonAppearance()
        updateSnoozeButtonAppearance()
        let row = _tableView!.selectedRow
        if row == -1 {
            selectedChild = nil
            return
        }
        if case .child(_, let child) = displayedRows[row] {
            selectedChild = ChildKey(sessionID: child.sessionID, recordKey: child.recordKey)
        } else {
            selectedChild = nil
        }
        let guid = displayedRows[row].sessionID
        guard let session = iTermController.sharedInstance()?.anySession(withGUID: guid) else {
            // Deliberately NOT deduped via DLogOncePerLoggingSession:
            // clicking a blank row is an explicit user action and the
            // on-demand way to capture a diagnosis (configureCell's
            // one-shot may have fired before logging was enabled, and
            // an unreachable session generates no reload that would
            // re-trigger it).
            RLog("No session with ID \(guid)\n\(Self.diagnosis(unresolvableGUID: guid))")
            return
        }
        session.reveal()
        window?.makeFirstResponder(_tableView)
    }
}

// MARK: - Snooze context menu
extension ToolStatus: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let tableView = _tableView else {
            return
        }
        let row = tableView.clickedRow
        guard row >= 0, row < displayedRows.count else {
            return
        }
        // A merged row stands for a whole workgroup, so its checkmark reflects
        // (and its toggle affects) every member, not just the representative.
        // A child row stands for the one peer its record came from.
        // The targets are snoozed and woken as a unit, so a merged row reads
        // as snoozed (a snoozed member only represents when all are).
        let members = snoozeTargets(forRow: row)
        menu.addItem(SnoozeMenu.item(title: String(localized: "ToolStatus.Snooze", defaultValue: "Snooze", comment: "Snooze label/accessibility description"),
                                     sessionIDs: members))
    }

    // The snooze toolbar button acts on the selected row, doing the same
    // thing as its right-click Snooze menu item.
    @objc func toggleSnoozeButton(_ sender: NSButton) {
        guard let row = selectedRow else {
            return
        }
        let members = snoozeTargets(forRow: row)
        setSnoozed(!allSnoozed(members), forSessionIDs: members)
    }

    private var selectedRow: Int? {
        guard let row = _tableView?.selectedRow, row >= 0, row < displayedRows.count else {
            return nil
        }
        return row
    }

    /// The sessions snoozing a row affects: a child row's own peer, or every
    /// member a session row stands for.
    private func snoozeTargets(forRow row: Int) -> [String] {
        let displayed = displayedRows[row]
        if case .child = displayed {
            return [displayed.sessionID]
        }
        return groupMemberSessionIDs(forRepresentative: displayed.sessionID)
    }

    func updateSnoozeButtonAppearance() {
        let row = selectedRow
        let sessionID = row.map { displayedRows[$0].sessionID }
        // Only actionable with a selection, matching the right-click item's
        // requirement of a clicked row.
        snoozeButton.isEnabled = sessionID != nil
        let snoozed = row.map { allSnoozed(snoozeTargets(forRow: $0)) } ?? false
        snoozeButton.state = snoozed ? .on : .off
        snoozeButton.image = NSImage(systemSymbolName: SFSymbol.moonZzz.rawValue,
                                     accessibilityDescription: String(localized: "ToolStatus.Snooze", defaultValue: "Snooze", comment: "Snooze label/accessibility description"))
        if sessionID == nil {
            snoozeButton.toolTip = String(localized: "ToolStatus.SnoozeButtonTooltipSelect", defaultValue: "Select a session to snooze it.", comment: "Tooltip for the snooze button when no session is selected")
        } else if snoozed {
            snoozeButton.toolTip = String(localized: "ToolStatus.SnoozeButtonTooltipUnsnooze", defaultValue: "Un-snooze the selected session.", comment: "Tooltip for the snooze button when the selected session is already snoozed")
        } else {
            snoozeButton.toolTip = String(localized: "ToolStatus.SnoozeButtonTooltipSnooze", defaultValue: "Snooze the selected session so it sinks to the bottom of the list and dims until its status changes.", comment: "Tooltip for the snooze button when a session is selected and can be snoozed")
        }
    }

    // The session IDs in `statuses` that share the clicked representative's
    // merge group. With merging off each row is its own session, so this is
    // just that one session.
    private func groupMemberSessionIDs(forRepresentative sessionID: String) -> [String] {
        guard mergeWorkgroups else {
            return [sessionID]
        }
        let targetKey = Self.groupKey(forSessionID: sessionID)
        return statuses
            .map { $0.sessionID }
            .filter { Self.groupKey(forSessionID: $0) == targetKey }
    }

    private func allSnoozed(_ sessionIDs: [String]) -> Bool {
        return !sessionIDs.isEmpty && sessionIDs.allSatisfy { isSnoozed($0) }
    }

    // The controller announces the change, and snoozeDidChange updates the
    // list, as it does for a change made in the tab bar.
    private func setSnoozed(_ snoozed: Bool, forSessionIDs sessionIDs: [String]) {
        SessionStatusController.instance.setSnoozed(snoozed, sessionIDs: sessionIDs)
    }

    @objc private func snoozeDidChange(_ notification: Notification) {
        // A status change woke these. That change reaches didChange, which
        // updates the row after the debounce interval. Reloading now would
        // show the row awake with its old status, or with none after a
        // removal, until then.
        if notification.userInfo?[SessionStatusController.wokenByStatusChangeKey] as? Bool == true {
            return
        }
        guard let ids = notification.userInfo?[SessionStatusController.sessionIDsKey] as? Set<String>,
              statuses.contains(where: { ids.contains($0.sessionID) }) else {
            return
        }
        // Reflect the new flags on the model, re-sort so snoozed rows sink to
        // the bottom, and reload. A snooze toggle can move rows across the
        // whole list, so a full reload is simpler than animating each move.
        for i in statuses.indices where ids.contains(statuses[i].sessionID) {
            statuses[i].snoozed = isSnoozed(statuses[i].sessionID)
        }
        statuses.sort()
        rebuildDisplayed()
        _tableView?.reloadData()
        updateSelectionWithoutChangingFirstResponder()
        updateSnoozeButtonAppearance()
    }
}

// MARK: - Child rows (internal for testing)
extension ToolStatus {
    /// What selection needs to know about a table row.
    enum SelectableRow: Equatable {
        case session(matchesActive: Bool)
        case child(ChildKey)
        case more
    }

    /// Which row stands for the active session, so the selection follows it
    /// whichever way the user got there.
    ///
    /// 1. The child row the user clicked, while its session is still the
    ///    active one, so a click visibly takes.
    /// 2. Otherwise, when the active session's row lists children from more
    ///    than one session (a merged workgroup), the active member's first
    ///    child: its most urgent, since children are sorted.
    /// 3. Otherwise the active session's own row. When all of its children
    ///    are its own, that row already is the active session.
    static func rowToSelect(_ rows: [SelectableRow],
                            activeSessionID: String?,
                            clickedChild: ChildKey?) -> Int? {
        if let clickedChild,
           clickedChild.sessionID == activeSessionID,
           let index = rows.firstIndex(of: .child(clickedChild)) {
            return index
        }
        guard let sessionIndex = rows.firstIndex(of: .session(matchesActive: true)) else {
            return nil
        }
        var children = [(index: Int, key: ChildKey)]()
        var index = sessionIndex + 1
        while index < rows.count {
            switch rows[index] {
            case .session:
                index = rows.count
                continue
            case .child(let key):
                children.append((index, key))
            case .more:
                break
            }
            index += 1
        }
        let sessions = Set(children.map(\.key.sessionID))
        if sessions.count > 1,
           let activeChild = children.first(where: { $0.key.sessionID == activeSessionID }) {
            return activeChild.index
        }
        return sessionIndex
    }

    /// Orders a session's children the way sessions are ordered (by the
    /// user's status priorities, most recent first among equals) and splits
    /// off what does not fit under the cap. Pure, for testing.
    static func childRows(_ candidates: [ChildRow],
                          limit: Int,
                          priority: (String) -> Int) -> (shown: [ChildRow], hidden: [ChildRow]) {
        let sorted = candidates.sorted { lhs, rhs in
            if lhs.snoozed != rhs.snoozed {
                // A snoozed peer's children sink, like snoozed sessions.
                return !lhs.snoozed
            }
            let (l, r) = (priority(lhs.statusText), priority(rhs.statusText))
            if l != r {
                return l < r
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.label < rhs.label
        }
        return (Array(sorted.prefix(limit)), Array(sorted.dropFirst(limit)))
    }
}

// MARK: - Workgroup merge grouping (internal for testing)
extension ToolStatus {
    enum GroupKey: Hashable {
        // Every member of a workgroup shares its instance's stable id, so all
        // of a workgroup's sessions collapse to one row even when they span
        // several peer ports (the main port plus nested ports for split hosts)
        // or are port-less split/tab children.
        case workgroup(String)
        // A workgroup peer port that couldn't be resolved to a registered
        // instance (e.g. a stale back-pointer). Falls back to port identity so
        // such peers still merge, matching the previous behavior.
        case peerPort(ObjectIdentifier)
        // Sessions in no workgroup; key by session so each is its own row.
        case solo(String)
    }

    /// Pure grouping rule, separated from the live session/workgroup lookups so
    /// it can be unit-tested: a session's workgroup instance is the strongest
    /// signal (it spans every peer port of the workgroup), then peer-port
    /// identity as a fallback, then solo.
    static func groupKey(sessionID: String,
                         workgroupInstanceID: String?,
                         peerPortIdentity: ObjectIdentifier?) -> GroupKey {
        if let workgroupInstanceID {
            return .workgroup(workgroupInstanceID)
        }
        if let peerPortIdentity {
            return .peerPort(peerPortIdentity)
        }
        return .solo(sessionID)
    }

    /// Pure representative-preference rule (see `mergePrefers`), separated from
    /// `Status` so it can be unit-tested. Non-snoozed beats snoozed, then the
    /// visible switcher peer beats a buried sibling, then recency beats priority
    /// beats sessionID.
    static func mergeRepresentativePrefers(candidateVisible: Bool,
                                           candidateSnoozed: Bool,
                                           candidateLastChanged: TimeInterval,
                                           candidatePriority: Int,
                                           candidateSessionID: String,
                                           currentVisible: Bool,
                                           currentSnoozed: Bool,
                                           currentLastChanged: TimeInterval,
                                           currentPriority: Int,
                                           currentSessionID: String) -> Bool {
        if candidateSnoozed != currentSnoozed {
            // A snoozed member loses representation, so the merged row shows
            // the liveliest non-snoozed peer; the group only reads as snoozed
            // when every member is.
            return !candidateSnoozed
        }
        if candidateVisible != currentVisible {
            // The pane the user is looking at represents its group. Sits below
            // snooze (a snoozed visible peer still yields to a non-snoozed
            // buried sibling) and above recency (a stable-status busy peer must
            // not lose the row to a sibling that merely changed more recently).
            return candidateVisible
        }
        if candidateLastChanged != currentLastChanged {
            return candidateLastChanged > currentLastChanged
        }
        if candidatePriority != currentPriority {
            return candidatePriority < currentPriority
        }
        return candidateSessionID < currentSessionID
    }
}
