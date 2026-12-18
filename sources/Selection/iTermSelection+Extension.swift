//
//  iTermSelection+Extension.swift
//  iTerm2
//

import Foundation

extension iTermSelection {
    // The mode -beginExtendingSelectionAt: extends in. It continues the last subselection in that
    // subselection's mode, which can differ from selectionMode: a box selection, for example, may
    // be committed as character subselections. With nothing to continue, or while live, it is
    // selectionMode.
    @objc var extensionSelectionMode: iTermSelectionMode {
        if live {
            return selectionMode
        }
        return allSubSelections.last?.selectionMode ?? selectionMode
    }
}
