#define MAXRW 1024

#import "PTYTask.h"
#import "PTYTask+Private.h"

#import "Coprocess.h"
#import "DebugLogging.h"
#import "iTermMalloc.h"
#import "iTermNotificationController.h"
#import "iTermPosixTTYReplacements.h"
#import "iTermProcessCache.h"
#import "NSWorkspace+iTerm.h"
#import "PreferencePanel.h"
#import "PTYTask.h"
#import "PTYTask+MRR.h"
#import "TaskNotifier.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermLSOF.h"
#import "iTermLegacyJobManager.h"
#import "iTermMonoServerJobManager.h"
#import "iTermMultiServerJobManager.h"
#import "iTermOpenDirectory+MainApp.h"
#import "iTermOrphanServerAdopter.h"
#import "iTermThreadSafety.h"
#import "iTermTmuxJobManager.h"
#import "iTermWarning.h"
#import "NSDictionary+iTerm.h"

#import "iTerm2SharedARC-Swift.h"
#include "iTermFileDescriptorClient.h"
#include "iTermFileDescriptorServer.h"
#include "iTermFileDescriptorSocketPath.h"
#include "legacy_server.h"
#include <dlfcn.h>
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/msg.h>
#include <sys/select.h>
#include <sys/time.h>
#include <sys/user.h>
#include <unistd.h>
#include <util.h>

@interface PTYTask(WinSizeControllerDelegate)<iTermWinSizeControllerDelegate>
@end

static void HandleSigChld(int n) {
    // This is safe to do because write(2) is listed in the sigaction(2) man page
    // as allowed in a signal handler. Calling a method is *NOT* safe since something might
    // be fiddling with the runtime. I saw a lot of crashes where CoreData got interrupted by
    // a sigchild while doing class_addMethod and that caused a crash because of a method call.
    UnblockTaskNotifier();
}

@implementation PTYTask {
    int status;
    NSString* path;
    BOOL hasOutput;

    NSLock* writeLock;  // protects writeBuffer
    NSMutableData* writeBuffer;


    Coprocess *coprocess_;  // synchronized (self)
    BOOL brokenPipe_;  // synchronized (self)
    NSString *command_;  // Command that was run if launchWithPath:arguments:etc was called

    BOOL _paused;

    dispatch_queue_t _jobManagerQueue;
    BOOL _isTmuxTask;
    // Guarded by TaskNotifier's lock. See -markPidHandedToReaper:.
    NSMutableIndexSet *_pidsHandedToReaper;
}

// The getter is in the ProcessInfo category (PTYTask+ProcessInfo.m).
@dynamic processInfoPID;

- (instancetype)init {
    self = [super init];
    if (self) {
        const char *label = [iTermThread uniqueQueueLabelWithName:@"com.iterm2.job-manager"].UTF8String;
        _jobManagerQueue = dispatch_queue_create(label, DISPATCH_QUEUE_SERIAL);
        _winSizeController = [[iTermWinSizeController alloc] init];
        _winSizeController.delegate = self;
        writeBuffer = [[NSMutableData alloc] init];
        writeLock = [[NSLock alloc] init];
        if ([iTermAdvancedSettingsModel runJobsInServers]) {
            if ([iTermMultiServerJobManager available]) {
                self.jobManager = [[iTermMultiServerJobManager alloc] initWithQueue:_jobManagerQueue];
            } else {
                self.jobManager = [[iTermMonoServerJobManager alloc] initWithQueue:_jobManagerQueue];
            }
        } else {
            self.jobManager = [[iTermLegacyJobManager alloc] initWithQueue:_jobManagerQueue];
        }
    }
    return self;
}

- (instancetype)initForTestingWithFileDescriptor:(iTermOwnedFileDescriptor *)fileDescriptor {
    ITAssertWithMessage(fileDescriptor != nil, @"A tmux job manager needs a file descriptor");
    self = [self init];
    if (self) {
        iTermTmuxJobManager *jobManager = [[iTermTmuxJobManager alloc] initWithQueue:_jobManagerQueue];
        jobManager.ownedFileDescriptor = fileDescriptor;
        self.jobManager = jobManager;
    }
    return self;
}

- (instancetype)initForTestingWithInputQueue:(iTermTaskInputQueue *)inputQueue {
    self = [self init];
    if (self) {
        iTermTmuxJobManager *jobManager = [[iTermTmuxJobManager alloc] initWithQueue:_jobManagerQueue];
        jobManager.inputQueue = inputQueue;
        self.jobManager = jobManager;
    }
    return self;
}

- (void)dealloc {
    RLog(@"Dealloc PTYTask %p", self);
    // TODO: The use of killpg seems pretty sketchy. It takes a pgid_t, not a
    // pid_t. Are they guaranteed to always be the same for process group
    // leaders? It is not clear from git history why killpg is used here and
    // not in other places. I suspect it's what we ought to use everywhere.
    [self.jobManager killWithMode:iTermJobManagerKillingModeProcessGroup];
    if (_tmuxClientProcessID) {
        [[iTermProcessCache sharedInstance] unregisterTrackedPID:_tmuxClientProcessID.intValue];
    }
    [self.ioBuffer invalidate];

    [self closeFileDescriptorAndDeregisterIfPossible];

    @synchronized (self) {
        [[self coprocess] mainProcessDidTerminate];
    }
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p jobManager=%@ pid=%@ fd=%@ tmuxClientProcessID=%@>",
            NSStringFromClass([self class]),
            self,
            self.jobManager,
            @(self.pid),
            self.ownedFileDescriptor,
            _tmuxClientProcessID];
}

