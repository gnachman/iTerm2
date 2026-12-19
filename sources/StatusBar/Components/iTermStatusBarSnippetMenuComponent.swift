//
//  iTermStatusBarSnippetMenuComponent.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/9/20.
//

import AppKit

// A status bar component labeled “Send Snippet…”. Clicking it opens a menu of
// the user's snippets, followed by an item that opens the snippets editor.
// Profiles save its class name in status bar layouts, so the runtime name must
// not change.
@objc(iTermStatusBarSnippetMenuComponent)
class iTermStatusBarSnippetMenuComponent: iTermStatusBarTextComponent {
    override func statusBarComponentIcon() -> NSImage? {
        return NSImage.it_cacheableImageNamed("StatusBarIconSnippet", for: type(of: self))
    }

    override func statusBarComponentShortDescription() -> String {
        return String(localized: "StatusBarSnippet.ShortDescription",
                      defaultValue: "Snippets Menu",
                      comment: "Short description of the snippets menu status bar component")
    }

    override func statusBarComponentDetailedDescription() -> String {
        return String(localized: "StatusBarSnippet.DetailedDescription",
                      defaultValue: "When clicked, opens a menu of snippets. Snippets are saved text strings that can be pasted quickly.",
                      comment: "Detailed description of the snippets menu status bar component")
    }

    override func statusBarComponentExemplar(withBackgroundColor backgroundColor: NSColor,
                                             textColor: NSColor) -> Any {
        return String(localized: "StatusBarSnippet.Exemplar",
                      defaultValue: "Snippet…",
                      comment: "Exemplar shown in the status bar component picker for the snippets menu component")
    }

    override func statusBarComponentCanStretch() -> Bool {
        return true
    }

    // The label shown in the status bar. It is the same at every width.
    @objc(stringValue)
    func stringValue() -> String? {
        return String(localized: "StatusBarSnippet.StringValue",
                      defaultValue: "Send Snippet…",
                      comment: "Label shown in the status bar for the snippets menu component")
    }

    override func stringValueForCurrentWidth() -> String? {
        return stringValue()
    }

    override var stringVariants: [String]? {
        return stringValue().map { [$0] }
    }

    // The label is not offered for copying.
    override func statusBarComponentCopyableString() -> String? {
        return nil
    }

    override func statusBarComponentHandlesClicks() -> Bool {
        return true
    }

    // The component is empty when the user has no snippets, whatever its
    // label says.
    override func statusBarComponentIsEmpty() -> Bool {
        return iTermSnippetsModel.sharedInstance().snippets.isEmpty
    }

    override func statusBarComponentDidClick(with view: NSView) {
        openMenu(with: view)
    }

    override func statusBarComponentMouseDown(with view: NSView) {
        openMenu(with: view)
    }

    override func statusBarComponentHandlesMouseDown() -> Bool {
        return true
    }

    // Pops up the snippets menu with its first item at the origin of the
    // clicked view's superview. If the clicked view has no superview, the
    // menu still opens, and the origin is then a point in screen coordinates.
    @objc(openMenuWithView:)
    private func openMenu(with view: NSView) {
        let containingView = view.superview

        let menu = NSMenu()
        // Assigning the menu to a snippets menu controller fills it with the
        // user's snippets. None of the items it adds refers to the
        // controller, so the controller is not needed after that.
        let menuController = iTermSnippetsMenuController()
        menuController.menu = menu

        menu.addItem(NSMenuItem.separator())

        let item = NSMenuItem(title: String(localized: "StatusBarSnippet.EditSnippets",
                                            defaultValue: "Edit Snippets…",
                                            comment: "Menu item to open the snippets editor"),
                              action: #selector(editSnippets(_:)),
                              keyEquivalent: "")
        item.target = self
        menu.addItem(item)

        menu.popUp(positioning: menu.items.first, at: .zero, in: containingView)
    }

    // The action of the “Edit Snippets…” menu item.
    @objc(editSnippets:)
    func editSnippets(_ sender: Any?) {
        delegate?.statusBarComponentEditSnippets(self)
    }
}
