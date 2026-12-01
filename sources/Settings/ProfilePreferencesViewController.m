//
//  ProfilePreferencesViewController.m
//  iTerm
//
//  Created by George Nachman on 4/8/14.
//
//

#import "BulkCopyProfilePreferencesWindowController.h"
#import "DebugLogging.h"
#import "ITAddressBookMgr.h"
#import "NSArray+iTerm.h"
#import "NSDictionary+Profile.h"
#import "NSDictionary+iTerm.h"
#import "NSJSONSerialization+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSView+iTerm.h"
#import "PreferencePanel.h"
#import "ProfileListView.h"
#import "ProfileModelWrapper.h"
#import "ProfilePreferencesViewController.h"

#import "iTermCorruptApplicationAlert.h"
#import "ProfilesAdvancedPreferencesViewController.h"
#import "ProfilesColorsPreferencesViewController.h"
#import "ProfilesGeneralPreferencesViewController.h"
#import "ProfilesKeysPreferencesViewController.h"
#import "ProfilesSessionPreferencesViewController.h"
#import "ProfilesTerminalPreferencesViewController.h"
#import "ProfilesTextPreferencesViewController.h"
#import "ProfilesWindowPreferencesViewController.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermController.h"
#import "iTermDynamicProfileManager.h"
#import "iTermFlippedView.h"
#import "iTermProfilePreferences.h"
#import "iTermProfilePreferencesTabViewWrapperView.h"
#import "iTermSavePanel.h"
#import "iTermSizeRememberingView.h"
#import "iTermUserDefaults.h"
#import "iTermVariableScope.h"
#import "iTermWarning.h"

@interface NSWindow(LazyHacks)
- (void)safeMakeFirstResponder:(id)view;
@end

@implementation NSWindow(LazyHacks)

- (void)safeMakeFirstResponder:(NSView *)view {
    if (view.window == self) {
        [self makeFirstResponder:view];
    }
}

@end

static const CGFloat kExtraMarginBetweenWindowBottomAndTabViewForEditCurrentSessionMode = 7;
static const CGFloat kSideMarginsWithinInnerTabView = 11;
NSString *const kProfileSessionNameDidEndEditing = @"kProfileSessionNameDidEndEditing";
NSString *const kProfileSessionHotkeyDidChange = @"kProfileSessionHotkeyDidChange";

@interface ProfilePreferencesViewController () <
    iTermProfilePreferencesBaseViewControllerDelegate,
    NSTabViewDelegate,
    ProfileListViewDelegate,
    ProfilesGeneralPreferencesViewControllerDelegate>
@end

@implementation ProfilePreferencesViewController {
    IBOutlet ProfileListView *_profilesListView;

    // Other actions… under list of profiles in prefs>profiles.
    IBOutlet NSPopUpButton *_otherActionsPopup;

    // Tab view for profiles (general/colors/text/window/terminal/session/keys/advanced)
    IBOutlet NSTabView *_tabView;
    IBOutlet iTermProfilePreferencesTabViewWrapperView *_tabViewWrapperView;

    // Minus under table view to delete the selected profile.
    IBOutlet NSButton *_removeProfileButton;

    // Plus under table view to add a new profile.
    IBOutlet NSButton *_addProfileButton;

    // < Tags button
    IBOutlet NSButton *_toggleTagsButton;

    // Copy current (divorced) settings to profile.
    IBOutlet NSButton *_copyToProfileButton;

    // General tab view controller
    IBOutlet ProfilesGeneralPreferencesViewController *_generalViewController;

    IBOutlet NSTabViewItem *_generalTab;
    IBOutlet NSTabViewItem *_colorsTab;
    IBOutlet NSTabViewItem *_textTab;
    IBOutlet NSTabViewItem *_windowTab;
    IBOutlet NSTabViewItem *_terminalTab;
    IBOutlet NSTabViewItem *_webTab;
    IBOutlet NSTabViewItem *_sessionTab;
    IBOutlet NSTabViewItem *_keysTab;
    IBOutlet NSTabViewItem *_advancedTab;

    // Colors tab view controller
    IBOutlet ProfilesColorsPreferencesViewController *_colorsViewController;

    // Text tab view controller
    IBOutlet ProfilesTextPreferencesViewController *_textViewController;

    // Window tab view controller
    IBOutlet ProfilesWindowPreferencesViewController *_windowViewController;

    // Terminal tab view controller
    IBOutlet ProfilesTerminalPreferencesViewController *_terminalViewController;

    // Sessions tab view controller
    IBOutlet ProfilesSessionPreferencesViewController *_sessionViewController;

    // Keys tab view controller
    IBOutlet ProfilesKeysPreferencesViewController *_keysViewController;

    // Advanced tab view controller
    IBOutlet ProfilesAdvancedPreferencesViewController *_advancedViewController;

    // Web tab view controller
    IBOutlet ProfilesWebPreferencesViewController *_webViewController;

    IBOutlet NSView *_noProfileSelectedView;

    CGFloat _minWidth;

    // What the buttons and menu under the profile list do (shared with the new Settings window).
    iTermProfileListActions *_actions;
    NSRect _desiredFrame;
    BOOL _needsWarning;
    BOOL _initialized;
}

