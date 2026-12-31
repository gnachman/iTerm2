//
//  iTermGlobalSearchResult.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/22/20.
//

import AppKit

// A row in the Find Globally window other than the name of a session.
@objc(iTermGlobalSearchResultProtocol)
protocol iTermGlobalSearchResultProtocol: NSObjectProtocol {
    // Conforming classes hold the session weakly and copy the snippet, which a Swift protocol
    // cannot express. The session is nil once it has closed, although its results stay in the
    // window.
    var session: PTYSession? { get set }
    var snippet: NSAttributedString? { get set }

    // Selects the result in its session and scrolls to it. `state` remembers which sessions were
    // switched between the main and alternate screens so that they can be switched back.
    // `completion` is given a rectangle, in screen coordinates, that the result is in, or an empty
    // one if the result could not be shown.
    @objc(revealWithState:completion:)
    func reveal(withState state: NSMutableDictionary, completion: @escaping (NSRect) -> Void)
}

// A match in the text of a terminal session, or in a porthole.
@objc(iTermGlobalSearchResult)
class iTermGlobalSearchResult: NSObject, iTermGlobalSearchResultProtocol {
    // In the state dictionary, this key holds a mutable dictionary with an entry for each session
    // that is to be switched back. The key is the session's GUID. The value is true if the session
    // is to go back to the alternate screen and false if it is to go back to the main screen.
    private static let stateKey = "session guids with changed screens"

    @objc weak var session: PTYSession?
    @objc var result: SearchResult?
    @NSCopying @objc var snippet: NSAttributedString?
    @objc var onMainScreen = false

    // Resilient coordinates that automatically adjust for fold/unfold/resize.
    @objc var resilientStart: ResilientCoordinate?
    @objc var resilientEnd: ResilientCoordinate?

    @objc class func restoreAlternateScreens(withAnnouncement announce: Bool, state: NSMutableDictionary) {
        if let sessionGuidsWithChangedScreens = state[stateKey] as? NSMutableDictionary {
            for case let (guid as String, showedAlternateScreen as NSNumber) in sessionGuidsWithChangedScreens {
                // The session may be a workgroup peer that is no longer the selected one, so it isn't in a tab.
                guard let session = iTermController.sharedInstance()?.anySession(withGUID: guid),
                      !session.screenChosenSinceLastSwitch else {
                    // If the session has closed, or its program has since chosen the screen that
                    // is showing, there is nothing to restore.
                    continue
                }
                session.setShowAlternateScreen(showedAlternateScreen.boolValue, announce: announce)
            }
        }
        state.removeAllObjects()
    }

    @objc var isExternal: Bool {
        return result?.isExternal ?? false
    }

    @objc func highlightLines() {
        guard !isExternal, let resilientStart, resilientStart.status == .valid else {
            return
        }
        let coordRange = VT100GridCoordRange(from: resilientStart, through: resilientEnd, in: session)
        session?.textview?.highlightLines(of: coordRange)
    }

    @objc func reveal(withState state: NSMutableDictionary, completion: @escaping (NSRect) -> Void) {
        it_betaAssert(Thread.isMainThread, "Global search results are revealed on the main thread only")
        switchSessionToAlternateScreenIfNeeded(state)
        if isExternal {
            if let externalResult = result?.externalResult {
                session?.externalSearchResultsController?.select(externalSearchResult: externalResult,
                                                                 multiple: false,
                                                                 scroll: true)
            }
            completion(.zero)
        } else if let resilientStart, resilientStart.status == .valid {
            let coordRange = VT100GridCoordRange(from: resilientStart, through: resilientEnd, in: session)
            session?.textview?.selectAndScroll(to: coordRange)
            highlightLines()
            completion(session?.textview?.screenRect(around: coordRange) ?? .zero)
        } else {
            completion(.zero)
        }
    }

