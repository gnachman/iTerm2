//
//  SettingsSearchResultsViewController.swift
//  iTerm2
//
//  Search results in the new Settings window's sidebar, in place of the navigation while there's
//  a query: each setting found, with the path to its page.
//

import AppKit

final class SettingsSearchResultsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let tree: [SettingsCategory]
    private(set) var results = [SettingsSearchResult]()
    private let tableView = SettingsSearchResultsTableView()
    private let noResults = NSTextField(labelWithString: String(
        localized: "Settings.Search.NoResults",
        defaultValue: "No Results",
        comment: "Shown in the Settings sidebar when nothing matches the search"))
    /// Set while the list changes its selection itself, so that isn't taken as the user choosing.
    private var selectingProgrammatically = false
    var didChoose: ((SettingsSearchResult) -> Void)?
    /// Up from the first result, or Escape: back to the search field.
    var returnToSearchField: (() -> Void)?

    init(tree: [SettingsCategory]) {
        self.tree = tree
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        tableView.style = .sourceList
        tableView.headerView = nil
        tableView.rowSizeStyle = .custom
        tableView.rowHeight = 38
        tableView.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result")))
        tableView.dataSource = self
        tableView.delegate = self
        tableView.setAccessibilityIdentifier("searchResults")
        // Clicking the result already chosen shows it again (its selection doesn't change).
        tableView.target = self
        tableView.action = #selector(tableViewClicked(_:))
        tableView.onReturnToSearchField = { [weak self] in
            self?.returnToSearchField?()
        }
        tableView.onReturn = { [weak self] in
            guard let self else {
                return
            }
            self.choose(row: self.tableView.selectedRow)
        }
        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        noResults.textColor = .secondaryLabelColor
        noResults.alignment = .center
        noResults.translatesAutoresizingMaskIntoConstraints = false
        noResults.isHidden = true

        let view = NSView()
        view.addSubview(scrollView)
        view.addSubview(noResults)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            noResults.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            noResults.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            noResults.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 10),
        ])
        self.view = view
    }

    /// Empties the list when there's no query (and says nothing about results).
    func clear() {
        show([], noneFound: false)
    }

    /// Lists `results`, with none chosen.
    func show(_ results: [SettingsSearchResult]) {
        show(results, noneFound: results.isEmpty)
    }

    /// Tells VoiceOver something, such as that nothing was found. Tests replace it.
    var announce: (String) -> Void = { text in
        NSAccessibility.post(element: NSApp as Any,
                             notification: .announcementRequested,
                             userInfo: [.announcement: text,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func show(_ results: [SettingsSearchResult], noneFound: Bool) {
        _ = view
        self.results = results
        selectingProgrammatically = true
        tableView.reloadData()
        tableView.deselectAll(nil)
        selectingProgrammatically = false
        let wasShowingNoResults = isShowingNoResults
        noResults.isHidden = !noneFound
        if noneFound, !wasShowingNoResults {
            announce(noResults.stringValue)
        }
    }

    /// Whether the list has keyboard focus.
    var hasKeyboardFocus: Bool { view.window?.firstResponder === tableView }

    var isShowingNoResults: Bool { !noResults.isHidden }

    /// Moves keyboard focus to the list and chooses the first result, as the down arrow in the
    /// search field does.
    func focusFirst() {
        guard !results.isEmpty else {
            return
        }
        view.window?.makeFirstResponder(tableView)
        if tableView.selectedRow < 0 {
            choose(row: 0)
        }
    }

    /// Chooses a result, even the one already chosen.
    func choose(row: Int) {
        guard row >= 0, row < results.count else {
            return
        }
        selectingProgrammatically = true
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        selectingProgrammatically = false
        tableView.scrollRowToVisible(row)
        didChoose?(results[row])
    }

    /// Clicking or the arrow keys chose another result.
    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard !selectingProgrammatically, row >= 0, row < results.count else {
            return
        }
        didChoose?(results[row])
    }

    /// A click on the result already chosen shows it again. (Clicking another changes the
    /// selection, which shows it.)
    @objc private func tableViewClicked(_ sender: Any?) {
        let row = tableView.clickedRow
        guard row >= 0, row < results.count,
              row == tableView.selectedRow,
              row == tableView.rowSelectedAtMouseDown else {
            return
        }
        didChoose?(results[row])
    }

    /// The path to a result's page, such as “Pointer › General”.
    func path(of result: SettingsSearchResult) -> String {
        var level = tree
        var places = [SettingsCategory]()
        for identifier in result.identifierPath {
            guard let place = level.first(where: { $0.identifier == identifier }) else {
                break
            }
            places.append(place)
            if case .categories(let children) = place.content {
                level = children
            } else {
                level = []
            }
        }
        return SettingsWindowController.titlePath(places)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        results.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let result = results[row]
        let cell = NSTableCellView()
        let title = NSTextField(labelWithString: result.title)
        title.lineBreakMode = .byTruncatingTail
        let path = NSTextField(labelWithString: path(of: result))
        path.lineBreakMode = .byTruncatingTail
        path.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        path.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [title, path])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        cell.textField = title
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: stack.trailingAnchor),
            path.trailingAnchor.constraint(lessThanOrEqualTo: stack.trailingAnchor),
        ])
        // The sidebar is narrow, so long titles are cut off.
        cell.toolTip = result.title
        cell.setAccessibilityIdentifier("result:" + result.key)
        return cell
    }
}

/// Up from the first result, or Escape, goes back to the search field. Return chooses the
/// selected result again.
private final class SettingsSearchResultsTableView: NSTableView {
    var onReturnToSearchField: (() -> Void)?
    var onReturn: (() -> Void)?
    /// The row selected when the last click began, so a click can tell whether it chose a row.
    private(set) var rowSelectedAtMouseDown = -1

    override func mouseDown(with event: NSEvent) {
        rowSelectedAtMouseDown = selectedRow
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .upArrow? where selectedRow <= 0:
            onReturnToSearchField?()
        case .carriageReturn?, .enter?:
            onReturn?()
        default:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onReturnToSearchField?()
    }
}