- (instancetype)init {
    self = [super init];
    if (self) {

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(reloadProfiles)
                                                     name:kReloadAllProfiles
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(sessionProfileDidChange:)
                                                     name:kSessionProfileDidChange
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(profileWasDeleted:)
                                                     name:kProfileWasDeletedNotification
                                                   object:nil];
    }
    return self;
}

- (void)warnAboutCorruptNib {
    iTermShowCorruptApplicationAlert(nil);
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _profilesListView.delegate = nil;
}

#pragma mark - iTermPreferencesBaseViewController

- (void)setPreferencePanel:(NSWindowController<iTermPreferencePanelSizing> *)preferencePanel {
    for (iTermPreferencesBaseViewController *viewController in [self tabViewControllers]) {
        viewController.preferencePanel = preferencePanel;
    }
    [super setPreferencePanel:preferencePanel];
}

- (void)windowWillClose {
    [_profilesListView unlockSelection];
}

#pragma mark - NSViewController

- (NSArray *)tabViewTuples {
    NSArray *tuples = @[ @[ _generalTab, _generalViewController.view ?: [NSNull null] ],
                         @[ _colorsTab, _colorsViewController.view ?: [NSNull null] ],
                         @[ _textTab, _textViewController.view ?: [NSNull null] ],
                         @[ _webTab, _webViewController.view ?: [NSNull null] ],
                         @[ _windowTab, _windowViewController.view ?: [NSNull null] ],
                         @[ _terminalTab, _terminalViewController.view ?: [NSNull null] ],
                         @[ _sessionTab, _sessionViewController.view ?: [NSNull null] ],
                         @[ _keysTab, _keysViewController.view ?: [NSNull null] ],
                         @[ _advancedTab, _advancedViewController.view ?: [NSNull null] ] ];
    NSArray *filtered = [tuples filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSArray *tuple, NSDictionary *bindings) {
        return ![tuple containsObject:[NSNull null]];
    }]];
    if (filtered.count < tuples.count) {
        [self warnAboutCorruptNib];
    }
    return filtered;
}

- (NSArray *)tabViewControllerTuples {
    NSArray *tuples = @[ @[ _generalTab, _generalViewController ?: [NSNull null] ],
                         @[ _colorsTab, _colorsViewController ?: [NSNull null] ],
                         @[ _textTab, _textViewController ?: [NSNull null] ],
                         @[ _webTab, _webViewController ?: [NSNull null] ],
                         @[ _windowTab, _windowViewController ?: [NSNull null] ],
                         @[ _terminalTab, _terminalViewController ?: [NSNull null] ],
                         @[ _sessionTab, _sessionViewController ?: [NSNull null] ],
                         @[ _keysTab, _keysViewController ?: [NSNull null] ],
                         @[ _advancedTab, _advancedViewController ?: [NSNull null] ] ];
    NSArray *filtered = [tuples filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSArray *tuple, NSDictionary *bindings) {
        return ![tuple containsObject:[NSNull null]];
    }]];
    if (filtered.count < tuples.count) {
        [self warnAboutCorruptNib];
    }
    return filtered;
}

- (void)awakeFromNib {
    [_profilesListView setUnderlyingDatasource:[_delegate profilePreferencesModel]];

    Profile *profile = [self selectedProfile];
    if (profile) {
        _tabView.hidden = NO;
        [_otherActionsPopup setEnabled:NO];
    } else {
        [_otherActionsPopup setEnabled:YES];
        _tabView.hidden = YES;
        [_removeProfileButton setEnabled:NO];
    }
    _noProfileSelectedView.hidden = !_tabView.hidden;
    [self refresh];

    if (!profile && [_profilesListView numberOfRows]) {
        [_profilesListView selectRowIndex:0];
    }

    NSArray *tabViewTuples = [self tabViewTuples];
    for (NSArray *tuple in tabViewTuples) {
        NSTabViewItem *tabViewItem = tuple[0];
        NSView *view = tuple[1];

        // Maximum allowed height for a tab view item. Taller ones get a scroll view.
        static const CGFloat kMaxHeight = 492;
        if (view.frame.size.height > kMaxHeight) {
            // If the view is too tall, wrap it in a scroll view.
            NSRect theFrame = NSMakeRect(0, 0, view.frame.size.width, kMaxHeight);
            iTermSizeRememberingView *sizeRememberingView =
                [[iTermSizeRememberingView alloc] initWithFrame:theFrame];
            sizeRememberingView.autoresizingMask = (NSViewWidthSizable | NSViewHeightSizable);
            sizeRememberingView.autoresizesSubviews = YES;
            NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:theFrame];
            scrollView.autoresizingMask = (NSViewWidthSizable | NSViewHeightSizable);
            scrollView.drawsBackground = NO;
            scrollView.hasVerticalScroller = YES;
            scrollView.hasHorizontalScroller = NO;

            iTermFlippedView *flippedView =
                [[iTermFlippedView alloc] initWithFrame:view.bounds];
            [flippedView addSubview:view];
            [flippedView flipSubviews];

            NSScroller *verticalScroller = [scrollView verticalScroller];
            CGFloat scrollbarWidth = NSWidth([verticalScroller frame]);
            flippedView.frame = NSMakeRect(flippedView.frame.origin.x, flippedView.frame.origin.y, view.frame.size.width - scrollbarWidth, flippedView.frame.size.height);

            [scrollView setDocumentView:flippedView];
            [sizeRememberingView addSubview:scrollView];

            [tabViewItem setView:sizeRememberingView];
        } else {
            // Replace the filler view with the real one which isn't in the view
            // hierarchy in the .xib file which was done to make it easier for
            // views' sizes to differ.
            [tabViewItem setView:view];
        }
    }
    _initialized = YES;
    [self refreshWithSideEffects:NO];
}

