#import "iTermToolbeltView.h"

#import "FutureMethods.h"
#import "NSAppearance+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSObject+iTerm.h"
#import "ToolCapturedOutputView.h"
#import "ToolCommandHistoryView.h"
#import "ToolDirectoriesView.h"
#import "ToolNotes.h"
#import "ToolPasteHistory.h"
#import "ToolProfiles.h"
#import "ToolWebView.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplication.h"
#import "iTermApplicationDelegate.h"
#import "iTermDragHandleView.h"
#import "iTermPreferences.h"
#import "iTermSystemVersion.h"
#import "iTermToolActions.h"
#import "iTermToolSnippets.h"
#import "iTermToolWrapper.h"
#import "iTermTuple.h"
#import "iTermUserDefaults.h"
#import <QuartzCore/QuartzCore.h>

// Localization unneeded
NSString *const kActionsToolName = @"Actions";
// Localization unneeded
NSString *const kCapturedOutputToolName = @"Captured Output";
// Localization unneeded
NSString *const kCommandHistoryToolName = @"Command History";
// Localization unneeded
NSString *const kRecentDirectoriesToolName = @"Recent Directories";
// Localization unneeded
NSString *const kJobsToolName = @"Jobs";
// Localization unneeded
NSString *const kNotesToolName = @"Notes";
// Localization unneeded
NSString *const kPasteHistoryToolName = @"Paste History";
// Localization unneeded
NSString *const kProfilesToolName = @"Profiles";
// Localization unneeded
NSString *const kSnippetsToolName = @"Snippets";
// Localization unneeded
NSString *const kNamedMarksToolName = @"Named Marks";
// Localization unneeded
NSString *const kStatusToolName = @"Session Status";
// Localization unneeded
NSString *const kCodeciergeToolName = @"Codecierge";

NSString *const kToolbeltShouldHide = @"kToolbeltShouldHide";

NSString *const kDynamicToolsDidChange = @"kDynamicToolsDidChange";
NSString *const iTermToolbeltDidRegisterDynamicToolNotification = @"iTermToolbeltDidRegisterDynamicToolNotification";

static NSString *const iTermToolbeltProportionsUserDefaultsKey = @"NoSyncToolbeltProportions";
static NSString *const iTermLeftToolbeltProportionsUserDefaultsKey = @"NoSyncLeftToolbeltProportions";
// Names of the tools that live in the left toolbelt. All others are on the right.
static NSString *const iTermToolbeltLeftToolsUserDefaultsKey = @"ToolbeltLeftTools";
NSString *const iTermToolbeltToolSideDidChangeNotification = @"iTermToolbeltToolSideDidChangeNotification";

@interface iTermToolbeltVibrantVisualEffectView : NSVisualEffectView
@end

@implementation iTermToolbeltVibrantVisualEffectView
@end

@interface iTermToolbeltView () <CALayerDelegate, iTermDragHandleViewDelegate>
@end

@implementation iTermToolbeltView {
    iTermDragHandleView *_dragHandle;
    iTermToolbeltSplitView *_splitter;
    // Tool name to wrapper
    NSMutableDictionary<NSString *, iTermToolWrapper *> *_tools;
    NSDictionary *_proportions;
    iTermToolbeltVibrantVisualEffectView *_vev;
    iTermHamburgerButton *_menuButton;
    BOOL _inSplitViewDidResizeSubviews;
    NSTextField *_noToolsMessage;
    iTermToolbeltSide _side;
}

static NSMutableDictionary<NSString *, Class> *gRegisteredTools;
static NSString *kToolbeltPrefKey = @"ToolbeltTools";
static NSString *const kDynamicToolsKey = @"NoSyncDynamicTools";
static NSString *const kDynamicToolName = @"name";
static NSString *const kDynamicToolURL = @"URL";

#pragma mark - Public class methods

+ (void)initialize {
    gRegisteredTools = [[NSMutableDictionary alloc] init];
    [iTermToolbeltView registerToolWithName:kActionsToolName withClass:[iTermToolActions class]];
    [iTermToolbeltView registerToolWithName:kCapturedOutputToolName withClass:[ToolCapturedOutputView class]];
    [iTermToolbeltView registerToolWithName:kCommandHistoryToolName withClass:[ToolCommandHistoryView class]];
    [iTermToolbeltView registerToolWithName:kNamedMarksToolName withClass:[ToolNamedMarks class]];
    [iTermToolbeltView registerToolWithName:kStatusToolName withClass:[ToolStatus class]];
    [iTermToolbeltView registerToolWithName:kRecentDirectoriesToolName withClass:[ToolDirectoriesView class]];
    [iTermToolbeltView registerToolWithName:kJobsToolName withClass:[ToolJobs class]];
    [iTermToolbeltView registerToolWithName:kNotesToolName withClass:[ToolNotes class]];
    [iTermToolbeltView registerToolWithName:kPasteHistoryToolName withClass:[ToolPasteHistory class]];
    [iTermToolbeltView registerToolWithName:kProfilesToolName withClass:[ToolProfiles class]];
    [iTermToolbeltView registerToolWithName:kSnippetsToolName withClass:[iTermToolSnippets class]];
    [iTermToolbeltView registerToolWithName:kCodeciergeToolName withClass:[iTermToolCodecierge class]];

    NSDictionary<NSString *, NSDictionary *> *dynamicTools = [[iTermUserDefaults userDefaults] objectForKey:kDynamicToolsKey];
    [dynamicTools enumerateKeysAndObjectsUsingBlock:^(NSString * _Nonnull identifier, NSDictionary * _Nonnull dict, BOOL * _Nonnull stop) {
        [iTermToolbeltView registerToolWithName:dict[kDynamicToolName] withClass:[ToolWebView class]];
    }];
}

