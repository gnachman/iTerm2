//
//  iTermNotificationCenter.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 2/1/19.
//

#import "iTermNotificationCenter.h"
#import "iTermNotificationCenter+Protected.h"

#import "DebugLogging.h"
#import "NSObject+iTerm.h"

static NSString *const iTermInternalNotification = @"iTermInternalNotification";
static const char iTermNotificationTokenAssociatedObject;

@interface iTermNotificationCenterObserverUnregisterer : NSObject
- (instancetype)initWithToken:(id)token NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

// This may outlive the object it is associated with, but that's ok because the block verifies the
// owner still exists before calling its block.
@implementation iTermNotificationCenterObserverUnregisterer {
    id _token;
}

- (instancetype)initWithToken:(id)token {
    self = [super init];
    if (self) {
        _token = token;
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:_token];
}

@end

@implementation iTermBaseNotification

- (instancetype)initPrivate {
    return [super init];
}

+ (void)subscribe:(NSObject *)owner selector:(SEL)selector {
    __weak NSObject *weakOwner = owner;
    [self internalSubscribe:owner withBlock:^(id notification) {
        [weakOwner it_performNonObjectReturningSelector:selector withObject:notification];
    }];
}

+ (void)internalSubscribe:(NSObject *)owner withBlock:(void (^)(id notification))block {
    __weak NSObject *weakOwner = owner;
    // This prevents infinite recursion if you cause the notification to be sent while handling it.
    __block BOOL handling = NO;
    id token = [[NSNotificationCenter defaultCenter] addObserverForName:iTermInternalNotification
                                                                 object:[self class]
                                                                  queue:nil
                                                             usingBlock:^(NSNotification * _Nonnull notification) {
                                                                 id strongOwner = weakOwner;
                                                                 if (strongOwner) {
                                                                     if (handling) {
                                                                         return;
                                                                     }
                                                                     id object = notification.userInfo[@"object"];
                                                                     assert(object);

                                                                     handling = YES;
                                                                     block(object);
                                                                     handling = NO;
                                                                 }
                                                             }];
    // The owner keeps one unregisterer per subscription, in an array stored as an associated
    // object, so that a second subscription does not replace the first. When the owner is
    // deallocated the array is released, and each unregisterer removes its observer.
    // Notifications are delivered through NSNotificationCenter, not through this array, so a
    // block may subscribe its owner again while it runs; the new unregisterer is simply appended.
    NSMutableArray<iTermNotificationCenterObserverUnregisterer *> *unregisterers =
        [owner it_associatedObjectForKey:(void *)&iTermNotificationTokenAssociatedObject];
    if (!unregisterers) {
        unregisterers = [NSMutableArray array];
        [owner it_setAssociatedObject:unregisterers
                               forKey:(void *)&iTermNotificationTokenAssociatedObject];
    }
    [unregisterers addObject:[[iTermNotificationCenterObserverUnregisterer alloc] initWithToken:token]];
}

- (void)post {
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermInternalNotification
                                                        object:[self class]
                                                      userInfo:@{ @"object": self }];
}

@end