#pragma mark - APIs

- (BOOL)paused {
    @synchronized(self) {
        return _paused;
    }
}

- (void)setPaused:(BOOL)paused {
    @synchronized(self) {
        _paused = paused;
    }
    // Start/stop selecting on our FD
    [[TaskNotifier sharedInstance] unblockTask:self];
    [_delegate taskDidChangePaused:self paused:paused];
}

- (pid_t)pidToWaitOn {
    return self.jobManager.pidToWaitOn;
}

- (BOOL)isSessionRestorationPossible {
    return self.jobManager.isSessionRestorationPossible;
}

- (id)sessionRestorationIdentifier {
    return self.jobManager.sessionRestorationIdentifier;
}


- (iTermOwnedFileDescriptor *)ownedFileDescriptor {
    return self.jobManager.ownedFileDescriptor;
}

- (BOOL)withFileDescriptor:(void (NS_NOESCAPE ^)(int fd))block {
    return [self.ownedFileDescriptor withFileDescriptor:block];
}

- (iTermTaskInputQueue *)inputQueue {
    return [iTermTmuxJobManager castFrom:self.jobManager].inputQueue;
}

- (pid_t)pid {
    return self.jobManager.externallyVisiblePid;
}

- (int)status {
    return status;
}

- (NSString *)path {
    return path;
}

- (pid_t)foregroundProcessGroup {
    __block pid_t pgrp = -1;
    [self withFileDescriptor:^(int fd) {
        pgrp = tcgetpgrp(fd);
    }];
    return pgrp;
}

// Both report the directory of the shell the user is in, which may be nested below this task's
// process. See iTermLSOF.
- (NSString *)getWorkingDirectory {
    DLog(@"Want working directory of %@ - SYNCHRONOUS", @(self.pid));
    // A tmux client's pid is 0: it has no process of its own on this Mac.
    if (self.pid <= 0) {
        DLog(@"Want to use the kernel to get the working directory but pid = %@", @(self.pid));
        return nil;
    }
    return [iTermLSOF workingDirectoryOfForegroundShellWithRootPid:self.pid
                                            foregroundProcessGroup:self.foregroundProcessGroup];
}

- (void)getWorkingDirectoryWithCompletion:(void (^)(NSString *pwd))completion {
    DLog(@"Want working directory of %@ - async", @(self.pid));
    // A tmux client's pid is 0: it has no process of its own on this Mac.
    if (self.pid <= 0) {
        DLog(@"Want to use the kernel to get the working directory but pid = %@", @(self.pid));
        completion(nil);
        return;
    }
    [iTermLSOF asyncWorkingDirectoryOfForegroundShellWithRootPid:self.pid
                                          foregroundProcessGroup:self.foregroundProcessGroup
                                                           queue:dispatch_get_main_queue()
                                                           block:completion];
}

- (Coprocess *)coprocess {
    @synchronized (self) {
        return coprocess_;
    }
    return nil;
}

// This runs on the task notifier thread
- (void)setCoprocess:(Coprocess *)coprocess {
    RLog(@"Set coprocess of %@ to %@", self, coprocess);
    @synchronized (self) {
        coprocess_ = coprocess;
        self.hasMuteCoprocess = coprocess_.mute;
    }
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf.delegate taskMuteCoprocessDidChange:self hasMuteCoprocess:self.hasMuteCoprocess];
    });
    [[TaskNotifier sharedInstance] unblockTask:self];
}

- (BOOL)writeBufferHasRoom {
    const int kMaxWriteBufferSize = 1024 * 10;
    [writeLock lock];
    BOOL hasRoom = [writeBuffer length] < kMaxWriteBufferSize;
    [writeLock unlock];
    return hasRoom;
}

- (BOOL)hasCoprocess {
    @synchronized (self) {
        return coprocess_ != nil;
    }
    return NO;
}

- (BOOL)passwordInput {
    if (![iTermAdvancedSettingsModel detectPasswordInput]) {
        return NO;
    }
    __block BOOL result = NO;
    [self.ownedFileDescriptor withFileDescriptor:^(int fd) {
        struct termios termAttributes;
        if (fd > 0 && isatty(fd) && tcgetattr(fd, &termAttributes) == 0) {
            result = !(termAttributes.c_lflag & ECHO) && (termAttributes.c_lflag & ICANON);
        }
    }];
    return result;
}

- (BOOL)hasBrokenPipe {
    @synchronized(self) {
        return brokenPipe_;
    }
}

- (NSString *)originalCommand {
    return command_;
}

