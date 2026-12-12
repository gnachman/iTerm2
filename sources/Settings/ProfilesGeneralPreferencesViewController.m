//
//  ProfilesGeneralPreferencesViewController.m
//  iTerm
//
//  Created by George Nachman on 4/11/14.
//
//

#import "ProfilesGeneralPreferencesViewController.h"
#import "iTermWarning.h"

#import "AdvancedWorkingDirectoryWindowController.h"
#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermExpressionParser.h"
#import "ITAddressBookMgr.h"
#import "iTermAPIHelper.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermBadgeConfigurationWindowController.h"
#import "iTermFunctionCallTextFieldDelegate.h"
#import "iTermImageWell.h"
#import "iTermLaunchServices.h"
#import "iTermNotificationCenter.h"
#import "iTermObject.h"
#import "iTermProfilePreferences.h"
#import "iTermRateLimitedUpdate.h"
#import "iTermSessionTitleBuiltInFunction.h"
#import "iTermShortcutInputView.h"
#import "iTermVariableScope.h"
#import "iTermVariableScope+Session.h"
#import "iTermVariableScope+Tab.h"
#import "iTermVariableScope+Window.h"
#import "NSArray+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSStringITerm.h"
#import "NSTextField+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "ProfileListView.h"
#import "ProfileModel.h"
#import "PreferencePanel.h"
#import "PTYSession.h"

// Tags for _commandType matrix selectedCell.
typedef NS_ENUM(NSInteger, iTermGeneralProfilePreferenceCustomCommandTag) {
    iTermGeneralProfilePreferenceCustomCommandTagCustom = 0,
    iTermGeneralProfilePreferenceCustomCommandTagLoginShell = 1,
    iTermGeneralProfilePreferenceCustomCommandTagCustomShell = 2,
    iTermGeneralProfilePreferenceCustomCommandTagSSH = 3,
    iTermGeneralProfilePreferenceCustomCommandTagBrowser = 4
};

// Tags for _initialDirectoryType
static const NSInteger kInitialDirectoryTypeCustomTag = 0;
static const NSInteger kInitialDirectoryTypeHomeTag = 1;
static const NSInteger kInitialDirectoryTypeRecycleTag = 2;
static const NSInteger kInitialDirectoryTypeAdvancedTag = 3;

static NSString *const iTermProfilePreferencesUpdateSessionName = @"iTermProfilePreferencesUpdateSessionName";

@interface ProfilesGeneralPreferencesViewController () <iTermImageWellDelegate, iTermShortcutInputViewDelegate, NSMenuDelegate, NSTabViewDelegate, ProfileListViewDelegate, NSMenuItemValidation, NSControlTextEditingDelegate>
@end

@implementation ProfilesGeneralPreferencesViewController {
    // Labels
    IBOutlet NSTextField *_basicsLabel;
    IBOutlet NSTextField *_shortcutLabel;
    IBOutlet NSTextField *_tagsLabel;
    IBOutlet NSTextField *_commandLabel;
    IBOutlet NSTextField *_sendTextAtStartLabel;
    IBOutlet NSTextField *_directoryLabel;
    IBOutlet NSTextField *_schemesHeaderLabel;
    IBOutlet NSTextField *_schemesLabel;

    IBOutlet NSView *_profileTypeContainer;
    IBOutlet NSView *_afterProfileType;
    IBOutlet NSSegmentedControl *_profileType;
    IBOutlet NSTextField *_initialURL;

    // Controls
    IBOutlet NSTextField *_profileNameField;
    IBOutlet NSTextField *_profileNameFieldLabel;

    IBOutlet NSTextField *_profileNameFieldForEditCurrentSession;
    IBOutlet NSPopUpButton *_profileShortcut;
    IBOutlet NSTokenField *_tagsTokenField;
    IBOutlet NSPopUpButton *_commandType;  // Login shell vs custom command
    IBOutlet iTermExpandingTextField *_customCommand;  // Command to use instead of login shell
    IBOutlet iTermStatusIndicatingTextFieldCell *_commandCell;
    IBOutlet NSImageView *_commandWarningImageView;
    IBOutlet NSTextField *_sendTextAtStart;
    IBOutlet NSMatrix *_initialDirectoryType;  // Home/Reuse/Custom/Advanced
    IBOutlet NSTextField *_customDirectory;  // Path to custom initial directory
    IBOutlet NSButton *_editAdvancedConfigButton;  // Advanced initial directory button
    IBOutlet AdvancedWorkingDirectoryWindowController *_advancedWorkingDirWindowController;
    IBOutlet NSPopUpButton *_urlSchemes;
    IBOutlet NSTextField *_badgeText;
    IBOutlet NSTextField *_badgeLabel;
    IBOutlet NSTextField *_badgeTextForEditCurrentSession;
    IBOutlet NSButton *_editBadgeButton;
    IBOutlet NSTextField *_subtitleLabel;
    IBOutlet NSTextField *_subtitleText;
    IBOutlet NSButton *_configureSSHButton;
    IBOutlet NSButton *_loadShellIntegrationAutomatically;
    IBOutlet NSTextField *_reasonShellIntegrationDisabledLabel;
    IBOutlet NSButton *_runCommandInLoginShell;

    NSMutableDictionary<NSString *, NSString *> *_cachedCommandLines;  // KEY_COMMAND_LINE per command type
    iTermFunctionCallTextFieldDelegate *_commandDelegate;
    iTermFunctionCallTextFieldDelegate *_sendTextAtStartDelegate;
    iTermFunctionCallTextFieldDelegate *_profileNameFieldDelegate;
    iTermFunctionCallTextFieldDelegate *_profileNameFieldForEditCurrentSessionDelegate;
    iTermFunctionCallTextFieldDelegate *_badgeTextFieldDelegate;
    iTermFunctionCallTextFieldDelegate *_badgeTextForEditCurrentSessionFieldDelegate;
    iTermFunctionCallTextFieldDelegate *_tabTitleTextFieldDelegate;
    iTermFunctionCallTextFieldDelegate *_windowTitleTextFieldDelegate;
    iTermFunctionCallTextFieldDelegate *_customDirectoryTextFieldDelegate;
    iTermFunctionCallTextFieldDelegate *_subtitleTextDelegate;

    IBOutlet NSPopUpButton *_titleSettingsForEditCurrentSession;
    IBOutlet NSView *_iconContainer;
    IBOutlet NSPopUpButton *_icon;
    IBOutlet NSTextField *_iconLabel;
    IBOutlet NSImageView *_imageWell;
    IBOutlet NSTextField *_tabTitle;
    IBOutlet NSTextField *_windowTitle;
    IBOutlet NSButton *_allowTitleSetting;
    IBOutlet NSButton *_locked;

    IBOutlet NSView *_tallTabBarRequestView;

    // Controls for Edit Info
    IBOutlet ProfileListView *_profiles;
    IBOutlet iTermShortcutInputView *_sessionHotkeyInputView;

    IBOutlet NSView *_editCurrentSessionView;
    IBOutlet NSButton *_copySettingsToProfile;
    IBOutlet NSButton *_copyProfileToSession;
    IBOutlet NSPopUpButton *_titleSettings;
    IBOutlet NSTextField *_titleSettingsLabel;
    IBOutlet NSButton *_customTitleHelp;

    IBOutlet NSButton *_preventAutomaticProfileSwitching;

    IBOutlet NSButton *_downloadBrowserPluginButton;
    IBOutlet NSButton *_revealBrowserPlugin;
    IBOutlet NSButton *_locatePlugin;

    BOOL _profileNameChangePending;
    iTermRateLimitedUpdate *_rateLimit;
    IBOutlet NSTabView *_tabView;
    NSRect _desiredFrame;
    NSString *_shell;  // cached open directory userShell for performance
    iTermSSHConfigurationWindowController *_sshConfigurationWindowController;

    NSTimer *_pluginTimer;
}

- (void)dealloc {
    _profileNameFieldForEditCurrentSession.delegate = nil;
}

