//
//  MultiServerTestHarness.h
//  ModernTests
//
//  Runs a real iTermServer in a temporary folder and talks to it over its socket. Unlike
//  iTermFileDescriptorMultiClient, this does one thing at a time and lets a test see every message. It never
//  touches the folder or the servers that iTerm2 itself uses.
//

#import <Foundation/Foundation.h>

#import "iTermMultiServerProtocol.h"

NS_ASSUME_NONNULL_BEGIN

// A child of the server, with the master side of its tty.
@interface MultiServerTestChild : NSObject
@property (nonatomic, readonly) pid_t pid;
@property (nonatomic, readonly) int masterFD;
// Whether it had terminated when the server reported it.
@property (nonatomic, readonly) BOOL terminated;
// The clone state the server reported for it, if any.
@property (nonatomic, copy, nullable) NSString *cloneState;

- (instancetype)initWithPID:(pid_t)pid masterFD:(int)masterFD terminated:(BOOL)terminated NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// Types `string`.
- (BOOL)write:(NSString *)string;
// Reads output until it contains `string`. Returns what it read, or nil if that didn't happen in time.
- (nullable NSString *)readUntil:(NSString *)string;
// Types a unique line and returns whether it came back.
- (BOOL)echoes;
// NO once the server has waited on it.
- (BOOL)exists;
@end

// A connection to a server. Every method returns nil or NO if the server hangs up or takes too long.
@interface MultiServerTestConnection : NSObject
@property (nonatomic, readonly) int writeFD;
// These come from the last handshake.
@property (nonatomic, readonly) int protocolVersion;
@property (nonatomic, readonly) pid_t serverPID;
@property (nonatomic, readonly) NSArray<MultiServerTestChild *> *children;

// Connects and reads the message that has the file descriptor to write to.
+ (nullable instancetype)connectionToSocketAtPath:(NSString *)path;
// Connects and does nothing else. Returns the socket, or -1.
+ (int)connectToSocketAtPath:(NSString *)path;

- (instancetype)initWithReadFD:(int)readFD writeFD:(int)writeFD NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (BOOL)send:(iTermMultiServerClientOriginatedMessage *)message;
// Calls `block` with the next message.
- (BOOL)receive:(void (NS_NOESCAPE ^)(iTermMultiServerServerOriginatedMessage *message))block;

- (BOOL)handshakeWithMaximumProtocolVersion:(int)maximumProtocolVersion;
- (nullable MultiServerTestChild *)launch:(NSArray<NSString *> *)argv;
// Reads `count` messages. Returns the pids of the children they say have terminated.
- (nullable NSSet<NSNumber *> *)readTerminations:(NSUInteger)count;
// Asks the server to keep `cloneState` for the child. There is no response.
- (BOOL)setCloneState:(NSString *)cloneState forPID:(pid_t)pid;
// Returns the status from waitpid(), or nil if the server doesn't have it.
- (nullable NSNumber *)waitForPID:(pid_t)pid;

- (void)disconnect;
@end

@interface MultiServerTestServer : NSObject
@property (nonatomic, readonly) pid_t pid;
@property (nonatomic, readonly) NSString *socketPath;
// The connection it was launched with.
@property (nonatomic, readonly) MultiServerTestConnection *initialConnection;

// The iTermServer that was built with the app.
+ (nullable NSString *)builtExecutable;

// Makes a folder that only this user can use.
+ (nullable NSString *)makeTemporaryDirectory;

// `softLimit` is how many files it may have open unless it changes that. `usesSpawn` is for the server's
// setting to launch children with posix_spawn.
+ (nullable instancetype)launchExecutable:(NSString *)executable
                              inDirectory:(NSString *)directory
                                softLimit:(int)softLimit
                                usesSpawn:(BOOL)usesSpawn;
- (instancetype)init NS_UNAVAILABLE;

- (BOOL)isRunning;
- (nullable NSString *)executablePath;
// Kills it, which also ends its children.
- (void)kill;

// How many files a process has open, or -1 if there's no such process.
+ (int)numberOfFileDescriptorsInProcess:(pid_t)pid;
// Waits until every process in `pids` has exited, whether or not it has been waited on. Returns NO if that
// takes too long.
+ (BOOL)waitForProcessesToExit:(NSArray<NSNumber *> *)pids;
// Calls `condition` until it returns YES. Returns NO if that takes too long. Use this only for something that
// has no event to wait for, such as another process waiting on its child.
+ (BOOL)waitUntil:(BOOL (NS_NOESCAPE ^)(void))condition;
@end

NS_ASSUME_NONNULL_END
