//
//  iTermFileDescriptorMultiClient.h
//  iTerm2
//
//  Created by George Nachman on 7/25/19.
//

#import <Foundation/Foundation.h>
#import "DebugLogging.h"
#import "iTermFileDescriptorMultiClientChild.h"
#import "iTermFileDescriptorMultiClientPendingLaunch.h"
#import "iTermMultiServerProtocol.h"
#import "iTermThreadSafety.h"
#import "iTermTTYState.h"
#import "VT100GridTypes.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermFileDescriptorMultiClient;
@class iTermResult;

extern NSString *const iTermFileDescriptorMultiClientErrorDomain;
typedef NS_ENUM(NSUInteger, iTermFileDescriptorMultiClientErrorCode) {
    iTermFileDescriptorMultiClientErrorCodeConnectionLost,
    iTermFileDescriptorMultiClientErrorCodeNoSuchChild,
    iTermFileDescriptorMultiClientErrorCodeCanNotWait,  // child not terminated
    iTermFileDescriptorMultiClientErrorCodeUnknown,
    iTermFileDescriptorMultiClientErrorCodeForkFailed,
    iTermFileDescriptorMultiClientErrorCodePreemptiveWaitResponse,
    iTermFileDescriptorMultiClientErrorIO,
    iTermFileDescriptorMultiClientErrorProtocolError,  // unparsable message
    iTermFileDescriptorMultiClientErrorCannotConnect,
    iTermFileDescriptorMultiClientErrorAlreadyWaited
};

// No guarantees about which thread delegates are called on.
@protocol iTermFileDescriptorMultiClientDelegate<NSObject>

- (void)fileDescriptorMultiClient:(iTermFileDescriptorMultiClient *)client
                 didDiscoverChild:(iTermFileDescriptorMultiClientChild *)child;

- (void)fileDescriptorMultiClient:(iTermFileDescriptorMultiClient *)client
                childDidTerminate:(iTermFileDescriptorMultiClientChild *)child;

- (void)fileDescriptorMultiClientDidClose:(iTermFileDescriptorMultiClient *)client;

@end

#pragma mark -

@interface iTermFileDescriptorMultiClient : NSObject

@property (nonatomic, weak) id<iTermFileDescriptorMultiClientDelegate> delegate;

// Sends `signo` to the server, unless it is known to be gone. The check and the signal happen
// on the queue that reaps a server this process launched. See
// iTermFileDescriptorMultiClientState+ServerPID.swift for what that guarantees.
- (void)sendSignalToServer:(int)signo;

// YES if this client object forked the server it is talking to, as opposed to attaching to
// one that was already running. Only meaningful for this client: a server outlives its
// client, so the process-scoped question is answered by iTermForkedServerRegistry. See
// -[iTermMultiServerConnection launchedByThisProcess] and issue 12106.
@property (atomic, readonly) BOOL didLaunchDaemon;

- (instancetype)initWithPath:(NSString *)path NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// Returns YES on success or NO if it failed to create a socket (out of file descriptors maybe?)
- (void)attachToOrLaunchNewDaemonWithCallback:(iTermCallback<id, NSNumber *> *)callback;
- (void)attachWithCallback:(iTermCallback<id, NSNumber *> *)callback;

- (void)launchChildWithExecutablePath:(const char *)path
                                 argv:(char *_Nonnull *_Nonnull)argv
                          environment:(char *_Nonnull *_Nonnull)environment
                                  pwd:(const char *)pwd
                             ttyState:(iTermTTYState)ttyStatePtr
                             callback:(iTermMultiClientLaunchCallback *)callback;

// The number in the callback's result is the integer status.
- (void)waitForChild:(iTermFileDescriptorMultiClientChild *)child
  removePreemptively:(BOOL)removePreemptively
            callback:(iTermCallback<id, iTermSwiftErasedGeneric(iTermResult, NSNumber *) *> * _Nullable)callback;

// Asks the server to keep `cloneState` for `child` (empty to forget it), so it survives iTerm2
// restarting. Does nothing if the server is older than protocol version 3.
- (void)setCloneState:(NSString *)cloneState forChild:(iTermFileDescriptorMultiClientChild *)child;

@end

NS_ASSUME_NONNULL_END