- (void)launchWithPath:(NSString *)progpath
             arguments:(NSArray *)args
           environment:(NSDictionary *)env
           customShell:(NSString *)customShell
              gridSize:(VT100GridSize)gridSize
              viewSize:(NSSize)viewSize
      maybeScaleFactor:(CGFloat)maybeScaleFactor
                isUTF8:(BOOL)isUTF8
            completion:(void (^)(void))completion {
    // Keep argv and env out of the always-on ring (argv can carry passwords, env
    // can carry exported secrets); the opt-in debug log still gets the full values.
    RLog(@"launchWithPath:%@ args:%@ env:%@ grisSize:%@ isUTF8:%@",
         RLogRedact(progpath, @"[path]"), RLogRedact(args, @(args.count)), RLogRedact(env, @(env.count)),
         VT100GridSizeDescription(gridSize), @(isUTF8));

    if ([iTermAdvancedSettingsModel runJobsInServers] && ![iTermMultiServerJobManager available]) {
        // We want to run
        //   iTerm2 --server progpath args
        NSArray *updatedArgs = [@[ @"--server", progpath ] arrayByAddingObjectsFromArray:args];
        if (![iTermAdvancedSettingsModel bootstrapDaemon]) {
            env = [env dictionaryBySettingObject:@"1" forKey:@"ITERM2_DISABLE_BOOTSTRAP"];
        }
        [self reallyLaunchWithPath:[[NSBundle mainBundle] executablePath]
                         arguments:updatedArgs
                       environment:env
                       customShell:customShell
                          gridSize:gridSize
                          viewSize:viewSize
                  maybeScaleFactor:maybeScaleFactor
                            isUTF8:isUTF8
                        completion:completion];
    } else {
        [self reallyLaunchWithPath:progpath
                         arguments:args
                       environment:env
                       customShell:customShell
                          gridSize:gridSize
                          viewSize:viewSize
                  maybeScaleFactor:maybeScaleFactor
                            isUTF8:isUTF8
                        completion:completion];
    }
}

- (void)setTmuxClientProcessID:(NSNumber *)tmuxClientProcessID {
    if ([NSObject object:tmuxClientProcessID isEqualToObject:_tmuxClientProcessID]) {
        return;
    }
    RLog(@"Set tmux client process ID for %@ to %@", self, tmuxClientProcessID);
    if (_tmuxClientProcessID) {
        [[iTermProcessCache sharedInstance] unregisterTrackedPID:_tmuxClientProcessID.intValue];
    }
    if (tmuxClientProcessID) {
        [[iTermProcessCache sharedInstance] registerTrackedPID:tmuxClientProcessID.intValue];
    }
    _tmuxClientProcessID = tmuxClientProcessID;
}

- (void)readTmuxPaneOutputFrom:(iTermOwnedFileDescriptor *)readEnd {
    // A nil wrapper would read as an open descriptor to the job manager.
    ITAssertWithMessage(readEnd != nil, @"A tmux job manager needs a file descriptor");
    iTermTmuxJobManager *jobManager = [[iTermTmuxJobManager alloc] initWithQueue:self->_jobManagerQueue];
    jobManager.ownedFileDescriptor = readEnd;
    RLog(@"Configure %@ as tmux task", self);
    _jobManager = jobManager;
    [[TaskNotifier sharedInstance] registerTask:self];
}

- (void)readTmuxPaneOutputFromQueue:(iTermTaskInputQueue *)inputQueue {
    ITAssertWithMessage([TaskNotifier usesTaskIOMonitors], @"Only task I/O monitors read input queues");
    iTermTmuxJobManager *jobManager = [[iTermTmuxJobManager alloc] initWithQueue:self->_jobManagerQueue];
    jobManager.inputQueue = inputQueue;
    RLog(@"Configure %@ as tmux task reading %@", self, inputQueue);
    _jobManager = jobManager;
    [[TaskNotifier sharedInstance] registerTask:self];
}

- (void)setIoBuffer:(iTermIOBuffer *)ioBuffer {
    iTermChannelJobManager *jobManager = [[iTermChannelJobManager alloc] initWithQueue:_jobManagerQueue];
    jobManager.ioBuffer = ioBuffer;
    _jobManager = jobManager;
}

- (iTermIOBuffer *)ioBuffer {
    return [[iTermChannelJobManager castFrom:_jobManager] ioBuffer];
}

- (void)setFramerPaneJobManager:(iTermFramerPaneJobManager *)jobManager {
    RLog(@"Configure %@ as a framer pane with %@", self, jobManager);
    _jobManager = jobManager;
    [[TaskNotifier sharedInstance] registerTask:self];
}

- (iTermFramerPaneJobManager *)framerPaneJobManager {
    return [iTermFramerPaneJobManager castFrom:_jobManager];
}

// Send keyboard input, coprocess output, tmux commands, etc.
- (void)writeTask:(NSData *)data {
    [self writeTask:data coprocess:NO];
}

- (void)writeTask:(NSData *)data coprocess:(BOOL)fromCoprocessOutput {
    if (_isTmuxTask) {
        // Send keypresses to tmux.
        NSData *copyOfData = [data copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate tmuxClientWrite:copyOfData];
        });
        return;
    }
    if (self.sshIntegrationActive && fromCoprocessOutput) {
        NSData *copyOfData = [data copy];
        DLog(@"Direct data from coprocess to session to route to conductor: %@", data);
        __weak __typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf.delegate taskDidReadFromCoprocessWhileSSHIntegrationInUse:copyOfData];
        });
        return;
    }
    iTermIOBuffer *ioBuffer = self.ioBuffer;
    if (ioBuffer) {
        [ioBuffer write:data];
        return;
    }
    iTermFramerPaneJobManager *framerPane = self.framerPaneJobManager;
    if (framerPane) {
        [framerPane forwardData:data];
        return;
    }
    // Write as much as we can now through the non-blocking pipe
    // Lock to protect the writeBuffer from the IO thread
    id<iTermJobManager> jobManager = self.jobManager;
    assert(!jobManager || !self.jobManager.isReadOnly);
    [writeLock lock];
    // A session can write a nil queue (an SSH unhook with nothing queued). -appendData: is
    // declared nonnull and does nothing with nil; the task is still unblocked, as before.
    if (data) {
        [writeBuffer appendData:data];
    }
    [[TaskNotifier sharedInstance] unblockTask:self];
    [writeLock unlock];
}