    private func switchSessionToAlternateScreenIfNeeded(_ state: NSMutableDictionary) {
        let shouldShowAlternateScreen = !onMainScreen
        guard let session, shouldShowAlternateScreen != session.screen.showingAlternateScreen() else {
            return
        }
        let sessionGuidsWithChangedScreens = state[Self.stateKey] as? NSMutableDictionary ?? NSMutableDictionary()
        state[Self.stateKey] = sessionGuidsWithChangedScreens
        if session.screenChosenSinceLastSwitch {
            // A program, a reset or the menu chose a screen after the session last switched
            // screens for a result, for example when a full-screen program exited while the main
            // screen was showing. The recorded screen is then out of date, because the screen
            // showing now is the one that was asked for.
            sessionGuidsWithChangedScreens.removeObject(forKey: session.guid)
        }
        let recordedScreen = sessionGuidsWithChangedScreens[session.guid] as? NSNumber
        if recordedScreen?.boolValue == shouldShowAlternateScreen {
            // Revealing this result returns the session to the screen it was showing before the
            // first result was revealed, so closing the window has nothing to undo. If the record
            // were kept and a full-screen program then exited, closing the window would wrongly
            // switch the session to the alternate screen.
            sessionGuidsWithChangedScreens.removeObject(forKey: session.guid)
        } else {
            sessionGuidsWithChangedScreens[session.guid] = session.screen.showingAlternateScreen()
        }
        session.setShowAlternateScreen(shouldShowAlternateScreen, announce: true)
    }
}

// A match inside a fold.
@objc(iTermGlobalFoldSearchResult)
class iTermGlobalFoldSearchResult: NSObject, iTermGlobalSearchResultProtocol {
    @objc weak var session: PTYSession?
    @NSCopying @objc var snippet: NSAttributedString?
    @objc var foldResult: FoldSearchResult?

    // Resilient coordinates that automatically adjust for fold/unfold/resize.
    @objc var resilientStart: ResilientCoordinate?
    @objc var resilientEnd: ResilientCoordinate?

    @objc func reveal(withState state: NSMutableDictionary, completion: @escaping (NSRect) -> Void) {
        it_betaAssert(Thread.isMainThread, "Global search results are revealed on the main thread only")
        guard let session else {
            completion(.zero)
            return
        }
        // Check if the result is still inside a fold.
        if let resilientStart, resilientStart.status == .inFold, let foldInfo = resilientStart.foldInfo {
            // Unfolding is normally asynchronous. If it succeeds, then by the time the block runs
            // resilientStart is valid and the buffer contains the unfolded content. If this result
            // is freed first, the caller's completion block is never called.
            session.textview?.unfold(mark: foldInfo.mark) { [weak self] _ in
                self?.revealAfterUnfold(completion: completion)
            }
            return
        }
        // The fold was already expanded, so the resilient coordinate should be valid.
        revealAfterUnfold(completion: completion)
    }

    private func revealAfterUnfold(completion: @escaping (NSRect) -> Void) {
        // If the fold was gone by the time the search reported this match, there are no
        // coordinates. The first cell is revealed then.
        guard resilientStart == nil || resilientStart?.status == .valid else {
            completion(.zero)
            return
        }
        let coordRange = VT100GridCoordRange(from: resilientStart, through: resilientEnd, in: session)
        let textView = session?.textview
        textView?.selectAndScroll(to: coordRange)
        textView?.highlightLines(of: coordRange)
        completion(textView?.screenRect(around: coordRange) ?? .zero)
    }
}

// A container for fold search results from a single fold. Expandable in the outline view. Conforms
// to the result protocol so it can live in the same results array as regular results.
@objc(iTermGlobalSearchFoldGroup)
class iTermGlobalSearchFoldGroup: NSObject, iTermGlobalSearchResultProtocol {
    @objc weak var session: PTYSession?
    @NSCopying @objc var snippet: NSAttributedString?
    @objc var results: [iTermGlobalFoldSearchResult] {
        return resultsStorage
    }
    private var resultsStorage = [iTermGlobalFoldSearchResult]()

    @objc init(session: PTYSession?, snippet: NSAttributedString?) {
        self.session = session
        // An assignment in an initializer does not go through the setter that @NSCopying makes.
        self.snippet = snippet?.copy() as? NSAttributedString
        super.init()
    }

    @objc func addResult(_ result: iTermGlobalFoldSearchResult) {
        resultsStorage.append(result)
    }

    // A group for the same fold with only its first `count` results. The snippet, which gives
    // the number of matches in the fold, is kept.
    func prefix(_ count: Int) -> iTermGlobalSearchFoldGroup {
        let group = iTermGlobalSearchFoldGroup(session: session, snippet: snippet)
        group.resultsStorage = Array(resultsStorage.prefix(count))
        return group
    }

    // Revealing the group reveals its first result.
    @objc func reveal(withState state: NSMutableDictionary, completion: @escaping (NSRect) -> Void) {
        if let first = resultsStorage.first {
            first.reveal(withState: state, completion: completion)
        } else {
            completion(.zero)
        }
    }
}