#pragma mark - APIs

- (void)refreshWithSideEffects:(BOOL)sideEffects {
    Profile *profile = [self selectedProfile];
    if (!profile) {
        return;
    }

    [self updateSubviewsForProfile:profile];
    [self reloadData];
    for (iTermProfilePreferencesBaseViewController *vc in self.tabViewControllers) {
        [vc updateBrowserSpecific];
    }
    if (sideEffects) {
        [[NSNotificationCenter defaultCenter] postNotificationName:kPreferencePanelDidUpdateProfileFields
                                                            object:nil
                                                          userInfo:nil];
    }
}

- (void)refresh {
    [self refreshWithSideEffects:YES];
}

- (void)layoutSubviewsForEditCurrentSessionMode {
    (void)[_generalViewController setVisibilityForTerminalEnclosures:YES
                                                   browserEnclosures:YES
                                                hiddenModeEnclosures:YES
                                            sharedProfilesEnclosures:YES
                                                         tabViewItem:_generalTab];
    [_generalViewController.internalState removeAllObjects];

    _profilesListView.hidden = YES;
    _otherActionsPopup.hidden = YES;
    _addProfileButton.hidden = YES;
    _removeProfileButton.hidden = YES;
    _copyToProfileButton.hidden = NO;
    _toggleTagsButton.hidden = YES;
    [_generalViewController layoutSubviewsForEditCurrentSessionMode];
    _generalTab.view = _generalViewController.view;
    [_windowViewController layoutSubviewsForEditCurrentSessionMode];
    [_sessionViewController layoutSubviewsForEditCurrentSessionMode];
    [_terminalViewController layoutSubviewsForEditCurrentSessionMode];
    [_advancedViewController layoutSubviewsForEditCurrentSessionMode];
    [_keysViewController layoutSubviewsForEditCurrentSessionMode];
    NSRect newFrame = _tabViewWrapperView.superview.bounds;
    newFrame.size.width -= 13;

    newFrame.size.height -= kExtraMarginBetweenWindowBottomAndTabViewForEditCurrentSessionMode;
    newFrame.origin.y += kExtraMarginBetweenWindowBottomAndTabViewForEditCurrentSessionMode;

    _tabViewWrapperView.frame = newFrame;
}

- (void)didLayoutSubviewsForEditCurrentSessionMode {
    [self updateEnclosureVisibilityForProfile:self.selectedProfile];
}

- (void)selectGuid:(NSString *)guid {
    [_profilesListView selectRowByGuid:guid];
}

- (void)selectFirstProfileIfNecessary {
    if (![_profilesListView selectedGuid] && [_profilesListView numberOfRows]) {
        [_profilesListView selectRowIndex:0];
    }
}

- (Profile *)selectedProfile {
    NSString *guid = [_profilesListView selectedGuid];
    ProfileModel *model = [_delegate profilePreferencesModel];
    return [model bookmarkWithGuid:guid];
}

- (NSSize)size {
    return _tabView.frame.size;
}

- (void)selectGeneralTab {
    [_tabView selectTabViewItem:_generalTab];
}

- (void)reloadProfileInProfileViewControllers {
    [[self tabViewControllers] makeObjectsPerformSelector:@selector(reloadProfile)];
}

- (void)openToProfileWithGuidAndEditHotKey:(NSString *)guid
                                     scope:(iTermVariableScope<iTermSessionScope> *)scope {
    self.scope = scope;
    [_profilesListView reloadData];
    if ([[self selectedProfile][KEY_GUID] isEqualToString:guid]) {
        [self reloadProfileInProfileViewControllers];
    } else {
        [self selectGuid:guid];
    }
    if (!self.view.window.attachedSheet) {
        [_tabView selectTabViewItem:_keysTab];
        [_keysViewController openHotKeyPanel:nil];
    }
}

- (void)openToProfileWithGuid:(NSString *)guid {
    self.scope = nil;
    [_profilesListView reloadData];
    if ([[self selectedProfile][KEY_GUID] isEqualToString:guid]) {
        [self reloadProfileInProfileViewControllers];
    } else {
        [self selectGuid:guid];
    }
}

- (void)selectDefaultProfile {
    NSString *guid = [[[ProfileModel sharedInstance] defaultProfile] objectForKey:KEY_GUID];
    if (guid) {
        [self openToProfileWithGuid:guid];
    }
}

