//
//  iTermChangeTrackingDictionaryTests.m
//  ModernTests
//
//  Tests of iTermChangeTrackingDictionary, a mutable dictionary that gives
//  every key a fresh generation number each time the key is stored or
//  removed, so that state restoration can tell which entries changed since
//  they were last saved.
//
//  These tests are written in Objective-C because the dictionary's main user,
//  iTermURLStore, is Objective-C: they see the exact selectors, the
//  NSDictionary results, and pointer identity of keys and values as that
//  caller does.
//

#import <XCTest/XCTest.h>

#import "iTermEncoderGraphRecord.h"
#import "iTermGeneration.h"
#import "iTermGraphEncoder.h"
#import "iTermTuple.h"
#import "NSObject+iTerm.h"

NS_ASSUME_NONNULL_BEGIN

// A Swift class (sources/DataStructuresAlgorithms/iTermChangeTrackingDictionary.swift).
// ModernTests cannot import iTerm2SharedARC-Swift.h, so declare what these tests call.
@interface iTermChangeTrackingDictionary : NSObject
@property (nonatomic, readonly) NSUInteger count;
@property (nonatomic, readonly) NSDictionary *dictionary;
@property (nonatomic, readonly) NSArray *allKeys;
- (nullable id)objectForKey:(id)aKey;
- (void)setObject:(nullable id)anObject forKey:(id<NSCopying>)aKey;
- (nullable id)objectForKeyedSubscript:(id)key;
- (void)setObject:(nullable id)obj forKeyedSubscript:(id)key;
- (void)removeObjectForKey:(id)key;
- (void)enumerateKeysAndObjectsUsingBlock:(void (NS_NOESCAPE ^)(id key, id obj))block;
- (NSInteger)generationForKey:(id)key;
- (BOOL)encodeGraphWithEncoder:(iTermGraphEncoder *)encoder;
- (void)loadFromRecord:(nullable iTermEncoderGraphRecord *)record
              keyClass:(Class)keyClass
            valueClass:(Class)valueClass;
@end

NS_ASSUME_NONNULL_END

@interface iTermChangeTrackingDictionaryTests : XCTestCase
@end

@implementation iTermChangeTrackingDictionaryTests

#pragma mark - Helpers

// Encodes the dictionary with a new encoder and returns the encoder's whole record.
- (iTermEncoderGraphRecord *)encodedRecordOf:(iTermChangeTrackingDictionary *)dict {
    iTermGraphEncoder *encoder = [[iTermGraphEncoder alloc] initWithKey:@""
                                                             identifier:@""
                                                             generation:1];
    XCTAssertTrue([dict encodeGraphWithEncoder:encoder]);
    return encoder.record;
}

// The record the dictionary writes under its own key when it is encoded.
- (iTermEncoderGraphRecord *)encodedRootOf:(iTermChangeTrackingDictionary *)dict {
    return [[self encodedRecordOf:dict] childRecordWithKey:@"changeTrackingDictionary"
                                                identifier:@""];
}

// One saved entry, as the dictionary writes it: a child record whose identifier is the
// JSON-encoded key and whose value is stored under the empty key. A nil value writes none.
- (iTermEncoderGraphRecord *)entryWithKey:(NSString *)key
                               identifier:(NSString *)identifier
                                    value:(id)value
                               generation:(NSInteger)generation {
    return [iTermEncoderGraphRecord withPODs:value ? @{ @"": value } : @{}
                                      graphs:@[]
                                  generation:generation
                                         key:key
                                  identifier:identifier
                                       rowid:nil];
}

// A record holding saved entries under the dictionary's key, as loadFromRecord: expects.
- (iTermEncoderGraphRecord *)savedRecordWithEntries:(NSArray<iTermEncoderGraphRecord *> *)entries
                                         generation:(NSInteger)generation {
    iTermEncoderGraphRecord *root = [iTermEncoderGraphRecord withPODs:@{}
                                                               graphs:entries
                                                           generation:generation
                                                                  key:@"changeTrackingDictionary"
                                                           identifier:@""
                                                                rowid:nil];
    return [iTermEncoderGraphRecord withPODs:@{}
                                      graphs:@[ root ]
                                  generation:1
                                         key:@""
                                  identifier:@""
                                       rowid:nil];
}

// Enough keys that a dictionary holding them has to grow more than once.
- (NSArray<NSString *> *)manyKeys {
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (int i = 0; i < 40; i++) {
        [keys addObject:[NSString stringWithFormat:@"key-%d", i]];
    }
    return keys;
}

#pragma mark - Storing and reading

