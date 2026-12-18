//
//  iTermToolSnippetsDisplayOptions.swift
//  iTerm2SharedARC
//

import AppKit

// Controls how much each row of the Snippets toolbelt tool shows. The values
// are shared by every Snippets tool, so toggling one updates them all.
@objc(iTermToolSnippetsDisplayOptions)
class iTermToolSnippetsDisplayOptions: NSObject {
    private static let showTagsKey = "NoSyncSnippetsToolShowTags"
    private static let showCommandPreviewsKey = "NoSyncSnippetsToolShowCommandPreviews"
    private static let didChangeNotification = Notification.Name("iTermToolSnippetsDisplayOptionsDidChange")

    // Called when either option changes, whether in this tool or another one.
    @objc var didChange: (() -> Void)?

    private var observer: NSObjectProtocol?

    override init() {
        super.init()
        observer = NotificationCenter.default.addObserver(forName: Self.didChangeNotification,
                                                          object: nil,
                                                          queue: .main) { [weak self] _ in
            self?.didChange?()
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // When false, tagged snippets take one line instead of two.
    @objc var showTags: Bool {
        get { Self.bool(forKey: Self.showTagsKey) }
        set { Self.set(newValue, forKey: Self.showTagsKey) }
    }

    // When false, a snippet that has a title shows only its title, not its content.
    @objc var showCommandPreviews: Bool {
        get { Self.bool(forKey: Self.showCommandPreviewsKey) }
        set { Self.set(newValue, forKey: Self.showCommandPreviewsKey) }
    }

    @objc func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let showTagsItem = NSMenuItem(title: String(localized: "ToolSnippets.ShowTags",
                                                    defaultValue: "Show Tags",
                                                    comment: "Context menu item in the Snippets toolbelt tool that toggles whether each snippet’s tags are shown below it"),
                                      action: #selector(toggleShowTags(_:)),
                                      keyEquivalent: "")
        showTagsItem.target = self
        menu.addItem(showTagsItem)

        let showPreviewsItem = NSMenuItem(title: String(localized: "ToolSnippets.ShowCommandPreviews",
                                                        defaultValue: "Show Snippet Content",
                                                        comment: "Context menu item in the Snippets toolbelt tool that toggles whether a titled snippet’s content is shown after its title"),
                                          action: #selector(toggleShowCommandPreviews(_:)),
                                          keyEquivalent: "")
        showPreviewsItem.target = self
        menu.addItem(showPreviewsItem)
        return menu
    }

    @objc private func toggleShowTags(_ sender: Any?) {
        showTags = !showTags
        DLog("Snippets tool showTags=\(showTags)")
    }

    @objc private func toggleShowCommandPreviews(_ sender: Any?) {
        showCommandPreviews = !showCommandPreviews
        DLog("Snippets tool showCommandPreviews=\(showCommandPreviews)")
    }

    private static func bool(forKey key: String) -> Bool {
        return (iTermUserDefaults.userDefaults().object(forKey: key) as? Bool) ?? true
    }

    private static func set(_ value: Bool, forKey key: String) {
        iTermUserDefaults.userDefaults().set(value, forKey: key)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }
}

extension iTermToolSnippetsDisplayOptions: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleShowTags(_:)):
            menuItem.state = showTags ? .on : .off
        case #selector(toggleShowCommandPreviews(_:)):
            menuItem.state = showCommandPreviews ? .on : .off
        default:
            break
        }
        return true
    }
}
