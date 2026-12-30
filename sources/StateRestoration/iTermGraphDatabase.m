//
//  iTermGraphDatabase.m
//  iTerm2
//
//  Created by George Nachman on 7/27/20.
//

#import "iTermGraphDatabase.h"

#import "DebugLogging.h"
#import "FMDatabase.h"
#import "NSArray+iTerm.h"
#import "NSData+iTerm.h"
#import "NSObject+iTerm.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermGeneration.h"
#import "iTermGraphDeltaEncoder.h"
#import "iTermWarning.h"
#import "iTermPromise.h"
#import "iTermThreadSafety.h"
#import <sqlite3.h>
#import <stdatomic.h>

static BOOL iTermGraphDatabaseLoadErrorIndicatesCorruption(NSError * _Nullable error) {
    if (!error) {
        return NO;
    }
    if ([error.domain isEqualToString:@"com.iterm2.graph-transformer"]) {
        return YES;
    }
    if ([error.domain isEqualToString:@"FMDatabase"] && error.code > 0) {
        switch (error.code & 0xFF) {
            case SQLITE_CORRUPT:
            case SQLITE_FORMAT:
            case SQLITE_NOTADB:
                return YES;
            default:
                return NO;
        }
    }
    return NO;
}

@class iTermGraphDatabaseState;

@interface iTermGraphDatabaseState: iTermSynchronizedState<iTermGraphDatabaseState *>
@property (nonatomic, strong) id<iTermDatabase> db;

- (instancetype)initWithQueue:(dispatch_queue_t)queue database:(id<iTermDatabase>)db;
@end

@implementation iTermGraphDatabaseState

- (instancetype)initWithQueue:(dispatch_queue_t)queue database:(id<iTermDatabase>)db {
    self = [super initWithQueue:queue];
    if (self) {
        _db = db;
    }
    return self;
}

@end

@interface iTermGraphDatabase()
@property (nullable, atomic, readwrite) iTermEncoderGraphRecord *record;
@property (atomic, readwrite) NSInteger epoch;
@property (atomic, readwrite) BOOL needsFullSave;
@end

@implementation iTermGraphDatabase {
    NSInteger _recoveryCount;
    // Database thread only. YES once a save has dropped the pods of the tree loaded at launch.
    // After that each save drops only the pods it wrote: the records it reused were dropped by
    // an earlier save.
    BOOL _droppedLoadedPods;
    _Atomic int _updating;
    _Atomic int _invalid;

    // Load complete means that the initial attempt to load the DB has finished. It may have failed, leaving
    // us without any state, but it is now safe to proceed to use the graph DB as it won't change out
    // from under you after this point.
    // There is no promised value. This is just used as a barrier.
    iTermPromise *_loadCompletePromise;
    iTermCyclicLog *_log;
}

- (instancetype)initWithDatabase:(id<iTermDatabase>)db {
    self = [super init];
    if (self) {
        if (![db lock]) {
            DLogCyclic(_log, @"Could not acquire lock. Give up.");
            return nil;
        }
        _log = [[iTermCyclicLog alloc] init];
        _updating = ATOMIC_VAR_INIT(0);
        _invalid = ATOMIC_VAR_INIT(0);
        _thread = [[iTermThread alloc] initWithLabel:@"com.iterm2.graph-db"
                                        stateFactory:^iTermSynchronizedState * _Nonnull(dispatch_queue_t  _Nonnull queue) {
            return [[iTermGraphDatabaseState alloc] initWithQueue:queue
                                                         database:db];
        }];

        _url = [db url];
        _loadCompletePromise = [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
            [_thread dispatchAsync:^(iTermGraphDatabaseState *state) {
                [self finishInitialization:state];
                [seal fulfill:[NSNull null]];
            }];
        }];
    }
    return self;
}

- (void)doHousekeeping {
    [_thread dispatchAsync:^(iTermGraphDatabaseState *state) {
        // PRAGMA returns a result set, so we must use executeQuery. The statement only
        // runs when the result set is stepped, so call next before closing it.
        FMResultSet *rs = [state.db executeQuery:@"pragma wal_checkpoint"];
        [rs next];
        [rs close];
        [state.db executeUpdate:@"vacuum"];
        // In WAL mode vacuum writes a full copy of the database into the WAL. A passive
        // checkpoint copies it back but leaves the WAL file at that size, so truncate it.
        [self truncateWAL:state];
    }];
}

