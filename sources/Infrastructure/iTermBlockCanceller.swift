//
//  iTermBlockCanceller.swift
//  iTerm2
//
//  Created by George Nachman on 2/24/22.
//

import Foundation

/// An iTermCancelable that runs a block the first time it is cancelled.
@objc(iTermBlockCanceller)
class iTermBlockCanceller: NSObject, iTermCancelable {
    private var storedBlock: (() -> Void)?

    /// The block that cancellation will run, or nil once cancellation has happened or when the
    /// canceller was made without one.
    @objc var block: (() -> Void)? {
        storedBlock
    }

    /// Passing nil makes a canceller whose cancellation does nothing.
    @objc(initWithBlock:)
    init(block: (() -> Void)?) {
        storedBlock = block
        super.init()
    }

    /// Makes a canceller with no block, whose cancellation does nothing.
    @objc
    override convenience init() {
        self.init(block: nil)
    }

    /// Runs the block on the first call only. The block is cleared before it runs, so a block
    /// that cancels this canceller again does not run a second time, and the canceller no longer
    /// keeps the block or what it captured alive afterward.
    @objc
    func cancelOperation() {
        let block = storedBlock
        storedBlock = nil
        block?()
    }
}
