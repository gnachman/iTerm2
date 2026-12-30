//
//  iTermGraphDatabaseRecoveryTests.m
//  ModernTests
//
//  Drives iTermGraphDatabase through a real save → fail → recovery cycle to
//  exercise the recovery path in trySaveEncoder:state:completion:.
//

#import <XCTest/XCTest.h>
#import <sqlite3.h>

#import "FMDatabase.h"
#import "iTermGraphDatabase.h"
#import "iTermGraphDeltaEncoder.h"
#import "iTermGraphEncoder.h"
#import "iTermEncoderGraphRecord.h"
#import "iTermDatabase.h"
#import "iTermRestorableStateDriver.h"
#import "iTermThreadSafety.h"

#pragma mark - Failure-injection wrapper

@interface iTermGraphDBRecoveryTest_FailingResultSet : FMResultSet
- (instancetype)initWithInner:(FMResultSet *)inner
            failAfterRowCount:(NSUInteger)rowsBeforeFailure
                        error:(NSError *)error;
@end

@implementation iTermGraphDBRecoveryTest_FailingResultSet {
    FMResultSet *_inner;
    NSUInteger _rowsRemaining;
    NSError *_stepError;
}

- (instancetype)initWithInner:(FMResultSet *)inner
            failAfterRowCount:(NSUInteger)rowsBeforeFailure
                        error:(NSError *)error {
    self = [super init];
    if (self) {
        _inner = inner;
        _rowsRemaining = rowsBeforeFailure;
        _stepError = error;
    }
    return self;
}

- (BOOL)next {
    return [self nextWithError:nil];
}

- (BOOL)nextWithError:(NSError * _Nullable __autoreleasing *)outErr {
    if (_rowsRemaining == 0) {
        if (outErr) {
            *outErr = _stepError;
        }
        return NO;
    }
    _rowsRemaining -= 1;
    return [_inner nextWithError:outErr];
}

- (NSString *)stringForColumn:(NSString *)columnName {
    return [_inner stringForColumn:columnName];
}

- (long long)longLongIntForColumn:(NSString *)columnName {
    return [_inner longLongIntForColumn:columnName];
}

- (NSData *)dataForColumn:(NSString *)columnName {
    return [_inner dataForColumn:columnName];
}

- (BOOL)boolForColumn:(NSString *)columnName {
    return [_inner boolForColumn:columnName];
}

- (void)close {
    [_inner close];
    _inner = nil;
    [super close];
}

@end

// Subclass of the real SQLite-backed iTermDatabase that can be told to fail
// its next `transaction:` call or inject query/step errors on the Node load query.
@interface iTermGraphDBRecoveryTest_FailableDatabase : iTermSqliteDatabaseImpl
@property (nonatomic, assign) BOOL failNextTransaction;
@property (nonatomic, assign) BOOL didUnlink;
@property (nonatomic, strong, nullable) NSError *nodeQueryError;
@property (nonatomic, strong, nullable) NSError *nodeStepError;
@property (nonatomic, assign) NSUInteger rowsBeforeStepError;
@end

@implementation iTermGraphDBRecoveryTest_FailableDatabase {
    NSError *_injectedLastError;
}

- (void)unlink {
    _didUnlink = YES;
    [super unlink];
}

- (NSError *)lastError {
    return _injectedLastError ?: [super lastError];
}

- (id<iTermDatabaseResultSet> _Nullable)executeQuery:(NSString *)sql, ... {
    if ([sql containsString:@"FROM Node"] && ![sql containsString:@"WHERE rowid"]) {
        if (_nodeQueryError) {
            _injectedLastError = _nodeQueryError;
            return nil;
        }
        if (_nodeStepError) {
            FMResultSet *rs = (FMResultSet *)[super executeQuery:sql];
            if (!rs) {
                return nil;
            }
            return [[iTermGraphDBRecoveryTest_FailingResultSet alloc] initWithInner:rs
                                                                  failAfterRowCount:_rowsBeforeStepError
                                                                              error:_nodeStepError];
        }
    }
    if ([sql containsString:@"?"]) {
        NSMutableArray *arguments = [NSMutableArray array];
        va_list args;
        va_start(args, sql);
        for (NSUInteger i = 0; i < sql.length; i++) {
            if ([sql characterAtIndex:i] == '?') {
                id arg = va_arg(args, id);
                [arguments addObject:arg ?: [NSNull null]];
            }
        }
        va_end(args);
        return [super executeQuery:sql withNonOptionalArguments:arguments error:nil];
    }
    return [super executeQuery:sql];
}