- (void)selectDefaultBrowserProfile {
    NSString *guid = [[ProfileModel sharedInstance] defaultBrowserProfile][KEY_GUID];
    if (guid) {
        [self openToProfileWithGuid:guid];
    }
}

- (void)openToProfileWithGuid:(NSString *)guid
andEditComponentWithIdentifier:(NSString *)identifier
                        scope:(iTermVariableScope<iTermSessionScope> *)scope {
    self.scope = scope;
    [_profilesListView reloadData];
    if ([[self selectedProfile][KEY_GUID] isEqualToString:guid]) {
        [self reloadProfileInProfileViewControllers];
    } else {
        [self selectGuid:guid];
    }
    if (!self.view.window.attachedSheet) {
        [_tabView selectTabViewItem:_sessionTab];
        [_sessionViewController configureStatusBarComponentWithIdentifier:identifier];
    }
}

- (void)openToProfileWithGuid:(NSString *)guid
             selectGeneralTab:(BOOL)selectGeneralTab
                        scope:(iTermVariableScope<iTermSessionScope> *)scope {
    self.scope = scope;
    [_profilesListView reloadData];
    if ([[self selectedProfile][KEY_GUID] isEqualToString:guid]) {
        [self reloadProfileInProfileViewControllers];
    } else {
        [self selectGuid:guid];
    }
    if (selectGeneralTab && !self.view.window.attachedSheet) {
        [_tabView selectTabViewItem:_generalTab];
    }
    // Use safeMakeFirstResponder in case the profile name is not visible at the time it is called.
    // Prevents an annoying message threatening a crash that never comes.
    [self.view.window performSelector:@selector(safeMakeFirstResponder:)
                           withObject:_generalViewController.profileNameFieldForEditCurrentSession
                           afterDelay:0];
}

- (void)resizeWindowForCurrentTabAnimated:(BOOL)animated {
    [self resizeWindowForTabViewItem:_tabView.selectedTabViewItem animated:animated];
}

#if ITERM_DEBUG
- (void)debugCheckControlTruncationWithTopLabel:(NSString *)topLabel
                                         window:(NSWindow *)window {
    [self selectFirstProfileIfNecessary];
    // Detach the delegate so tab selection doesn't trigger an animated resize.
    id<NSTabViewDelegate> savedDelegate = _tabView.delegate;
    _tabView.delegate = nil;
    NSTabViewItem *savedSelection = _tabView.selectedTabViewItem;
    for (NSTabViewItem *item in [_tabView.tabViewItems copy]) {
        [_tabView selectTabViewItem:item];
        [self resizeWindowForCurrentTabAnimated:NO];
        [window layoutIfNeeded];
        NSString *subLabel = item.label ?: @"?";
        [iTermSettingsTruncationChecker check:(item.view ?: self.view)
                                         path:@[topLabel, subLabel]];
    }
    if (savedSelection) {
        [_tabView selectTabViewItem:savedSelection];
    }
    _tabView.delegate = savedDelegate;
}
#endif

#pragma mark - ProfileListViewDelegate

- (void)profileTableSelectionDidChange:(id)profileTable {
    [[self tabViewControllers] makeObjectsPerformSelector:@selector(willReloadProfile)];
    Profile *profile = [self selectedProfile];
    BOOL hasSelection = (profile != nil);

    _tabView.hidden = !hasSelection;
    _noProfileSelectedView.hidden = !_tabView.hidden;
    _otherActionsPopup.enabled = hasSelection;
    _removeProfileButton.enabled = hasSelection && [_profilesListView numberOfRows] > 1;

    [self updateSubviewsForProfile:profile];
    if (!_tabView.isHidden) {
        [[NSNotificationCenter defaultCenter] postNotificationName:kPreferencePanelDidUpdateProfileFields
                                                            object:nil
                                                          userInfo:nil];
    }

    [self reloadProfileInProfileViewControllers];
}

- (void)profileTableRowSelected:(id)profileTable {
    // Do nothing on double click.
}

- (NSMenu*)profileTable:(id)profileTable menuForEvent:(NSEvent*)theEvent {
    return nil;
}

- (void)profileTableFilterDidChange:(ProfileListView*)profileListView {
    _addProfileButton.enabled = ![_profilesListView searchFieldHasText];
}

- (void)profileTableTagsVisibilityDidChange:(ProfileListView *)profileListView {
    [_toggleTagsButton setTitle:profileListView.tagsVisible ? NSLocalizedStringWithDefaultValue(@"ProfilePreferences.HideTags", nil, [NSBundle mainBundle], @"< Tags", @"Button title to hide the tags list") : NSLocalizedStringWithDefaultValue(@"ProfilePreferences.ShowTags", nil, [NSBundle mainBundle], @"Tags >", @"Button title to show the tags list")];
}

#pragma mark - Private

