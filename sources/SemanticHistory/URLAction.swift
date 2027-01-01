//
//  URLAction.swift
//  iTerm
//
//  Created by George Nachman on 12/14/13.
//
//

import Foundation

// What a Command-click on terminal text, or the pointer hovering over it,
// resolves to: a URL to open, an existing file (with its line and column), an
// image, a file to download with scp, a smart selection action, or a
// command's info. The URL action factory makes one with the class methods
// below and fills in the ranges and the other properties that apply to its
// kind, all on the main thread; the URL action helper and the text view then
// read it.
@objc(URLAction)
class URLAction: NSObject {
    // Always set.
    @objc var actionType: URLActionType = .openURL

    // Always set. Generally, the text that was used to select the action (for
    // example, the selection). For an image, the filename; see `identifier`
    // for the image itself.
    @objc private(set) var string: String?

    // Extra information. For an image, the image info. For a file to copy
    // with scp, the SCPPath.
    @objc private(set) var identifier: AnyObject?

    // Always set. The range of `string`, in logical and in visual coordinates.
    @objc var logicalRange = VT100GridWindowedRange()
    @objc var visualRange = VT100GridWindowedRange()

    // For an existing file, the full path to the file.
    @objc var fullPath: String?

    // The filename before nearby punctuation was removed. It might start with
    // a/ or b/ (as in a diff), so it is kept.
    @objc var rawFilename: String?
    @objc var lineNumber: String?
    @objc var columnNumber: String?

    // For an existing file, the working directory it was found relative to.
    @objc var workingDirectory: String?

    // For a smart selection action, the rule that matched.
    @objc private(set) var rule: [AnyHashable: Any]?

    // For a smart selection action, generally a parameter for the action.
    // The action receives this URLAction as its sender and reads this
    // property by sending -representedObject to it.
    @objc var representedObject: AnyObject?

    // For a smart selection action, the selector to invoke. This URLAction is
    // passed as its argument.
    @objc var selector: Selector?

    @objc var hover = false
    @objc var mark: VT100ScreenMarkReading?
    @objc var coord = VT100GridCoord()

    // Whether the URL came from an OSC 8 hyperlink.
    @objc var osc8 = false

    // Where an OSC 8 hyperlink asks to be opened.
    @objc var target: String?

    // The class methods below create their result with Self(), an instance
    // of the class they are sent to. That requires an initializer that every
    // subclass has, so init() is required.
    @objc required override init() {
        super.init()
    }

    @objc private class func urlAction() -> Self {
        return Self()
    }

    @objc(urlActionToSecureCopyFile:)
    class func urlActionToSecureCopyFile(_ scpPath: SCPPath?) -> Self {
        let action = urlAction()
        action.string = scpPath?.stringValue()
        action.actionType = .secureCopyFile
        action.identifier = scpPath
        return action
    }

    @objc(urlActionToOpenURL:)
    class func urlActionToOpenURL(_ filename: String?) -> Self {
        let action = urlAction()
        action.string = filename
        action.actionType = .openURL
        action.hover = true
        return action
    }

    @objc(urlActionToPerformSmartSelectionRule:onString:)
    class func urlActionToPerformSmartSelectionRule(_ rule: [AnyHashable: Any]?,
                                                    onString content: String?) -> Self {
        let action = urlAction()
        action.string = content
        action.rule = rule
        action.actionType = .smartSelectionAction
        return action
    }

    @objc(urlActionToOpenExistingFile:)
    class func urlActionToOpenExistingFile(_ filename: String?) -> Self {
        let action = urlAction()
        action.string = filename
        action.actionType = .openExistingFile
        return action
    }

    @objc(urlActionToOpenImage:)
    class func urlActionToOpenImage(_ imageInfo: iTermImageInfoReading?) -> Self {
        let action = urlAction()
        action.string = imageInfo?.filename
        action.actionType = .openImage
        action.identifier = imageInfo
        return action
    }

    @objc(actionToShowCommandInfoForMark:coord:)
    class func actionToShowCommandInfo(forMark mark: VT100ScreenMarkReading?,
                                       coord: VT100GridCoord) -> Self {
        let action = urlAction()
        action.actionType = .showCommandInfo
        action.mark = mark
        action.coord = coord
        return action
    }

    // MARK: - NSObject

    override var description: String {
        let typeName: String
        switch actionType {
        case .openExistingFile:
            typeName = "OpenExistingFile"
        case .openURL:
            typeName = "OpenURL"
        case .smartSelectionAction:
            typeName = "SmartSelectionAction"
        case .openImage:
            typeName = "OpenImage"
        case .secureCopyFile:
            typeName = "SecureCopyFile"
        case .showCommandInfo:
            typeName = "ShowCommandInfo"
        @unknown default:
            typeName = "?"
        }
        // Bridge the rule to NSDictionary so that %@ prints it in
        // NSDictionary's format, not Swift's.
        let ruleDescription: CVarArg = rule.map { $0 as NSDictionary } ?? "(null)"
        return String(format: "<%@: %p actionType=%@ string=%@ rule=%@ logicalRange=%@ visualRange=%@ coord=%@>",
                      NSStringFromClass(type(of: self)),
                      self,
                      typeName,
                      string ?? "(null)",
                      ruleDescription,
                      VT100GridWindowedRangeDescription(logicalRange),
                      VT100GridWindowedRangeDescription(visualRange),
                      VT100GridCoordDescription(coord))
    }
}