- (BOOL)transaction:(BOOL (^ NS_NOESCAPE)(void))block {
    if (_failNextTransaction) {
        _failNextTransaction = NO;
        return NO;
    }
    return [super transaction:block];
}

@end

#pragma mark - Test

@interface iTermGraphDatabaseRecoveryTests : XCTestCase
@end

@implementation iTermGraphDatabaseRecoveryTests {
    NSURL *_url;
    iTermGraphDBRecoveryTest_FailableDatabase *_db;
    iTermGraphDatabase *_gdb;
}

- (void)setUp {
    [super setUp];
    NSString *name = [NSString stringWithFormat:@"graph-db-recovery-%@.sqlite",
                      [[NSUUID UUID] UUIDString]];
    _url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    _db = [[iTermGraphDBRecoveryTest_FailableDatabase alloc] initWithURL:_url];
    _gdb = [[iTermGraphDatabase alloc] initWithDatabase:_db];
    XCTAssertNotNil(_gdb, @"Failed to construct iTermGraphDatabase");
    [_gdb waitUntilReady];
}

- (void)tearDown {
    _gdb = nil;
    _db = nil;
    [[NSFileManager defaultManager] removeItemAtURL:_url error:nil];
    [[NSFileManager defaultManager] removeItemAtURL:[_url URLByAppendingPathExtension:@"wal"]
                                              error:nil];
    [[NSFileManager defaultManager] removeItemAtURL:[_url URLByAppendingPathExtension:@"shm"]
                                              error:nil];
    _url = nil;
    [super tearDown];
}

// Walks the graph rooted at `record` and collects the path of every record
// whose rowid is nil. Returns an empty array when the tree is fully populated.
- (NSArray<NSString *> *)pathsWithNilRowids:(iTermEncoderGraphRecord *)record
                                       path:(NSString *)path {
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    if (record.rowid == nil) {
        [result addObject:path];
    }
    for (iTermEncoderGraphRecord *child in record.graphRecords) {
        NSString *childPath = [NSString stringWithFormat:@"%@.%@[%@]@gen%@",
                               path, child.key, child.identifier, @(child.generation)];
        [result addObjectsFromArray:[self pathsWithNilRowids:child path:childPath]];
    }
    return result;
}