- (void)truncateWAL {
    [_thread dispatchAsync:^(iTermGraphDatabaseState *state) {
        [self truncateWAL:state];
    }];
}

// Checkpoints every frame in the WAL into the database and truncates the WAL to zero bytes.
- (void)truncateWAL:(iTermGraphDatabaseState *)state {
    if (!state.db) {
        return;
    }
    // PRAGMA returns a result set, so we must use executeQuery. The statement only runs when
    // the result set is stepped, so call next before closing it.
    FMResultSet *rs = [state.db executeQuery:@"pragma wal_checkpoint(TRUNCATE)"];
    if ([rs next]) {
        // Columns are busy, log frames, checkpointed frames.
        DLogCyclic(_log, @"wal_checkpoint(TRUNCATE) busy=%@ log=%@ checkpointed=%@",
                   @([rs longLongIntForColumnIndex:0]),
                   @([rs longLongIntForColumnIndex:1]),
                   @([rs longLongIntForColumnIndex:2]));
    } else {
        DLogCyclic(_log, @"wal_checkpoint(TRUNCATE) failed: %@", state.db.lastError);
    }
    [rs close];
}

- (void)finishInitialization:(iTermGraphDatabaseState *)state {
    if ([self reallyFinishInitialization:state]) {
        return;
    }
    // Failed.
    [state.db unlock];
    state.db = nil;
    _invalid = YES;
}

- (BOOL)reallyFinishInitialization:(iTermGraphDatabaseState *)state {
    if (![self openAndInitializeDatabase:state]) {
        DLogCyclic(_log, @"openAndInitialize failed. Attempt recovery.");
        return [self attemptRecovery:state];
    }
    DLogCyclic(_log, @"Opened ok.");

    NSError *error = nil;
    self.record = [self load:state error:&error];
    if (error) {
        if (iTermGraphDatabaseLoadErrorIndicatesCorruption(error)) {
            DLogCyclic(_log, @"load failed with corruption error. Attempt recovery. %@", error);
            return [self attemptRecovery:state];
        }
        RLog(@"load failed with non-corruption error; leaving database file intact: %@", error);
        [state.db close];
        return NO;
    }
    DLogCyclic(_log, @"Loaded ok. Root record: key=%@ id=%@ gen=%@ rowid=%@",
               self.record.key, self.record.identifier, @(self.record.generation), self.record.rowid);
    [self addGenerationBaselineAboveRecord:self.record];

    return YES;
}

// Everything allocated from now on must differ from every generation in the saved state, or the
// delta encoder could mistake changed content for a saved record. See iTermGeneration.h.
- (void)addGenerationBaselineAboveRecord:(iTermEncoderGraphRecord *)root {
    if (!root) {
        return;
    }
    NSInteger maximum = 0;
    NSMutableArray<iTermEncoderGraphRecord *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count) {
        iTermEncoderGraphRecord *record = stack.lastObject;
        [stack removeLastObject];
        if (record.generation != iTermGenerationAlwaysEncode) {
            maximum = MAX(maximum, record.generation);
        }
        [stack addObjectsFromArray:record.graphRecords];
    }
    DLogCyclic(_log, @"Add generation baseline above %@", @(maximum));
    iTermGenerationAddBaseline(maximum + 1);
}

// NOTE: It is critical that the completion block not be called synchronously.
- (BOOL)updateSynchronously:(BOOL)sync
                      block:(void (^ NS_NOESCAPE)(iTermGraphEncoder * _Nonnull))block
                 completion:(nullable iTermCallback *)completion {
    return [self updateSynchronously:sync block:block completion:completion retryAfterRecovery:YES];
}