- (void)killWithMode:(iTermJobManagerKillingMode)mode {
    [self.jobManager killWithMode:mode];
    if (_tmuxClientProcessID) {
        [[iTermProcessCache sharedInstance] unregisterTrackedPID:_tmuxClientProcessID.intValue];
    }
}

- (void)stop {
    RLog(@"stop %@", self);
    self.paused = NO;
    [self.loggingHelper stop];
    [self killWithMode:iTermJobManagerKillingModeRegular];

    // Ensure the server is broken out of accept()ing for future connections
    // in case the child doesn't die right away.
    [self killWithMode:iTermJobManagerKillingModeBrokenPipe];

    [self closeFileDescriptorAndDeregisterIfPossible];
}

- (void)brokenPipe {
    RLog(@"brokenPipe %@", self);
    BOOL first;
    @synchronized(self) {
        first = !brokenPipe_;
        brokenPipe_ = YES;
    }
    // Always deregister (it's idempotent) so a task can never be left registered on a dead fd.
    [[TaskNotifier sharedInstance] deregisterTask:self];
    // TaskNotifier may call this more than once (e.g., read() returned 0 and the fd was also in
    // the exception set). Report it only once. A second report would reach the session after a
    // restart had already replaced this task and end the new shell.
    if (!first) {
        RLog(@"Ignore redundant brokenPipe for %@", self);
        return;
    }
    [self.delegate threadedTaskBrokenPipe];
}

- (BOOL)markPidHandedToReaper:(pid_t)pid {
    if ([_pidsHandedToReaper containsIndex:pid]) {
        return NO;
    }
    if (!_pidsHandedToReaper) {
        _pidsHandedToReaper = [[NSMutableIndexSet alloc] init];
    }
    [_pidsHandedToReaper addIndex:pid];
    return YES;
}

- (void)deregisterWithCompletion:(void (^)(void))completion {
    [[TaskNotifier sharedInstance] deregisterTask:self completion:completion];
}

// Main queue
- (void)didRegister {
    RLog(@"didRegister %@", self);
    [self.delegate taskDidRegister:self];
}

// I did extensive benchmarking in May of 2025 when using the VT100_GANG optimization fully.
// I saw that this function almost never produces more than 1024 bytes. I think what's
// happening is that the TTY driver has an internal buffer of 1024 bytes. Because token
// execution is slower than reading and parsing, we enter a backpressure situation. At that
// point, we are in a situation where each read gives 1024 bytes and allows the PTY to fill
// with the next 1024 bytes. That becomes the stead state. Consequently, the semaphore that
// defines the depth of our queue also determines (in the steady state) how much data can be
// buffered and it's 1024 bytes * initial semaphore count.
- (void)processRead {
    const int iterations = 4;
    __block int bytesRead = 0;

    char buffer[MAXRW * iterations];
    char *bufferPointer = buffer;
    __block BOOL broken = NO;
    iTermTaskInputQueue *inputQueue = self.inputQueue;
    if (inputQueue) {
        // A tmux pane. A closed queue is like a pipe whose write end was closed.
        bytesRead = (int)[inputQueue readInto:buffer maxLength:sizeof(buffer) endOfFile:&broken];
    } else if (![self.ownedFileDescriptor withFileDescriptor:^(int fd) {
        // Keeps the descriptor open while reading. Once it has been closed, it is treated like a
        // read error.
        BOOL readFailed = NO;
        bytesRead = [self readFromFileDescriptor:fd into:bufferPointer iterations:iterations broken:&readFailed];
        broken = readFailed;
    }]) {
        broken = YES;
    }

    hasOutput = YES;

    if (!broken || bytesRead > 0) {
        // Send data to the terminal. This precedes brokenPipe so the last output isn't lost.
        [self readTask:buffer length:bytesRead];
    }
    if (broken) {
        [self brokenPipe];
    }
}

// Reads up to MAXRW * iterations bytes from `fd` into `buffer`. Sets *broken on EOF or a hard error.
- (int)readFromFileDescriptor:(int)fd
                         into:(char *)buffer
                   iterations:(int)iterations
                       broken:(BOOL *)broken {
    int bytesRead = 0;
    for (int i = 0; i < iterations; ++i) {
        // Only read up to MAXRW*iterations bytes, then release control
        ssize_t n = read(fd, buffer + bytesRead, MAXRW);
        if (n == 0) {
            // EOF. A pty master reads 0 once its slave has no openers; a pipe (such as a framer
            // pane's output) reads 0 once its write end is closed. Either way, nothing more will
            // ever arrive. (This is distinct from reading nothing because of EAGAIN, which is
            // handled below.)
            *broken = YES;
            break;
        }
        if (n < 0) {
            // There was a read error.
            if (errno != EAGAIN && errno != EINTR) {
                // It was a serious error.
                *broken = YES;
                break;
            } else {
                // We could read again in the case of EINTR but it would
                // complicate the code with little advantage. Just bail out.
                n = 0;
            }
        }
        bytesRead += n;
        if (n < MAXRW) {
            // If we read fewer bytes than expected, return. For some apparently
            // undocumented reason, read() never returns more than 1024 bytes
            // (at least on OS 10.6), so that's what MAXRW is set to. If that
            // ever goes down this'll break.
            break;
        }
    }
    return bytesRead;
}

