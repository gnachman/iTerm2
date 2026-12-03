//
//  TitleComponentsMenu.swift
//  iTerm2
//
//  The session title's components menu, shared by the classic Profiles › General tab and the
//  new Edit Session window's General page: how choosing a component changes the others, and the
//  sample title the menu's button shows.
//

import AppKit

@objc(iTermTitleComponentsMenu)
final class TitleComponentsMenu: NSObject {
    /// The components the menu treats as radio buttons: choosing one turns the others off.
    /// iTermTitleComponentsNameGroup in Objective-C (a macro, so not visible here).
    static let nameGroup: iTermTitleComponents = [.sessionName, .profileName, .profileAndSessionName, .AI]

    /// For a test that it's the same as iTermTitleComponentsNameGroup.
    @objc static var nameGroupRawValue: UInt { nameGroup.rawValue }

    /// The components chosen after the user chooses the item for `tag` when `original` were.
    @objc(componentsAfterChoosingTag:original:)
    static func components(afterChoosing tag: UInt, original: UInt) -> UInt {
        let custom = iTermTitleComponents.custom.rawValue
        var result: UInt
        if tag == custom && original != custom {
            result = custom
        } else {
            result = original & ~custom
            result ^= tag
        }

        // Only one of job or command line.
        let job = iTermTitleComponents.job.rawValue
        let commandLine = iTermTitleComponents.commandLine.rawValue
        if result & job != 0 && result & commandLine != 0 {
            result ^= (tag == commandLine) ? job : commandLine
        }

        // AI is a name-slot winner in titleForSessionName (it out-ranks the other name
        // components), and its item is among the name items, so it's in the name group:
        // choosing it turns the other name components off and vice versa.
        let nameMask = nameGroup.rawValue
        if tag & nameMask != 0 {
            // Turn the other name components off and toggle the one chosen.
            let toggledNameBits = (original & nameMask) ^ tag
            result = (result & ~nameMask) | (tag & toggledNameBits)
        }
        return result
    }

    /// The components to use once the user names the session: unless a custom title function is
    /// in use, the session's name is among them.
    @objc(componentsShowingSessionName:)
    static func componentsShowingSessionName(_ components: UInt) -> UInt {
        let custom = iTermTitleComponents.custom.rawValue
        if components == custom {
            return components
        }
        // The AI title occupies the name slot, so don't add SessionName, which would render
        // AI | SessionName and break the name-group mutual exclusion the popup toggle maintains.
        // But a session name typed here is a deliberate choice that must out-rank both the AI
        // title and the program's OSC icon name that stands in for it, so turn on
        // TemporarySessionName, as a manual rename or Set Title trigger does.
        if components & iTermTitleComponents.AI.rawValue != 0 {
            return components | iTermTitleComponents.temporarySessionName.rawValue
        }
        // The name group EXCEPT ProfileName, which is not yet in the session-name slot and is
        // handled by the promotion branch below.
        let profileName = iTermTitleComponents.profileName.rawValue
        if components & (nameGroup.rawValue & ~profileName) != 0 {
            return components
        }
        if components & profileName != 0 {
            return (components & ~profileName) | iTermTitleComponents.profileAndSessionName.rawValue
        }
        return components | iTermTitleComponents.sessionName.rawValue
    }

    /// Whether the menu offers the AI-generated name. Normally only with the off-by-default
    /// advanced setting on, so the feature stays invisible in a public build. But if the profile
    /// already has it (the user turned the setting on, chose AI, then turned it back off), keep
    /// offering it so it can be turned off. Otherwise it's stuck on, the button reads “AI” for an
    /// item that isn't there, and an AI-only profile's tab title is a single blank space.
    @objc(shouldOfferAIComponentWithSettingEnabled:components:)
    static func shouldOfferAIComponent(settingEnabled: Bool, components: UInt) -> Bool {
        settingEnabled || components & iTermTitleComponents.AI.rawValue != 0
    }

    /// The menu button's title: a sample title made of the chosen components.
    @objc(previewTitleForComponents:)
    static func previewTitle(components: UInt) -> String {
        iTermSessionTitleBuiltInFunction.title(
            forSessionName: String(localized: "ProfilesGeneral.TitlePreviewName", defaultValue: "Name", comment: "Sample session name shown in the title-format preview"),
            profileName: String(localized: "ProfilesGeneral.TitlePreviewProfile", defaultValue: "Profile", comment: "Sample profile name shown in the title-format preview"),
            job: String(localized: "ProfilesGeneral.TitlePreviewJob", defaultValue: "Job", comment: "Sample job name shown in the title-format preview"),
            commandLine: String(localized: "ProfilesGeneral.TitlePreviewCommandLine", defaultValue: "Job+Args", comment: "Sample command line shown in the title-format preview"),
            // Localization unneeded
            pwd: "PWD",
            // Localization unneeded
            tty: "TTY",
            user: String(localized: "ProfilesGeneral.TitlePreviewUser", defaultValue: "User", comment: "Sample user name shown in the title-format preview"),
            host: String(localized: "ProfilesGeneral.TitlePreviewHost", defaultValue: "Host", comment: "Sample host name shown in the title-format preview"),
            aiTitle: String(localized: "ProfilesGeneral.TitlePreviewAI", defaultValue: "AI", comment: "Sample AI-generated name shown in the title-format preview; an abbreviation for artificial intelligence"),
            homeDirectory: nil,
            tmuxPane: nil,
            iconName: String(localized: "ProfilesGeneral.TitlePreviewIconName", defaultValue: "“Shell”", comment: "Sample icon name shown in the title-format preview"),
            windowName: "",
            tmuxWindowName: nil,
            tmuxWindowTitle: nil,
            rows: 80,
            columns: 25,
            components: iTermTitleComponents(rawValue: components),
            isWindowTitle: false)
    }
}
