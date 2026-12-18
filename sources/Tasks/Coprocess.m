//
//  Coprocess.m
//  iTerm
//
//  Created by George Nachman on 9/24/11.
//  Copyright 2011 Georgetech. All rights reserved.
//

#import "Coprocess.h"
#import "PTYTask.h"

#import "iTerm2SharedARC-Swift.h"

#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "iTermUserDefaults.h"
#import "iTermWarning.h"

const int kMaxInputBufferSize = 1024;
const int kMaxOutputBufferSize = 1024;

static NSString *kCoprocessMruKey = @"Coprocess MRU";
static NSString *const iTermCoprocessCommandsToIgnoreErrorOutputPrefsKey = @"NoSyncCoprocessCommandsToIgnoreErrorOutput";

@interface Coprocess()
@property (nonatomic, copy) NSString *command;
@property (atomic, copy) NSString *savedErrors;
@end

@implementation Coprocess {
    // When this is set, writing is no longer an option (probably because the
    // coprocess terminated).  This is different than eof_, which indicates that
    // reading is no longer an option and the coprocess is well and truly dead.
    BOOL writePipeClosed_;

    NSMutableString *_errors;
    dispatch_group_t _stderrGroup;
    int _errorFd;
}

@synthesize pid = pid_;
@synthesize inputBuffer = inputBuffer_;
@synthesize outputBuffer = outputBuffer_;
@synthesize eof = eof_;
@synthesize mute = mute_;

+ (void)addCommandToMostRecentlyUsed:(NSString *)command
{
    if (!command) {
        return;
    }
    NSArray *oldMru = [[iTermUserDefaults userDefaults] stringArrayForKey:kCoprocessMruKey];
    NSMutableArray *newMru;
    if (oldMru) {
        newMru = [oldMru mutableCopy];
    } else {
        newMru = [NSMutableArray array];
    }
    [newMru removeObject:command];
    [newMru insertObject:command atIndex:0];
    const int kMaxMru = 20;
    while (newMru.count > kMaxMru) {
        [newMru removeLastObject];
    }
    [[iTermUserDefaults userDefaults] setObject:newMru forKey:kCoprocessMruKey];
}

+ (NSArray *)mostRecentlyUsedCommands {
    return [[iTermUserDefaults userDefaults] stringArrayForKey:kCoprocessMruKey];
}

+ (Coprocess *)launchedCoprocessWithCommand:(NSString *)command
                                environment:(NSDictionary<NSString *, NSString *> *)environment {
    char **replacementEnvironment = NULL;
    if (environment) {
        // The same inherited environment a session's job starts from, minus what it mustn't inherit.
        NSMutableDictionary *combined = [PTYTask mutableEnvironmentDictionary];
        [environment enumerateKeysAndObjectsUsingBlock:^(NSString * _Nonnull key, NSString * _Nonnull obj, BOOL * _Nonnull stop) {
            combined[key] = obj;
        }];
        NSArray<NSString *> *kvps = [combined.allKeys mapWithBlock:^id _Nonnull(id  _Nonnull key) {
            return [NSString stringWithFormat:@"%@=%@", key, combined[key]];
        }];
        replacementEnvironment = [kvps nullTerminatedCStringArray];
    }
    [Coprocess addCommandToMostRecentlyUsed:command];
    // Plain descriptors, because the child uses them after fork() and the error pipe's read end
    // goes to fdopen(). The parent's ends are wrapped once the child has its own.
    int inputPipe[2] = { -1, -1 };
    int outputPipe[2] = { -1, -1 };
    int errorPipe[2] = { -1, -1 };
    if (pipe(inputPipe) != 0 || pipe(outputPipe) != 0 || pipe(errorPipe) != 0) {
        const int error = errno;
        DLog(@"pipe() failed: %s", strerror(error));
        for (int i = 0; i < 2; i++) {
            if (inputPipe[i] >= 0) {
                close(inputPipe[i]);
            }
            if (outputPipe[i] >= 0) {
                close(outputPipe[i]);
            }
            if (errorPipe[i] >= 0) {
                close(errorPipe[i]);
            }
        }
        if (replacementEnvironment) {
            iTermFreeeNullTerminatedCStringArray(replacementEnvironment);
        }
        [self showLaunchFailure];
        return nil;
    }
    signal(SIGPIPE, SIG_IGN);
    const int maxfd = getdtablesize();
    pid_t pid = fork();
    if (pid == 0) {
        signal(SIGCHLD, SIG_DFL);
        signal(SIGPIPE, SIG_DFL);

        dup2(inputPipe[0], 0);
        close(inputPipe[0]);
        close(inputPipe[1]);

        dup2(outputPipe[1], 1);
        close(outputPipe[0]);
        close(outputPipe[1]);

        dup2(errorPipe[1], 2);
        close(errorPipe[0]);
        close(errorPipe[1]);

        for (int i = 3; i < maxfd; i++) {
            if (i != outputPipe[1] && i != inputPipe[0]) {
                close(i);
            }
        }

        if (replacementEnvironment) {
            extern char **environ;
            environ = replacementEnvironment;
        }
        signal(SIGCHLD, SIG_DFL);
        execl("/bin/sh", "/bin/sh", "-c", [command UTF8String], 0);

        /* exec error */
        fprintf(stderr, "## exec failed %s for command /bin/sh -c %s##\n", strerror(errno), [command UTF8String]);
        _exit(-1);
    } else if (pid < (pid_t)0) {
        DLog(@"fork() failed: %s", strerror(errno));
        for (int i = 0; i < 2; i++) {
            close(inputPipe[i]);
            close(outputPipe[i]);
            close(errorPipe[i]);
        }
        if (replacementEnvironment) {
            iTermFreeeNullTerminatedCStringArray(replacementEnvironment);
        }
        [self showLaunchFailure];
        return nil;
    }

    close(inputPipe[0]);
    close(outputPipe[1]);
    close(errorPipe[1]);
    if (replacementEnvironment) {
        iTermFreeeNullTerminatedCStringArray(replacementEnvironment);
    }

    return [Coprocess coprocessWithPid:pid
                               command:command
                              outputFd:inputPipe[1]
                               inputFd:outputPipe[0]
                               errorFd:errorPipe[0]];
}

