//
//  iTermUntitledWindowStateMachine.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/24/20.
//

import AppKit

@objc(iTermUntitledWindowStateMachineDelegate)
protocol iTermUntitledWindowStateMachineDelegate: NSObjectProtocol {
    @objc(untitledWindowStateMachineCreateNewWindow:)
    func untitledWindowStateMachineCreateNewWindow(_ sender: iTermUntitledWindowStateMachine)
}

// Decides when to ask the delegate for an untitled window at launch. A window is created only
// once window restoration and app initialization have both finished and something (the
// startup activities or macOS asking to open an untitled file) wanted one. Restoring a window,
// or settings that open an arrangement or no windows at startup, disable the initial window;
// a request made after launch finished still opens a window.
@objc(iTermUntitledWindowStateMachine)
class iTermUntitledWindowStateMachine: NSObject {
    @objc weak var delegate: iTermUntitledWindowStateMachineDelegate?

    private var windowRestorationComplete = false
    private var disableInitialWindow = false
    private var initializationComplete = false
    private var wantsWindow = false

    // For example "<iTermUntitledWindowStateMachine: 0x600000c04f40
    // windowRestorationComplete=1 disableInitialWindow=0 initializationComplete=1
    // wantsWindow=0>", with each flag printed as 0 or 1 and the address formatted by %p.
    override var description: String {
        return String(format: "<%@: %p windowRestorationComplete=%@ disableInitialWindow=%@ initializationComplete=%@ wantsWindow=%@>",
                      NSStringFromClass(type(of: self)),
                      self,
                      Self.digit(windowRestorationComplete),
                      Self.digit(disableInitialWindow),
                      Self.digit(initializationComplete),
                      Self.digit(wantsWindow))
    }

    private static func digit(_ flag: Bool) -> String {
        return flag ? "1" : "0"
    }

    // Called when something wants an untitled window. While the initial window is disabled,
    // a request made before initialization or window restoration finishes is the initial
    // window and is dropped.
    @objc(maybeOpenUntitledFile)
    func maybeOpenUntitledFile() {
        DLog("untitled: maybeOpenUntitledFile \(self)\n\(Thread.callStackSymbols)")
        if disableInitialWindow && !initializationComplete {
            DLog("untitled: do nothing because this is the initial window.")
            return
        }
        if disableInitialWindow && !windowRestorationComplete {
            RLog("untitled: do nothing because window restoration is still in progress")
            return
        }
        wantsWindow = true
        openWindowIfWanted()
    }

    @objc(didRestoreSomeWindows)
    func didRestoreSomeWindows() {
        DLog("untitled: didRestoreSomeWindows \(self)")
        disableInitialUntitledWindow()
    }

    @objc(disableInitialUntitledWindow)
    func disableInitialUntitledWindow() {
        DLog("untitled: didRestoreSomeWindows \(self)")
        disableInitialWindow = true
        wantsWindow = false
    }

    @objc(didFinishRestoringWindows)
    func didFinishRestoringWindows() {
        RLog("untitled: windowRestorationDidComplete \(self)")
        windowRestorationComplete = true
        openWindowIfWanted()
    }

    @objc(didFinishInitialization)
    func didFinishInitialization() {
        RLog("untitled: didFinishInitialization \(self)")
        initializationComplete = true
        openWindowIfWanted()
    }

    // Asks the delegate for a window when both phases of launch have finished and a window is
    // wanted. The wanted flag stays set afterward, so every later request or completion event
    // asks again. A unit test host never gets a window.
    private func openWindowIfWanted() {
        DLog("untitled: openWindowIfWanted \(self)")
        if NSApplication.shared.isRunningUnitTests() {
            DLog("Nope, running unit tests")
            return
        }
        if !windowRestorationComplete || !initializationComplete {
            DLog("untitled: not ready yet \(self)")
            return
        }
        if !wantsWindow {
            DLog("untitled: doesn't want window \(self)")
            return
        }
        RLog("untitled: actually open a window \(self)")
        delegate?.untitledWindowStateMachineCreateNewWindow(self)
    }
}
