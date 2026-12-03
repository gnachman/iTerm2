//
//  iTermStatusBarStableLayoutAlgorithm.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/20/19.
//

import Foundation

// The status bar layout for the “stable” setting. Components are shown, in
// their order, only while each could be as wide as the widest minimum width
// among them (a fixed spacer counts at its own width). Components that do
// not fit are removed one at a time: springs first, then fixed
// spacers, then the component of lowest priority; never the mandatory view.
// Components of infinite priority get an equal share of the width first, and
// the rest is divided among the others in proportion to their spring
// constants.
@objc(iTermStatusBarStableLayoutAlgorithm)
class iTermStatusBarStableLayoutAlgorithm: iTermStatusBarBaseLayoutAlgorithm {
    // C's MIN and MAX macros, (a < b) ? a : b and (a < b) ? b : a. Swift's min
    // and max choose the other operand when one of them is NaN, which a spring
    // constant of infinity produces (zero times infinity); these give the NaN
    // where the macros do.
    private static func cMin(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        return a < b ? a : b
    }

    private static func cMax(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        return a < b ? b : a
    }

    // When several views share the largest minimum width, this returns the first.
    private func containerViewWithLargestMinimumWidth(from views: [iTermStatusBarContainerView]) -> iTermStatusBarContainerView? {
        return views.max { $0.minimumWidthIncludingIcon < $1.minimumWidthIncludingIcon }
    }

    private func componentIsSpacer(_ component: iTermStatusBarComponent) -> Bool {
        return component is iTermStatusBarSpringComponent || component is iTermStatusBarFixedSpacerComponent
    }

    // Returns the components on both sides of views[index] if both are
    // spacers, or nil if either is not or the view is first or last.
    private func spacersOnBothSides(of index: Int,
                                    in views: [iTermStatusBarContainerView]) -> (left: iTermStatusBarComponent, right: iTermStatusBarComponent)? {
        if index == 0 {
            return nil
        }
        if index + 1 == views.count {
            return nil
        }
        let left = views[index - 1].component
        let right = views[index + 1].component
        if !componentIsSpacer(left) || !componentIsSpacer(right) {
            return nil
        }
        return (left, right)
    }

    // Every view is counted at the largest minimum width among them, except
    // fixed spacers, which are counted at their own width.
    override func minimumWidth(of views: [iTermStatusBarContainerView]) -> CGFloat {
        updateMargins(views)
        let largestMinimumSize = containerViewWithLargestMinimumWidth(from: views)?.minimumWidthIncludingIcon ?? 0
        let viewsExFixedSpacers = viewsExcludingFixedSpacers(views)
        let widthOfAllFixedSpacers = widthOfFixedSpacers(among: views)
        let marginWidth = totalMarginWidth(for: views)
        return largestMinimumSize * CGFloat(viewsExFixedSpacers.count) + widthOfAllFixedSpacers + marginWidth
    }

    private func visibleContainerViewsAllowingEqualSpacing(from visibleContainerViews: [iTermStatusBarContainerView]) -> [iTermStatusBarContainerView] {
        let sortedViews = containerViewsSorted(byPriority: visibleContainerViews)
        return visibleContainerViewsAllowingEqualSpacing(fromSortedViews: sortedViews,
                                                         orderedViews: visibleContainerViews)
    }

