//
//  NSTimer+iTerm.swift
//  iTerm2
//
//  Created by George Nachman on 8/1/17.
//

import Foundation

// The target of every timer that the factory methods below make. A timer retains its target,
// so the proxy stands between the timer and the caller's object: it holds that object weakly
// and forwards each firing to it, or runs the block of a block-based timer.
//
// A proxy is configured by the factory method that makes it, before its timer can fire, and is
// then only read, by the timer, on the run loop of the thread that scheduled it.
@objc(iTermTimerProxy)
fileprivate final class iTermTimerProxy: NSObject {
    @objc weak var target: AnyObject?
    // Nil for the proxy of a block-based timer, which calls no selector.
    @objc var selector: Selector?
    @objc weak var timer: Timer?
    // The block of a block-based timer. The timer's userInfo holds the same block.
    var block: (@convention(block) (Timer) -> Void)?

    @objc var timerInfo: String {
        guard let timer else {
            return "nil"
        }
        // An NSTimer is a CFRunLoopTimer whose interval is zero exactly when it does not
        // repeat. The intervals are printed as NSNumbers, which show 10 where a Swift
        // Double shows 10.0.
        let interval = timer.timeInterval
        return "<\(NSStringFromClass(type(of: timer))): \(timer.it_addressString) " +
            "interval=\(NSNumber(value: interval)) repeats=\(interval != 0 ? "yes" : "no") " +
            "nextFireDate=\(NSNumber(value: timer.fireDate.timeIntervalSinceNow)) seconds from now " +
            "valid=\(timer.isValid ? "yes" : "no")>"
    }

    override var description: String {
        let targetDescription = target.map { "\($0)" } ?? "(null)"
        let selectorName = selector.map { NSStringFromSelector($0) } ?? "(null)"
        return "<\(NSStringFromClass(type(of: self))): \(it_addressString) " +
            "target=\(targetDescription) selector=\(selectorName) timer=\(timerInfo)>"
    }

    // The timer's action for a timer made with a target and a selector. Every selector given
    // to the factory methods takes the timer or nothing and returns nothing; a selector that
    // takes no argument ignores the timer passed to it.
    @objc(timerDidFire:)
    func timerDidFire(_ timer: Timer) {
        guard let target else {
            RLog("Automatically invalidate timer for selector \(selector.map { NSStringFromSelector($0) } ?? "(null)")")
            timer.invalidate()
            return
        }
        // Every target is an Objective-C object, which answers performSelector:withObject:.
        _ = target.perform?(selector, with: timer)
    }

    // The timer's action for a block-based timer.
    @objc(performBlock:)
    func performBlock(_ timer: Timer) {
        block?(timer)
    }
}

@objc extension Timer {
    // Careful, this one isn't scheduled. You have to add it to the runloop yourself.
    @objc(it_weakTimerWithTimeInterval:target:selector:userInfo:repeats:)
    @discardableResult
    static func it_weakTimer(withTimeInterval interval: TimeInterval,
                             target: AnyObject?,
                             selector: Selector,
                             userInfo: Any?,
                             repeats: Bool) -> Timer {
        let proxy = iTermTimerProxy()
        proxy.target = target
        proxy.selector = selector
        let timer = Timer(timeInterval: interval,
                          target: proxy,
                          selector: #selector(iTermTimerProxy.timerDidFire(_:)),
                          userInfo: userInfo,
                          repeats: repeats)
        proxy.timer = timer
        return timer
    }

    // Like the similarly named NSTimer method but does not retain aTarget.
    @objc(it_scheduledWeakTimerWithTimeInterval:target:selector:userInfo:repeats:)
    @discardableResult
    static func it_scheduledWeakTimer(withTimeInterval ti: TimeInterval,
                                      target aTarget: AnyObject?,
                                      selector aSelector: Selector,
                                      userInfo: Any?,
                                      repeats yesOrNo: Bool) -> Timer {
        let proxy = iTermTimerProxy()
        proxy.target = aTarget
        proxy.selector = aSelector
        let timer = Timer.scheduledTimer(timeInterval: ti,
                                         target: proxy,
                                         selector: #selector(iTermTimerProxy.timerDidFire(_:)),
                                         userInfo: userInfo,
                                         repeats: yesOrNo)
        proxy.timer = timer
        return timer
    }

    // Like Timer.scheduledTimer(withTimeInterval:repeats:block:), but the proxy's timerInfo and
    // description describe the timer in debug logs.
    @objc(it_scheduledTimerWithTimeInterval:repeats:block:)
    @discardableResult
    static func it_scheduledTimer(withTimeInterval timeInterval: TimeInterval,
                                  repeats: Bool,
                                  block: (@convention(block) (Timer) -> Void)?) -> Timer {
        let proxy = iTermTimerProxy()
        proxy.block = block
        // Swift copies a block parameter to the heap when the method keeps it, so the timer's
        // userInfo holds a heap block that callers can read.
        let timer = Timer.scheduledTimer(timeInterval: timeInterval,
                                         target: proxy,
                                         selector: #selector(iTermTimerProxy.performBlock(_:)),
                                         userInfo: block,
                                         repeats: repeats)
        proxy.timer = timer
        return timer
    }
}
