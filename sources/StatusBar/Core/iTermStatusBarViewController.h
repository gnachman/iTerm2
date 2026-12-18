//
//  iTermStatusBarViewController.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/28/18.
//

#import <Cocoa/Cocoa.h>
#import "iTermActivityInfo.h"
#import "iTermStatusBarContainerView.h"
#import "iTermFindViewController.h"
#import "iTermStatusBarComponent.h"
#import "iTermStatusBarLayoutAlgorithmSetting.h"

NS_ASSUME_NONNULL_BEGIN

@protocol PaneFocusFollowsMousePane;
@protocol ProcessInfoProvider;
@class iTermAction;
@class iTermStatusBarLayout;
@class iTermStatusBarViewController;
@class iTermVariableScope;

@protocol iTermStatusBarViewControllerDelegate<NSObject>
// Returns nil when the session has no default text color to offer. This
// happens in the minimal theme when the session's view is not in a terminal
// window. Components then use their own fallback color.
- (nullable NSColor *)statusBarDefaultTextColor;
- (nullable NSColor *)statusBarSeparatorColor;
// Color for the separator line drawn between the status bar and the terminal
// content. nil means use the system separator color (matches the workgroup
// toolbar in non-minimal themes).
- (nullable NSColor *)statusBarEdgeSeparatorColor;
- (nullable NSColor *)statusBarBackgroundColor;
- (NSColor *)statusBarTerminalBackgroundColor;
- (NSFont *)statusBarTerminalFont;
- (void)statusBarWriteString:(NSString *)string;
- (void)statusBarDidUpdate;
- (void)statusBarSetLayout:(iTermStatusBarLayout *)layout;
- (void)statusBarOpenPreferencesToComponent:(nullable id<iTermStatusBarComponent>)component;
- (void)statusBarDisable;
- (void)statusBarPerformAction:(iTermAction *)action;
- (void)statusBarEditActions;
- (void)statusBarEditSnippets;
- (void)statusBarResignFirstResponder;
- (void)statusBarReportScriptingError:(NSError *)error
                        forInvocation:(NSString *)invocation
                               origin:(NSString *)origin;
- (id<iTermTriggersDataSource>)statusBarTriggersDataSource;

// Takes into account theme, dark/light mode (if relevant), and advanced config background color.
- (BOOL)statusBarHasDarkBackground;
- (BOOL)statusBarCanDragWindow;
- (BOOL)statusBarRevealComposer;
- (iTermActivityInfo)statusBarActivityInfo;
- (void)statusBarSetFilter:(NSString * _Nullable)query;
- (id<ProcessInfoProvider>)statusBarProcessInfoProvider;
- (void)statusBarPerformNaturalLanguageQuery:(NSString *)query;
- (iTermFindDriver * _Nullable)statusBarFindDriver;
// The pane the status bar belongs to, for focus follows mouse.
- (nullable id<PaneFocusFollowsMousePane>)statusBarFocusFollowsMousePane;

@end

@protocol iTermStatusBarContainer<NSObject>
@property (nullable, nonatomic, strong) iTermStatusBarViewController *statusBarViewController;
@end

@interface iTermStatusBarViewController : NSViewController

@property (nonatomic, readonly) iTermStatusBarLayout *layout;
@property (nonatomic, readonly) iTermVariableScope *scope;
@property (nonatomic, readonly, nullable) NSViewController<iTermFindViewController> *searchViewController;
@property (nonatomic, readonly, nullable) NSViewController<iTermFilterViewController> *filterViewController;

@property (nullable, nonatomic, strong) id<iTermStatusBarComponent> temporaryLeftComponent;
@property (nullable, nonatomic, strong) id<iTermStatusBarComponent> temporaryRightComponent;
@property (nonatomic, weak) id<iTermStatusBarViewControllerDelegate> delegate;
@property (nonatomic) BOOL mustShowSearchComponent;
@property (nonatomic, readonly) NSArray<id<iTermStatusBarComponent>> *visibleComponents;

- (instancetype)initWithLayout:(iTermStatusBarLayout *)layout
                         scope:(iTermVariableScope *)scope NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

- (void)updateColors;
- (nullable __kindof id<iTermStatusBarComponent>)componentWithIdentifier:(NSString *)identifier;
- (nullable __kindof id<iTermStatusBarComponent>)visibleComponentWithIdentifier:(NSString *)identifier;

@end

NS_ASSUME_NONNULL_END