- (BOOL)updateSynchronously:(BOOL)sync
                      block:(void (^ NS_NOESCAPE)(iTermGraphEncoder * _Nonnull))block
                 completion:(nullable iTermCallback *)completion
         retryAfterRecovery:(BOOL)retryAfterRecovery {
    DLogCyclic(_log, @"updateSynchronously:%@", @(sync));
    assert([NSThread isMainThread]);
    if (_invalid) {
        DLogCyclic(_log, @"Invalid, so fail");
        [completion invokeWithObject:@NO];
        return YES;
    }
    if (self.updating) {
        if (!sync) {
            DLogCyclic(_log, @"Already updating and asynchronous, do nothing.");
            return NO;
        }
        // Never let two saves overlap. Each save is a delta against self.record, which the
        // previous save only publishes when it finishes on _thread. Building this encoder now
        // would diff against the same base as the pending save, so both would insert every
        // node that is new since then, leaving duplicate sibling rows that break later saves.
        // Wait for the pending save to finish and publish its result first.
        RLog(@"Synchronous save requested while a save is pending. Waiting for it to finish.");
        [_thread dispatchSync:^(iTermGraphDatabaseState *state) {}];
    }
    ITBetaAssert(!self.updating, @"Save still pending after draining the graph database thread");
    DLogCyclic(_log, @"beginUpdate");
    [self beginUpdate];
    // You have to wait for loading to complete before initializing the delta encoder or you can end
    // up with two root nodes when a second instance of iTerm2 just quit and this races against loading.
    [_loadCompletePromise wait];
    DLogCyclic(_log, @"Creating encoder. self.record: key=%@ id=%@ rowid=%@ ptr=%p",
               self.record.key, self.record.identifier, self.record.rowid, self.record);
    iTermGraphDeltaEncoder *encoder = [[iTermGraphDeltaEncoder alloc] initWithPreviousRevision:self.record];
    block(encoder);
    __weak __typeof(self) weakSelf = self;

    iTermCyclicLog *log = _log;
    void (^perform)(iTermGraphDatabaseState *) = ^(iTermGraphDatabaseState *state) {
        DLogCyclic(log, @"Perform weakSelf=%@", weakSelf);
        if (!self->_invalid) {
            [weakSelf trySaveEncoder:encoder state:state];
        }
        DLogCyclic(log, @"endUpdate");
        [weakSelf endUpdate];
        // After endUpdate, so a save the completion starts isn't refused as overlapping this one.
        // The next save can't reset needsFullSave until this block returns.
        [completion invokeWithObject:@(weakSelf.needsFullSave)];
    };
    if (sync) {
        DLogCyclic(_log, @"dispatch sync");
        [_thread dispatchSync:perform];
        if (self.needsFullSave && retryAfterRecovery) {
            // The synchronous save is the last one at quit, so nothing would make the save that
            // recovery asks for. Make it now, once: it's a full encode on the main thread.
            // Recovery cleared self.record, so this encodes everything.
            RLog(@"A synchronous save recovered. Save everything into the new database.");
            return [self updateSynchronously:YES block:block completion:nil retryAfterRecovery:NO];
        }
    } else {
        DLogCyclic(_log, @"dispatch async");
        [_thread dispatchAsync:perform];
    }
    return YES;
}

- (void)invalidateSynchronously:(BOOL)sync {
    if (sync) {
        [_thread dispatchSync:^(iTermGraphDatabaseState *_Nullable state) {
            [self reallyInvalidate:state];
        }];
    } else {
        [_thread dispatchAsync:^(iTermGraphDatabaseState *_Nullable state) {
            [self reallyInvalidate:state];
        }];
    }
}

- (void)reallyInvalidate:(iTermGraphDatabaseState *)state {
    _invalid = YES;
    [state.db executeUpdate:@"delete from Node"];
    [state.db close];
    state.db = nil;
}

- (id<iTermDatabase>)db {
    __block id<iTermDatabase> db = nil;
    [_thread dispatchSync:^(iTermGraphDatabaseState *state) {
        db = state.db;
    }];
    return db;
}

- (void)whenReady:(void (^)(void))readyBlock {
    [_loadCompletePromise onQueue:dispatch_get_main_queue() then:^(id value){ readyBlock(); }];
}

- (void)waitUntilReady {
    [_loadCompletePromise wait];
}

#pragma mark - Private

// any queue
- (BOOL)updating {
    return _updating > 0;
}

// any queue
- (void)beginUpdate {
    _updating++;
}

// any queue
- (void)endUpdate {
    _updating--;
}

