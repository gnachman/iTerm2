//
//  iTermBrowserPageStrings.swift
//  iTerm2
//
//  Localized text for the browser’s built-in pages and the controls it adds to web pages. Each property maps the {{PLACEHOLDER}}s
//  in a page’s template to text in the user’s language, ready to pass to
//  iTermBrowserTemplateLoader.
//

import Foundation

enum iTermBrowserPageStrings {
    // Text to show in HTML, either as element content or in a quoted attribute.
    private static func html(_ strings: [String: String]) -> [String: String] {
        var result = strings.mapValues { $0.escapedForHTML }
        result["LANG"] = (Bundle.main.preferredLocalizations.first ?? "en").escapedForHTML
        return result
    }

    // Text to use as an expression in JavaScript. The value includes the quotation marks.
    private static func script(_ strings: [String: String]) -> [String: String] {
        return strings.mapValues { javascriptLiteral($0) }
    }

    // A JavaScript string literal. It is safe to put in a <script> element because JSONEncoder
    // escapes slashes, so the result cannot contain a closing tag.
    static func javascriptLiteral(_ string: String) -> String {
        guard let data = try? JSONEncoder().encode(string),
              let literal = String(data: data, encoding: .utf8) else {
            DLog("Failed to encode \(string)")
            return "\"\""
        }
        return literal
    }

    static func visitCount(_ count: Int) -> String {
        return String(localized: "BrowserWelcomePage.VisitCount", defaultValue: "\(count) visits", comment: "Shown under a website; how many times the user has visited it")
    }

    static func filterStatistics(ruleCount: Int, lastUpdate: Date?) -> String {
        if ruleCount == 0 {
            return String(localized: "BrowserSettingsPage.NoFilterRules", defaultValue: "No filter rules loaded", comment: "Statistics for the ad blocker")
        }
        let formattedCount = ruleCount.formatted()
        guard let lastUpdate else {
            return String(localized: "BrowserSettingsPage.FilterRules", defaultValue: "Filter rules loaded: \(formattedCount)", comment: "Statistics for the ad blocker; %@ is a number")
        }
        let age = RelativeDateTimeFormatter().localizedString(for: lastUpdate, relativeTo: Date())
        return String(localized: "BrowserSettingsPage.FilterRulesWithAge", defaultValue: "Filter rules loaded: \(formattedCount) (last updated: \(age))", comment: "Statistics for the ad blocker; the first placeholder is a number and the second is a relative time such as “3 hours ago”")
    }

    /// For the history page.
    static var history: [String: String] {
        return html([
            "TITLE": String(localized: "BrowserHistoryPage.Title", defaultValue: "Browsing History", comment: "Title of the browser’s history page"),
            "SUBTITLE": String(localized: "BrowserHistoryPage.Subtitle", defaultValue: "View and manage your browsing history", comment: "Text under the title of the browser’s history page"),
            "CLEAR_ALL": String(localized: "BrowserHistoryPage.ClearAll", defaultValue: "Clear All History", comment: "Button"),
            "SEARCH_PLACEHOLDER": String(localized: "BrowserHistoryPage.SearchPlaceholder", defaultValue: "Search your browsing history…", comment: "Placeholder of a search field"),
            "CLEAR_SEARCH": String(localized: "BrowserHistoryPage.ClearSearch", defaultValue: "Clear search", comment: "Tooltip of a button that empties the search field"),
            "LOADING": String(localized: "BrowserHistoryPage.Loading", defaultValue: "Loading history…", comment: "Shown while the list loads"),
            "LOAD_MORE": String(localized: "BrowserHistoryPage.LoadMore", defaultValue: "Load More", comment: "Button that shows older history")
        ])
    }

    /// For the history page’s script.
    static var historyScript: [String: String] {
        return script([
            "CONFIRM_DELETE": String(localized: "BrowserHistoryPage.ConfirmDelete", defaultValue: "Delete this history entry?", comment: "Confirmation with OK and Cancel buttons"),
            "CONFIRM_CLEAR": String(localized: "BrowserHistoryPage.ConfirmClear", defaultValue: "This will delete all browsing history. This action cannot be undone. Continue?", comment: "Confirmation with OK and Cancel buttons"),
            "DELETED": String(localized: "BrowserHistoryPage.Deleted", defaultValue: "History entry deleted", comment: "Brief status message"),
            "CLEARED": String(localized: "BrowserHistoryPage.Cleared", defaultValue: "All history cleared", comment: "Brief status message"),
            "UNTITLED": String(localized: "BrowserHistoryPage.Untitled", defaultValue: "Untitled", comment: "Shown for a web page that has no title"),
            "NAVIGATE_TOOLTIP": String(localized: "BrowserHistoryPage.NavigateTooltip", defaultValue: "Click to navigate to this URL", comment: "Tooltip for a web address in a list"),
            "DELETE_TOOLTIP": String(localized: "BrowserHistoryPage.DeleteTooltip", defaultValue: "Delete this entry", comment: "Tooltip of a button that deletes one history entry"),
            "TODAY": String(localized: "BrowserHistoryPage.Today", defaultValue: "Today", comment: "Heading above history entries from today"),
            "YESTERDAY": String(localized: "BrowserHistoryPage.Yesterday", defaultValue: "Yesterday", comment: "Heading above history entries from yesterday"),
            "EMPTY_TITLE": String(localized: "BrowserHistoryPage.EmptyTitle", defaultValue: "No browsing history", comment: "Heading shown when there is no history"),
            "EMPTY_MESSAGE": String(localized: "BrowserHistoryPage.EmptyMessage", defaultValue: "Your browsing history will appear here as you visit websites.", comment: "Shown when there is no history"),
            "TITLE": String(localized: "BrowserHistoryPage.Title", defaultValue: "Browsing History", comment: "Title of the browser’s history page")
        ])
    }

