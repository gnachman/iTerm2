//
//  iTermAPIServer.m
//  iTerm2
//
//  Created by George Nachman on 11/3/16.
//
//

#import "iTermAPIServer.h"
#import "iTerm2SharedARC-Swift.h"

#import "Api.pbobjc.h"
#import "DebugLogging.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermHTTPConnection.h"
#import "iTermLSOF.h"
#import "iTermWebSocketConnection.h"
#import "iTermWebSocketFrame.h"
#import "iTermSocket.h"
#import "iTermSocketAddress.h"
#import "NSArray+iTerm.h"
#import "NSFileManager+iTerm.h"
#import "NSObject+iTerm.h"

#import <objc/runtime.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <fcntl.h>
#include <unistd.h>

#import <Cocoa/Cocoa.h>

NSString *const iTermAPIServerDidReceiveMessage = @"iTermAPIServerDidReceiveMessage";
NSString *const iTermAPIServerWillSendMessage = @"iTermAPIServerWillSendMessage";
NSString *const iTermAPIServerConnectionRejected = @"iTermAPIServerConnectionRejected";
NSString *const iTermAPIServerConnectionAccepted = @"iTermAPIServerConnectionAccepted";
NSString *const iTermAPIServerConnectionClosed = @"iTermAPIServerConnectionClosed";

// State shared between main thread and execution thread for a
// mainthread-blocking iTerm2-to-script RPC.
@interface iTermBlockingRPC : NSObject
@property (atomic, strong) dispatch_group_t group;
@property (atomic, strong) NSString *rpcID;
@property (atomic, strong) NSError *error;
@property (atomic, strong) ITMServerOriginatedRPCResultRequest *result;
@end

@implementation iTermBlockingRPC
@end

@interface iTermAPIServer()<iTermWebSocketConnectionDelegate>
@end

@interface iTermAPIRequest : NSObject
@property (nonatomic, weak) id<iTermAPIServerConnection> connection;
@property (nonatomic) ITMClientOriginatedMessage *request;
@property (nonatomic) NSData *data;
@end

@implementation iTermAPIRequest
@end

@interface iTermAPITransaction : NSObject
@property (nonatomic, weak) id<iTermAPIServerConnection> connection;

- (void)wait;
- (void)signal;

// Enqueue a request. You normally call -signal after this.
- (void)addRequest:(iTermAPIRequest *)request;

// Dequeue a request. You normally call -wait before this.
- (iTermAPIRequest *)dequeueRequestFromAnyConnection:(BOOL)anyConnection;
@end

@implementation iTermAPITransaction {
    NSMutableArray<iTermAPIRequest *> *_requests;
    NSInteger _base;
    dispatch_semaphore_t _sema;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _sema = dispatch_semaphore_create(0);
        _requests = [NSMutableArray array];
    }
    return self;
}

- (void)wait {
    dispatch_semaphore_wait(_sema, DISPATCH_TIME_FOREVER);
}

- (void)signal {
    dispatch_semaphore_signal(_sema);
}

- (void)addRequest:(iTermAPIRequest *)request {
    @synchronized(self) {
        [_requests addObject:request];
    }
}

- (iTermAPIRequest *)dequeueRequestFromAnyConnection:(BOOL)anyConnection {
    @synchronized(self) {
        if (anyConnection) {
            iTermAPIRequest *request = _requests.firstObject;
            if (request) {
                [_requests removeObjectAtIndex:0];
            }
            return request;
        } else {
            while (_requests.count > _base) {
                iTermAPIRequest *request = _requests[_base];
                if (request.connection == self.connection) {
                    [_requests removeObjectAtIndex:_base];
                    return request;
                }
                _base++;
            }
            return nil;
        }
    }
}

@end

@interface iTermAPIServer()
@property (atomic) iTermAPITransaction *transaction;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (atomic, strong) iTermBlockingRPC *blockingRPC;  // _executionQueue
@end

@implementation iTermAPIServer {
    iTermSocket *_unixSocket;
    NSMutableDictionary<id, id<iTermAPIServerConnection>> *_connections;  // _queue
    dispatch_queue_t _executionQueue;
    NSMutableArray<iTermHTTPConnection *> *_pendingConnections;  // _queue
    BOOL _socketReady;  // main queue
    NSMutableArray<void (^)(void)> *_whenReadyBlocks;  // main queue
    int _lockFd;  // flock held for the lifetime of the listening server; -1 when not held
    // Live in-process connections per Script Console key (main queue). The console entry
    // is keyed by `key`, but many it2 connections in one ssh session share a key, so we
    // ref-count and post Accepted only on the first and Closed only on the last.
    NSCountedSet *_inProcessConnectionKeys;  // main queue
    BOOL _stopped;  // _queue: set by queueStop so a concurrent register aborts, not orphans
}

+ (instancetype)sharedInstance {
    static id instance;
    @synchronized (self) {
        if (!instance) {
            instance = [[self alloc] init];
        }
    }
    return instance;
}

+ (NSString *)folderForUnixSocket {
    return [[[NSFileManager defaultManager] applicationSupportDirectory] stringByAppendingPathComponent:@"private"];
}

+ (NSString *)unixSocketPath {
    return [[self folderForUnixSocket] stringByAppendingPathComponent:@"socket"];
}

+ (NSString *)unixSocketLockPath {
    return [[self folderForUnixSocket] stringByAppendingPathComponent:@"socket.lock"];
}

- (instancetype)init {
    return [self initListening:YES];
}

#if DEBUG
- (instancetype)initWithoutListening {
    return [self initListening:NO];
}
#endif