// This will mutate encoder.record.
- (void)trySaveEncoder:(iTermGraphDeltaEncoder *)encoder
                 state:(iTermGraphDatabaseState *)state {
    DLogCyclic(_log, @"trySaveEncoder");
    NSMutableArray<iTermEncoderGraphRecord *> *written = [NSMutableArray array];
    BOOL ok = YES;
    // Only a save that recovers asks for another. Once recovery stops being attempted, asking
    // would just repeat a save that fails.
    self.needsFullSave = NO;
    @try {
        if (!state.db) {
            ok = NO;
            DLogCyclic(_log, @"I have no db");
            return;
        }
        if ([self save:encoder state:state written:written]) {
            _recoveryCount = 0;
            DLogCyclic(_log, @"Save succeeded");
            return;
        }

        DLogCyclic(_log, @"save failed: %@ with recovery count %@", state.db.lastError, @(_recoveryCount));
        ok = NO;
        if (_recoveryCount >= 3) {
            DLogCyclic(_log, @"Not attempting recovery.");
            return;
        }
        _recoveryCount += 1;
        // Start over with an empty database. The tree that failed to save can't be written
        // instead: the records it reused from earlier saves have dropped their pods. The next
        // save has no previous revision, so it encodes everything from live objects.
        DLogCyclic(_log, @"Starting recovery attempt %@", @(_recoveryCount));
        const BOOL recovered = [self attemptRecovery:state];
        DLogCyclic(_log, @"Recovery attempt %@ result: %@", @(_recoveryCount), @(recovered));
        if (recovered) {
            _droppedLoadedPods = YES;
            self.needsFullSave = YES;
        }
    } @catch (NSException *exception) {
        NSString *description = [NSString stringWithFormat:@"%@:\n%@\n%@",
                                 exception.name,
                                 exception.reason,
                                 [exception.it_originalCallStackSymbols componentsJoinedByString:@"\n"]];
        DLogCyclic(_log, @"Exception: %@", description);
        [_log fatalError];
        ok = NO;
    } @finally {
        if (ok) {
            // Use this record as the new baseline.
            DLogCyclic(_log, @"Save succeeded. Setting self.record from encoder.record: rowid=%@ ptr=%p",
                       encoder.record.rowid, encoder.record);
            self.record = encoder.record;
            [self dropPodsAfterSavingRecord:encoder.record written:written];
        } else {
            // Clear self.record so the next save encodes everything rather than diffing against
            // a state the database doesn't have.
            DLogCyclic(_log, @"Save failed. Clearing self.record (was ptr=%p rowid=%@)",
                       self.record, self.record.rowid);
            self.record = nil;
        }
#if BETA
        // Tests can opt out of the abort so they can observe a corrupted
        // self.record via their own assertions instead of dying mid-save.
        if (!getenv("ITERM2_SKIP_GRAPH_INTEGRITY_ASSERT")) {
            [self assertRecordIntegrity:self.record];
        }
#endif
    }
}

- (void)assertRecordIntegrity:(iTermEncoderGraphRecord *)record {
    if (!record) {
        return;
    }
    ITAssertWithMessage(record.rowid != nil, @"Record missing rowid: %@", record);
    for (iTermEncoderGraphRecord *child in record.graphRecords) {
        [self assertRecordIntegrity:child];
    }
}

// Replaces the database with an empty one. On failure, the db will be closed.
- (BOOL)attemptRecovery:(iTermGraphDatabaseState *)state {
    if (!state.db) {
        return NO;
    }
    // Close and unlink the old database.
    [state.db close];
    [state.db unlink];
    // Rowids handed out before now don't name rows in whatever database comes next.
    self.epoch = self.epoch + 1;

    // Save the URL before releasing the old instance.
    NSURL *url = [state.db url];

    // Release the advisory lock from the old instance before creating a new one.
    [state.db unlock];

    // Create a brand new FMDatabase instance to avoid any corrupted state from
    // the old instance (especially if files were externally moved while open).
    state.db = [[iTermSqliteDatabaseImpl alloc] initWithURL:url];

    // Acquire the lock with the new instance.
    if (![state.db lock]) {
        DLogCyclic(_log, @"Failed to acquire lock after recovery.");
        return NO;
    }

    // Open and initialize the fresh database.
    if (![self openAndInitializeDatabase:state]) {
        DLogCyclic(_log, @"Failed to open and initialize datbase after deleting it.");
        return NO;
    }
    DLogCyclic(_log, @"Opened database after deleting it.");
    return YES;
}

