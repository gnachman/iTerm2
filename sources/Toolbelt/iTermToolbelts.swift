//
//  iTermToolbelts.swift
//  iTerm2
//
//  A window has two toolbelts: the classic one at the right edge and one below
//  a left tab bar. This owns both, decides which one holds each tool, and is
//  the only toolbelt object the rest of the window talks to.
//

import AppKit

@objc(iTermToolbeltsDelegate)
protocol iTermToolbeltsDelegate: AnyObject {
    /// Tools were added, removed or moved between toolbelts by something other
    /// than the window's own layout, such as the user moving or closing a tool.
    /// The window should lay itself out again.
    func toolbeltsDidChangeTools(_ toolbelts: iTermToolbelts)
}

@objc(iTermToolbelts)
final class iTermToolbelts: NSObject {
    /// Names of the tools assigned to the left toolbelt. All others are on the right.
    static let leftToolsUserDefaultsKey = "ToolbeltLeftTools"

    /// Posted when a tool's assigned side changes. The object is the tool name.
    static let toolSideDidChangeNotification = Notification.Name("iTermToolbeltToolSideDidChangeNotification")

    @objc private(set) var rightView: iTermToolbeltView!
    @objc private(set) var leftView: iTermToolbeltView!
    @objc weak var delegate: iTermToolbeltsDelegate?

    /// Whether this window has room for a left toolbelt right now, as the
    /// layout calculator decides from the window's own tab bar state. Tools
    /// assigned to the left are placed on the right while this is false.
    @objc private(set) var leftToolbeltCanShow: Bool

    /// Proportions waiting for the toolbelts to have their real sizes.
    private var desiredProportions: [AnyHashable: Any]?

    /// False until the window first says whether the left toolbelt can show.
    /// Before then left-assigned tools sit in the right toolbelt, so saved
    /// proportions would not fit.
    private var placementIsKnown = false

    private var views: [iTermToolbeltView] {
        // Either may still be nil while the other is being created.
        return [rightView, leftView].compactMap { $0 }
    }