    /// For the bookmarks page.
    static var bookmarks: [String: String] {
        return html([
            "TITLE": String(localized: "BrowserBookmarksPage.Title", defaultValue: "Bookmarks", comment: "Title of the browser’s bookmarks page"),
            "SUBTITLE": String(localized: "BrowserBookmarksPage.Subtitle", defaultValue: "Manage and organize your saved websites", comment: "Text under the title of the browser’s bookmarks page"),
            "CLEAR_ALL": String(localized: "BrowserBookmarksPage.ClearAll", defaultValue: "Clear All", comment: "Button that deletes all bookmarks"),
            "SEARCH_PLACEHOLDER": String(localized: "BrowserBookmarksPage.SearchPlaceholder", defaultValue: "Search bookmarks…", comment: "Placeholder of a search field"),
            "SORT_BY": String(localized: "BrowserBookmarksPage.SortBy", defaultValue: "Sort by:", comment: "Label of a menu whose choices are Date Added, Title and URL"),
            "SORT_DATE": String(localized: "BrowserBookmarksPage.SortDate", defaultValue: "Date Added", comment: "Menu item: sort bookmarks by the date they were added"),
            "SORT_TITLE": String(localized: "BrowserBookmarksPage.SortTitle", defaultValue: "Title", comment: "Menu item: sort bookmarks by the title of the web page"),
            "SORT_URL": String(localized: "BrowserBookmarksPage.SortUrl", defaultValue: "URL", comment: "Menu item: sort bookmarks by web address"),
            "FILTER_BY_TAGS": String(localized: "BrowserBookmarksPage.FilterByTags", defaultValue: "Filter by tags:", comment: "Label above a list of bookmark tags"),
            "LOADING": String(localized: "BrowserBookmarksPage.Loading", defaultValue: "Loading bookmarks…", comment: "Shown while the list loads"),
            "LOAD_MORE": String(localized: "BrowserBookmarksPage.LoadMore", defaultValue: "Load More", comment: "Button that shows more bookmarks")
        ])
    }

    /// For the bookmarks page’s script.
    static var bookmarksScript: [String: String] {
        return script([
            "CONFIRM_DELETE": String(localized: "BrowserBookmarksPage.ConfirmDelete", defaultValue: "Delete this bookmark?", comment: "Confirmation with OK and Cancel buttons"),
            "CONFIRM_CLEAR": String(localized: "BrowserBookmarksPage.ConfirmClear", defaultValue: "This will delete all bookmarks. This action cannot be undone. Continue?", comment: "Confirmation with OK and Cancel buttons"),
            "UNTITLED": String(localized: "BrowserBookmarksPage.Untitled", defaultValue: "Untitled", comment: "Shown for a web page that has no title"),
            "ADDED": String(localized: "BrowserBookmarksPage.Added", defaultValue: "Added \("{0}")", comment: "Shown next to a bookmark; %@ is a date"),
            "NAVIGATE_TOOLTIP": String(localized: "BrowserBookmarksPage.NavigateTooltip", defaultValue: "Click to navigate to this URL", comment: "Tooltip for a web address in a list"),
            "DELETE_TOOLTIP": String(localized: "BrowserBookmarksPage.DeleteTooltip", defaultValue: "Delete this bookmark", comment: "Tooltip of a button that deletes one bookmark"),
            "EMPTY_TITLE": String(localized: "BrowserBookmarksPage.EmptyTitle", defaultValue: "No bookmarks found", comment: "Heading shown when there are no bookmarks"),
            "EMPTY_MESSAGE": String(localized: "BrowserBookmarksPage.EmptyMessage", defaultValue: "Start bookmarking your favorite websites to see them here.", comment: "Shown when there are no bookmarks"),
            "DELETED": String(localized: "BrowserBookmarksPage.Deleted", defaultValue: "Bookmark deleted", comment: "Brief status message"),
            "CLEARED": String(localized: "BrowserBookmarksPage.Cleared", defaultValue: "All bookmarks cleared", comment: "Brief status message"),
            "TITLE": String(localized: "BrowserBookmarksPage.Title", defaultValue: "Bookmarks", comment: "Title of the browser’s bookmarks page")
        ])
    }