// Adds the records whose rows it writes to `written`.
- (BOOL)save:(iTermGraphDeltaEncoder *)encoder
       state:(iTermGraphDatabaseState *)state
     written:(NSMutableArray<iTermEncoderGraphRecord *> *)written {
    DLogCyclic(_log, @"save");
    assert(state.db);

    const BOOL ok = [state.db transaction:^BOOL{
        return [self reallySave:encoder state:state written:written];
    }];
    if (!ok) {
        DLogCyclic(_log, @"Commit transaction failed: %@", state.db.lastError);
    }
    return ok;
}

// Runs within a transaction.
- (BOOL)reallySave:(iTermGraphDeltaEncoder *)encoder
             state:(iTermGraphDatabaseState *)state
           written:(NSMutableArray<iTermEncoderGraphRecord *> *)written {
    DLog(@"Start saving");
    NSDate *start = [NSDate date];
    const BOOL ok =
    [encoder enumerateRecords:^(iTermEncoderGraphRecord * _Nullable before,
                                iTermEncoderGraphRecord * _Nullable after,
                                NSNumber *parent,
                                NSString *path,
                                BOOL *stop) {
        if (before && !before.rowid) {
            NSString *reason = [NSString stringWithFormat:@"MissingRowID: Before lacking a rowid! path=%@ before: key=%@ id=%@ gen=%@ ptr=%p after: key=%@ id=%@ gen=%@ rowid=%@ ptr=%p",
                                path,
                                before.key,
                                before.identifier,
                                @(before.generation),
                                before,
                                after.key,
                                after.identifier,
                                @(after.generation),
                                after.rowid,
                                after];
            @throw [NSException exceptionWithName:@"MissingRowID"
                                           reason:reason
                                         userInfo:nil];
        }
        if (before && !after) {
            if (before.hasLargeData && before.database == self) {
                // Keep fold content loaded at launch until the next launch: a fold restored from
                // this row reads it lazily and may outlive the record, as when its session is
                // closed but can still be undone. Folds created since hold their content in
                // memory. Opening deletes rows without a parent.
                if (![state.db executeUpdate:@"update Node set parent=-1 where rowid=?", before.rowid]) {
                    *stop = YES;
                }
                return;
            }
            if (![state.db executeUpdate:@"delete from Node where rowid=?", before.rowid]) {
                *stop = YES;
                return;
            }
            return;
        }
        if (!before && after) {
            // Put data in large_data column if key is iTermLargeContentMetadata.largeContentKey (for lazy loading)
            NSData *nodeData = after.data ?: [NSData data];
            NSData *smallData = nil;
            NSData *largeData = nil;
            BOOL useLargeDataColumn = [after.key isEqualToString:iTermLargeContentMetadata.largeContentKey];
            if (useLargeDataColumn) {
                largeData = nodeData;
            } else {
                smallData = nodeData;
            }

            if (![state.db executeUpdate:@"insert into Node (key, identifier, parent, data, generation, large_data) values (?, ?, ?, ?, ?, ?)",
                  after.key, after.identifier, parent, smallData ?: [NSData data], @(after.generation), largeData ?: [NSNull null]]) {
                *stop = YES;
                return;
            }
            if (after.alwaysEncoded) {
                after.writtenDigest = nodeData.it_sha256;
            }
            NSNumber *lastInsertRowID = state.db.lastInsertRowId;
            if (parent.integerValue == 0) {
                // Not private: the path is a key path within the saved-state graph, not a
                // file path.
                RLog(@"Insert root node with path %@, rowid %@", path, lastInsertRowID);
            }
            assert(lastInsertRowID);
            @try {
                // Issue 9117
                after.rowid = lastInsertRowID;
            } @catch (NSException *exception) {
                @throw [exception it_rethrowWithMessage:@"after.key=%@ after.identifier=%@", after.key, after.identifier];
            }
            [written addObject:after];
            return;
        }
        if (before && after) {
            if (before.parent == nil) {
                // Not private: the path is a key path within the saved-state graph, not a
                // file path.
                RLog(@"Updating root with path %@, rowid %@", path, before.rowid);
            }
            if (after.rowid == nil) {
                after.rowid = before.rowid;
            } else {
                // A reused record (before == after) was saved already and may have dropped its pod.
                if (before == after || (before.generation == after.generation && !after.alwaysEncoded)) {
                    DLog(@"Don't update rowid %@ %@[%@] because it is unchanged", before.rowid, after.key, after.identifier);
                    return;
                }
            }
            assert(before.rowid.longLongValue == after.rowid.longLongValue);

            // Put data in large_data column if key is iTermLargeContentMetadata.largeContentKey (for lazy loading)
            NSData *nodeData = after.data;

            // Most nodes are re-encoded on every save (iTermGenerationAlwaysEncode). They keep their
            // generation across saves, so when the bytes written last time are also unchanged the
            // row is already correct. Compare digests of the archived bytes rather than pods: the
            // previous record's pod may alias a container the caller has since mutated in place.
            NSData *digest = nil;
            if (after.alwaysEncoded) {
                digest = nodeData.it_sha256;
                if (before.generation == after.generation &&
                    before.writtenDigest &&
                    [before.writtenDigest isEqual:digest]) {
                    DLog(@"Don't update rowid %@ %@[%@] because its data is unchanged", before.rowid, after.key, after.identifier);
                    after.writtenDigest = digest;
                    [written addObject:after];
                    return;
                }
            }
            NSData *smallData = nil;
            NSData *largeData = nil;
            BOOL useLargeDataColumn = [after.key isEqualToString:iTermLargeContentMetadata.largeContentKey];
            if (useLargeDataColumn) {
                largeData = nodeData;
            } else {
                smallData = nodeData;
            }

            if (![state.db executeUpdate:@"update Node set data=?, generation=?, large_data=? where rowid=?",
                  smallData ?: [NSData data], @(after.generation), largeData ?: [NSNull null], before.rowid]) {
                *stop = YES;
                return;
            }
            after.writtenDigest = digest;
            [written addObject:after];
            return;
        }
        assert(NO);
    }];
    NSDate *end = [NSDate date];
    DLogCyclic(_log, @"Save result=%@ duration=%.1fms",
               @(ok), (end.timeIntervalSinceNow - start.timeIntervalSinceNow) * 1000);
    return ok;
}

