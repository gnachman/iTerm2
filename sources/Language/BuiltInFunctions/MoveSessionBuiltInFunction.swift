//
//  MoveSessionBuiltInFunction.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/9/23.
//

import Foundation

class MoveSessionBuiltInFunction: iTermBuiltInFunction {
    @objc static func registerBuiltInFunction() {
        registerMoveSession()
        registerMoveSessionBeside()
    }

    private static func invalidArgumentError() -> NSError {
        return NSError(domain: "com.iterm2.move-session",
                       code: 1,
                       userInfo: [NSLocalizedDescriptionKey: String(localized: "MoveSession.InvalidArgument", defaultValue: "Invalid argument", comment: "Error when a move_session argument is missing or the wrong type")])
    }

    // Deprecated in favor of move_session_beside. For horizontal splits,
    // before: true has always put the moved session below the destination,
    // the opposite of what is documented. Existing scripts may depend on
    // that, so its behavior is frozen.
    private static func registerMoveSession() {
        let f = iTermBuiltInFunction(name: "move_session",
                                        arguments: ["session": NSString.self,
                                                    "destination": NSString.self,
                                                    "vertical": NSNumber.self,
                                                    "before": NSNumber.self],
                                        optionalArguments: Set(),
                                        defaultValues: [:],
                                     context: .session,
                                     sideEffectsPlaceholder: "[move_session]") { parameters, completion in
            guard let session = parameters["session"] as? String,
                  let destination = parameters["destination"] as? String,
                  let vertical = parameters["vertical"] as? Bool,
                  let before = parameters["before"] as? Bool else {
                completion(nil, invalidArgumentError())
                return
            }
            let half: SplitSessionHalf = switch (vertical, before) {
            case (false, false): .northHalf
            case (false, true): .southHalf
            case (true, false): .eastHalf
            case (true, true): .westHalf
            }
            do {
                try moveSession(session: session, destination: destination, half: half)
                completion(nil, nil)
            } catch {
                completion(nil, error)
            }
        }
        iTermBuiltInFunctions.sharedInstance().register(f, namespace: "iterm2")
    }

    private static func registerMoveSessionBeside() {
        let f = iTermBuiltInFunction(name: "move_session_beside",
                                        arguments: ["session": NSString.self,
                                                    "destination": NSString.self,
                                                    "side": NSString.self],
                                        optionalArguments: Set(),
                                        defaultValues: [:],
                                     context: .session,
                                     sideEffectsPlaceholder: "[move_session_beside]") { parameters, completion in
            guard let session = parameters["session"] as? String,
                  let destination = parameters["destination"] as? String,
                  let side = parameters["side"] as? String else {
                completion(nil, invalidArgumentError())
                return
            }
            let half: SplitSessionHalf
            switch side {
            case "left": half = .westHalf
            case "right": half = .eastHalf
            case "above": half = .northHalf
            case "below": half = .southHalf
            default:
                completion(nil, NSError(domain: "com.iterm2.move-session",
                                        code: 8,
                                        userInfo: [NSLocalizedDescriptionKey: String(localized: "MoveSession.InvalidSide", defaultValue: "The side must be left, right, above, or below", comment: "Error when the side argument of move_session_beside is not one of the allowed values. Do not translate left, right, above, or below; they are literal argument values.")]))
                return
            }
            do {
                try moveSession(session: session, destination: destination, half: half)
                completion(nil, nil)
            } catch {
                completion(nil, error)
            }
        }
        iTermBuiltInFunctions.sharedInstance().register(f, namespace: "iterm2")
    }

    private static func moveSession(session sourceID: String, destination destinationID: String, half: SplitSessionHalf) throws {
        guard let source = iTermController.sharedInstance().session(withGUID: sourceID),
              let destination = iTermController.sharedInstance().session(withGUID: destinationID) else {
            throw NSError(domain: "com.iterm2.move-session",
                          code: 2,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "MoveSession.InvalidSessionID", defaultValue: "Invalid session ID", comment: "Error when a session ID does not identify a session")])
        }
        if !source.is(compatibleWith: destination) {
            throw NSError(domain: "com.iterm2.move-session",
                          code: 3,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "MoveSession.Incompatible", defaultValue: "Sessions are not compatible", comment: "Error when source and destination sessions can't be combined")])
        }
        guard let sourceTab = source.delegate as? PTYTab, let destinationTab = destination.delegate as? PTYTab else {
            throw NSError(domain: "com.iterm2.move-session",
                          code: 5,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "MoveSession.NoTab", defaultValue: "Session has no tab", comment: "Error when a session is not in a tab")])
        }
        if sourceTab.lockedSession == source || destinationTab.lockedSession == destination {
            throw NSError(domain: "com.iterm2.move-session",
                          code: 6,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "MoveSession.Locked", defaultValue: "Can't move locked session", comment: "Error when trying to move a locked session")])
        }
        if destinationTab.sessionIsFloating(destination) {
            // Moving a float is allowed (it docks), but a float cannot be split.
            throw NSError(domain: "com.iterm2.move-session",
                          code: 7,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "MoveSession.DestinationIsFloating", defaultValue: "Can’t move a session into a floating pane", comment: "Error when the destination of a move_session call is a floating pane, which cannot be split")])
        }
        if destinationTab.hasMaximizedPane() {
            destinationTab.unmaximize()
        }
        if sourceTab.hasMaximizedPane() {
            sourceTab.unmaximize()
        }
        MovePaneController.sharedInstance().movePane(source)
        MovePaneController.sharedInstance().didSelectDestinationSession(destination, half: half)
    }
}
