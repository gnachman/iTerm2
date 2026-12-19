//
//  TmuxWindowOpener.h
//  iTerm
//
//  Created by George Nachman on 11/29/11.
//

#import <Foundation/Foundation.h>
#import "TmuxGateway.h"
#import "FutureMethods.h"
#import "ProfileModel.h"

extern NSString * const kTmuxWindowOpenerStatePendingOutput;
// NSArray<VT100Token *> of control sequences captured from output dropped before the pane had a
// session. See iTermTmuxDroppedOutputScanner.
extern NSString * const kTmuxWindowOpenerStateDeferredTokens;
// @YES for a pane of a window that is zoomed in tmux and will be zoomed in iTerm2 after opening.
extern NSString * const kTmuxWindowOpenerStateZoomed;

extern NSString *const kTmuxWindowOpenerWindowOptionStyle;
extern NSString *const kTmuxWindowOpenerWindowOptionStyleValueFullScreen;

@class TmuxGateway;
@class TmuxController;
@class PTYTab;
@class iTermTmuxTabGroupMembership;

@interface TmuxHistory: NSObject
@property (nonatomic) BOOL rtlFound;
@property (nonatomic, strong) NSArray<NSData *> *data;
@end


@interface TmuxWindowOpener : NSObject <NSControlTextEditingDelegate>

@property (nonatomic, assign) int windowIndex;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) NSSize size;
@property (nonatomic, copy) NSString *layout;
@property (nonatomic, copy) NSString *visibleLayout;
@property (nonatomic, assign) int maxHistory;
@property (nonatomic, retain) TmuxGateway *gateway;
@property (nonatomic, retain) NSMutableDictionary *parseTree;
@property (nonatomic, retain) NSMutableDictionary *visibleParseTree;
@property (nonatomic, weak) TmuxController *controller;
@property (nonatomic, retain) id target;
// Selector is called even if the window is already open and nothing is done.
@property (nonatomic, assign) SEL selector;
@property (nonatomic, assign) BOOL ambiguousIsDoubleWidth;
// Nil means make no change, otherwise is a bool.
@property (nonatomic, retain) NSNumber *zoomed;
@property (nonatomic, assign) NSInteger unicodeVersion;

// Maps a window ID as a string to a dictionary of window flags (see WindowFlag constants above).
@property (nonatomic, retain) NSDictionary *windowOptions;
@property (nonatomic, assign) BOOL manuallyOpened;
@property (nonatomic, assign) BOOL allInitialWindowsAdded;
@property (nonatomic, copy) NSDictionary<NSNumber *, NSString *> *tabColors;
@property (nonatomic, copy) Profile *profile;

// Are we just attaching to a tmux session initially? If false, the initial window restoration has completed.
@property (nonatomic, assign) BOOL initial;

// If true, we did not originate creation of this window. Coulda been `tmux new-window`.
@property (nonatomic, assign) BOOL anonymous;

@property (nonatomic, copy) void (^completion)(int windowIndex);
@property (nonatomic, assign) NSDecimalNumber *minimumServerVersion;
@property (nonatomic, readonly) NSInteger errorCount;
@property (nonatomic, readonly) NSArray<NSNumber *> *unpausingWindowPanes;
@property (nonatomic, strong) NSNumber *tabIndex;  // open tab at this index, or nil to put at the end
@property (nonatomic, copy) void (^newWindowBlock)(NSString *terminalGUID);  // called after creating a new window.
@property (nonatomic, copy) NSString *windowGUID;  // the expected window GUID, or nil if unknown.
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *perWindowSettings;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *perTabSettings;
// tmux window ID -> the tab group a newly opened tab for it should join.
@property (nonatomic, copy) NSDictionary<NSNumber *, iTermTmuxTabGroupMembership *> *tabGroups;
// Sub-group ID -> its parent's definition.
@property (nonatomic, copy) NSDictionary<NSString *, iTermTmuxTabGroupMembership *> *tabGroupParents;
@property (nonatomic) BOOL shouldWorkAroundTabBug;

+ (TmuxWindowOpener *)windowOpener;

// Whether a tmux window's saved origin should be applied to the terminal window that ends up
// holding it. `useOriginalWindow` is YES when tmux windows open as tabs in the attaching window
// and `initialTabs` is how many tabs that window had first.
+ (BOOL)shouldApplySavedOriginUsingOriginalWindow:(BOOL)useOriginalWindow
                                      initialTabs:(NSInteger)initialTabs
                                          initial:(BOOL)initial
                                   isHotKeyWindow:(BOOL)isHotKeyWindow;
- (BOOL)openWindows:(BOOL)initial;

// Returns YES if the tab's layout was updated.
- (BOOL)updateLayoutInTab:(PTYTab *)term;

- (void)unpauseWindowPanes:(NSArray<NSNumber *> *)windowPanes;

// These access the results of unpauseWindowPanes:
- (TmuxHistory *)historyLinesForWindowPane:(int)wp alternateScreen:(BOOL)altScreen;
- (NSDictionary *)stateForWindowPane:(int)wp;

@end