- (void)processWrite {
    // Retain to prevent the object from being released during this method
    // Lock to protect the writeBuffer from the main thread
    [writeLock lock];

    // Only write up to MAXRW bytes, then release control
    char* ptr = [writeBuffer mutableBytes];
    unsigned int length = [writeBuffer length];
    if (length > MAXRW) {
        length = MAXRW;
    }
    __block ssize_t written = -1;
    // Captured in the block: a close deferred until the block returns could change errno.
    __block int error = EBADF;
    [self.ownedFileDescriptor withFileDescriptor:^(int fd) {
        written = write(fd, ptr, length);
        error = errno;
    }];

    // No data?
    if ((written < 0) && (!(error == EAGAIN || error == EINTR))) {
        [self brokenPipe];
    } else if (written > 0) {
        // Shrink the writeBuffer
        length = [writeBuffer length] - written;
        memmove(ptr, ptr+written, length);
        [writeBuffer setLength:length];
    }

    // Clean up locks
    [writeLock unlock];
}

- (void)stopCoprocess {
    pid_t thePid = 0;
    @synchronized (self) {
        if (coprocess_.pid > 0) {
            thePid = coprocess_.pid;
        }
        [coprocess_ terminate];
        coprocess_ = nil;
        self.hasMuteCoprocess = NO;
    }
    [[TaskNotifier sharedInstance] unblockTask:self];
    [self.delegate taskMuteCoprocessDidChange:self hasMuteCoprocess:self.hasMuteCoprocess];

    if (thePid) {
        [[TaskNotifier sharedInstance] waitForPid:thePid];
    }
    [[TaskNotifier sharedInstance] performSelectorOnMainThread:@selector(notifyCoprocessChange)
                                                    withObject:nil
                                                 waitUntilDone:NO];
}

- (void)setJobManagerType:(iTermGeneralServerConnectionType)type {
    assert([self canAttach]);
    assert([NSThread isMainThread]);
    switch (type) {
        case iTermGeneralServerConnectionTypeMono:
            if ([self.jobManager isKindOfClass:[iTermMonoServerJobManager class]]) {
                return;
            }
            RLog(@"Replace jobmanager %@ with monoserver instance", self.jobManager);
            self.jobManager = [[iTermMonoServerJobManager alloc] initWithQueue:self->_jobManagerQueue];
            return;

        case iTermGeneralServerConnectionTypeMulti:
            if ([self.jobManager isKindOfClass:[iTermMultiServerJobManager class]]) {
                return;
            }
            RLog(@"Replace jobmanager %@ with multiserver instance", self.jobManager);
            self.jobManager = [[iTermMultiServerJobManager alloc] initWithQueue:self->_jobManagerQueue];
            return;
    }
    ITAssertWithMessage(NO, @"Unrecognized job type %@", @(type));
}

// This works for any kind of connection. It finishes the process of attaching a PTYTask to a child
// that we know is in a server, either newly launched or an orphan.
- (void)attachToServer:(iTermGeneralServerConnection)serverConnection
            completion:(void (^)(iTermJobManagerAttachResults))completion {
    assert([self canAttach]);
    [self setJobManagerType:serverConnection.type];
    [_jobManager attachToServer:serverConnection
                  withProcessID:nil
                           task:self
                     completion:completion];
}

- (iTermJobManagerAttachResults)attachToServer:(iTermGeneralServerConnection)serverConnection {
    assert([self canAttach]);
    [self setJobManagerType:serverConnection.type];
    if (serverConnection.type == iTermGeneralServerConnectionTypeMulti) {
        RLog(@"PTYTask: attach to multiserver %@", @(serverConnection.multi.number));
    }
    return [_jobManager attachToServer:serverConnection
                         withProcessID:nil
                                  task:self];
}

- (BOOL)canAttach {
    if (![iTermAdvancedSettingsModel runJobsInServers]) {
        return NO;
    }
    if (self.jobManager.hasJob) {
        return NO;
    }
    return YES;
}

// Monoserver only. Used when restoring a non-ophan session. May block while connecting to the
// server. Deletes the socket after connecting.
- (BOOL)tryToAttachToServerWithProcessId:(pid_t)thePid tty:(NSString *)tty {
    if (![self canAttach]) {
        return NO;
    }

    RLog(@"tryToAttachToServerWithProcessId: Attempt to connect to server for pid %d, tty %@", (int)thePid, tty);
    iTermFileDescriptorServerConnection serverConnection = iTermFileDescriptorClientRun(thePid);
    if (!serverConnection.ok) {
        NSLog(@"Failed with error %s", serverConnection.error);
        return NO;
    }
    DLog(@"Succeeded.");
    iTermGeneralServerConnection general = {
        .type = iTermGeneralServerConnectionTypeMono,
        .mono = serverConnection
    };
    [self setJobManagerType:general.type];
    // This assumes the monoserver finishes synchronously and can't fail.
    [self.jobManager attachToServer:general
                      withProcessID:@(thePid)
                               task:self
                         completion:^(iTermJobManagerAttachResults results) {}];
    [self setTty:tty];
    return YES;
}

- (void)setCloneState:(NSString *)cloneState {
    id<iTermJobManager> jobManager = self.jobManager;
    if ([jobManager respondsToSelector:@selector(setCloneState:)]) {
        [jobManager setCloneState:cloneState];
    }
}

- (NSString *)restoredCloneState {
    id<iTermJobManager> jobManager = self.jobManager;
    if ([jobManager respondsToSelector:@selector(restoredCloneState)]) {
        return [jobManager restoredCloneState];
    }
    return nil;
}

