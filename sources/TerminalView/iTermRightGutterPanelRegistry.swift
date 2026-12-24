//
//  iTermRightGutterPanelRegistry.swift
//  iTerm2
//
//  Process-wide registry of right-gutter panel types. Panels register a
//  factory at app launch; SessionView's controller asks the registry which
//  panels to instantiate for a given profile and sums their widths into the
//  right-extra layout budget.
//

import Foundation

@objc(iTermRightGutterPanelRegistry)
class iTermRightGutterPanelRegistry: NSObject {
    // One registered panel type.
    private struct Registration {
        let identifier: String
        let factory: () -> iTermRightGutterPanel
        // NSDictionary, not [AnyHashable: Any]: Objective-C passes a Profile (an
        // NSDictionary), and bridging it to a Swift dictionary copies every key
        // on each call. The layout code asks for widths many times per resize
        // (N^2 for N tmux windows in one window), so the copies dominated it.
        let widthProvider: (NSDictionary?, PTYSession?) -> CGFloat
    }

    private static let instance = iTermRightGutterPanelRegistry()

    // Registrations in the order they were made, which is the panels' layout
    // order from innermost to outermost in the gutter. The registry is used
    // only on the main thread: panels register at launch and the session
    // layout code asks for widths and panels.
    private var registrations: [Registration] = []

    @objc(sharedInstance)
    class func sharedInstance() -> iTermRightGutterPanelRegistry {
        return instance
    }

    private func indexOfRegistration(withIdentifier identifier: String) -> Int? {
        return registrations.firstIndex { $0.identifier == identifier }
    }

    // Registration order is preserved and determines panel layout order
    // (innermost-to-outermost in the gutter). A duplicate identifier replaces
    // the previous registration in its position.
    //
    // The width provider returns the configured width for a panel type. The
    // profile may be nil when a session computes its budget before its
    // profile is set; the session may be nil when computing budgets for a
    // session that doesn't exist yet (e.g., tmux layout sizing). It must be
    // cheap, since it is called whenever a session's layout budget is
    // computed. Return 0 to omit the panel from the budget without
    // instantiating it.
    @objc(registerPanelType:factory:widthProvider:)
    func registerPanelType(_ identifier: String,
                           factory: @escaping () -> iTermRightGutterPanel,
                           widthProvider: @escaping (NSDictionary?, PTYSession?) -> CGFloat) {
        it_betaAssert(Thread.isMainThread, "Right gutter panel types are registered on the main thread only")
        let registration = Registration(identifier: identifier,
                                        factory: factory,
                                        widthProvider: widthProvider)
        if let existing = indexOfRegistration(withIdentifier: identifier) {
            registrations[existing] = registration
        } else {
            registrations.append(registration)
        }
    }

    // Identifiers, in registration order, that should be instantiated for the
    // given profile and session. A panel is enabled if its width provider
    // returns more than 0.
    @objc(enabledPanelIdentifiersForProfile:session:)
    func enabledPanelIdentifiers(forProfile profile: NSDictionary,
                                 session: PTYSession?) -> [String] {
        it_betaAssert(Thread.isMainThread, "The right gutter panel registry is read on the main thread only")
        return registrations.filter { $0.widthProvider(profile, session) > 0 }.map(\.identifier)
    }

    // Returns the sum of the widths of the enabled panels for the given
    // profile and session. It is cheap, because
    // +[PTYSession desiredRightExtraForProfile:session:] calls it every time a
    // session's layout budget is computed.
    @objc(totalWidthForProfile:session:)
    func totalWidth(forProfile profile: NSDictionary?,
                    session: PTYSession?) -> CGFloat {
        it_betaAssert(Thread.isMainThread, "The right gutter panel registry is read on the main thread only")
        var total: CGFloat = 0
        for registration in registrations {
            let width = registration.widthProvider(profile, session)
            if width > 0 {
                total += width
            }
        }
        return total
    }

    // Makes a new panel of the registered type, or returns nil if the
    // identifier is not registered.
    @objc(createPanelWithIdentifier:)
    func createPanel(withIdentifier identifier: String) -> iTermRightGutterPanel? {
        it_betaAssert(Thread.isMainThread, "Right gutter panels are made on the main thread only")
        guard let index = indexOfRegistration(withIdentifier: identifier) else {
            return nil
        }
        return registrations[index].factory()
    }
}