    /// For the site permissions page.
    static var permissions: [String: String] {
        return html([
            "TITLE": String(localized: "BrowserPermissionsPage.Title", defaultValue: "Site Permissions", comment: "Title of the browser’s site permissions page"),
            "SUBTITLE": String(localized: "BrowserPermissionsPage.Subtitle", defaultValue: "Manage permissions granted to websites", comment: "Text under the title of the site permissions page"),
            "CLEAR_ALL": String(localized: "BrowserPermissionsPage.ClearAll", defaultValue: "Clear All Permissions", comment: "Button"),
            "SEARCH_PLACEHOLDER": String(localized: "BrowserPermissionsPage.SearchPlaceholder", defaultValue: "Search by website or permission type…", comment: "Placeholder of a search field"),
            "CLEAR_SEARCH": String(localized: "BrowserPermissionsPage.ClearSearch", defaultValue: "Clear search", comment: "Tooltip of a button that empties the search field"),
            "FILTER_BY_TYPE": String(localized: "BrowserPermissionsPage.FilterByType", defaultValue: "Filter by type:", comment: "Label of a menu of permission types"),
            "ALL_TYPES": String(localized: "BrowserPermissionsPage.AllTypes", defaultValue: "All Types", comment: "Menu item: show every type of permission"),
            "AUDIO_PLAYBACK": String(localized: "BrowserPermissionsPage.AudioPlayback", defaultValue: "Audio Playback", comment: "Type of permission a website can have"),
            "NOTIFICATIONS": String(localized: "BrowserPermissionsPage.Notifications", defaultValue: "Notifications", comment: "Type of permission a website can have"),
            "CAMERA": String(localized: "BrowserPermissionsPage.Camera", defaultValue: "Camera", comment: "Type of permission a website can have"),
            "MICROPHONE": String(localized: "BrowserPermissionsPage.Microphone", defaultValue: "Microphone", comment: "Type of permission a website can have"),
            "CAMERA_AND_MICROPHONE": String(localized: "BrowserPermissionsPage.CameraAndMicrophone", defaultValue: "Camera and Microphone", comment: "Type of permission a website can have"),
            "LOCATION": String(localized: "BrowserPermissionsPage.Location", defaultValue: "Location", comment: "Type of permission a website can have"),
            "FILTER_BY_STATUS": String(localized: "BrowserPermissionsPage.FilterByStatus", defaultValue: "Filter by status:", comment: "Label of a menu whose choices are All Statuses, Allowed and Blocked"),
            "ALL_STATUSES": String(localized: "BrowserPermissionsPage.AllStatuses", defaultValue: "All Statuses", comment: "Menu item: show permissions whatever their status"),
            "ALLOWED": String(localized: "BrowserPermissionsPage.Allowed", defaultValue: "Allowed", comment: "Status of a website’s permission"),
            "BLOCKED": String(localized: "BrowserPermissionsPage.Blocked", defaultValue: "Blocked", comment: "Status of a website’s permission"),
            "LOADING": String(localized: "BrowserPermissionsPage.Loading", defaultValue: "Loading permissions…", comment: "Shown while the list loads"),
            "LOAD_MORE": String(localized: "BrowserPermissionsPage.LoadMore", defaultValue: "Load More", comment: "Button that shows more permissions")
        ])
    }

    /// For the site permissions page’s script.
    static var permissionsScript: [String: String] {
        return script([
            "CONFIRM_REVOKE": String(localized: "BrowserPermissionsPage.ConfirmRevoke", defaultValue: "Revoke the “\("{0}")” permission for \("{1}")?", comment: "Confirmation with OK and Cancel buttons; the first placeholder is a type of permission such as Camera, the second is a website"),
            "CONFIRM_REVOKE_ALL": String(localized: "BrowserPermissionsPage.ConfirmRevokeAll", defaultValue: "Revoke all permissions for \("{0}")? This action cannot be undone.", comment: "Confirmation with OK and Cancel buttons; %@ is a website"),
            "CONFIRM_CLEAR": String(localized: "BrowserPermissionsPage.ConfirmClear", defaultValue: "This will revoke all permissions for all websites. This action cannot be undone. Continue?", comment: "Confirmation with OK and Cancel buttons"),
            "CLEAR_SITE_TOOLTIP": String(localized: "BrowserPermissionsPage.ClearSiteTooltip", defaultValue: "Clear all permissions for this site", comment: "Tooltip of a button"),
            "CLEAR_SITE": String(localized: "BrowserPermissionsPage.ClearSite", defaultValue: "Clear", comment: "Button that removes all permissions of one website"),
            "ALLOWED": String(localized: "BrowserPermissionsPage.Allowed", defaultValue: "Allowed", comment: "Status of a website’s permission"),
            "BLOCKED": String(localized: "BrowserPermissionsPage.Blocked", defaultValue: "Blocked", comment: "Status of a website’s permission"),
            "GRANTED": String(localized: "BrowserPermissionsPage.Granted", defaultValue: "Granted \("{0}")", comment: "Shown next to a permission; %@ is a date"),
            "REVOKE_TOOLTIP": String(localized: "BrowserPermissionsPage.RevokeTooltip", defaultValue: "Revoke this permission", comment: "Tooltip of a button"),
            "NOTIFICATIONS": String(localized: "BrowserPermissionsPage.Notifications", defaultValue: "Notifications", comment: "Type of permission a website can have"),
            "CAMERA": String(localized: "BrowserPermissionsPage.Camera", defaultValue: "Camera", comment: "Type of permission a website can have"),
            "MICROPHONE": String(localized: "BrowserPermissionsPage.Microphone", defaultValue: "Microphone", comment: "Type of permission a website can have"),
            "CAMERA_AND_MICROPHONE": String(localized: "BrowserPermissionsPage.CameraAndMicrophone", defaultValue: "Camera and Microphone", comment: "Type of permission a website can have"),
            "LOCATION": String(localized: "BrowserPermissionsPage.Location", defaultValue: "Location", comment: "Type of permission a website can have"),
            "AUDIO_PLAYBACK": String(localized: "BrowserPermissionsPage.AudioPlayback", defaultValue: "Audio Playback", comment: "Type of permission a website can have"),
            "EMPTY_TITLE": String(localized: "BrowserPermissionsPage.EmptyTitle", defaultValue: "No permissions found", comment: "Heading shown when no website has permissions"),
            "EMPTY_MESSAGE": String(localized: "BrowserPermissionsPage.EmptyMessage", defaultValue: "Website permissions will appear here when you grant them.", comment: "Shown when no website has permissions"),
            "REVOKED": String(localized: "BrowserPermissionsPage.Revoked", defaultValue: "Permission revoked", comment: "Brief status message"),
            "ALL_REVOKED": String(localized: "BrowserPermissionsPage.AllRevoked", defaultValue: "All permissions revoked for \("{0}")", comment: "Brief status message; %@ is a website"),
            "CLEARED": String(localized: "BrowserPermissionsPage.Cleared", defaultValue: "All permissions cleared", comment: "Brief status message"),
            "TITLE": String(localized: "BrowserPermissionsPage.Title", defaultValue: "Site Permissions", comment: "Title of the browser’s site permissions page")
        ])
    }