- (instancetype)initListening:(BOOL)listening {
    self = [super init];
    if (self) {
        _lockFd = -1;
        _connections = [[NSMutableDictionary alloc] init];
        _inProcessConnectionKeys = [[NSCountedSet alloc] init];
        _unixSocket = [iTermSocket unixDomainSocket];
        if (!_unixSocket) {
            RLog(@"Failed to create unix socket");
            return nil;
        }
        _pendingConnections = [NSMutableArray array];
        _queue = dispatch_queue_create("com.iterm2.apisockets", NULL);
        _executionQueue = dispatch_queue_create("com.iterm2.apiexec", DISPATCH_QUEUE_SERIAL);

        if (listening && ![self listenOnUnixSocket]) {
            return nil;
        }
    }
    return self;
}

- (void)dealloc {
    if (_lockFd >= 0) {
        close(_lockFd);
        _lockFd = -1;
    }
}

// Take an exclusive, non-blocking advisory lock on socket.lock in the same
// directory as the API socket. This prevents a second iTerm2 process that
// shares this application-support directory (same -suite, or both with no
// -suite) from silently unlink()ing the running instance's socket and
// rebinding to the path. Lock is released automatically when the process
// exits or _lockFd is closed.
- (BOOL)acquireSocketLock {
    NSString *lockPath = [iTermAPIServer unixSocketLockPath];
    int fd = open(lockPath.UTF8String, O_RDWR | O_CREAT | O_CLOEXEC, S_IRUSR | S_IWUSR);
    if (fd < 0) {
        RLog(@"Failed to open API socket lock file %@: %s", RLogRedact(lockPath, @"[path]"), strerror(errno));
        return NO;
    }
    if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
        RLog(@"Failed to acquire API socket lock at %@ (%s). Another iTerm2 "
             @"instance appears to be using this application-support directory; "
             @"refusing to start the API server to avoid clobbering its socket.",
             RLogRedact(lockPath, @"[path]"), strerror(errno));
        close(fd);
        return NO;
    }
    _lockFd = fd;
    return YES;
}

- (BOOL)listenOnUnixSocket {
    iTermSocketAddress *socketAddress = nil;
    NSString *path = [iTermAPIServer unixSocketPath];
    [[NSFileManager defaultManager] createDirectoryAtPath:[iTermAPIServer folderForUnixSocket]
                              withIntermediateDirectories:YES
                                               attributes:@{ NSFilePosixPermissions: @(S_IRWXU) }
                                                    error:nil];
    if (![self acquireSocketLock]) {
        return NO;
    }
    socketAddress = [iTermSocketAddress socketAddressWithPath:path];
    unlink(path.UTF8String);
    if (![_unixSocket bindToAddress:socketAddress]) {
        RLog(@"Failed to bind");
        return NO;
    }
    chmod([iTermAPIServer unixSocketPath].UTF8String, (S_IRUSR | S_IWUSR));
    // Grants made for an earlier server don't carry over, and new ones are marked beside this
    // socket for it2 to find.
    [[iTermIT2ParentGrants shared] didBindSocketAtPath:path];

    // As deep a queue as the system allows (it caps this at kern.ipc.somaxconn). it2 run in a
    // burst, as by a program's hooks, connects many times at once, and a full queue refuses the
    // excess outright.
    BOOL ok = [_unixSocket listenWithBacklog:SOMAXCONN accept:^(int fd, iTermSocketAddress *clientAddress, NSNumber *euid) {
        [self didAcceptConnectionOnFileDescriptor:fd fromAddress:clientAddress euid:euid retries:1];
    }];
    if (!ok) {
        RLog(@"Failed to listen");
        return NO;
    }

    [self setSocketReady];
    return YES;
}

- (void)setSocketReady {
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_socketReady = YES;
        NSArray<void (^)(void)> *blocks = self->_whenReadyBlocks;
        self->_whenReadyBlocks = nil;
        for (void (^block)(void) in blocks) {
            block();
        }
    });
}

- (BOOL)socketReady {
    return _socketReady;
}

- (void)whenReadyRunBlock:(void (^)(void))block {
    if (_socketReady) {
        block();
        return;
    }
    if (!_whenReadyBlocks) {
        _whenReadyBlocks = [NSMutableArray array];
    }
    [_whenReadyBlocks addObject:[block copy]];
}

- (void)postAPINotification:(ITMNotification *)notification toConnectionKey:(NSString *)connectionKey {
    dispatch_async(_queue, ^{
        DLog(@"Private queue: posting API notification - begin");
        id<iTermAPIServerConnection> webSocketConnection = self->_connections[connectionKey];
        if (webSocketConnection) {
            ITMServerOriginatedMessage *response = [[ITMServerOriginatedMessage alloc] init];
            response.notification = notification;
            dispatch_async(self->_executionQueue, ^{
                [self sendResponse:response onConnection:webSocketConnection];
            });
        }
        DLog(@"Private queue: posting API notification - done");
    });
}

#pragma mark - In-process dispatch

- (void)registerInProcessConnection:(id<iTermAPIServerConnection>)connection
                        displayName:(NSString *)displayName {
    id key = connection.key;
    DLog(@"registerInProcessConnection guid=%@ key=%@ displayName=%@", connection.guid, key, displayName);
    dispatch_async(_queue, ^{
        if (self->_stopped) {
            // queueStop already ran on this queue, so inserting now would leave a
            // connection that the abort-all sweep never touched -> its receiver would hang
            // forever. Abort it here (unblocks the receiver) and create no console entry.
            DLog(@"registerInProcessConnection: server stopped; aborting %@", connection.guid);
            [connection abortWithCompletion:^{}];
            return;
        }
        self->_connections[connection.guid] = connection;
        // Make the channel visible in the Script Console (creates its history entry), only
        // once it is actually registered. Many it2 connections in one ssh session share a
        // key; only the first creates the entry (see -unregisterInProcessConnection:).
        dispatch_async(dispatch_get_main_queue(), ^{
            const BOOL first = [self->_inProcessConnectionKeys countForObject:key] == 0;
            [self->_inProcessConnectionKeys addObject:key];
            if (first) {
                // Include `reason` (as the socket path does) so the Script Console logs the
                // origin instead of "Connection accepted: (null)".
                [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerConnectionAccepted
                                                                    object:key
                                                                  userInfo:@{ @"reason": displayName ?: @"it2",
                                                                              @"job": displayName ?: @"it2",
                                                                              @"pids": @[] }];
            }
        });
    });
}

