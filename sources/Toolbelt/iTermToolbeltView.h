#import <Cocoa/Cocoa.h>

#import "FutureMethods.h"
#import "iTermToolWrapper.h"
#import "PTYSplitView.h"

@protocol PTYSplitViewDelegate;
@class ToolCapturedOutputView;
@class ToolCommandHistoryView;
@class ToolDirectoriesView;
@class ToolJobs;
@class ToolNamedMarks;
@class ToolStatus;
@class ToolbeltSplitView;

extern NSString *const kActionsToolName;
extern NSString *const kCodeciergeToolName;
extern NSString *const kCapturedOutputToolName;
extern NSString *const kCommandHistoryToolName;
extern NSString *const kRecentDirectoriesToolName;
extern NSString *const kJobsToolName;
extern NSString *const kNotesToolName;
extern NSString *const kPasteHistoryToolName;
extern NSString *const kProfilesToolName;
extern NSString *const kDynamicToolsDidChange;
extern NSString *const kStatusToolName;
extern NSString *const kSnippetsToolName;
extern NSString *const kNamedMarksToolName;

extern NSString *const iTermToolbeltDidRegisterDynamicToolNotification;

// Notification posted when all windows should hide their toolbelts.
extern NSString *const kToolbeltShouldHide;

// Each window has a right toolbelt (the classic one) and a left toolbelt that
// sits below the tab bar when tabs are on the left. Every tool is assigned to one side.
typedef NS_ENUM(NSInteger, iTermToolbeltSide) {
    iTermToolbeltSideRight = 0,
    iTermToolbeltSideLeft = 1
};

@class iTermToolbeltView;

// A window's toolbelts belong to one owner (iTermToolbelts), which decides
// which belt holds each tool and answers questions that span both belts.
@protocol iTermToolbeltViewOwner<NSObject>
// Should `toolbeltView` hold the tool named `name`?
- (BOOL)toolbeltView:(iTermToolbeltView *)toolbeltView shouldHoldToolNamed:(NSString *)name;
// Number of tools across all of the window's toolbelts.
- (NSInteger)toolbeltViewTotalNumberOfTools:(iTermToolbeltView *)toolbeltView;
// A tool from whichever of the window's toolbelts holds it.
- (id<ToolbeltTool>)toolbeltView:(iTermToolbeltView *)toolbeltView toolNamed:(NSString *)name;
// Can tools move from `toolbeltView` to another toolbelt in this window right now?
- (BOOL)toolbeltViewCanMoveTools:(iTermToolbeltView *)toolbeltView;
// Move a tool from `toolbeltView` to the window's other toolbelt.
- (void)toolbeltView:(iTermToolbeltView *)toolbeltView moveToolNamed:(NSString *)name;
// Add items for this toolbelt to its hamburger menu.
- (void)toolbeltView:(iTermToolbeltView *)toolbeltView addItemsToMenu:(NSMenu *)menu;
@end

@interface iTermToolbeltView : NSView <PTYSplitViewDelegate, ToolWrapperDelegate>

@property(nonatomic, assign) id<iTermToolbeltViewDelegate> delegate;
@property(nonatomic, readonly) ToolDirectoriesView *directoriesView;
@property(nonatomic, readonly) ToolCapturedOutputView *capturedOutputView;
@property(nonatomic, readonly) ToolJobs *jobsView;
@property(nonatomic, retain) NSDictionary *proportions;
@property(nonatomic, readonly) iTermToolbeltSide side;
@property(nonatomic, weak, readonly) id<iTermToolbeltViewOwner> owner;
// Number of tools currently in this toolbelt.
@property(nonatomic, readonly) NSInteger numberOfTools;
// Names of the tools in this toolbelt, top to bottom.
@property(nonatomic, readonly) NSArray<NSString *> *toolNames;

+ (NSDictionary *)savedProportions;
+ (NSDictionary *)savedProportionsForSide:(iTermToolbeltSide)side;

// Returns an array of tool keys.
+ (NSArray *)allTools;

// Returns an array of tool keys for tools to show ignoring profile type.
+ (NSArray *)configuredTools;

// An array of tool keys that we can actually use.
+ (NSArray<NSString *> *)availableConfiguredToolsForProfileType:(ProfileType)profileType;

+ (void)populateMenu:(NSMenu *)menu;
+ (void)toggleShouldShowTool:(NSString *)theName;
+ (int)numberOfVisibleToolsForProfileType:(ProfileType)profileType;
+ (BOOL)shouldShowTool:(NSString *)name
           profileType:(ProfileType)profileType;
+ (NSArray<NSString *> *)builtInToolNames;

// Tool names double as stable identifiers (dictionary keys, prefs, menu-item
// identifiers, notification objects), so the raw name stays English. This maps a
// known built-in tool name to its localized display title for showing in the UI.
// Dynamic (user-named) tools are not in the map and pass through unchanged.
+ (NSString *)localizedToolNameForToolName:(NSString *)name;

// Returns `names` ordered by the localized display title that `displayNameForName`
// returns for each name, using a locale-aware, Finder-style comparison. This keeps the
// menu ordering matched to what the user actually sees. The block is injectable so the
// sort key can be exercised by tests independent of the runtime locale.
+ (NSArray<NSString *> *)toolNames:(NSArray<NSString *> *)names
   sortedByLocalizedNameUsingBlock:(NSString *(^)(NSString *name))displayNameForName;

+ (void)registerDynamicToolWithIdentifier:(NSString *)identifier name:(NSString *)name URL:(NSString *)url revealIfAlreadyRegistered:(BOOL)revealIfAlreadyRegistered;

- (instancetype)initWithFrame:(NSRect)frame delegate:(id<iTermToolbeltViewDelegate>)delegate;
- (instancetype)initWithFrame:(NSRect)frame
                     delegate:(id<iTermToolbeltViewDelegate>)delegate
                         side:(iTermToolbeltSide)side
                        owner:(id<iTermToolbeltViewOwner>)owner;

// Add and remove tools so this toolbelt holds exactly the configured tools its
// owner assigns to it. Tools that belong in another toolbelt are destroyed, so
// move them with -detachToolWrapperNamed: and -attachToolWrapper: first.
- (void)syncToolsWithConfiguration;

// Take a tool's wrapper out of this toolbelt without shutting the tool down.
- (iTermToolWrapper *)detachToolWrapperNamed:(NSString *)name;
// Adopt a wrapper detached from another toolbelt, in configured order.
- (void)attachToolWrapper:(iTermToolWrapper *)wrapper;

// Stop timers, etc., releasing any internal references to self.
- (void)shutdown;

- (void)toggleToolWithName:(NSString *)theName;

// Is the tool visible?
- (BOOL)showingToolWithName:(NSString *)theName;

- (void)relayoutAllTools;
- (void)restoreFromState:(NSDictionary *)state;
- (NSDictionary *)restorableState;
- (void)refreshTools;
// Re-lay out each tool's title bar, such as after moving tools becomes possible or impossible.
- (void)relayoutToolTitleBars;

#pragma mark - Testing

- (id<ToolbeltTool>)toolWithName:(NSString *)name;
- (void)windowBackgroundColorDidChange;

@end