    /// For the welcome page.
    static var welcome: [String: String] {
        return html([
            "PAGE_TITLE": String(localized: "BrowserWelcomePage.PageTitle", defaultValue: "Welcome to iTerm2 Browser", comment: "Title of the page shown in new browser tabs"),
            "HEADING": String(localized: "BrowserWelcomePage.Heading", defaultValue: "Welcome Back", comment: "Heading of the page shown in new browser tabs"),
            "SUBTITLE": String(localized: "BrowserWelcomePage.Subtitle", defaultValue: "Pick up where you left off", comment: "Text under the Welcome Back heading"),
            "TOP_SITES": String(localized: "BrowserWelcomePage.TopSites", defaultValue: "Top Sites", comment: "Heading above the most visited websites"),
            "REFRESH": String(localized: "BrowserWelcomePage.Refresh", defaultValue: "Refresh", comment: "Button that updates the list of most visited websites"),
            "QUICK_ACTIONS": String(localized: "BrowserWelcomePage.QuickActions", defaultValue: "Quick Actions", comment: "Heading above links to browser pages"),
            "BOOKMARKS": String(localized: "BrowserWelcomePage.Bookmarks", defaultValue: "Bookmarks", comment: "Link to the bookmarks page"),
            "HISTORY": String(localized: "BrowserWelcomePage.History", defaultValue: "History", comment: "Link to the browsing history page"),
            "SETTINGS": String(localized: "BrowserWelcomePage.Settings", defaultValue: "Settings", comment: "Link to the browser settings page"),
            "PERMISSIONS": String(localized: "BrowserWelcomePage.Permissions", defaultValue: "Permissions", comment: "Link to the site permissions page")
        ])
    }

    /// For the welcome page’s script.
    static var welcomeScript: [String: String] {
        return script([
            "EMPTY_MESSAGE": String(localized: "BrowserWelcomePage.EmptyMessage", defaultValue: "Your most visited sites will appear here", comment: "Shown before any website has been visited"),
            "EMPTY_HINT": String(localized: "BrowserWelcomePage.EmptyHint", defaultValue: "Start browsing to build your history!", comment: "Shown before any website has been visited")
        ])
    }

    /// For the first onboarding page.
    static var onboardingIntro: [String: String] {
        return html([
            "PAGE_TITLE": String(localized: "BrowserOnboardingIntro.PageTitle", defaultValue: "Welcome to iTerm2 Browser", comment: "Title on a page that introduces the web browser built into iTerm2"),
            "HEADING": String(localized: "BrowserOnboardingIntro.Heading", defaultValue: "Meet the iTerm2 Browser", comment: "Heading on a page that introduces the web browser built into iTerm2"),
            "SUBTITLE": String(localized: "BrowserOnboardingIntro.Subtitle", defaultValue: "Terminal + Browser = Trowser", comment: "A playful blend of the words Terminal and Browser, on a page that introduces the web browser built into iTerm2"),
            "PROFILE_HEADING": String(localized: "BrowserOnboardingIntro.ProfileHeading", defaultValue: "What is a Browser Profile?", comment: "Heading on a page that introduces the web browser built into iTerm2"),
            "PROFILE_BODY": String(localized: "BrowserOnboardingIntro.ProfileBody", defaultValue: "In iTerm2, profiles define how sessions look and behave. Terminal profiles open a shell. Browser profiles are different: they open a web browser instead.", comment: "Text on a page that introduces the web browser built into iTerm2"),
            "HOW_HEADING": String(localized: "BrowserOnboardingIntro.HowHeading", defaultValue: "How It Works", comment: "Heading on a page that introduces the web browser built into iTerm2"),
            "HOW_BODY": String(localized: "BrowserOnboardingIntro.HowBody", defaultValue: "When you create a new tab or split pane using a browser profile, you get a fully-featured web browser instead of a terminal. Mix and match browser and terminal panes however you like: they’re all part of the same iTerm2 experience.", comment: "Text on a page that introduces the web browser built into iTerm2"),
            "NEXT": String(localized: "BrowserOnboardingIntro.Next", defaultValue: "Learn What’s Possible", comment: "Button that shows the next page, which lists features")
        ])
    }