- (void)testNewDictionaryIsEmpty {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    XCTAssertEqual(dict.count, 0u);
    XCTAssertEqualObjects(dict.allKeys, @[]);
    XCTAssertEqualObjects(dict.dictionary, @{});
    XCTAssertNil([dict objectForKey:@"missing"]);
    XCTAssertEqual([dict generationForKey:@"missing"], 0);
}

- (void)testCountCountsStoredKeys {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    [dict setObject:@1 forKey:@"a"];
    [dict setObject:@2 forKey:@"b"];
    [dict setObject:@3 forKey:@"c"];
    XCTAssertEqual(dict.count, 3u);
    [dict setObject:@4 forKey:@"c"];
    XCTAssertEqual(dict.count, 3u);
    [dict removeObjectForKey:@"a"];
    XCTAssertEqual(dict.count, 2u);
}

- (void)testObjectForKeyReturnsTheStoredObjectItself {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    NSMutableString *value = [NSMutableString stringWithString:@"value"];
    [dict setObject:value forKey:@"k"];
    XCTAssertTrue([dict objectForKey:@"k"] == value);
    XCTAssertTrue(dict[@"k"] == value);
    XCTAssertNil([dict objectForKey:@"other"]);
}

- (void)testSubscriptReadsAndWrites {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    dict[@"a"] = @1;
    XCTAssertEqualObjects(dict[@"a"], @1);
    XCTAssertEqualObjects([dict objectForKey:@"a"], @1);
    XCTAssertNil(dict[@"b"]);

    const NSInteger stored = [dict generationForKey:@"a"];
    XCTAssertGreaterThan(stored, 0);
    dict[@"a"] = nil;
    XCTAssertNil([dict objectForKey:@"a"]);
    XCTAssertEqual(dict.count, 0u);
    XCTAssertGreaterThan([dict generationForKey:@"a"], stored);
}

- (void)testKeysAreCopiedWhenStored {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    NSMutableString *key = [NSMutableString stringWithString:@"abc"];
    [dict setObject:@1 forKey:key];
    const NSInteger generation = [dict generationForKey:@"abc"];
    [key appendString:@"d"];

    XCTAssertEqualObjects([dict objectForKey:@"abc"], @1);
    XCTAssertNil([dict objectForKey:@"abcd"]);
    XCTAssertEqual([dict generationForKey:@"abc"], generation);
    XCTAssertEqual([dict generationForKey:@"abcd"], 0);
    XCTAssertEqualObjects(dict.allKeys, @[ @"abc" ]);
    XCTAssertFalse(dict.allKeys.firstObject == key);
}

- (void)testKeysCompareWithIsEqual {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    // The same text, precomposed and decomposed. NSString compares UTF-16 code units, so these
    // are two keys.
    NSString *precomposed = @"café";
    NSString *decomposed = @"café";
    [dict setObject:@1 forKey:precomposed];
    [dict setObject:@2 forKey:decomposed];
    XCTAssertEqual(dict.count, 2u);
    XCTAssertEqualObjects([dict objectForKey:precomposed], @1);
    XCTAssertEqualObjects([dict objectForKey:decomposed], @2);

    // Numbers that are equal by -isEqual: are one key, whatever their type.
    iTermChangeTrackingDictionary *numbers = [[iTermChangeTrackingDictionary alloc] init];
    [numbers setObject:@"int" forKey:@1];
    [numbers setObject:@"double" forKey:@1.0];
    XCTAssertEqual(numbers.count, 1u);
    XCTAssertEqualObjects([numbers objectForKey:@1], @"double");

    // Tuples, as iTermURLStore uses, are found by an equal tuple that is another object.
    iTermChangeTrackingDictionary *tuples = [[iTermChangeTrackingDictionary alloc] init];
    [tuples setObject:@7 forKey:[iTermTuple tupleWithObject:@"https://example.com/" andObject:@"id=1"]];
    XCTAssertEqualObjects([tuples objectForKey:[iTermTuple tupleWithObject:@"https://example.com/"
                                                                 andObject:@"id=1"]], @7);
    XCTAssertNil([tuples objectForKey:[iTermTuple tupleWithObject:@"https://example.com/"
                                                        andObject:@"id=2"]]);
}

- (void)testDictionaryIsAnImmutableSnapshot {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    [dict setObject:@1 forKey:@"a"];
    NSDictionary *snapshot = dict.dictionary;
    XCTAssertFalse([snapshot isKindOfClass:[NSMutableDictionary class]]);

    [dict setObject:@2 forKey:@"b"];
    [dict removeObjectForKey:@"a"];
    XCTAssertEqualObjects(snapshot, @{ @"a": @1 });
    XCTAssertEqualObjects(dict.dictionary, @{ @"b": @2 });
}