- (void)awakeFromNib {
    _sessionHotkeyInputView.leaderAllowed = NO;
    _sessionHotkeyInputView.purpose = iTermShortcutInputViewPurposeHotkey;
    _rateLimit = [[iTermRateLimitedUpdate alloc] initWithName:@"General prefs" minimumInterval:0.75];
    
    PreferenceInfo *info;
    __weak __typeof(self) weakSelf = self;

    [self defineControl:_allowTitleSetting
                    key:KEY_ALLOW_TITLE_SETTING
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    
    info = [self defineControl:_profileNameField
                           key:KEY_NAME
                   displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchName", nil, [NSBundle mainBundle], @"Profile name", @"Search index display name for the profile name control")
                          type:kPreferenceInfoTypeStringTextField];
    __weak PreferenceInfo *weakInfo = info;
    info.customSettingChangedHandler = ^(id sender) {
        __strong __typeof(weakSelf) strongSelf = self;
        if (!strongSelf) {
            return;
        }
        [strongSelf->_profileDelegate profilesGeneralPreferencesNameWillChange];
        assert(weakInfo);
        [strongSelf setString:strongSelf->_profileNameField.stringValue forKey:weakInfo.key];
        [strongSelf->_profileDelegate profilesGeneralPreferencesNameDidChange];
    };
    info.willChange = ^() {
        __strong __typeof(weakSelf) strongSelf = self;
        if (!strongSelf) {
            return;
        }
        [strongSelf->_profileDelegate profilesGeneralPreferencesNameWillChange];
    };

    _profileNameFieldDelegate =
    [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextSession]
                                                       passthrough:_profileNameField.delegate
                                                     functionsOnly:NO];
    _profileNameField.delegate = _profileNameFieldDelegate;

    info = [self defineUnsearchableControl:_profileNameFieldForEditCurrentSession
                                       key:KEY_NAME
                                      type:kPreferenceInfoTypeStringTextField];
    // Initialize with tmux pane title from server, if available.
    info.willChange = ^() {
        __strong __typeof(weakSelf) strongSelf = self;
        if (!strongSelf) {
            return;
        }
        [strongSelf->_profileDelegate profilesGeneralPreferencesNameWillChange];
    };
    info.onChange = ^() {
        [weakSelf ensureSessionNameVisible];
    };
    info.controlTextDidEndEditing = ^(NSNotification *notification) {
        [weakSelf sessionNameDidEndEditing];
    };
    info.onUpdate = ^BOOL{
        return [weakSelf onUpdateTitle];
    };
    _profileNameFieldForEditCurrentSessionDelegate =
    [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextSession]
                                                       passthrough:_profileNameFieldForEditCurrentSession.delegate
                                                     functionsOnly:NO];
    _profileNameFieldForEditCurrentSession.delegate = _profileNameFieldForEditCurrentSessionDelegate;

    info = [self defineControl:_icon
                           key:KEY_ICON
                   displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchIcon", nil, [NSBundle mainBundle], @"Profile icon", @"Search index display name for the profile icon control")
                          type:kPreferenceInfoTypePopup];
    info.onChange = ^{
        [weakSelf iconDidChange];
    };
    info.observer = ^{
        [weakSelf updateImageWell];
    };
    [self updateBrowserSpecific];
    [self updateImageWell];
    [self updateImageWellHidden];

    [self defineControl:_profileShortcut
                    key:KEY_SHORTCUT
            displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchShortcut", nil, [NSBundle mainBundle], @"Open profile shortcut keystroke", @"Search index display name for the profile shortcut control")
                   type:kPreferenceInfoTypePopup
         settingChanged:^(id sender) { [weakSelf setShortcutValueToSelectedItem]; }
                 update:^BOOL { [weakSelf updateShortcutTitles]; return YES; }];

    [self defineControl:_tagsTokenField
                    key:KEY_TAGS
            displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchTags", nil, [NSBundle mainBundle], @"Profile tags", @"Search index display name for the tags control")
                   type:kPreferenceInfoTypeTokenField];

    [self defineControl:_commandType
                    key:KEY_CUSTOM_COMMAND
            displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchCommandType", nil, [NSBundle mainBundle], @"Profile uses login shell, custom shell, or custom command", @"Search index display name for the command type control")
                   type:kPreferenceInfoTypePopup
         settingChanged:^(id sender) { [weakSelf commandTypeDidChange]; }
                 update:^BOOL { [weakSelf updateCommandType]; return YES; }];

    [self defineControl:_initialURL
                    key:KEY_INITIAL_URL
            displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchInitialURL", nil, [NSBundle mainBundle], @"Initial URL for Browser mode", @"Search index display name for the initial URL control")
                   type:kPreferenceInfoTypeStringTextField];

    info = [self defineControl:_profileType
                           key:KEY_PROFILE_TYPE_PHONY
                   displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchProfileType", nil, [NSBundle mainBundle], @"Profile type", @"Search index display name for the profile type control")
                          type:kPreferenceInfoTypeSegmentedControl];
    info.syntheticGetter = ^id{
        if ([[weakSelf stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeBrowserValue]) {
            return @1;
        }
        return @0;
    };
    info.syntheticSetter = ^(id newValue) {
        NSString *before = [self stringForKey:KEY_CUSTOM_COMMAND];
        if ([NSNumber castFrom:newValue].integerValue == 0) {
            [self setString:kProfilePreferenceCommandTypeLoginShellValue forKey:KEY_CUSTOM_COMMAND];
            [self setCommandTypeToTag:iTermGeneralProfilePreferenceCustomCommandTagLoginShell];
        } else {
            [self setString:kProfilePreferenceCommandTypeBrowserValue forKey:KEY_CUSTOM_COMMAND];
            [self setUnsignedInteger:iTermProfileIconAutomatic forKey:KEY_ICON];
            [self updateControlForKey:KEY_ICON];
        }
        NSString *value = [self stringForKey:KEY_CUSTOM_COMMAND];
        [self commandTypeDidChangeFrom:before to:value];
    };
    info.observer = ^{
        [weakSelf updateDownloadBrowserPluginButtonHidden];
    };
    [self updateDownloadBrowserPluginButtonHidden];

    _customCommand.cell.usesSingleLineMode = YES;
    _customCommand.hidden = YES;

    _commandDelegate =
    [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextSession]
                                                       passthrough:_customCommand.delegate
                                                     functionsOnly:NO];
    if ([[self objectForKey:KEY_CUSTOM_COMMAND] isEqual:kProfilePreferenceCommandTypeCustomValue]) {
        _customCommand.delegate = _commandDelegate;
    }

    info = [self defineControl:_customCommand
                           key:KEY_COMMAND_LINE
                   displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchCustomCommand", nil, [NSBundle mainBundle], @"Profile custom command", @"Search index display name for the custom command control")
                          type:kPreferenceInfoTypeStringTextField];
    info.shouldBeEnabled = ^BOOL {
        __strong __typeof(weakSelf) strongSelf = self;
        if (!strongSelf) {
            return NO;
        }
        return strongSelf->_commandType.selectedTag != iTermGeneralProfilePreferenceCustomCommandTagLoginShell;
    };

    [self defineControl:_sendTextAtStart
                    key:KEY_INITIAL_TEXT
            relatedView:_sendTextAtStartLabel
                   type:kPreferenceInfoTypeStringTextField];

    _sendTextAtStartDelegate =
    [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextSession]
                                                       passthrough:_sendTextAtStart.delegate
                                                     functionsOnly:NO];
    _sendTextAtStart.delegate = _sendTextAtStartDelegate;


    [self defineControl:_initialDirectoryType
                    key:KEY_CUSTOM_DIRECTORY
            displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchInitialWorkingDirectory", nil, [NSBundle mainBundle], @"Profile initial working directory", @"Search index display name for the initial working directory control")
                   type:kPreferenceInfoTypeMatrix
         settingChanged:^(id sender) { [weakSelf directoryTypeDidChange]; }
                 update:^BOOL { [weakSelf updateDirectoryType]; return YES; }];

    // Remove paths that need the session fully initialized.
    NSSet<NSString *> *exclusions = [NSSet setWithArray:@[ iTermVariableKeySessionTTY,
                                                           iTermVariableKeySessionUsername,
                                                           iTermVariableKeySessionHostname,
                                                           iTermVariableKeySessionName,
                                                           iTermVariableKeySessionJob,
                                                           iTermVariableKeySessionProcessTitle,
                                                           iTermVariableKeySessionPath,
                                                           iTermVariableKeySessionJobPid] ];
    _customDirectoryTextFieldDelegate =
    [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextSession
                                                                                                    excluding:exclusions
                                                                                                allowUserVars:NO]
                                                       passthrough:_customDirectory.delegate
                                                     functionsOnly:NO];
    _customDirectory.delegate = _customDirectoryTextFieldDelegate;
    info = [self defineUnsearchableControl:_customDirectory
                                       key:KEY_WORKING_DIRECTORY
                                      type:kPreferenceInfoTypeStringTextField];
    info.hasDefaultValue = ^BOOL{
        // Because new profiles are initialized with NSHomeDirectory here.
        return [[weakSelf objectForKey:KEY_WORKING_DIRECTORY] isEqual:NSHomeDirectory()];
    };
    [self addViewToSearchIndex:_editBadgeButton
                   displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchEditBadgeAppearance", nil, [NSBundle mainBundle], @"Edit badge appearance", @"Search index display name for the edit badge appearance button")
                       phrases:@[ @"Badge font",
                                  @"Badge minum and maximum width",
                                  @"Badge right and top margins" ]
                           key:nil];
    [self defineControl:_badgeText
                    key:KEY_BADGE_FORMAT
            displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchBadge", nil, [NSBundle mainBundle], @"Profile badge", @"Search index display name for the badge text control")
                   type:kPreferenceInfoTypeStringTextField];
    _badgeTextFieldDelegate =
        [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextSession]
                                                           passthrough:_badgeText.delegate
                                                         functionsOnly:NO];
    _badgeText.delegate = _badgeTextFieldDelegate;

    [self defineUnsearchableControl:_badgeTextForEditCurrentSession
                                key:KEY_BADGE_FORMAT
                               type:kPreferenceInfoTypeStringTextField];
    _badgeTextForEditCurrentSessionFieldDelegate =
        [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextSession]
                                                           passthrough:_badgeTextForEditCurrentSession.delegate
                                                         functionsOnly:NO];
    _badgeTextForEditCurrentSession.delegate = _badgeTextForEditCurrentSessionFieldDelegate;

    _tabTitleTextFieldDelegate =
    [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextTab]
                                                       passthrough:_tabTitle.delegate
                                                     functionsOnly:NO];
    _tabTitle.delegate = _tabTitleTextFieldDelegate;

    _windowTitleTextFieldDelegate =
    [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextWindow]
                                                       passthrough:_windowTitle.delegate
                                                     functionsOnly:NO];
    _windowTitle.delegate = _windowTitleTextFieldDelegate;

    [self defineControl:_titleSettings
                    key:KEY_TITLE_COMPONENTS
            displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchTitleOptions", nil, [NSBundle mainBundle], @"Profile title options", @"Search index display name for the title options control")
                   type:kPreferenceInfoTypePopup
         settingChanged:^(id sender) { [weakSelf toggleSelectedTitleComponent]; }
                 update:^BOOL {
                     [weakSelf updateTitleSettingsMenu];
                     [weakSelf updateSelectedTitleComponents];
                     [weakSelf updateEnabledState];
                     return YES;
                 }];
    [self defineControl:_titleSettingsForEditCurrentSession
                    key:KEY_TITLE_COMPONENTS
            relatedView:nil
            displayName:nil
                   type:kPreferenceInfoTypePopup
         settingChanged:^(id sender) { [weakSelf toggleSelectedTitleComponent]; }
                 update:^BOOL {
                     [weakSelf updateTitleSettingsMenu];
                     [weakSelf updateSelectedTitleComponents];
                     [weakSelf updateEnabledState];
                     return YES;
                 }
             searchable:NO];

    [self defineControl:_subtitleText
                    key:KEY_SUBTITLE
            relatedView:_subtitleLabel
                   type:kPreferenceInfoTypeStringTextField];
    _subtitleTextDelegate =
        [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextSession]
                                                           passthrough:_subtitleText.delegate
                                                         functionsOnly:NO];
    _subtitleText.delegate = _subtitleTextDelegate;

    [self updateSubtitlesAllowed];

    [self defineControl:_loadShellIntegrationAutomatically
                    key:KEY_LOAD_SHELL_INTEGRATION_AUTOMATICALLY
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_runCommandInLoginShell
                           key:KEY_RUN_COMMAND_IN_LOGIN_SHELL
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.observer = ^{
        [weakSelf updateCommandWarningImageView];
    };

    [self addViewToSearchIndex:_urlSchemes
                   displayName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SearchURLSchemes", nil, [NSBundle mainBundle], @"URL schemes handled by profile", @"Search index display name for the URL schemes control")
                       phrases:@[ @"ssh", @"http", @"https" ]
                           key:nil];

    [self defineControl:_preventAutomaticProfileSwitching
                    key:KEY_PREVENT_APS
            displayName:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self updateSelectedTitleComponents];

    NSString *originalGUID = [self.delegate profilePreferencesCurrentProfile][KEY_ORIGINAL_GUID];
    if (originalGUID) {
        [_profiles selectRowByGuid:originalGUID];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateProfileName)
                                                 name:iTermProfilePreferencesUpdateSessionName
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(didRegisterSessionTitleFunc:)
                                                 name:iTermAPIDidRegisterSessionTitleFunctionNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateSubtitlesAllowed)
                                                 name:kRefreshTerminalNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateDownloadBrowserPluginButtonHidden)
                                                 name:iTermBrowserGateway.didChange
                                               object:nil];

    [self updateEditAdvancedConfigButton];
    [self updateCommandWarningImageView];
    [_commandWarningImageView addGestureRecognizer:[[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(handleCommandWarningClick:)]];
    [self commitControls];
}

