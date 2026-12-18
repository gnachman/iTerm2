//
//  iTermSSHHelpers.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/14/24.
//

import Foundation

@objc(iTermSSHHelpers)
class iTermSSHHelpers: NSObject {
    /// The ssh config files iTerm2 consults, in precedence order: iTerm2's own ssh_config,
    /// ~/.ssh/config, then the system files.
    @objc
    class func defaultConfigFiles() -> [SSHConfigFile] {
        var files = [SSHConfigFile]()
        // Swift's String has no appendingPathComponent or expandingTildeInPath, so both paths
        // below are built with NSString's methods.
        //
        // The application support directory is nil when it could not be found or created. Then
        // iTerm2's own ssh_config is left out and only the other three files are read.
        if let appSupport = FileManager.default.applicationSupportDirectory() {
            files.append(SSHConfigFile(path: (appSupport as NSString).appendingPathComponent("ssh_config"),
                                       isUserConfig: true))
        }
        files.append(SSHConfigFile(path: ("~/.ssh/config" as NSString).expandingTildeInPath,
                                   isUserConfig: true))
        files.append(SSHConfigFile(path: "/etc/ssh/ssh_config", isUserConfig: false))
        files.append(SSHConfigFile(path: "/etc/ssh_config", isUserConfig: false))
        return files
    }

    /// Resolves settings from defaultConfigFiles. Each lookup rereads the files, so edits take
    /// effect immediately.
    @objc
    class func resolver() -> SSHConfigResolver {
        return resolver(forFiles: defaultConfigFiles())
    }

    /// Resolves settings from `files`, logging problems in them with DLog.
    @objc(resolverForFiles:)
    class func resolver(forFiles files: [SSHConfigFile]) -> SSHConfigResolver {
        let resolver = SSHConfigResolver(files: files)
        resolver.logHandler = { message in
            DLog("ssh config: \(message)")
        }
        return resolver
    }
}