#pragma mark - Keys

// The order of the keys is not specified, so this compares them as sets: every stored key is
// reported exactly once, by allKeys, by the snapshot and by enumeration, with its own value.
- (void)testKeysAreEachReportedOnceWithTheirValues {
    NSArray<NSString *> *keys = [self manyKeys];
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    NSMutableDictionary *reference = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < keys.count; i++) {
        [dict setObject:@(i) forKey:keys[i]];
        reference[keys[i]] = @(i);
    }
    NSSet<NSString *> *expectedKeys = [NSSet setWithArray:keys];

    XCTAssertEqual(dict.allKeys.count, keys.count);
    XCTAssertEqualObjects([NSSet setWithArray:dict.allKeys], expectedKeys);
    XCTAssertEqual(dict.dictionary.allKeys.count, keys.count);
    XCTAssertEqualObjects(dict.dictionary, reference);

    NSMutableArray *enumeratedKeys = [NSMutableArray array];
    NSMutableArray *enumeratedValues = [NSMutableArray array];
    [dict enumerateKeysAndObjectsUsingBlock:^(id key, id obj) {
        [enumeratedKeys addObject:key];
        [enumeratedValues addObject:obj];
    }];
    XCTAssertEqual(enumeratedKeys.count, keys.count);
    XCTAssertEqualObjects([NSSet setWithArray:enumeratedKeys], expectedKeys);
    XCTAssertEqualObjects(enumeratedValues, [reference objectsForKeys:enumeratedKeys
                                                       notFoundMarker:[NSNull null]]);
}

#pragma mark - Generations

- (void)testSettingGivesTheKeyAFreshGeneration {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    const NSInteger before = iTermGenerationNext();
    [dict setObject:@1 forKey:@"a"];
    const NSInteger first = [dict generationForKey:@"a"];
    XCTAssertGreaterThan(first, before);

    [dict setObject:@2 forKey:@"b"];
    const NSInteger other = [dict generationForKey:@"b"];
    XCTAssertGreaterThan(other, first);

    // Storing an equal value again is still a change.
    [dict setObject:@1 forKey:@"a"];
    const NSInteger second = [dict generationForKey:@"a"];
    XCTAssertGreaterThan(second, other);
    XCTAssertEqual([dict generationForKey:@"b"], other);
}

- (void)testRemovalCountsAsAChange {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    [dict setObject:@1 forKey:@"a"];
    const NSInteger stored = [dict generationForKey:@"a"];

    [dict removeObjectForKey:@"a"];
    XCTAssertNil([dict objectForKey:@"a"]);
    XCTAssertEqual(dict.count, 0u);
    const NSInteger removed = [dict generationForKey:@"a"];
    XCTAssertGreaterThan(removed, stored);
    XCTAssertEqual([self encodedRootOf:dict].generation, removed);

    // Removing a key that was never stored also gives it a generation.
    [dict removeObjectForKey:@"never"];
    XCTAssertGreaterThan([dict generationForKey:@"never"], removed);

    // So does storing nil.
    [dict setObject:@1 forKey:@"c"];
    const NSInteger storedC = [dict generationForKey:@"c"];
    [dict setObject:nil forKey:@"c"];
    XCTAssertNil([dict objectForKey:@"c"]);
    XCTAssertGreaterThan([dict generationForKey:@"c"], storedC);
}

- (void)testReadsAreNotChanges {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    [dict setObject:@1 forKey:@"a"];
    const NSInteger generation = [dict generationForKey:@"a"];
    const NSInteger encoded = [self encodedRootOf:dict].generation;
    XCTAssertEqual(encoded, generation);

    (void)[dict objectForKey:@"a"];
    (void)[dict objectForKey:@"missing"];
    (void)dict[@"a"];
    (void)dict.count;
    (void)dict.allKeys;
    (void)dict.dictionary;
    [dict enumerateKeysAndObjectsUsingBlock:^(id key, id obj) {}];
    (void)[dict generationForKey:@"missing"];

    XCTAssertEqual([dict generationForKey:@"a"], generation);
    XCTAssertEqual([dict generationForKey:@"missing"], 0);
    XCTAssertEqual([self encodedRootOf:dict].generation, encoded);
}

- (void)testEncodedGenerationIsTheLatestChange {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    XCTAssertEqual([self encodedRootOf:dict].generation, 0);

    [dict setObject:@1 forKey:@"a"];
    XCTAssertEqual([self encodedRootOf:dict].generation, [dict generationForKey:@"a"]);
    [dict setObject:@2 forKey:@"b"];
    XCTAssertEqual([self encodedRootOf:dict].generation, [dict generationForKey:@"b"]);
    [dict removeObjectForKey:@"a"];
    XCTAssertEqual([self encodedRootOf:dict].generation, [dict generationForKey:@"a"]);
}

