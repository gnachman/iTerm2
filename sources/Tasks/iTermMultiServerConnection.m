//
//  iTermMultiServerConnection.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/1/19.
//

#import "iTermMultiServerConnection.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermNotificationCenter.h"
#import "iTermProcessCache.h"
#import "iTermThreadSafety.h"
#import "iTermUserDefaults.h"
#import "NSArray+iTerm.h"
#import "NSFileManager+iTerm.h"
#import "TaskNotifier.h"
#include <sys/un.h>

// A healthy attach to a server this process did not launch is not an error, so it gets a
// separate and much larger budget than the hard connect/launch failure count.
static const int iTermMultiServerMaxForeignServersToSkip = 128;

@class iTermMultiServerConnectionState;

@interface iTermMultiServerConnectionGlobalState: iTermSynchronizedState<iTermMultiServerConnectionState *>
@property (nonatomic, readonly) NSMutableDictionary<NSNumber *, iTermMultiServerConnection *> *registry;
@property (nonatomic, readonly) NSMutableDictionary<NSNumber *, NSMutableArray<iTermCallback *> *> *pending;
@end

@implementation iTermMultiServerConnectionGlobalState
- (instancetype)initWithQueue:(dispatch_queue_t)queue {
    self = [super initWithQueue:queue];
    if (self) {
        _registry = [NSMutableDictionary dictionary];
        _pending = [NSMutableDictionary dictionary];
    }
    return self;
}
@end

@class iTermMultiServerPerConnectionState;
@interface iTermMultiServerPerConnectionState: iTermSynchronizedState<iTermMultiServerPerConnectionState *>
@property (nonatomic, strong) iTermFileDescriptorMultiClient *client;
@property (nonatomic, strong, readonly) NSMutableArray<iTermFileDescriptorMultiClientChild *> *unattachedChildren;
@end

@implementation iTermMultiServerPerConnectionState
- (instancetype)initWithQueue:(dispatch_queue_t)queue client:(iTermFileDescriptorMultiClient *)client {
    self = [super initWithQueue:queue];
    if (self) {
        _client = client;
        _unattachedChildren = [NSMutableArray array];
    }
    return self;
}
@end

@interface iTermMultiServerConnection()
@property (nonatomic, readonly) iTermThread<iTermMultiServerPerConnectionState *> *thread;
@end

@implementation iTermMultiServerConnection

#pragma mark - Class Method APIs

+ (void)getOrCreateConnectionForNewSessionWithCallback:(iTermCallback<id, iTermMultiServerConnection *> *)callback {
    [self.thread dispatchAsync:^(iTermMultiServerConnectionGlobalState * _Nonnull state) {
        [self findAnyOwnConnectionCreatingIfNeededWithState:state callback:callback];
    }];
}

+ (void)getConnectionForSocketNumber:(int)number
                    createIfPossible:(BOOL)shouldCreate
                            callback:(iTermCallback<id, iTermSwiftErasedGeneric(iTermResult, iTermMultiServerConnection *) *> *)callback {
    RLog(@"Want to get connection for socket %@. shouldCreate=%@", @(number), @(shouldCreate));
    [self.thread dispatchAsync:^(iTermMultiServerConnectionGlobalState * _Nonnull state) {
        [self connectionForSocketNumber:number
                       createIfPossible:shouldCreate
                                  state:state
                               callback:callback];
    }];
}

#pragma mark - Private Class Methods

+ (iTermThread<iTermMultiServerConnectionGlobalState *> *)thread {
    static iTermThread<iTermMultiServerConnectionGlobalState *> *thread;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        thread = [iTermThread withLabel:@"com.iterm2.multi-server-registry"
                           stateFactory:^iTermSynchronizedState * _Nullable(dispatch_queue_t  _Nonnull queue) {
            return [[iTermMultiServerConnectionGlobalState alloc] initWithQueue:queue];
        }];
    });
    return thread;
}

