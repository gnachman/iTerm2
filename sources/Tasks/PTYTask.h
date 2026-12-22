// Implements the interface to the pty session.

#import <Foundation/Foundation.h>

#import "iTermFileDescriptorClient.h"
#import "iTermLoggingHelper.h"
#import "iTermTTYState.h"
#import "iTermWorkingDirectoryProvider.h"
#import "VT100GridTypes.h"

#import <termios.h>

@class Coprocess;
@class iTermIOBuffer;
@class iTermFramerPaneJobManager;
@class iTermOwnedFileDescriptor;
@class iTermProcessInfo;
@class iTermTaskInputQueue;
@protocol iTermTask;
@class iTermWinSizeController;
@class PTYTab;
@class PTYTask;

@protocol PTYTaskDelegate <NSObject>
// Runs in a background thread. Should do as much work as possible in this
// thread before kicking off a possibly async task in the main thread.
- (void)threadedReadTask:(char *)buffer length:(int)length;

// Runs in the same background task as -threadedReadTask:length:.
- (void)threadedTaskBrokenPipe;
- (void)brokenPipe;  // Called in main thread
- (void)tmuxClientWrite:(NSData *)data;

// Called on main thread from within launchWithPath:arguments:environment:customShell:gridSize:viewSize:isUTF8:.
- (void)taskDiedImmediately;
- (void)taskDiedWithError:(NSString *)error;

// Main thread
- (void)taskDidChangeTTY:(PTYTask *)task;
// Main thread
- (void)taskDidRegister:(PTYTask *)task;

- (void)taskDidChangePaused:(PTYTask *)task paused:(BOOL)paused;
- (void)taskMuteCoprocessDidChange:(PTYTask *)task hasMuteCoprocess:(BOOL)hasMuteCoprocess;
- (void)taskDidResizeToGridSize:(VT100GridSize)gridSize pixelSize:(NSSize)pixelSize;
- (void)taskDidReadFromCoprocessWhileSSHIntegrationInUse:(NSData *)data;

// Any thread. Whether -threadedReadTask:length: would return without blocking.
- (BOOL)taskHasReadCapacity;
// Any thread. Runs `block` asynchronously on `queue` once there may be capacity again.
- (void)taskNotifyWhenReadCapacityAvailableOnQueue:(dispatch_queue_t)queue block:(void (^)(void))block;

@optional
// Any thread. The task has had no room to read for `seconds`. Logs why, without terminal contents.
- (void)taskLogReadStallAfter:(NSTimeInterval)seconds;

@end

typedef NS_ENUM(NSUInteger, iTermJobManagerForkAndExecStatus) {
    iTermJobManagerForkAndExecStatusSuccess,
    iTermJobManagerForkAndExecStatusTempFileError,
    iTermJobManagerForkAndExecStatusFailedToFork,
    iTermJobManagerForkAndExecStatusTaskDiedImmediately,
    iTermJobManagerForkAndExecStatusServerError,
    iTermJobManagerForkAndExecStatusServerLaunchFailed
};

typedef NS_ENUM(NSUInteger, iTermJobManagerKillingMode) {
    iTermJobManagerKillingModeRegular,            // SIGHUP, child only
    iTermJobManagerKillingModeForce,              // SIGKILL, child only
    iTermJobManagerKillingModeForceUnrestorable,  // SIGHUP to child always. SIGKILL to server if it is only for this child.
    iTermJobManagerKillingModeProcessGroup,       // SIGHUP to process group
    iTermJobManagerKillingModeBrokenPipe,         // Removes unix domain socket and file descriptor for it. Ensures server is waitpid()ed on. This does not directly kill the child process.
};

typedef struct {
    pid_t pid;
    int number;
} iTermFileDescriptorMultiServerProcess;

typedef NS_ENUM(NSUInteger, iTermGeneralServerConnectionType) {
    iTermGeneralServerConnectionTypeMono,
    iTermGeneralServerConnectionTypeMulti
};

typedef struct {
    iTermGeneralServerConnectionType type;
    union {
        iTermFileDescriptorServerConnection mono;
        iTermFileDescriptorMultiServerProcess multi;
    };
} iTermGeneralServerConnection;

@protocol iTermJobManagerPartialResult<NSObject>
@end

@protocol iTermJobManager<NSObject>

// Owns the descriptor. Nil if there is none.
@property (atomic, readonly) iTermOwnedFileDescriptor *ownedFileDescriptor;
@property (atomic, copy) NSString *tty;
@property (atomic, readonly) pid_t externallyVisiblePid;
@property (atomic, readonly) BOOL hasJob;
@property (atomic, readonly) id sessionRestorationIdentifier;
@property (atomic, readonly) pid_t pidToWaitOn;
@property (atomic, readonly) BOOL isSessionRestorationPossible;
@property (atomic, readonly) BOOL ioAllowed;
@property (atomic, readonly) dispatch_queue_t queue;
@property (atomic, readonly) BOOL isReadOnly;