#pragma mark - Encoding

- (void)testEncodingWritesOneChildPerEntryInKeyOrder {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    NSArray<NSString *> *keys = [self manyKeys];
    for (NSUInteger i = 0; i < keys.count; i++) {
        [dict setObject:(i % 2) ? @(i) : [NSString stringWithFormat:@"value %@", @(i)]
                 forKey:keys[i]];
    }
    [dict removeObjectForKey:keys[0]];

    iTermEncoderGraphRecord *root = [self encodedRootOf:dict];
    XCTAssertNotNil(root);
    XCTAssertEqualObjects(root.identifier, @"");
    XCTAssertEqual(root.graphRecords.count, keys.count - 1);

    NSMutableArray<NSString *> *expectedIdentifiers = [NSMutableArray array];
    for (NSString *key in dict.allKeys) {
        [expectedIdentifiers addObject:[key jsonEncoded]];
    }
    NSMutableArray<NSString *> *identifiers = [NSMutableArray array];
    for (iTermEncoderGraphRecord *child in root.graphRecords) {
        [identifiers addObject:child.identifier];
    }
    XCTAssertEqualObjects(identifiers, expectedIdentifiers);

    for (iTermEncoderGraphRecord *child in root.graphRecords) {
        NSString *key = [NSString fromJsonEncodedString:child.identifier];
        XCTAssertEqualObjects(child.key, @"");
        XCTAssertEqual(child.generation, [dict generationForKey:key]);
        XCTAssertEqualObjects(child.pod[@""], [dict objectForKey:key]);
    }
}

#pragma mark - Loading

- (void)testLoadingANilRecordLoadsNothing {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    [dict setObject:@1 forKey:@"a"];
    const NSInteger generation = [dict generationForKey:@"a"];

    [dict loadFromRecord:nil keyClass:[NSString class] valueClass:[NSNumber class]];
    // A record saved without this dictionary also loads nothing.
    iTermEncoderGraphRecord *unrelated = [iTermEncoderGraphRecord withPODs:@{}
                                                                    graphs:@[]
                                                                generation:1
                                                                       key:@""
                                                                identifier:@""
                                                                     rowid:nil];
    [dict loadFromRecord:unrelated keyClass:[NSString class] valueClass:[NSNumber class]];

    XCTAssertEqualObjects(dict.dictionary, @{ @"a": @1 });
    XCTAssertEqual([dict generationForKey:@"a"], generation);
    XCTAssertEqual([self encodedRootOf:dict].generation, generation);
}

- (void)testLoadingKeepsSavedGenerations {
    const NSInteger savedA = iTermGenerationNext() + 1000;
    const NSInteger savedB = savedA + 1000;
    iTermEncoderGraphRecord *record =
        [self savedRecordWithEntries:@[ [self entryWithKey:@"" identifier:[@"a" jsonEncoded] value:@1 generation:savedA],
                                        [self entryWithKey:@"" identifier:[@"b" jsonEncoded] value:@2 generation:savedB] ]
                          generation:savedB];

    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    [dict loadFromRecord:record keyClass:[NSString class] valueClass:[NSNumber class]];

    XCTAssertEqualObjects(dict.dictionary, (@{ @"a": @1, @"b": @2 }));
    XCTAssertEqual([dict generationForKey:@"a"], savedA);
    XCTAssertEqual([dict generationForKey:@"b"], savedB);
    XCTAssertEqual([self encodedRootOf:dict].generation, savedB);
}

- (void)testLoadingRaisesTheGenerationFloor {
    const NSInteger saved = iTermGenerationNext() + 1000000;
    iTermEncoderGraphRecord *record =
        [self savedRecordWithEntries:@[ [self entryWithKey:@"" identifier:[@"a" jsonEncoded] value:@1 generation:saved] ]
                          generation:1];

    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    [dict loadFromRecord:record keyClass:[NSString class] valueClass:[NSNumber class]];

    XCTAssertGreaterThan(iTermGenerationNext(), saved);
}

- (void)testLoadingIgnoresChildrenWithOtherKeys {
    const NSInteger saved = iTermGenerationNext() + 1000;
    iTermEncoderGraphRecord *record =
        [self savedRecordWithEntries:@[ [self entryWithKey:@"" identifier:[@"a" jsonEncoded] value:@1 generation:saved],
                                        [self entryWithKey:@"other" identifier:[@"b" jsonEncoded] value:@2 generation:saved] ]
                          generation:saved];

    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    [dict loadFromRecord:record keyClass:[NSString class] valueClass:[NSNumber class]];

    XCTAssertEqualObjects(dict.dictionary, @{ @"a": @1 });
    XCTAssertEqual([dict generationForKey:@"b"], 0);
}

