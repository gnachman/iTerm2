//
//  iTermStatusBarLayoutAlgorithm.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/19/19.
//

import Foundation

// The abstract root of the status bar layout algorithms. A layout algorithm
// decides which of a status bar's container views are shown and how wide each
// one is. Clients get one from the factory, which picks the subclass that a
// layout setting names; only subclasses create instances directly, and the
// root class itself is never instantiated.
@objc(iTermStatusBarLayoutAlgorithm)
class iTermStatusBarLayoutAlgorithm: NSObject {
    // The view that must stay visible when the others do not all fit, if any.
    @objc let mandatoryView: iTermStatusBarContainerView?

    // Whether components that report themselves empty are left out.
    @objc var removeEmptyComponents: Bool

    // Makes the algorithm that `setting` names. A profile stores the setting as
    // an integer, and a hand-edited profile can hold a value that names no
    // algorithm; the result is then nil.
    @objc(layoutAlgorithmWithContainerViews:mandatoryView:statusBarWidth:setting:removeEmptyComponents:)
    class func makeLayoutAlgorithm(containerViews: [iTermStatusBarContainerView],
                                   mandatoryView: iTermStatusBarContainerView?,
                                   statusBarWidth: CGFloat,
                                   setting: iTermStatusBarLayoutAlgorithmSetting,
                                   removeEmptyComponents: Bool) -> iTermStatusBarLayoutAlgorithm? {
        switch setting {
        case .stable:
            return iTermStatusBarStableLayoutAlgorithm(containerViews: containerViews,
                                                       mandatoryView: mandatoryView,
                                                       statusBarWidth: statusBarWidth,
                                                       removeEmptyComponents: removeEmptyComponents)
        case .tightlyPacked:
            return iTermStatusBarTightlyPackedLayoutAlgorithm(containerViews: containerViews,
                                                              mandatoryView: mandatoryView,
                                                              statusBarWidth: statusBarWidth,
                                                              removeEmptyComponents: removeEmptyComponents)
        @unknown default:
            return nil
        }
    }

    // For subclasses only; clients use the factory. The container views and
    // the width are not kept here: each subclass keeps what it needs of them.
    @objc(initWithContainerViews:mandatoryView:statusBarWidth:removeEmptyComponents:)
    init(containerViews: [iTermStatusBarContainerView],
         mandatoryView: iTermStatusBarContainerView?,
         statusBarWidth: CGFloat,
         removeEmptyComponents: Bool) {
        self.mandatoryView = mandatoryView
        self.removeEmptyComponents = removeEmptyComponents
        super.init()
        // The root class is abstract: it cannot say which views are visible.
        it_assert(type(of: self) != iTermStatusBarLayoutAlgorithm.self,
                  "iTermStatusBarLayoutAlgorithm is abstract; make a subclass")
    }

    // Returns the container views to show, in display order. Every subclass
    // overrides this.
    @objc
    func visibleContainerViews() -> [iTermStatusBarContainerView] {
        it_fatalError("Subclasses of iTermStatusBarLayoutAlgorithm must override visibleContainerViews")
    }
}