+ (void)showLaunchFailure {
    [iTermWarning showWarningWithTitle:@""
                               actions:@[ iTermLocalizedOK() ]
                             accessory:nil
                            identifier:nil
                           silenceable:kiTermWarningTypePersistent
                               heading:NSLocalizedStringWithDefaultValue(@"Coprocess.FailedToLaunch", nil, [NSBundle mainBundle], @"Failed to launch coprocess.", @"Error shown when a coprocess could not be launched.")
                                window:nil];
}

+ (Coprocess *)coprocessWithPid:(pid_t)pid
                        command:(NSString *)command
                       outputFd:(int)outputFd
                        inputFd:(int)inputFd
                        errorFd:(int)errorFd {
    Coprocess *result = [[Coprocess alloc] init];
    result.pid = pid;
    result->_ownedWriteFileDescriptor = [[iTermOwnedFileDescriptor alloc] initWithFileDescriptor:outputFd];
    result->_ownedReadFileDescriptor = [[iTermOwnedFileDescriptor alloc] initWithFileDescriptor:inputFd];

    result->_ownedWriteFileDescriptor.nonblocking = YES;
    result->_ownedReadFileDescriptor.nonblocking = YES;
    result->_stderrGroup = dispatch_group_create();
    [result monitorErrorsOnFileDescriptor:errorFd];
    result.command = command;
    return result;
}

+ (void)setSilentlyIgnoreErrors:(BOOL)shouldIgnore fromCommand:(NSString *)command {
    NSArray *array = [[iTermUserDefaults userDefaults] objectForKey:iTermCoprocessCommandsToIgnoreErrorOutputPrefsKey] ?: @[];
    if (shouldIgnore) {
        array = [array arrayByAddingObject:command];
        array = [[NSSet setWithArray:array] allObjects];
    } else {
        array = [array arrayByRemovingObject:command];
    }
    [[iTermUserDefaults userDefaults] setObject:array forKey:iTermCoprocessCommandsToIgnoreErrorOutputPrefsKey];
}

+ (BOOL)shouldIgnoreErrorsFromCommand:(NSString *)command {
    if (!command) {
        return YES;
    }
    return ([[[iTermUserDefaults userDefaults] objectForKey:iTermCoprocessCommandsToIgnoreErrorOutputPrefsKey] containsObject:command]);
}

- (instancetype)init {
    self = [super init];
    if (self) {
        inputBuffer_ = [[NSMutableData alloc] init];
        outputBuffer_ = [[NSMutableData alloc] init];
    }
    return self;
}