- (void)updateSubtitlesAllowed {
    BOOL subtitlesAllowed;
    if (@available(macOS 26, *)) {
        if ([iTermPreferences intForKey:kPreferenceKeyTabStyle] == TAB_STYLE_COMPACT) {
            subtitlesAllowed = ([iTermAdvancedSettingsModel defaultTabBarHeight] >= 28);
        } else {
            subtitlesAllowed = YES;
        }
    } else {
        subtitlesAllowed = ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle] == TAB_STYLE_MINIMAL || [iTermAdvancedSettingsModel defaultTabBarHeight] >= 28);
    }
    _subtitleText.hidden = !subtitlesAllowed;
    [_subtitleLabel setLabelEnabled:subtitlesAllowed];
    _tallTabBarRequestView.hidden = subtitlesAllowed;
}

- (BOOL)onUpdateTitle {
    NSString *tmuxPaneTitle = [self stringForKey:KEY_TMUX_PANE_TITLE];
    if (!tmuxPaneTitle) {
        return NO;
    }
    if ([_profileNameFieldForEditCurrentSession textFieldIsFirstResponder] && _profileNameFieldForEditCurrentSession.window.isKeyWindow) {
        // Don't allow it to change to a server-set value during editing.
        return YES;
    }
    _profileNameFieldForEditCurrentSession.stringValue =
        [iTermTmuxTitleFormat editableFormatForServerTitle:tmuxPaneTitle
                                             currentFormat:[self stringForKey:KEY_NAME]];
    return YES;
}

- (void)sessionNameDidEndEditing {
    if ([self stringForKey:KEY_TMUX_PANE_TITLE]) {
        // The pane's title is literal, so leave out the marker that keeps it from calling functions.
        NSString *title = [iTermExpressionParser interpolatedStringByRemovingNoFunctionCallsMarker:_profileNameFieldForEditCurrentSession.stringValue];
        [self setString:title forKey:KEY_TMUX_PANE_TITLE];
    } else {
        [self setString:_profileNameFieldForEditCurrentSession.stringValue forKey:KEY_NAME];
    }
    [_rateLimit force];
    [_profileDelegate profilesGeneralPreferencesNameDidEndEditing];
}

// User interacted with it
- (void)iconDidChange {
    const iTermProfileIcon icon = [self unsignedIntegerForKey:KEY_ICON];
    if (icon == iTermProfileIconCustom && _imageWell.image == nil) {
        [self openFilePicker];
        _imageWell.hidden = NO;
    } else if (icon != iTermProfileIconCustom) {
        _imageWell.hidden = YES;
    } else {
        _imageWell.hidden = NO;
    }
}

- (void)updateImageWell {
    NSString *iconPath = [self stringForKey:KEY_ICON_PATH];
    _imageWell.image = iconPath ? [[NSImage alloc] initWithContentsOfFile:iconPath] : nil;
}

- (void)openFilePicker {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = NO;
    panel.canChooseFiles = YES;
    panel.allowsMultipleSelection = NO;
    [panel setAllowedContentTypes:[NSImage.imageTypes mapWithBlock:^id _Nullable(NSString *ext) {
        return [UTType typeWithIdentifier:ext];
    }]];

    void (^completion)(NSInteger) = ^(NSInteger result) {
        if (result == NSModalResponseOK) {
            NSURL *url = [[panel URLs] objectAtIndex:0];
            if (![self loadIconWithFilename:url.path]) {
                RLog(@"Beep: Failed to load icon at %@", url);
                NSBeep();
            }
        }
        if (self->_imageWell.image == nil) {
            [self setUnsignedInteger:iTermProfileIconNone forKey:KEY_ICON];
        }
        [self updateImageWellHidden];
    };

    [panel beginSheetModalForWindow:self.view.window completionHandler:completion];
}

- (BOOL)loadIconWithFilename:(NSString *)path {
    NSImage *image = [[NSImage alloc] initWithContentsOfFile:path];
    if (image) {
        [self setString:path forKey:KEY_ICON_PATH];
    }
    _imageWell.image = image;
    return image != nil;
}

- (void)updateImageWellHidden {
    _imageWell.hidden = ([self unsignedIntegerForKey:KEY_ICON] != iTermProfileIconCustom ||
                         _imageWell.image == nil);
}

- (void)windowWillClose {
    if (_profileNameChangePending) {
        [self updateProfileName];
    }
    [_rateLimit invalidate];
    if ([_tagsTokenField textFieldIsFirstResponder]) {
        // The token field's editor is the first responder. Force the token field to end editing
        // so the last token entered will be tokenized and prefs saved with it.
        [self.view.window makeFirstResponder:self.view];
    } else if ([_profileNameFieldForEditCurrentSession textFieldIsFirstResponder]) {
        [_profileDelegate profilesGeneralPreferencesNameDidEndEditing];
    }
}

- (NSArray *)keysForBulkCopy {
    return [[super keysForBulkCopy] arrayByAddingObjectsFromArray:[_advancedWorkingDirWindowController allKeys]];
}

- (void)layoutSubviewsForEditCurrentSessionMode {
    self.view = _editCurrentSessionView;
    [self layoutEditCurrentSessionViewForTranslations];

    PreferenceInfo *info = [self infoForControl:_allowTitleSetting];
    [self setControl:_locked inPreference:info];
    __weak __typeof(self) weakSelf = self;
    info.observer = ^{
        [weakSelf updateLockImage];
    };
    info.customSettingChangedHandler = ^(id sender) {
        [weakSelf toggleLock];
    };
    [self updateLockImage];
}

// The Edit Session view's label column is laid out for English, and its labels are as narrow
// as their English text. Translations can be longer, so grow each label leftward to the margin
// and, if that's still not enough, widen the column by moving the fields right and narrowing
// them so their right edges stay put. English is unchanged. This runs before the modal
// enclosures save their frames, so they restore these frames rather than the nib's.
- (void)layoutEditCurrentSessionViewForTranslations {
    NSView *container = _editCurrentSessionView;
    const CGFloat leftMargin = 16;
    NSArray<NSView *> *candidates = @[ _profileNameFieldForEditCurrentSession,
                                       _badgeTextForEditCurrentSession,
                                       _titleSettingsForEditCurrentSession,
                                       _tabTitle,
                                       _windowTitle ];
    NSMutableArray<NSView *> *fields = [NSMutableArray array];
    NSMutableArray<NSTextField *> *labels = [NSMutableArray array];
    CGFloat shift = 0;
    for (NSView *field in candidates) {
        if (![field isDescendantOf:container]) {
            continue;
        }
        NSTextField *label = [self labelBesideControl:field];
        if (!label) {
            continue;
        }
        [fields addObject:field];
        [labels addObject:label];
        const NSRect frame = [label.superview convertRect:label.frame toView:container];
        shift = MAX(shift, ceil(label.cell.cellSize.width) - (NSMaxX(frame) - leftMargin));
    }
    DLog(@"Edit Session label column needs %@ more points", @(shift));
    shift = MAX(0, shift);
    [labels enumerateObjectsUsingBlock:^(NSTextField *label, NSUInteger i, BOOL *stop) {
        NSView *superview = label.superview;
        if (superview != container) {
            // An enclosure: extend it to the margin so the label can grow into it
            // without being clipped, keeping its subviews where they are.
            NSRect enclosureFrame = [superview.superview convertRect:superview.frame toView:container];
            const CGFloat grow = NSMinX(enclosureFrame) - leftMargin;
            if (grow > 0 && superview.superview == container) {
                NSRect frame = superview.frame;
                frame.origin.x -= grow;
                frame.size.width += grow;
                superview.frame = frame;
                for (NSView *subview in superview.subviews) {
                    NSRect subframe = subview.frame;
                    subframe.origin.x += grow;
                    subview.frame = subframe;
                }
            }
        }
        const CGFloat leftInSuperview = [container convertPoint:NSMakePoint(leftMargin, 0) toView:superview].x;
        NSRect labelFrame = label.frame;
        const CGFloat maxX = NSMaxX(labelFrame) + shift;
        labelFrame.origin.x = MIN(NSMinX(labelFrame), leftInSuperview);
        labelFrame.size.width = maxX - NSMinX(labelFrame);
        label.frame = labelFrame;

        NSView *field = fields[i];
        NSRect fieldFrame = field.frame;
        fieldFrame.origin.x += shift;
        fieldFrame.size.width -= shift;
        field.frame = fieldFrame;
    }];
}

