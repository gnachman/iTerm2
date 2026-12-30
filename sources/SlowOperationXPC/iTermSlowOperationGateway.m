//
//  iTermSlowOperationGateway.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/12/20.
//

#import "iTermSlowOperationGateway.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermGitState.h"
#import "ITAddressBookMgr.h"
#import "iTermOpenDirectory+MainApp.h"
#import "iTermUserDefaults.h"
#import "NSStringITerm.h"
#import "ProfileModel.h"
#import "pidinfo.h"
#include <stdatomic.h>

typedef void (^iTermRecentBranchFetchCallback)(NSArray<NSString *> *);

@interface iTermGitRecentBranchesBox: NSObject
@property (nonatomic, copy) iTermRecentBranchFetchCallback block;
@end

@implementation iTermGitRecentBranchesBox
- (BOOL)isEqual:(id)object {
    return self == object;
}
@end

@interface iTermGitStateHandlerBox: NSObject
@property (nonatomic, copy) void (^block)(iTermGitState *, BOOL);
@end

@implementation iTermGitStateHandlerBox

- (BOOL)isEqual:(id)object {
    return self == object;
}
@end

@interface iTermSlowOperationGateway()
@property (atomic, readwrite) BOOL ready;
@end

@implementation iTermSlowOperationGateway {
    NSXPCConnection *_connectionToService;
    NSTimeInterval _timeout;
    NSMutableArray<iTermGitStateHandlerBox *> *_gitStateHandlers;
    NSMutableArray<iTermGitRecentBranchesBox *> *_gitRecentBranchFetchCallbacks;
}

+ (instancetype)sharedInstance {
    static dispatch_once_t onceToken;
    static iTermSlowOperationGateway *instance;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] initPrivate];
    });
    return instance;
}

- (instancetype)initPrivate {
    self = [super init];
    if (self) {
        _gitStateHandlers = [NSMutableArray array];
        _gitRecentBranchFetchCallbacks = [NSMutableArray array];
        _timeout = 0.5;
        [self connect];
        __weak __typeof(self) weakSelf = self;
        [_connectionToService.remoteObjectProxy handshakeWithReply:^{
            __strong __typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            strongSelf.ready = YES;
        }];
    }
    return self;
}

- (void)didInvalidateConnection {
    self.ready = NO;
    [self connect];
}

