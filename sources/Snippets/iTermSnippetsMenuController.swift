//
//  iTermSnippetsMenuController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/8/20.
//

import AppKit

// Fills a menu with the user's snippets. MainMenu.xib creates one instance
// and connects the Edit > Snippets menu item to the outlet named _menuItem;
// that instance fills the item's submenu when the nib wakes it, and again
// whenever the snippets or the current window's snippet tags change. The
// status bar's snippet menu component makes its own instance and assigns the
// menu to fill to `menu`.
//
// A filled menu has a disabled hint, a separator, one item per snippet
// without tags in the model's order, and, when any shown snippet has tags,
// a separator and one submenu per top-level tag. A tag with slashes
// (“a/b”) makes nested submenus. Only snippets that have every tag of the
// current window's snippet filter are shown.
@objc(iTermSnippetsMenuController)
class iTermSnippetsMenuController: NSObject, NSMenuItemValidation {
    // The Edit > Snippets menu item, whose submenu this object fills unless
    // another menu was assigned to `menu`. Nib loading sets it by key-value
    // coding under the key "_menuItem".
    @IBOutlet @objc(_menuItem) private var menuItem: NSMenuItem?

    // The menu assigned to `menu`. When set, it is filled instead of the
    // outlet's submenu.
    private var overridingMenu: NSMenu?

    // The snippet filter the menu was last built with, or nil before the
    // first build.
    private var tags: [String]?

    // One node of the tree of tags that reload() builds before making
    // submenus. A node made for a tag that names snippets directly has a
    // list of snippets. A node made only as the folder of a longer tag (“a”
    // for “a/b”) has none, and a snippet whose tag is found later to name
    // such a node is left out of the menu.
    private final class TagNode {
        let tag: String
        var snippets: [iTermSnippet]?
        var children = [TagNode]()

        init(tag: String, snippets: [iTermSnippet]?) {
            self.tag = tag
            self.snippets = snippets
        }
    }