- (NSArray<iTermProfilePreferencesBaseViewController *> *)tabViewControllers {
    NSArray *vcs = @[ _generalViewController ?: [NSNull null],
                      _colorsViewController ?: [NSNull null],
                      _textViewController ?: [NSNull null],
                      _webViewController ?: [NSNull null],
                      _windowViewController ?: [NSNull null],
                      _terminalViewController ?: [NSNull null],
                      _sessionViewController ?: [NSNull null],
                      _keysViewController ?: [NSNull null],
                      _advancedViewController ?: [NSNull null] ];
    NSArray *filtered = [vcs arrayByRemovingNulls];
    if (filtered.count < vcs.count) {
        [self warnAboutCorruptNib];
    }
    return filtered;
}

- (BOOL)hasViewController:(iTermProfilePreferencesBaseViewController *)viewController {
    return [self.tabViewControllers containsObject:viewController];
}

- (id<iTermSearchableViewController>)viewControllerWithOwnerIdentifier:(NSString *)ownerIdentifier {
    return [[self tabViewControllers] it_objectPassingTest:^BOOL(id<iTermSearchableViewController> vc, NSUInteger index, BOOL *stop) {
        return [vc.documentOwnerIdentifier isEqualToString:ownerIdentifier];
    }];
}

- (void)updateSubviewsForProfile:(Profile *)profile {
    ProfileModel *model = [_delegate profilePreferencesModel];
    if ([model numberOfBookmarks] < 2 || !profile) {
        _removeProfileButton.enabled = NO;
    } else {
        _removeProfileButton.enabled = [[_profilesListView selectedGuids] count] < [model numberOfBookmarks];
    }
    _tabView.hidden = !profile;
    _noProfileSelectedView.hidden = !_tabView.hidden;
    _otherActionsPopup.enabled = (profile != nil);
    if (_initialized) {
        [self updateEnclosureVisibilityForProfile:profile];
    }
}

- (ProfileType)profileType {
    Profile *profile = [self selectedProfile];
    return [Profile profileTypeForCustomCommand:profile[KEY_CUSTOM_COMMAND]];
}

- (void)updateEnclosureVisibilityForProfile:(Profile *)profile {
    const BOOL browserMode = [Profile profileTypeForCustomCommand:profile[KEY_CUSTOM_COMMAND]] == ProfileTypeBrowser;
    const BOOL profileIsShared = [[ProfileModel sharedInstance] bookmarkWithGuid:profile[KEY_GUID]] != nil;
    NSInteger i = 0;
    for (NSArray *tuple in [self tabViewControllerTuples]) {
        NSTabViewItem *tabViewItem = tuple[0];
        iTermProfilePreferencesBaseViewController *vc = tuple[1];
        const BOOL wantTab = [vc setVisibilityForTerminalEnclosures:!browserMode
                                                  browserEnclosures:browserMode
                                               hiddenModeEnclosures:[iTermAdvancedSettingsModel browserProfiles]
                                           sharedProfilesEnclosures:profileIsShared
                                                        tabViewItem:tabViewItem];
        const BOOL haveTab = [_tabView.tabViewItems containsObject:tabViewItem];
        if (wantTab) {
            if (!haveTab) {
                [_tabView insertTabViewItem:tabViewItem atIndex:i];
            }
            i += 1;
        } else {
            if (haveTab) {
                [_tabView removeTabViewItem:tabViewItem];
            }
        }
    }
}

- (void)reloadData {
    [_profilesListView reloadData];
}

- (void)resizeWindowForTabViewItem:(NSTabViewItem *)tabViewItem animated:(BOOL)animated {
    iTermSizeRememberingView *theView = [iTermSizeRememberingView castFrom:[tabViewItem view]];
    if (theView) {
        [self resizeWindowForView:theView animated:animated];
    } else {
        DLog(@"%@ is %@", tabViewItem.identifier, tabViewItem.view);
    }
}