+ (NSString *)localizedToolNameForToolName:(NSString *)name {
    if (name == nil) {
        return name;
    }
    static NSDictionary<NSString *, NSString *> *map;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = @{
            kActionsToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.Actions", nil, [NSBundle mainBundle], @"Actions", @"Name of the Actions toolbelt tool"),
            kCapturedOutputToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.CapturedOutput", nil, [NSBundle mainBundle], @"Captured Output", @"Name of the Captured Output toolbelt tool"),
            kCommandHistoryToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.CommandHistory", nil, [NSBundle mainBundle], @"Command History", @"Name of the Command History toolbelt tool"),
            kRecentDirectoriesToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.RecentDirectories", nil, [NSBundle mainBundle], @"Recent Directories", @"Name of the Recent Directories toolbelt tool"),
            kJobsToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.Jobs", nil, [NSBundle mainBundle], @"Jobs", @"Name of the Jobs toolbelt tool"),
            kNotesToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.Notes", nil, [NSBundle mainBundle], @"Notes", @"Name of the Notes toolbelt tool"),
            kPasteHistoryToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.PasteHistory", nil, [NSBundle mainBundle], @"Paste History", @"Name of the Paste History toolbelt tool"),
            kProfilesToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.Profiles", nil, [NSBundle mainBundle], @"Profiles", @"Name of the Profiles toolbelt tool"),
            kSnippetsToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.Snippets", nil, [NSBundle mainBundle], @"Snippets", @"Name of the Snippets toolbelt tool"),
            kNamedMarksToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.NamedMarks", nil, [NSBundle mainBundle], @"Named Marks", @"Name of the Named Marks toolbelt tool"),
            kStatusToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.SessionStatus", nil, [NSBundle mainBundle], @"Session Status", @"Name of the Session Status toolbelt tool"),
            kCodeciergeToolName: NSLocalizedStringWithDefaultValue(@"Toolbelt.Tool.Codecierge", nil, [NSBundle mainBundle], @"Codecierge", @"Name of the Codecierge toolbelt tool"),
        };
    });
    return map[name] ?: name;
}

+ (NSArray<NSString *> *)builtInToolNames {
    return [gRegisteredTools.allKeys filteredArrayUsingBlock:^BOOL(NSString *key) {
        Class c = gRegisteredTools[key];
        return c != [ToolWebView class];
    }];
}

+ (NSArray<NSString *> *)dynamicToolNames {
    NSDictionary<NSString *, NSDictionary *> *dynamicTools = [[iTermUserDefaults userDefaults] objectForKey:kDynamicToolsKey];
    return [dynamicTools.allValues mapWithBlock:^id(NSDictionary *dict) {
        return dict[kDynamicToolName];
    }];

}

+ (void)registerDynamicToolWithIdentifier:(NSString *)identifier name:(NSString *)name URL:(NSString *)url revealIfAlreadyRegistered:(BOOL)revealIfAlreadyRegistered {
    if (!url) {
        return;
    }
    NSDictionary *registry = [[iTermUserDefaults userDefaults] objectForKey:kDynamicToolsKey];
    NSString *oldName = registry[identifier][kDynamicToolName];
    if ([registry[identifier][kDynamicToolURL] isEqualToString:url] &&
        [registry[identifier][kDynamicToolName] isEqualToString:name]) {
        if (revealIfAlreadyRegistered) {
            if (![[iTermToolbeltView configuredTools] containsObject:name]) {
                [self toggleShouldShowTool:name];
            }
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermToolbeltDidRegisterDynamicToolNotification object:identifier];
        return;
    }
    NSMutableDictionary *mutableRegistry = [registry mutableCopy] ?: [NSMutableDictionary dictionary];
    mutableRegistry[identifier] = @{ kDynamicToolName: name,
                                     kDynamicToolURL: url };
    [[iTermUserDefaults userDefaults] setObject:mutableRegistry forKey:kDynamicToolsKey];

    if (oldName && [[iTermToolbeltView configuredTools] containsObject:oldName]) {
        [self toggleShouldShowTool:oldName];
    }
    if (oldName) {
        [gRegisteredTools removeObjectForKey:oldName];
    }
    [self registerToolWithName:name withClass:[ToolWebView class]];
    if (![[iTermToolbeltView configuredTools] containsObject:name]) {
        [self toggleShouldShowTool:name];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:kDynamicToolsDidChange object:nil];
}

+ (NSArray<NSString *> *)allTools {
    return [gRegisteredTools allKeys];
}

+ (NSArray *)configuredTools {
    NSArray *tools = [[iTermUserDefaults userDefaults] objectForKey:kToolbeltPrefKey];
    if (!tools) {
        return [iTermToolbeltView defaultTools];
    }
    NSMutableArray *vettedTools = [NSMutableArray array];
    for (NSString *toolName in tools) {
        if (gRegisteredTools[toolName]) {
            [vettedTools addObject:toolName];
        }
    }
    return vettedTools;
}

+ (NSArray<NSString *> *)availableConfiguredToolsForProfileType:(ProfileType)profileType {
    return [[self configuredTools] filteredArrayUsingBlock:^BOOL(NSString *name) {
        // This is filtered here rather than in configuredTools because toggling a tool saves
        // configuredTools, which would forget that the user had chosen this one.
        if (![iTermAIMenuItemVisibilityController toolIsAllowed:name]) {
            return NO;
        }
        Class<ToolbeltTool> c = gRegisteredTools[name];
        return ([c supportedProfileTypes] & profileType) != 0;
    }];
}

+ (void)populateMenu:(NSMenu *)menu {
    if (menu.itemArray.count > 0) {
        for (NSInteger i = menu.itemArray.count - 1; i >= 0; i--) {
            NSMenuItem *item = menu.itemArray[i];
            if ([item action] == @selector(toggleToolbeltTool:)) {
                [menu removeItem:item];
            } else {
                break;
            }
        }
    }
    [self addToolsToMenu:menu];
}

+ (NSArray<NSString *> *)toolNames:(NSArray<NSString *> *)names
   sortedByLocalizedNameUsingBlock:(NSString *(^)(NSString *name))displayNameForName {
    return [names sortedArrayUsingComparator:^NSComparisonResult(NSString *lhs, NSString *rhs) {
        return [displayNameForName(lhs) localizedStandardCompare:displayNameForName(rhs)];
    }];
}

