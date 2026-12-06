//
//  iTermGitPoller+TreeChange.swift
//  iTerm2SharedARC
//

import Foundation

extension iTermGitPoller {
    /// Something just changed the working tree, such as an agent's tool call. Poll if the
    /// delegate agrees, and make sure the poll reads the tree rather than a result the worker
    /// cached before the change. The worker answers from a cache entry up to a second old, which
    /// back-to-back edits easily beat. A poll already in flight needs nothing here: a bump during
    /// one polls again when it finishes, and invalidates the cache before doing so.
    @objc func bumpAfterTreeChange() {
        if !hasPollInFlight && !currentDirectory.isEmpty {
            let worker: iTermGitPollWorkerProtocol = self.worker ?? iTermGitPollWorker.sharedInstance()
            worker.invalidateCache(forPath: currentDirectory)
        }
        bump()
    }
}