// KNOWN COUPLING (it2-over-ssh): this funnels the in-process request through the same
// enqueueOrDispatchRequest path as the Python websocket, which gates on the single server-wide
// self.transaction. If ANY other API client currently holds an open transaction, this request
// is parked in that transaction (addRequestToTransaction, no signal) until the transaction
// ends -- and the it2 client side blocks its background thread in
// iTermIt2APIChannel.receiveMessageAndReturnError: with no timeout. So a long-lived/wedged
// foreign transaction hangs a remote `it2 ...` command until it ends (or the remote
// disconnects / Ctrl-Cs). A proper fix (dispatch in-process requests outside foreign-
// transaction gating, since they are independently authorized, or move the in-process channel
// to an event-driven receive) is deferred with the broader synchronous-receive redesign, since
// bypassing the transaction would change its cross-client exclusivity semantics.
- (void)dispatchInProcessRequest:(ITMClientOriginatedMessage *)request
                      connection:(id<iTermAPIServerConnection>)connection {
    DLog(@"dispatchInProcessRequest guid=%@", connection.guid);
    __weak __typeof(self) weakSelf = self;
    dispatch_async(_executionQueue, ^{
        // In-process clients have no wire data. Serialize once off the main thread for history.
        [weakSelf enqueueOrDispatchRequest:request data:request.data onConnection:connection];
    });
}

- (void)unregisterInProcessConnection:(id<iTermAPIServerConnection>)connection {
    NSString *guid = connection.guid;
    id key = connection.key;
    DLog(@"unregisterInProcessConnection guid=%@ key=%@", guid, key);
    dispatch_async(_queue, ^{
        // Was this connection registered on THIS server instance? A connection whose
        // server was stopped (queueStop already cleared _connections and -stop posted its
        // Closed), or which belongs to an earlier server after the API was re-enabled, is
        // NOT here -- and must not touch this server's Script Console refcount, or it would
        // double-post Closed, or prematurely close an unrelated live entry sharing the key.
        const BOOL wasRegistered = (self->_connections[guid] != nil);
        [self->_connections removeObjectForKey:guid];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_delegate apiServerDidCloseConnectionWithKey:guid];
            if (!wasRegistered) {
                return;
            }
            // Close the Script Console entry only when the last connection sharing this key
            // goes away, so a quick command does not stop the entry while a long-lived
            // `it2 monitor --follow` on the same session is still streaming.
            [self->_inProcessConnectionKeys removeObject:key];
            if ([self->_inProcessConnectionKeys countForObject:key] == 0) {
                [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerConnectionClosed
                                                                    object:key];
            }
        });
    });
    dispatch_async(_executionQueue, ^{
        if (self.transaction.connection == connection) {
            iTermAPITransaction *transaction = self.transaction;
            self.transaction = nil;
            [transaction signal];
        }
    });
}

- (void)stopAcceptingConnections {
    DLog(@"stopAcceptingConnections");
    [_unixSocket close];
    _unixSocket = nil;
}

- (void)stop {
    self.delegate = nil;
    [[iTermIT2ParentGrants shared] didStopServer];
    [_unixSocket close];
    _unixSocket = nil;
    if (_lockFd >= 0) {
        close(_lockFd);
        _lockFd = -1;
    }
    dispatch_sync(_queue, ^{
        DLog(@"Private queue: stop - begin");
        [self->_pendingConnections enumerateObjectsUsingBlock:^(iTermHTTPConnection * _Nonnull connection, NSUInteger idx, BOOL * _Nonnull stop) {
            [connection closeConnection];
        }];
        [self->_pendingConnections removeAllObjects];
        [self queueStop];
        DLog(@"Private queue: stop - done");
    });
    // queueStop aborts in-process connections (which wakes their receivers) but does not
    // go through -unregisterInProcessConnection:, and that unregister no-ops anyway once
    // the API is being torn down. So close their Script Console entries here, or an
    // `it2 monitor --follow` streaming when the API is disabled stays "running" forever.
    // _inProcessConnectionKeys is main-queue-confined.
    dispatch_async(dispatch_get_main_queue(), ^{
        for (id key in [self->_inProcessConnectionKeys copy]) {  // NSCountedSet yields distinct keys
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerConnectionClosed
                                                                object:key];
        }
        [self->_inProcessConnectionKeys removeAllObjects];
    });
}

// _queue
- (void)queueStop {
    DLog(@"queueStop");
    _stopped = YES;  // a register enqueued after this aborts its connection (see below)
    [_connections enumerateKeysAndObjectsUsingBlock:^(id  _Nonnull key, id<iTermAPIServerConnection> _Nonnull conn, BOOL * _Nonnull stop) {
        [conn abortWithCompletion:^{}];
    }];
    [_connections removeAllObjects];
}

- (NSString *)libraryVersionForConnectionKey:(NSString *)connectionKey {
    __block NSString *result = nil;
    dispatch_sync(_queue, ^{
        result = self->_connections[connectionKey].libraryVersion;
    });
    return result;
}

- (NSString *)websocketKeyForConnectionKey:(NSString *)connectionKey {
    __block NSString *result = nil;
    dispatch_sync(_queue, ^{
        DLog(@"Private queue: get result - begin");
        result = self->_connections[connectionKey].key;
        DLog(@"Private queue: get result - done");
    });
    return result;

}