// The non-editable text field just left of `control` in the same row, if any.
- (NSTextField *)labelBesideControl:(NSView *)control {
    const NSRect controlFrame = control.frame;
    const CGFloat midY = NSMidY(controlFrame);
    NSTextField *best = nil;
    for (NSView *view in control.superview.subviews) {
        if (view == control || ![view isKindOfClass:[NSTextField class]]) {
            continue;
        }
        NSTextField *textField = (NSTextField *)view;
        if (textField.isEditable || textField.isHidden) {
            continue;
        }
        const NSRect frame = textField.frame;
        if (midY < NSMinY(frame) || midY > NSMaxY(frame) || NSMaxX(frame) > NSMinX(controlFrame) + 1) {
            continue;
        }
        if (!best || NSMaxX(frame) > NSMaxX(best.frame)) {
            best = textField;
        }
    }
    return best;
}

- (void)toggleLock {
    [self setBool:![self boolForKey:KEY_ALLOW_TITLE_SETTING] forKey:KEY_ALLOW_TITLE_SETTING];
}

- (void)updateLockImage {
    static NSImage *unlockedImage;
    static NSImage *lockedImage;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        unlockedImage = [NSImage imageNamed:NSImageNameLockUnlockedTemplate];
        lockedImage = [NSImage imageNamed:NSImageNameLockLockedTemplate];
    });
    const BOOL unlocked = [self boolForKey:KEY_ALLOW_TITLE_SETTING];
    _locked.image = unlocked ? unlockedImage : lockedImage;
}

- (void)updateTmuxTabTitle {
    iTermVariableScope *scope = (iTermVariableScope *)self.scope.tab;
    NSString *tmuxTabTitle = [scope valueForVariableName:iTermVariableKeyTabTmuxWindowName];
    if (tmuxTabTitle) {
        _tabTitle.stringValue = [iTermTmuxTitleFormat editableFormatForServerTitle:tmuxTabTitle
                                                                      currentFormat:self.scope.tab.tabTitleOverrideFormat];
    }
}

- (id<iTermSessionScope>)scope {
    return [self.profileDelegate profilesGeneralPreferencesScope];
}

- (void)reloadProfile {
    [super reloadProfile];
    [self populateBookmarkUrlSchemesFromProfile:[self.delegate profilePreferencesCurrentProfile]];
    NSString *originalGUID = [self.delegate profilePreferencesCurrentProfile][KEY_ORIGINAL_GUID];
    _profiles.profileTypes = [Profile profileTypeForCustomCommand:[self objectForKey:KEY_CUSTOM_COMMAND]];
    if (originalGUID) {
        [_profiles selectRowByGuid:originalGUID];
    }
    _sessionHotkeyInputView.shortcut = [iTermShortcut shortcutWithDictionary:(NSDictionary *)[self objectForKey:KEY_SESSION_HOTKEY]];
    id<iTermSessionScope> scope = self.scope;
    if (scope) {
        _tabTitle.stringValue =  scope.tab.tabTitleOverrideFormat ?: @"";
        _windowTitle.stringValue = scope.tab.window.windowTitleOverrideFormat ?: @"";
        [self updateTmuxTabTitle];
    }
    [self updateBrowserSpecific];
}

- (NSString *)selectedGuid {
    return [_profiles selectedGuid];
}

- (void)ensureSessionNameVisible {
    // Unless a custom title function is in use, ensure session name is visible in the title.
    const NSUInteger components = [self unsignedIntegerForKey:KEY_TITLE_COMPONENTS];
    const NSUInteger updated = [ProfilesGeneralPreferencesViewController titleComponentsShowingSessionName:components];
    if (updated != components) {
        [self setUnsignedInteger:updated forKey:KEY_TITLE_COMPONENTS];
    }
}

+ (NSUInteger)titleComponentsShowingSessionName:(NSUInteger)components {
    if (components == iTermTitleComponentsCustom) {
        return components;
    }
    // The AI title occupies the name slot, so don't add SessionName, which would render
    // AI | SessionName and break the name-group mutual exclusion the popup toggle maintains.
    // But a session name typed here is a deliberate choice that must out-rank both the AI
    // title and the program's OSC icon name that stands in for it, so turn on
    // TemporarySessionName, as a manual rename or Set Title trigger does.
    if (components & iTermTitleComponentsAI) {
        return components | iTermTitleComponentsTemporarySessionName;
    }
    // The name group EXCEPT ProfileName, which is not yet in the session-name slot and is
    // handled by the promotion branch below.
    if (components & (iTermTitleComponentsNameGroup & ~iTermTitleComponentsProfileName)) {
        return components;
    }
    if (components & iTermTitleComponentsProfileName) {
        NSUInteger updated = components;
        updated &= ~iTermTitleComponentsProfileName;
        updated |= iTermTitleComponentsProfileAndSessionName;
        return updated;
    }
    return components | iTermTitleComponentsSessionName;
}

- (void)updateTitleSettingsMenu {
    [self updateTitleSettingsMenuForView:_titleSettings];
    [self updateTitleSettingsMenuForView:_titleSettingsForEditCurrentSession];
}

+ (BOOL)shouldOfferAITitleComponentWithSettingEnabled:(BOOL)enabled
                                    profileComponents:(NSUInteger)components {
    // Normally gated behind the off-by-default advanced setting so the feature
    // stays invisible in a public build. But if the profile already carries the
    // AI bit (the user enabled the setting, selected AI, then turned it back off)
    // keep offering it, so the bit stays reachable to uncheck. Otherwise it is
    // stuck set, the popup label reads "AI" for an item that isn't there, and an
    // AI-only profile renders the tab as a single blank space.
    return enabled || (components & iTermTitleComponentsAI) != 0;
}

