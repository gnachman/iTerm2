//
//  iTermStatusBarLayout+tmux.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/26/18.
//

import AppKit

// tmux status text, which these components treat as parts separated by a
// bar with a space on each side, so they can drop whole parts.
private enum TmuxStatusText {
    static let separator = " | "

    // The parts of the text. There is always at least one, which is empty
    // for empty text. NSString does the split, as the Objective-C did: it
    // still splits where a zero-width joiner follows a separator, and a
    // Swift String would not. A combining mark stops the split in both.
    static func parts(_ text: String) -> [String] {
        return (text as NSString).components(separatedBy: separator)
    }
}

/// The status bar component that shows tmux's status-left in the layout tmux
/// integration uses. When space is short it shows fewer of the status's parts,
/// dropping them from the end.
@objc(iTermStatusBarTmuxLeftComponent)
class iTermStatusBarTmuxLeftComponent: iTermStatusBarSwiftyStringComponent {
    // The whole status first, then each shorter prefix of its parts, down to
    // the first part alone.
    override var stringVariants: [String]? {
        let parts = TmuxStatusText.parts(value)
        return (1...parts.count).reversed().map {
            parts[..<$0].joined(separator: TmuxStatusText.separator)
        }
    }
}

/// The status bar component that shows tmux's status-right, right-aligned, in
/// the layout tmux integration uses. When space is short it shows fewer of the
/// status's parts, dropping them from the start.
@objc(iTermStatusBarTmuxRightComponent)
class iTermStatusBarTmuxRightComponent: iTermStatusBarSwiftyStringComponent {
    override func newTextField() -> NSTextField {
        let textField = super.newTextField()
        textField.alignment = .right
        return textField
    }

    // The whole status first, then each shorter suffix of its parts, down to
    // the last part alone.
    override var stringVariants: [String]? {
        let parts = TmuxStatusText.parts(value)
        return (0..<parts.count).map {
            parts[$0...].joined(separator: TmuxStatusText.separator)
        }
    }
}

extension iTermStatusBarLayout {
    /// The layout shown in place of a session's own status bar layout when
    /// tmux's status bar is used: tmux's status-left, a spring and tmux's
    /// status-right. It keeps the advanced configuration (colors, font, layout
    /// algorithm) of the status bar layout in the profile of the tmux window.
    @objc(tmuxLayoutWithController:scope:window:)
    class func tmuxLayout(with controller: TmuxController,
                          scope: iTermVariableScope?,
                          window: Int32) -> iTermStatusBarLayout {
        let left = iTermStatusBarTmuxLeftComponent(
            configuration: tmuxConfiguration(showing: iTermVariableKeySessionTmuxStatusLeft),
            scope: scope)
        let right = iTermStatusBarTmuxRightComponent(
            configuration: tmuxConfiguration(showing: iTermVariableKeySessionTmuxStatusRight),
            scope: scope)
        let spring = iTermStatusBarSpringComponent(configuration: [:], scope: scope)

        let profile: [AnyHashable: Any]? = controller.profile(forWindow: window)
        // A layout that is not a dictionary gives the default advanced
        // configuration, as a missing one does.
        let saved = iTermProfilePreferences.object(forKey: KEY_STATUS_BAR_LAYOUT,
                                                   inProfile: profile) as? [AnyHashable: Any] ?? [:]
        let layout = iTermStatusBarLayout(dictionary: saved, scope: scope)
        layout.components = [left, spring, right]
        return layout
    }

    /// Whether a saved status bar layout has no components, in which case tmux
    /// integration shows its own layout instead. A missing layout has none.
    @objc(shouldOverrideLayout:)
    class func shouldOverrideLayout(_ layout: [AnyHashable: Any]?) -> Bool {
        guard let components = layout?[iTermStatusBarLayoutKeyComponents] else {
            return true
        }
        switch components {
        case let array as NSArray:
            return array.count == 0
        case let dictionary as NSDictionary:
            return dictionary.count == 0
        default:
            // Any other value holds no components a layout could load.
            return true
        }
    }

    // The configuration of a component whose interpolated string shows the
    // value of one variable.
    private class func tmuxConfiguration(showing variableName: String) -> [iTermStatusBarComponentConfigurationKey: Any] {
        return [.knobValues: [iTermStatusBarSwiftyStringComponentExpressionKey: "\\(\(variableName))"]]
    }
}
