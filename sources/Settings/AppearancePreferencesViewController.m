//
//  AppearancePreferencesViewController.m
//  iTerm
//
//  Created by George Nachman on 4/6/14.
//
//

#import "AppearancePreferencesViewController.h"
#import "iTermHotKeyController.h"
#import "iTermApplication.h"
#import "iTermApplicationDelegate.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermFunctionCallTextFieldDelegate.h"
#import "iTermVariableHistory.h"
#import "iTermWarning.h"
#import "PreferencePanel.h"

NSString *const iTermProcessTypeDidChangeNotification = @"iTermProcessTypeDidChangeNotification";

@interface AppearancePreferencesViewController()<NSTabViewDelegate>
@end

@implementation AppearancePreferencesViewController {
    // This is actually the tab style. See TAB_STYLE_XXX defines.
    IBOutlet NSPopUpButton *_tabStyle;
    IBOutlet NSTextField *_tabStyleLabel;

    // Tab position within window. See TAB_POSITION_XXX defines.
    IBOutlet NSPopUpButton *_tabPosition;
    IBOutlet NSTextField *_tabPositionLabel;

    IBOutlet NSPopUpButton *_statusBarPosition;
    IBOutlet NSTextField *_statusBarPositionLabel;

    IBOutlet NSButton *_perPaneStatusBars;

    // Hide tab bar when there is only one session
    IBOutlet NSButton *_hideTab;

    IBOutlet NSButton *_preserveWindowSizeWhenTabBarVisibilityChanges;
    IBOutlet NSButton *_preserveWindowSizeToKeepOnScreenWhenTabBarVisibilityChanges;

    // Remove tab number from tabs.
    IBOutlet NSButton *_hideTabNumber;

    // Tabs have close buttons?
    IBOutlet NSButton *_tabsHaveCloseButtons;

    // Hide activity indicator.
    IBOutlet NSButton *_hideActivityIndicator;

    // Show new-output indicator
    IBOutlet NSButton *_showNewOutputIndicator;

    // Show per-pane title bar with split panes.
    IBOutlet NSButton *_showPaneTitles;
    IBOutlet NSButton *_showPaneTitlesEvenIfOnlyOnePane;

    // Separate background images per pane
    IBOutlet NSButton *_separateBackgroundImages;
    
    // Hide menu bar in non-lion fullscreen.
    IBOutlet NSButton *_hideMenuBarInFullscreen;

    // Exclude from dock and cmd-tab (LSUIElement)
    IBOutlet NSButton *_uiElement;
    IBOutlet NSButton *_uiElementRequiresHotkeyWindows;

    IBOutlet NSButton *_newTabsOpenAtEndOfTabBar;

    IBOutlet NSButton *_flashTabBarInFullscreenWhenSwitchingTabs;
    IBOutlet NSButton *_showTabBarInFullscreen;

    IBOutlet NSButton *_stretchTabsToFillBar;
    IBOutlet NSButton *_scrollableSideTabBar;
    IBOutlet NSButton *_htmlTabTitles;
    IBOutlet NSButton *_showTabSwitcherWhenCyclingTabs;

    // Show window number in title bar.
    IBOutlet NSButton *_windowNumber;

    // Dim text (and non-default background colors).
    IBOutlet NSButton *_dimOnlyText;

    // Dimming amount.
    IBOutlet NSSlider *_dimmingAmount;
    IBOutlet NSTextField *_dimmingAmountLabel;

    // Dim inactive split panes.
    IBOutlet NSButton *_dimInactiveSplitPanes;

    // Dim background windows.
    IBOutlet NSButton *_dimBackgroundWindows;

    // Window border.
    IBOutlet NSButton *_showWindowBorder;

    // Hide scrollbar.
    IBOutlet NSButton *_hideScrollbar;
    IBOutlet NSButton *_hideTitleBar;

    // Disable transparency in fullscreen by default.
    IBOutlet NSButton *_disableFullscreenTransparency;

    // Draw line under title bar when the tab bar is not visible
    IBOutlet NSButton *_enableDivisionView;

    IBOutlet NSButton *_enableProxyIcon;

    IBOutlet NSTabView *_tabView;
    NSRect _desiredFrame;

    IBOutlet NSTextField *_sideMarginsLabel;
    IBOutlet NSTextField *_sideMargins;
    IBOutlet NSStepper *_sideMarginsStepper;

    IBOutlet NSTextField *_topBottomMarginsLabel;
    IBOutlet NSTextField *_topBottomMargins;
    IBOutlet NSStepper *_topBottomMarginsStepper;

    IBOutlet NSButton *_hideMenuItemIcons;

    IBOutlet NSButton *_showMenuBarItem;
    IBOutlet NSTextField *_menuBarItemString;
    iTermFunctionCallTextFieldDelegate *_menuBarItemStringDelegate;
}

