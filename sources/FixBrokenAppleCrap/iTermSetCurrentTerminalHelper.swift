//
//  iTermSetCurrentTerminalHelper.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/3/18.
//

import AppKit

@objc(iTermSetCurrentTerminalHelperDelegate)
protocol iTermSetCurrentTerminalHelperDelegate: NSObjectProtocol {
    @objc(reallySetCurrentTerminal:)
    func reallySetCurrentTerminal(_ thePseudoTerminal: PseudoTerminal?)
}

// This is a hack to work around an AppKit bug. See issue 6748.
//
// When the Dock's “Minimize windows into application icon” setting is on,
// making a miniaturized window key while it is being restored puts it into a
// broken state where it is visible but does not accept keypresses.
//
// Such a terminal is not made current at once. The helper checks again
// on each later turn of the main queue and forwards the call once the
// terminal has finished restoring, its window is no longer
// miniaturized, or the Dock setting is off. It gives up if the terminal
// or the helper has been released, or if setCurrentTerminal: has been
// called again since.
@objc(iTermSetCurrentTerminalHelper)
class iTermSetCurrentTerminalHelper: NSObject {
    @objc weak var delegate: iTermSetCurrentTerminalHelperDelegate?

    // Counts the calls to setCurrentTerminal:. A deferred call is retried only
    // while no newer call has been made.
    private var generation = 0

    // The Dock's preferences domain. It is opened once per process, the first
    // time a terminal is found restoring with a miniaturized window, and not
    // before.
    private static let appleDockUserDefaults = UserDefaults(suiteName: "com.apple.dock")

    @objc(setCurrentTerminal:)
    func setCurrentTerminal(_ thePseudoTerminal: PseudoTerminal?) {
        // The generation counter is not synchronized, and the delegate makes
        // the terminal's window key, which only the main thread may do.
        it_betaAssert(Thread.isMainThread, "-[iTermSetCurrentTerminalHelper setCurrentTerminal:] runs on the main thread only")
        generation += 1
        RLog("setCurrentTerminal:\(Self.logDescription(thePseudoTerminal)) generation<-\(generation)")
        setCurrentTerminal(thePseudoTerminal, generation: generation, isRetry: false)
    }

    // Describes a terminal for the log as %@ would, with “(null)” for nil.
    private static func logDescription(_ thePseudoTerminal: PseudoTerminal?) -> String {
        return thePseudoTerminal?.description ?? "(null)"
    }

    private func shouldDeferSetCurrentTerminal(_ thePseudoTerminal: PseudoTerminal?) -> Bool {
        // Check the terminal first so that the Dock's preferences domain is
        // opened only when it can make a difference.
        guard let thePseudoTerminal,
              thePseudoTerminal.restoringWindow,
              thePseudoTerminal.window?.isMiniaturized == true else {
            return false
        }
        return Self.appleDockUserDefaults?.bool(forKey: "minimize-to-application") ?? false
    }

    private func scheduleSetCurrentTerminalRetry(_ thePseudoTerminal: PseudoTerminal?, generation: Int) {
        RLog("Defer making terminal current generation=\(generation)")
        DispatchQueue.main.async { [weak self, weak thePseudoTerminal] in
            // The terminal is read from its weak reference once, so the retry
            // either sees it or does nothing.
            guard let thePseudoTerminal else {
                return
            }
            self?.setCurrentTerminal(thePseudoTerminal, generation: generation, isRetry: true)
        }
    }

    private func setCurrentTerminal(_ thePseudoTerminal: PseudoTerminal?, generation: Int, isRetry: Bool) {
        it_betaAssert(Thread.isMainThread, "-[iTermSetCurrentTerminalHelper setCurrentTerminal:generation:isRetry:] runs on the main thread only")
        if isRetry && generation != self.generation {
            RLog("Give up on setCurrentTerminal for generation \(generation)")
            return
        }
        if shouldDeferSetCurrentTerminal(thePseudoTerminal) {
            scheduleSetCurrentTerminalRetry(thePseudoTerminal, generation: generation)
        } else {
            delegate?.reallySetCurrentTerminal(thePseudoTerminal)
        }
    }
}
