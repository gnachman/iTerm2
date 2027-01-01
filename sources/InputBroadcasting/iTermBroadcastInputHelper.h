//
//  iTermBroadcastInputHelper.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/4/18.
//

#import <Foundation/Foundation.h>

// The class iTermBroadcastInputHelper is written in Swift. This header declares what
// Objective-C shares with it: the notification it posts, its modes and its delegate protocol.

NS_ASSUME_NONNULL_BEGIN

extern NSString *const iTermBroadcastDomainsDidChangeNotification;

typedef NS_ENUM(NSInteger, BroadcastMode) {
    BROADCAST_OFF,
    BROADCAST_TO_ALL_PANES,  // All panes in some tab, but we don't track which tab that is. The delegate knows, and we can ask it.
    BROADCAST_TO_ALL_TABS,
    BROADCAST_CUSTOM
};

@class iTermBroadcastInputHelper;
@class NSWindow;

@protocol iTermBroadcastInputHelperDelegate<NSObject>

- (NSArray<NSString *> *)broadcastInputHelperSessionsInCurrentTab:(iTermBroadcastInputHelper *)helper
                                                    includeExited:(BOOL)includeExited;
- (NSArray<NSString *> *)broadcastInputHelper:(iTermBroadcastInputHelper *)helper
                     sessionsInTabWithSession:(NSString *)session
                                includeExited:(BOOL)includeExited;
- (NSArray<NSString *> *)broadcastInputHelperSessionsInAllTabs:(iTermBroadcastInputHelper *)helper
                                                 includeExited:(BOOL)includeExited;
// nil when the window has no current session.
- (nullable NSString *)broadcastInputHelperCurrentSession:(iTermBroadcastInputHelper *)helper;
- (void)broadcastInputHelperDidUpdate:(iTermBroadcastInputHelper *)helper;
- (BOOL)broadcastInputHelperCurrentTabIsBroadcasting:(iTermBroadcastInputHelper *)helper;
- (BOOL)broadcastInputHelperAnyTabIsBroadcasting:(iTermBroadcastInputHelper *)helper;
- (void)broadcastInputHelperSetNoTabBroadcasting:(iTermBroadcastInputHelper *)helper;
- (void)broadcastInputHelper:(iTermBroadcastInputHelper *)helper setCurrentTabBroadcasting:(BOOL)broadcasting;
- (nullable NSWindow *)broadcastInputHelperWindowForWarnings:(iTermBroadcastInputHelper *)helper;
- (BOOL)broadcastInputHelper:(iTermBroadcastInputHelper *)helper tabWithSessionIsBroadcasting:(NSString *)sessionID;

@end

NS_ASSUME_NONNULL_END
