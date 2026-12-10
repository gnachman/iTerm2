//
//  iTermStatusBarBaseLayoutAlgorithm.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/20/19.
//

import Foundation

// The part of a status bar layout that its subclasses share. It leaves out
// empty components if asked to, removes the component of lowest priority
// until the rest fit at their minimum widths, gives each its minimum width,
// and then grows them in rounds, each by the amount the subclass decides, until
// the width runs out or nothing can grow. Subclasses replace the steps they do
// differently.
@objc(iTermStatusBarBaseLayoutAlgorithm)
class iTermStatusBarBaseLayoutAlgorithm: iTermStatusBarLayoutAlgorithm {
    // The width given to the initializer.
    @objc let statusBarWidth: CGFloat

    // All the container views given to the initializer, in display order.
    private let containerViews: [iTermStatusBarContainerView]

    override init(containerViews: [iTermStatusBarContainerView],
                  mandatoryView: iTermStatusBarContainerView?,
                  statusBarWidth: CGFloat,
                  removeEmptyComponents: Bool) {
        self.statusBarWidth = statusBarWidth
        self.containerViews = containerViews
        super.init(containerViews: containerViews,
                   mandatoryView: mandatoryView,
                   statusBarWidth: statusBarWidth,
                   removeEmptyComponents: removeEmptyComponents)
    }

    // Returns the container views that all fit at their minimum widths, with
    // empty components left out if asked, and sets their desired widths.
    override func visibleContainerViews() -> [iTermStatusBarContainerView] {
        let views = fittingSubsetOfContainerViews(from: unhiddenContainerViews())
        updateDesiredWidths(forViews: views)
        makeWidthsAndOriginsIntegers(views)
        return views
    }

    // MARK: - Choosing views

    @objc
    func unhiddenContainerViews() -> [iTermStatusBarContainerView] {
        if !removeEmptyComponents {
            return containerViews
        }
        return containerViews.filter { !$0.component.statusBarComponentIsEmpty() }
    }

    // Ascending by priority, then by position in the status bar. The
    // mandatory view comes last whatever its priority.
    @objc(containerViewsSortedByPriority:)
    func containerViewsSorted(byPriority eligibleContainerViews: [iTermStatusBarContainerView]) -> [iTermStatusBarContainerView] {
        let mandatoryView = self.mandatoryView
        return eligibleContainerViews.sorted { lhs, rhs in
            let lhsIsMandatory = lhs === mandatoryView
            let rhsIsMandatory = rhs === mandatoryView
            if lhsIsMandatory != rhsIsMandatory {
                return rhsIsMandatory
            }
            let lhsPriority = lhs.component.statusBarComponentPriority()
            let rhsPriority = rhs.component.statusBarComponentPriority()
            if lhsPriority != rhsPriority {
                return lhsPriority < rhsPriority
            }
            let lhsIndex = containerViews.firstIndex(of: lhs) ?? NSNotFound
            let rhsIndex = containerViews.firstIndex(of: rhs) ?? NSNotFound
            return lhsIndex < rhsIndex
        }
    }

    // Returns a subset of views, in display order, by removing the lowest
    // priority item until their minimum widths all fit in the status bar.
    @objc(fittingSubsetOfContainerViewsFrom:)
    func fittingSubsetOfContainerViews(from views: [iTermStatusBarContainerView]) -> [iTermStatusBarContainerView] {
        if statusBarWidth < iTermStatusBarViewControllerMargin * 2 {
            return []
        }

        var prioritized = containerViewsSorted(byPriority: views)
        // Removing a view that takes no room would not help the others fit.
        var removalCandidates = prioritized.filter {
            minimumWidth(for: $0.component) > 0 || $0.component.statusBarComponentIcon() != nil
        }
        var desiredWidth = minimumWidth(of: prioritized)
        while desiredWidth > statusBarWidth {
            // There may be no candidate when the margins of views of no width
            // are what does not fit. Those views are all kept.
            guard let viewToRemove = removalCandidates.first else {
                break
            }
            let adjacentViewToRemove = viewToRemoveAdjacentToViewBeingRemoved(viewToRemove,
                                                                              fromViews: inDisplayOrder(prioritized))

            // Remove the view with the lowest priority
            prioritized.removeAll { $0 === viewToRemove }
            removalCandidates.removeAll { $0 === viewToRemove }

            // And remove an adjacent spring if the algorithm so prefers.
            if let adjacentViewToRemove {
                prioritized.removeAll { $0 === adjacentViewToRemove }
                removalCandidates.removeAll { $0 === adjacentViewToRemove }
            }
            desiredWidth = minimumWidth(of: removalCandidates)
        }
        return inDisplayOrder(prioritized)
    }