    /// For the second onboarding page.
    static var onboardingFeatures: [String: String] {
        var result = html([
            "PAGE_TITLE": String(localized: "BrowserOnboardingFeatures.PageTitle", defaultValue: "iTerm2 Browser - Features", comment: "Title on a page that introduces the web browser built into iTerm2"),
            "HEADING": String(localized: "BrowserOnboardingFeatures.Heading", defaultValue: "What Can It Do?", comment: "Heading on a page that introduces the web browser built into iTerm2"),
            "SUBTITLE": String(localized: "BrowserOnboardingFeatures.Subtitle", defaultValue: "Power features and thoughtful limitations", comment: "Text under the heading “What Can It Do?”"),
            "LOVE_HEADING": String(localized: "BrowserOnboardingFeatures.LoveHeading", defaultValue: "Why You’ll Love It", comment: "Heading above a list of features"),
            "LIMITS_HEADING": String(localized: "BrowserOnboardingFeatures.LimitsHeading", defaultValue: "Know the Limits", comment: "Heading above a list of limitations"),
            "SSH_LABEL": String(localized: "BrowserOnboardingFeatures.SshLabel", defaultValue: "SSH Integration Magic:", comment: "Bold text before a sentence on a page that introduces the web browser built into iTerm2"),
            "SSH_BODY": String(localized: "BrowserOnboardingFeatures.SshBody", defaultValue: "View files on remote servers in the browser when using SSH integration.", comment: "Follows the bold text “SSH Integration Magic:” on a page that introduces the web browser built into iTerm2"),
            "SUPERPOWERS_LABEL": String(localized: "BrowserOnboardingFeatures.SuperpowersLabel", defaultValue: "iTerm2 Superpowers:", comment: "Bold text before a sentence on a page that introduces the web browser built into iTerm2"),
            "SUPERPOWERS_BODY": String(localized: "BrowserOnboardingFeatures.SuperpowersBody", defaultValue: "Hotkey windows, split panes, and custom key bindings but for the web.", comment: "Follows the bold text “iTerm2 Superpowers:” on a page that introduces the web browser built into iTerm2"),
            "ENGINEERS_LABEL": String(localized: "BrowserOnboardingFeatures.EngineersLabel", defaultValue: "Built for Engineers:", comment: "Bold text before a sentence on a page that introduces the web browser built into iTerm2"),
            "ENGINEERS_BODY": String(localized: "BrowserOnboardingFeatures.EngineersBody", defaultValue: "Copy on select, broadcast input, advanced paste, and regex search simplify workflows.", comment: "Follows the bold text “Built for Engineers:” on a page that introduces the web browser built into iTerm2"),
            "PRODUCTIVITY_LABEL": String(localized: "BrowserOnboardingFeatures.ProductivityLabel", defaultValue: "Productivity Tools:", comment: "Bold text before a sentence on a page that introduces the web browser built into iTerm2"),
            "PRODUCTIVITY_BODY": String(localized: "BrowserOnboardingFeatures.ProductivityBody", defaultValue: "Instant replay, global search, named marks, and the Composer bring iTerm2 features into the browser.", comment: "Follows the bold text “Productivity Tools:” on a page that introduces the web browser built into iTerm2"),
            "BASICS_LABEL": String(localized: "BrowserOnboardingFeatures.BasicsLabel", defaultValue: "Browser Basics:", comment: "Bold text before a sentence on a page that introduces the web browser built into iTerm2"),
            "BASICS_BODY": String(localized: "BrowserOnboardingFeatures.BasicsBody", defaultValue: "Integrates with the iTerm2 password manager, WebKit adblock lists, and iTerm2’s AI chat feature.", comment: "Follows the bold text “Browser Basics:” on a page that introduces the web browser built into iTerm2"),
            "SECONDARY_LABEL": String(localized: "BrowserOnboardingFeatures.SecondaryLabel", defaultValue: "Secondary Browser:", comment: "Bold text before a sentence on a page that introduces the web browser built into iTerm2"),
            "SECONDARY_BODY": String(localized: "BrowserOnboardingFeatures.SecondaryBody", defaultValue: "iTerm2 doesn’t expect to be your primary browser. The purpose is to complement the terminal and facilitate particular tasks that other browsers can’t.", comment: "Follows the bold text “Secondary Browser:” on a page that introduces the web browser built into iTerm2"),
            "CONSTRAINTS_LABEL": String(localized: "BrowserOnboardingFeatures.ConstraintsLabel", defaultValue: "Platform Constraints:", comment: "Bold text before a sentence on a page that introduces the web browser built into iTerm2"),
            "CONSTRAINTS_BODY": String(localized: "BrowserOnboardingFeatures.ConstraintsBody", defaultValue: "Some features like Passkeys and advanced ad blocking are unavailable due to Apple’s restrictions on web views.", comment: "Follows the bold text “Platform Constraints:” on a page that introduces the web browser built into iTerm2"),
            "BETA_LABEL": String(localized: "BrowserOnboardingFeatures.BetaLabel", defaultValue: "Beta Alert:", comment: "Bold text before a sentence on a page that introduces the web browser built into iTerm2"),
            "BETA_BODY": String(localized: "BrowserOnboardingFeatures.BetaBody", defaultValue: "This is the first release! Expect some turbulence. As always, \("{link}")file an issue\("{/link}") if something goes wrong.", comment: "Follows the bold text “Beta Alert:”; the text between the two placeholders is a link to a web page"),
            "BACK": String(localized: "BrowserOnboardingFeatures.Back", defaultValue: "Back", comment: "Button that shows the previous page"),
            "NEXT": String(localized: "BrowserOnboardingFeatures.Next", defaultValue: "Get Started", comment: "Button that shows the next page")
        ])
        result["BETA_BODY"] = result["BETA_BODY"]?
            .replacingOccurrences(of: "{link}", with: "<a href=\"https://iterm2.com/bugs\">")
            .replacingOccurrences(of: "{/link}", with: "</a>")
        return result
    }

    /// For the onboarding page that creates a profile.
    static var onboardingProfile: [String: String] {
        return html([
            "PAGE_TITLE": String(localized: "BrowserOnboardingProfile.PageTitle", defaultValue: "iTerm2 Browser - Create Profile", comment: "Title on a page that introduces the web browser built into iTerm2"),
            "HEADING": String(localized: "BrowserOnboardingProfile.Heading", defaultValue: "First Things First", comment: "Heading on a page that introduces the web browser built into iTerm2"),
            "SUBTITLE": String(localized: "BrowserOnboardingProfile.Subtitle", defaultValue: "Let’s create a browser profile to get started", comment: "Text under the heading “First Things First”"),
            "CREATE_HEADING": String(localized: "BrowserOnboardingProfile.CreateHeading", defaultValue: "Create Your Browser Profile", comment: "Heading on a page that introduces the web browser built into iTerm2"),
            "CREATE_BODY": String(localized: "BrowserOnboardingProfile.CreateBody", defaultValue: "A browser profile stores all your preferences and settings specifically for web browsing. This keeps your terminal and browser configurations separate and organized.", comment: "Text on a page that introduces the web browser built into iTerm2"),
            "CREATE_BUTTON": String(localized: "BrowserOnboardingProfile.CreateButton", defaultValue: "Create Browser Profile", comment: "Button that creates a profile"),
            "SUCCESS_LABEL": String(localized: "BrowserOnboardingProfile.SuccessLabel", defaultValue: "Success!", comment: "Bold text before “Your browser profile has been created.”"),
            "SUCCESS_BODY": String(localized: "BrowserOnboardingProfile.SuccessBody", defaultValue: "Your browser profile has been created. You can now continue to configure your browsing experience.", comment: "Follows the bold text “Success!”"),
            "NOTE_LABEL": String(localized: "BrowserOnboardingProfile.NoteLabel", defaultValue: "Note:", comment: "Bold text before a sentence on a page that introduces the web browser built into iTerm2"),
            "NOTE_BODY": String(localized: "BrowserOnboardingProfile.NoteBody", defaultValue: "You can create multiple browser profiles with different settings for different use cases. Each profile can have its own keyboard shortcuts and browser-specific configurations.", comment: "Follows the bold text “Note:”"),
            "BACK": String(localized: "BrowserOnboardingProfile.Back", defaultValue: "Back", comment: "Button that shows the previous page"),
            "NEXT": String(localized: "BrowserOnboardingProfile.Next", defaultValue: "Continue to Setup", comment: "Button that shows the next page")
        ])
    }

