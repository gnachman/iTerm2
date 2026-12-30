//
//  iTermGlobalSearchEngine.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/22/20.
//

#import <Cocoa/Cocoa.h>

#import "iTermFindViewController.h"

@class PTYSession;
@protocol iTermGlobalSearchResultProtocol;

NS_ASSUME_NONNULL_BEGIN

@interface iTermGlobalSearchEngine: NSObject
@property (nonatomic) iTermFindMode mode;
@property (nonatomic, readonly, copy) NSString *query;
@property (nonatomic, readonly, copy) void (^handler)(PTYSession * _Nullable, NSArray<id<iTermGlobalSearchResultProtocol>> * _Nullable, double);
@property (nonatomic, readonly, copy) NSArray<PTYSession *> *sessions;
// The most matches kept for each session.
@property (nonatomic, readonly) NSInteger limitPerSession;

- (instancetype)initWithQuery:(NSString *)query
                     sessions:(NSArray<PTYSession *> *)sessions
                         mode:(iTermFindMode)mode
                      handler:(void (^)(PTYSession * _Nullable session,
                                        NSArray<id<iTermGlobalSearchResultProtocol>> * _Nullable results,
                                        double))handler;
- (instancetype)initWithQuery:(NSString *)query
                     sessions:(NSArray<PTYSession *> *)sessions
                          mode:(iTermFindMode)mode
               limitPerSession:(NSInteger)limitPerSession
                       handler:(void (^)(PTYSession * _Nullable session,
                                         NSArray<id<iTermGlobalSearchResultProtocol>> * _Nullable results,
                                         double))handler NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (void)stop;

// Whether some of the session's matches were left out because it has more than the limit.
- (BOOL)resultsWereTruncatedForSession:(PTYSession *)session;

@end

NS_ASSUME_NONNULL_END