    // sortedViews holds the same views as orderedViews, in ascending order of
    // priority. Removes views until the rest fit, then returns them in their
    // original order.
    private func visibleContainerViewsAllowingEqualSpacing(fromSortedViews sortedViewsIn: [iTermStatusBarContainerView],
                                                           orderedViews orderedViewsIn: [iTermStatusBarContainerView]) -> [iTermStatusBarContainerView] {
        var sortedViews = sortedViewsIn
        var orderedViews = orderedViewsIn
        if statusBarWidth >= minimumWidth(of: orderedViews) {
            return orderedViews
        }
        if orderedViews.isEmpty {
            return []
        }
        var removalCandidates = sortedViews
        if let mandatoryView {
            removalCandidates = Self.removingFirst(mandatoryView, from: removalCandidates)
        }
        if removalCandidates.isEmpty {
            return orderedViews
        }
        guard let viewToRemove = bestViewToRemove(from: removalCandidates) else {
            it_fatalError("No view to remove from a nonempty list")
        }
        if let adjacentViewToRemove = viewToRemoveAdjacentToViewBeingRemoved(viewToRemove, fromViews: orderedViews) {
            sortedViews = Self.removingFirst(adjacentViewToRemove, from: sortedViews)
            orderedViews = Self.removingFirst(adjacentViewToRemove, from: orderedViews)
        }
        sortedViews = Self.removingFirst(viewToRemove, from: sortedViews)
        orderedViews = Self.removingFirst(viewToRemove, from: orderedViews)
        return visibleContainerViewsAllowingEqualSpacing(fromSortedViews: sortedViews,
                                                         orderedViews: orderedViews)
    }

    // Returns views without the first occurrence of view, or views unchanged
    // if it does not hold view. Container views are equal only to themselves.
    private static func removingFirst(_ view: iTermStatusBarContainerView,
                                      from views: [iTermStatusBarContainerView]) -> [iTermStatusBarContainerView] {
        guard let index = views.firstIndex(where: { $0 === view }) else {
            return views
        }
        var result = views
        result.remove(at: index)
        return result
    }

    // views are sorted ascending by priority. Spacers go first regardless of
    // priority (springs before fixed spacers), then views from lowest to
    // highest priority. Among views of equal priority the one with the larger
    // minimum width, compared in whole points, goes first, and then the one
    // later in views. Among spacers of the same kind the first in views (the
    // lowest priority) goes first.
    private func bestViewToRemove(from views: [iTermStatusBarContainerView]) -> iTermStatusBarContainerView? {
        func score(_ view: iTermStatusBarContainerView) -> Int {
            if view.component is iTermStatusBarSpringComponent {
                return 2
            }
            if view.component is iTermStatusBarFixedSpacerComponent {
                return 1
            }
            return 0
        }
        // True if b is a better view to remove than a.
        func prefers(_ b: iTermStatusBarContainerView, over a: iTermStatusBarContainerView) -> Bool {
            let aScore = score(a)
            let bScore = score(b)
            if aScore != 0 || bScore != 0 {
                return aScore < bScore
            }
            // Lower priority is better to remove.
            let aPriority = a.component.statusBarComponentPriority()
            let bPriority = b.component.statusBarComponentPriority()
            if aPriority != bPriority {
                return bPriority < aPriority
            }

            // Then the larger minimum width, in whole points.
            let aWidth = it_floatToInteger(a.minimumWidthIncludingIcon, to: Int.self)
            let bWidth = it_floatToInteger(b.minimumWidthIncludingIcon, to: Int.self)
            if aWidth != bWidth {
                return aWidth < bWidth
            }

            // Then the larger index.
            let aIndex = views.firstIndex(where: { $0 === a }) ?? NSNotFound
            let bIndex = views.firstIndex(where: { $0 === b }) ?? NSNotFound
            return aIndex < bIndex
        }
        // max(by:) keeps the first of equally good views.
        return views.max { prefers($1, over: $0) }
    }

    private func visibleContainerViewsAllowingEqualSpacing() -> [iTermStatusBarContainerView] {
        if statusBarWidth <= 0 {
            return []
        }
        return visibleContainerViewsAllowingEqualSpacing(from: unhiddenContainerViews())
    }