- (void)didAcceptConnectionOnFileDescriptor:(int)fd
                                fromAddress:(iTermSocketAddress *)address
                                       euid:(NSNumber *)euid
                                    retries:(NSInteger)retries {
    RLog(@"Accepted connection");
    dispatch_queue_t queue = _queue;
    dispatch_async(queue, ^{
        DLog(@"Private queue: accept - begin");
        iTermHTTPConnection *connection = [[iTermHTTPConnection alloc] initWithFileDescriptor:fd
                                                                                clientAddress:address
                                                                                         euid:euid];
        [self->_pendingConnections addObject:connection];
        [self reallyDidAcceptConnection:connection retries:retries];
        DLog(@"Private queue: accept - done");
    });
}

// run on _queue
- (void)reallyDidAcceptConnection:(iTermHTTPConnection *)connection
                          retries:(NSInteger)retries {
    DLog(@"reallyDidAcceptConnection with retries=%@", @(retries));
    if (!connection.euid || connection.euid.unsignedIntValue != geteuid()) {
        RLog(@"Deny bad euid %@ != mine of %@", connection.euid, @(geteuid()));
        dispatch_async(connection.queue, ^{
            NSString *reason = [NSString stringWithFormat:@"Peer's euid of %@ not equal to my euid of %@",
                                connection.euid, @(geteuid())];
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerConnectionRejected
                                                                object:nil
                                                              userInfo:@{ @"reason": reason }];
            [connection unauthorized];
        });
        return;
    }

    [self startRequestOnConnection:connection pids:@[] completion:^(BOOL ok, NSString *reason) {
        [self->_pendingConnections removeObject:connection];
        if (!ok) {
            RLog(@"Reject unix domain socket connection: %@", reason);
            dispatch_async(connection.queue, ^{
                [connection unauthorized];
            });
        }
    }];
}

// _queue
- (void)startRequestOnConnection:(iTermHTTPConnection *)connection pids:(NSArray<NSNumber *> *)pids completion:(void (^)(BOOL, NSString *))completion {
    DLog(@"startRequest for pids %@", pids);
    dispatch_async(connection.queue, ^{
        DLog(@"On connection queue now");
        NSURLRequest *request = [connection readRequest];
        dispatch_async(self->_queue, ^{
            DLog(@"Private queue: really start request - begin");
            [self reallyStartRequestOnConnection:connection pids:pids request:request completion:completion];
            DLog(@"Private queue: really start request - done");
        });
    });
}

// queue
// completion called on queue
- (void)reallyStartRequestOnConnection:(iTermHTTPConnection *)connection
                                  pids:(NSArray<NSNumber *> *)pids
                               request:(NSURLRequest *)request
                            completion:(void (^)(BOOL, NSString *))completion {
    if (!request) {
        dispatch_async(connection.queue, ^{
            [connection badRequest];
        });
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerConnectionRejected
                                                                object:nil
                                                              userInfo:@{ @"reason": @"Failed to read request from connection",
                                                                          @"pids": pids }];
        });
        completion(NO, @"Failed to read request from HTTP connection");
        return;
    }
    if (![request.URL.path isEqualToString:@"/"]) {
        dispatch_async(connection.queue, ^{
            [connection badRequest];
        });
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerConnectionRejected
                                                                object:nil
                                                              userInfo:@{ @"reason": [NSString stringWithFormat:@"Bad request. URL path was %@, but should be /", request.URL.path],
                                                                          @"pids": pids }];
        });
        completion(NO, [NSString stringWithFormat:@"Path %@ not known", request.URL.path]);
        return;
    }
    NSString *authReason = nil;
    iTermWebSocketConnection *webSocketConnection = [iTermWebSocketConnection newWebSocketConnectionForRequest:request
                                                                                                    connection:connection
                                                                                                        reason:&authReason];
    if (webSocketConnection) {
        DLog(@"Popping off to the main queue");
        dispatch_async(dispatch_get_main_queue(), ^{
            DLog(@"On the main queue now");
            NSString *reason = nil;
            NSString *displayName = nil;
            const BOOL disableAuthUI = request.allHTTPHeaderFields[@"x-iterm2-disable-auth-ui"] != nil;
            assert(connection.clientAddress.addressFamily == AF_UNIX);
            DLog(@"Request authorization from delegate");
            const BOOL ok = [self.delegate apiServerAuthorizeProcesses:pids
                                                         preauthorized:webSocketConnection.preauthorized
                                               authorizedByParentGrant:webSocketConnection.authorizedByParentGrant
                                                         disableAuthUI:disableAuthUI
                                                          advisoryName:webSocketConnection.advisoryName
                                                                reason:&reason
                                                           displayName:&displayName];
            RLog(@"ok=%@ reason=%@", @(ok), reason);
            if (ok) {
                [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerConnectionAccepted
                                                                    object:webSocketConnection.key
                                                                  userInfo:@{ @"reason": reason ?: [NSNull null],
                                                                              @"job": displayName ?: [NSNull null],
                                                                              @"pids": pids,
                                                                              @"websocket": webSocketConnection }];
                DLog(@"Popping off to the private queue");
                dispatch_async(self->_queue, ^{
                    DLog(@"Private queue: upgrading request to websocket - begin");
                    webSocketConnection.displayName = displayName;
                    webSocketConnection.delegate = self;
                    webSocketConnection.delegateQueue = self->_queue;
                    self->_connections[webSocketConnection.guid] = webSocketConnection;
                    [webSocketConnection handleRequest:request completion:^{
                        dispatch_async(self->_queue, ^{
                            DLog(@"Private queue: run completion block - begin");
                            completion(YES, nil);
                            DLog(@"Private queue: run completion block - done");
                        });
                    }];
                    DLog(@"Private queue: upgrading request to websocket - done");
                });
            } else {
                // it2 first tries without a cookie, in case iTermIT2ParentGrants trusts the program
                // that ran it, and asks for one when refused. Logging each such refusal would fill
                // the Script Console with an entry for nearly every call. Only signed it2 may ask
                // for quiet, and only without a cookie, so a cookie that was tried and failed, and
                // any other program's refusal, is always logged.
                const BOOL quiet = (disableAuthUI &&
                                    webSocketConnection.quietIfRefusedRequested &&
                                    webSocketConnection.peerIsSignedIT2);
                if (quiet) {
                    DLog(@"Quietly refusing: %@", reason);
                } else if (disableAuthUI) {
                    [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerConnectionRejected
                                                                        object:nil
                                                                      userInfo:@{ @"reason": reason ?: @"Unknown reason",
                                                                                  @"job": displayName ?: [NSNull null],
                                                                                  @"pids": pids }];
                } else {
                    [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerConnectionRejected
                                                                        object:request.allHTTPHeaderFields[@"x-iterm2-key"]
                                                                      userInfo:@{ @"reason": reason ?: @"Unknown reason",
                                                                                  @"job": displayName ?: [NSNull null],
                                                                                  @"pids": pids }];
                }
                dispatch_async(connection.queue, ^{
                    [connection unauthorized];
                });
                dispatch_async(self->_queue, ^{
                    DLog(@"Private queue: run completion block 2 - begin");
                    completion(NO, reason);
                    DLog(@"Private queue: run completion block 2 - done");
                });
            }
        });
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerConnectionRejected
                                                                object:request.allHTTPHeaderFields[@"x-iterm2-key"]
                                                              userInfo:@{ @"reason": authReason ?: @"Unknown reason",
                                                                          @"pids": pids }];
        });
        dispatch_async(connection.queue, ^{
            if ([authReason hasPrefix:iTermWebSocketConnectionLibraryVersionTooOldString]) {
                [connection unacceptable];
            } else {
                [connection badRequest];
            }
        });
        completion(NO, authReason);
    }
}