    // For subclasses that remove a neighbor along with a view that does not
    // fit. views holds the remaining views, including the one being removed,
    // in display order.
    @objc(viewToRemoveAdjacentToViewBeingRemoved:fromViews:)
    func viewToRemoveAdjacentToViewBeingRemoved(_ viewBeingRemoved: iTermStatusBarContainerView,
                                                fromViews views: [iTermStatusBarContainerView]) -> iTermStatusBarContainerView? {
        return nil
    }

    private func inDisplayOrder(_ views: [iTermStatusBarContainerView]) -> [iTermStatusBarContainerView] {
        return containerViews.filter { views.contains($0) }
    }

    // MARK: - Margins and minimum and maximum widths

    @objc
    func updateMargins(_ views: [iTermStatusBarContainerView]) {
        // Only the last view with margins has a whole one on its right.
        var foundMargin = false
        for view in views.reversed() {
            if view.component.statusBarComponentHasMargins() {
                view.leftMargin = iTermStatusBarViewControllerMargin / 2 + 1
                view.rightMargin = foundMargin ? iTermStatusBarViewControllerMargin / 2 : iTermStatusBarViewControllerMargin
                foundMargin = true
            } else {
                view.leftMargin = 0
                view.rightMargin = 0
            }
        }
    }

    @objc(totalMarginWidthForViews:)
    func totalMarginWidth(for views: [iTermStatusBarContainerView]) -> CGFloat {
        return views.reduce(0) { $0 + $1.leftMargin + $1.rightMargin }
    }

    // The width views need at their minimum widths, with icons and margins.
    // Updates their margins.
    @objc(minimumWidthOfContainerViews:)
    func minimumWidth(of views: [iTermStatusBarContainerView]) -> CGFloat {
        updateMargins(views)
        return views.reduce(0) { sum, view in
            let width = minimumWidth(for: view.component) + iconWidth(of: view.component)
            DLog("Minimum width of \(type(of: view.component)) is \(width)")
            return sum + view.leftMargin + width + view.rightMargin
        }
    }

    @objc(minimumWidthForComponent:)
    func minimumWidth(for component: iTermStatusBarComponent) -> CGFloat {
        let minPreferred = component.statusBarComponentMinimumWidth()
        guard let knobValue = widthKnobValue(iTermStatusBarMinimumWidthKey, of: component) else {
            return minPreferred
        }
        return max(knobValue, minPreferred)
    }

    @objc(maximumWidthForComponent:)
    func maximumWidth(for component: iTermStatusBarComponent) -> CGFloat {
        let maxPreferred = component.statusBarComponentMaximumWidth()
        // If they conflict, minimum takes precedence over maximum.
        let minimum = minimumWidth(for: component)
        guard let knobValue = widthKnobValue(iTermStatusBarMaximumWidthKey, of: component) else {
            return max(minimum, maxPreferred)
        }
        // min returns its first argument when the second is NaN, so a setting
        // of NaN is ignored.
        return max(minimum, min(maxPreferred, knobValue))
    }

    // The width the user set for component, or nil if there is none. It can
    // be a string in a profile that was not written by the settings window.
    private func widthKnobValue(_ key: String, of component: iTermStatusBarComponent) -> CGFloat? {
        let knobValues = component.configuration[.knobValues] as? NSDictionary
        switch knobValues?[key] {
        case let number as NSNumber:
            return number.doubleValue
        case let string as NSString:
            return string.doubleValue
        default:
            return nil
        }
    }

    private func iconWidth(of component: iTermStatusBarComponent) -> CGFloat {
        return component.statusBarComponentIcon() == nil ? 0 : iTermStatusBarViewControllerIconWidth
    }

