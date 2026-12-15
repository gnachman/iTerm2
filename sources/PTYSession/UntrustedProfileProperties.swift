//
//  UntrustedProfileProperties.swift
//  iTerm2SharedARC
//
//  Makes values for profile settings safe when they came from a control sequence. The user agreed
//  to change the settings but was not told that a value calls functions or runs commands.
//

import Foundation

@objc(iTermUntrustedProfileProperties)
class UntrustedProfileProperties: NSObject {
    // Settings whose values are interpolated strings. Settings that exist to run something are
    // absent because letting an app set them already lets it run whatever it likes: commands,
    // initial text, triggers, the keyboard map, Smart Selection actions, and Semantic History.
    private static let interpolatedStringKeys: Set<String> = [
        KEY_NAME,
        KEY_BADGE_FORMAT,
        KEY_SUBTITLE,
        KEY_CUSTOM_WINDOW_TITLE,
        KEY_CUSTOM_TAB_TITLE,
        KEY_BACKGROUND_IMAGE_LOCATION,
        KEY_LOGDIR,
        KEY_LOG_FILENAME_FORMAT
    ]

    // Interpolated strings that can also have tmux formats, which can run commands.
    private static let directoryKeys: Set<String> = [
        KEY_WORKING_DIRECTORY,
        KEY_AWDS_WIN_DIRECTORY,
        KEY_AWDS_TAB_DIRECTORY,
        KEY_AWDS_PANE_DIRECTORY
    ]

    // Status bar components that exist to call a function or run something. A script-provided
    // component calls a function as soon as it loads, and its configuration (not the script) says
    // which function that is. A custom action is a button that can call a function or run a command,
    // and its title need not say so.
    private static let forbiddenComponentClasses: [AnyClass] = [
        "iTermStatusBarActionComponent",
        "iTermStatusBarFunctionCallComponent",
        "iTermStatusBarRPCProvidedTextComponent",
        "iTermStatusBarRPCProvidedAttributedTextComponent"
    ].map { name in
        guard let theClass = NSClassFromString(name) else {
            it_fatalError("No class named \(name)")
        }
        return theClass
    }

    // Settings that control sequences can't change. The substituted name can call functions, and only
    // iTerm2 should set it. Variable bindings are expressions evaluated with side effects allowed, so
    // they can call functions, and the marker that prevents it works only in interpolated strings.
    private static let forbiddenKeys: Set<String> = [
        SubstitutedProfileName.profileKey,
        KEY_BINDINGS
    ]

    private enum StatusBarKey {
        static let componentClass = "class"
        static let configuration = "configuration"
        static let knobs = "knobs"
        static let expression = "expression"
    }

    @objc(safePropertiesFromProperties:)
    static func safeProperties(from properties: [String: Any]) -> [String: Any] {
        var result = [String: Any]()
        for (key, value) in properties {
            if forbiddenKeys.contains(key) {
                DLog("Ignore \(key)")
                continue
            }
            result[key] = safeValue(value, forKey: key)
        }
        return result
    }

    private static func safeValue(_ value: Any, forKey key: String) -> Any {
        if let string = value as? String {
            if interpolatedStringKeys.contains(key) {
                let safeString: String = iTermExpressionParser.interpolatedString(byDisablingFunctionCalls: string)
                return safeString
            }
            if directoryKeys.contains(key) {
                let safeString: String = iTermExpressionParser.untrustedDirectory(string)
                return safeString
            }
            return value
        }
        switch key {
        case KEY_STATUS_BAR_LAYOUT:
            return safeStatusBarLayout(value as? [String: Any] ?? [:])
        case KEY_TAB_CONTENT_LINES:
            return (value as? [String: Any] ?? [:]).compactMapValues { fields in
                (fields as? [String: Any]).map {
                    disablingFunctionCalls(in: $0, key: TabContentResolver.Key.text)
                }
            }
        default:
            return value
        }
    }

    private static func disablingFunctionCalls(in dictionary: [String: Any],
                                               key: String) -> [String: Any] {
        guard let string = dictionary[key] as? String else {
            return dictionary
        }
        var result = dictionary
        result[key] = iTermExpressionParser.interpolatedString(byDisablingFunctionCalls: string)
        return result
    }

    private static func safeStatusBarLayout(_ layout: [String: Any]) -> [String: Any] {
        var result = layout
        let components = layout[iTermStatusBarLayoutKeyComponents] as? [Any] ?? []
        result[iTermStatusBarLayoutKeyComponents] = components.compactMap {
            ($0 as? [String: Any]).flatMap(safeStatusBarComponent)
        }
        return result
    }

    // Returns nil if the component should be removed.
    private static func safeStatusBarComponent(_ component: [String: Any]) -> [String: Any]? {
        guard let componentClass = StatusBarComponentClass.named(component[StatusBarKey.componentClass]),
              !forbiddenComponentClasses.contains(where: { componentClass.isSubclass(of: $0) }) else {
            DLog("Remove status bar component \(component)")
            return nil
        }
        guard var configuration = component[StatusBarKey.configuration] as? [String: Any] else {
            DLog("Remove malformed status bar component \(component)")
            return nil
        }
        let knobs = configuration[StatusBarKey.knobs] as? [String: Any] ?? [:]
        configuration[StatusBarKey.knobs] = disablingFunctionCalls(in: knobs, key: StatusBarKey.expression)
        var result = component
        result[StatusBarKey.configuration] = configuration
        return result
    }
}