    /// For the script in the onboarding page that creates a profile.
    static var onboardingProfileScript: [String: String] {
        return script([
            "JS_CREATED": String(localized: "BrowserOnboardingProfile.Created", defaultValue: "✓ Profile Created", comment: "Button title after a browser profile was created"),
            "JS_EXISTS": String(localized: "BrowserOnboardingProfile.Exists", defaultValue: "✓ Profile Exists", comment: "Button title when there already is a browser profile"),
            "JS_EXISTS_MESSAGE": String(localized: "BrowserOnboardingProfile.ExistsMessage", defaultValue: "A browser profile already exists. You can continue to the next step.", comment: "Shown when there already is a browser profile")
        ])
    }

    /// For the last onboarding page.
    static var onboardingSetup: [String: String] {
        return html([
            "PAGE_TITLE": String(localized: "BrowserOnboardingSetup.PageTitle", defaultValue: "iTerm2 Browser - Setup", comment: "Title on a page that introduces the web browser built into iTerm2"),
            "HEADING": String(localized: "BrowserOnboardingSetup.Heading", defaultValue: "Let’s Get You Set Up", comment: "Heading on a page that introduces the web browser built into iTerm2"),
            "SUBTITLE": String(localized: "BrowserOnboardingSetup.Subtitle", defaultValue: "Quick configuration to get the most out of your browser", comment: "Text under the heading “Let’s Get You Set Up”"),
            "AD_BLOCKER": String(localized: "BrowserOnboardingSetup.AdBlocker", defaultValue: "Ad Blocker", comment: "Heading above a feature that can be enabled"),
            "DISABLED": String(localized: "BrowserOnboardingSetup.Disabled", defaultValue: "Disabled", comment: "Status of a feature"),
            "AD_BLOCKER_BODY": String(localized: "BrowserOnboardingSetup.AdBlockerBody", defaultValue: "Blocks ads and trackers using WebKit content blockers. Improves browsing speed and privacy without sacrificing compatibility. If enabled, a new block list will be downloaded from the internet once a day.", comment: "Describes the Ad Blocker feature"),
            "ENABLE_AD_BLOCKER": String(localized: "BrowserOnboardingSetup.EnableAdBlocker", defaultValue: "Enable Ad Blocker", comment: "Button"),
            "INSTANT_REPLAY": String(localized: "BrowserOnboardingSetup.InstantReplay", defaultValue: "Instant Replay", comment: "Heading above a feature that can be enabled"),
            "INSTANT_REPLAY_BODY": String(localized: "BrowserOnboardingSetup.InstantReplayBody", defaultValue: "Instant Replay keeps a rolling screen recording of your browser window, storing only the most recent contents. If you miss something, launch the player to review what was on the screen. Requires screen recording permission.", comment: "Describes the Instant Replay feature"),
            "ENABLE_INSTANT_REPLAY": String(localized: "BrowserOnboardingSetup.EnableInstantReplay", defaultValue: "Enable Instant Replay", comment: "Button"),
            "TIP_LABEL": String(localized: "BrowserOnboardingSetup.TipLabel", defaultValue: "Tip:", comment: "Bold text before a sentence on a page that introduces the web browser built into iTerm2"),
            "TIP_BODY": String(localized: "BrowserOnboardingSetup.TipBody", defaultValue: "To view or change browser settings, go to Settings > Profiles > Web, or click the ☰ button in the browser toolbar and then select “Settings”.", comment: "Follows the bold text “Tip:”"),
            "BACK": String(localized: "BrowserOnboardingSetup.Back", defaultValue: "Back", comment: "Button that shows the previous page"),
            "NEXT": String(localized: "BrowserOnboardingSetup.Next", defaultValue: "Start Browsing", comment: "Button that ends the introduction to the browser")
        ])
    }

    /// For the script in the last onboarding page.
    static var onboardingSetupScript: [String: String] {
        return script([
            "JS_ENABLED": String(localized: "BrowserOnboardingSetup.Enabled", defaultValue: "Enabled", comment: "Status of a feature"),
            "JS_DISABLED": String(localized: "BrowserOnboardingSetup.Disabled", defaultValue: "Disabled", comment: "Status of a feature"),
            "JS_DONE": String(localized: "BrowserOnboardingSetup.Done", defaultValue: "✓ Done", comment: "Button title after the feature was enabled")
        ])
    }