    private func preferredWidthIncludingIcon(of component: iTermStatusBarComponent) -> CGFloat {
        return component.statusBarComponentPreferredWidth() + iconWidth(of: component)
    }

    // MARK: - Desired widths

    // Gives each view its minimum width and then, in rounds, the growth the
    // subclass decides.
    @objc(updateDesiredWidthsForViews:)
    func updateDesiredWidths(forViews allViews: [iTermStatusBarContainerView]) {
        updateMargins(allViews)
        var availableWidth = availableWidthAfterInitializingDesiredWidths(of: allViews)
        if availableWidth < 1 {
            return
        }

        var views = viewsThatCanGrow(from: allViews)
        while !views.isEmpty {
            DLog("updateDesiredWidths have \(views.count) views that can grow: available=\(availableWidth)")
            let growth = totalGrowthAfterUpdatingDesiredWidths(forAvailableWidth: availableWidth,
                                                               sumOfSpringConstants: sumOfSpringConstants(inViews: views),
                                                               views: views)
            availableWidth -= growth
            DLog("updateDesiredWidths after divvying: available = \(availableWidth)")
            if availableWidth < 1 {
                return
            }

            let numberBefore = views.count
            views = unsatisfiedViews(among: views)
            if growth < 1 && views.count == numberBefore {
                DLog("Stopping. growth=\(growth) views \(views.count)->\(numberBefore)")
                return
            }
        }
    }

    // For subclasses. Grows views, all of which can grow, by dividing
    // availableWidth among them, and returns the total growth.
    @objc(totalGrowthAfterUpdatingDesiredWidthsForAvailableWidth:sumOfSpringConstants:views:)
    func totalGrowthAfterUpdatingDesiredWidths(forAvailableWidth availableWidth: CGFloat,
                                               sumOfSpringConstants: Double,
                                               views: [iTermStatusBarContainerView]) -> Double {
        return 0
    }

    // Only components that can stretch count.
    @objc(sumOfSpringConstantsInViews:)
    func sumOfSpringConstants(inViews views: [iTermStatusBarContainerView]) -> Double {
        return views.reduce(0.0) { sum, view in
            guard view.component.statusBarComponentCanStretch() else {
                return sum
            }
            return sum + view.component.statusBarComponentSpringConstant()
        }
    }

    @objc
    func makeWidthsAndOriginsIntegers(_ views: [iTermStatusBarContainerView]) {
        for view in views {
            view.desiredOrigin = floor(view.desiredOrigin)
            view.desiredWidth = ceil(view.desiredWidth)
        }
    }

    // Gives each view its minimum width and returns the width left over.
    private func availableWidthAfterInitializingDesiredWidths(of views: [iTermStatusBarContainerView]) -> CGFloat {
        var availableWidth = statusBarWidth - totalMarginWidth(for: views)
        DLog("available=\(availableWidth) before assigning minimums")
        for view in views {
            view.desiredWidth = minimumWidth(for: view.component) + iconWidth(of: view.component)
            availableWidth -= view.desiredWidth
        }
        DLog("available=\(availableWidth) after assigning minimums")
        return availableWidth
    }

    private func viewsThatCanGrow(from views: [iTermStatusBarContainerView]) -> [iTermStatusBarContainerView] {
        return views.filter { view in
            let component = view.component
            return component.statusBarComponentCanStretch() &&
                view.desiredWidth < maximumWidth(for: component) &&
                floor(preferredWidthIncludingIcon(of: component)) > floor(view.desiredWidth)
        }
    }

    // Returns the views that are still at least a whole point narrower than
    // they prefer to be.
    private func unsatisfiedViews(among views: [iTermStatusBarContainerView]) -> [iTermStatusBarContainerView] {
        return views.filter { view in
            let preferredWidth = preferredWidthIncludingIcon(of: view.component)
            let unsatisfied = floor(preferredWidth) > ceil(view.desiredWidth)
            if unsatisfied {
                DLog("\(type(of: view.component)) unsatisfied prefers=\(preferredWidth) allocated=\(view.desiredWidth)")
            }
            return unsatisfied
        }
    }
}