+ (void)findAnyOwnConnectionCreatingIfNeededWithState:(iTermMultiServerConnectionGlobalState *)state
                                             callback:(iTermCallback<id, iTermMultiServerConnection *> *)callback {
    DLog(@"findAnyOwnConnectionCreatingIfNeededWithState");
    [state check];

    // Only a server this process launched attributes its jobs to the running app. A server
    // adopted from an earlier instance names a dead responsible process, so jobs started under
    // it lose TCC permissions such as Local Network access (issue 12106). Reuse a connection we
    // own, and launch a new server rather than fall back on an adopted one.
    iTermMultiServerConnection *ownConnection =
    [state.registry.allValues it_objectPassingTest:^BOOL(iTermMultiServerConnection *element,
                                                         NSUInteger index,
                                                         BOOL *stop) {
        return element.launchedByThisProcess;
    }];
    if (ownConnection) {
        DLog(@"Reusing connection %@ which this process launched", @(ownConnection.socketNumber));
        [callback invokeWithObject:ownConnection];
        return;
    }

    DLog(@"No connection launched by this process; creating one.");
    [self tryCreatingConnectionStartingAtNumber:1 failures:0 adopted:0 state:state callback:callback];
}

+ (void)tryCreatingConnectionStartingAtNumber:(int)i
                                     failures:(int)failures
                                      adopted:(int)adopted
                                        state:(iTermMultiServerConnectionGlobalState *)state
                                     callback:(iTermCallback<id, iTermMultiServerConnection *> *)callback {
    // Skip numbers already in the registry: -connectionForSocketNumber: returns the existing
    // connection for those, which would hand back an adopted server instead of launching ours.
    const int number = [iTermMultiServerSocketNumbers firstUnusedNumberFrom:i
                                                                     inUse:state.registry.allKeys];
    DLog(@"tryCreatingConnectionStartingAtNumber: %@ (requested %@)", @(number), @(i));
    [self connectionForSocketNumber:number
                   createIfPossible:YES
                              state:state
                           callback:[self.thread newCallbackWithBlock:^(iTermMultiServerConnectionGlobalState *state,
                                                                        iTermSwiftErasedGeneric(iTermResult, iTermMultiServerConnection *) *result) {
        [result handleObject:
         ^(iTermMultiServerConnection * _Nonnull object) {
            if (object.launchedByThisProcess) {
                [callback invokeWithObject:object];
                return;
            }
            // A live server from an earlier instance was listening on this socket, so we
            // attached instead of launching. Its jobs would be attributed to a dead process,
            // so keep looking for a number where we can launch our own.
            DLog(@"Socket %@ has a server this process did not launch; trying the next number.",
                 @(number));
            // Nothing went wrong here, so this must not consume the hard-failure budget.
            // Attaching registered this number, so the next iteration is guaranteed to try a
            // higher one; the ceiling only guards against a pathological walk.
            if (adopted >= iTermMultiServerMaxForeignServersToSkip) {
                RLog(@"Giving up looking for a socket to launch our own server on after "
                     @"skipping %@ servers this process did not launch.", @(adopted));
                [callback invokeWithObject:nil];
                return;
            }
            [self tryCreatingConnectionStartingAtNumber:number + 1
                                               failures:failures
                                                adopted:adopted + 1
                                                  state:state
                                               callback:callback];
        } error:
         ^(NSError * _Nonnull error) {
            DLog(@"tryCreatingConnectionStartingAtNumber: Failed, trying the next number.");
            if (failures >= 5) {
                [callback invokeWithObject:nil];
                return;
            }
            [self tryCreatingConnectionStartingAtNumber:number + 1
                                               failures:failures + 1
                                                adopted:adopted
                                                  state:state
                                               callback:callback];
        }];
    }]];
}

+ (BOOL)available {
    return [self pathIsSafe:[self pathForNumber:1000]];
}