+ (void)addToolsToMenu:(NSMenu *)menu {
    // Sort by the localized display title (not the stable English key) so the menu matches
    // what the user sees. For English the display order equals the key order.
    NSArray *names = [self toolNames:[iTermToolbeltView allTools]
            sortedByLocalizedNameUsingBlock:^NSString *(NSString *name) {
        return [iTermToolbeltView localizedToolNameForToolName:name];
    }];
    for (NSString *theName in names) {
        NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:[iTermToolbeltView localizedToolNameForToolName:theName]
                                                   action:@selector(toggleToolbeltTool:)
                                            keyEquivalent:@""];
        i.tag = (ProfileType)[gRegisteredTools[theName] supportedProfileTypes];
        [i setState:[[iTermToolbeltView configuredTools] containsObject:theName] ? NSControlStateValueOn : NSControlStateValueOff];
        i.identifier = [@"Toolbelt." stringByAppendingString:theName];
        // The title is localized; hold the stable English tool name as the accessibility
        // identifier so a stored "Select Menu Item" binding still resolves after translation
        // (the same English-anchor pattern MainMenu.xib leaf items use).
        [i setAccessibilityIdentifier:theName];
        i.hidden = ![iTermAIMenuItemVisibilityController toolIsAllowed:theName];
        [menu addItem:i];
    }
}

+ (void)toggleShouldShowTool:(NSString *)theName {
    NSMutableArray *tools = [[iTermToolbeltView configuredTools] mutableCopy];
    if (!tools) {
        tools = [[iTermToolbeltView defaultTools] mutableCopy];
    }
    if ([tools indexOfObject:theName] == NSNotFound) {
        [tools addObject:theName];
    } else {
        [tools removeObject:theName];
    }
    [[iTermUserDefaults userDefaults] setObject:tools forKey:kToolbeltPrefKey];

    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermToolToggled"
                                                        object:theName
                                                      userInfo:nil];
}

+ (int)numberOfVisibleToolsForProfileType:(ProfileType)profileType {
    NSArray *tools = [iTermToolbeltView availableConfiguredToolsForProfileType:profileType];
    if (!tools) {
        tools = [iTermToolbeltView defaultTools];
    }
    return [tools count];
}

+ (BOOL)shouldShowTool:(NSString *)name profileType:(ProfileType)profileType {
    return [[iTermToolbeltView availableConfiguredToolsForProfileType:profileType] indexOfObject:name] != NSNotFound;
}

+ (iTermToolbeltSide)sideForToolNamed:(NSString *)name {
    NSArray *leftTools = [NSArray castFrom:[[iTermUserDefaults userDefaults] objectForKey:iTermToolbeltLeftToolsUserDefaultsKey]];
    return [leftTools containsObject:name] ? iTermToolbeltSideLeft : iTermToolbeltSideRight;
}

+ (BOOL)leftToolbeltIsAvailable {
    // The left toolbelt shares the left tab bar's column, so it exists only with tabs on the left.
    return [iTermPreferences intForKey:kPreferenceKeyTabPosition] == TAB_POSITION_LEFT;
}

+ (iTermToolbeltSide)effectiveSideForToolNamed:(NSString *)name {
    if (![self leftToolbeltIsAvailable]) {
        // Without a left toolbelt, tools assigned to it fall back to the right one.
        return iTermToolbeltSideRight;
    }
    return [self sideForToolNamed:name];
}

+ (void)setSide:(iTermToolbeltSide)side forToolNamed:(NSString *)name {
    if ([self sideForToolNamed:name] == side) {
        return;
    }
    NSArray *existing = [NSArray castFrom:[[iTermUserDefaults userDefaults] objectForKey:iTermToolbeltLeftToolsUserDefaultsKey]] ?: @[];
    NSMutableArray *leftTools = [existing mutableCopy];
    [leftTools removeObject:name];
    if (side == iTermToolbeltSideLeft) {
        [leftTools addObject:name];
    }
    [[iTermUserDefaults userDefaults] setObject:leftTools forKey:iTermToolbeltLeftToolsUserDefaultsKey];
    DLog(@"Tool %@ moved to side %@", name, @(side));
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermToolbeltToolSideDidChangeNotification
                                                        object:name];
}

+ (NSDictionary *)savedProportionsForSide:(iTermToolbeltSide)side {
    NSString *key = (side == iTermToolbeltSideLeft) ? iTermLeftToolbeltProportionsUserDefaultsKey : iTermToolbeltProportionsUserDefaultsKey;
    return [[iTermUserDefaults userDefaults] objectForKey:key];
}

#pragma mark - Private class methods

+ (NSArray *)defaultTools {
    // Localization unneeded
    return [NSArray arrayWithObjects:@"Profiles", nil];
}

+ (void)registerToolWithName:(NSString *)name withClass:(Class)c {
    [gRegisteredTools setObject:c forKey:name];
}

+ (NSDictionary *)toolsDictionary {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    for (NSString *toolName in gRegisteredTools) {
        [dict setObject:[[[gRegisteredTools objectForKey:toolName] alloc] init]
                 forKey:toolName];
    }
    return dict;
}

#pragma mark - NSObject

- (instancetype)initWithFrame:(NSRect)frame delegate:(id<iTermToolbeltViewDelegate>)delegate {
    return [self initWithFrame:frame delegate:delegate side:iTermToolbeltSideRight];
}