- (void)connect {
    _connectionToService = [[NSXPCConnection alloc] initWithServiceName:@"com.iterm2.pidinfo"];
    _connectionToService.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(pidinfoProtocol)];
    [_connectionToService resume];

    __weak __typeof(self) weakSelf = self;
    _connectionToService.invalidationHandler = ^{
        // I can't manage to get this called. This project:
        // https://github.com/brenwell/EvenBetterAuthorizationSample
        // originally from:
        // https://developer.apple.com/library/archive/samplecode/EvenBetterAuthorizationSample/Introduction/Intro.html
        // seems to have been written carefully and states that you can retry creating the
        // connection on the main thread.
        RLog(@"Invalidated");
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf didInvalidateConnection];
        });
    };
    _connectionToService.interruptionHandler = ^{
        [weakSelf didInterrupt];
    };
    // For getProcessInfoForProcessID:flavor:arg:size:reqid:withReply:
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithObject:[NSNumber class]]
                                                   forSelector:@selector(getProcessInfoForProcessID:flavor:arg:size:reqid:withReply:)
                                                 argumentIndex:0
                                                       ofReply:YES];
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithObject:[NSData class]]
                                                   forSelector:@selector(getProcessInfoForProcessID:flavor:arg:size:reqid:withReply:)
                                                 argumentIndex:1
                                                       ofReply:YES];

    // handshakeWithReply: – No registration needed.

    // For checkIfDirectoryExists:withReply:
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithObject:[NSNumber class]]
                                                   forSelector:@selector(checkIfDirectoryExists:withReply:)
                                                 argumentIndex:0
                                                       ofReply:YES];

    // For checkIfExecutableRegularFile:searchPaths:withReply:
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithObject:[NSNumber class]]
                                                   forSelector:@selector(checkIfExecutableRegularFile:searchPaths:withReply:)
                                                 argumentIndex:0
                                                       ofReply:YES];

    // statFile:withReply: returns a struct and int – no registration needed.

    // For resolvePathOfDirectory:withReply:
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithObject:[NSString class]]
                                                   forSelector:@selector(resolvePathOfDirectory:withReply:)
                                                 argumentIndex:0
                                                       ofReply:YES];

    // For fetchDefaultApplicationForURL:withReply:
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithObject:[NSURL class]]
                                                   forSelector:@selector(fetchDefaultApplicationForURL:withReply:)
                                                 argumentIndex:0
                                                       ofReply:YES];

    // For runShellScript:shell:mode:environment:withReply: (reply block: NSData *output, NSData *error, int status)
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithArray:@[[NSData class], [NSNumber class]]]
                                                   forSelector:@selector(runShellScript:shell:mode:environment:withReply:)
                                                 argumentIndex:0
                                                       ofReply:YES];
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithArray:@[[NSData class], [NSNumber class]]]
                                                   forSelector:@selector(runShellScript:shell:mode:environment:withReply:)
                                                 argumentIndex:1
                                                       ofReply:YES];

    // For findCompletionsWithPrefix:inDirectories:pwd:maxCount:executable:withReply:
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithArray:@[[NSArray class], [NSString class]]]
                                                   forSelector:@selector(findCompletionsWithPrefix:inDirectories:pwd:maxCount:executable:withReply:)
                                                 argumentIndex:0
                                                       ofReply:YES];

    // For requestGitStateForPath:gitBase:timeout:includeDiffStats:completion:
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithObject:[iTermGitState class]]
                                                   forSelector:@selector(requestGitStateForPath:gitBase:timeout:includeDiffStats:completion:)
                                                 argumentIndex:0
                                                       ofReply:YES];

    // For fetchRecentBranchesAt:count:completion:
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithArray:@[[NSArray class], [NSString class]]]
                                                   forSelector:@selector(fetchRecentBranchesAt:count:completion:)
                                                 argumentIndex:0
                                                       ofReply:YES];

    // For findExistingFileWithPrefix:suffix:workingDirectory:trimWhitespace:pathsToIgnore:allowNetworkMounts:reqid:reply:
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithObject:[NSString class]]
                                                   forSelector:@selector(findExistingFileWithPrefix:suffix:workingDirectory:trimWhitespace:pathsToIgnore:allowNetworkMounts:reqid:reply:)
                                                 argumentIndex:0
                                                       ofReply:YES];

    // For cancelFindExistingFileRequest:reply: – void reply (nothing to register).

    // For executeShellCommand:args:dir:env:reply: (reply block: NSData *stdout, NSData *stderr, uint8_t status, NSTaskTerminationReason reason)
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithObject:[NSData class]]
                                                   forSelector:@selector(executeShellCommand:args:dir:env:reply:)
                                                 argumentIndex:0
                                                       ofReply:YES];
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithObject:[NSData class]]
                                                   forSelector:@selector(executeShellCommand:args:dir:env:reply:)
                                                 argumentIndex:1
                                                       ofReply:YES];

    // For fetchDirectoryListingOfPath:completion:
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithArray:@[[NSArray class], [iTermDirectoryEntry class]]]
                                                   forSelector:@selector(fetchDirectoryListingOfPath:completion:)
                                                 argumentIndex:0
                                                       ofReply:YES];

    // For fetchUserShellWithReply:
    [_connectionToService.remoteObjectInterface setClasses:[NSSet setWithObject:[NSString class]]
                                                   forSelector:@selector(fetchUserShellWithReply:)
                                                 argumentIndex:0
                                                       ofReply:YES];
}

- (void)didInterrupt {
    {
        NSArray<iTermGitStateHandlerBox *> *handlers;
        @synchronized (ITNonnilLock(_gitStateHandlers)) {
            handlers = [_gitStateHandlers copy];
            [_gitStateHandlers removeAllObjects];
        }
        RLog(@"didInterrupt. Run all %@ handlers", @(handlers.count));
        [handlers enumerateObjectsUsingBlock:^(iTermGitStateHandlerBox  *_Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            // Connection drops can mean many things — service crash, OS-initiated termination,
            // main app shutdown — and we have no way to tell which. Don't claim it was a timeout.
            obj.block(nil, NO);
        }];
    }
    {
        NSArray<iTermGitRecentBranchesBox *> *handlers;
        @synchronized (ITNonnilLock(_gitRecentBranchFetchCallbacks)) {
            handlers = [_gitRecentBranchFetchCallbacks copy];
            [_gitRecentBranchFetchCallbacks removeAllObjects];
        }
        [handlers enumerateObjectsUsingBlock:^(iTermGitRecentBranchesBox *_Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            obj.block(nil);
        }];
    }
}