+ (void)connectionForSocketNumber:(int)number
                 createIfPossible:(BOOL)shouldCreate
                            state:(iTermMultiServerConnectionGlobalState *)globalState
                         callback:(iTermCallback<id, iTermSwiftErasedGeneric(iTermResult, iTermMultiServerConnection *) *> *)callback {
    iTermMultiServerConnection *result = globalState.registry[@(number)];
    if (result) {
        DLog(@"Already have a good server connection for %@", @(number));
        [callback invokeWithObject:[iTermResult withObject:result]];
        return;
    }

    NSMutableArray<iTermCallback *> *pendingCallbacks = globalState.pending[@(number)];
    if (pendingCallbacks) {
        DLog(@"Add to pending callback for socket %@", @(number));
        [pendingCallbacks addObject:callback];
        return;
    }

    result = [[self alloc] initWithSocketNumber:number];
    assert(result);

    globalState.pending[@(number)] = [NSMutableArray arrayWithObject:callback];

    DLog(@"Don't have an existing or pending connection for %@", @(number));
    [result.thread dispatchAsync:^(iTermMultiServerPerConnectionState * _Nullable connectionState) {
        iTermFileDescriptorMultiClient *client = connectionState.client;
        if (shouldCreate) {
            // Attach or launch
            DLog(@"Attach or launch socket %@", @(number));
            [client attachToOrLaunchNewDaemonWithCallback:[self.thread newCallbackWithBlock:^(iTermMultiServerConnectionGlobalState *globalState, NSNumber *statusNumber) {
                if (client.didLaunchDaemon) {
                    // Record even when the handshake failed. We forked that server, so if it
                    // is still running, a later attach must not mistake it for one left by an
                    // earlier run of the app.
                    [[iTermForkedServerRegistry sharedInstance] recordSocketNumber:number];
                }
                iTermResult *resultObject;
                if (!statusNumber.boolValue) {
                    RLog(@"Failed to attach or launch socket %@", @(number));
                    resultObject = [iTermResult withError:self.cannotConnectError];
                } else {
                    RLog(@"Succeeded to attach or launch socket %@", @(number));
                    resultObject = [iTermResult withObject:result];
                    [self addConnection:result number:number state:globalState];
                }
                [self invokePendingCallbacksForSocketNumber:number
                                                      state:globalState
                                                     result:resultObject];
            }]];
            return;
        }

        // Attach
        DLog(@"Attach to %@", @(number));
        [connectionState.client attachWithCallback:[self.thread newCallbackWithBlock:^(iTermMultiServerConnectionGlobalState *globalState, NSNumber *statusNumber) {
            if (!statusNumber.boolValue) {
                RLog(@"Attach failed for socket %@", @(number));
                [self invokePendingCallbacksForSocketNumber:number
                                                      state:globalState
                                                     result:[iTermResult withError:self.cannotConnectError]];
            } else {
                [self addConnection:result number:number state:globalState];
                RLog(@"Attach succeeded for socket %@", @(number));
                [self invokePendingCallbacksForSocketNumber:number
                                                      state:globalState
                                                     result:[iTermResult withObject:result]];
            }
        }]];
    }];
}

+ (void)invokePendingCallbacksForSocketNumber:(int)number
                                        state:(iTermMultiServerConnectionGlobalState *)globalState
                                       result:(iTermResult *)resultObject {
    NSMutableArray<iTermCallback *> *pendingCallbacks = globalState.pending[@(number)];
    [globalState.pending removeObjectForKey:@(number)];
    for (iTermCallback *callback in pendingCallbacks) {
        DLog(@"Running pending callback for %@ with result %@", @(number), resultObject);
        [callback invokeWithObject:resultObject];
    }
}

+ (NSError *)cannotConnectError {
    return [NSError errorWithDomain:iTermFileDescriptorMultiClientErrorDomain
                               code:iTermFileDescriptorMultiClientErrorCannotConnect
                           userInfo:nil];
}

+ (void)addConnection:(iTermMultiServerConnection *)result
               number:(NSInteger)number
                state:(iTermMultiServerConnectionGlobalState *)state {
    RLog(@"Register connection number %@", @(number));
    state.registry[@(number)] = result;
}

+ (BOOL)pathIsSafe:(NSString *)path {
    if (!path) {
        return NO;
    }
    struct sockaddr_un addr;
    return (strlen(path.UTF8String) + 1 < sizeof(addr.sun_path));
}

+ (NSString *)pathForNumber:(int)number {
    return [self pathForNumber:number
   applicationSupportDirectory:[[NSFileManager defaultManager] applicationSupportDirectory]
                 homeDirectory:NSHomeDirectory()
                     suiteName:[iTermUserDefaults customSuiteName]
            suiteDirectoryName:[iTermUserDefaults customSuiteDirectoryName]];
}

+ (BOOL)ensureSocketDirectory:(NSString *)path {
    NSFileManager *manager = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    if ([manager fileExistsAtPath:path isDirectory:&isDirectory]) {
        return isDirectory;
    }
    if ([manager createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:nil]) {
        return YES;
    }
    // Another caller may have created it between the check and mkdir.
    return [manager fileExistsAtPath:path isDirectory:&isDirectory] && isDirectory;
}