- (void)resizeWindowForView:(iTermSizeRememberingView *)theView animated:(BOOL)animated {
    // The window's size includes all space around the tab view, plus the tab view.
    // These variables hold the space on each side of the tab view.
    CGFloat spaceAbove = 0;
    CGFloat spaceBelow = 0;
    CGFloat spaceLeft = 0;

    // Compute the size of the tab view item.
    CGSize tabViewSize;
    CGFloat preferredWidth = kSideMarginsWithinInnerTabView + theView.originalSize.width + kSideMarginsWithinInnerTabView;
    const CGFloat kTabViewMinWidth = 579;
    tabViewSize.width = MAX(kTabViewMinWidth, preferredWidth);
    tabViewSize.height = theView.originalSize.height;

    // Compute left margin
    const CGFloat kSideMarginBetweenWindowAndTabView = 9;
    if (_profilesListView.isHidden) {
      spaceLeft = kSideMarginBetweenWindowAndTabView;
    } else {
      // Leave space the for the profiles list view on the left.
      spaceLeft = NSMaxX(_profilesListView.frame) + kSideMarginBetweenWindowAndTabView;
    }

    // Add space for legacy scroller if needed
    CGFloat spaceRight = kSideMarginBetweenWindowAndTabView;
    if ([NSScroller preferredScrollerStyle] == NSScrollerStyleLegacy) {
        spaceRight += [NSScroller scrollerWidthForControlSize:NSControlSizeRegular
                                                scrollerStyle:NSScrollerStyleLegacy];
    }

    // Other margins are easy.
    const CGFloat kDistanceFromContentTopToTabViewItemTop = 36;
    const CGFloat kDistanceFromContentBottomToWindowBottom = 16;
    spaceAbove = kDistanceFromContentTopToTabViewItemTop;
    spaceBelow = kDistanceFromContentBottomToWindowBottom;
    if (_profilesListView.isHidden) {
        spaceBelow += kExtraMarginBetweenWindowBottomAndTabViewForEditCurrentSessionMode;
    }

    // Compute the size of the content within the window.
    NSSize contentSize = NSMakeSize(spaceLeft + tabViewSize.width + spaceRight,
                                    spaceAbove + tabViewSize.height + spaceBelow);

    // Compute a window frame with the new size that preserves the top left coordinate.
    NSWindow *window = self.view.window;
    NSPoint windowTopLeft = NSMakePoint(NSMinX(window.frame), NSMaxY(window.frame));
    NSRect frame = [window frameRectForContentRect:NSMakeRect(windowTopLeft.x, 0, contentSize.width, contentSize.height)];
    frame.origin.y = windowTopLeft.y - frame.size.height;
    frame.size.width = MAX([self.preferencePanel preferencePanelMinimumWidth] ?: iTermPreferencePanelGetWindowMinimumWidth(NO),
                           frame.size.width);

    if (NSEqualRects(_desiredFrame, frame)) {
        return;
    }
    if (!animated) {
        _desiredFrame = NSZeroRect;
        [window setFrame:frame display:YES];
        return;
    }

    // Animated
    _desiredFrame = frame;
    NSTimeInterval duration = [window animationResizeTime:frame];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = duration;
        [window.animator setFrame:frame display:YES];
    } completionHandler:^{
        self->_desiredFrame = NSZeroRect;
        NSRect rect = frame;
        rect.size.width += 1;
        [window setFrame:rect display:YES];
        rect.size.width -= 1;
        [window setFrame:rect display:YES];
    }];
}

- (void)invalidateSavedSize {
    _desiredFrame = NSZeroRect;
}

#pragma mark - Actions

- (iTermProfileListActions *)actions {
    if (!_actions) {
        __weak __typeof(self) weakSelf = self;
        _actions = [[iTermProfileListActions alloc] initWithModel:[_delegate profilePreferencesModel]
                                                         listView:_profilesListView
                                                           window:^NSWindow * _Nullable{
            return weakSelf.view.window;
        }];
    }
    return _actions;
}

- (IBAction)removeProfile:(id)sender {
    [self.actions removeProfile];
}

- (void)profileWasDeleted:(NSNotification *)notification {
    DLog(@"A profile was deleted.");
    if ([_profilesListView selectedRow] == -1) {
        [_profilesListView selectRowIndex:0];
    }
    // If a profile was deleted, update the shortcut titles that might refer to it.
    [_generalViewController updateShortcutTitles];
}

- (IBAction)addProfile:(id)sender {
    [self.actions addProfile];
    [_tabView selectTabViewItem:_generalTab];
    [self.view.window makeFirstResponder:_generalViewController.profileNameField];
}

- (IBAction)toggleTags:(id)sender {
    [_profilesListView toggleTags];
}

- (IBAction)copyToProfile:(id)sender {
    Profile *sourceProfile = [self selectedProfile];
    if (!sourceProfile) {
        return;
    }

    NSString* sourceGuid = sourceProfile[KEY_GUID];
    if (!sourceGuid) {
        return;
    }

    NSString* profileGuid = [_generalViewController selectedGuid];
    Profile* destination = [[ProfileModel sharedInstance] bookmarkWithGuid:profileGuid];
    if (!destination) {
        return;
    }

    NSString *title =
        [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ProfilePreferences.ReplaceProfileConfirmation", nil, [NSBundle mainBundle], @"Replace profile “%@” with the current session's settings?", @"Confirmation prompt when copying current settings to a profile. %@ is the destination profile name."),
            [iTermProfilePreferences stringForKey:KEY_NAME inProfile:destination]];
    if ([iTermWarning showWarningWithTitle:title
                                   actions:@[ NSLocalizedStringWithDefaultValue(@"ProfilePreferences.Replace", nil, [NSBundle mainBundle], @"Replace", @"Button to replace a profile"), iTermLocalizedCancel() ]
                                 identifier:@"NoSyncReplaceProfileWarning"
                               silenceable:kiTermWarningTypePermanentlySilenceable
                                    window:self.view.window] == kiTermWarningSelection1) {
        return;
    }
    if (destination.profileIsDynamic) {
        [self showDynamicProfileWarning];
    }

    NSMutableDictionary* copyOfSource = [sourceProfile mutableCopy];
    [copyOfSource setObject:profileGuid forKey:KEY_GUID];
    [copyOfSource removeObjectForKey:KEY_ORIGINAL_GUID];
    [copyOfSource removeObjectForKey:KEY_SESSION_HOTKEY];
    NSArray<NSDictionary *> *triggers = copyOfSource[KEY_TRIGGERS];
    if (triggers) {
        // Remove performance stats since those are only meaningful for this session.
        triggers = [triggers mapWithBlock:^id _Nullable(NSDictionary *trigger) {
            return [trigger dictionaryByRemovingObjectForKey:kTriggerPerformanceKey];
        }];
        copyOfSource[KEY_TRIGGERS] = triggers;
    }
    [copyOfSource setObject:[destination objectForKey:KEY_NAME] forKey:KEY_NAME];
    [[ProfileModel sharedInstance] setBookmark:copyOfSource withGuid:profileGuid];

    [[NSNotificationCenter defaultCenter] postNotificationName:kReloadAllProfiles
                                                        object:nil
                                                      userInfo:nil];

    // Update user defaults
    [[iTermUserDefaults userDefaults] setObject:[[ProfileModel sharedInstance] rawData]
                                              forKey: @"New Bookmarks"];
}