- (int)nextReqid {
    static int next;
    @synchronized(self) {
        return next++;
    }
}

- (void)checkIfDirectoryExists:(NSString *)directory
                    completion:(void (^)(BOOL))completion {
    if (!self.ready) {
        return;
    }
    [[_connectionToService remoteObjectProxy] checkIfDirectoryExists:directory
                                                           withReply:^(NSNumber * _Nullable exists) {
        if (!exists) {
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(exists.boolValue);
        });
    }];
}

- (void)statFile:(NSString *)path
      completion:(void (^)(struct stat, int))completion {
    if (!self.ready) {
        return;
    }
    [[_connectionToService remoteObjectProxy] statFile:path withReply:^(struct stat statbuf, int error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(statbuf, error);
        });
    }];
}

// Calls `request` with a proxy and a block that delivers its reply to `completion`, which runs
// exactly once, on the main queue, so callers can tell an outstanding request from a dropped one.
// It gets nil if the service isn't ready or the call fails; the error handler covers the reply
// block being dropped (see runScript:).
- (void)requestDeliveringOnce:(void (^)(id _Nullable value))completion
                      request:(void (^)(id<pidinfoProtocol> proxy,
                                        void (^deliver)(id _Nullable value)))request {
    if (!self.ready) {
        DLog(@"Not ready");
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil);
        });
        return;
    }
    __block atomic_flag delivered = ATOMIC_FLAG_INIT;
    void (^deliver)(id _Nullable) = ^(id _Nullable value) {
        if (atomic_flag_test_and_set(&delivered)) {
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(value);
        });
    };
    id<pidinfoProtocol> proxy =
        [_connectionToService remoteObjectProxyWithErrorHandler:^(NSError *error) {
            DLog(@"Request failed: %@", error);
            deliver(nil);
        }];
    request(proxy, deliver);
}

- (void)resolvePathOfDirectory:(NSString *)directory
                    completion:(void (^)(NSString * _Nullable))completion {
    [self requestDeliveringOnce:completion
                        request:^(id<pidinfoProtocol> proxy, void (^deliver)(id _Nullable)) {
        [proxy resolvePathOfDirectory:directory withReply:^(NSString *resolved) {
            deliver(resolved);
        }];
    }];
}

- (void)fetchDefaultApplicationForURL:(NSURL *)url
                           completion:(void (^)(NSURL * _Nullable appURL))completion {
    [self requestDeliveringOnce:completion
                        request:^(id<pidinfoProtocol> proxy, void (^deliver)(id _Nullable)) {
        [proxy fetchDefaultApplicationForURL:url withReply:^(NSURL *appURL) {
            deliver(appURL);
        }];
    }];
}

- (void)checkIfExecutableRegularFile:(NSString *)filename
                         searchPaths:(NSArray<NSString *> *)searchPaths
                          completion:(void (^)(BOOL))completion {
    if (!self.ready) {
        return;
    }
    [[_connectionToService remoteObjectProxy] checkIfExecutableRegularFile:filename
                                                               searchPaths:searchPaths
                                                                 withReply:^(NSNumber * _Nullable exists) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(exists.boolValue);
        });
    }];
}

- (void)exfiltrateEnvironmentVariableNamed:(NSString *)name
                                     shell:(NSString *)shell
                                completion:(void (^)(NSString * _Nullable))completion {
    // Bare: the exported environment is what's wanted, so don't pay for the
    // startup files.
    [self runScript:[NSString stringWithFormat:@"echo $%@", name]
              shell:shell
               mode:iTermShellRunModeBare
         completion:completion];
}

// Variables iTerm2 gives its sessions that startup files may test, for a mode
// that sources them. A test instance run with -suite sets IT2_SUITE, and rc
// files can key settings on it (a separate CLAUDE_CONFIG_DIR, for example).
- (NSDictionary<NSString *, NSString *> *)environmentForShellRunMode:(iTermShellRunMode)mode {
    if (mode == iTermShellRunModeBare) {
        return @{};
    }
    NSString *suiteDirectoryName = [iTermUserDefaults customSuiteDirectoryName];
    if (!suiteDirectoryName) {
        return @{};
    }
    return @{ @"IT2_SUITE": suiteDirectoryName };
}