- (instancetype)initWithFrame:(NSRect)frame
                     delegate:(id<iTermToolbeltViewDelegate>)delegate
                         side:(iTermToolbeltSide)side {
    self = [super initWithFrame:frame];
    if (self) {
        _delegate = delegate;
        _side = side;
        _vev = [[iTermToolbeltVibrantVisualEffectView alloc] init];
        _vev.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        _vev.material = NSVisualEffectMaterialSidebar;
        _vev.state = NSVisualEffectStateActive;
        _vev.frame = self.bounds;
        _vev.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:_vev];

        self.wantsLayer = YES;
        self.layer = [[CALayer alloc] init];
        self.layer.delegate = self;
        self.layer.backgroundColor = [[self backgroundColor] CGColor];
        const ProfileType profileType = [delegate toolbeltProfileType];
        NSArray *items = [iTermToolbeltView availableConfiguredToolsForProfileType:profileType];
        if (!items) {
            items = [iTermToolbeltView defaultTools];
            [[iTermUserDefaults userDefaults] setObject:items forKey:kToolbeltPrefKey];
        }

        _splitter = [[iTermToolbeltSplitView alloc] initWithFrame:NSMakeRect(0,
                                                                             0,
                                                                             frame.size.width,
                                                                             frame.size.height)];
        [_splitter setVertical:NO];
        [_splitter setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
        [_splitter setDividerStyle:NSSplitViewDividerStyleThin];
        [_splitter setDelegate:self];
        [_splitter setDividerColor:[NSColor colorWithCalibratedWhite:122/255.0 alpha:0.25]];
        [self addSubview:_splitter];

        _noToolsMessage = [NSTextField newLabelStyledTextField];
        _noToolsMessage.alignment = NSTextAlignmentCenter;
        _noToolsMessage.stringValue = NSLocalizedStringWithDefaultValue(@"Toolbelt.NoToolsMessage", nil, [NSBundle mainBundle], @"No Tools enabled. Select them from the menu above.", @"Message shown when no toolbelt tools are enabled");
        _noToolsMessage.frame = self.bounds;
        [self addSubview:_noToolsMessage];
        [self layoutNoToolsMessage];

        _tools = [[NSMutableDictionary alloc] init];

        for (NSString *theName in [self toolNamesForThisSide]) {
            [self addToolWithName:theName];
        }
        _dragHandle = [[iTermDragHandleView alloc] initWithFrame:NSMakeRect(0, 0, 3, frame.size.height)];
        _dragHandle.delegate = self;
        _dragHandle.autoresizingMask = (NSViewHeightSizable | NSViewMaxXMargin);
        // The left toolbelt's width follows the tab bar, which has its own drag handle.
        _dragHandle.hidden = (side == iTermToolbeltSideLeft);
        [self addSubview:_dragHandle];

        __weak __typeof(self) weakSelf = self;
        _menuButton = [[iTermHamburgerButton alloc] initWithMenuProvider:^NSMenu * _Nonnull {
            // Localization unneeded
            NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Contextual Menu"];
            [iTermToolbeltView addToolsToMenu:menu];
            [weakSelf addMoveItemsToMenu:menu];
            return menu;
        }];
        [_menuButton setButtonType:NSButtonTypeMomentaryPushIn];

        _menuButton.frame = self.menuButtonFrame;
        [self addSubview:_menuButton];
    }
    return self;
}

#pragma mark - NSView

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [super resizeSubviewsWithOldSize:oldSize];
    _menuButton.frame = self.menuButtonFrame;
    [self layoutNoToolsMessage];
}

- (void)layoutNoToolsMessage {
    const NSRect bounds = self.bounds;
    NSRect rect = bounds;
    rect.size.width -= 8;
    rect.origin.x = 4;
    if (rect.size.width < 16) {
        _noToolsMessage.frame = NSZeroRect;
        return;
    }
    rect.size.height = [_noToolsMessage it_heightForWidth:rect.size.width];
    rect.origin.y = 22 + (NSHeight(bounds) - NSHeight(rect) - 22) / 2;
    if (rect.origin.y < 22 || NSMaxY(rect) > NSMaxY(bounds)) {
        _noToolsMessage.frame = NSZeroRect;
        return;
    }
    _noToolsMessage.frame = rect;
}

- (NSRect)menuButtonFrame {
    NSImage *hamburger = _menuButton.image;
    return NSMakeRect(self.bounds.size.width - hamburger.size.width - 4,
                      4.5,
                      hamburger.size.width,
                      hamburger.size.height);
}

- (void)viewDidChangeEffectiveAppearance {
    [self updateColors];
}

- (void)updateColors {
    _vev.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    self.layer.backgroundColor = [[self backgroundColor] CGColor];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self updateColors];
}

- (NSColor *)backgroundColor {
    if (self.effectiveAppearance.it_isDark) {
        return [NSColor clearColor];
    } else {
        // See comment in updateColors
        return [NSColor whiteColor];
    }
}

- (void)drawRect:(NSRect)dirtyRect {
}

- (BOOL)isFlipped {
    return YES;
}

#pragma mark - APIs

+ (NSDictionary *)savedProportions {
    return [[iTermUserDefaults userDefaults] objectForKey:iTermToolbeltProportionsUserDefaultsKey];
}

- (void)shutdown {
    while ([_tools count]) {
        NSString *theName = [[_tools allKeys] objectAtIndex:0];

        iTermToolWrapper *wrapper = [_tools objectForKey:theName];
        if ([wrapper.tool respondsToSelector:@selector(shutdown)]) {
            [wrapper.tool shutdown];
        }
        [wrapper setDelegate:nil];
        [_tools removeObjectForKey:theName];
        [wrapper removeToolSubviews];
        [wrapper removeFromSuperview];
    }
}

- (void)toggleToolWithName:(NSString *)theName {
    iTermToolWrapper *wrapper = [_tools objectForKey:theName];
    if (wrapper) {
        [self removeToolWithName:theName];
    } else if ([iTermToolbeltView effectiveSideForToolNamed:theName] == _side) {
        [self addToolWithName:theName];
    }
    [self forceSplitterSubviewsToRespectSizeConstraints];
}

- (void)removeToolWithName:(NSString *)theName {
    iTermToolWrapper *wrapper = [_tools objectForKey:theName];
    if (wrapper) {
        if ([wrapper.tool respondsToSelector:@selector(shutdown)]) {
            [[wrapper tool] shutdown];
        }
        [_tools removeObjectForKey:theName];
        [wrapper removeFromSuperview];
        [wrapper setDelegate:nil];
        _noToolsMessage.hidden = _splitter.subviews.count > 0;
    }
}