// Multiserver only. Used when restoring a non-orphan session. May block while connecting to the
// server.
- (iTermJobManagerAttachResults)tryToAttachToMultiserverWithRestorationIdentifier:(NSDictionary *)restorationIdentifier {
    if (![self canAttach]) {
        return 0;
    }
    iTermGeneralServerConnection generalConnection;
    if (![iTermMultiServerJobManager getGeneralConnection:&generalConnection
                                fromRestorationIdentifier:restorationIdentifier]) {
        return 0;
    }

    RLog(@"tryToAttachToMultiserverWithRestorationIdentifier:%@", restorationIdentifier);
    return [self attachToServer:generalConnection];
}

- (void)partiallyAttachToMultiserverWithRestorationIdentifier:(NSDictionary *)restorationIdentifier
                                                   completion:(void (^)(id<iTermJobManagerPartialResult>))completion {
    if (!self.canAttach) {
        completion(0);
        return;
    }
    iTermGeneralServerConnection generalConnection;
    if (![iTermMultiServerJobManager getGeneralConnection:&generalConnection
                                fromRestorationIdentifier:restorationIdentifier]) {
        completion(0);
        return;
    }
    if (generalConnection.type != iTermGeneralServerConnectionTypeMulti) {
        assert(NO);
    }
    [_jobManager asyncPartialAttachToServer:generalConnection
                              withProcessID:@(generalConnection.multi.pid)
                                 completion:completion];
}

- (iTermJobManagerAttachResults)finishAttachingToMultiserver:(id<iTermJobManagerPartialResult>)partialResult
                                                  jobManager:(id<iTermJobManager>)jobManager
                                                       queue:(dispatch_queue_t)queue {
    assert([NSThread isMainThread]);
    self.jobManager = jobManager;
    _jobManagerQueue = queue;
    return [_jobManager finishAttaching:partialResult task:self];
}

- (void)markAsTmuxTask {
    // Registration happened in setReadOnlyFileDescriptor:.
    _isTmuxTask = YES;
    RLog(@"Mark %@ as a tmux task", self);
}

#pragma mark - Private

#pragma mark Task Launching Helpers

+ (NSMutableDictionary *)mutableEnvironmentDictionary {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    extern char **environ;
    if (environ != NULL) {
        NSSet<NSString *> *forbiddenKeys = [NSSet setWithArray:@[ @"NSZombieEnabled",
                                                                  @"MallocStackLogging",
                                                                  // Set per session by iTerm2 when
                                                                  // wanted. A value inherited from
                                                                  // whatever started iTerm2 (say, a
                                                                  // session of another instance)
                                                                  // names that instance, so it
                                                                  // must not reach a job here.
                                                                  @"IT2_APP_PATH",
                                                                  // Likewise Clone Session's token,
                                                                  // which is for one shell.
                                                                  @"ITERM2_CLONE_TOKEN" ]];
        for (int i = 0; environ[i]; i++) {
            NSString *kvp = [NSString stringWithUTF8String:environ[i]];
            NSRange equalsRange = [kvp rangeOfString:@"=" options:NSLiteralSearch];
            if (equalsRange.location != NSNotFound) {
                NSString *key = [kvp substringToIndex:equalsRange.location];
                NSString *value = [kvp substringFromIndex:equalsRange.location + 1];
                if (![forbiddenKeys containsObject:key]) {
                    result[key] = value;
                }
            } else {
                result[kvp] = @"";
            }
        }
    }
    return result;
}

// Returns a NSMutableDictionary containing the key-value pairs defined in the
// global "environ" variable.
- (NSMutableDictionary *)mutableEnvironmentDictionary {
    return [PTYTask mutableEnvironmentDictionary];
}

- (NSArray<NSString *> *)environWithOverrides:(NSDictionary *)env {
    NSMutableDictionary *environmentDict = [self mutableEnvironmentDictionary];
    for (NSString *k in env) {
        environmentDict[k] = env[k];
    }
    [environmentDict removeObjectForKey:@"SHLVL"];  // Issue 9756
    NSMutableArray<NSString *> *environment = [NSMutableArray array];
    for (NSString *k in environmentDict) {
        NSString *temp = [NSString stringWithFormat:@"%@=%@", k, environmentDict[k]];
        [environment addObject:temp];
    }
    return environment;
}

- (NSDictionary *)environmentBySettingShell:(NSDictionary *)originalEnvironment {
    NSString *shell = [iTermOpenDirectory userShell];
    if (!shell) {
        return originalEnvironment;
    }
    NSMutableDictionary *newEnvironment = [originalEnvironment mutableCopy];
    newEnvironment[@"SHELL"] = [shell copy];
    return newEnvironment;
}

- (void)setCommand:(NSString *)command {
    command_ = [command copy];
}

- (NSString *)tty {
    return self.jobManager.tty;
}

- (void)setTty:(NSString *)tty {
    self.jobManager.tty = tty;
    if ([NSThread isMainThread]) {
        [self.delegate taskDidChangeTTY:self];
    } else {
        __weak id<PTYTaskDelegate> delegate = self.delegate;
        __weak __typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong __typeof(self) strongSelf = weakSelf;
            if (strongSelf) {
                [delegate taskDidChangeTTY:strongSelf];
            }
        });
    }
}