// Regression for a crash on the May 3 nightly. A save that encodes two siblings with the same
// (key, identifier) fails. Recovery used to replay that tree into a fresh database, but the
// save enumerator keys siblings by (key, identifier), so one duplicate never got a rowid. The
// next save found it in self.record and threw MissingRowID.
//
// Recovery now starts over with an empty database and no saved tree. The next save encodes
// everything afresh, so a failed save's tree is never published.
- (void)testRecoveryDoesNotPublishTheTreeThatFailedToSave {
    // 1. Baseline save establishes self.record with a leaf at generation 5.
    [_gdb updateSynchronously:YES
                        block:^(iTermGraphEncoder * _Nonnull encoder) {
        [encoder encodeChildWithKey:@"leaf"
                         identifier:@"1"
                         generation:5
                              block:^BOOL(iTermGraphEncoder * _Nonnull sub) {
            [sub encodeString:@"v1" forKey:@"key"];
            return YES;
        }];
    }
                   completion:nil];

    iTermEncoderGraphRecord *baselineLeaf =
        [_gdb.record childRecordWithKey:@"leaf" identifier:@"1"];
    XCTAssertNotNil(baselineLeaf.rowid,
                    @"Baseline save should produce a leaf with a rowid");

    // 2 + 3. Arm the failure and emit two encodeChild calls with the same
    // (key, identifier) but different generations.
    // Save asynchronously: a synchronous save would save again right away.
    _db.failNextTransaction = YES;
    [_gdb updateSynchronously:NO
                        block:^(iTermGraphEncoder * _Nonnull encoder) {
        [encoder encodeChildWithKey:@"leaf"
                         identifier:@"1"
                         generation:6
                              block:^BOOL(iTermGraphEncoder * _Nonnull sub) {
            [sub encodeString:@"v2a" forKey:@"key"];
            return YES;
        }];
        [encoder encodeChildWithKey:@"leaf"
                         identifier:@"1"
                         generation:7
                              block:^BOOL(iTermGraphEncoder * _Nonnull sub) {
            [sub encodeString:@"v2b" forKey:@"key"];
            return YES;
        }];
    }
                   completion:nil];
    [_gdb.thread dispatchSync:^(id state) {}];

    // Recovery starts over with an empty database and no saved tree, so the next save
    // encodes everything afresh rather than writing a tree that may hold duplicates.
    XCTAssertNil(_gdb.record, @"recovery should leave no saved tree to diff against");
    XCTAssertTrue(_gdb.needsFullSave);

    [_gdb updateSynchronously:YES
                        block:^(iTermGraphEncoder * _Nonnull encoder) {
        [encoder encodeChildWithKey:@"leaf"
                         identifier:@"1"
                         generation:7
                              block:^BOOL(iTermGraphEncoder * _Nonnull sub) {
            [sub encodeString:@"v2b" forKey:@"key"];
            return YES;
        }];
    }
                   completion:nil];

    iTermEncoderGraphRecord *root = _gdb.record;
    XCTAssertNotNil(root, @"the save after recovery should succeed");
    XCTAssertFalse(_gdb.needsFullSave);

    NSArray<NSString *> *nilPaths =
        [self pathsWithNilRowids:root path:@"root"];
    XCTAssertEqualObjects(nilPaths, @[],
                          @"The save after recovery published %lu nil-rowid record(s) at: %@",
                          (unsigned long)nilPaths.count,
                          [nilPaths componentsJoinedByString:@", "]);
}

- (void)reopenWithSQLiteSetup:(void (^ _Nullable)(iTermSqliteDatabaseImpl *db))setup
                  configureDB:(void (^ _Nullable)(iTermGraphDBRecoveryTest_FailableDatabase *db))configureDB {
    id<iTermDatabase> currentDB = _gdb.db ?: _db;
    _gdb = nil;
    _db = nil;
    XCTAssertTrue([currentDB close]);
    [currentDB unlock];

    if (setup) {
        iTermSqliteDatabaseImpl *setupDB = [[iTermSqliteDatabaseImpl alloc] initWithURL:_url
                                                                               lockName:nil];
        XCTAssertTrue([setupDB open]);
        setup(setupDB);
        XCTAssertTrue([setupDB close]);
    }

    _db = [[iTermGraphDBRecoveryTest_FailableDatabase alloc] initWithURL:_url];
    if (configureDB) {
        configureDB(_db);
    }
    _gdb = [[iTermGraphDatabase alloc] initWithDatabase:_db];
    XCTAssertNotNil(_gdb, @"Failed to reopen iTermGraphDatabase");
    [_gdb waitUntilReady];
}

- (void)reopenWithSQLiteSetup:(void (^ _Nullable)(iTermSqliteDatabaseImpl *db))setup {
    [self reopenWithSQLiteSetup:setup configureDB:nil];
}

// Corruption errors when preparing the Node query (SQLITE_CORRUPT, SQLITE_NOTADB,
// SQLITE_FORMAT, and extended corruption codes) must trigger startup recovery.
- (void)testCorruptionErrorOnNodeQueryTriggersRecovery {
    NSArray<NSNumber *> *corruptionCodes = @[
        @(SQLITE_CORRUPT),
        @(SQLITE_NOTADB),
        @(SQLITE_FORMAT),
        @(SQLITE_CORRUPT | (1 << 8)),
    ];
    for (NSNumber *code in corruptionCodes) {
        [_gdb updateSynchronously:YES block:^(iTermGraphEncoder * _Nonnull encoder) {
            [encoder encodeString:@"before" forKey:@"marker"];
        } completion:nil];
        XCTAssertNotNil(_gdb.record);

        NSError *injected = [NSError errorWithDomain:@"FMDatabase"
                                                code:code.integerValue
                                            userInfo:@{ NSLocalizedDescriptionKey: @"corrupt database" }];
        [self reopenWithSQLiteSetup:nil configureDB:^(iTermGraphDBRecoveryTest_FailableDatabase *db) {
            db.nodeQueryError = injected;
        }];

        XCTAssertTrue(_db.didUnlink, @"Expected recovery for SQLite code %@", code);
        XCTAssertEqual(_gdb.epoch, 1, @"Expected epoch bump for SQLite code %@", code);
        XCTAssertNil(_gdb.record);

        [_gdb updateSynchronously:YES block:^(iTermGraphEncoder * _Nonnull encoder) {
            [encoder encodeString:@"after" forKey:@"marker"];
        } completion:nil];
        [self reopenWithSQLiteSetup:nil];
        XCTAssertFalse(_db.didUnlink);
        XCTAssertEqualObjects([_gdb.record stringWithKey:@"marker"], @"after");
    }
}