static NSDictionary *iTermAPIMessageUserInfo(NSString *key, GPBMessage *message, NSData *data) {
    return data ? @{ key: message, @"data": data } : @{ key: message };
}

// queue
- (void)sendResponse:(ITMServerOriginatedMessage *)response onConnection:(id<iTermAPIServerConnection>)webSocketConnection {
    DLog(@"Sending response %@", response);
    NSData *data = [response data];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerWillSendMessage
                                                            object:webSocketConnection.key
                                                          userInfo:iTermAPIMessageUserInfo(@"message", response, data)];
    });
    [webSocketConnection sendBinary:data completion:nil];
}

#pragma mark - Transactions

// Runs on execution queue
- (void)dispatchRequestWhileNotInTransaction:(ITMClientOriginatedMessage *)request
                                        data:(NSData *)data
                                  connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITAssertWithMessage(!self.transaction, @"Already in a transaction");

    __weak __typeof(self) weakSelf = self;
    if (request.submessageOneOfCase == ITMClientOriginatedMessage_Submessage_OneOfCase_TransactionRequest) {
        ITMServerOriginatedMessage *response = [self newResponseForRequest:request];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerDidReceiveMessage
                                                                object:webSocketConnection.key
                                                              userInfo:iTermAPIMessageUserInfo(@"request", request, data)];
        });
        if (!request.transactionRequest.begin) {
            dispatch_async(dispatch_get_main_queue(), ^{
                response.transactionResponse = [[ITMTransactionResponse alloc] init];
                response.transactionResponse.status = ITMTransactionResponse_Status_NoTransaction;
                [weakSelf sendResponse:response onConnection:webSocketConnection];
            });
            return;
        }

        iTermAPITransaction *transaction = [[iTermAPITransaction alloc] init];
        transaction.connection = webSocketConnection;
        self.transaction = transaction;

        // Enter the main queue before sending the transaction response. This guarantees the main
        // thread doesn't do anything after that response is sent.
        dispatch_async(dispatch_get_main_queue(), ^{
            dispatch_async(self->_queue, ^{
                DLog(@"Private queue: send response - begin");
                response.transactionResponse = [[ITMTransactionResponse alloc] init];
                response.transactionResponse.status = ITMTransactionResponse_Status_Ok;
                [weakSelf sendResponse:response onConnection:webSocketConnection];
                DLog(@"Private queue: send response - done");
            });
            [weakSelf drainTransaction:transaction];
        });
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf dispatchRequest:request data:data connection:webSocketConnection];
        });
    }
}

// Runs on main queue and blocks it during a transaction.
- (void)drainTransaction:(iTermAPITransaction *)transaction {
    while (1) {
        [transaction wait];
        if (self.transaction != transaction) {
            // Connection must have been terminated.
            break;
        }
        iTermAPIRequest *transactionRequest = [transaction dequeueRequestFromAnyConnection:NO];

        if (transactionRequest.request.submessageOneOfCase == ITMClientOriginatedMessage_Submessage_OneOfCase_TransactionRequest &&
            !transactionRequest.request.transactionRequest.begin) {
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerDidReceiveMessage
                                                                object:transactionRequest.connection.key
                                                              userInfo:iTermAPIMessageUserInfo(@"request",
                                                                                               transactionRequest.request,
                                                                                               transactionRequest.data)];
            // End the transaction by request.
            ITMServerOriginatedMessage *response = [self newResponseForRequest:transactionRequest.request];
            response.transactionResponse = [[ITMTransactionResponse alloc] init];
            response.transactionResponse.status = ITMTransactionResponse_Status_Ok;
            dispatch_async(_queue, ^{
                DLog(@"Private queue: send response 2 - begin");
                [self sendResponse:response onConnection:transactionRequest.connection];
                DLog(@"Private queue: send response 2 - done");
            });
            break;
        }

        [self dispatchRequest:transactionRequest.request
                         data:transactionRequest.data
                   connection:transactionRequest.connection];
    }
    dispatch_async(_executionQueue, ^{
        if (self.transaction == transaction) {
            self.transaction = nil;
        }
        iTermAPIRequest *apiRequest = [transaction dequeueRequestFromAnyConnection:YES];
        while (apiRequest) {
            if (apiRequest.connection) {
                [self enqueueOrDispatchRequest:apiRequest.request
                                          data:apiRequest.data
                                  onConnection:apiRequest.connection];
            }
            apiRequest = [transaction dequeueRequestFromAnyConnection:YES];
        }
    });
}