// Ties the pipes' lifetimes to this object's rather than to whoever else holds their wrappers. A
// lease (such as a task I/O monitor's) still keeps them open until it is released.
- (void)dealloc {
    [_ownedWriteFileDescriptor close];
    [_ownedReadFileDescriptor close];
}

- (void)monitorErrorsOnFileDescriptor:(int)errorFd {
    _errorFd = errorFd;
    dispatch_queue_t queue = dispatch_queue_create("com.iterm2.coprocess-errors", 0);
    _errors = [[NSMutableString alloc] init];
    dispatch_group_t group = _stderrGroup;
    dispatch_group_enter(group);
    dispatch_async(queue, ^{
        FILE *f = fdopen(errorFd, "r");
        if (!f) {
            close(errorFd);
            self.savedErrors = self->_errors;
            dispatch_group_leave(group);
            return;
        }
        while (1) {
            size_t size = 0;
            char *line = fgetln(f, &size);
            if (line == NULL) {
                break;
            }
            if (size > 0) {
                NSData *data = [NSData dataWithBytes:line length:size];
                NSString *string = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                @synchronized (self) {
                    if (self->_errors.length < 100000) {
                        [self->_errors appendFormat:@"%@\n", string];
                        if (self->_errors.length >= 100000) {
                            [self->_errors appendString:@"\n-- output truncated --\n"];
                        }
                    }
                }
            }
        }
        // Closes errorFd.
        fclose(f);
        self.savedErrors = self->_errors;
        dispatch_group_leave(group);
    });
}

- (int)write
{
    if (self.pid < 0 || writePipeClosed_) {
        return -1;
    }
    __block int n = -1;
    // Captured in the block: a close deferred until the block returns could change errno.
    __block int error = EBADF;
    [_ownedWriteFileDescriptor withFileDescriptor:^(int fd) {
        n = write(fd, [outputBuffer_ bytes], [outputBuffer_ length]);
        error = errno;
    }];

    if (n < 0 && (!(error == EAGAIN || error == EINTR))) {
        writePipeClosed_ = YES;
    } else if (n == 0) {
        writePipeClosed_ = YES;
    } else if (n > 0) {
        [outputBuffer_ replaceBytesInRange:NSMakeRange(0, n)
                                 withBytes:""
                                    length:0];
    }
    return n;
}

- (int)read
{
    if (self.pid < 0) {
        return -1;
    }
    int rc = 0;
    while (inputBuffer_.length < kMaxInputBufferSize) {
        char buffer[1024];
        char *bufferPointer = buffer;
        __block int n = -1;
        // Captured in the block: a close deferred until the block returns could change errno.
        __block int error = EBADF;
        [_ownedReadFileDescriptor withFileDescriptor:^(int fd) {
            n = read(fd, bufferPointer, sizeof(buffer));
            error = errno;
        }];
        if (n == 0) {
            rc = 0;
            eof_ = YES;
            break;
        } else if (n < 0) {
            if (error != EAGAIN && error != EINTR) {
                eof_ = YES;
                rc = n;
                break;
            }
        } else {
            rc += n;
            [inputBuffer_ appendBytes:buffer length:n];
        }
        if (n < sizeof(buffer)) {
            break;
        }
    }
    return rc;
}

- (BOOL)wantToRead
{
    return self.pid >= 0 && !eof_ && (inputBuffer_.length < kMaxInputBufferSize);
}

- (BOOL)wantToWrite
{
    return self.pid >= 0 && !eof_ && !writePipeClosed_ && (outputBuffer_.length > 0);
}

- (void)mainProcessDidTerminate
{
    [self terminate];
}

- (void)terminate {
    if (self.pid > 0) {
        kill(self.pid, 15);
        // Closing waits for anything still using them, such as a task I/O monitor.
        [_ownedWriteFileDescriptor close];
        [_ownedReadFileDescriptor close];
        self.pid = -1;
        @synchronized (self) {
            [self notifyWhenErrorOutputIsComplete:^(NSString *errors) {
                if (errors.length > 0) {
                    [self.delegate coprocess:self didTerminateWithErrorOutput:errors];
                }
            }];
        }
    }
}

- (void)notifyWhenErrorOutputIsComplete:(void (^)(NSString *errors))completion {
    dispatch_group_notify(_stderrGroup, dispatch_get_main_queue(), ^{
        completion(self.savedErrors);
    });
}

- (int)errorFileDescriptorForTesting {
    return _errorFd;
}

@end