- (void)updateTitleSettingsMenuForView:(NSPopUpButton *)titleSettings {
    // First remove any programmatically added items
    NSIndexSet *indexSet = [titleSettings.menu.itemArray indexesOfObjectsPassingTest:^BOOL(NSMenuItem * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        return obj.tag == -1;
    }];
    [indexSet enumerateIndexesWithOptions:NSEnumerationReverse usingBlock:^(NSUInteger idx, BOOL * _Nonnull stop) {
        [titleSettings.menu removeItemAtIndex:idx];
    }];

    const NSUInteger selectedComponents = [self unsignedIntegerForKey:KEY_TITLE_COMPONENTS];

    // The AI-generated name option is gated behind the off-by-default
    // aiGeneratedTabTitles advanced setting (the same switch that gates
    // generation), so the whole feature stays invisible in a public build until
    // it's turned on. Remove any existing item first, then re-add it only when
    // enabled, so toggling the setting is reflected on the next menu rebuild.
    // Added here rather than in the xib so the option ships without a nib edit;
    // its tag is not -1, so the tag==-1 removal above never touches it.
    const NSInteger existingAIIndex = [titleSettings.menu indexOfItemWithTag:iTermTitleComponentsAI];
    if (existingAIIndex != -1) {
        [titleSettings.menu removeItemAtIndex:existingAIIndex];
    }
    if ([ProfilesGeneralPreferencesViewController shouldOfferAITitleComponentWithSettingEnabled:[iTermAdvancedSettingsModel aiGeneratedTabTitles]
                                                                              profileComponents:selectedComponents]) {
        NSMenuItem *aiItem = [[NSMenuItem alloc] init];
        aiItem.title = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.TitleComponentAIGeneratedName", nil, [NSBundle mainBundle], @"AI-generated name", @"Title component menu item in Settings > Profiles > General > Title: the short name on-device AI generates for the work on screen. Keep consistent with the “AI-generated name” wording in the aiGeneratedTabTitles advanced setting.");
        aiItem.tag = iTermTitleComponentsAI;
        [titleSettings.menu addItem:aiItem];
    }

    // Browser sessions have no job, tty, host, user, working directory, command line,
    // or terminal size, so hide those components for a browser profile. A terminal-only
    // component that is already selected stays visible so the user can turn it off (see
    // iTermBrowserSessionTitle). Only name/profile-name (and custom) otherwise apply.
    const BOOL isBrowser = [[self stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeBrowserValue];
    for (NSMenuItem *item in titleSettings.menu.itemArray) {
        if (item.tag > 0) {
            item.hidden = [iTermBrowserSessionTitle shouldHideTitleComponentMenuItemWithTag:item.tag
                                                                                  isBrowser:isBrowser
                                                                         selectedComponents:selectedComponents];
        }
    }

    NSArray<iTermSessionTitleProvider *> *funcs = [iTermAPIHelper sessionTitleFunctions];
    NSString *uniqueIdentifier = [self titleFunctionUniqueIdentifier];
    if (funcs.count || uniqueIdentifier) {
        NSMenuItem *separator = [NSMenuItem separatorItem];
        separator.identifier = @"";
        [titleSettings.menu addItem:separator];
    }
    NSString *funcName = [self titleFunctionDisplayName];
    for (iTermSessionTitleProvider *provider in funcs) {
        NSMenuItem *item = [[NSMenuItem alloc] init];
        item.title = provider.displayName;
        item.identifier = provider.uniqueIdentifier;
        if (uniqueIdentifier && [uniqueIdentifier isEqualToString:provider.uniqueIdentifier]) {
            uniqueIdentifier = nil;
        }
        item.tag = -1;
        [titleSettings.menu addItem:item];
    }
    if (uniqueIdentifier) {
        // Did not find the currently selected func. Maybe the script hasn't started, crashed, etc.
        NSMenuItem *item = [[NSMenuItem alloc] init];
        item.title = funcName;
        item.identifier = uniqueIdentifier;
        item.enabled = NO;
        item.tag = -1;
        [titleSettings.menu addItem:item];
    }
}

- (NSString *)loginShell {
    if (!_shell) {
        _shell = [iTermOpenDirectory userShell] ?: @"/bin/zsh";
    }
    return _shell;
}

// The return value decides if the checkbox should be enabled and *reasonOut will be displayed as long as it's not nil.
- (BOOL)shouldEnableLoadShellIntegration:(NSString **)reasonOut {
    NSInteger tag = _commandType.selectedTag;
    NSString *param = [self stringForKey:KEY_COMMAND_LINE];
    NSArray<NSString *> *shells = @[ @"bash", @"fish", @"nu", @"xonsh", @"zsh"];
    switch (tag) {
        case iTermGeneralProfilePreferenceCustomCommandTagCustomShell:
        case iTermGeneralProfilePreferenceCustomCommandTagCustom: {
            NSArray<NSString *> *parts = [param componentsInShellCommand];
            if ([parts.firstObject isEqual:@"/bin/bash"]) {
                // Apple's bash disables sourcing ENV when --posix is set 🤬
                *reasonOut = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.ShellIntegrationNeedsNewerBash", nil, [NSBundle mainBundle], @"Shell integration needs a newer version of bash.", @"Reason automatic shell integration cannot load with Apple’s old bash");
                return NO;
            }
            NSString *shell = [parts.firstObject lastPathComponent];
            const BOOL enable = [shells containsObject:[shell lowercaseString]];
            if (enable) {
                *reasonOut = nil;
                return YES;
            } else if (shell) {
                *reasonOut = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.AutomaticLoadingUnsupportedShell", nil, [NSBundle mainBundle], @"Automatic loading doesn’t work with %@", @"Reason automatic shell integration is unsupported; %@ is the shell name"), shell];
                return NO;
            } else {
                *reasonOut = nil;
                return NO;
            }
        }
        case iTermGeneralProfilePreferenceCustomCommandTagLoginShell: {
            if ([self.loginShell isEqual:@"/bin/bash"]) {
                // Apple's bash disables sourcing ENV when --posix is set 🤬
                *reasonOut = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.ShellIntegrationNeedsNewerBash", nil, [NSBundle mainBundle], @"Shell integration needs a newer version of bash.", @"Reason automatic shell integration cannot load with Apple’s old bash");
                return NO;
            }
            NSString *shell = [self.loginShell lastPathComponent];
            const BOOL enable = [shells containsObject:[shell lowercaseString]];
            if (enable) {
                *reasonOut = nil;
                return YES;
            } else if (shell) {
                *reasonOut = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.AutomaticLoadingUnsupportedShell", nil, [NSBundle mainBundle], @"Automatic loading doesn’t work with %@", @"Reason automatic shell integration is unsupported; %@ is the shell name"), shell];
                return NO;
            } else {
                *reasonOut = nil;
                return NO;
            }
        }
        case iTermGeneralProfilePreferenceCustomCommandTagSSH:
            *reasonOut = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.ShellIntegrationRequiresShell", nil, [NSBundle mainBundle], @"Requires bash, fish, nu, tcsh, xonsh, or zsh.", @"Reason explaining which shells support automatic shell integration");
            return YES;

        case iTermGeneralProfilePreferenceCustomCommandTagBrowser:
            *reasonOut = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.ShellIntegrationNotAvailableBrowser", nil, [NSBundle mainBundle], @"Not available with browser tabs", @"Reason shell integration cannot be automatically loaded for browser tabs");
            return NO;
    }
    return NO;
}

- (void)updateEnabledState {
    [super updateEnabledState];
    if ([[self stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeCustomValue] ||
        [[self stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeCustomShellValue] ||
        [[self stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeSSHValue] ||
        [[self stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeBrowserValue]) {
        _customCommand.hidden = NO;
        _customCommand.enabled = YES;
        _customCommand.stringValue = [self stringForKey:KEY_COMMAND_LINE];
    } else {
        _customCommand.hidden = NO;
        _customCommand.enabled = NO;
        _customCommand.stringValue = self.loginShell ?: @"";
    }
    if ([[self stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeSSHValue]) {
        NSRect frame = _customCommand.frame;
        frame.size.width = NSMinX(_configureSSHButton.frame) - NSMinX(frame);
        _customCommand.frame = frame;
        _configureSSHButton.hidden = NO;
    } else {
        NSRect frame = _customCommand.frame;
        frame.size.width = NSMaxX(_configureSSHButton.frame) - NSMinX(frame) - 7;
        _customCommand.frame = frame;
        _configureSSHButton.hidden = YES;
    }
    _customDirectory.enabled = ([[self stringForKey:KEY_CUSTOM_DIRECTORY] isEqualToString:kProfilePreferenceInitialDirectoryCustomValue]);
    const BOOL isCustomCommand = [[self stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeCustomValue];
    NSString *reason;
    _loadShellIntegrationAutomatically.enabled = [self shouldEnableLoadShellIntegration:&reason];
    _loadShellIntegrationAutomatically.hidden = isCustomCommand;
    _runCommandInLoginShell.hidden = !isCustomCommand;
    if (reason && !isCustomCommand) {
        _reasonShellIntegrationDisabledLabel.stringValue = reason;
        [_reasonShellIntegrationDisabledLabel setLabelEnabled:NO];
        _reasonShellIntegrationDisabledLabel.hidden = NO;
    } else {
        _reasonShellIntegrationDisabledLabel.hidden = YES;
    }
}

#pragma mark - Browser

- (void)updateBrowserSpecific {
    [super updateBrowserSpecific];
    NSMenuItem *item = [_icon.menu itemWithTag:iTermProfileIconAutomatic];
    if ([[self stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeBrowserValue]) {
        item.title = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.Favicon", nil, [NSBundle mainBundle], @"Favicon", @"Menu item title for the automatic profile icon in browser mode");
    } else {
        item.title = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.BuiltInIconForCurrentApp", nil, [NSBundle mainBundle], @"Built-in Icon for Current App", @"Menu item title for the automatic profile icon in non-browser mode");
    }
}

- (void)updateDownloadBrowserPluginButtonHidden {
    if (![iTermAdvancedSettingsModel browserProfiles]) {
        // Browser disabled by user default
        _downloadBrowserPluginButton.hidden = YES;
        _revealBrowserPlugin.hidden = YES;
        _locatePlugin.hidden = _downloadBrowserPluginButton.hidden;
        return;
    }
    if (![[self stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeBrowserValue]) {
        // Selected type is terminal
        _downloadBrowserPluginButton.hidden = YES;
        _revealBrowserPlugin.hidden = YES;
        _locatePlugin.hidden = _downloadBrowserPluginButton.hidden;
        return;
    }
    // NO here to prevent reentrancy
    if ([iTermBrowserGateway browserAllowedCheckingIfNot:NO])  {
        // Plugin already installed
        _downloadBrowserPluginButton.hidden = YES;
        _revealBrowserPlugin.hidden = NO;
        _locatePlugin.hidden = _downloadBrowserPluginButton.hidden;
        return;
    }
    [_pluginTimer invalidate];
    _pluginTimer = nil;
    _downloadBrowserPluginButton.hidden = NO;
    _revealBrowserPlugin.hidden = YES;
    _locatePlugin.hidden = _downloadBrowserPluginButton.hidden;
}

- (IBAction)revealBrowserPlugin:(id)sender {
    [iTermBrowserGateway reload];
    [self updateDownloadBrowserPluginButtonHidden];
    [iTermBrowserGateway revealInFinder];
}

- (IBAction)downloadBrowserPlugin:(id)sender {
    [iTermBrowserGateway openDownloadPage];
    [_pluginTimer invalidate];
    _pluginTimer = [NSTimer it_scheduledWeakTimerWithTimeInterval:10
                                                           target:self
                                                         selector:@selector(updateDownloadBrowserPluginButtonHidden)
                                                         userInfo:nil
                                                          repeats:YES];
}

- (IBAction)locateBrowserPlugin:(id)sender {
    iTermBrowserPluginFinder.instance = [[iTermBrowserPluginFinder alloc] init];
    __weak __typeof(self) weakSelf = self;
    [iTermBrowserPluginFinder.instance openFindPanelWithCompletion:^(NSURL *url) {
        [weakSelf didLocatePlugin:url];
    }];
}

- (void)didLocatePlugin:(NSURL *)url {
    iTermBrowserPluginFinder.instance = nil;
    if (!url) {
        return;
    }
    NSString *error = [iTermBrowserGateway didLocateBundleManually:url];
    if (!error) {
        [self updateDownloadBrowserPluginButtonHidden];
        return;
    }
    iTermWarning *warning = [[iTermWarning alloc] init];
    warning.heading = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.PluginInvalidTitle", nil, [NSBundle mainBundle], @"Plugin Invalid", @"Title of the alert shown when a browser plugin is invalid");
    warning.title = error;
    warning.actionLabels = @[ iTermLocalizedOK() ];
    warning.warningType = kiTermWarningTypePersistent;
    warning.window = self.view.window;
    [warning runModal];
}

#pragma mark - SSH

- (IBAction)configureSSH:(id)sender {
    _sshConfigurationWindowController = [[iTermSSHConfigurationWindowController alloc] initWithWindowNibName:@"SSHConfigurationWindow"];
    __weak typeof(self) weakSelf = self;
    [_sshConfigurationWindowController load:[NSDictionary castFrom:[self objectForKey:KEY_SSH_CONFIG]]];
    [self.view.window beginSheet:_sshConfigurationWindowController.window completionHandler:^(NSModalResponse returnCode) {
        __strong __typeof(weakSelf) strongSelf = self;
        if (!strongSelf) {
            return;
        }
        if (returnCode == NSModalResponseOK) {
            [strongSelf setObject:strongSelf->_sshConfigurationWindowController.dictionaryValue
                           forKey:KEY_SSH_CONFIG];
        }
    }];
}

#pragma mark - Tall Tab Bar

- (IBAction)enableTallTabBar:(id)sender {
    [iTermAdvancedSettingsModel setDefaultTabBarHeight:28];
    [self updateSubtitlesAllowed];
    [[NSNotificationCenter defaultCenter] postNotificationName:kRefreshTerminalNotification object:nil];
}

#pragma mark - Badge

- (IBAction)configureBadge:(id)sender {
    iTermBadgeConfigurationWindowController *badgeConfigurationWindowController =
    [[iTermBadgeConfigurationWindowController alloc] initWithProfile:[self.delegate profilePreferencesCurrentProfile]];
    [badgeConfigurationWindowController window];  // force the window to load
    __weak typeof(self) weakSelf = self;
    [self.view.window beginSheet:badgeConfigurationWindowController.window completionHandler:^(NSModalResponse returnCode) {
        __strong __typeof(weakSelf) strongSelf = self;
        if (!strongSelf) {
            return;
        }
        if (!badgeConfigurationWindowController.ok) {
            return;
        }
        NSDictionary *mutations = badgeConfigurationWindowController.profileMutations;
        [mutations enumerateKeysAndObjectsUsingBlock:^(id  _Nonnull key, id  _Nonnull value, BOOL * _Nonnull stop) {
            [strongSelf setObject:value forKey:key];
        }];
        [badgeConfigurationWindowController.window close];
    }];
}

#pragma mark - Copy current session to Profile

// Replace a Profile in the sessions profile with a new dictionary that preserves the original
// name and guid, takes all other fields from |bookmark|, and has KEY_ORIGINAL_GUID point at the
// guid of the profile from which all that data came.n
- (IBAction)changeProfile:(id)sender {
    NSString *guid = [_profiles selectedGuid];
    if (!guid) {
        return;
    }
    Profile *bookmark = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
    Profile *origProfile = [self.delegate profilePreferencesCurrentProfile];
    NSString* origGuid = origProfile[KEY_GUID];
    NSDictionary<NSString *, id> *overrides;
    if ([self boolForKey:KEY_PREVENT_APS]) {
        overrides = @{ KEY_PREVENT_APS: @YES };
    } else {
        overrides = @{};
    }
    [[ProfileModel sessionsInstance] setProfilePreservingGuidWithGuid:origGuid
                                                          fromProfile:bookmark
                                                            overrides:overrides];
    [self reloadProfile];
}

#pragma mark - URL Schemes

- (BOOL)profileHandlesScheme:(NSString *)scheme {
    Profile *handler = [[iTermLaunchServices sharedInstance] profileForScheme:scheme];
    NSString *guid = [self stringForKey:KEY_GUID];
    return (handler &&
            [[handler objectForKey:KEY_GUID] isEqualToString:guid] &&
            [[iTermLaunchServices sharedInstance] iTermIsDefaultForScheme:scheme]);
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.menu == _urlSchemes.menu) {
        menuItem.state = [self profileHandlesScheme:menuItem.title] ? NSControlStateValueOn : NSControlStateValueOff;
    }
    return YES;
}

- (IBAction)urlSchemeHandlerDidChange:(id)sender {
    Profile *profile = [self.delegate profilePreferencesCurrentProfile];
    NSString *guid = profile[KEY_GUID];
    NSString *scheme = [[_urlSchemes selectedItem] title];
    iTermLaunchServices *schemeController = [iTermLaunchServices sharedInstance];
    NSString *boundGuid = [schemeController guidForScheme:scheme];
    if ([boundGuid isEqualToString:guid]) {
        [schemeController disconnectHandlerForScheme:scheme];
    } else {
        [schemeController connectBookmarkWithGuid:guid toScheme:scheme];
    }
    [self populateBookmarkUrlSchemesFromProfile:[[ProfileModel sharedInstance] bookmarkWithGuid:guid]];
}

- (void)populateBookmarkUrlSchemesFromProfile:(Profile*)profile {
    if ([[[_urlSchemes menu] itemArray] count] == 0) {
        NSArray* urlArray = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleURLTypes"];
        urlArray = [urlArray sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *obj1, NSDictionary *obj2) {
            NSString *lhs = obj1[@"CFBundleURLSchemes"][0];
            NSString *rhs = obj2[@"CFBundleURLSchemes"][0];
            return [lhs compare:rhs];
        }];
        [_urlSchemes addItemWithTitle:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SelectURLSchemes", nil, [NSBundle mainBundle], @"Select URL Schemes…", @"Title of the URL schemes popup button")];
        for (NSDictionary *dict in urlArray) {
            NSString *scheme = dict[@"CFBundleURLSchemes"][0];
            [_urlSchemes addItemWithTitle:scheme];
        }
        [_urlSchemes setTitle:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.SelectURLSchemes", nil, [NSBundle mainBundle], @"Select URL Schemes…", @"Title of the URL schemes popup button")];
    }

    [[_urlSchemes menu] setAutoenablesItems:YES];
    [[_urlSchemes menu] setDelegate:self];
}

#pragma mark - Advanced initial directory settings

- (void)updateEditAdvancedConfigButton {
    NSString *directoryType = [self stringForKey:KEY_CUSTOM_DIRECTORY];
    BOOL isAdvanced = [directoryType isEqualToString:kProfilePreferenceInitialDirectoryAdvancedValue];
    [_editAdvancedConfigButton setEnabled:isAdvanced];
}

- (IBAction)showAdvancedWorkingDirConfigPanel:(id)sender {
    [_advancedWorkingDirWindowController window];  // force the window to load
    _advancedWorkingDirWindowController.profile = [self.delegate profilePreferencesCurrentProfile];
    __weak typeof(self) weakSelf = self;
    [self.view.window beginSheet:_advancedWorkingDirWindowController.window completionHandler:^(NSModalResponse returnCode) {
        __strong __typeof(weakSelf) strongSelf = self;
        if (!strongSelf) {
            return;
        }
        for (NSString *key in [strongSelf->_advancedWorkingDirWindowController allKeys]) {
            [strongSelf setString:strongSelf->_advancedWorkingDirWindowController.profile[key] forKey:key];
        }
        [strongSelf->_advancedWorkingDirWindowController.window close];
    }];
}

#pragma mark - Directory type

- (void)directoryTypeDidChange {
    NSInteger tag = [[_initialDirectoryType selectedCell] tag];
    NSString *value;

    switch (tag) {
        case kInitialDirectoryTypeCustomTag:
            value = kProfilePreferenceInitialDirectoryCustomValue;
            break;

        case kInitialDirectoryTypeRecycleTag:
            value = kProfilePreferenceInitialDirectoryRecycleValue;
            break;

        case kInitialDirectoryTypeAdvancedTag:
            value = kProfilePreferenceInitialDirectoryAdvancedValue;
            break;

        case kInitialDirectoryTypeHomeTag:
        default:
            value = kProfilePreferenceInitialDirectoryHomeValue;
            break;
    }

    [self setString:value forKey:KEY_CUSTOM_DIRECTORY];
    [self updateEditAdvancedConfigButton];
    [self updateEnabledState];
}

- (void)updateDirectoryType {
    NSDictionary *map =
        @{ kProfilePreferenceInitialDirectoryCustomValue: @(kInitialDirectoryTypeCustomTag),
           kProfilePreferenceInitialDirectoryRecycleValue: @(kInitialDirectoryTypeRecycleTag),
           kProfilePreferenceInitialDirectoryAdvancedValue: @(kInitialDirectoryTypeAdvancedTag),
           kProfilePreferenceInitialDirectoryHomeValue: @(kInitialDirectoryTypeHomeTag) };
    NSString *value = [self stringForKey:KEY_CUSTOM_DIRECTORY];
    NSNumber *tagNumber = map[value];
    if (!tagNumber) {
        tagNumber = @(kInitialDirectoryTypeHomeTag);
    }
    [_initialDirectoryType selectCellWithTag:[tagNumber integerValue]];
    [self updateEditAdvancedConfigButton];
    [self updateEnabledState];
}

#pragma mark - Command Type

- (void)handleCommandWarningClick:(NSClickGestureRecognizer *)recognizer {
    NSString *pathEnv = [[[NSProcessInfo processInfo] environment] objectForKey:@"PATH"];
    NSArray *paths = [pathEnv componentsSeparatedByString:@":"];
    NSString *message = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.CommandNotFoundWarning", nil, [NSBundle mainBundle], @"Command not found. You may need to specify the full path because your shell is not used when running this command. The search path contains the following folders: %@.", @"Warning shown when the command is not found on PATH; %@ is the list of folders in the search path"), [paths componentsJoinedWithOxfordComma]];
    [_commandWarningImageView it_showWarning:message];
}

- (NSString *)commandInCurrentCommandLine {
    NSString *commandLine = [self stringForKey:KEY_COMMAND_LINE];
    NSArray<NSString *> *components = [commandLine componentsInShellCommand];
    if ([components count] == 0) {
        return @"";
    }
    return components[0];
}

- (void)checkIfCommandLineIsValid {
    NSString *commandLine = [self stringForKey:KEY_COMMAND_LINE];
    const NSInteger mode = _commandType.selectedTag;
    if (commandLine.length == 0) {
        [self didDetermineThatFilename:commandLine isExecutableRegularFile:NO mode:mode];
        return;
    }
    if ([self boolForKey:KEY_RUN_COMMAND_IN_LOGIN_SHELL]) {
        // Assume it's valid. No way to check if a shell command is going to work but to run it.
        [self didDetermineThatFilename:commandLine isExecutableRegularFile:YES mode:mode];
        return;
    }
    NSString *filename = [self commandInCurrentCommandLine];
    NSString *pathEnv = [[[NSProcessInfo processInfo] environment] objectForKey:@"PATH"];
    NSArray *paths = [pathEnv componentsSeparatedByString:@":"];
    __weak __typeof(self) weakSelf = self;
    [[iTermSlowOperationGateway sharedInstance] checkIfExecutableRegularFile:filename
                                                                 searchPaths:paths
                                                                  completion:^(BOOL isExecutableRegularFile) {
        [weakSelf didDetermineThatFilename:filename
                   isExecutableRegularFile:isExecutableRegularFile
                                      mode:mode];
    }];
}

- (void)didDetermineThatFilename:(NSString *)filename
         isExecutableRegularFile:(BOOL)isExecutableRegularFile
                            mode:(NSInteger)mode {
    if (_commandType.selectedTag != mode){
        return;
    }
    NSString *currentCommand = [self commandInCurrentCommandLine];
    if (![NSObject object:filename isEqualToObject:currentCommand]) {
        return;
    }
    _commandWarningImageView.hidden = isExecutableRegularFile;
    [self updateCustomCommandRightInset];
}

- (void)updateCustomCommandRightInset {
    _commandCell.rightInset = 23;
    _customCommand.rightInset = 0;
    [_customCommand setNeedsDisplay:YES];
}

- (void)updateCommandWarningImageView {
    NSInteger tag = _commandType.selectedTag;
    switch (tag) {
        case iTermGeneralProfilePreferenceCustomCommandTagCustom:
            [self checkIfCommandLineIsValid];
            break;
        case iTermGeneralProfilePreferenceCustomCommandTagLoginShell:
            _commandWarningImageView.hidden = YES;
            [self updateCustomCommandRightInset];
            break;
        case iTermGeneralProfilePreferenceCustomCommandTagCustomShell:
            [self checkIfCommandLineIsValid];
            break;
        case iTermGeneralProfilePreferenceCustomCommandTagSSH:
            _commandWarningImageView.hidden = YES;
            [self updateCustomCommandRightInset];
            break;
    }
}

- (void)commandTypeDidChange {
    NSInteger tag = _commandType.selectedTag;
    NSString *before = [self stringForKey:KEY_CUSTOM_COMMAND];
    NSString *value = [self setCommandTypeToTag:tag];
    if ([before isEqualToString:value]) {
        return;
    }
    // Save the current command line so it can be restored if the user switches back.
    if (!_cachedCommandLines) {
        _cachedCommandLines = [NSMutableDictionary dictionary];
    }
    NSString *currentCommandLine = [self stringForKey:KEY_COMMAND_LINE];
    if (currentCommandLine.length > 0) {
        _cachedCommandLines[before] = currentCommandLine;
    }
    // Restore cached command line for the new type, or clear it.
    NSString *cached = _cachedCommandLines[value];
    [self setString:(cached ?: @"") forKey:KEY_COMMAND_LINE];
    _customCommand.stringValue = cached ?: @"";
    [self setString:value forKey:KEY_CUSTOM_COMMAND];
    [self commandTypeDidChangeFrom:before to:value];
}

- (NSString *)setCommandTypeToTag:(NSInteger)tag {
    NSString *value = nil;
    switch (tag) {
        case iTermGeneralProfilePreferenceCustomCommandTagCustom:
            value = kProfilePreferenceCommandTypeCustomValue;
            _customCommand.delegate = _commandDelegate;
            break;
        case iTermGeneralProfilePreferenceCustomCommandTagLoginShell:
            value = kProfilePreferenceCommandTypeLoginShellValue;
            _customCommand.delegate = _commandDelegate.passthrough;
            break;
        case iTermGeneralProfilePreferenceCustomCommandTagCustomShell:
            value = kProfilePreferenceCommandTypeCustomShellValue;
            _customCommand.delegate = _commandDelegate.passthrough;
            break;
        case iTermGeneralProfilePreferenceCustomCommandTagSSH:
            value = kProfilePreferenceCommandTypeSSHValue;
            _customCommand.delegate = _commandDelegate;
            break;
        case iTermGeneralProfilePreferenceCustomCommandTagBrowser:
            value = kProfilePreferenceCommandTypeBrowserValue;
            _customCommand.delegate = _commandDelegate;
            break;
    }
    return value;
}

- (void)commandTypeDidChangeFrom:(NSString *)before to:(NSString *)value {
    [self updateEnabledState];
    [self updateCommandWarningImageView];
    if ([before isEqual:kProfilePreferenceCommandTypeBrowserValue] ||
        [value isEqual:kProfilePreferenceCommandTypeBrowserValue]) {
        [self.delegate profilePreferencesSessionTypeDidChange];
    }
}

- (void)updateCommandType {
    NSString *value = [self stringForKey:KEY_CUSTOM_COMMAND];
    if ([value isEqualToString:kProfilePreferenceCommandTypeCustomValue]) {
        [_commandType selectItemWithTag:iTermGeneralProfilePreferenceCustomCommandTagCustom];
        _customCommand.placeholderString = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.CustomCommandPlaceholderCommand", nil, [NSBundle mainBundle], @"Enter command to run when a new session is created", @"Placeholder for the custom command field when the command type is a custom command");
    } else if ([value isEqualToString:kProfilePreferenceCommandTypeCustomShellValue]) {
        [_commandType selectItemWithTag:iTermGeneralProfilePreferenceCustomCommandTagCustomShell];
        _customCommand.placeholderString = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.CustomCommandPlaceholderShellPath", nil, [NSBundle mainBundle], @"Enter full path to shell", @"Placeholder for the custom command field when the command type is a custom shell");
        [self removeWhitespaceFromCustomCommand];
    } else if ([value isEqualToString:kProfilePreferenceCommandTypeSSHValue]) {
        [_commandType selectItemWithTag:iTermGeneralProfilePreferenceCustomCommandTagSSH];
        _customCommand.placeholderString = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.CustomCommandPlaceholderSSH", nil, [NSBundle mainBundle], @"Arguments to ssh", @"Placeholder for the custom command field when the command type is SSH");
    } else if ([value isEqualToString:kProfilePreferenceCommandTypeBrowserValue]) {
        [_commandType selectItemWithTag:iTermGeneralProfilePreferenceCustomCommandTagBrowser];
        _customCommand.placeholderString = NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.CustomCommandPlaceholderInitialURL", nil, [NSBundle mainBundle], @"Initial URL", @"Placeholder for the custom command field when the command type is a browser initial URL");
    } else {
        [_commandType selectItemWithTag:iTermGeneralProfilePreferenceCustomCommandTagLoginShell];
    }
    [self updateEnabledState];
}

#pragma mark - Shortcuts

- (void)setShortcutValueToSelectedItem {
    NSString* shortcut = [self shortcutKeyForTag:[[_profileShortcut selectedItem] tag]];
    if (shortcut) {
        Profile *currentProfile = [self.delegate profilePreferencesCurrentProfile];

        // If any profile has this shortcut, clear its shortcut.
        NSMutableArray *guidsOfProfilesToModify = [NSMutableArray array];
        for (Profile *profile in [[ProfileModel sharedInstance] bookmarks]) {
            NSString* existingShortcut = profile[KEY_SHORTCUT];
            if ([shortcut length] > 0 &&
                [existingShortcut isEqualToString:shortcut] &&
                profile != currentProfile) {
                [guidsOfProfilesToModify addObject:profile[KEY_GUID]];
            }
        }

        if (guidsOfProfilesToModify.count) {
            for (NSString *guid in guidsOfProfilesToModify) {
                Profile *profile = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
                [[ProfileModel sharedInstance] setObject:nil forKey:KEY_SHORTCUT inBookmark:profile];
            }
            [[ProfileModel sharedInstance] flush];
        }
    }
    [self setString:shortcut forKey:KEY_SHORTCUT];
    [self updateShortcutTitles];
    [[ProfileModel sharedInstance] flush];
}

- (NSString*)shortcutKeyForTag:(int)tag {
    if (tag == -1) {
        return @"";
    }
    if (tag >= 0 && tag <= 25) {
        return [NSString stringWithFormat:@"%c", 'A' + tag];
    }
    if (tag >= 100 && tag <= 109) {
        return [NSString stringWithFormat:@"%c", '0' + tag - 100];
    }
    return @"";
}

- (int)shortcutTagForKey:(NSString*)key {
    const char* chars = [key UTF8String];
    if (!chars || !*chars) {
        return -1;
    }
    char c = *chars;
    if (c >= 'A' && c <= 'Z') {
        return c - 'A';
    }
    if (c >= '0' && c <= '9') {
        return 100 + c - '0';
    }
    return -1;
}

- (void)updateShortcutTitles {
    // Reset titles of all shortcuts.
    for (NSMenuItem *item in _profileShortcut.menu.itemArray) {
        NSString *theKey = [self shortcutKeyForTag:[item tag]];
        if (theKey.length) {
            // Localization unneeded
            theKey = [@"⌘⌃" stringByAppendingString:theKey];
        }
        [item setTitle:theKey];
    }

    // Add bookmark names to shortcuts that are bound.
    ProfileModel *profileModel = [ProfileModel sharedInstance];
    for (Profile *profile in [profileModel bookmarks]) {
        NSString* existingShortcut = profile[KEY_SHORTCUT];
        const int tag = [self shortcutTagForKey:existingShortcut];
        if (tag != -1) {
            const int theIndex = [_profileShortcut indexOfItemWithTag:tag];
            NSMenuItem *item = [_profileShortcut itemAtIndex:theIndex];
            // Localization unneeded
            NSString* newTitle = [NSString stringWithFormat:@"⌃⌘%@ (%@)",
                                  existingShortcut, profile[KEY_NAME]];
            [item setTitle:newTitle];
        }
    }

    NSString *theString = [self stringForKey:KEY_SHORTCUT];
    [_profileShortcut selectItemWithTag:[self shortcutTagForKey:theString]];
    [_profileShortcut sizeToFit];
}

#pragma mark - Title Components

- (void)toggleSelectedTitleComponent {
    if ([self.delegate profilePreferencesCurrentModel] == [ProfileModel sharedInstance]) {
        [self toggleSelectedTitleComponentForView:_titleSettings];
    } else {
        [self toggleSelectedTitleComponentForView:_titleSettingsForEditCurrentSession];
    }
}

- (void)toggleSelectedTitleComponentForView:(NSPopUpButton *)titleSettings {
    NSMenuItem *menuItem = [NSMenuItem castFrom:[titleSettings selectedItem]];
    if (menuItem.tag == -1) {
        // Selected a registered title function.
        NSString *uniqueIdentifier = menuItem.identifier;
        NSString *displayName = menuItem.title;
        iTermTuple<NSString *, NSString *> *tuple = [iTermTuple tupleWithObject:displayName andObject:uniqueIdentifier];
        [self setTuple:tuple forKey:KEY_TITLE_FUNC];

        [self setUnsignedInteger:iTermTitleComponentsCustom forKey:KEY_TITLE_COMPONENTS];
        [self updateSelectedTitleComponents];
        return;
    }

    const iTermTitleComponents originalValue = [self unsignedIntegerForKey:KEY_TITLE_COMPONENTS];
    const iTermTitleComponents selectedTag = (iTermTitleComponents)titleSettings.selectedItem.tag;
    NSUInteger newValue = originalValue;

    if (selectedTag == iTermTitleComponentsCustom &&
        originalValue != iTermTitleComponentsCustom) {
        newValue = iTermTitleComponentsCustom;
    } else {
        newValue &= ~iTermTitleComponentsCustom;
        newValue ^= selectedTag;
    }

    // Ensure only one of job or commandline is enabled.
    if ((newValue & iTermTitleComponentsJob) &&
        (newValue & iTermTitleComponentsCommandLine)) {
        if (menuItem.tag == iTermTitleComponentsCommandLine) {
            newValue ^= iTermTitleComponentsJob;
        } else {
            newValue ^= iTermTitleComponentsCommandLine;
        }
    }

    // AI is a name-slot winner in titleForSessionName (it out-ranks the other
    // name components), and its item lives in the same name popup, so it must be
    // part of the mutually-exclusive name group: selecting it deselects the other
    // name components and vice versa. Omitting it left both checked (AI silently
    // dropping the other name) and made switching back to a plain name impossible
    // without toggling AI off first.
    NSUInteger nameTagsMask = iTermTitleComponentsNameGroup;
    if (selectedTag & nameTagsMask) {
        // Selected a name tag. Deselect all other name tags. Toggle the selected one.
        const NSUInteger originalTitleBits = (originalValue & nameTagsMask);
        const NSUInteger toggledTitleBits = (originalTitleBits ^ selectedTag);
        const NSUInteger nonTitleBits = (newValue & ~nameTagsMask);
        const NSUInteger selectedBit = (selectedTag & toggledTitleBits);
        newValue = nonTitleBits | selectedBit;
    }

    [self setUnsignedInteger:newValue forKey:KEY_TITLE_COMPONENTS];
    [self updateSelectedTitleComponents];
}

- (iTermTuple<NSString *, NSString *> *)stringTupleForKey:(NSString *)key {
    return [iTermTuple fromPlistValue:[self objectForKey:key]];
}

- (void)setTuple:(iTermTuple<NSString *, NSString *> *)tuple forKey:(NSString *)key {
    [self setObject:tuple.plistValue forKey:key];
}

- (NSString *)titleFunctionDisplayName {
    return [[self stringTupleForKey:KEY_TITLE_FUNC] firstObject];
}

- (NSString *)titleFunctionUniqueIdentifier {
    return [[self stringTupleForKey:KEY_TITLE_FUNC] secondObject];
}

- (void)updateSelectedTitleComponents {
    if ([self.delegate profilePreferencesCurrentModel] == [ProfileModel sharedInstance]) {
        [self updateSelectedTitleComponentsForView:_titleSettings];
    } else {
        [self updateSelectedTitleComponentsForView:_titleSettingsForEditCurrentSession];
    }
}

- (void)updateSelectedTitleComponentsForView:(NSPopUpButton *)titleSettings {
    const iTermTitleComponents value = [self unsignedIntegerForKey:KEY_TITLE_COMPONENTS];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSString *currentUniqueIdentifier = self.titleFunctionUniqueIdentifier;
    NSString *customName = nil;
    for (NSMenuItem *item in titleSettings.menu.itemArray) {
        BOOL selected = !!(item.tag & value);
        if (value & iTermTitleComponentsCustom) {
            selected = [NSObject object:item.identifier isEqualToObject:currentUniqueIdentifier];
            customName = [self titleFunctionDisplayName];
        } else if (item.tag == -1) {
            selected = NO;
        }
        item.state = selected ? NSControlStateValueOn : NSControlStateValueOff;
        if (selected) {
            [parts addObject:item.title];
        }
    }

    titleSettings.title = customName ?: [iTermSessionTitleBuiltInFunction titleForSessionName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.TitlePreviewName", nil, [NSBundle mainBundle], @"Name", @"Sample session name shown in the title-format preview")
                                                                                  profileName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.TitlePreviewProfile", nil, [NSBundle mainBundle], @"Profile", @"Sample profile name shown in the title-format preview")
                                                                                          job:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.TitlePreviewJob", nil, [NSBundle mainBundle], @"Job", @"Sample job name shown in the title-format preview")
                                                                                  commandLine:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.TitlePreviewCommandLine", nil, [NSBundle mainBundle], @"Job+Args", @"Sample command line shown in the title-format preview")
                                                                                          // Localization unneeded
                                                                                          pwd:@"PWD"
                                                                                          // Localization unneeded
                                                                                          tty:@"TTY"
                                                                                         user:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.TitlePreviewUser", nil, [NSBundle mainBundle], @"User", @"Sample user name shown in the title-format preview")
                                                                                         host:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.TitlePreviewHost", nil, [NSBundle mainBundle], @"Host", @"Sample host name shown in the title-format preview")
                                                                                      aiTitle:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.TitlePreviewAI", nil, [NSBundle mainBundle], @"AI", @"Sample AI-generated name shown in the title-format preview; an abbreviation for artificial intelligence")
                                                                                homeDirectory:nil
                                                                                     tmuxPane:nil
                                                                                     iconName:NSLocalizedStringWithDefaultValue(@"ProfilesGeneral.TitlePreviewIconName", nil, [NSBundle mainBundle], @"“Shell”", @"Sample icon name shown in the title-format preview")
                                                                                   windowName:@""
                                                                               tmuxWindowName:nil
                                                                              tmuxWindowTitle:nil
                                                                                         rows:@80
                                                                                      columns:@25
                                                                                   components:value
                                                                                isWindowTitle:NO];

    [titleSettings sizeToFit];
    NSRect frame = titleSettings.frame;
    CGFloat maxWidth = frame.size.width;
    if (titleSettings == _titleSettings) {
        maxWidth = MIN(maxWidth, NSMinX(_customTitleHelp.frame) - NSMinX(frame) - 5);
    } else if (titleSettings.superview) {
        maxWidth = MIN(maxWidth, NSMaxX(titleSettings.superview.bounds) - NSMinX(frame) - 5);
    }
    frame.size.width = maxWidth;
    titleSettings.frame = frame;
}

- (IBAction)titleHelp:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"https://iterm2.com/documentation-session-title.html"]
                                       target:nil
                                        style:iTermOpenStyleTab
                                       window:self.view.window];
}

#pragma mark - NSTokenField delegate

- (NSArray *)tokenField:(NSTokenField *)tokenField
    completionsForSubstring:(NSString *)substring
               indexOfToken:(NSInteger)tokenIndex
        indexOfSelectedItem:(NSInteger *)selectedIndex {
    ProfileModel *model = [ProfileModel sharedInstance];
    NSArray *allTags = [[model allTags] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *aTag in allTags) {
        if ([aTag hasPrefix:substring]) {
            [result addObject:aTag];
        }
    }
    return result;
}

- (id)tokenField:(NSTokenField *)tokenField
    representedObjectForEditingString:(NSString *)editingString {
    return [editingString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

#pragma mark - NSTokenFieldCell delegate

- (id)tokenFieldCell:(NSTokenFieldCell *)tokenFieldCell
    representedObjectForEditingString:(NSString *)editingString {
    return [editingString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

#pragma mark - ProfileListViewDelegate

- (void)profileTableSelectionDidChange:(id)profileTable {
    [_copySettingsToProfile setEnabled:[_profiles hasSelection]];
    [_copyProfileToSession setEnabled:[_profiles hasSelection]];
}

- (void)profileTableRowSelected:(id)profileTable {
    [self changeProfile:self];
}

#pragma mark - iTermShortcutInputViewDelegate

- (void)shortcutInputView:(iTermShortcutInputView *)view didReceiveKeyPressEvent:(NSEvent *)event {
    [self setObject:view.shortcut.dictionaryValue forKey:KEY_SESSION_HOTKEY];
    [_profileDelegate profilesGeneralPreferencesSessionHotkeyDidChange];
}

#pragma mark - NSControlTextEditingDelegate

- (void)controlTextDidChange:(NSNotification *)aNotification {
    id control = [aNotification object];
    if (control == _profileNameFieldForEditCurrentSession) {
        [self sessionNameDidChange];
        if ([self boolForKey:KEY_ALLOW_TITLE_SETTING] &&
            [iTermAdvancedSettingsModel autoLockSessionNameOnEdit]) {
            [self toggleLock];
        }
        return;
    }
    if (control == _tabTitle) {
        [self tabTitleDidChange];
        return;
    }
    if (control == _windowTitle) {
        [self windowTitleDidChange];
    }
    if (control == _customCommand) {
        if ([[self stringForKey:KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeCustomShellValue]) {
            [self removeWhitespaceFromCustomCommand];
        }
    }
    [super controlTextDidChange:aNotification];
    [self updateEnabledState];
    [self updateCommandWarningImageView];
}

- (void)removeWhitespaceFromCustomCommand {
    while (1) {
        const NSRange range = [_customCommand.stringValue rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]];
        if (range.location == NSNotFound) {
            return;
        }
        _customCommand.stringValue = [_customCommand.stringValue stringByReplacingCharactersInRange:range withString:@""];
    }
}

- (void)sessionNameDidChange {
    _profileNameChangePending = YES;
    [_rateLimit performRateLimitedSelector:@selector(postUpdateSessionNameNotification)
                                  onTarget:self
                                withObject:nil];
}

- (void)tabTitleDidChange {
    NSString *value = _tabTitle.stringValue ?: @"";
    // Do this rather than updating the variable directly because tmux needs special handling.
    iTermCallMethodByIdentifier(self.scope.tab.tabID,
                                @"iterm2.set_title",
                                @{ @"title": value },
                                ^(id obj, NSError *error) { });
}

- (void)windowTitleDidChange {
    NSString *value = _windowTitle.stringValue;
    if (value.length == 0) {
        value = nil;
    }
    self.scope.tab.window.windowTitleOverrideFormat = value;
}

#pragma mark - Notifications

- (void)postUpdateSessionNameNotification {
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermProfilePreferencesUpdateSessionName object:nil];
}

- (void)updateProfileName {
    if (_profileNameChangePending) {
        [self settingChanged:_profileNameFieldForEditCurrentSession];
        _profileNameChangePending = NO;
    }
}

- (void)didRegisterSessionTitleFunc:(NSNotification *)notification {
    [self updateTitleSettingsMenu];
    [self updateSelectedTitleComponents];
}

#pragma mark - iTermImageWellDelegate

- (void)imageWellDidClick:(iTermImageWell *)imageWell {
    [self openFilePicker];
}

- (void)imageWellDidPerformDropOperation:(iTermImageWell *)imageWell filename:(NSString *)filename {
    [self loadIconWithFilename:filename];
}

@end