- (BOOL)showingToolWithName:(NSString *)theName {
    return [_tools objectForKey:theName] != nil;
}

- (ToolDirectoriesView *)directoriesView {
    iTermToolWrapper *wrapper = [_tools objectForKey:@"Recent Directories"];
    return (ToolDirectoriesView *)wrapper.tool;
}

- (ToolCapturedOutputView *)capturedOutputView {
    iTermToolWrapper *wrapper = [_tools objectForKey:kCapturedOutputToolName];
    return (ToolCapturedOutputView *)wrapper.tool;
}

- (ToolJobs *)jobsView {
    iTermToolWrapper *wrapper = [_tools objectForKey:kJobsToolName];
    return (ToolJobs *)wrapper.tool;
}

- (void)windowBackgroundColorDidChange {
    for (iTermToolWrapper *wrapper in _tools.allValues) {
        if ([wrapper.tool respondsToSelector:@selector(windowBackgroundColorDidChange)]) {
            [wrapper.tool windowBackgroundColorDidChange];
        }
    }
}
#pragma mark - Testing APIs

- (id<ToolbeltTool>)toolWithName:(NSString *)name {
    return [_tools[name] tool];
}

#pragma mark - Private

- (void)forceSplitterSubviewsToRespectSizeConstraints {
    NSArray *subviews = [_splitter subviews];
    CGFloat totalSlop = 0;
    CGFloat totalDeficit = 0;
    // Calculate the total amount of slop (height beyond the minimum) and deficit (height less than
    // minimum) in all views.
    for (int i = 0; i < subviews.count; i++) {
        iTermToolWrapper *wrapper = subviews[i];
        CGFloat excess = wrapper.frame.size.height - wrapper.minimumHeight;
        if (excess < 0) {
            totalDeficit -= excess;
        } else {
            totalSlop += excess;
        }
    }
    if (totalDeficit > 0) {
        // One or more views is under the minimum height. Steal a fraction from each view that is
        // over the minimum.
        double fractionOfSlopToRedistribute = MIN(1, totalDeficit / totalSlop);
        CGFloat y = 0;
        for (int i = 0; i < subviews.count; i++) {
            iTermToolWrapper *wrapper = subviews[i];
            NSRect frame = wrapper.frame;
            CGFloat excess = wrapper.frame.size.height - wrapper.minimumHeight;
            if (excess < 0) {
                frame.size.height = wrapper.minimumHeight;
            } else {
                frame.size.height -= ceil(excess * fractionOfSlopToRedistribute);
            }
            frame.origin.y = y;
            if (i == subviews.count - 1) {
                // Last view always fills out the remainder. This takes care of accumulated rounding
                // errors.
                frame.size.height = _splitter.frame.size.height - y;
            }
            wrapper.frame = frame;
            y += frame.size.height + [_splitter dividerThickness];
        }
    }
    [_splitter setNeedsDisplay:YES];
}

