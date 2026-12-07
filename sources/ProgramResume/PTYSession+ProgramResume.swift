//
//  PTYSession+ProgramResume.swift
//  iTerm2SharedARC
//
//  The parts of OSC 7577 (Program Resume Protocol) that belong to a session.
//

import Foundation

extension PTYSession {
    /// The environment of a new job with OSC7577_TOKEN set when this session may offer it, or
    /// removed otherwise (it could have come from iTerm2's own environment, which the spec says a
    /// terminal must not pass on). Only a local job gets one: the token must never leave the Mac,
    /// so not with SSH Integration, and not for a tmux integration client.
    @objc(environmentByAddingProgramResumeTokenTo:ssh:)
    func environmentByAddingProgramResumeToken(to env: [String: String], ssh: Bool) -> [String: String] {
        var result = env
        let allowed = !ssh && !isTmuxClient && hostConductor == nil
        result[ProgramResumeProtocol.environmentVariable] = programResumeState.tokenForNewJob(allowed: allowed)
        return result
    }

    /// An OSC 7577 report arrived. It is checked against this session's token before anything.
    @objc(handleProgramResumeReport:)
    func handleProgramResumeReport(_ body: String) {
        guard programResumeState.handle(body: body, rootPID: shell.pid) else {
            return
        }
        delegate?.realParentWindow()?.invalidateRestorableState()
    }

    /// The foreground job changed, so the owner of the record may have exited.
    @objc func programResumeForegroundJobDidChange() {
        // A restored record belongs to a process of the previous launch, which is gone by now.
        // Until restoration settles it (resumed, or reattached to that process), its lifetime
        // is not this launch's to judge.
        guard programResumeState.record != nil,
              !ProgramResumeOffers.shared.isUnsettled(self) else {
            return
        }
        if programResumeState.ownerMayHaveExited() {
            delegate?.realParentWindow()?.invalidateRestorableState()
        }
    }
}
