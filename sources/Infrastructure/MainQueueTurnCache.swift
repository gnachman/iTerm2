//
//  MainQueueTurnCache.swift
//  iTerm2
//

import Foundation

/// Remembers a value until the current turn of the main queue ends, so work that asks for it many
/// times in one turn computes it once. Use it for values that can't usefully change within a turn,
/// such as a snapshot from the window server.
final class MainQueueTurnCache<Value> {
    /// Nil when nothing is kept. (When Value is itself optional, a kept nil is .some(nil).)
    private var cached: Value?
    /// Runs the block once the current turn has ended.
    private let afterThisTurn: (@escaping () -> Void) -> Void

    /// Tests pass their own `afterThisTurn` to end a turn when they choose.
    init(afterThisTurn: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.afterThisTurn = afterThisTurn
    }

    /// The value computed earlier in this turn, or else `compute()`'s result, which is then kept
    /// until the turn ends.
    func value(_ compute: () -> Value) -> Value {
        it_assert(Thread.isMainThread, "MainQueueTurnCache is for the main queue only")
        if let cached {
            return cached
        }
        let value = compute()
        cached = value
        afterThisTurn { [weak self] in
            self?.cached = nil
        }
        return value
    }
}