- (BOOL)createTables:(iTermGraphDatabaseState *)state {
    // PRAGMA returns a result set, so we must use executeQuery. executeQuery only prepares the
    // statement; it does not run until the result set is stepped, so call next before closing.
    FMResultSet *rs = [state.db executeQuery:@"PRAGMA journal_mode=WAL"];
    if (![rs next]) {
        DLog(@"Failed to set journal_mode=WAL");
    }
    [rs close];

    // In WAL mode, synchronous=NORMAL syncs at checkpoints instead of on every
    // commit. This trades a small durability window (commits since the last
    // checkpoint can be lost on power loss or kernel panic, but not on an app
    // crash, and the database can never be corrupted) for far fewer fsync stalls
    // and much less sustained disk I/O. Restorable state is best-effort and
    // re-saved constantly, so being set back to the previous save on a hard
    // poweroff is acceptable, and it avoids the write pressure that can get the
    // process jetsammed. Unlike journal_mode (persisted in the db header),
    // synchronous is per-connection and resets to FULL on each open, so it must be
    // set here every time we open the database.
    if (![state.db executeUpdate:@"PRAGMA synchronous=NORMAL"]) {
        DLog(@"Failed to set synchronous=NORMAL");
    }

    if (![state.db executeUpdate:@"create table if not exists Node (key text not null, identifier text not null, parent integer not null, data blob)"]) {
        return NO;
    }
    [state.db executeUpdate:@"create index if not exists parent_index on Node (parent)"];

    // Delete nodes without parents.
    [state.db executeUpdate:
     @"delete from Node where "
     @"  rowid in ("
     @"    select child.rowid as id "
     @"      from "
     @"        Node as child"
     @"        left join "
     @"          Node as parentNode "
     @"          on parentNode.rowid = child.parent "
     @"      where "
     @"        parentNode.rowid is NULL and "
     @"        child.parent != 0"
     @"  )"];

    [self migrateDatabase:state.db];
    return YES;
}