    // When the view being removed has a spacer on each side, one of them goes
    // too: the one with the larger spring constant, or on a tie the one
    // nearer the middle of views: the right one when the removed view's index
    // is below views.count / 2, and the left one otherwise, including when
    // the index is exactly views.count / 2.
    @objc(viewToRemoveAdjacentToViewBeingRemoved:fromViews:)
    private func viewToRemoveAdjacentToViewBeingRemoved(_ viewBeingRemoved: iTermStatusBarContainerView,
                                                        fromViews views: [iTermStatusBarContainerView]) -> iTermStatusBarContainerView? {
        guard let index = views.firstIndex(where: { $0 === viewBeingRemoved }) else {
            it_fatalError("The view being removed is not among the views")
        }
        guard let (left, right) = spacersOnBothSides(of: index, in: views) else {
            return nil
        }
        if left.statusBarComponentSpringConstant() > right.statusBarComponentSpringConstant() {
            return views[index - 1]
        } else if left.statusBarComponentSpringConstant() < right.statusBarComponentSpringConstant() {
            return views[index + 1]
        } else if index < views.count / 2 {
            return views[index + 1]
        } else {
            return views[index - 1]
        }
    }

    private func viewsExcludingFixedSpacers(_ views: [iTermStatusBarContainerView]) -> [iTermStatusBarContainerView] {
        return views.filter { !($0.component is iTermStatusBarFixedSpacerComponent) }
    }

    private func viewsExcludingPreallocatedViews(_ views: [iTermStatusBarContainerView]) -> [iTermStatusBarContainerView] {
        return views.filter { $0.component.statusBarComponentPriority() != .infinity }
    }

    private func widthOfFixedSpacers(among views: [iTermStatusBarContainerView]) -> CGFloat {
        return views.reduce(0.0) { partialSum, view in
            guard view.component is iTermStatusBarFixedSpacerComponent else {
                return partialSum
            }
            return partialSum + view.minimumWidthIncludingIcon
        }
    }

    @objc(sumOfSpringConstantsInViews:)
    private func sumOfSpringConstants(inViews views: [iTermStatusBarContainerView]) -> Double {
        return views.reduce(0.0) { partialSum, view in
            partialSum + view.component.statusBarComponentSpringConstant()
        }
    }

    // Gives the views of infinite priority their widths before the others
    // and returns the total given. Each gets an equal share of totalWidth (or
    // its minimum width, if that is larger) when such shares for every view
    // would fit; otherwise they divide totalWidth among themselves in whole
    // points, each up to its maximum width.
    private func preallocatedWidth(in views: [iTermStatusBarContainerView],
                                   fromWidth totalWidth: CGFloat) -> CGFloat {
        let preallocatedViews = views.filter { $0.component.statusBarComponentPriority() == .infinity }
        if preallocatedViews.isEmpty {
            // Normal case
            return 0
        }
        let singleUnitWidth = floor(totalWidth / CGFloat(views.count))
        let sumOfPreferredSizesOfPreallocatedViews = round(views.reduce(0.0) { sum, view in
            sum + Self.cMax(Self.cMin(maximumWidth(for: view.component), singleUnitWidth),
                            view.minimumWidthIncludingIcon)
        })
        if sumOfPreferredSizesOfPreallocatedViews <= totalWidth {
            // Can use larger of min width or the standard 1-unit size for all preallocated views.
            var preallocation: CGFloat = 0
            for view in preallocatedViews {
                let width = Self.cMax(singleUnitWidth, view.minimumWidthIncludingIcon)
                view.desiredWidth = width
                preallocation += width
            }
            return preallocation
        }
        // Not enough space. Divide all available space among preallocated views, leaving nothing for others.
        // Start by initializing all desired widths to 0.
        for view in preallocatedViews {
            view.desiredWidth = 0
        }

        // Assign totalWidth evenly, up to max size of each component.
        var available = totalWidth
        var numberOfGrowableViews = CGFloat(preallocatedViews.count)
        var preallocation: CGFloat = 0
        while round(available) > 0 && available >= numberOfGrowableViews {
            let apportionment = floor(available / numberOfGrowableViews)
            numberOfGrowableViews = 0
            for view in preallocatedViews {
                let maxWidth = Self.cMax(minimumWidth(for: view.component),
                                         maximumWidth(for: view.component))
                let oldWidth = view.desiredWidth
                let newWidth = Self.cMin(maxWidth, oldWidth + apportionment)
                if round(newWidth) == round(oldWidth) {
                    continue
                }
                view.desiredWidth = newWidth
                let growth = newWidth - oldWidth
                available -= growth
                preallocation += growth
                if round(newWidth) < maxWidth {
                    numberOfGrowableViews += 1
                }
            }
        }
        return preallocation
    }