// A corruption error surfaced mid-scan by sqlite3_step must trigger startup recovery
// instead of returning a truncated graph.
- (void)testCorruptionStepErrorDuringNodeLoadTriggersRecovery {
    [_gdb updateSynchronously:YES block:^(iTermGraphEncoder * _Nonnull encoder) {
        [encoder encodeString:@"saved" forKey:@"marker"];
        [encoder encodeChildWithKey:@"child"
                         identifier:@"c1"
                         generation:1
                              block:^BOOL(iTermGraphEncoder * _Nonnull sub) {
            [sub encodeString:@"leaf" forKey:@"v"];
            return YES;
        }];
    } completion:nil];
    XCTAssertNotNil(_gdb.record);

    NSError *injected = [NSError errorWithDomain:@"FMDatabase"
                                            code:SQLITE_CORRUPT
                                        userInfo:@{ NSLocalizedDescriptionKey: @"database disk image is malformed" }];
    [self reopenWithSQLiteSetup:nil configureDB:^(iTermGraphDBRecoveryTest_FailableDatabase *db) {
        db.rowsBeforeStepError = 1;
        db.nodeStepError = injected;
    }];

    XCTAssertTrue(_db.didUnlink, @"A corruption step error mid-load should trigger startup recovery");
    XCTAssertEqual(_gdb.epoch, 1);
    XCTAssertNil(_gdb.record);

    [_gdb updateSynchronously:YES block:^(iTermGraphEncoder * _Nonnull encoder) {
        [encoder encodeString:@"recovered" forKey:@"marker"];
    } completion:nil];
    [self reopenWithSQLiteSetup:nil];
    XCTAssertFalse(_db.didUnlink);
    XCTAssertEqualObjects([_gdb.record stringWithKey:@"marker"], @"recovered");
}

// Temporary or non-corruption errors from executeQuery: (SQLITE_BUSY, SQLITE_LOCKED,
// SQLITE_IOERR, SQLITE_NOMEM, SQLITE_INTERRUPT, SQLITE_ERROR) must not delete the
// database file: startup proceeds without restoring, ignores saves, and leaves the
// saved state intact for the next launch.
- (void)testTemporaryNodeQueryErrorsPreserveDatabase {
    [_gdb updateSynchronously:YES block:^(iTermGraphEncoder * _Nonnull encoder) {
        [encoder encodeString:@"saved" forKey:@"marker"];
    } completion:nil];
    XCTAssertNotNil(_gdb.record);

    NSArray<NSNumber *> *transientCodes = @[
        @(SQLITE_BUSY),
        @(SQLITE_LOCKED),
        @(SQLITE_IOERR),
        @(SQLITE_NOMEM),
        @(SQLITE_INTERRUPT),
        @(SQLITE_ERROR),
    ];
    for (NSNumber *code in transientCodes) {
        NSError *injected = [NSError errorWithDomain:@"FMDatabase"
                                                code:code.integerValue
                                            userInfo:@{ NSLocalizedDescriptionKey: @"temporary query error" }];
        [self reopenWithSQLiteSetup:nil configureDB:^(iTermGraphDBRecoveryTest_FailableDatabase *db) {
            db.nodeQueryError = injected;
        }];

        XCTAssertFalse(_db.didUnlink, @"Must not unlink database for SQLite code %@", code);
        XCTAssertEqual(_gdb.epoch, 0, @"Must not recover for SQLite code %@", code);
        XCTAssertNil(_gdb.record, @"Must start without restoring for SQLite code %@", code);
        XCTAssertNil(_gdb.db, @"Database handle should be closed and dropped after non-corruption load failure");

        // Subsequent saves and housekeeping must leave the on-disk database untouched.
        [_gdb updateSynchronously:YES block:^(iTermGraphEncoder * _Nonnull encoder) {
            [encoder encodeString:@"overwritten" forKey:@"marker"];
        } completion:nil];
        [_gdb doHousekeeping];
        [_gdb.thread dispatchSync:^(id state) {}];

        [self reopenWithSQLiteSetup:nil];
        XCTAssertFalse(_db.didUnlink);
        XCTAssertEqualObjects([_gdb.record stringWithKey:@"marker"], @"saved",
                              @"Original saved state must survive non-corruption query error %@", code);
    }
}

