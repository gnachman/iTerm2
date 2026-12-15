//
//  iTermTheme.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/18/19.
//

#import <Cocoa/Cocoa.h>

#import "ProfileModel.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermColorMap;
@protocol PSMMinimalTabStyleDelegate;
@protocol PSMTabStyle;

// Various colors are rather complex to calculate and are needed in distant
// places. This class provides a simple interface for computing colors and
// other theme-related values.
@interface iTermTheme : NSObject

+ (instancetype)sharedInstance;

// Creates a new tab style for the current global prefs.
- (id<PSMTabStyle>)tabStyleWithDelegate:(id<PSMMinimalTabStyleDelegate>)delegate
                    effectiveAppearance:(NSAppearance *)effectiveAppearance;

// Returns the color for decorative text (e.g., per-pane title bar, default
// status bar text color in minimal theme). In the minimal theme the color
// comes from tabStyle when it is a PSMMinimalTabStyle, so a nil tabStyle, or
// one of another kind, gives nil.
- (nullable NSColor *)terminalWindowDecorationTextColorForBackgroundColor:(nullable NSColor *)backgroundColor
                                                      effectiveAppearance:(NSAppearance *)effectiveAppearance
                                                                 tabStyle:(nullable id<PSMTabStyle>)tabStyle
                                                            mainAndActive:(BOOL)mainAndActive;

// Returns the background color for decorative views (e.g., per-pane title bar,
// default status bar background)
// tabHasMultipleDistinctTabColors should be YES when two or more panes in this
// session's tab have different (non-nil) tab colors. In the minimal theme the
// per-pane title bar normally blends with the session background because the
// shared tab bar already conveys the tab color; but when panes disagree the tab
// bar can only show one color, so in that case the title bar is tinted with this
// pane's own tab color instead.
- (NSColor *)backgroundColorForDecorativeSubviewsInSessionWithTabColor:(nullable NSColor *)tabColor
                                                   effectiveAppearance:(NSAppearance *)effectiveAppearance
                                                sessionBackgroundColor:(NSColor *)sessionBackgroundColor
                                                      isFirstResponder:(BOOL)isFirstResponder
                                                           dimOnlyText:(BOOL)dimOnlyText
                                                 adjustedDimmingAmount:(CGFloat)adjustedDimmingAmount
                                                     transparencyAlpha:(CGFloat)transparencyAlpha
                                        tabHasMultipleDistinctTabColors:(BOOL)tabHasMultipleDistinctTabColors;

// Background color for fake title bar in minimal, shared status bar.
- (NSColor *)tabBarBackgroundColorForTabColor:(nullable NSColor *)tabColor
                                        style:(id<PSMTabStyle>)tabStyle
                            transparencyAlpha:(CGFloat)transparencyAlpha;

// Default background color for status bar. Accounts for shared vs non-shared.
// tabColor is nil when the session has no tab color.
- (nullable NSColor *)statusBarContainerBackgroundColorForTabColor:(nullable NSColor *)tabColor
                                               effectiveAppearance:(NSAppearance *)effectiveAppearance
                                                          tabStyle:(id<PSMTabStyle>)tabStyle
                                            sessionBackgroundColor:(NSColor *)sessionBackgroundColor
                                                  isFirstResponder:(BOOL)isFirstResponder
                                                       dimOnlyText:(BOOL)dimOnlyText
                                             adjustedDimmingAmount:(CGFloat)adjustedDimmingAmount
                                                 transparencyAlpha:(CGFloat)transparencyAlpha;


// Default text color for status bar. PTYSession passes a nil tabStyle when
// its view's window gives none (the status bar is being set up); tabStyle is
// passed on to -terminalWindowDecorationTextColorForBackgroundColor:..., which
// only casts it to PSMMinimalTabStyle, so nil gives a nil minimal-style color.
- (nullable NSColor *)statusBarTextColorForEffectiveAppearance:(NSAppearance *)effectiveAppearance
                                                   marginColor:(NSColor * _Nullable)marginColor
                                                      colorMap:(iTermColorMap *)colorMap
                                                      tabStyle:(nullable id<PSMTabStyle>)tabStyle
                                                 mainAndActive:(BOOL)mainAndActive;

// Color for the separator drawn between the status bar and the terminal
// content. Returns nil in non-minimal themes, where callers should fall back to
// the system separator color. In the minimal theme it returns the same color
// used to outline the selected tab.
- (nullable NSColor *)statusBarEdgeSeparatorColorForTabStyle:(nullable id<PSMTabStyle>)tabStyle;

@end

NS_ASSUME_NONNULL_END
