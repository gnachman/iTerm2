//
//  iTermShortcutsViewController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/7/20.
//

import AppKit

/// The Shortcuts pane of the classic Settings window. It holds an inner tab
/// view with two tabs, Actions and Snippets. When the nib loads, the pane puts
/// the views of the Actions editor and the Snippets editor into those tabs.
///
/// PreferencePanel.xib creates the pane with `-init` and connects its outlets
/// by key-value coding under the Objective-C names given below, so the class
/// declares no initializer and every outlet is optional with a default of nil.
@objc(iTermShortcutsViewController)
class iTermShortcutsViewController: iTermPreferencesBaseViewController {
    /// The inner tab view, whose items are identified as Actions and Snippets.
    /// The method `tabView()` returns it.
    @IBOutlet @objc(_tabView) var tabViewOutlet: NSTabView?

    /// The editor for the list of actions. The nib holds it as a top-level
    /// object that nothing else in the nib references, so this strong
    /// reference may be the only one the app keeps.
    @IBOutlet @objc(_actionsViewController) var actionsViewController: iTermActionsEditingViewController?

    /// The editor for the list of snippets, a top-level nib object held
    /// strongly for the same reason as the actions editor.
    @IBOutlet @objc(_snippetsViewController) var snippetsViewController: iTermSnippetsEditingViewController?

    /// The Actions tab item's own view, which receives the actions editor's
    /// view.
    @IBOutlet @objc(_actionsView) var actionsView: NSView?

    /// A view inside the Snippets tab item's view, which receives the
    /// snippets editor's view.
    @IBOutlet @objc(_snippetsView) var snippetsView: NSView?

    /// Lets the actions editor offer every profile type, then puts each
    /// editor's view into its container. The superclass's version is
    /// NSObject's, which does nothing, so it is not called.
    ///
    /// The editors require a container view. When a container outlet is not
    /// connected, its editor is not set up at all; the nib connects both.
    override func awakeFromNib() {
        actionsViewController?.profileType = .all
        if let actionsView {
            actionsViewController?.defineControls(inContainer: self, containerView: actionsView)
        }
        if let snippetsView {
            snippetsViewController?.defineControls(inContainer: self, containerView: snippetsView)
        }
    }

    override func tabView() -> NSTabView? {
        return tabViewOutlet
    }

    override func minimumWidth() -> CGFloat {
        return 778
    }

    /// Selects the inner tab that holds the search document's editor and
    /// returns that tab's container view, for the Settings window to
    /// highlight. Sets `willChangeTab` to true exactly when the selected inner
    /// tab changes. For a document this pane does not own, returns nil and
    /// changes nothing.
    override func searchableViewControllerRevealItem(for document: iTermPreferencesSearchDocument?,
                                                     forQuery query: String?,
                                                     // SWIFT-MIGRATION-IUO: iTermSearchableViewController.h, which has no nullability annotations, declares the flag pointer; PreferencePanel always passes the address of a local.
                                                     willChangeTab: UnsafeMutablePointer<ObjCBool>!) -> NSView? {
        let tabIdentifier: String
        let containerView: NSView?
        switch document?.identifier {
        case kPreferenceKeyActions:
            tabIdentifier = "Actions"
            containerView = actionsView
        case kPreferenceKeySnippets:
            tabIdentifier = "Snippets"
            containerView = snippetsView
        default:
            return nil
        }
        // SWIFT-MIGRATION-SHIM: iTermSearchableViewController, an Objective-C protocol, returns the flag through this pointer, which PreferencePanel reads.
        willChangeTab.pointee = ObjCBool((tabViewOutlet?.selectedTabViewItem?.identifier as? String) != tabIdentifier)
        tabViewOutlet?.selectTabViewItem(withIdentifier: tabIdentifier)
        return containerView
    }
}