    /// For the settings page.
    static var settings: [String: String] {
        return html([
            "TITLE": String(localized: "BrowserSettingsPage.Title", defaultValue: "Browser Settings", comment: "Title of the browser settings page"),
            "PRIVACY_HEADING": String(localized: "BrowserSettingsPage.PrivacyHeading", defaultValue: "Privacy & Data", comment: "Heading on the browser settings page"),
            "DEV_NULL": String(localized: "BrowserSettingsPage.DevNull", defaultValue: "/dev/null Mode Active", comment: "Heading; a /dev/null profile saves no browsing data"),
            "DEV_NULL_DETAIL": String(localized: "BrowserSettingsPage.DevNullDetail", defaultValue: "This profile is in /dev/null mode. Cookies, history, and all other browser data are stored in RAM and will be lost when the tab is closed.", comment: "Explains /dev/null mode"),
            "COOKIES": String(localized: "BrowserSettingsPage.Cookies", defaultValue: "Clear All Cookies", comment: "Setting on the browser settings page"),
            "COOKIES_DETAIL": String(localized: "BrowserSettingsPage.CookiesDetail", defaultValue: "Remove all stored cookies from websites", comment: "Explains the setting “Clear All Cookies” on the browser settings page"),
            "COOKIES_BUTTON": String(localized: "BrowserSettingsPage.CookiesButton", defaultValue: "Clear Cookies", comment: "Button on the browser settings page"),
            "DATA": String(localized: "BrowserSettingsPage.Data", defaultValue: "Clear Website Data", comment: "Setting on the browser settings page"),
            "DATA_DETAIL": String(localized: "BrowserSettingsPage.DataDetail", defaultValue: "Remove cookies, cache, local storage, and browsing history", comment: "Explains the setting “Clear Website Data” on the browser settings page"),
            "DATA_BUTTON": String(localized: "BrowserSettingsPage.DataButton", defaultValue: "Clear All Data", comment: "Button on the browser settings page"),
            "PERMISSIONS_HEADING": String(localized: "BrowserSettingsPage.PermissionsHeading", defaultValue: "Site Permissions", comment: "Heading on the browser settings page"),
            "PERMISSIONS": String(localized: "BrowserSettingsPage.Permissions", defaultValue: "Manage Site Permissions", comment: "Setting on the browser settings page"),
            "PERMISSIONS_DETAIL": String(localized: "BrowserSettingsPage.PermissionsDetail", defaultValue: "View and revoke permissions granted to websites (camera, microphone, location, notifications)", comment: "Explains the setting “Manage Site Permissions” on the browser settings page"),
            "PERMISSIONS_BUTTON": String(localized: "BrowserSettingsPage.PermissionsButton", defaultValue: "Manage Permissions", comment: "Button on the browser settings page"),
            "PASSWORDS_HEADING": String(localized: "BrowserSettingsPage.PasswordsHeading", defaultValue: "Saved Passwords", comment: "Heading on the browser settings page"),
            "PASSWORDS": String(localized: "BrowserSettingsPage.Passwords", defaultValue: "Manage Saved Passwords", comment: "Setting on the browser settings page"),
            "PASSWORDS_DETAIL": String(localized: "BrowserSettingsPage.PasswordsDetail", defaultValue: "Open the password manager to view or remove website usernames and passwords, including those remembered for HTTP authentication", comment: "Explains the setting “Manage Saved Passwords” on the browser settings page"),
            "PASSWORDS_BUTTON": String(localized: "BrowserSettingsPage.PasswordsButton", defaultValue: "Manage Passwords", comment: "Button on the browser settings page"),
            "LINKS_HEADING": String(localized: "BrowserSettingsPage.LinksHeading", defaultValue: "Link Opening", comment: "Heading on the browser settings page"),
            "LINKS": String(localized: "BrowserSettingsPage.Links", defaultValue: "Open Links From Terminal", comment: "Setting on the browser settings page"),
            "LINKS_DETAIL": String(localized: "BrowserSettingsPage.LinksDetail", defaultValue: "Choose where links from the terminal should open", comment: "Explains the setting “Open Links From Terminal” on the browser settings page"),
            "LINKS_ASK": String(localized: "BrowserSettingsPage.LinksAsk", defaultValue: "Always Ask", comment: "Menu item: where links open"),
            "LINKS_BUILTIN": String(localized: "BrowserSettingsPage.LinksBuiltin", defaultValue: "Built-in Browser", comment: "Menu item: where links open"),
            "LINKS_DEFAULT": String(localized: "BrowserSettingsPage.LinksDefault", defaultValue: "Default Browser", comment: "Menu item: where links open"),
            "SEARCH_HEADING": String(localized: "BrowserSettingsPage.SearchHeading", defaultValue: "Search Engine", comment: "Heading on the browser settings page"),
            "SEARCH": String(localized: "BrowserSettingsPage.Search", defaultValue: "Default Search Engine", comment: "Setting on the browser settings page"),
            "SEARCH_DETAIL": String(localized: "BrowserSettingsPage.SearchDetail", defaultValue: "Choose your preferred search engine for web searches", comment: "Explains the setting “Default Search Engine” on the browser settings page"),
            "SEARCH_CUSTOM": String(localized: "BrowserSettingsPage.SearchCustom", defaultValue: "Custom", comment: "Menu item: use a search engine that is not in the menu"),
            "SEARCH_URL": String(localized: "BrowserSettingsPage.SearchUrl", defaultValue: "Custom Search URL", comment: "Setting on the browser settings page"),
            "SEARCH_URL_DETAIL": String(localized: "BrowserSettingsPage.SearchUrlDetail", defaultValue: "Enter a custom search URL template. Use \("%@") where the search query should be inserted.", comment: "Explains the setting “Custom Search URL” on the browser settings page; the placeholder is replaced by the characters %@, which the user types literally"),
            "SUGGEST_URL": String(localized: "BrowserSettingsPage.SuggestUrl", defaultValue: "Custom Search Suggestions URL", comment: "Setting on the browser settings page"),
            "SUGGEST_URL_DETAIL": String(localized: "BrowserSettingsPage.SuggestUrlDetail", defaultValue: "Optional: Enter a URL template for search suggestions (OpenSearch format). Use \("%@") where the search query should be inserted.", comment: "Explains the setting “Custom Search Suggestions URL” on the browser settings page; the placeholder is replaced by the characters %@, which the user types literally"),
            "ADS_HEADING": String(localized: "BrowserSettingsPage.AdsHeading", defaultValue: "Ad Blocking", comment: "Heading on the browser settings page"),
            "ADS": String(localized: "BrowserSettingsPage.Ads", defaultValue: "Enable WebKit Ad Blocking", comment: "Setting on the browser settings page"),
            "ADS_DETAIL": String(localized: "BrowserSettingsPage.AdsDetail", defaultValue: "Block ads using WebKit content rules (list-based blocking)", comment: "Explains the setting “Enable WebKit Ad Blocking” on the browser settings page"),
            "FILTERS": String(localized: "BrowserSettingsPage.Filters", defaultValue: "Filter List URL", comment: "Setting on the browser settings page"),
            "FILTERS_DETAIL": String(localized: "BrowserSettingsPage.FiltersDetail", defaultValue: "URL for downloading WebKit ad blocking rules (updates daily)", comment: "Explains the setting “Filter List URL” on the browser settings page"),
            "FILTERS_BUTTON": String(localized: "BrowserSettingsPage.FiltersButton", defaultValue: "Update Now", comment: "Button on the browser settings page"),
            "STATS": String(localized: "BrowserSettingsPage.Stats", defaultValue: "WebKit Filter Statistics", comment: "Setting on the browser settings page"),
            "STATS_DETAIL": String(localized: "BrowserSettingsPage.StatsDetail", defaultValue: "Loading filter statistics…", comment: "Explains the setting “WebKit Filter Statistics” on the browser settings page"),
            "PROXY_HEADING": String(localized: "BrowserSettingsPage.ProxyHeading", defaultValue: "Proxy Settings", comment: "Heading on the browser settings page"),
            "PROXY": String(localized: "BrowserSettingsPage.Proxy", defaultValue: "Enable HTTP Proxy", comment: "Setting on the browser settings page"),
            "PROXY_DETAIL": String(localized: "BrowserSettingsPage.ProxyDetail", defaultValue: "Route browser traffic through a CONNECT proxy server.", comment: "Explains the setting “Enable HTTP Proxy” on the browser settings page"),
            "PROXY_SERVER": String(localized: "BrowserSettingsPage.ProxyServer", defaultValue: "Proxy Server", comment: "Setting on the browser settings page"),
            "PROXY_SERVER_DETAIL": String(localized: "BrowserSettingsPage.ProxyServerDetail", defaultValue: "HTTP CONNECT proxy address and port", comment: "Explains the setting “Proxy Server” on the browser settings page")
        ])
    }

