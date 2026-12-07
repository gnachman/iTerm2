//
//  PointerPreferencesViewController.m
//  iTerm
//
//  Created by George Nachman on 4/7/14.
//
//

#import "PointerPreferencesViewController.h"
#import "iTerm2SharedARC-Swift.h"
#import "PreferencePanel.h"

NSString *const kPointerPrefsChangedNotification = @"kPointerPrefsChangedNotification";
NSString *const kPointerPrefsSemanticHistoryEnabledChangedNotification = @"kPointerPrefsSemanticHistoryEnabledChangedNotification";

@implementation PointerPreferencesViewController {
    IBOutlet NSTabView *_tabView;

    // Cmd-click to launch url.
    IBOutlet NSButton *_cmdSelection;

    // Control-click doesn't open the context menu, is mouse-reported as right click.
    IBOutlet NSButton *_controlLeftClickActsLikeRightClick;
    IBOutlet NSButton *_rightClickActsLikeRightClick;

    // Opt-click moves cursor.
    IBOutlet NSButton *_optionClickMovesCursor;

    // Three finger click emulates middle button.
    IBOutlet NSButton *_threeFingerEmulatesMiddle;

    // Focus follows mouse.
    IBOutlet NSButton *_focusFollowsMouse;
    IBOutlet NSButton *_focusFollowsMouseIncludingSubviews;

    // Focus on right or middle click
    IBOutlet NSButton *_focusOnRightOrMiddleClick;

    IBOutlet NSButton *_reportHorizontalScrollEvents;

    IBOutlet NSPopUpButton *_quickLookHoverMode;

    // Settings > Pointer > General, defined by PointerGeneralPage. The outlets above are found by
    // name from its nodes.
    iTermSettingsLegacyPageHost *_generalPage;
}

- (void)awakeFromNib {
    _generalPage = [[iTermSettingsLegacyPageHost alloc] initWithPageIdentifier:@"pointer.general"
                                                                     container:self];
    [_generalPage bind];
}

- (IBAction)configureQuickLook:(id)sender {
    [_generalPage performActionForNodeWithIdentifier:@"configureQuickLook"];
}

- (NSTabView *)tabView {
    return _tabView;
}

- (CGFloat)minimumWidth {
    return 186;
}

@end