- (NSArray<NSString *> *)visibleBulkCopyIdentifiers {
    return [_tabView.tabViewItems mapWithBlock:^id(__kindof NSTabViewItem *tabViewItem) {
        // Key on the stable xib identifier, not the localized label, so bulk
        // copy shows every category regardless of UI language.
        return [BulkCopyProfilePreferencesWindowController bulkCopyIdentifierForTabViewItemIdentifier:tabViewItem.identifier];
    }];
}

// A bulk copy window for copying from a profile: its categories (the tabs shown, or all of them)
// and each category's keys.
- (BulkCopyProfilePreferencesWindowController *)bulkCopyControllerForProfileWithGuid:(NSString *)guid
                                                                       allCategories:(BOOL)allCategories {
    Profile *profile = [[_delegate profilePreferencesModel] bookmarkWithGuid:guid];
    if (!profile) {
        return nil;
    }
    NSArray<NSString *> *identifiers = [self visibleBulkCopyIdentifiers];
    if (allCategories) {
        identifiers = [[self tabViewControllerTuples] mapWithBlock:^id(NSArray *tuple) {
            NSTabViewItem *tabViewItem = tuple[0];
            return [BulkCopyProfilePreferencesWindowController bulkCopyIdentifierForTabViewItemIdentifier:tabViewItem.identifier];
        }];
    }
    BulkCopyProfilePreferencesWindowController *controller =
    [[BulkCopyProfilePreferencesWindowController alloc] initWithIdentifiers:identifiers
                                                               profileTypes:[Profile profileTypeForCustomCommand:profile[KEY_CUSTOM_COMMAND]]];
    controller.sourceGuid = guid;
    controller.keysForColors = [_colorsViewController keysForBulkCopy];
    controller.keysForText = [_textViewController keysForBulkCopy];
    controller.keysForWeb = [_webViewController keysForBulkCopy];
    controller.keysForWindow = [_windowViewController keysForBulkCopy];
    controller.keysForTerminal = [_terminalViewController keysForBulkCopy];
    controller.keysForSession = [_sessionViewController keysForBulkCopy];
    controller.keysForKeyboard = [_keysViewController keysForBulkCopy];
    controller.keysForAdvanced = [_advancedViewController keysForBulkCopy];
    return controller;
}

- (IBAction)openCopyBookmarks:(id)sender {
    __weak __typeof(self) weakSelf = self;
    [self.actions bulkCopyWithController:^NSWindowController * _Nullable(NSString *guid) {
        return [weakSelf bulkCopyControllerForProfileWithGuid:guid allCategories:NO];
    }];
}

- (IBAction)duplicateProfile:(id)sender {
    [self.actions duplicateProfile];
}

- (IBAction)setAsDefault:(id)sender {
    [self.actions setAsDefault];
}

- (IBAction)importJSONProfiles:(id)sender {
    [self.actions importJSONProfiles];
}

- (IBAction)saveProfileAsJSON:(id)sender {
    [self.actions saveProfileAsJSON];
}

- (IBAction)saveAllProfilesAsJSON:(id)sender {
    [self.actions saveAllProfilesAsJSON];
}

#pragma mark - Notifications

- (void)reloadProfiles {
    [self refresh];
}

- (void)sessionProfileDidChange:(NSNotification *)notification {
    if ([[notification object] isEqual:[self selectedProfile][KEY_GUID]]) {
        [self reloadProfileInProfileViewControllers];
    }
}

#pragma mark - iTermProfilesPreferencesBaseViewControllerDelegate

- (void)profilePreferencesSessionTypeDidChange {
    [self refresh];
}

- (BOOL)profilePreferencesRevealViewController:(iTermProfilePreferencesBaseViewController *)viewController {
    for (NSArray *tuple in [self tabViewTuples]) {
        NSTabViewItem *item = tuple[0];
        NSView *view = tuple[1];
        if (viewController.view == view) {
            BOOL changing = item != _tabView.selectedTabViewItem;
            if ([_tabView.tabViewItems containsObject:item]) {
                [_tabView selectTabViewItem:item];
                return changing;
            }
        }
    }
    return NO;
}

- (Profile *)profilePreferencesCurrentProfile {
    return [self selectedProfile];
}

- (NSString *)profilePreferencesCurrentProfileGuid {
    return [_profilesListView selectedGuid];
}

- (ProfileModel *)profilePreferencesCurrentModel {
    return [_delegate profilePreferencesModel];
}