+ (NSString *)pathForNumber:(int)number
applicationSupportDirectory:(nullable NSString *)appSupportPath
              homeDirectory:(NSString *)homedir
                  suiteName:(nullable NSString *)suiteName
         suiteDirectoryName:(nullable NSString *)suiteDirectoryName {
    // Normally use application support for the socket because that's where we keep everything
    // else. But for some users the path may be too long to fit in sockaddr_un.sun_path, in which
    // case we'll fall back to their home directory.
    //
    // Both appSupport and the dotdir fallback are already per-suite directories (e.g.
    // ~/Library/Application Support/{suite}/ and ~/.{suite}/), so the filename does not need to
    // re-encode the suite name.
    NSString *normalFilename = [NSString stringWithFormat:@"iterm2-daemon-%d.socket", number];
    NSURL *normalURL = nil;
    if (appSupportPath) {
        // Transitional: 3.7 betas before the fix for issue 12860 named the socket file
        // {suite}-daemon-N.socket. If such a file already exists, prefer it so we don't
        // strand a daemon that's still alive at the old path.
        if (suiteName) {
            NSString *legacyFilename = [NSString stringWithFormat:@"%@-daemon-%d.socket", suiteName, number];
            NSString *legacyPath = [appSupportPath stringByAppendingPathComponent:legacyFilename];
            if ([self pathIsSafe:legacyPath] &&
                [[NSFileManager defaultManager] fileExistsAtPath:legacyPath]) {
                return legacyPath;
            }
        }
        normalURL = [[NSURL fileURLWithPath:appSupportPath] URLByAppendingPathComponent:normalFilename];
        if ([self pathIsSafe:normalURL.path] && [[NSFileManager defaultManager] directoryIsWritable:appSupportPath]) {
            return normalURL.path;
        }
    }

    NSString *dotdirName = suiteDirectoryName
        ? [NSString stringWithFormat:@".%@", suiteDirectoryName]
        : @".iterm2";
    NSString *dotdir = [homedir stringByAppendingPathComponent:dotdirName];
    NSString *shortFilename = [NSString stringWithFormat:@"%d.socket", number];
    NSURL *shortURL = [[NSURL fileURLWithPath:dotdir] URLByAppendingPathComponent:shortFilename];

    // Try to create the dot directory (e.g., ~/.iterm2 or ~/.{suite})
    // NOTE: If this fails we return the known-to-be-too-long normal path. It is important to check
    // that the path is legal before using it.
    return [self ensureSocketDirectory:dotdir] ? shortURL.path : normalURL.path;
}

#pragma mark - Instance Methods

- (instancetype)initWithSocketNumber:(int)number {
    self = [super init];
    if (self) {
        _thread = [iTermThread withLabel:@"com.iterm2.multi-server-conn" stateFactory:^iTermSynchronizedState * _Nullable(dispatch_queue_t  _Nonnull queue) {
            NSString *const path = [self.class pathForNumber:number];
            iTermFileDescriptorMultiClient *client = [[iTermFileDescriptorMultiClient alloc] initWithPath:path];
            client.delegate = self;
            return [[iTermMultiServerPerConnectionState alloc] initWithQueue:queue client:client];
        }];
        _socketNumber = number;
    }
    return self;
}

#pragma mark - Instance Method APIs

- (pid_t)pid {
    __block pid_t pid;
    [_thread dispatchSync:^(iTermMultiServerPerConnectionState * _Nullable state) {
        pid = state.client.serverPID;
    }];
    return pid;
}

- (BOOL)launchedByThisProcess {
    // Recorded when this process forks a server, so it stays true for a later client that
    // re-attaches to that same server after the original client was torn down.
    return [[iTermForkedServerRegistry sharedInstance] everLaunchedServerOnSocketNumber:self.socketNumber];
}

- (NSArray<iTermFileDescriptorMultiClientChild *> *)unattachedChildren {
    __block NSArray<iTermFileDescriptorMultiClientChild *> *result;
    [_thread dispatchSync:^(iTermMultiServerPerConnectionState * _Nullable state) {
        result = state.unattachedChildren;
    }];
    return result;
}