    /// For the settings page’s script.
    static var settingsScript: [String: String] {
        return script([
            "JS_CONFIRM_COOKIES": String(localized: "BrowserSettingsPage.ConfirmCookies", defaultValue: "This will remove all cookies from all websites. Continue?", comment: "Confirmation with OK and Cancel buttons"),
            "JS_CONFIRM_DATA": String(localized: "BrowserSettingsPage.ConfirmData", defaultValue: "This will remove cookies, cache, local storage, and browsing history. Your bookmarks will be kept. This action cannot be undone. Continue?", comment: "Confirmation with OK and Cancel buttons"),
            "JS_UPDATING": String(localized: "BrowserSettingsPage.Updating", defaultValue: "Updating ad block rules…", comment: "Brief status message")
        ])
    }

    /// For the script that shows and edits named marks on a web page.
    static var namedMarksScript: [String: String] {
        return script([
            "EXPAND_TOOLTIP": String(localized: "BrowserNamedMarks.ExpandTooltip", defaultValue: "Click to expand and edit name", comment: "Tooltip of a label on a web page showing the name of a mark the user made"),
            "NAME_PLACEHOLDER": String(localized: "BrowserNamedMarks.NamePlaceholder", defaultValue: "Enter mark name", comment: "Placeholder of the field for renaming a mark on a web page"),
            "SAVE": String(localized: "General.Save", defaultValue: "Save", comment: "Save: used on buttons and menu items"),
            "DELETE": String(localized: "General.Delete", defaultValue: "Delete", comment: "Delete: used on buttons, menu items and other controls"),
            "CLOSE": String(localized: "General.Close", defaultValue: "Close", comment: "Close: used on buttons and menu items")
        ])
    }

    /// For the script that adds an autofill button to forms on a web page.
    static var autofillScript: [String: String] {
        return script([
            "AUTOFILL_TOOLTIP": String(localized: "BrowserAutofill.Tooltip", defaultValue: "Autofill your contact information", comment: "Tooltip of a button in a web page’s form that fills in details such as name, address and phone")
        ])
    }

    /// For the script that adds a button to password fields on a web page.
    static var passwordButtonScript: [String: String] {
        return script([
            "OPEN_TOOLTIP": String(localized: "BrowserPasswordButton.Tooltip", defaultValue: "Open Password Manager", comment: "Tooltip of a button next to a password field on a web page")
        ])
    }

    /// For the script that shows a web page in reader mode.
    static var readerModeScript: [String: String] {
        return script([
            "UNTITLED_ARTICLE": String(localized: "BrowserReaderMode.UntitledArticle", defaultValue: "Article", comment: "Heading shown in reader mode when a web page’s article has no title")
        ])
    }
}