    @objc(updateDesiredWidthsForViews:)
    private func updateDesiredWidths(forViews views: [iTermStatusBarContainerView]) {
        updateMargins(views)
        let viewsExFixedSpacers = viewsExcludingFixedSpacers(views)
        let widthOfAllFixedSpacers = widthOfFixedSpacers(among: views)
        let marginWidth = totalMarginWidth(for: views)
        let availableWidthBeforePreallocation = statusBarWidth - marginWidth - widthOfAllFixedSpacers
        let preallocated = preallocatedWidth(in: viewsExFixedSpacers,
                                             fromWidth: availableWidthBeforePreallocation)
        var availableWidth = availableWidthBeforePreallocation - preallocated
        var viewsExPreallocatedViews = viewsExcludingPreallocatedViews(views)

        // Initialize desired width to 0 for non-preallocated views.
        for view in viewsExPreallocatedViews {
            view.desiredWidth = 0
        }

        // Distribute remaining space in proportion to spring constants.
        while round(availableWidth) > 0 && !viewsExPreallocatedViews.isEmpty {
            let (remainingWidth, changed) = distributeNonPreallocatedAvailableWidth(availableWidth,
                                                                                    among: viewsExPreallocatedViews)
            availableWidth = remainingWidth
            if !changed {
                break
            }
            viewsExPreallocatedViews = viewsExPreallocatedViews.filter {
                $0.desiredWidth < maximumWidth(for: $0.component)
            }
        }
    }

    // Grows each view by its share of availableWidth, in proportion to its
    // spring constant and up to its maximum width; a view starting from zero
    // gets at least its minimum width, and a fixed spacer gets its own width.
    // Returns the width left over and whether any view's width, rounded to
    // the nearest point, changed.
    private func distributeNonPreallocatedAvailableWidth(_ availableWidth: CGFloat,
                                                         among views: [iTermStatusBarContainerView]) -> (remainingWidth: CGFloat, changed: Bool) {
        var changed = false
        let viewsExFixedSpacers = viewsExcludingFixedSpacers(views)
        let springConstantSum = sumOfSpringConstants(inViews: viewsExFixedSpacers)
        let apportionment = availableWidth / springConstantSum
        var remainingWidth = availableWidth
        DLog("updateDesiredWidthsForViews available=\(availableWidth as NSNumber) apportionment=\(apportionment as NSNumber)")
        for view in views {
            let oldWidth = view.desiredWidth
            var newWidth: CGFloat
            if view.component is iTermStatusBarFixedSpacerComponent {
                newWidth = view.minimumWidthIncludingIcon
            } else {
                let maxSize = maximumWidth(for: view.component)
                let minSize = minimumWidth(for: view.component)
                newWidth = Self.cMin(Self.cMax(minSize, maxSize),
                                     oldWidth + apportionment * view.component.statusBarComponentSpringConstant())
                if oldWidth == 0 {
                    newWidth = Self.cMax(newWidth, minSize)
                }
            }
            if round(oldWidth) != round(newWidth) {
                changed = true
            }
            view.desiredWidth = newWidth
            let growth = newWidth - oldWidth
            remainingWidth -= growth
        }
        return (remainingWidth, changed)
    }

    override func visibleContainerViews() -> [iTermStatusBarContainerView] {
        let views = visibleContainerViewsAllowingEqualSpacing()
        updateDesiredWidths(forViews: views)
        makeWidthsAndOriginsIntegers(views)
        return views
    }
}