    @objc(initWithRightFrame:leftFrame:toolbeltDelegate:leftToolbeltCanShow:)
    init(rightFrame: NSRect,
         leftFrame: NSRect,
         toolbeltDelegate: iTermToolbeltViewDelegate?,
         leftToolbeltCanShow: Bool) {
        self.leftToolbeltCanShow = leftToolbeltCanShow
        super.init()
        rightView = iTermToolbeltView(frame: rightFrame,
                                      delegate: toolbeltDelegate,
                                      side: .right,
                                      owner: self)
        leftView = iTermToolbeltView(frame: leftFrame,
                                     delegate: toolbeltDelegate,
                                     side: .left,
                                     owner: self)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(toolSideDidChange(_:)),
                                               name: Self.toolSideDidChangeNotification,
                                               object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Side assignment

    /// The side a tool is assigned to, regardless of whether the window can show it there.
    @objc(sideForToolNamed:)
    static func assignedSide(forToolNamed name: String) -> iTermToolbeltSide {
        let leftTools = iTermUserDefaults.userDefaults().array(forKey: leftToolsUserDefaultsKey) as? [String] ?? []
        return leftTools.contains(name) ? .left : .right
    }

    @objc(setSide:forToolNamed:)
    static func setAssignedSide(_ side: iTermToolbeltSide, forToolNamed name: String) {
        if assignedSide(forToolNamed: name) == side {
            return
        }
        let defaults = iTermUserDefaults.userDefaults()
        var leftTools = defaults.array(forKey: leftToolsUserDefaultsKey) as? [String] ?? []
        leftTools.removeAll { $0 == name }
        if side == .left {
            leftTools.append(name)
        }
        defaults.set(leftTools, forKey: leftToolsUserDefaultsKey)
        DLog("Tool \(name) assigned to side \(side.rawValue)")
        NotificationCenter.default.post(name: toolSideDidChangeNotification, object: name)
    }

    /// The toolbelt a tool assigned to `assigned` is shown in.
    @objc(sideForAssignedSide:leftToolbeltCanShow:)
    static func displayedSide(assigned: iTermToolbeltSide, leftToolbeltCanShow: Bool) -> iTermToolbeltSide {
        if !leftToolbeltCanShow {
            // Without a left toolbelt, its tools fall back to the right one.
            return .right
        }
        return assigned
    }

    private func displayedSide(forToolNamed name: String) -> iTermToolbeltSide {
        return Self.displayedSide(assigned: Self.assignedSide(forToolNamed: name),
                                  leftToolbeltCanShow: leftToolbeltCanShow)
    }

    private func view(for side: iTermToolbeltSide) -> iTermToolbeltView {
        return side == .left ? leftView : rightView
    }

    // MARK: - Placement

    /// Tell the toolbelts whether the window has room for the left toolbelt.
    /// The window calls this before it lays itself out, since the answer
    /// decides which toolbelt each tool is in.
    @objc(updateLeftToolbeltCanShow:)
    func updateLeftToolbeltCanShow(_ canShow: Bool) {
        let firstPlacement = !placementIsKnown
        placementIsKnown = true
        defer {
            if firstPlacement {
                applyDesiredProportionsIfNeeded()
            }
        }
        if canShow == leftToolbeltCanShow {
            return
        }
        DLog("Left toolbelt can show changed to \(canShow)")
        leftToolbeltCanShow = canShow
        applyPlacement()
        for view in views {
            // Move buttons appear only when there is somewhere to move to.
            view.relayoutToolTitleBars()
        }
    }

    /// Put every tool in the toolbelt it belongs in. Tools that change
    /// toolbelts keep their views and state.
    private func applyPlacement() {
        for source in views {
            for name in source.toolNames ?? [] {
                let side = displayedSide(forToolNamed: name)
                if side == source.side {
                    continue
                }
                if let wrapper = source.detachToolWrapperNamed(name) {
                    view(for: side).attach(wrapper)
                }
            }
        }
        for view in views {
            view.syncToolsWithConfiguration()
        }
    }

    /// Runs `closure`, then tells the delegate if it changed which tools are in which toolbelt.
    private func notifyingDelegateOfChanges(_ closure: () -> Void) {
        let before = views.map { $0.toolNames ?? [] }
        closure()
        let after = views.map { $0.toolNames ?? [] }
        if before != after {
            delegate?.toolbeltsDidChangeTools(self)
        }
    }

    @objc private func toolSideDidChange(_ notification: Notification) {
        notifyingDelegateOfChanges {
            applyPlacement()
        }
    }

    // MARK: - Tools

    @objc var numberOfTools: Int {
        return views.map { $0.numberOfTools }.reduce(0, +)
    }

    @objc(numberOfToolsOnSide:)
    func numberOfTools(on side: iTermToolbeltSide) -> Int {
        return view(for: side).numberOfTools
    }

    @objc(toolWithName:)
    func tool(withName name: String) -> ToolbeltTool? {
        for view in views {
            if let tool = view.tool(withName: name) {
                return tool
            }
        }
        return nil
    }

    @objc(showingToolWithName:)
    func showingTool(withName name: String) -> Bool {
        return views.contains { $0.showingTool(withName: name) }
    }

    @objc(toggleToolWithName:)
    func toggleTool(withName name: String) {
        notifyingDelegateOfChanges {
            for view in views {
                view.toggleTool(withName: name)
            }
        }
    }

    @objc
    func refreshTools() {
        notifyingDelegateOfChanges {
            applyPlacement()
            for view in views {
                view.refreshTools()
            }
        }
    }

    @objc var namedMarksView: ToolNamedMarks? {
        return tool(withName: kNamedMarksToolName) as? ToolNamedMarks
    }

    // MARK: - Appearance and layout

    @objc var appearance: NSAppearance? {
        get {
            return rightView.appearance
        }
        set {
            for view in views {
                view.appearance = newValue
            }
        }
    }

    @objc
    func relayoutAllTools() {
        for view in views {
            view.relayoutAllTools()
        }
    }

    @objc
    func windowBackgroundColorDidChange() {
        for view in views {
            view.windowBackgroundColorDidChange()
        }
    }

    @objc
    func shutdown() {
        // Stop placing tools: that would create new ones in shut-down toolbelts.
        NotificationCenter.default.removeObserver(self)
        for view in views {
            view.shutdown()
        }
    }

    // MARK: - Restoration

    /// Tool state from both toolbelts, keyed by tool name. Names are unique across toolbelts.
    @objc var restorableState: [AnyHashable: Any] {
        var result = [AnyHashable: Any]()
        for view in views {
            for (key, value) in view.restorableState() ?? [:] {
                result[key] = value
            }
        }
        return result
    }

    @objc(restoreFromState:)
    func restore(fromState state: [AnyHashable: Any]?) {
        for view in views {
            view.restore(fromState: state)
        }
    }

    private static let leftProportionsKey = "left"

    /// The heights of the tools in both toolbelts. The right toolbelt's
    /// proportions are at the top level, as they were before there was a left
    /// toolbelt, so older arrangements still restore.
    @objc var proportions: [AnyHashable: Any] {
        var result = rightView.proportions ?? [:]
        if let left = leftView.proportions, !left.isEmpty {
            result[Self.leftProportionsKey] = left
        }
        return result
    }

    /// Restore proportions from `proportions` once the toolbelts have their
    /// real sizes, at the next -applyDesiredProportionsIfNeeded.
    @objc(setDesiredProportions:)
    func setDesiredProportions(_ proportions: [AnyHashable: Any]?) {
        desiredProportions = proportions
    }

    @objc
    func applyDesiredProportionsIfNeeded() {
        guard placementIsKnown, let desiredProportions else {
            return
        }
        self.desiredProportions = nil
        rightView.proportions = desiredProportions
        if let left = desiredProportions[Self.leftProportionsKey] as? [AnyHashable: Any] {
            leftView.proportions = left
        }
    }
}

// MARK: - iTermToolbeltViewOwner

extension iTermToolbelts: iTermToolbeltViewOwner {
    func toolbeltView(_ toolbeltView: iTermToolbeltView, shouldHoldToolNamed name: String) -> Bool {
        return displayedSide(forToolNamed: name) == toolbeltView.side
    }

