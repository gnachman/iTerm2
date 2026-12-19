//
//  iTermFileDescriptorMultiClientChild.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/15/20.
//

#import <Foundation/Foundation.h>
#import "DebugLogging.h"

#import "iTermMultiServerProtocol.h"
#import "iTermThreadSafety.h"

@class iTermOwnedFileDescriptor;
@class iTermResult;

NS_ASSUME_NONNULL_BEGIN

@interface iTermFileDescriptorMultiClientChild : NSObject
// Immutable properties. Can be accessed on any thread.
@property (atomic, readonly) pid_t pid;
@property (atomic, readonly) NSString *executablePath;
@property (atomic, readonly) NSArray<NSString *> *args;
@property (atomic, readonly) NSDictionary<NSString *, NSString *> *environment;
@property (atomic, readonly) BOOL utf8;
@property (atomic, readonly) NSString *initialDirectory;
// Owns the pty master. It is closed by -closeFileDescriptor or when this object is deallocated.
@property (atomic, readonly) iTermOwnedFileDescriptor *ownedFileDescriptor;
@property (atomic, readonly) NSString *tty;
// What this iTerm2 (or an earlier one) asked the server to keep for Clone Session, as it was when
// the server reported the child. Nil if none, or if the server is older than protocol version 3.
@property (atomic, readonly, nullable) NSString *cloneState;

// Mutable properties. Must only be accessed on the child's thread.
@property (nonatomic, readonly) BOOL hasTerminated;
@property (nonatomic, readonly) BOOL haveWaited;  // only for non-preemptive waits
@property (nonatomic, readonly) BOOL haveSentPreemptiveWait;
@property (nonatomic) int terminationStatus;  // only defined if haveWaited is YES

- (instancetype)initWithReport:(iTermMultiServerReportChild *)report
                        thread:(iTermThread *)thread NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// The number in each wait callback's result is the integer status.
- (void)addWaitCallback:(iTermCallback<id, iTermSwiftErasedGeneric(iTermResult, NSNumber *) *> *)callback;
- (void)invokeAllWaitCallbacks:(iTermSwiftErasedGeneric(iTermResult, NSNumber *) *)status;

// Must be called on child's thread.
- (void)willWaitPreemptively;

// Must be called on child's thread.
- (void)didTerminate;

- (void)closeFileDescriptor;

@end

NS_ASSUME_NONNULL_END
