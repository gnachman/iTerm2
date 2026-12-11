//
//  iTermGlobalSearchEngineCursor.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/22/20.
//

#import <Foundation/Foundation.h>
#import "iTermFindViewController.h"

@class FindContext;
@class PTYSession;
@class iTermSearchEngine;
@protocol iTermGlobalSearchResultProtocol;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, iTermGlobalSearchEngineCursorPass) {
    iTermGlobalSearchEngineCursorPassMainScreen,
    iTermGlobalSearchEngineCursorPassCurrentScreen
};

@protocol iTermGlobalSearchEngineCursorProtocol<NSObject>
- (void)drainFully:(void (^ NS_NOESCAPE)(NSArray<id<iTermGlobalSearchResultProtocol>> *, NSUInteger))handler;
- (BOOL)consumeAvailable:(void (^ NS_NOESCAPE)(NSArray<id<iTermGlobalSearchResultProtocol>> *, NSUInteger))handler;
- (PTYSession *)session;
- (id<iTermGlobalSearchEngineCursorProtocol> _Nullable)instanceForNextPass;
- (long long)approximateLinesSearched;
@end

@interface iTermGlobalSearchEngineCursor: NSObject<iTermGlobalSearchEngineCursorProtocol>
@property (nonatomic, strong) PTYSession *session;
@property (nonatomic, strong) iTermSearchEngine *searchEngine;
@property (nonatomic) iTermGlobalSearchEngineCursorPass pass;
@property (nonatomic, copy) NSString *query;
@property (nonatomic) iTermFindMode mode;
@property (nonatomic) BOOL currentScreenIsAlternate;
@property (nonatomic, readonly) long long expectedLines;
@property (nonatomic, copy) void (^willPause)(iTermGlobalSearchEngineCursor *);

- (instancetype)initWithQuery:(NSString *)query
                         mode:(iTermFindMode)mode
                      session:(PTYSession *)session;
- (instancetype)init NS_UNAVAILABLE;

@end

@class iTermFoldSearchEngine;

@interface iTermGlobalSearchEngineFoldCursor: NSObject<iTermGlobalSearchEngineCursorProtocol>
@property (nonatomic, strong) PTYSession *session;
@property (nonatomic, copy) NSString *query;
@property (nonatomic) iTermFindMode mode;
@property (nonatomic, readonly) long long expectedLines;

- (instancetype)initWithQuery:(NSString *)query
                         mode:(iTermFindMode)mode
                      session:(PTYSession *)session;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface iTermGlobalSearchEngineBrowserCursor: NSObject<iTermGlobalSearchEngineCursorProtocol>
@property (nonatomic, strong) PTYSession *session;
@property (nonatomic) iTermFindMode mode;
@property (nonatomic, copy) NSString *query;

- (instancetype)initWithQuery:(NSString *)query
                         mode:(iTermFindMode)mode
                      session:(PTYSession *)session;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