// Temporary or non-corruption errors mid-scan from nextWithError: must neither return
// a partial graph nor delete the saved database file.
- (void)testTemporaryStepErrorsDuringNodeLoadPreserveDatabase {
    [_gdb updateSynchronously:YES block:^(iTermGraphEncoder * _Nonnull encoder) {
        [encoder encodeString:@"saved" forKey:@"marker"];
        [encoder encodeChildWithKey:@"child"
                         identifier:@"c1"
                         generation:1
                              block:^BOOL(iTermGraphEncoder * _Nonnull sub) {
            [sub encodeString:@"leaf" forKey:@"v"];
            return YES;
        }];
    } completion:nil];
    XCTAssertNotNil(_gdb.record);

    NSArray<NSNumber *> *transientCodes = @[
        @(SQLITE_BUSY),
        @(SQLITE_LOCKED),
        @(SQLITE_IOERR),
        @(SQLITE_NOMEM),
        @(SQLITE_INTERRUPT),
        @(SQLITE_TOOBIG),
    ];
    for (NSNumber *code in transientCodes) {
        NSError *injected = [NSError errorWithDomain:@"FMDatabase"
                                                code:code.integerValue
                                            userInfo:@{ NSLocalizedDescriptionKey: @"temporary step error" }];
        [self reopenWithSQLiteSetup:nil configureDB:^(iTermGraphDBRecoveryTest_FailableDatabase *db) {
            db.rowsBeforeStepError = 1;
            db.nodeStepError = injected;
        }];

        XCTAssertFalse(_db.didUnlink, @"Must not unlink database for step SQLite code %@", code);
        XCTAssertEqual(_gdb.epoch, 0, @"Must not recover for step SQLite code %@", code);
        XCTAssertNil(_gdb.record, @"Must not publish a partial graph on step error %@", code);
        XCTAssertNil(_gdb.db);

        [_gdb updateSynchronously:YES block:^(iTermGraphEncoder * _Nonnull encoder) {
            [encoder encodeString:@"overwritten" forKey:@"marker"];
        } completion:nil];

        [self reopenWithSQLiteSetup:nil];
        XCTAssertFalse(_db.didUnlink);
        XCTAssertEqualObjects([_gdb.record stringWithKey:@"marker"], @"saved");
        iTermEncoderGraphRecord *child = [_gdb.record childRecordWithKey:@"child" identifier:@"c1"];
        XCTAssertEqualObjects([child stringWithKey:@"v"], @"leaf");
    }
}