// If this returns YES, the database is open and has the expected tables.
- (BOOL)openAndInitializeDatabase:(iTermGraphDatabaseState *)state {
    if (![state.db open]) {
        return NO;
    }

    if (![self createTables:state]) {
        DLogCyclic(_log, @"Create table failed: %@", state.db.lastError);
        [state.db close];
        return NO;
    }

    if (![self migrateSchemaIfNeeded:state]) {
        DLogCyclic(_log, @"Schema migration failed: %@", state.db.lastError);
        [state.db close];
        return NO;
    }

    return YES;
}

#pragma mark - Schema Migration

// Schema versions:
// 0: Original schema (key, identifier, parent, data)
// 1: Added generation column and large_data column
- (NSInteger)detectSchemaVersion:(iTermGraphDatabaseState *)state {
    id<iTermDatabaseResultSet> rs = [state.db executeQuery:@"PRAGMA table_info(Node)"];
    BOOL hasGeneration = NO;
    BOOL hasLargeData = NO;
    while ([rs next]) {
        NSString *name = [rs stringForColumn:@"name"];
        if ([name isEqualToString:@"generation"]) {
            hasGeneration = YES;
        }
        if ([name isEqualToString:@"large_data"]) {
            hasLargeData = YES;
        }
    }
    [rs close];

    if (hasGeneration && hasLargeData) {
        return 1;
    }
    return 0;
}

- (BOOL)migrateSchemaIfNeeded:(iTermGraphDatabaseState *)state {
    NSInteger version = [self detectSchemaVersion:state];
    DLogCyclic(_log, @"Current schema version: %@", @(version));

    if (version < 1) {
        DLogCyclic(_log, @"Migrating schema to version 1: adding generation and large_data columns");
        if (![state.db executeUpdate:@"ALTER TABLE Node ADD COLUMN generation INTEGER DEFAULT 0"]) {
            NSString *error = [state.db.lastError localizedDescription] ?: NSLocalizedStringWithDefaultValue(@"GraphDatabase.UnknownError", nil, [NSBundle mainBundle], @"Unknown error", @"Fallback text when no error description is available");
            dispatch_async(dispatch_get_main_queue(), ^{
                [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"GraphDatabase.MigrateGenerationFailed", nil, [NSBundle mainBundle], @"Failed to migrate session database (adding generation column): %@", @"Warning title when a database migration step fails; %@ is the error"), error]
                                           actions:@[ iTermLocalizedOK() ]
                                        identifier:@"NoSyncGraphDatabaseMigrationFailed"
                                       silenceable:kiTermWarningTypePersistent
                                            window:nil];
            });
            return NO;
        }
        if (![state.db executeUpdate:@"ALTER TABLE Node ADD COLUMN large_data BLOB"]) {
            NSString *error = [state.db.lastError localizedDescription] ?: NSLocalizedStringWithDefaultValue(@"GraphDatabase.UnknownError", nil, [NSBundle mainBundle], @"Unknown error", @"Fallback text when no error description is available");
            dispatch_async(dispatch_get_main_queue(), ^{
                [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"GraphDatabase.MigrateLargeDataFailed", nil, [NSBundle mainBundle], @"Failed to migrate session database (adding large_data column): %@", @"Warning title when a database migration step fails; %@ is the error"), error]
                                           actions:@[ iTermLocalizedOK() ]
                                        identifier:@"NoSyncGraphDatabaseMigrationFailed"
                                       silenceable:kiTermWarningTypePersistent
                                            window:nil];
            });
            return NO;
        }
    }

    return YES;
}

