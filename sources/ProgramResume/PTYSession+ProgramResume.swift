//
//  PTYSession+ProgramResume.swift
//  iTerm2SharedARC
//
//  The parts of OSC 7577 (Program Resume Protocol) that belong to a session.
//

import Foundation

extension PTYSession {
    /// OSC 7577 state: this session's token and the program it can resume after a restart.
    @objc var programResumeState: ProgramResumeState {
        swiftState.programResumeState
    }

    /// Takes the record saved in a restored session's arrangement. Restoration then settles it
    /// (relaunched, reattached, failed or closed), and the one prompt waits for every such
    /// session. An archive runs no job, so it has nothing to resume and keeps no record: it would
    /// never settle.
    @objc(restoreProgramResumeRecordFromArrangementValue:isArchive:)
    func restoreProgramResumeRecord(fromArrangementValue value: Any?, isArchive: Bool) {
        guard !isArchive,
              let dictionary = value as? NSDictionary,
              let record = ProgramResumeRecord(dictionary: dictionary) else {
            return
        }
        programResumeState.record = record
        ProgramResumeOffers.shared.sessionWillRestoreRecord(self)
    }

    /// The record to save in this session's arrangement, or nil. Only saved with contents: only a
    /// restoration of this very session may resume its program.
    @objc func programResumeArrangementValue() -> NSDictionary? {
        return programResumeState.record?.dictionaryValue
    }

    /// The environment of a new job with OSC7577_TOKEN set when this session may offer it, or
    /// removed otherwise (it could have come from iTerm2's own environment, which the spec says a
    /// terminal must not pass on). Only a local job gets one: the token must never leave the Mac,
    /// so not with SSH Integration, and not for a tmux integration client. `interactiveShell` says
    /// whether the job is an interactive shell, which a resume command can be typed into.
    @objc(environmentByAddingProgramResumeTokenTo:ssh:interactiveShell:)
    func environmentByAddingProgramResumeToken(to env: [AnyHashable: Any],
                                               ssh: Bool,
                                               interactiveShell: Bool) -> [AnyHashable: Any] {
        var result = env
        programResumeState.jobIsInteractiveShell = interactiveShell
        let allowed = !ssh && !isTmuxClient && hostConductor == nil
        if let token = programResumeState.tokenForNewJob(allowed: allowed) {
            result[ProgramResumeProtocol.environmentVariable] = token
        } else {
            result.removeValue(forKey: ProgramResumeProtocol.environmentVariable)
        }
        return result
    }

    /// Attached to a job that outlived an earlier iTerm2. iTerm2 doesn't keep the job's token, so
    /// the program's reports can't be checked anymore, and its record could no longer be updated
    /// or cleared. Drop the record rather than resume a command the program may have withdrawn.
    @objc func programResumeDidAttach() {
        guard programResumeState.record != nil else {
            return
        }
        DLog("Reattached to a job whose token is gone; dropping its resume record")
        programResumeState.record = nil
        delegate?.realParentWindow()?.invalidateRestorableState()
    }

    /// An OSC 7577 report arrived. It is checked against this session's token before anything.
    @objc(handleProgramResumeReport:)
    func handleProgramResumeReport(_ body: String) {
        let save = { [weak self] in
            self?.delegate?.realParentWindow()?.invalidateRestorableState()
        }
        if programResumeState.handle(body: body, rootPID: shell.pid, directoryDidChange: { save() }) {
            save()
        }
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
