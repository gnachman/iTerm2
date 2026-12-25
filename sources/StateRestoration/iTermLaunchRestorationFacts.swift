//
//  iTermLaunchRestorationFacts.swift
//  iTerm2
//

import AppKit

/// What AppKit did about restoring windows on this launch. SpacesRestorationNotice and
/// SessionRestorationSpaces both need to know whether AppKit put restored windows back on their
/// Spaces itself, and they read it here.
///
/// Two facts decide it:
/// - Whether loginwindow relaunched iTerm2 to reopen its windows after a restart or logout. That
///   can only be read from the launch's open-application event, in applicationDidFinishLaunching.
/// - Whether AppKit asked iTerm2 to restore any window, which it does only when macOS kept saved
///   state for iTerm2. Nothing documents when AppKit stops asking. Code that needs the facts
///   passes a block to whenKnown(_:), which runs at applicationDidFinishLaunching, and checks
///   appKitRestoresSpaces again when it acts.
///
/// A request that comes after that is answered only for a window that hasn’t finished restoring:
/// the restorable state driver hands AppKit a window only if AppKit asked for it before then, and
/// a later request gets nil (-invokeRemainingCompletionBlocksAsFailure, or the `_ready` check in
/// -setSystemRestorationCallback:windowIdentifier:). Code that acts on the facts has to allow for
/// such a request (see SessionRestorationSpaces).
@objc(iTermLaunchRestorationFacts)
final class LaunchRestorationFacts: NSObject {
    @objc static let shared = LaunchRestorationFacts()

    /// Whether loginwindow relaunched iTerm2 to reopen its windows. Nil until
    /// applicationDidFinishLaunching.
    private(set) var relaunchedByLoginWindow: Bool?

    /// Whether AppKit asked iTerm2 to restore at least one window on this launch.
    private(set) var appKitRestoredWindows = false

    /// Blocks waiting for applicationDidFinishLaunching, in the order they were added.
    private var waiting = [() -> Void]()

    /// Whether the facts are final.
    var isKnown: Bool {
        relaunchedByLoginWindow != nil
    }

    /// Whether AppKit puts restored windows on their Spaces itself on this launch (when “Restore
    /// windows to same Spaces” applies), so iTerm2 must not move any. Meaningful once isKnown;
    /// it can still become true later, if AppKit asks to restore a window after
    /// applicationDidFinishLaunching.
    var appKitRestoresSpaces: Bool {
        relaunchedByLoginWindow == true || appKitRestoredWindows
    }

    /// Call each time AppKit asks iTerm2 to restore a window.
    @objc(appKitWillRestoreWindowWithIdentifier:)
    func appKitWillRestoreWindow(identifier: String) {
        if isKnown && !appKitRestoredWindows {
            RLog("AppKit asked to restore window \(identifier) after applicationDidFinishLaunching")
        }
        appKitRestoredWindows = true
    }

    /// Call from applicationDidFinishLaunching. AppKit posts WillFinishLaunching before it
    /// dispatches the launch's open-application event, and DidFinishLaunching from that event's
    /// handler, so this is where the event can be read.
    @objc func applicationDidFinishLaunching() {
        applicationDidFinishLaunching(relaunchedByLoginWindow: Self.wasRelaunchedByLoginWindow())
    }

    func applicationDidFinishLaunching(relaunchedByLoginWindow value: Bool) {
        guard !isKnown else {
            return
        }
        relaunchedByLoginWindow = value
        DLog("relaunchedByLoginWindow=\(value) appKitRestoredWindows=\(appKitRestoredWindows)")
        let blocks = waiting
        waiting.removeAll()
        for block in blocks {
            block()
        }
    }

    /// Runs `block` now if the facts are known, or else at applicationDidFinishLaunching. Blocks
    /// run in the order they were added.
    func whenKnown(_ block: @escaping () -> Void) {
        if isKnown {
            block()
        } else {
            waiting.append(block)
        }
    }

    // When macOS relaunches apps after a restart or logout (“Reopen windows when logging back
    // in”), AppKit already puts windows back on their Spaces. loginwindow marks that relaunch with
    // 'rsto' = 'yes ' in the open-application event (seen on macOS 27). An ordinary login item
    // launch is marked differently (keyAEPropData = keyAELaunchedAsLogInItem, with no 'rsto'), and
    // AppKit doesn't restore Spaces for it, nor for a launch by the user.
    private static func wasRelaunchedByLoginWindow() -> Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        DLog("Launch Apple event: \(String(describing: event))")
        guard let event,
              event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEOpenApplication) else {
            return false
        }
        // A parameter of type typeType whose value is 'yes '.
        guard let value = event.paramDescriptor(forKeyword: fourCharCode("rsto")) else {
            return false
        }
        return value.typeCodeValue == fourCharCode("yes ")
    }

    private static func fourCharCode(_ string: String) -> FourCharCode {
        return string.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
    }
}
