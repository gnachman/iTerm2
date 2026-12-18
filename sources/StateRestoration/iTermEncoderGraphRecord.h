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
@property (nonatomic, weak, nullable) iTermGraphDatabase *database;

// The database's epoch when this record was loaded from it. Lazy-load metadata carries it so the
// database can refuse a rowid from before a recovery renumbered the rows.
@property (nonatomic, readonly) NSInteger databaseEpoch;

// YES once a save has dropped this record's pod. Its data is on disk and nothing reads it again:
// saves skip unchanged records and encode changed ones afresh, and restoration is over before the
// first save. Reading the pod after that is a bug and returns an empty dictionary.
@property (nonatomic, readonly) BOOL isPodDropped;

// Releases the pod. Called by the database after the record's row has been written.
- (void)dropPod;

+ (instancetype)withPODs:(NSDictionary<NSString *, id> * _Nullable)pod
                  graphs:(NSArray<iTermEncoderGraphRecord *> * _Nullable)graphRecords
              generation:(NSInteger)generation
                     key:(NSString *)key
              identifier:(NSString *)identifier
                   rowid:(NSNumber *_Nullable)rowid;

// Factory method with support for lazy loading of large data. The pod is typed id, although it
// is normally a dictionary, so that a Swift caller can pass the object an unarchiver returned
// as it is. Swift would otherwise convert it to a Swift dictionary, which changes the order of
// its keys.
+ (instancetype)withPODs:(id _Nullable)pod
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

- (NSMutableDictionary<iTermTuple<NSString *, NSString *> *, iTermEncoderGraphRecord *> *)index;

@end

@interface NSObject (iTermEncoderGraphRecord)
+ (nullable instancetype)fromGraphRecord:(iTermEncoderGraphRecord *)record withKey:(NSString *)key;
@end

NS_ASSUME_NONNULL_END
