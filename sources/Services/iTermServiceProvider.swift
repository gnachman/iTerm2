//
//  iTermServiceProvider.swift
//  iTerm2
//
//  Created by liupeng on 08/12/2016.
//

import AppKit

// The application's services provider, which the application delegate
// passes to -[NSApplication setServicesProvider:]. The NSServices entries of
// Info.plist name its two methods: “New iTerm2 Tab Here” sends
// -openTab:userData:error: and “New iTerm2 Window Here” sends
// -openWindow:userData:error:. Each opens a new session in every directory
// named by a URL on the pasteboard, or for a file, in the directory that
// holds it.
@objc(iTermServiceProvider)
class iTermServiceProvider: NSObject {
    // Opens each directory as a tab of the current window. When there is no
    // current window, the first directory gets a new window and the others
    // become tabs of it.
    // SWIFT-MIGRATION-UNSAFE(system): AppKit's Services dispatch sends each NSMessage as -<message>:userData:error: with an NSError ** parameter and no result; a Swift throws method would return a BOOL instead.
    @objc(openTab:userData:error:)
    func openTab(_ pasteboard: NSPasteboard?, userData: String?, error: NSErrorPointer) {
        it_betaAssert(Thread.isMainThread,
                      "-[iTermServiceProvider openTab:userData:error:] creates windows and tabs, which needs the main thread")
        openFiles(from: pasteboard,
                  in: iTermController.sharedInstance()?.currentTerminal,
                  allowTabs: true)
    }

    // Opens each directory in a new window of its own.
    // SWIFT-MIGRATION-UNSAFE(system): AppKit's Services dispatch sends each NSMessage as -<message>:userData:error: with an NSError ** parameter and no result; a Swift throws method would return a BOOL instead.
    @objc(openWindow:userData:error:)
    func openWindow(_ pasteboard: NSPasteboard?, userData: String?, error: NSErrorPointer) {
        it_betaAssert(Thread.isMainThread,
                      "-[iTermServiceProvider openWindow:userData:error:] creates windows and tabs, which needs the main thread")
        openFiles(from: pasteboard, in: nil, allowTabs: false)
    }

    // Opens a session for each URL on the pasteboard whose path exists: in
    // the path itself for a directory, and in the directory that holds it for
    // anything else. A URL with no path, and a path that does not exist, are
    // skipped. Each session goes into the window controller the previous one
    // left behind (see openTab(allowTabs:in:directory:)).
    private func openFiles(from pasteboard: NSPasteboard?,
                           in windowController: PseudoTerminal?,
                           allowTabs: Bool) {
        let urls = pasteboard?.readObjects(forClasses: [NSURL.self], options: nil) ?? []
        let paths = urls.compactMap { ($0 as? NSURL)?.path }
        var windowController = windowController
        for path in paths {
            var isDirectory = ObjCBool(false)
            // SWIFT-MIGRATION-UNSAFE(system): FileManager reports whether a path is a directory only through this out-parameter, and URL resource values do not follow a final symbolic link, which this check must.
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
                continue
            }
            let directory = isDirectory.boolValue ? path : (path as NSString).deletingLastPathComponent
            windowController = openTab(allowTabs: allowTabs, in: windowController, directory: directory)
        }
    }

    // Opens one new tab whose session starts in `path`, in `windowController`
    // or, when that is nil, in a new window. Returns the window controller
    // the next directory should use: with allowTabs, the new window made
    // here when there was none before, so that later directories join it as
    // tabs; otherwise `windowController` unchanged. The launcher calls the
    // makeSession closure before it returns, so the result is already set
    // when this method returns it.
    private func openTab(allowTabs: Bool,
                         in windowController: PseudoTerminal?,
                         directory path: String) -> PseudoTerminal? {
        var pseudoTerminal = windowController
        iTermSessionLauncher.launchBookmark(nil,
                                            in: pseudoTerminal,
                                            style: .tab,
                                            withURL: nil,
                                            hotkeyWindowType: .none,
                                            makeKey: true,
                                            canActivate: true,
                                            respectTabbingMode: false,
                                            index: nil,
                                            command: nil,
                                            makeSession: { profile, term, makeSessionCompletion in
            var profile = profile
            profile[KEY_CUSTOM_DIRECTORY] = "Yes"
            // This setting is an interpolated string, but the path must be taken literally.
            profile[KEY_WORKING_DIRECTORY] = iTermExpressionParser.directory(forLiteralPath: path)
            if allowTabs && windowController == nil {
                pseudoTerminal = term
            }
            term.asyncCreateTab(withProfile: profile,
                                withCommand: nil,
                                environment: nil,
                                tabIndex: nil,
                                didMakeSession: makeSessionCompletion,
                                completion: nil)
        },
                                            didMakeSession: nil,
                                            completion: nil)
        return pseudoTerminal
    }
}
