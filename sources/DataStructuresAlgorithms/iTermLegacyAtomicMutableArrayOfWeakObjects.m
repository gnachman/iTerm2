//
//  iTermLegacyAtomicMutableArrayOfWeakObjects.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/3/23.
//

#import "iTermLegacyAtomicMutableArrayOfWeakObjects.h"

#import "DebugLogging.h"
#import "NSArray+iTerm.h"
#import "iTerm2SharedARC-Swift.h"

#include <stdatomic.h>

@implementation iTermLegacyAtomicMutableArrayOfWeakObjects {
    NSMutableArray<iTermWeakBox *> *_array;
    id _lock;
}

// Sanity check
static _Atomic int iTermLegacyAtomicMutableArrayOfWeakObjectsLockCount;
static void iTermLegacyAtomicMutableArrayOfWeakObjectsLock(void) {
    atomic_fetch_add(&iTermLegacyAtomicMutableArrayOfWeakObjectsLockCount, 1);
    assert(atomic_load(&iTermLegacyAtomicMutableArrayOfWeakObjectsLockCount) == 1);
}

static void iTermLegacyAtomicMutableArrayOfWeakObjectsLockUnlock(void) {
    atomic_fetch_sub(&iTermLegacyAtomicMutableArrayOfWeakObjectsLockCount, 1);
    assert(atomic_load(&iTermLegacyAtomicMutableArrayOfWeakObjectsLockCount) == 0);
}

+ (id)lock {
    static dispatch_once_t onceToken;
    static id instance;
    dispatch_once(&onceToken, ^{
        instance = [[NSObject alloc] init];
    });
    return instance;
}

+ (instancetype)array {
    return [[self alloc] init];
}

- (instancetype)init {
    if (self = [super init]) {
        _array = [NSMutableArray array];
    }
    return self;
}

- (void)removeObjectsPassingTest:(BOOL (^)(id anObject))block {
    @synchronized(ITNonnilLock([iTermLegacyAtomicMutableArrayOfWeakObjects lock])) {
        iTermLegacyAtomicMutableArrayOfWeakObjectsLock();
        @try {
            [_array it_removeObjectsPassingTest:^(iTermWeakBox *box) {
                return block(box.object);
            }];
        } @catch (NSException *exception) {
            const int count = atomic_load(&iTermLegacyAtomicMutableArrayOfWeakObjectsLockCount);
            CrashLog(@"%@ with lock count=%@", exception.debugDescription, @(count));
            @throw exception;
        }
        iTermLegacyAtomicMutableArrayOfWeakObjectsLockUnlock();
    }
}

- (NSArray *)strongObjects {
    @synchronized(ITNonnilLock([iTermLegacyAtomicMutableArrayOfWeakObjects lock])) {
        iTermLegacyAtomicMutableArrayOfWeakObjectsLock();
        NSArray *result = [_array mapWithBlock:^(iTermWeakBox *box) { return box.object; }];
        iTermLegacyAtomicMutableArrayOfWeakObjectsLockUnlock();
        return result;
    }
}

- (void)removeAllObjects {
    @synchronized(ITNonnilLock([iTermLegacyAtomicMutableArrayOfWeakObjects lock])) {
        iTermLegacyAtomicMutableArrayOfWeakObjectsLock();
        [_array removeAllObjects];
        iTermLegacyAtomicMutableArrayOfWeakObjectsLockUnlock();
    }
}

- (void)addObject:(id)object {
    @synchronized(ITNonnilLock([iTermLegacyAtomicMutableArrayOfWeakObjects lock])) {
        iTermLegacyAtomicMutableArrayOfWeakObjectsLock();
        [_array addObject:[iTermWeakBox boxFor:object]];
        iTermLegacyAtomicMutableArrayOfWeakObjectsLockUnlock();
    }
}

- (NSUInteger)count {
    @synchronized(ITNonnilLock([iTermLegacyAtomicMutableArrayOfWeakObjects lock])) {
        iTermLegacyAtomicMutableArrayOfWeakObjectsLock();
        const NSUInteger result = _array.count;
        iTermLegacyAtomicMutableArrayOfWeakObjectsLockUnlock();
        return result;
    }
}

- (void)prune {
    [self removeObjectsPassingTest:^BOOL(id anObject) {
        return anObject == nil;
    }];
}

- (iTermLegacyAtomicMutableArrayOfWeakObjects *)compactMap:(id (^)(id))block {
    iTermLegacyAtomicMutableArrayOfWeakObjects *result = [[iTermLegacyAtomicMutableArrayOfWeakObjects alloc] init];
    for (id object in [self strongObjects]) {
        id mapped = block(object);
        if (mapped) {
            [result addObject:mapped];
        }
    }
    return result;
}

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id __unsafe_unretained _Nullable *)buffer count:(NSUInteger)len {
    return [self.strongObjects countByEnumeratingWithState:state objects:buffer count:len];
}

@end