+ (BOOL)available;

- (instancetype)initWithQueue:(dispatch_queue_t)queue;

- (void)forkAndExecWithTtyState:(iTermTTYState)ttyState
                        argpath:(NSString *)argpath
                           argv:(NSArray<NSString *> *)argv
                     initialPwd:(NSString *)initialPwd
                     newEnviron:(NSArray<NSString *> *)newEnviron
                           task:(id<iTermTask>)task
                     completion:(void (^)(iTermJobManagerForkAndExecStatus,
                                          NSNumber *optionalErrorCode))completion;

typedef NS_OPTIONS(NSUInteger, iTermJobManagerAttachResults) {
    iTermJobManagerAttachResultsAttached = (1 << 0),
    iTermJobManagerAttachResultsRegistered = (1 << 1)
};

// Completion block will be invoked on the main thread. ok gives whether it succeeded.
- (void)attachToServer:(iTermGeneralServerConnection)serverConnection
         withProcessID:(NSNumber *)thePid
                  task:(id<iTermTask>)task
            completion:(void (^)(iTermJobManagerAttachResults results))completion;

- (iTermJobManagerAttachResults)attachToServer:(iTermGeneralServerConnection)serverConnection
                                 withProcessID:(NSNumber *)thePid
                                          task:(id<iTermTask>)task;

- (void)killWithMode:(iTermJobManagerKillingMode)mode;

// Atomic. Only closes it once. Returns YES if close() called, NO if already closed.
- (BOOL)closeFileDescriptor;

@optional
// Clone Session's keys and states, kept by a session server so they survive iTerm2 restarting.
- (void)setCloneState:(NSString *)cloneState;
// What the server had kept when this attached to an existing job, or nil.
- (NSString *)restoredCloneState;

// Attach to the server before an iTermTask exists.
- (void)asyncPartialAttachToServer:(iTermGeneralServerConnection)serverConnection
                     withProcessID:(NSNumber *)thePid
                        completion:(void (^)(id<iTermJobManagerPartialResult> result))completion;

// After a partial attach, call this to register (if needed) and compute the attach results.
- (iTermJobManagerAttachResults)finishAttaching:(id<iTermJobManagerPartialResult>)result
                                           task:(id<iTermTask>)task;

@end

@protocol iTermPartialAttachment
@property (nonatomic, strong) id<iTermJobManagerPartialResult> partialResult;
@property (nonatomic, strong) id<iTermJobManager> jobManager;
@property (nonatomic, strong) dispatch_queue_t queue;
@end

@interface PTYTask : NSObject<iTermLogging, iTermWorkingDirectoryProvider>

@property(atomic, readonly) BOOL hasMuteCoprocess;
@property(atomic, weak) id<PTYTaskDelegate> delegate;
// The raw (or asciicast) log while there is one, or nil. Its delegate logs output as the parser
// consumes it, which drops SSH Integration's framing.
@property(atomic, weak, readonly) iTermLoggingHelper *loggingHelper;

// No reading or writing allowed for now.
@property(atomic, assign) BOOL paused;
@property(nonatomic, readonly) BOOL isSessionRestorationPossible;
@property(nonatomic, readonly) id sessionRestorationIdentifier;

@property(atomic, readonly) pid_t pid;
// The terminal's foreground process group, or -1 if unknown (e.g., no pty of our own, as in tmux
// integration).
@property(nonatomic, readonly) pid_t foregroundProcessGroup;
// Externally, only PTYSession should assign to this when reattaching to a server.
@property(atomic, readonly) NSString *tty;
@property(atomic, readonly) NSString *path;
@property(atomic, readonly) NSString *getWorkingDirectory;
@property(atomic, readonly) BOOL hasOutput;
@property(atomic, readonly) BOOL wantsRead;
@property(atomic, readonly) BOOL wantsWrite;
@property(atomic, retain) Coprocess *coprocess;
@property(atomic, readonly) BOOL writeBufferHasRoom;
@property(atomic, readonly) BOOL hasCoprocess;
@property(nonatomic, readonly) BOOL passwordInput;
@property(nonatomic) unichar pendingHighSurrogate;
@property(nonatomic, copy) NSNumber *tmuxClientProcessID;
// The pid process info is looked up under: the tmux pane pid when this task stands for a tmux
// pane, otherwise the task's own. Both the cached and the fetched lookups (PTYTask+ProcessInfo)
// use it.
@property(nonatomic, readonly) pid_t processInfoPID;
// Makes this a tmux pane's task, reading the pane's %output from the read end of a pipe the
// session writes to. Nothing is written to it. Registers the task.
- (void)readTmuxPaneOutputFrom:(iTermOwnedFileDescriptor *)readEnd;
// Like readTmuxPaneOutputFrom:, but the session appends the pane's %output to `inputQueue`. Only
// for use with task I/O monitors, since TaskNotifier's select loop can't watch a queue.
- (void)readTmuxPaneOutputFromQueue:(iTermTaskInputQueue *)inputQueue;
// Any thread. Runs `block` with the task's file descriptor, which stays open until it returns.
// Returns NO without running it when there is no descriptor or it has been closed.
- (BOOL)withFileDescriptor:(void (NS_NOESCAPE ^)(int fd))block;