- (iTermEncoderGraphRecord * _Nullable)load:(iTermGraphDatabaseState *)state
                                      error:(out NSError **)error {
    DLog(@"load");
    NSMutableArray<NSArray *> *nodes = [NSMutableArray array];
    {
        DLog(@"select from Node...");
        // Select generation and check for large_data presence, but do NOT load large_data itself.
        // This avoids loading large blobs into memory during initial load.
        // Row format: [key, identifier, parent, rowid, data, generation, has_large_data]
        FMResultSet *rs = [state.db executeQuery:
            @"SELECT key, identifier, parent, rowid, data, generation, "
            @"(large_data IS NOT NULL) as has_large_data FROM Node"];
        if (!rs) {
            if (error) {
                *error = state.db.lastError ?: [NSError errorWithDomain:@"com.iterm2.graph-db"
                                                                   code:1
                                                               userInfo:@{ NSLocalizedDescriptionKey: @"Failed to query Node table" }];
            }
            return nil;
        }
        NSError *stepError = nil;
        while ([rs nextWithError:&stepError]) {
            DLog(@"Read row");
            [nodes addObject:@[ [rs stringForColumn:@"key"],
                                [rs stringForColumn:@"identifier"],
                                @([rs longLongIntForColumn:@"parent"]),
                                @([rs longLongIntForColumn:@"rowid"]),
                                [rs dataForColumn:@"data"] ?: [NSData data],
                                @([rs longLongIntForColumn:@"generation"]),
                                @([rs boolForColumn:@"has_large_data"]) ]];
        }
        DLog(@"Select done");
        [rs close];
        if (stepError) {
            if (error) {
                *error = stepError;
            }
            return nil;
        }
    }

    DLog(@"Begin transforming");
    iTermGraphTableTransformer *transformer = [[iTermGraphTableTransformer alloc] initWithNodeRows:nodes
                                                                                          database:self];
    iTermEncoderGraphRecord *record = transformer.root;
    DLog(@"Done transforming");

    if (!record) {
        if (error) {
            *error = transformer.lastError;
        }
        return nil;
    }

    return record;
}

#pragma mark - Lazy Loading

#pragma mark - iTermLargeContentProvider

- (NSDictionary *)loadLargeContentWithMetadata:(NSDictionary *)metadata {
    NSNumber *rowid = [iTermLargeContentMetadata rowidFromMetadata:metadata];
    if (!rowid) {
        return nil;
    }
    const NSInteger epoch = [iTermLargeContentMetadata epochFromMetadata:metadata];
    __block NSDictionary *result = nil;
    [_thread dispatchSync:^(iTermGraphDatabaseState *state) {
        // Check on the database thread so recovery can't change the epoch in between.
        if (epoch != self.epoch) {
            RLog(@"Not loading large data for rowid %@ from epoch %@ in epoch %@", rowid, @(epoch), @(self.epoch));
            return;
        }
        result = [self loadLargeDataForRowID:rowid state:state];
    }];
    return result;
}

// Database thread.
- (NSDictionary<NSString *, id> *)loadLargeDataForRowID:(NSNumber *)rowid
                                                  state:(iTermGraphDatabaseState *)state {
    if (!state.db) {
        RLog(@"Database is nil, cannot load large data for rowid %@", rowid);
        return nil;
    }
    NSDictionary *result = nil;
    FMResultSet *rs = [state.db executeQuery:@"SELECT large_data FROM Node WHERE rowid = ?", rowid];
    if ([rs next]) {
        NSData *data = [rs dataForColumn:@"large_data"];
        if (data.length > 0) {
            NSError *error = nil;
            NSDictionary *pod = [data it_unarchivedObjectOfBasicClassesWithError:&error];
            if (pod && !error) {
                result = pod;
            } else {
                RLog(@"Failed to unarchive large_data for rowid %@: %@", rowid, error);
            }
        }
    }
    [rs close];
    return result;
}

#pragma mark - Dropping pods

// Database thread, after a save succeeded. Nothing reads a saved pod again: later saves skip
// unchanged records and encode changed ones afresh, and restoration, which reads the loaded tree,
// finishes before the first save.
- (void)dropPodsAfterSavingRecord:(iTermEncoderGraphRecord *)root
                          written:(NSArray<iTermEncoderGraphRecord *> *)written {
    if (_droppedLoadedPods) {
        for (iTermEncoderGraphRecord *record in written) {
            [record dropPod];
        }
        return;
    }
    // The first save reuses records from the loaded tree without writing them.
    _droppedLoadedPods = YES;
    NSMutableArray<iTermEncoderGraphRecord *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count) {
        iTermEncoderGraphRecord *record = stack.lastObject;
        [stack removeLastObject];
        if (record.rowid) {
            [record dropPod];
        }
        [stack addObjectsFromArray:record.graphRecords];
    }
}

@end