// A match in a web page.
@objc(iTermGlobalBrowserSearchResult)
class iTermGlobalBrowserSearchResult: NSObject, iTermGlobalSearchResultProtocol {
    @objc weak var session: PTYSession?
    @NSCopying @objc var snippet: NSAttributedString?
    @objc var findResult: iTermBrowserFindResult?

    // Does not call `completion` if there is no find result, or if the session has closed or is
    // not a browser session.
    @objc func reveal(withState state: NSMutableDictionary, completion: @escaping (NSRect) -> Void) {
        guard let findResult else {
            return
        }
        session?.revealInBrowser(findResult, completion: completion)
    }
}

private extension PTYSession {
    // True if the terminal was told to show the main or alternate screen, by a program, a reset or
    // the menu, since setShowAlternateScreen(_:announce:) last switched screens. The screen showing
    // is then the one the program asked for, and a screen recorded before that is out of date.
    var screenChosenSinceLastSwitch: Bool {
        var chosen = false
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            chosen = mutableState.screenChosenSinceSessionSwitched
        })
        return chosen
    }

    // Does nothing if this is not a browser session.
    func revealInBrowser(_ findResult: iTermBrowserFindResult, completion: @escaping (NSRect) -> Void) {
        view?.browserViewController?.reveal(findResult: findResult, completion: completion)
    }
}

private extension VT100GridCoordRange {
    // The range of cells from `start` through `end`, with rows counted from the first line the
    // session still has. A missing coordinate counts as the first cell of the session.
    init(from start: ResilientCoordinate?, through end: ResilientCoordinate?, in session: PTYSession?) {
        let overflow = session?.screen.totalScrollbackOverflow() ?? 0
        func row(_ coord: VT100GridAbsCoord) -> Int32 {
            // A coordinate that is no longer valid has the smallest x and y there are. The wrapping
            // subtraction and the truncation turn that y into a row that is not positive, so the
            // result is the first row.
            return max(0, Int32(truncatingIfNeeded: coord.y &- overflow))
        }
        let origin = VT100GridAbsCoord(x: 0, y: 0)
        let startCoord = start?.coord ?? origin
        let endCoord = end?.coord ?? origin
        self.init(start: VT100GridCoord(x: startCoord.x, y: row(startCoord)),
                  // A column is at most the width of the screen, or the smallest Int32 if the
                  // coordinate is no longer valid.
                  // bounded-by-guard: such a column plus 1 cannot overflow
                  end: VT100GridCoord(x: endCoord.x + 1, y: row(endCoord)))
    }
}

private extension PTYTextView {
    func selectAndScroll(to coordRange: VT100GridCoordRange) {
        select(coordRange)
        let margin: Int32 = 3
        // bounded-by-guard: rows are on the screen or in its history, and never negative
        let location = max(0, coordRange.start.y - margin)
        // bounded-by-guard: rows are on the screen or in its history, and never negative
        let length = coordRange.end.y - coordRange.start.y + 1 + margin * 2
        scrollLineNumberRange(intoView: VT100GridRange(location: location, length: length))
    }

    // Highlights nothing if the range ends on a row before the one it starts on, as it can when the
    // end is no longer valid.
    func highlightLines(of coordRange: VT100GridCoordRange) {
        for line in stride(from: coordRange.start.y, through: coordRange.end.y, by: 1) {
            highlightMark(onLine: line, hasErrorCode: false)
        }
    }

    // The smallest rectangle, in screen coordinates, that holds the cells at both ends of the range.
    func screenRect(around coordRange: VT100GridCoordRange) -> NSRect {
        func screenRect(_ coord: VT100GridCoord) -> NSRect {
            return window?.convertToScreen(convert(frame(for: coord), to: nil)) ?? .zero
        }
        return screenRect(coordRange.start).union(screenRect(coordRange.end))
    }
}

// The last row under a session whose matches went over the limit, saying that some are not shown.
// It is not a result and can't be selected.
@objc(iTermGlobalSearchTruncationNotice)
class GlobalSearchTruncationNotice: NSObject {
    @objc let limit: Int

    @objc(initWithLimit:)
    init(limit: Int) {
        self.limit = limit
        super.init()
    }

    @objc var text: String {
        return String(localized: "GlobalSearch.ResultsTruncated",
                      defaultValue: "Only \(limit) matches are shown for this session.",
                      comment: "Last row under a session in the Find Globally window when the session has more matches than the window keeps. The number is the limit on matches per session.")
    }
}