- (void)profilePreferencesContentViewSizeDidChange:(iTermSizeRememberingView *)view {
    if (_tabView.selectedTabViewItem.view == view ){
        [self resizeWindowForView:view animated:YES];
    }
}

- (BOOL)editingTmuxSession {
    return _tmuxSession;
}

- (void)profilePreferencesViewController:(iTermProfilePreferencesBaseViewController *)viewController
                    willSetObjectWithKey:(NSString *)key {
    if (_needsWarning) {
        return;
    }
    _needsWarning = YES;
    __weak __typeof(self) weakSelf = self;
    if (viewController.delegate.profilePreferencesCurrentModel == [ProfileModel sessionsInstance]) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf showWarningIfNeeded];
    });
}

- (void)showWarningIfNeeded {
    if (!_needsWarning) {
        return;
    }
    _needsWarning = NO;
    [self showDynamicProfileWarning];
}

- (void)showDynamicProfileWarning {
    Profile *profile = [self selectedProfile];
    if (!profile) {
        return;
    }
    [iTermProfileDynamicWarning showIfNeededForProfile:profile window:self.view.window];
}

#pragma mark - ProfilesGeneralPreferencesViewControllerDelegate

- (void)profilesGeneralPreferencesNameWillChange {
    [_profilesListView lockSelection];
}

- (void)profilesGeneralPreferencesNameDidChange {
    [_profilesListView selectLockedSelection];
}

- (void)profilesGeneralPreferencesNameDidEndEditing {
    [[NSNotificationCenter defaultCenter] postNotificationName:kProfileSessionNameDidEndEditing
                                                        object:[_profilesListView selectedGuid]];
}

- (void)profilesGeneralPreferencesSessionHotkeyDidChange {
    [[NSNotificationCenter defaultCenter] postNotificationName:kProfileSessionHotkeyDidChange
                                                        object:[_profilesListView selectedGuid]];
}

- (iTermVariableScope<iTermSessionScope> *)profilesGeneralPreferencesScope {
    return self.scope;
}

#pragma mark - NSTabViewDelegate

- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)tabViewItem {
    [self resizeWindowForTabViewItem:tabViewItem animated:YES];
    if (tabViewItem == _terminalTab) {
        // The locale description's colors are baked into an attributed string that
        // does not re-resolve if the appearance changed while this tab was hidden.
        [_terminalViewController updateLocaleDescription];
    }
}

#pragma mark - iTermSearchableViewController

- (NSArray<iTermPreferencesSearchDocument *> *)searchableViewControllerDocuments {
    return [[[self tabViewControllers] mapWithBlock:^id(id<iTermSearchableViewController> vc) {
        return [vc searchableViewControllerDocuments];
    }] flattenedArray];
}

- (void)revealControl:(NSControl *)control {
    // Is there an inner tab container view?
    for (NSTabViewItem *item in self.tabView.tabViewItems) {
        NSView *view = item.view;
        if ([view containsDescendant:control]) {
            [self.tabView selectTabViewItem:item];
            return;
        }
    }
}

- (void)switchToProfileOfType:(ProfileType)profileType {
    if (profileType & ProfileTypeTerminal) {
        [self selectDefaultProfile];
        return;
    }
    if (profileType & ProfileTypeBrowser) {
        [self selectDefaultBrowserProfile];
        return;
    }
}

- (void)switchProfilesIfNeededToRevealDocument:(iTermPreferencesSearchDocument *)document {
    if ((document.profileTypes & _generalViewController.profileType) == 0) {
        [self switchToProfileOfType:document.profileTypes];
    }
}

- (NSView *)searchableViewControllerRevealItemForDocument:(iTermPreferencesSearchDocument *)document
                                                 forQuery:(NSString *)query
                                            willChangeTab:(BOOL *)willChangeTab {
    for (id<iTermSearchableViewController> vc in [self tabViewControllers]) {
        NSView *view = [vc searchableViewControllerRevealItemForDocument:document
                                                                forQuery:query
                                                           willChangeTab:willChangeTab];
        if (view) {
            return view;
        }
    }
    return nil;
}

- (NSArray<iTermSetting *> *)allSettingsWithPathComponents:(NSArray<NSString *> *)pathComponents {
    return [[self tabViewControllerTuples] flatMapWithBlock:^NSArray *(NSArray *tuple) {
        NSTabViewItem *tabViewItem = tuple[0];
        iTermProfilePreferencesBaseViewController *vc = tuple[1];
        return [vc allSettingsWithPathComponents:[pathComponents arrayByAddingObject:tabViewItem.label]];
    }];
}

- (BOOL)hasControlWithKey:(NSString *)key {
    return [[self tabViewControllers] anyWithBlock:^BOOL(iTermProfilePreferencesBaseViewController *vc) {
        return [vc hasControlWithKey:key];
    }];
}

- (BOOL)tryToggleControlWithKey:(NSString *)key {
    for (iTermProfilePreferencesBaseViewController *vc in [self tabViewControllers]) {
        if ([vc hasControlWithKey:key]) {
            return [vc tryToggleControlWithKey:key];
        }
    }
    return NO;
}

@end
