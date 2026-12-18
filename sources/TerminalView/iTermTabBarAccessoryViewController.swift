//
//  iTermTabBarAccessoryViewController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 10/21/18.
//

import AppKit

// A titlebar accessory that shows a view it is given, such as a window's
// tab bar while the tab bar is in the title bar in full screen.
@objc(iTermTabBarAccessoryViewController)
class iTermTabBarAccessoryViewController: NSTitlebarAccessoryViewController, iTermTitleBarAccessoryViewController {
    private let givenView: NSView?

    // The view the controller was made with, even if its view was replaced
    // later. A controller made with -init has none.
    @objc var realView: NSView? {
        return givenView
    }

    @objc(initWithView:)
    init(view: NSView?) {
        givenView = view
        super.init(nibName: nil, bundle: nil)
    }

    // A controller made this way has no view of its own to show.
    @objc convenience init() {
        self.init(view: nil)
    }

    @available(*, unavailable)
    override init(nibName nibNameOrNil: NSNib.Name?, bundle nibBundleOrNil: Bundle?) {
        it_fatalError("init(nibName:bundle:) is unavailable; use init(view:)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) is unavailable; use init(view:)")
    }

    override var description: String {
        return "<\(NSStringFromClass(type(of: self))): \(it_addressString) " +
            "fullScreenMinHeight=\(NSNumber(value: Double(fullScreenMinHeight))) " +
            "frame=\(NSStringFromRect(view.frame)) " +
            "window=\(view.window?.it_addressString ?? "0x0") " +
            "alpha=\(NSNumber(value: Double(view.alphaValue))) " +
            "hidden=\(NSNumber(value: view.isHidden))>"
    }

    // Setting a titlebar accessory's view to nil makes AppKit ask for the
    // view again, which would call this method forever, so a controller
    // made with -init leaves its view unset.
    override func loadView() {
        if let givenView {
            view = givenView
        }
    }

    @objc var needsFullScreenMinHeight: Bool {
        return true
    }
}