    // The menu to fill: the one assigned here if any, otherwise the outlet's
    // submenu. Assigning a menu, or nil to go back to the outlet's submenu,
    // fills that menu at once.
    @objc var menu: NSMenu? {
        get {
            return overridingMenu ?? menuItem?.submenu
        }
        set {
            overridingMenu = newValue
            reload()
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        return item.action != #selector(bogus)
    }

    override func awakeFromNib() {
        it_betaAssert(Thread.isMainThread, "The snippets menu is built on the main thread only")
        iTermSnippetsDidChangeNotification.subscribe(self, selector: #selector(snippetsDidChange(_:)))
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(snippetsTagsDidChange(_:)),
                                               name: NSNotification.Name(iTermSnippetsTagsDidChange),
                                               object: nil)
        reload()
    }

    // Called by name for the tags notification, which windows post when
    // their snippet filter may have changed.
    @objc(snippetsTagsDidChange:)
    func snippetsTagsDidChange(_ notification: Notification?) {
        it_betaAssert(Thread.isMainThread, "The snippets menu is changed on the main thread only")
        checkForTagsChange()
    }

    // Rebuilds the menu when the current snippet filter differs from the one
    // it was built with.
    private func checkForTagsChange() {
        let newTags = iTermController.sharedInstance()?.currentSnippetsFilter()
        // NSArray's -isEqual: compares tags as NSString does, unit by unit,
        // where Swift's == would find a precomposed accent equal to a
        // decomposed one.
        if NSObject.object(newTags as NSArray?, isEqualTo: tags as NSArray?) {
            return
        }
        RLog("Tags changed from \(redacted: Self.logDescription(tags), or: "[\(tags?.count ?? 0) tags]") to \(redacted: Self.logDescription(newTags), or: "[\(newTags?.count ?? 0) tags]")")
        reload()
    }

    // The text of a filter in the log, as NSArray describes it, or "(null)"
    // when there is none.
    private static func logDescription(_ tags: [String]?) -> String {
        return (tags as NSArray?)?.description ?? "(null)"
    }

    // Called by name by iTermSnippetsDidChangeNotification for every change
    // to the snippets.
    @objc(snippetsDidChange:)
    func snippetsDidChange(_ notification: iTermSnippetsDidChangeNotification?) {
        it_betaAssert(Thread.isMainThread, "The snippets menu is changed on the main thread only")
        reload()
    }

    private func reload() {
        let menu = self.menu
        menu?.removeAllItems()
        menu?.addItem(withTitle: String(localized: "SnippetsMenu.PressOptionToEdit",
                                        defaultValue: "Press Option to Edit Before Sending",
                                        comment: "Disabled menu item hinting that holding Option edits a snippet before sending it."),
                      action: #selector(bogus),
                      keyEquivalent: "")
        menu?.addItem(.separator())

        let root = TagNode(tag: "", snippets: nil)
        let filter = iTermController.sharedInstance()?.currentSnippetsFilter()
        tags = filter
        for snippet in iTermSnippetsModel.sharedInstance().snippets where snippet.hasTags(filter ?? []) {
            if snippet.tags.isEmpty {
                add(snippet)
            } else {
                addTags(snippet.tags, snippet: snippet, to: root)
            }
        }
        if !root.children.isEmpty, let menu {
            menu.addItem(.separator())
            addTree(root.children, to: menu)
        }
    }

    // Adds one submenu per node, ordered by tag. Each submenu holds the
    // submenus of the node's children, then a separator if there are both,
    // then the node's snippets ordered by title.
    private func addTree(_ tree: [TagNode], to menu: NSMenu) {
        // -[NSString compare:] orders accented tags differently from Swift's
        // < on String: it puts “Éditer” before “Fermer”, and < puts it after.
        let sortedNodes = tree.sorted { ($0.tag as NSString).compare($1.tag) == .orderedAscending }
        for node in sortedNodes {
            let item = NSMenuItem(title: node.tag, action: nil, keyEquivalent: "")
            menu.addItem(item)
            let submenu = NSMenu()
            item.submenu = submenu
            if !node.children.isEmpty {
                addTree(node.children, to: submenu)
            }
            let snippets = (node.snippets ?? []).sorted { $0.compareTitle($1) == .orderedAscending }
            if !node.children.isEmpty && !snippets.isEmpty {
                submenu.addItem(.separator())
            }
            for snippet in snippets {
                addSnippet(snippet, to: submenu)
            }
        }
    }

    // The item sends sendSnippet: up the responder chain with the snippet as
    // its represented object.
    private func addSnippet(_ snippet: iTermSnippet, to menu: NSMenu?) {
        let item = NSMenuItem(title: snippet.displayTitle,
                              action: #selector(NSResponder.sendSnippet(_:)),
                              keyEquivalent: "")
        item.representedObject = snippet
        menu?.addItem(item)
    }

    private func addTags(_ tags: [String], snippet: iTermSnippet, to node: TagNode) {
        for tag in tags {
            // NSString splits at every slash. A Swift String splits only
            // between whole characters, so it would not split a slash
            // followed by a zero-width joiner.
            addTagComponents((tag as NSString).components(separatedBy: "/"), snippet: snippet, to: node)
        }
    }

    private static func folderNode(named name: String) -> TagNode {
        return TagNode(tag: name, snippets: nil)
    }

    private static func tagNode(named name: String, snippet: iTermSnippet) -> TagNode {
        return TagNode(tag: name, snippets: [snippet])
    }

    // Puts snippet under the path of tag components below parent, making
    // folder nodes for the components before the last as needed. Tags are
    // matched as NSString matches them, unit by unit, so a precomposed accent
    // and a decomposed one make two nodes.
    private func addTagComponents(_ components: [String], snippet: iTermSnippet, to parent: TagNode) {
        let name = components[0]
        let existing = parent.children.first { ($0.tag as NSString).isEqual(to: name) }
        if components.count == 1 {
            if let existing {
                existing.snippets?.append(snippet)
            } else {
                parent.children.append(Self.tagNode(named: name, snippet: snippet))
            }
        } else {
            let folder: TagNode
            if let existing {
                folder = existing
            } else {
                folder = Self.folderNode(named: name)
                parent.children.append(folder)
            }
            addTagComponents(Array(components.dropFirst()), snippet: snippet, to: folder)
        }
    }

    // The action of the hint item. The item has no target and nothing in the
    // responder chain implements this method, so the hint is always disabled.
    @objc func bogus() {
    }

    private func add(_ snippet: iTermSnippet) {
        addSnippet(snippet, to: menu)
    }
}