// Runs `script` in `shell` through the service and delivers the command's stdout
// (trailing newlines trimmed), or nil on failure, exactly once on the main
// thread. The error handler covers the case NSXPCConnection silently drops the
// reply block: the pidinfo service crashing or being invalidated mid-call (it
// can _exit(0) itself when too many calls wedge). Without it a caller that
// blocks on this completion (the CLAUDE_CONFIG_DIR spinner) or holds state that
// must be settled (the composer's PATH promise) would wait forever.
- (void)runScript:(NSString *)script
            shell:(NSString *)shell
             mode:(iTermShellRunMode)mode
       completion:(void (^)(NSString * _Nullable))completion {
    __block atomic_flag delivered = ATOMIC_FLAG_INIT;
    void (^deliver)(NSString * _Nullable) = ^(NSString * _Nullable value) {
        if (atomic_flag_test_and_set(&delivered)) {
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(value);
        });
    };
    id<pidinfoProtocol> proxy =
        [_connectionToService remoteObjectProxyWithErrorHandler:^(NSError *error) {
            deliver(nil);
        }];
    [proxy runShellScript:script
                    shell:shell
                     mode:mode
              environment:[self environmentForShellRunMode:mode]
                withReply:^(NSData * _Nullable data,
                            NSData * _Nullable error,
                            int status) {
        deliver(status == 0 ? [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] stringByTrimmingTrailingCharactersFromCharacterSet:[NSCharacterSet newlineCharacterSet]] : nil);
    }];
}

- (void)asyncGetInfoForProcess:(int)pid
                        flavor:(int)flavor
                           arg:(uint64_t)arg
                    buffersize:(int)buffersize
                         reqid:(int)reqid
                    completion:(void (^)(int rc, NSData *buffer))completion {
    __block atomic_flag finished = ATOMIC_FLAG_INIT;
    [[_connectionToService remoteObjectProxy] getProcessInfoForProcessID:@(pid)
                                                                  flavor:@(flavor)
                                                                     arg:@(arg)
                                                                    size:@(buffersize)
                                                                   reqid:reqid
                                                               withReply:^(NSNumber *rc, NSData *buffer) {
        // Called on a private queue
        if (atomic_flag_test_and_set(&finished)) {
            DLog(@"Return early because already timed out for pid %@", @(pid));
            return;
        }
        DLog(@"Completed with rc=%@", rc);
        if (buffer.length != buffersize) {
            completion(-3, [NSData data]);
            return;
        }
        completion(rc.intValue, buffer);
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(_timeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (atomic_flag_test_and_set(&finished)) {
            return;
        }
        DLog(@"Timed out");
        completion(-4, [NSData data]);
    });
}

- (void)runCommandInUserShell:(NSString *)command completion:(void (^)(NSString *))completion {
    [self runCommandInUserShell:command mode:iTermShellRunModeBare completion:completion];
}

- (void)runCommandInUserShell:(NSString *)command
                  interactive:(BOOL)interactive
                   completion:(void (^)(NSString * _Nullable))completion {
    [self runCommandInUserShell:command
                           mode:interactive ? iTermShellRunModeInteractive : iTermShellRunModeBare
                     completion:completion];
}

- (void)runCommandInUserShell:(NSString *)command
                         mode:(iTermShellRunMode)mode
                   completion:(void (^)(NSString * _Nullable))completion {
    [self runCommand:command
             inShell:[iTermOpenDirectory userShell] ?: @"/bin/bash"
                mode:mode
          completion:completion];
}

- (void)runCommand:(NSString *)command
           inShell:(NSString *)shell
              mode:(iTermShellRunMode)mode
        completion:(void (^)(NSString * _Nullable))completion {
    [self runScript:command
              shell:shell
               mode:mode
         completion:completion];
}

- (void)findCompletionsWithPrefix:(NSString *)prefix
                    inDirectories:(NSArray<NSString *> *)directories
                              pwd:(NSString *)pwd
                         maxCount:(NSInteger)maxCount
                       executable:(BOOL)executable
                       completion:(void (^)(NSArray<NSString *> *))completion {
    DLog(@"findCompletionsWithPrefix:%@ inDirectories:%@ pwd:%@ maxCount:%@ executable:%@",
         prefix, directories, pwd, @(maxCount), @(executable));
    [[_connectionToService remoteObjectProxy] findCompletionsWithPrefix:prefix
                                                          inDirectories:directories
                                                                    pwd:pwd
                                                               maxCount:maxCount
                                                             executable:executable
                                                              withReply:^(NSArray<NSString *> * completions) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DLog(@"findCompletionsWithPrefix:%@ inDirectories:%@ pwd:%@ maxCount:%@ executable:%@ -> %@",
                 prefix, directories, pwd, @(maxCount), @(executable), completions);
            completion(completions);
        });
    }];
}

