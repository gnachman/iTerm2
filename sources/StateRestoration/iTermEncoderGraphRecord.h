//
//  iTermEncoderGraphRecord.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/28/20.
//

#import <Foundation/Foundation.h>
#import "iTermTuple.h"

NS_ASSUME_NONNULL_BEGIN

// Suffix appended to a child record's key in implicitDictionaryValue to inject
// the record's generation into the resulting dictionary. Consumers can use
// [key stringByAppendingString:iTermEncoderGraphRecordGenerationKeySuffix]
// to look up the generation for a child that was converted to a property list.
extern NSString *const iTermEncoderGraphRecordGenerationKeySuffix;

@class iTermChangeTrackingDictionary;
@class iTermGraphDatabase;

@interface iTermEncoderGraphRecord: NSObject
@property (nonatomic, readonly) NSDictionary<NSString *, id> *pod;
@property (nonatomic, readonly) NSArray<iTermEncoderGraphRecord *> *graphRecords;
@property (nonatomic, readonly) NSInteger generation;
@property (nonatomic, readonly) NSString *identifier;
@property (nonatomic, readonly) NSString *key;
@property (nonatomic, readonly, weak) iTermEncoderGraphRecord *parent;
@property (nullable, nonatomic, readonly) id propertyListValue;
@property (nullable, nonatomic, strong) NSNumber *rowid;
@property (nonatomic, readonly) NSData *data;  // encoded pod
@property (nonatomic, readonly) NSString *compactDescription;

// YES if this was encoded with iTermGenerationAlwaysEncode: it is re-encoded on every save, and
// its generation stays the same across saves rather than signaling a change. Not persisted, so
// records loaded from the database have NO.
@property (nonatomic) BOOL alwaysEncoded;

// SHA-256 of the data last written to this record's row, or nil if unknown. Set by the database
// for always-encoded records so a later save can skip the row when its data is unchanged. The
// in-memory pod can't be compared instead because it may hold values the caller still mutates.
@property (nullable, nonatomic, copy) NSData *writtenDigest;

// For lazy loading of large blobs
@property (nonatomic) BOOL hasLargeData;
// NO while the pod is in the database but not in memory. Reading `pod` loads it.
@property (nonatomic, readonly) BOOL isPodLoaded;
@property (nonatomic, weak, nullable) iTermGraphDatabase *database;

+ (instancetype)withPODs:(NSDictionary<NSString *, id> * _Nullable)pod
                  graphs:(NSArray<iTermEncoderGraphRecord *> * _Nullable)graphRecords
              generation:(NSInteger)generation
                     key:(NSString *)key
              identifier:(NSString *)identifier
                   rowid:(NSNumber *_Nullable)rowid;

// Factory method with support for lazy loading of large data
+ (instancetype)withPODs:(NSDictionary<NSString *, id> * _Nullable)pod
                  graphs:(NSArray<iTermEncoderGraphRecord *> * _Nullable)graphRecords
              generation:(NSInteger)generation
                     key:(NSString *)key
              identifier:(NSString *)identifier
                   rowid:(NSNumber *_Nullable)rowid
            hasLargeData:(BOOL)hasLargeData
                database:(iTermGraphDatabase *_Nullable)database;

- (NSComparisonResult)compareGraphRecord:(iTermEncoderGraphRecord *)other;

// You probably want to use arrayWithKey or dictionaryWithKey. This is very low level.
- (iTermEncoderGraphRecord * _Nullable)childRecordWithKey:(NSString *)key
                                               identifier:(NSString *)identifier;
- (void)ensureIndexOfGraphRecords;

- (void)enumerateArrayWithKey:(NSString *)key
                        block:(void (^NS_NOESCAPE)(NSString *identifier,
                                                   NSInteger index,
                                                   id obj,  // could be POD or plist
                                                   BOOL *stop))block;
- (NSArray<iTermEncoderGraphRecord *> * _Nullable)recordArrayWithKey:(NSString *)key;
// Note: this doesn't work for arrays encoded as property lists.
- (NSArray *)arrayWithKey:(NSString *)key;
- (NSInteger)integerWithKey:(NSString *)key error:(out NSError **)error;
- (NSString *)stringWithKey:(NSString *)key;
- (nullable id)objectWithKey:(NSString *)key class:(Class)theClass;
- (void)eraseRowIDs;

// Returns a freshly-allocated tree with the same shape and POD content as the
// receiver, but with `rowid=nil` on every node and no shared instances with
// any existing tree. Children that share a `(key, identifier)` tuple at the
// same level are deduplicated (first occurrence wins, matching the behavior
// of `iTermOrderedDictionary byMapping:`). Used by `iTermGraphDatabase`'s
// recovery path so that the recovery encoder owns its tree exclusively and
// `reallySave`'s INSERT pass visits every record exactly once.
// `podLoader` reads the pod of a record whose pod isn't in memory: recovery runs on the database thread, where `pod` can't.
// The copy of each record that has large data is put in `copies` under that record's rowid.
- (iTermEncoderGraphRecord *)deepCopyForRecoveryWithPODLoader:(NSDictionary<NSString *, id> *(^ NS_NOESCAPE)(iTermEncoderGraphRecord *record))podLoader
                                              largeDataCopies:(NSMutableDictionary<NSNumber *, iTermEncoderGraphRecord *> *)copies;
// Called on the database thread after a save. Ties each record that has a row, here and below, to `database`, and releases the pods the row reader can decode. `pod` reloads them.
- (void)evictPersistedPODsWithDatabase:(iTermGraphDatabase *)database;
// Called on the database thread once the database no longer holds this record's row. A released pod then reads as @{}.
- (void)detachFromDatabase;
- (void)detachTreeFromDatabase;  // Also detaches descendants.

- (NSMutableDictionary<iTermTuple<NSString *, NSString *> *, iTermEncoderGraphRecord *> *)index;

@end

@interface NSObject (iTermEncoderGraphRecord)
+ (nullable instancetype)fromGraphRecord:(iTermEncoderGraphRecord *)record withKey:(NSString *)key;
@end

NS_ASSUME_NONNULL_END