    func toolbeltViewTotalNumber(ofTools toolbeltView: iTermToolbeltView) -> Int {
        return numberOfTools
    }

    func toolbeltView(_ toolbeltView: iTermToolbeltView, toolNamed name: String) -> ToolbeltTool? {
        return tool(withName: name)
    }

    func toolbeltViewCanMoveTools(_ toolbeltView: iTermToolbeltView) -> Bool {
        return leftToolbeltCanShow
    }

    func toolbeltView(_ toolbeltView: iTermToolbeltView, moveToolNamed name: String) {
        guard leftToolbeltCanShow else {
            return
        }
        let otherSide: iTermToolbeltSide = toolbeltView.side == .left ? .right : .left
        // Every window places the tool anew when it observes the change. Defer
        // it: this can run from a button in the tool's own title bar, and the
        // move takes that title bar out of the window.
        DispatchQueue.main.async {
            Self.setAssignedSide(otherSide, forToolNamed: name)
        }
    }

    func toolbeltView(_ toolbeltView: iTermToolbeltView, addItemsTo menu: NSMenu) {
        guard leftToolbeltCanShow else {
            return
        }
        let names = toolbeltView.toolNames ?? []
        if names.isEmpty {
            return
        }
        menu.addItem(NSMenuItem.separator())
        let onLeft = toolbeltView.side == .left
        for name in names {
            let localizedName: String = iTermToolbeltView.localizedToolName(forToolName: name)
            let format: String
            if onLeft {
                format = String(localized: "Toolbelt.MoveToolToRight",
                                defaultValue: "Move “%@” to the Right Side",
                                comment: "Toolbelt menu item that moves a tool to the right toolbelt. %@ is the tool name.")
            } else {
                format = String(localized: "Toolbelt.MoveToolToLeft",
                                defaultValue: "Move “%@” Below the Tabs",
                                comment: "Toolbelt menu item that moves a tool to the left toolbelt, below the left tab bar. %@ is the tool name.")
            }
            let title = String(format: format, localizedName)
            let item = NSMenuItem(title: title, action: #selector(moveTool(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = MoveRequest(name: name, from: toolbeltView.side)
            menu.addItem(item)
        }
    }

    private final class MoveRequest: NSObject {
        let name: String
        let from: iTermToolbeltSide

        init(name: String, from: iTermToolbeltSide) {
            self.name = name
            self.from = from
        }
    }

    @objc private func moveTool(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? MoveRequest else {
            return
        }
        toolbeltView(view(for: request.from), moveToolNamed: request.name)
    }
}