- (void)addTool:(NSView<ToolbeltTool> *)theTool toWrapper:(iTermToolWrapper *)wrapper index:(NSInteger)index {
    if (index < 0 || index > _splitter.subviews.count) {
        [_splitter addSubview:wrapper];
    } else {
        [_splitter it_insertSubview:wrapper atIndex:index];
    }
    [wrapper.container addSubview:theTool];

    // The splitter's delegate sizes the wrappers, and NSSplitView switches its
    // subviews to this fixed-size mask whenever it resizes. Use it from the
    // start: a sizable wrapper would keep its siblings' heights as fixed
    // margins until the next resize, and if the layout engine were engaged
    // those margins would become a minimum window height. Issue 13118.
    [wrapper setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
    [theTool setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [self adjustSubviews];
    [_tools setObject:wrapper forKey:[wrapper.name copy]];
    _noToolsMessage.hidden = _splitter.subviews.count > 0;
}

- (void)addToolWithName:(NSString *)toolName {
    [self addToolWithName:toolName index:-1];
}

- (void)addToolWithName:(NSString *)toolName index:(NSInteger)index {
    if (![gRegisteredTools objectForKey:toolName]) {
        // User could have a plist from a future version with a tool that doesn't exist here.
        return;
    }
    iTermToolWrapper *wrapper = [[iTermToolWrapper alloc] initWithFrame:NSMakeRect(0,
                                                                          0,
                                                                          self.frame.size.width,
                                                                          self.frame.size.height / MAX(1, [iTermToolbeltView numberOfVisibleToolsForProfileType:self.profileType] - 1))];
    wrapper.name = toolName;
    wrapper.delegate = self;
    Class c = [gRegisteredTools objectForKey:toolName];
    if (c) {
        NSView<ToolbeltTool> *theTool = nil;
        NSRect frame = NSMakeRect(0,
                                  0,
                                  wrapper.container.frame.size.width,
                                  wrapper.container.frame.size.height);

        if ([self classIsDynamic:c]) {
            NSDictionary *registry = [[iTermUserDefaults userDefaults] objectForKey:kDynamicToolsKey];
            NSString *identifier = [registry.allKeys it_objectPassingTest:^BOOL(NSString *key, NSUInteger index, BOOL *stop) {
                NSDictionary *dict = registry[key];
                return [dict[kDynamicToolName] isEqualToString:toolName];
            }];
            NSDictionary *attrs = registry[identifier];
            NSURL *url = [NSURL URLWithString:(attrs[kDynamicToolURL] ?: @"")];
            if (url && identifier) {
                theTool = [[c alloc] initWithFrame:frame URL:url identifier:identifier];
            }
        } else {
            theTool = [[c alloc] initWithFrame:frame];
        }
        if (theTool) {
            [self addTool:theTool toWrapper:wrapper index:index];
        }
    }
}

- (BOOL)classIsDynamic:(Class)c {
    if (![c instancesRespondToSelector:@selector(initWithFrame:URL:identifier:)]) {
        return NO;
    }
    if ([c respondsToSelector:@selector(isDynamic)]) {
        return [c isDynamic];
    }
    return YES;
}

- (void)refreshTools {
    [[self commandHistoryView] updateCommands];
    [[self capturedOutputView] updateCapturedOutput];
    [[self directoriesView] updateDirectories];
    [[self jobsView] updateJobs];
    [[self snippetsView] currentSessionDidChange];
    [[self codeciergeView] currentSessionDidChange];
    [[self namedMarksView] setNamedMarks:[self.delegate toolbeltNamedMarks]];
    [self updateForProfileType];
}

- (void)updateForProfileType {
    [self syncToolsWithConfiguration];
}

- (iTermToolbeltSide)side {
    return _side;
}

- (NSInteger)numberOfTools {
    return _tools.count;
}

// Configured tools that apply to this window's profile type and belong on this side, in order.
- (NSArray<NSString *> *)toolNamesForThisSide {
    return [[iTermToolbeltView availableConfiguredToolsForProfileType:self.profileType] filteredArrayUsingBlock:^BOOL(NSString *name) {
        return [iTermToolbeltView effectiveSideForToolNamed:name] == self->_side;
    }];
}

- (void)addMoveItemsToMenu:(NSMenu *)menu {
    if (![iTermToolbeltView leftToolbeltIsAvailable]) {
        return;
    }
    NSArray<NSString *> *names = [self toolNamesForThisSide];
    if (names.count == 0) {
        return;
    }
    [menu addItem:[NSMenuItem separatorItem]];
    for (NSString *name in names) {
        NSString *format = (_side == iTermToolbeltSideLeft)
            ? NSLocalizedStringWithDefaultValue(@"Toolbelt.MoveToolToRight", nil, [NSBundle mainBundle], @"Move “%@” to the Right Side", @"Toolbelt menu item that moves a tool to the right toolbelt. %@ is the tool name.")
            : NSLocalizedStringWithDefaultValue(@"Toolbelt.MoveToolToLeft", nil, [NSBundle mainBundle], @"Move “%@” Below the Tabs", @"Toolbelt menu item that moves a tool to the left toolbelt, below the left tab bar. %@ is the tool name.");
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:format, [iTermToolbeltView localizedToolNameForToolName:name]]
                                                      action:@selector(moveToolToOtherSide:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = name;
        [menu addItem:item];
    }
}

#pragma mark - ToolWrapperDelegate (sides)

- (BOOL)toolWrapperIsOnLeftSide {
    return _side == iTermToolbeltSideLeft;
}

- (void)toolWrapperMoveToOtherSide:(iTermToolWrapper *)wrapper {
    NSString *name = [wrapper.name copy];
    const iTermToolbeltSide otherSide = (_side == iTermToolbeltSideLeft) ? iTermToolbeltSideRight : iTermToolbeltSideLeft;
    // Defer: the move removes this wrapper, and its button is mid-action.
    dispatch_async(dispatch_get_main_queue(), ^{
        [iTermToolbeltView setSide:otherSide forToolNamed:name];
    });
}

- (void)moveToolToOtherSide:(NSMenuItem *)sender {
    NSString *name = [NSString castFrom:sender.representedObject];
    if (!name) {
        return;
    }
    const iTermToolbeltSide otherSide = (_side == iTermToolbeltSideLeft) ? iTermToolbeltSideRight : iTermToolbeltSideLeft;
    [iTermToolbeltView setSide:otherSide forToolNamed:name];
}

- (void)syncToolsWithConfiguration {
    const ProfileType profileType = self.profileType;
    NSArray<NSString *> *wanted = [self toolNamesForThisSide];

    NSArray<NSString *> *keysToRemove = [_tools.allKeys filteredArrayUsingBlock:^BOOL(NSString *key) {
        if (![iTermAIMenuItemVisibilityController toolIsAllowed:key]) {
            return YES;
        }
        iTermToolWrapper *wrapper = _tools[key];
        return (([[wrapper.tool class] supportedProfileTypes] & profileType) == 0 ||
                ![wanted containsObject:key]);
    }];
    for (NSString *key in keysToRemove) {
        [self removeToolWithName:key];
    }
    [wanted enumerateObjectsUsingBlock:^(NSString *key, NSUInteger idx, BOOL * _Nonnull stop) {
        if (_tools[key] == nil) {
            [self addToolWithName:key index:idx];
        }
    }];
    // Move buttons show only when there is a left toolbelt, which may have just changed.
    for (iTermToolWrapper *wrapper in _tools.allValues) {
        [wrapper relayout];
    }
}

- (void)relayoutAllTools {
    const NSRect desiredFrame = NSMakeRect(0, 0, self.frame.size.width, self.frame.size.height);
    if (!NSEqualRects(_splitter.frame, desiredFrame)) {
        // In issue 10712 we get in a loop where we set the splitter to its current frame which
        // seems to kick off another layout pass, bringing you back here.
        DLog(@"Actually setting frame");
        _splitter.frame = desiredFrame;
    } else {
        DLog(@"Frame is already what we want so not setting it");
    }
    for (iTermToolWrapper *wrapper in [_splitter subviews]) {
        [wrapper relayout];
    }
}

- (NSDictionary *)restorableState {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (iTermToolWrapper *wrapper in [_splitter subviews]) {
        if (![wrapper.tool respondsToSelector:@selector(restorableState)]) {
            continue;
        }
        NSDictionary *state = wrapper.tool.restorableState;
        if (!state) {
            continue;
        }
        result[wrapper.name] = state;
    }
    return result;
}

- (void)restoreFromState:(NSDictionary *)dict {
    for (iTermToolWrapper *wrapper in [_splitter subviews]) {
        if (![wrapper.tool respondsToSelector:@selector(restoreFromState:)]) {
            continue;
        }
        NSDictionary *state = dict[wrapper.name];
        if (!state) {
            continue;
        }
        [wrapper.tool restoreFromState:state];
    }
}

#pragma mark - ToolWrapperDelegate

- (BOOL)haveOnlyOneTool {
    return [[_splitter subviews] count] == 1;
}

- (void)hideToolbelt {
    [[NSNotificationCenter defaultCenter] postNotificationName:kToolbeltShouldHide object:nil userInfo:nil];
}

- (void)toggleShowToolWithName:(NSString *)theName {
    [iTermToolbeltView toggleShouldShowTool:theName];
}

- (ToolCommandHistoryView *)commandHistoryView {
    iTermToolWrapper *wrapper = [_tools objectForKey:kCommandHistoryToolName];
    return (ToolCommandHistoryView *)wrapper.tool;
}

- (ToolNamedMarks *)namedMarksView {
    iTermToolWrapper *wrapper = _tools[kNamedMarksToolName];
    return (ToolNamedMarks *)wrapper.tool;
}

- (iTermToolSnippets *)snippetsView {
    iTermToolWrapper *wrapper = _tools[kSnippetsToolName];
    return (iTermToolSnippets *)wrapper.tool;
}

- (iTermToolCodecierge *)codeciergeView {
    iTermToolWrapper *wrapper = _tools[kCodeciergeToolName];
    return (iTermToolCodecierge *)wrapper.tool;
}

#pragma mark - NSSplitViewDelegate

- (void)splitViewDidResizeSubviews:(NSNotification *)aNotification {
    if (_inSplitViewDidResizeSubviews) {
        return;
    }
    _inSplitViewDidResizeSubviews = YES;
    [self relayoutAllTools];
    _inSplitViewDidResizeSubviews = NO;
}

// The minimum coordinate gives the smallest allowed distance between the top of the splitview and the `dividerIndex`th divider.
- (CGFloat)splitView:(NSSplitView *)splitView
    constrainMinCoordinate:(CGFloat)proposedMinimumPosition
         ofSubviewAt:(NSInteger)dividerIndex {
    NSArray<iTermToolWrapper *> *wrappers = _splitter.subviews;
    CGFloat y = 0;
    for (NSInteger i = 0; i <= dividerIndex; i++) {
        if (i == dividerIndex) {
            y += wrappers[i].minimumHeight;
        } else {
            y += wrappers[i].frame.size.height + splitView.dividerThickness;
        }
    }
    DLog(@"Constrain divider %@ (between %@ and %@) currently at %@ to minY >= %@. proposed=%@",
         @(dividerIndex),
         wrappers[dividerIndex].name,
         wrappers[dividerIndex+1].name,
         @(wrappers[dividerIndex+1].frame.origin.y),
         @(y),
         @(proposedMinimumPosition));
    return y;
}

// The maximum coordinate gives the largest allowed distance between the top of the splitview and the `dividerIndex`th divider.
- (CGFloat)splitView:(NSSplitView *)splitView
    constrainMaxCoordinate:(CGFloat)proposedMaximumPosition
         ofSubviewAt:(NSInteger)dividerIndex {
    NSArray<iTermToolWrapper *> *wrappers = _splitter.subviews;
    CGFloat y = 0;
    for (NSInteger i = 0; i <= dividerIndex + 1; i++) {
        if (i == dividerIndex + 1) {
            y += MAX(0, wrappers[i].frame.size.height - wrappers[i].minimumHeight) + splitView.dividerThickness;
        } else {
            y += wrappers[i].frame.size.height + splitView.dividerThickness;
        }
    }

    DLog(@"Constrain divider %@ (between %@ and %@) currently at %@ to maxY <= %@. proposed=%@",
         @(dividerIndex),
         wrappers[dividerIndex].name,
         wrappers[dividerIndex + 1].name,
         @(wrappers[dividerIndex+1].frame.origin.y),
         @(y),
         @(proposedMaximumPosition));
    return y;
}

- (CGFloat)minimumHeightForSplitterSubviews {
    CGFloat total = 0;
    for (iTermToolWrapper *wrapper in _splitter.subviews) {
        total += wrapper.minimumHeight;
    }
    total += MAX(0, _splitter.subviews.count - 1) * _splitter.dividerThickness;
    return total;
}

- (void)splitView:(NSSplitView *)splitView resizeSubviewsWithOldSize:(NSSize)oldSize {
    BOOL collapsedAny = NO;
    for (iTermToolWrapper *wrapper in _splitter.subviews.reversed) {
        if (!wrapper.collapsed) {
            if ([self minimumHeightForSplitterSubviews] > _splitter.frame.size.height) {
                wrapper.collapsed = YES;
                collapsedAny = YES;
            }
        }
    }
    if (!collapsedAny && splitView.frame.size.height > oldSize.height) {
        for (iTermToolWrapper *wrapper in _splitter.subviews) {
            if (wrapper.collapsed) {
                if ([self minimumHeightForSplitterSubviews] + wrapper.minimumHeightWhenExpanded <= _splitter.frame.size.height) {
                    wrapper.collapsed = NO;
                } else {
                    break;
                }
            }
        }
    }

    [self adjustSubviews];
}

- (void)adjustSubviews {
    // Remove subviews from the wrapper to avoid violating constraints as it's unavoidably smaller
    // than its minimum size sometimes.
    for (iTermToolWrapper *wrapper in _splitter.subviews) {
        [wrapper temporarilyRemoveSubviews];
    }
    [_splitter adjustSubviews];
    [self forceSplitterSubviewsToRespectSizeConstraints];
    for (iTermToolWrapper *wrapper in _splitter.subviews) {
        [wrapper restoreSubviews];
    }
}
#pragma mark - PTYSplitViewDelegate

- (ProfileType)profileType {
    if (!self.delegate) {
        return ProfileTypeTerminal;
    }
    return [self.delegate toolbeltProfileType];
}

- (NSDictionary *)proportions {
    NSArray<NSString *> *names = [self toolNamesForThisSide];
    NSArray<NSNumber *> *heights = [names mapWithBlock:^id(NSString *name) {
        return @(_tools[name].frame.size.height);
    }];
    double sumOfHeights = [heights sumOfNumbers];
    if (sumOfHeights <= 0) {
        return @{};
    }
    NSArray<NSNumber *> *fractions = [heights mapWithBlock:^id(NSNumber *height) {
        return @(height.doubleValue / sumOfHeights);
    }];
    NSArray<NSDictionary<NSString *, id> *> *proportions = [[names zip:fractions] mapWithBlock:^id(iTermTuple *tuple) {
        return @{ @"name": tuple.firstObject,
                  @"heightAsFraction": tuple.secondObject };
    }];
    return @{ @"proportions": proportions };
}

- (void)setProportions:(NSDictionary *)dict {
    _proportions = nil;
    if (!dict) {
        return;
    }
    NSArray *proportions = [NSArray castFrom:dict[@"proportions"]];
    if (!proportions) {
        return;
    }

    NSArray<NSString *> *names = [self toolNamesForThisSide];
    NSArray<NSNumber *> *currentHeights = [names mapWithBlock:^id(NSString *name) {
        return @(_tools[name].frame.size.height);
    }];
    const double sumOfCurrentHeights = [currentHeights sumOfNumbers];
    if (sumOfCurrentHeights <= 0) {
        return;
    }

    NSArray<iTermTuple<NSString *, NSNumber *> *> *tuples = [proportions mapWithBlock:^id(id anObject) {
        NSDictionary *info = [NSDictionary castFrom:anObject];
        if (!info) {
            return nil;
        }
        NSString *name = [NSString castFrom:info[@"name"]];
        NSNumber *fraction = [NSNumber castFrom:info[@"heightAsFraction"]];
        if (!name || !fraction) {
            return nil;
        }
        return [iTermTuple tupleWithObject:name andObject:fraction];
    }];
    if (tuples.count != proportions.count) {
        return;
    }
    const BOOL consistent = [[tuples zip:names] allWithBlock:^BOOL(iTermTuple<iTermTuple<NSString *, NSNumber *> *, NSString *> *tuple) {
        return [tuple.firstObject.firstObject isEqualToString:tuple.secondObject] && tuple.firstObject.secondObject.doubleValue > 0;
    }];
    if (!consistent) {
        return;
    }
    __block double addedHeight = 0;
    NSArray<NSNumber *> *desiredHeights = [tuples mapWithBlock:^id(iTermTuple<NSString *,NSNumber *> *tuple) {
        iTermToolWrapper *wrapper = self->_tools[tuple.firstObject];
        const CGFloat proposed = tuple.secondObject.doubleValue * sumOfCurrentHeights;
        const CGFloat accepted = MAX(proposed, wrapper.minimumHeight);
        const CGFloat addition = MAX(0, accepted - proposed);
        addedHeight += addition;
        return @(accepted);
    }];
    if (addedHeight > 0) {
        NSArray<NSNumber *> *wiggleRoom = [[tuples zip:desiredHeights] mapWithBlock:^id(iTermTuple<iTermTuple<NSString *,NSNumber *> *, NSNumber *> *tuple) {
            NSString *name = tuple.firstObject.firstObject;
            double desiredHeight = tuple.secondObject.doubleValue;
            iTermToolWrapper *wrapper = self->_tools[name];
            return @(MAX(0, desiredHeight - wrapper.minimumHeight));
        }];
        const double totalWiggleRoom = [wiggleRoom sumOfNumbers];
        if (totalWiggleRoom < addedHeight) {
            return;
        }
        desiredHeights = [[desiredHeights zip:wiggleRoom] mapWithBlock:^id(iTermTuple<NSNumber *, NSNumber *> *tuple) {
            const CGFloat wiggleRoom = tuple.secondObject.doubleValue;
            if (wiggleRoom == 0) {
                // No change
                return tuple.firstObject;
            }
            const CGFloat originalDesiredHeight = tuple.firstObject.doubleValue;
            const CGFloat fractionOfWiggleRoom = wiggleRoom / totalWiggleRoom;
            return @(originalDesiredHeight - fractionOfWiggleRoom * addedHeight);
        }];
    }

    CGFloat y = 0;
    for (iTermTuple<NSString *, NSNumber *> *tuple in [names zip:desiredHeights]) {
        NSView *view = _tools[tuple.firstObject];
        NSRect frame = view.frame;
        frame.origin.y = y;
        frame.size.height = tuple.secondObject.doubleValue * sumOfCurrentHeights;
        view.frame = frame;
        y += tuple.secondObject.doubleValue * sumOfCurrentHeights;
        y += _splitter.dividerThickness;
    }
    [self adjustSubviews];
    _proportions = [self proportions];
}

- (void)splitView:(PTYSplitView *)splitView
draggingDidEndOfSplit:(int)clickedOnSplitterIndex
           pixels:(NSSize)changePx {
    _proportions = [self proportions];
    [[iTermUserDefaults userDefaults] setObject:_proportions
                                              forKey:(_side == iTermToolbeltSideLeft
                                                      ? iTermLeftToolbeltProportionsUserDefaultsKey
                                                      : iTermToolbeltProportionsUserDefaultsKey)];
}

- (void)splitView:(PTYSplitView *)splitView draggingWillBeginOfSplit:(int)splitterIndex {
}

- (void)splitViewDidChangeSubviews:(PTYSplitView *)splitView {
}

#pragma mark - iTermDragHandleViewDelegate

- (CGFloat)dragHandleView:(iTermDragHandleView *)dragHandle didMoveBy:(CGFloat)delta {
    const CGFloat amount = -[_delegate growToolbeltBy:-delta];
    _menuButton.frame = self.menuButtonFrame;
    return amount;
    
}

- (void)dragHandleViewDidFinishMoving:(iTermDragHandleView *)dragHandle {
    [_delegate toolbeltDidFinishGrowing];
}

#pragma mark - CALayerDelegate

// Dunno why but unless you do this the whole view fades in when unhidden.
- (id<CAAction>)actionForLayer:(CALayer *)layer forKey:(NSString *)key {
    return [NSNull null];
}

@end
