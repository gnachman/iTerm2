//
//  iTermTestHostActivation.swift
//  iTerm2
//
//  Created by George Nachman on 12/19/26.
//

import AppKit

// Keeps a unit-test host from taking focus from the person using the Mac.
//
// The app activates itself in many places (editing a tab title, launching a session, showing an
// alert, and so on), and tests reach some of them. When this is in effect, -[iTermApplication
// activate], -[iTermApplication activateIgnoringOtherApps:], and
// -[NSRunningApplication it_activateWithOptions:] on the current application do nothing, and an
// activation that happens anyway (such as the one at launch) is given up as soon as it happens.
//
// Tests that need the app to be active are skipped unless ITERM2_ONSCREEN_TESTS=1 (see
// ModernTests/OnscreenTestGate.swift), so the same variable turns this off.
@objc(iTermTestHostActivation)
class TestHostActivation: NSObject {
    @objc static let suppressed: Bool = {
        return shouldSuppress(isRunningUnitTests: NSApplication.shared.isRunningUnitTests(),
                              environment: ProcessInfo.processInfo.environment)
    }()

    static func shouldSuppress(isRunningUnitTests: Bool, environment: [String: String]) -> Bool {
        return isRunningUnitTests && environment["ITERM2_ONSCREEN_TESTS"] != "1"
    }

    private static var observer: NSObjectProtocol?

    // Call once at launch. Gives up activations that happen despite the overrides, such as the
    // one LaunchServices does when xcodebuild launches the test host.
    @objc static func install() {
        guard suppressed, observer == nil else {
            return
        }
        RLog("Test host will not activate. Set ITERM2_ONSCREEN_TESTS=1 to allow it.")
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                          object: NSApp,
                                                          queue: nil) { _ in
            guard NSApp.isActive else {
                return
            }
            DLog("Test host became active. Deactivating.")
            NSApp.deactivate()
        }
    }
}

extension NSRunningApplication {
    // Use in place of activate(options:) for the current application, so a test host doesn't
    // take focus. See TestHostActivation.
    @objc(it_activateWithOptions:)
    @discardableResult
    func it_activate(options: NSApplication.ActivationOptions) -> Bool {
        if TestHostActivation.suppressed && self == NSRunningApplication.current {
            DLog("Not activating test host")
            return false
        }
        return activate(options: options)
    }
}
