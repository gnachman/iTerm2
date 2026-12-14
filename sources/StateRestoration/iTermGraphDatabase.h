//
//  iTermGraphDatabase.h
//  iTerm2
//
//  Created by George Nachman on 7/27/20.
//

#import <Foundation/Foundation.h>

#import "iTermGraphEncoder.h"
#import "iTermDatabase.h"
#import "iTermLargeContentObject.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermCallback;
@class iTermThread;

// Manages a SQLite database that holds an encoded graph. Loads it and updates it incrementally.
@interface iTermGraphDatabase: NSObject<iTermLargeContentProvider>
// The tree as of the last successful save, or as loaded. Nil after a failed save: then the next
// save encodes everything.
@property (nullable, atomic, readonly) iTermEncoderGraphRecord *record;

// Starts at 0 and goes up each time recovery replaces the database, which renumbers its rows.
@property (atomic, readonly) NSInteger epoch;

// YES if the last save failed and recovery replaced the database with an empty one. Request
// another save soon: until one succeeds, nothing is saved.
@property (atomic, readonly) BOOL needsFullSave;
@property (nonatomic, readonly) NSURL *url;
@property (nonatomic, readonly) iTermThread *thread;

// Tests only! The database in use, which recovery replaces. Waits for the database thread.
@property (nullable, nonatomic, readonly) id<iTermDatabase> db;

- (instancetype)initWithDatabase:(id<iTermDatabase>)db NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;


// Returns NO if the completion block will never be called. Otherwise it will be called after the
// method returns (guaranteed!) with an NSNumber that is the save's needsFullSave. A synchronous
// update that recovers saves again before returning.
- (BOOL)updateSynchronously:(BOOL)sync
                      block:(void (^ NS_NOESCAPE)(iTermGraphEncoder * _Nonnull))block
                 completion:(nullable iTermCallback *)completion;
- (void)invalidateSynchronously:(BOOL)sync;
- (void)whenReady:(void (^)(void))readyBlock;
- (void)waitUntilReady;
- (void)doHousekeeping;

// Asynchronously checkpoints the WAL into the database on the database thread and truncates
// the WAL to zero bytes. Called after the final save at quit so a clean quit doesn't leave a
// WAL as large as the database behind.
- (void)truncateWAL;

@end

NS_ASSUME_NONNULL_END