- (void)testLoadingSkipsEntriesThatDoNotDecode {
    const NSInteger saved = iTermGenerationNext() + 1000;
    iTermEncoderGraphRecord *record =
        [self savedRecordWithEntries:@[ [self entryWithKey:@"" identifier:[@1 jsonEncoded] value:@10 generation:saved],
                                        // The key is a string, not the number the key class asks for.
                                        [self entryWithKey:@"" identifier:[@"two" jsonEncoded] value:@20 generation:saved],
                                        // The value is a string, not a number.
                                        [self entryWithKey:@"" identifier:[@3 jsonEncoded] value:@"thirty" generation:saved],
                                        // There is no value.
                                        [self entryWithKey:@"" identifier:[@4 jsonEncoded] value:nil generation:saved] ]
                          generation:saved];

    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    [dict loadFromRecord:record keyClass:[NSNumber class] valueClass:[NSNumber class]];

    XCTAssertEqualObjects(dict.dictionary, @{ @1: @10 });
    XCTAssertEqual([dict generationForKey:@1], saved);
    XCTAssertEqual([dict generationForKey:@3], 0);
    XCTAssertEqual([dict generationForKey:@4], 0);
}

- (void)testLoadingMergesIntoExistingContents {
    iTermChangeTrackingDictionary *dict = [[iTermChangeTrackingDictionary alloc] init];
    [dict setObject:@1 forKey:@"a"];
    [dict setObject:@2 forKey:@"b"];
    const NSInteger generationA = [dict generationForKey:@"a"];

    const NSInteger saved = iTermGenerationNext() + 1000;
    iTermEncoderGraphRecord *record =
        [self savedRecordWithEntries:@[ [self entryWithKey:@"" identifier:[@"b" jsonEncoded] value:@20 generation:saved],
                                        [self entryWithKey:@"" identifier:[@"c" jsonEncoded] value:@30 generation:saved + 1] ]
                          generation:saved + 1];
    [dict loadFromRecord:record keyClass:[NSString class] valueClass:[NSNumber class]];

    XCTAssertEqualObjects(dict.dictionary, (@{ @"a": @1, @"b": @20, @"c": @30 }));
    XCTAssertEqual([dict generationForKey:@"a"], generationA);
    XCTAssertEqual([dict generationForKey:@"b"], saved);
    XCTAssertEqual([dict generationForKey:@"c"], saved + 1);
}

- (void)testRoundTripWithTupleAndNumberKeys {
    // The two shapes iTermURLStore stores: (URL, parameters) tuples to codes, and codes to counts.
    iTermChangeTrackingDictionary *codes = [[iTermChangeTrackingDictionary alloc] init];
    iTermTuple *first = [iTermTuple tupleWithObject:@"https://example.com/café" andObject:@"id=1"];
    iTermTuple *second = [iTermTuple tupleWithObject:@"https://example.com/" andObject:@""];
    [codes setObject:@1 forKey:first];
    [codes setObject:@2 forKey:second];

    iTermChangeTrackingDictionary *counts = [[iTermChangeTrackingDictionary alloc] init];
    [counts setObject:@3 forKey:@1];
    [counts setObject:@4 forKey:@2];

    iTermChangeTrackingDictionary *loadedCodes = [[iTermChangeTrackingDictionary alloc] init];
    [loadedCodes loadFromRecord:[self encodedRecordOf:codes]
                       keyClass:[iTermTuple class]
                     valueClass:[NSNumber class]];
    iTermChangeTrackingDictionary *loadedCounts = [[iTermChangeTrackingDictionary alloc] init];
    [loadedCounts loadFromRecord:[self encodedRecordOf:counts]
                        keyClass:[NSNumber class]
                      valueClass:[NSNumber class]];

    XCTAssertEqualObjects(loadedCodes.dictionary, codes.dictionary);
    XCTAssertEqual([loadedCodes generationForKey:first], [codes generationForKey:first]);
    XCTAssertEqual([loadedCodes generationForKey:second], [codes generationForKey:second]);
    XCTAssertEqualObjects(loadedCounts.dictionary, counts.dictionary);
    XCTAssertEqual([loadedCounts generationForKey:@1], [counts generationForKey:@1]);
    XCTAssertEqual([loadedCounts generationForKey:@2], [counts generationForKey:@2]);
}

@end