// This is used by clients so they can initialize the TTY size once when the view size is known
// for real. It is never assigned to by PTYTask.
@property(nonatomic) BOOL ttySizeInitialized;
@property (nonatomic, readonly) iTermWinSizeController *winSizeController;

// When ssh integration is active coprocess IO must be done after parsing ssh
// integraton framing so PTYTask needs to know about it.
@property(atomic) BOOL sshIntegrationActive;

// This is used by channels. It takes care of handling IO and this is the one strong reference to the ioBuffer.
@property(nonatomic, strong) iTermIOBuffer *ioBuffer;

// Set when the program is a pane of another session's framer, with no local process.
@property(nonatomic, strong) iTermFramerPaneJobManager *framerPaneJobManager;

+ (NSMutableDictionary *)mutableEnvironmentDictionary;

- (instancetype)init;

// Testing only. Makes a task that reads from `fileDescriptor` and has no process. It is not
// registered with TaskNotifier.
- (instancetype)initForTestingWithFileDescriptor:(iTermOwnedFileDescriptor *)fileDescriptor;
// Testing only. Like a tmux pane's task reading `inputQueue`, but not registered.
- (instancetype)initForTestingWithInputQueue:(iTermTaskInputQueue *)inputQueue;

- (BOOL)hasBrokenPipe;

// Command the profile was created with. nil for login shell or whatever's in the command field of the profile otherwise.
- (NSString *)originalCommand;

- (void)launchWithPath:(NSString*)progpath
             arguments:(NSArray*)args
           environment:(NSDictionary*)env
           customShell:(NSString *)customShell
              gridSize:(VT100GridSize)gridSize
              viewSize:(NSSize)viewSize
      maybeScaleFactor:(CGFloat)maybeScaleFactor
                isUTF8:(BOOL)isUTF8
            completion:(void (^)(void))completion;

- (void)writeTask:(NSData*)data;

- (void)stop;
// Stops TaskNotifier from servicing this task, then calls `completion` on the main queue. With task
// I/O monitors, that is once the task can no longer read into its delegate.
- (void)deregisterWithCompletion:(void (^)(void))completion;

// Called on any thread
- (void)brokenPipe;
- (void)processRead;
- (void)processWrite;

- (void)stopCoprocess;
- (void)writeToCoprocess:(NSData *)data;

// Monoserver:
// If [iTermAdvancedSettingsModel runJobsInServers] is on, then try for up to
// |timeout| seconds to connect to the server. Returns YES on success.
// If successful, it will be wired up as the task's file descriptor and process.
- (BOOL)tryToAttachToServerWithProcessId:(pid_t)thePid tty:(NSString *)tty;

// Multiserver
- (iTermJobManagerAttachResults)tryToAttachToMultiserverWithRestorationIdentifier:(NSDictionary *)restorationIdentifier;

// Wire up the server as the task's file descriptor and process. The caller
// will have connected to the server to get this info. Requires
// [iTermAdvancedSettingsModel runJobsInServers]. Multiservers may return failure (NO) here
// if the pid is not known.
- (void)attachToServer:(iTermGeneralServerConnection)serverConnection
            completion:(void (^)(iTermJobManagerAttachResults results))completion;

// Synchronous version of attachToServer:completion:
- (iTermJobManagerAttachResults)attachToServer:(iTermGeneralServerConnection)serverConnection;

- (void)killWithMode:(iTermJobManagerKillingMode)mode;

// Clone Session's keys and states for the job's server to keep. Only a session server that speaks
// protocol version 3 keeps them; other job managers ignore this.
- (void)setCloneState:(NSString *)cloneState;
// What the server had kept for the job this attached to, or nil.
- (NSString *)restoredCloneState;

- (void)markAsTmuxTask;

- (void)getWorkingDirectoryWithCompletion:(void (^)(NSString *pwd))completion;

- (void)partiallyAttachToMultiserverWithRestorationIdentifier:(NSDictionary *)restorationIdentifier
                                                   completion:(void (^)(id<iTermJobManagerPartialResult>))completion;

- (iTermJobManagerAttachResults)finishAttachingToMultiserver:(id<iTermJobManagerPartialResult>)partialResult
                                                  jobManager:(id<iTermJobManager>)jobManager
                                                       queue:(dispatch_queue_t)queue;

@end