- (void)requestGitStateForPath:(NSString *)path
                       gitBase:(NSString * _Nullable)gitBase
              includeDiffStats:(BOOL)includeDiffStats
                    completion:(void (^)(iTermGitState * _Nullable, BOOL timedOut))completion {
    iTermGitStateHandlerBox *box = [[iTermGitStateHandlerBox alloc] init];
    box.block = completion;
    @synchronized(ITNonnilLock(_gitStateHandlers)) {
        [_gitStateHandlers addObject:box];
    }
    [[_connectionToService remoteObjectProxy] requestGitStateForPath:path
                                                             gitBase:gitBase
                                                             timeout:[iTermAdvancedSettingsModel gitTimeout]
                                                    includeDiffStats:includeDiffStats
                                                          completion:^(iTermGitState * _Nullable state, BOOL timedOut) {
        [self didGetGitState:state timedOut:timedOut completion:box];
    }];
}

// Runs on some random queue
- (void)didGetGitState:(iTermGitState *)gitState
              timedOut:(BOOL)timedOut
            completion:(iTermGitStateHandlerBox *)completion {
    @synchronized (ITNonnilLock(_gitStateHandlers)) {
        if (![_gitStateHandlers containsObject:completion]) {
            return;
        }
        [_gitStateHandlers removeObject:completion];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        completion.block(gitState, timedOut);
    });
}

- (void)fetchRecentBranchesAt:(NSString *)path
                        count:(NSInteger)maxCount
                   completion:(void (^)(NSArray<NSString *> *))reply {
    iTermGitRecentBranchesBox *box = [[iTermGitRecentBranchesBox alloc] init];
    box.block = reply;
    @synchronized(ITNonnilLock(_gitRecentBranchFetchCallbacks)) {
        [_gitRecentBranchFetchCallbacks addObject:box];
    }
    [[_connectionToService remoteObjectProxy] fetchRecentBranchesAt:path
                                                              count:maxCount
                                                         completion:^(NSArray<NSString *> * _Nonnull branches) {
        [self didGetRecentBranches:branches box:box];
    }];
}

// Runs on some random queue
- (void)didGetRecentBranches:(NSArray<NSString *> *)branches box:(iTermGitRecentBranchesBox *)box {
    @synchronized (ITNonnilLock(_gitRecentBranchFetchCallbacks)) {
        if (![_gitRecentBranchFetchCallbacks containsObject:box]) {
            return;
        }
        [_gitRecentBranchFetchCallbacks removeObject:box];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        box.block(branches);
    });
}

- (id<iTermCancelable>)findExistingFileWithPrefix:(NSString *)prefix
                                           suffix:(NSString *)suffix
                                 workingDirectory:(NSString *)workingDirectory
                                   trimWhitespace:(BOOL)trimWhitespace
                                    pathsToIgnore:(NSString *)pathsToIgnore
                               allowNetworkMounts:(BOOL)allowNetworkMounts
                                       completion:(void (^)(NSString *path, int prefixChars, int suffixChars, BOOL workingDirectoryIsLocal))completion {
    static int nextRequestID;
    const int reqid = nextRequestID++;
    __weak __typeof(self) weakSelf = self;
    id<pidinfoProtocol> proxy = [_connectionToService remoteObjectProxy];
    __block BOOL canceled = NO;
    DLog(@"[%d] Main app request %@ ... %@]", reqid,
         [prefix substringFromIndex:MAX(10, prefix.length) - 10],
         [suffix substringToIndex:MIN(suffix.length, 10)]);
    DLog(@"prefix=%@", prefix);
    DLog(@"suffix=%@", suffix);
    DLog(@"workingDirectory=%@", workingDirectory);
    DLog(@"trimWhitespace=%@", @(trimWhitespace));
    DLog(@"pathsToIgnore=%@", pathsToIgnore);
    DLog(@"allowNetworkMounts=%@ reqid=%@", @(allowNetworkMounts), @(reqid));
    [proxy findExistingFileWithPrefix:prefix
                               suffix:suffix
                     workingDirectory:workingDirectory
                       trimWhitespace:trimWhitespace
                        pathsToIgnore:pathsToIgnore
                   allowNetworkMounts:allowNetworkMounts
                                reqid:reqid
                                reply:^(NSString *path, int prefixChars, int suffixChars, BOOL workingDirectoryIsLocal) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (canceled) {
                DLog(@"Drop result for %d because canceled", reqid);
                return;
            }
            DLog(@"Accept result for %d", reqid);
            completion(path, prefixChars, suffixChars, workingDirectoryIsLocal);
        });
    }];
    
    iTermBlockCanceller *cancel = [[iTermBlockCanceller alloc] initWithBlock:^{
        canceled = YES;
        [weakSelf cancelFindExistingFileRequest:reqid];
    }];
    return cancel;
}