- (void)awakeFromNib {
    PreferenceInfo *info;

    __weak __typeof(self) weakSelf = self;
    info = [self defineControl:_tabPosition
                           key:kPreferenceKeyTabPosition
                   relatedView:_tabPositionLabel
                          type:kPreferenceInfoTypePopup];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_statusBarPosition
                           key:kPreferenceKeyStatusBarPosition
                   relatedView:_statusBarPositionLabel
                          type:kPreferenceInfoTypePopup];
    info.onChange = ^{ [weakSelf postRefreshNotification]; };

    info = [self defineControl:_perPaneStatusBars
                           key:kPreferenceKeySeparateStatusBarsPerPane
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^{ [weakSelf postRefreshNotification]; };

    info = [self defineControl:_tabStyle
                           key:kPreferenceKeyTabStyle
                   relatedView:_tabStyleLabel
                          type:kPreferenceInfoTypePopup];
    // updateAppearance and kRefreshTerminalNotification are handled by
    // iTermApplicationDelegate's iTermPreferenceDidChangeNotification observer.
    info.hasDefaultValue = ^BOOL{
        return [weakSelf unsignedIntegerForKey:kPreferenceKeyTabStyle] == TAB_STYLE_AUTOMATIC;
    };
    [self updateNonDefaultIndicatorVisibleForInfo:info];

    info = [self defineControl:_sideMargins
                           key:kPreferenceKeySideMargins
                   relatedView:_sideMarginsLabel
                          type:kPreferenceInfoTypeIntegerTextField];
    [self associateStepper:_sideMarginsStepper withPreference:info];
    info.onChange = ^{
        [weakSelf postRefreshNotification];
    };

    info = [self defineControl:_topBottomMargins
                           key:kPreferenceKeyTopBottomMargins
                   relatedView:_topBottomMarginsLabel
                          type:kPreferenceInfoTypeIntegerTextField];
    info.onChange = ^{
        [weakSelf postRefreshNotification];
    };
    [self associateStepper:_topBottomMarginsStepper withPreference:info];

    info = [self defineControl:_hideTab
                           key:kPreferenceKeyHideTabBar
                   relatedView:nil
                          type:kPreferenceInfoTypeInvertedCheckbox];
    info.onChange = ^() {
        [weakSelf postRefreshNotification];
        [weakSelf updateHiddenAndEnabled];
    };

    [self defineControl:_preserveWindowSizeWhenTabBarVisibilityChanges
                    key:kPreferenceKeyPreserveWindowSizeWhenTabBarVisibilityChanges
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    
    info = [self defineControl:_preserveWindowSizeToKeepOnScreenWhenTabBarVisibilityChanges
                    key:kPreferenceKeyPreserveWindowSizeToKeepOnScreenWhenTabBarVisibilityChanges
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    info.shouldBeEnabled = ^BOOL {
        return [weakSelf boolForKey:kPreferenceKeyPreserveWindowSizeWhenTabBarVisibilityChanges];
    };
    [info addShouldBeEnabledDependencyOnSetting:kPreferenceKeyPreserveWindowSizeWhenTabBarVisibilityChanges
                                     controller:self];

    info = [self defineControl:_hideTabNumber
                           key:kPreferenceKeyHideTabNumber
                   relatedView:nil
                          type:kPreferenceInfoTypeInvertedCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_tabsHaveCloseButtons
                           key:kPreferenceKeyTabsHaveCloseButton
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_hideActivityIndicator
                           key:kPreferenceKeyHideTabActivityIndicator
                   relatedView:nil
                          type:kPreferenceInfoTypeInvertedCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_showNewOutputIndicator
                           key:kPreferenceKeyShowNewOutputIndicator
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_showPaneTitles
                           key:kPreferenceKeyShowPaneTitles
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_showPaneTitlesEvenIfOnlyOnePane
                           key:kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };
    info.shouldBeEnabled = ^BOOL {
        return [weakSelf boolForKey:kPreferenceKeyShowPaneTitles];
    };
    [info addShouldBeEnabledDependencyOnSetting:kPreferenceKeyShowPaneTitles controller:self];

    info = [self defineControl:_separateBackgroundImages
                           key:kPreferenceKeyPerPaneBackgroundImage
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_hideMenuBarInFullscreen
                           key:kPreferenceKeyHideMenuBarInFullscreen
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };
    
    info = [self defineControl:_uiElement
                           key:kPreferenceKeyUIElement
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.customSettingChangedHandler = ^(id sender) {
        BOOL isOn = [sender state] == NSControlStateValueOn;
        BOOL didChange = NO;
        if (isOn) {
            iTermWarningSelection selection =
                [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"Appearance.ExcludeFromDockWarning", nil, [NSBundle mainBundle], @"When iTerm2 is excluded from the dock, you can "
                                                   @"always get back to Preferences using the status "
                                                   @"bar item. Look for an iTerm2 icon on the right "
                                                   @"side of your menu bar.", @"Warning shown when the user excludes iTerm2 from the Dock and app switcher")
                                           actions:@[ NSLocalizedStringWithDefaultValue(@"Appearance.ExcludeFromDockAction", nil, [NSBundle mainBundle], @"Exclude From Dock and App Switcher", @"Button confirming exclusion of iTerm2 from the Dock and app switcher"), iTermLocalizedCancel() ]
                                        identifier:nil
                                       silenceable:kiTermWarningTypePersistent
                                            window:weakSelf.view.window];
            if (selection == kiTermWarningSelection0) {
                [weakSelf setBool:YES forKey:kPreferenceKeyUIElement];
                [weakSelf setBool:NO forKey:kPreferenceKeyHideMenuBarInFullscreen];
                didChange = YES;
            }
        } else {
            didChange = YES;
            [weakSelf setBool:NO forKey:kPreferenceKeyUIElement];
        }
        if (didChange) {
            __strong __typeof(self) strongSelf = weakSelf;
            if (strongSelf) {
                if (isOn) {
                    strongSelf->_hideMenuBarInFullscreen.state = NSControlStateValueOff;
                }
            }
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermProcessTypeDidChangeNotification
                                                            object:nil];
        [weakSelf updateControlForKey:kPreferenceKeyShowMenuBarItem];
        [weakSelf updateHiddenAndEnabled];
    };

    info = [self defineControl:_showMenuBarItem
                           key:kPreferenceKeyShowMenuBarItem
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    // While excluded from the Dock the icon is the only way back to Settings, so
    // the checkbox shows as on and can't be changed. The stored value is kept for
    // when the app is back in the Dock.
    info.onUpdate = ^BOOL{
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return NO;
        }
        const BOOL on = [strongSelf menuBarItemIsForced] || [strongSelf boolForKey:kPreferenceKeyShowMenuBarItem];
        strongSelf->_showMenuBarItem.state = on ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    };
    info.shouldBeEnabled = ^BOOL{
        return ![weakSelf menuBarItemIsForced];
    };
    info.hasDefaultValue = ^BOOL{
        return [weakSelf menuBarItemIsForced] || [weakSelf valueOfKeyEqualsDefaultValue:kPreferenceKeyShowMenuBarItem];
    };
    [info addShouldBeEnabledDependencyOnSetting:kPreferenceKeyUIElement controller:self];
    [info addShouldBeEnabledDependencyOnSetting:kPreferenceKeyUIElementRequiresHotkeys controller:self];
    [self updateValueForInfo:info];

    info = [self defineControl:_menuBarItemString
                           key:kPreferenceKeyMenuBarItemString
                   relatedView:nil
                          type:kPreferenceInfoTypeStringTextField];
    info.shouldBeEnabled = ^BOOL{
        return [weakSelf menuBarItemIsForced] || [weakSelf boolForKey:kPreferenceKeyShowMenuBarItem];
    };
    [info addShouldBeEnabledDependencyOnSetting:kPreferenceKeyUIElement controller:self];
    [info addShouldBeEnabledDependencyOnSetting:kPreferenceKeyUIElementRequiresHotkeys controller:self];
    [info addShouldBeEnabledDependencyOnSetting:kPreferenceKeyShowMenuBarItem controller:self];
    _menuBarItemStringDelegate =
        [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextApp]
                                                           passthrough:_menuBarItemString.delegate
                                                         functionsOnly:NO];
    _menuBarItemString.delegate = _menuBarItemStringDelegate;

    info = [self defineControl:_uiElementRequiresHotkeyWindows
                           key:kPreferenceKeyUIElementRequiresHotkeys
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.shouldBeEnabled = ^BOOL{
        return [weakSelf boolForKey:kPreferenceKeyUIElement];
    };
    info.observer = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermProcessTypeDidChangeNotification
                                                            object:nil];
        // Whether the menu bar icon checkbox is forced on depends on this setting.
        [weakSelf updateControlForKey:kPreferenceKeyShowMenuBarItem];
        [weakSelf updateHiddenAndEnabled];
    };

    info = [self defineControl:_flashTabBarInFullscreenWhenSwitchingTabs
                    key:kPreferenceKeyFlashTabBarInFullscreen
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kRefreshTerminalNotification object:nil];
    };

    [self updateHiddenAndEnabled];

    [self defineControl:_newTabsOpenAtEndOfTabBar
                    key:kPreferenceKeyNewTabsOpenAtEndOfTabBar
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_showTabBarInFullscreen
                           key:kPreferenceKeyShowFullscreenTabBar
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() {
        [[NSNotificationCenter defaultCenter] postNotificationName:kShowFullscreenTabsSettingDidChange
                                                            object:nil];
    };

    // With “…but only if all windows are hotkey windows” on, whether the menu bar icon is forced
    // changes as ordinary windows open and close.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(isUIElementDidChange:)
                                                 name:iTermApplicationIsUIElementDidChange
                                               object:nil];

    // There's a menu item to change this setting. We want the control to reflect it.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(showFullscreenTabsSettingDidChange:)
                                                 name:kShowFullscreenTabsSettingDidChange
                                               object:nil];

    info = [self defineControl:_stretchTabsToFillBar
                           key:kPreferenceKeyStretchTabsToFillBar
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_scrollableSideTabBar
                           key:kPreferenceKeyScrollableSideTabBar
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_htmlTabTitles
                           key:kPreferenceKeyHTMLTabTitles
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    [self defineControl:_showTabSwitcherWhenCyclingTabs
                    key:kPreferenceKeyShowTabSwitcherWhenCyclingTabs
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_windowNumber
                           key:kPreferenceKeyShowWindowNumber
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postUpdateLabelsNotification]; };

    info = [self defineControl:_dimOnlyText
                           key:kPreferenceKeyDimOnlyText
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_dimmingAmount
                           key:kPreferenceKeyDimmingAmount
                   relatedView:_dimmingAmountLabel
                          type:kPreferenceInfoTypeSlider];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_dimInactiveSplitPanes
                           key:kPreferenceKeyDimInactiveSplitPanes
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_dimBackgroundWindows
                           key:kPreferenceKeyDimBackgroundWindows
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_showWindowBorder
                           key:kPreferenceKeyShowWindowBorder
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    [self defineControl:_hideTitleBar
                    key:kPreferenceKeyHideTitleBar
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_hideScrollbar
                           key:kPreferenceKeyHideScrollbar
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_disableFullscreenTransparency
                           key:kPreferenceKeyDisableFullscreenTransparencyByDefault
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };
    info.shouldBeEnabled = ^BOOL{
        return ![iTermPreferences boolForKey:kPreferenceKeyLionStyleFullscreen];
    };
    [info addShouldBeEnabledDependencyOnSetting:kPreferenceKeyLionStyleFullscreen controller:self];

    info = [self defineControl:_enableDivisionView
                           key:kPreferenceKeyEnableDivisionView
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_enableProxyIcon
                           key:kPreferenceKeyEnableProxyIcon
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [weakSelf postRefreshNotification]; };

    info = [self defineControl:_hideMenuItemIcons
                           key:kPreferenceKeyMenuActionImages
                   relatedView:nil
                          type:kPreferenceInfoTypeInvertedCheckbox];
    if (@available(macOS 26, *)) {} else {
        _hideMenuItemIcons.enabled = NO;
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// With UIElementRequiresHotkeys on, the effective UI-element state decides, so the checkbox
// changes as ordinary windows open and close, as the menu bar icon does.
- (BOOL)menuBarItemIsForced {
    return [AppearancePreferencesViewController menuBarItemIsForcedWhenExcludedFromDock:[self boolForKey:kPreferenceKeyUIElement]
                                                       onlyIfAllWindowsAreHotkeyWindows:[self boolForKey:kPreferenceKeyUIElementRequiresHotkeys]
                                                                      currentlyUIElement:[[iTermApplication sharedApplication] isUIElement]
                                                                          statusBarIcon:[iTermAdvancedSettingsModel statusBarIcon]];
}

+ (BOOL)menuBarItemIsForcedWhenExcludedFromDock:(BOOL)excludedFromDock
               onlyIfAllWindowsAreHotkeyWindows:(BOOL)onlyIfAllWindowsAreHotkeyWindows
                             currentlyUIElement:(BOOL)currentlyUIElement
                                  statusBarIcon:(BOOL)statusBarIcon {
    if (!excludedFromDock || !statusBarIcon) {
        return NO;
    }
    // When exclusion applies only while every window is a hotkey window, iTerm2 is in the Dock
    // whenever an ordinary window is open, and then the saved setting decides whether there is a
    // menu bar icon, so it must stay changeable. While only hotkey windows are open it is out of
    // the Dock and the icon is shown regardless, as the only way back to Settings.
    if (onlyIfAllWindowsAreHotkeyWindows) {
        return currentlyUIElement;
    }
    return YES;
}

- (void)isUIElementDidChange:(NSNotification *)notification {
    [self updateControlForKey:kPreferenceKeyShowMenuBarItem];
    [self updateEnabledState];
}

- (void)postUpdateLabelsNotification {
    [[NSNotificationCenter defaultCenter] postNotificationName:kUpdateLabelsNotification
                                                        object:nil
                                                      userInfo:nil];
}

- (void)showFullscreenTabsSettingDidChange:(NSNotification *)notification {
    _showTabBarInFullscreen.state =
        [iTermPreferences boolForKey:kPreferenceKeyShowFullscreenTabBar] ? NSControlStateValueOn : NSControlStateValueOff;
    [self updateHiddenAndEnabled];
}

- (void)updateHiddenAndEnabled {
    // Enable flashing tabs in fullscreen when it's possible for the tab bar in fullscreen to be
    // hidden: either it's not always visible or it's hidden when there's a single tab. The single-
    // tab case is relevant when going from two tabs to one, which could be considered a "switch".
    _flashTabBarInFullscreenWhenSwitchingTabs.enabled =
        (![iTermPreferences boolForKey:kPreferenceKeyShowFullscreenTabBar] ||
         [iTermPreferences boolForKey:kPreferenceKeyHideTabBar]);

    // Can't preserve size if you can't hide the tab bar.
    _preserveWindowSizeWhenTabBarVisibilityChanges.enabled = (_hideTab.state != NSControlStateValueOn);
    [self updateEnabledState];

    _hideMenuBarInFullscreen.enabled = (![self boolForKey:kPreferenceKeyUIElement] ||
                                        [self boolForKey:kPreferenceKeyUIElementRequiresHotkeys]);
}

- (NSTabView *)tabView {
    return _tabView;
}

- (CGFloat)minimumWidth {
    return 374;
}

@end