- (void)reallyLaunchWithPath:(NSString *)progpath
                   arguments:(NSArray *)args
                 environment:(NSDictionary *)env
                 customShell:(NSString *)customShell
                    gridSize:(VT100GridSize)gridSize
                    viewSize:(NSSize)pointSize
            maybeScaleFactor:(CGFloat)maybeScaleFactor
                      isUTF8:(BOOL)isUTF8
                  completion:(void (^)(void))completion {
    NSSize viewSize = pointSize;
    if (maybeScaleFactor > 0) {
        viewSize.width *= maybeScaleFactor;
        viewSize.height *= maybeScaleFactor;
    }
    DLog(@"reallyLaunchWithPath:%@ args:%@ env:%@ gridSize:%@ viewSize:%@ isUTF8:%@",
         progpath, args, env,VT100GridSizeDescription(gridSize), NSStringFromSize(viewSize), @(isUTF8));

    __block iTermTTYState ttyState;
    PTYTaskSize newSize = {
        .cellSize = iTermTTYCellSizeMake(gridSize.width, gridSize.height),
        .pixelSize = iTermTTYPixelSizeMake(viewSize.width, viewSize.height)
    };
    DLog(@"Initialize tty with cell size %d x %d, pixel size %d x %d",
         newSize.cellSize.width,
         newSize.cellSize.height,
         newSize.pixelSize.width,
         newSize.pixelSize.height);
    iTermTTYStateInit(&ttyState,
                      newSize.cellSize,
                      newSize.pixelSize,
                      isUTF8);
    [_winSizeController setInitialSize:gridSize
                              viewSize:pointSize
                           scaleFactor:maybeScaleFactor];
    
    [self setCommand:progpath];
    if (customShell) {
        DLog(@"Use custom shell");
        env = [env dictionaryBySettingObject:customShell forKey:@"SHELL"];
    } else {
        env = [self environmentBySettingShell:env];
    }

    DLog(@"After setting shell environment is %@", env);
    path = [progpath copy];
    NSString *commandToExec = [progpath stringByStandardizingPath];

    // Register a handler for the child death signal. There is some history here.
    // Originally, a do-nothing handler was registered with the following comment:
    //   We cannot ignore SIGCHLD because Sparkle (the software updater) opens a
    //   Safari control which uses some buggy Netscape code that calls wait()
    //   until it succeeds. If we wait() on its pid, that process locks because
    //   it doesn't check if wait()'s failure is ECHLD. Instead of wait()ing here,
    //   we reap our children when our select() loop sees that a pipes is broken.
    // In response to bug 2903, wherein select() fails to return despite the file
    // descriptor having EOF status, I changed the handler to unblock the task
    // notifier.
    // Task I/O monitors don't use select, and ChildReaper waits for exits with kqueue, so they
    // need no handler.
    if (![TaskNotifier usesTaskIOMonitors]) {
        signal(SIGCHLD, HandleSigChld);
    }

    NSMutableArray<NSString *> *argv = [NSMutableArray array];
    [argv addObject:[progpath stringByStandardizingPath]];
    [argv addObjectsFromArray:args];

    DLog(@"Preparing to launch a job. Command is %@ and args are %@", commandToExec, args);
    DLog(@"Environment is\n%@", env);
    NSArray<NSString *> *newEnviron = [self environWithOverrides:env];

    // Note: stringByStandardizingPath will automatically call stringByExpandingTildeInPath.
    NSString *initialPwd = [[env objectForKey:@"PWD"] stringByStandardizingPath];
    DLog(@"initialPwd=%@, jobManager=%@", initialPwd, self.jobManager);
    [self.jobManager forkAndExecWithTtyState:ttyState
                                     argpath:commandToExec
                                        argv:argv
                                  initialPwd:initialPwd ?: NSHomeDirectory()
                                  newEnviron:newEnviron
                                        task:self
                                  completion:
     ^(iTermJobManagerForkAndExecStatus status, NSNumber *optionalErrorCode) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self didForkAndExec:progpath
                      withStatus:status
               optionalErrorCode:optionalErrorCode];
            if (completion) {
                completion();
            }
        });
    }];
}

// Main queue
- (void)didForkAndExec:(NSString *)progpath
            withStatus:(iTermJobManagerForkAndExecStatus)status
     optionalErrorCode:(NSNumber *)optionalErrorCode {
    switch (status) {
        case iTermJobManagerForkAndExecStatusSuccess:
            // Parent
            [self setTty:self.jobManager.tty];
            DLog(@"finished succesfully");
            break;

        case iTermJobManagerForkAndExecStatusTempFileError:
            [self showFailedToCreateTempSocketError];
            break;

        case iTermJobManagerForkAndExecStatusFailedToFork: {
            RLog(@"Unable to fork %@: %s", RLogRedact(progpath, @"[path]"), strerror(optionalErrorCode.intValue));
            NSString *error = NSLocalizedStringWithDefaultValue(@"PTYTask.UnableToForkMessage", nil, [NSBundle mainBundle], @"Unable to fork child process: you may have too many processes already running.", @"Message shown when the app cannot fork a child process.");
            if (optionalErrorCode) {
                error = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PTYTask.ForkErrorWithSystemError", nil, [NSBundle mainBundle], @"%1$@ The system error was: %2$s", @"Appends the system error to a fork-failure message. First %@ is the base message, %s is the system error string."), error, strerror(optionalErrorCode.intValue)];
            }
            [[iTermNotificationController sharedInstance] notify:NSLocalizedStringWithDefaultValue(@"PTYTask.UnableToForkTitle", nil, [NSBundle mainBundle], @"Unable to fork!", @"Notification title shown when the app cannot fork a child process.")
                                                 withDescription:error];
            [self.delegate taskDiedWithError:error];
            break;
        }

        case iTermJobManagerForkAndExecStatusTaskDiedImmediately:
        case iTermJobManagerForkAndExecStatusServerError:
        case iTermJobManagerForkAndExecStatusServerLaunchFailed:
            [self.delegate taskDiedImmediately];
            break;

    }
}