// End-to-end real SQLite step error (SQLITE_TOOBIG on row 2 via zeroblob) must also
// report the error, refuse a truncated restore, and preserve the database file.
- (void)testRealSQLiteStepErrorPreservesDatabase {
    [_gdb updateSynchronously:YES block:^(iTermGraphEncoder * _Nonnull encoder) {
        [encoder encodeString:@"saved" forKey:@"marker"];
    } completion:nil];
    XCTAssertNotNil(_gdb.record);

    [self reopenWithSQLiteSetup:^(iTermSqliteDatabaseImpl *db) {
        XCTAssertTrue([db executeUpdate:
            @"CREATE TABLE Backing ("
            @"id INTEGER PRIMARY KEY, key TEXT, identifier TEXT, parent INTEGER, "
            @"data BLOB, generation INTEGER, large_data BLOB, fail_size INTEGER)"]);
        XCTAssertTrue([db executeUpdate:
            @"INSERT INTO Backing SELECT rowid, key, identifier, parent, data, generation, large_data, 0 FROM Node"]);
        XCTAssertTrue([db executeUpdate:
            @"INSERT INTO Backing VALUES "
            @"(999, 'child', 'c1', (SELECT id FROM Backing LIMIT 1), X'', 0, NULL, 10000000000)"]);
        XCTAssertTrue([db executeUpdate:@"DROP TABLE Node"]);
        XCTAssertTrue([db executeUpdate:
            @"CREATE VIEW Node AS SELECT key, identifier, parent, id AS rowid, "
            @"CASE WHEN fail_size > 0 THEN zeroblob(fail_size) ELSE data END AS data, "
            @"generation, large_data FROM Backing"]);
    }];

    XCTAssertFalse(_db.didUnlink, @"SQLITE_TOOBIG should leave the database file intact");
    XCTAssertEqual(_gdb.epoch, 0);
    XCTAssertNil(_gdb.record, @"Must not return a truncated graph after real SQLITE_TOOBIG");
    XCTAssertNil(_gdb.db);
}

// Existing structural graph corruption reported by iTermGraphTableTransformer
// (such as two root rows) must continue to trigger startup recovery.
- (void)testGraphTransformerCorruptionStillTriggersRecovery {
    [_gdb updateSynchronously:YES block:^(iTermGraphEncoder * _Nonnull encoder) {
        [encoder encodeString:@"saved" forKey:@"marker"];
    } completion:nil];
    XCTAssertNotNil(_gdb.record);

    [self reopenWithSQLiteSetup:^(iTermSqliteDatabaseImpl *db) {
        XCTAssertTrue([db executeUpdate:
            @"INSERT INTO Node (key, identifier, parent, data, generation, large_data) "
            @"VALUES ('', 'duplicate-root', 0, X'', 0, NULL)"]);
    }];

    XCTAssertTrue(_db.didUnlink, @"Graph transformer corruption should still trigger recovery");
    XCTAssertEqual(_gdb.epoch, 1);
    XCTAssertNil(_gdb.record);
}

@end

#pragma mark - Driver

// Asks for another save after its first one, as the SQLite saver does after recovery, and
// counts the saves it was asked for.
@interface iTermGraphDBRecoveryTest_RepeatRequestingSaver : NSObject<iTermRestorableStateSaver>
@property (nonatomic, weak) id<iTermRestorableStateSaving> delegate;
@property (nonatomic, readonly) NSInteger saveCount;
@property (nonatomic, copy) void (^didSave)(NSInteger count);
@end

@implementation iTermGraphDBRecoveryTest_RepeatRequestingSaver

- (BOOL)saveSynchronously:(BOOL)synchronously withCompletion:(void (^)(BOOL))completion {
    _saveCount += 1;
    const NSInteger count = _saveCount;
    // The protocol promises never to run the completion block synchronously.
    dispatch_async(dispatch_get_main_queue(), ^{
        completion(count == 1);
        if (self.didSave) {
            self.didSave(count);
        }
    });
    return YES;
}

@end

@interface iTermRestorableStateDriverSaveAgainTests : XCTestCase
@end

@implementation iTermRestorableStateDriverSaveAgainTests

- (void)testDriverSavesAgainWhenSaverAsksForIt {
    iTermRestorableStateDriver *driver = [[iTermRestorableStateDriver alloc] init];
    iTermGraphDBRecoveryTest_RepeatRequestingSaver *saver = [[iTermGraphDBRecoveryTest_RepeatRequestingSaver alloc] init];
    driver.saver = saver;
    XCTestExpectation *secondSave = [self expectationWithDescription:@"second save"];
    XCTestExpectation *thirdSave = [self expectationWithDescription:@"third save"];
    thirdSave.inverted = YES;
    saver.didSave = ^(NSInteger count) {
        if (count == 2) {
            [secondSave fulfill];
        } else if (count == 3) {
            [thirdSave fulfill];
        }
    };

    [driver save];

    [self waitForExpectations:@[ secondSave ] timeout:10];
    // Only the first save asked for another. Waiting can't make this fail spuriously: a slow
    // machine can only miss a third save, not invent one.
    [self waitForExpectations:@[ thirdSave ] timeout:0.5];
}

@end