- (void)attachToProcessID:(pid_t)pid
                 callback:(iTermCallback<id, iTermFileDescriptorMultiClientChild *> *)callback {
    [_thread dispatchAsync:^(iTermMultiServerPerConnectionState * _Nullable state) {
        iTermFileDescriptorMultiClientChild *child =
        [state.unattachedChildren it_objectPassingTest:^BOOL(iTermFileDescriptorMultiClientChild *element,
                                                             NSUInteger index,
                                                             BOOL *stop) {
            return element.pid == pid;
        }];
        if (!child) {
            RLog(@"Failed to attach to child with pid %@ - not in unattached children", @(pid));
            [callback invokeWithObject:nil];
            return;
        }
        RLog(@"Attached to pid %@. Remove unattached child", @(pid));
        [state.unattachedChildren removeObject:child];
        [callback invokeWithObject:child];
    }];
}

// These C pointers live until the callback is run.
- (void)launchWithTTYState:(iTermTTYState)ttyState
                   argpath:(const char *)argpath
                      argv:(char **)argv
                initialPwd:(const char *)initialPwd
                newEnviron:(char **)newEnviron
                  callback:(iTermCallback<id, iTermSwiftErasedGeneric(iTermResult, iTermFileDescriptorMultiClientChild *) *> *)callback {
    DLog(@"begin");
    [_thread dispatchAsync:^(iTermMultiServerPerConnectionState * _Nullable state) {
        DLog(@"dispatched");
        if (!state.client) {
            DLog(@"No client");
            NSError *error = [NSError errorWithDomain:iTermFileDescriptorMultiClientErrorDomain
                                                 code:iTermFileDescriptorMultiClientErrorCodeConnectionLost
                                             userInfo:nil];
            [callback invokeWithObject:[iTermResult withError:error]];
            return;
        }

        [state.client launchChildWithExecutablePath:argpath
                                               argv:argv
                                        environment:newEnviron
                                                pwd:initialPwd
                                           ttyState:ttyState
                                           callback:callback];
    }];
}

// Called on job manager's queue from queueAttachToServer:withProcessID:task: and queueKillWithMode:
- (void)waitForChild:(iTermFileDescriptorMultiClientChild *)child
  removePreemptively:(BOOL)removePreemptively
            callback:(iTermCallback<id, iTermSwiftErasedGeneric(iTermResult, NSNumber *) *> *)callback {
    [_thread dispatchAsync:^(iTermMultiServerPerConnectionState * _Nullable state) {
        if (!state.client) {
            NSError *error = [NSError errorWithDomain:iTermFileDescriptorMultiClientErrorDomain
                                                 code:iTermFileDescriptorMultiClientErrorCodeConnectionLost
                                             userInfo:nil];
            [callback invokeWithObject:[iTermResult withError:error]];
            return;
        }
        [state.client waitForChild:child removePreemptively:removePreemptively callback:callback];
    }];
}

- (void)setCloneState:(NSString *)cloneState forChild:(iTermFileDescriptorMultiClientChild *)child {
    [_thread dispatchAsync:^(iTermMultiServerPerConnectionState * _Nullable state) {
        [state.client setCloneState:cloneState forChild:child];
    }];
}

#pragma mark - iTermFileDescriptorMultiClientDelegate

- (void)fileDescriptorMultiClient:(iTermFileDescriptorMultiClient *)client
                 didDiscoverChild:(iTermFileDescriptorMultiClientChild *)child {
    [_thread dispatchAsync:^(iTermMultiServerPerConnectionState * _Nullable state) {
        RLog(@"Discovered child %@. Add to unattached children.", child);
        [state.unattachedChildren addObject:child];
    }];
}

- (void)fileDescriptorMultiClientDidClose:(iTermFileDescriptorMultiClient *)client {
    [[iTermMultiServerConnection thread] dispatchAsync:^(iTermMultiServerConnectionGlobalState * _Nullable state) {
        [state.registry removeObjectForKey:@(self.socketNumber)];
        [self.thread dispatchAsync:^(iTermMultiServerPerConnectionState * _Nullable state) {
            assert(client == state.client);
            state.client.delegate = nil;
            state.client = nil;
        }];
    }];
}

- (void)fileDescriptorMultiClient:(iTermFileDescriptorMultiClient *)client
                childDidTerminate:(iTermFileDescriptorMultiClientChild *)child {
    [client waitForChild:child
      removePreemptively:NO
                callback:nil];
}

@end