- (void)showFailedToCreateTempSocketError {
    [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PTYTask.TempFileError", nil, [NSBundle mainBundle], @"An error was encountered while creating a temporary file with mkstemps. Verify that %@ exists and is writable.", @"Error shown when a temporary file could not be created. %@ is the temporary directory path."), NSTemporaryDirectory()]
                               actions:@[ iTermLocalizedOK() ]
                             accessory:nil
                            identifier:nil
                           silenceable:kiTermWarningTypePersistent
                               heading:NSLocalizedStringWithDefaultValue(@"General.Error", nil, [NSBundle mainBundle], @"Error", @"Generic error heading")
                                window:nil];
}

#pragma mark I/O

- (BOOL)wantsRead {
    if (self.paused) {
        return NO;
    }
    return self.jobManager.ioAllowed;
}

- (BOOL)wantsWrite {
    if (self.paused) {
        return NO;
    }
    if (self.jobManager.isReadOnly) {
        return NO;
    }
    [writeLock lock];
    const BOOL wantsWrite = [writeBuffer length] > 0;
    [writeLock unlock];
    if (!wantsWrite) {
        return NO;
    }
    return self.jobManager.ioAllowed;
}

- (BOOL)hasOutput {
    return hasOutput;
}

- (BOOL)hasReadCapacity {
    id<PTYTaskDelegate> delegate = self.delegate;
    if (!delegate) {
        // What is read goes nowhere, so it can't back up.
        return YES;
    }
    return [delegate taskHasReadCapacity];
}

- (void)logReadStallAfter:(NSTimeInterval)seconds {
    id<PTYTaskDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(taskLogReadStallAfter:)]) {
        [delegate taskLogReadStallAfter:seconds];
    }
}

- (void)notifyWhenReadCapacityAvailableOnQueue:(dispatch_queue_t)queue block:(void (^)(void))block {
    id<PTYTaskDelegate> delegate = self.delegate;
    if (!delegate) {
        dispatch_async(queue, block);
        return;
    }
    [delegate taskNotifyWhenReadCapacityAvailableOnQueue:queue block:block];
}

// Safe from any thread. On the TaskNotifier thread, prefer appendToCoprocessOutputBuffer:, which
// skips the unneeded wakeup.
- (void)writeToCoprocess:(NSData *)data {
    [self appendToCoprocessOutputBuffer:data];
    // The notifier only selects on the coprocess for writing when it has output, so wake it up
    // to notice the new data.
    [[TaskNotifier sharedInstance] unblockTask:self];
}

- (void)appendToCoprocessOutputBuffer:(NSData *)data {
    @synchronized (self) {
        [coprocess_.outputBuffer appendData:data];
    }
}

// The bytes in data were just read from the fd.
- (void)readTask:(char *)buffer length:(int)length {
    // The delegate is responsible for parsing VT100 tokens here and sending them off to the
    // main thread for execution. If its queues get too large, it can block.
    [self.delegate threadedReadTask:buffer length:length];

    @synchronized (self) {
        if (coprocess_ && !self.sshIntegrationActive) {
            // On the notifier thread, which will select on the coprocess before sleeping again.
            [self appendToCoprocessOutputBuffer:[NSData dataWithBytes:buffer length:length]];
        }
    }
}

- (void)closeFileDescriptorAndDeregisterIfPossible {
    assert(self.jobManager);
    iTermOwnedFileDescriptor *owned = self.ownedFileDescriptor;
    if ([self.jobManager closeFileDescriptor]) {
        RLog(@"Deregister file descriptor %@ for process %@ after closing it", owned, @(self.pid));
        [[TaskNotifier sharedInstance] deregisterTask:self];
    }
}

#pragma mark - iTermLoggingHelper

// NOTE: This can be called before the task is launched. It is not used when logging plain text.
- (void)loggingHelperStart:(iTermLoggingHelper *)loggingHelper {
    self.loggingHelper = loggingHelper;
}

- (void)loggingHelperStop:(iTermLoggingHelper *)loggingHelper {
    self.loggingHelper = nil;
}

@end

@implementation PTYTask(WinSizeControllerDelegate)

- (BOOL)winSizeControllerIsReady {
    if (self.inputQueue) {
        // A tmux pane has no tty to resize, but the session still hears about new sizes.
        return self.jobManager.ioAllowed;
    }
    iTermOwnedFileDescriptor *owned = self.ownedFileDescriptor;
    return owned != nil && !owned.isClosed;
}

- (void)winSizeControllerSetGridSize:(VT100GridSize)gridSize
                            viewSize:(NSSize)pointSize
                         scaleFactor:(CGFloat)scaleFactor {
    PTYTaskSize desiredSize = {
        .cellSize = iTermTTYCellSizeMake(gridSize.width, gridSize.height),
        .pixelSize = iTermTTYPixelSizeMake(pointSize.width * scaleFactor,
                                           pointSize.height * scaleFactor)
    };
    iTermFramerPaneJobManager *framerPane = self.framerPaneJobManager;
    if (framerPane) {
        [framerPane setGridSize:gridSize];
    } else {
        // Keeps the descriptor from being closed, and its number reused, during the ioctl.
        [self.ownedFileDescriptor withFileDescriptor:^(int fd) {
            iTermSetTerminalSize(fd, desiredSize);
        }];
    }
    [self.delegate taskDidResizeToGridSize:gridSize pixelSize:NSMakeSize(desiredSize.pixelSize.width,
                                                                         desiredSize.pixelSize.height)];
}

@end