- (void)cancelFindExistingFileRequest:(int)reqid {
    id<pidinfoProtocol> proxy = [_connectionToService remoteObjectProxy];
    [proxy cancelFindExistingFileRequest:reqid reply:^{}];
}

- (void)executeShellCommand:(NSString *)command
                       args:(NSArray<NSString *> *)args
                        dir:(NSString *)dir
                        env:(NSDictionary<NSString *, NSString *> *)env
                 completion:(void (^)(NSData *stdout,
                                      NSData *stderr,
                                      uint8_t status,
                                      NSTaskTerminationReason reason))completion {
    // args can carry passwords and env can carry secret variables (tokens, keys);
    // keep them out of the ring (counts/keys only), while the opt-in debug log is complete.
    RLog(@"executeShellCommand:%@ args:%@ dir:%@ env:%@", RLogRedact(command, @"[command]"), RLogRedact(args, @(args.count)), RLogRedact(dir, @"[path]"), RLogRedact(env, env.allKeys));
    id<pidinfoProtocol> proxy = [_connectionToService remoteObjectProxy];
    [proxy executeShellCommand:command
                          args:args
                           dir:dir
                           env:env
                         reply:^(NSData * _Nonnull stdout,
                                 NSData * _Nonnull stderr,
                                 uint8_t status,
                                 NSTaskTerminationReason reason) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(stdout, stderr, status,reason);
        });
    }];
}

- (void)fetchDirectoryListingOfPath:(NSString *)path
                         completion:(void (^)(NSArray<iTermDirectoryEntry *> *entries))completion {
    DLog(@"fetchDirectoryListingOfPath:%@", path);
    id<pidinfoProtocol> proxy = [_connectionToService remoteObjectProxy];
    [proxy fetchDirectoryListingOfPath:path
                            completion:^(NSArray<iTermDirectoryEntry *> *entries) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(entries);
        });
    }];
}

- (void)fetchUserShellWithCompletion:(void (^)(NSString * _Nullable))completion {
    // Every completion path runs off the caller's stack and off the main
    // queue, so a synchronous main-thread caller waiting on this result
    // can't deadlock against its own completion delivery and the caller's
    // stack frame is always unwound by the time `completion` fires.
    static dispatch_queue_t fallbackQueue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fallbackQueue = dispatch_queue_create("com.iterm2.SlowOperationGateway.userShellFallback",
                                              DISPATCH_QUEUE_SERIAL);
    });
    if (!self.ready) {
        RLog(@"fetchUserShell: gateway not ready");
        dispatch_async(fallbackQueue, ^{
            completion(nil);
        });
        return;
    }
    // Defense-in-depth timeout: an XPC connection that drops mid-call
    // can leave the reply block silently unfired.
    __block atomic_flag finished = ATOMIC_FLAG_INIT;
    [[_connectionToService remoteObjectProxy] fetchUserShellWithReply:^(NSString * _Nullable shell) {
        if (atomic_flag_test_and_set(&finished)) {
            return;
        }
        completion(shell);
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15.0 * NSEC_PER_SEC)),
                   fallbackQueue, ^{
        if (atomic_flag_test_and_set(&finished)) {
            return;
        }
        RLog(@"fetchUserShell: gave up waiting for XPC reply");
        completion(nil);
    });
}

#pragma mark - Testing

- (instancetype)initForTestingWithRecentBranchFetchCallbacks:(NSMutableArray *)recentBranchFetchCallbacks {
    self = [super init];
    if (self) {
        _gitStateHandlers = [NSMutableArray array];
        _gitRecentBranchFetchCallbacks = recentBranchFetchCallbacks;
        _timeout = 0.5;
    }
    return self;
}

@end