#pragma mark - Handle incoming RPCs

- (void)finishHandlingRequestWithResponse:(ITMServerOriginatedMessage *)response
                             onConnection:(id<iTermAPIServerConnection>)webSocketConnection {
    dispatch_async(self.queue, ^{
        [self sendResponse:response onConnection:webSocketConnection];
    });
}

- (ITMServerOriginatedMessage *)newResponseForRequest:(ITMClientOriginatedMessage *)request {
    ITMServerOriginatedMessage *response = [[ITMServerOriginatedMessage alloc] init];
    response.id_p = request.id_p;
    return response;
}

- (void)handleTransactionRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];
    response.transactionResponse = [[ITMTransactionResponse alloc] init];
    response.transactionResponse.status = ITMTransactionResponse_Status_AlreadyInTransaction;
    [self finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
}

- (void)handleGetBufferRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerGetBuffer:request.getBufferRequest
                          handler:^(ITMGetBufferResponse *getBufferResponse) {
                              assert(!handled);
                              handled = YES;
                              response.getBufferResponse = getBufferResponse;
                              [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
                          }];
}

- (void)handleGetPromptRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerGetPrompt:request.getPromptRequest handler:^(ITMGetPromptResponse *getPromptResponse) {
        assert(!handled);
        handled = YES;
        response.getPromptResponse = getPromptResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleListPromptsRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerListPrompts:request.listPromptsRequest handler:^(ITMListPromptsResponse *listPromptsResponse) {
        assert(!handled);
        handled = YES;
        response.listPromptsResponse = listPromptsResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleScreenshotRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerScreenshot:request.screenshotRequest handler:^(ITMScreenshotResponse *screenshotResponse) {
        assert(!handled);
        handled = YES;
        response.screenshotResponse = screenshotResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleNotificationRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerNotification:request.notificationRequest
                       connectionKey:webSocketConnection.guid
                             handler:^(ITMNotificationResponse *notificationResponse) {
                                 assert(!handled);
                                 handled = YES;
                                 response.notificationResponse = notificationResponse;
                                 [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
                             }];
}

- (void)handleRegisterToolRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerRegisterTool:request.registerToolRequest
                             handler:^(ITMRegisterToolResponse *registerToolResponse) {
                                 assert(!handled);
                                 handled = YES;
                                 response.registerToolResponse = registerToolResponse;
                                 [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
                             }];
}

- (void)handleSetProfilePropertyRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerSetProfileProperty:request.setProfilePropertyRequest
                                   handler:^(ITMSetProfilePropertyResponse *setProfilePropertyResponse) {
                                       assert(!handled);
                                       handled = YES;
                                       response.setProfilePropertyResponse = setProfilePropertyResponse;
                                       [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
                                   }];
}

- (void)handleGetProfilePropertyRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerGetProfileProperty:request.getProfilePropertyRequest
                                   handler:^(ITMGetProfilePropertyResponse *getProfilePropertyResponse) {
                                       assert(!handled);
                                       handled = YES;
                                       response.getProfilePropertyResponse = getProfilePropertyResponse;
                                       [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
                                   }];
}

- (void)handleListSessionsRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerListSessions:request.listSessionsRequest
                             handler:^(ITMListSessionsResponse *listSessionsResponse) {
                                 assert(!handled);
                                 handled = YES;
                                 response.listSessionsResponse = listSessionsResponse;
                                 [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
                             }];
}

- (void)handleSendTextRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerSendText:request.sendTextRequest handler:^(ITMSendTextResponse *sendTextResponse) {
        assert(!handled);
        handled = YES;
        response.sendTextResponse = sendTextResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleCreateTabRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerCreateTab:request.createTabRequest libraryVersion:webSocketConnection.libraryVersion connectionGuid:webSocketConnection.guid handler:^(ITMCreateTabResponse *createTabResponse) {
        assert(!handled);
        handled = YES;
        response.createTabResponse = createTabResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleSplitPaneRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerSplitPane:request.splitPaneRequest handler:^(ITMSplitPaneResponse *splitPaneResponse) {
        assert(!handled);
        handled = YES;
        response.splitPaneResponse = splitPaneResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleSetPropertyRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerSetProperty:request.setPropertyRequest handler:^(ITMSetPropertyResponse *setPropertyResponse) {
        assert(!handled);
        handled = YES;
        response.setPropertyResponse = setPropertyResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleGetPropertyRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerGetProperty:request.getPropertyRequest handler:^(ITMGetPropertyResponse *getPropertyResponse) {
        assert(!handled);
        handled = YES;
        response.getPropertyResponse = getPropertyResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleInjectRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerInject:request.injectRequest handler:^(ITMInjectResponse *injectResponse) {
        assert(!handled);
        handled = YES;
        response.injectResponse = injectResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleActivateRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerActivate:request.activateRequest handler:^(ITMActivateResponse *activateResponse) {
        assert(!handled);
        handled = YES;
        response.activateResponse = activateResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleVariableRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerVariable:request.variableRequest handler:^(ITMVariableResponse *variableResponse) {
        assert(!handled);
        handled = YES;
        response.variableResponse = variableResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleSavedArrangementRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerSavedArrangement:request.savedArrangementRequest handler:^(ITMSavedArrangementResponse *savedArrangementResponse) {
        assert(!handled);
        handled = YES;
        response.savedArrangementResponse = savedArrangementResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleFocusRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerFocus:request.focusRequest
               libraryVersion:webSocketConnection.libraryVersion
                      handler:^(ITMFocusResponse *focusResponse) {
        assert(!handled);
        handled = YES;
        response.focusResponse = focusResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleListProfilesRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerListProfiles:request.listProfilesRequest handler:^(ITMListProfilesResponse *listProfilesResponse) {
        assert(!handled);
        handled = YES;
        response.listProfilesResponse = listProfilesResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleServerOriginatedRpcResultRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerServerOriginatedRPCResult:request.serverOriginatedRpcResultRequest
                                    connectionKey:webSocketConnection.key
                                          handler:^(ITMServerOriginatedRPCResultResponse *listProfilesResponse) {
                                              assert(!handled);
                                              handled = YES;
        response.serverOriginatedRpcResultResponse = listProfilesResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

// Runs on execution queue
- (BOOL)tryHandleResponse:(ITMClientOriginatedMessage *)request
            toBlockingRPC:(iTermBlockingRPC *)blockingRPC
               connection:(id<iTermAPIServerConnection>)webSocketConnection {
    if (!blockingRPC) {
        return NO;
    }
    if (![blockingRPC.rpcID isEqualToString:request.serverOriginatedRpcResultRequest.requestId]) {
        return NO;
    }
    blockingRPC.result = request.serverOriginatedRpcResultRequest;
    dispatch_group_leave(blockingRPC.group);

    // Send a response to unblock the script
    ITMServerOriginatedMessage *response = [[ITMServerOriginatedMessage alloc] init];
    response.id_p = request.id_p;
    [self finishHandlingRequestWithResponse:response onConnection:webSocketConnection];

    return YES;
}

- (void)handleMalformedRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];
    response.error = @"Invalid request. Upgrade iTerm2 to a newer version.";
    [self finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
}

- (void)handleUnhandleableRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];
    response.error = @"Not ready. This is a bug! Please report it at https://iterm2.com/bugs";
    [self finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
}

- (void)handleRestartSessionRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerRestartSession:request.restartSessionRequest handler:^(ITMRestartSessionResponse *restartSessionResponse) {
        assert(!handled);
        handled = YES;
        response.restartSessionResponse = restartSessionResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleMenuItemRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerMenuItem:request.menuItemRequest handler:^(ITMMenuItemResponse *menuItemResponse) {
        assert(!handled);
        handled = YES;
        response.menuItemResponse = menuItemResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleSetTabLayoutRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerSetTabLayout:request.setTabLayoutRequest handler:^(ITMSetTabLayoutResponse *theResponse) {
        assert(!handled);
        handled = YES;
        response.setTabLayoutResponse = theResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleGetBroadcastDomainsRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerGetBroadcastDomains:request.getBroadcastDomainsRequest handler:^(ITMGetBroadcastDomainsResponse *theResponse) {
        assert(!handled);
        handled = YES;
        response.getBroadcastDomainsResponse = theResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleTmuxRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerTmuxRequest:request.tmuxRequest handler:^(ITMTmuxResponse *theResponse) {
        assert(!handled);
        handled = YES;
        response.tmuxResponse = theResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleReorderTabsRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];
    
    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerReorderTabsRequest:request.reorderTabsRequest handler:^(ITMReorderTabsResponse *theResponse) {
        assert(!handled);
        handled = YES;
        response.reorderTabsResponse = theResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handlePreferencesRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerPreferencesRequest:request.preferencesRequest handler:^(ITMPreferencesResponse *theResponse) {
        assert(!handled);
        handled = YES;
        response.preferencesResponse = theResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleColorPresetRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerColorPresetRequest:request.colorPresetRequest handler:^(ITMColorPresetResponse *theResponse) {
        assert(!handled);
        handled = YES;
        response.colorPresetResponse = theResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleSelectionRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerSelectionRequest:request.selectionRequest handler:^(ITMSelectionResponse *theResponse) {
        assert(!handled);
        handled = YES;
        response.selectionResponse = theResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleStatusBarComponentRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerStatusBarComponentRequest:request.statusBarComponentRequest handler:^(ITMStatusBarComponentResponse *theResponse) {
        assert(!handled);
        handled = YES;
        response.statusBarComponentResponse = theResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleSetBroadcastDomainsRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerSetBroadcastDomainsRequest:request.setBroadcastDomainsRequest handler:^(ITMSetBroadcastDomainsResponse *theResponse) {
        assert(!handled);
        handled = YES;
        response.setBroadcastDomainsResponse = theResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleCloseRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerCloseRequest:request.closeRequest handler:^(ITMCloseResponse *theResponse) {
        assert(!handled);
        handled = YES;
        response.closeResponse = theResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}

- (void)handleInvokeFunctionRequest:(ITMClientOriginatedMessage *)request connection:(id<iTermAPIServerConnection>)webSocketConnection {
    ITMServerOriginatedMessage *response = [self newResponseForRequest:request];

    __block BOOL handled = NO;
    __weak __typeof(self) weakSelf = self;
    [_delegate apiServerInvokeFunctionRequest:request.invokeFunctionRequest handler:^(ITMInvokeFunctionResponse *theResponse) {
        assert(!handled);
        handled = YES;
        response.invokeFunctionResponse = theResponse;
        [weakSelf finishHandlingRequestWithResponse:response onConnection:webSocketConnection];
    }];
}


// Runs on main queue, either in or not in a transaction.
- (void)dispatchRequest:(ITMClientOriginatedMessage *)request
                   data:(NSData *)data
             connection:(id<iTermAPIServerConnection>)webSocketConnection {
    DLog(@"Got request %@", request);
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerDidReceiveMessage
                                                        object:webSocketConnection.key
                                                      userInfo:iTermAPIMessageUserInfo(@"request", request, data)];
    if (!_delegate) {
        [self handleUnhandleableRequest:request connection:webSocketConnection];
        return;
    }

    _currentKey = webSocketConnection.key;
    switch (request.submessageOneOfCase) {
        case ITMClientOriginatedMessage_Submessage_OneOfCase_TransactionRequest:
            if (request.transactionRequest.begin) {
                [self handleTransactionRequest:request connection:webSocketConnection];
            }
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_GetBufferRequest:
            [self handleGetBufferRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_GetPromptRequest:
            [self handleGetPromptRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_ListPromptsRequest:
            [self handleListPromptsRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_ScreenshotRequest:
            [self handleScreenshotRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_NotificationRequest:
            [self handleNotificationRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_RegisterToolRequest:
            [self handleRegisterToolRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_SetProfilePropertyRequest:
            [self handleSetProfilePropertyRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_GetProfilePropertyRequest:
            [self handleGetProfilePropertyRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_ListSessionsRequest:
            [self handleListSessionsRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_SendTextRequest:
            [self handleSendTextRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_CreateTabRequest:
            [self handleCreateTabRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_SplitPaneRequest:
            [self handleSplitPaneRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_SetPropertyRequest:
            [self handleSetPropertyRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_GetPropertyRequest:
            [self handleGetPropertyRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_InjectRequest:
            [self handleInjectRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_ActivateRequest:
            [self handleActivateRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_VariableRequest:
            [self handleVariableRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_SavedArrangementRequest:
            [self handleSavedArrangementRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_FocusRequest:
            [self handleFocusRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_ListProfilesRequest:
            [self handleListProfilesRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_ServerOriginatedRpcResultRequest:
            [self handleServerOriginatedRpcResultRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_GPBUnsetOneOfCase:
            [self handleMalformedRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_RestartSessionRequest:
            [self handleRestartSessionRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_MenuItemRequest:
            [self handleMenuItemRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_SetTabLayoutRequest:
            [self handleSetTabLayoutRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_GetBroadcastDomainsRequest:
            [self handleGetBroadcastDomainsRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_TmuxRequest:
            [self handleTmuxRequest:request connection:webSocketConnection];
            break;
            
        case ITMClientOriginatedMessage_Submessage_OneOfCase_ReorderTabsRequest:
            [self handleReorderTabsRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_PreferencesRequest:
            [self handlePreferencesRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_ColorPresetRequest:
            [self handleColorPresetRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_SelectionRequest:
            [self handleSelectionRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_StatusBarComponentRequest:
            [self handleStatusBarComponentRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_SetBroadcastDomainsRequest:
            [self handleSetBroadcastDomainsRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_CloseRequest:
            [self handleCloseRequest:request connection:webSocketConnection];
            break;

        case ITMClientOriginatedMessage_Submessage_OneOfCase_InvokeFunctionRequest:
            [self handleInvokeFunctionRequest:request connection:webSocketConnection];
            break;
    }
    _currentKey = nil;
}

// Runs on execution queue.
- (void)addRequestToTransaction:(iTermAPIRequest *)apiRequest {
    if (apiRequest.connection == self.transaction.connection) {
        [self.transaction addRequest:apiRequest];
        [self.transaction signal];
    } else {
        [self.transaction addRequest:apiRequest];
    }
}

// Runs on execution queue
- (void)enqueueOrDispatchRequest:(ITMClientOriginatedMessage *)request
                            data:(NSData *)data
                    onConnection:(id<iTermAPIServerConnection>)webSocketConnection {
    if (self.transaction) {
        iTermAPIRequest *apiRequest = [[iTermAPIRequest alloc] init];
        apiRequest.connection = webSocketConnection;
        apiRequest.request = request;
        apiRequest.data = data;
        [self addRequestToTransaction:apiRequest];
        return;
    }

    if ([self tryHandleResponse:request toBlockingRPC:self.blockingRPC connection:webSocketConnection]) {
        return;
    }

    [self dispatchRequestWhileNotInTransaction:request data:data connection:webSocketConnection];
}

#pragma mark - iTermWebSocketConnectionDelegate

// _queue
- (void)webSocketConnectionDidTerminate:(iTermWebSocketConnection *)webSocketConnection {
    RLog(@"Private queue: Connection terminated - begin");
    [self->_connections removeObjectForKey:webSocketConnection.guid];
    dispatch_async(self->_executionQueue, ^{
        if (self.transaction.connection == webSocketConnection) {
            iTermAPITransaction *transaction = self.transaction;
            self.transaction = nil;
            [transaction signal];
        }
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_delegate apiServerDidCloseConnectionWithKey:webSocketConnection.guid];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermAPIServerConnectionClosed
                                                                object:webSocketConnection.key];
        });
    });
    DLog(@"Private queue: Connection terminated - done");
}

// _queue
- (void)webSocketConnection:(iTermWebSocketConnection *)webSocketConnection didReadFrame:(iTermWebSocketFrame *)frame {
    DLog(@"Private queue: didReadFrame - begin");
    if (frame.opcode == iTermWebSocketOpcodeBinary) {
        NSData *data = frame.payload;
        ITMClientOriginatedMessage *request = [ITMClientOriginatedMessage parseFromData:data error:nil];
        DLog(@"Dispatch %@", request);
        if (request) {
            DLog(@"Received request: %@", request);
            __weak __typeof(self) weakSelf = self;
            dispatch_async(_executionQueue, ^{
                [weakSelf enqueueOrDispatchRequest:request data:data onConnection:webSocketConnection];
            });
        }
    }
    DLog(@"Private queue: didReadFrame - done");
}

@end

