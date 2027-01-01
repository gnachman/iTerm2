//
//  OrderedDictionaryNullabilityTests.m
//  ModernTests
//
//  +[iTermOrderedDictionary byMapping:block:] and
//  +byMappingEnumerator:block: are called by the graph delta encoder with a
//  record's children, nil for a record without any, under a nonnull claim
//  (unit N11 of docs/swift-migration/nullability-triage.md). The loop over a
//  nil enumerator runs zero times. No Swift code calls these methods, so the
//  claims are pinned here in Objective-C. Before they were made nullable,
//  these calls were -Wnonnull warnings and nullability sanitizer reports.
//

#import <XCTest/XCTest.h>

#import "DebugLogging.h"

NS_ASSUME_NONNULL_BEGIN

// The Swift class iTermOrderedDictionary
// (sources/DataStructuresAlgorithms/iTermOrderedDictionary.swift). ModernTests
// cannot import iTerm2SharedARC-Swift.h, so declare what these tests call.
@interface iTermOrderedDictionary : NSObject
+ (instancetype)byMapping:(nullable NSArray *)array
                    block:(nullable NSObject * _Nullable (^)(NSUInteger index, id object))block;
+ (instancetype)byMappingEnumerator:(nullable NSEnumerator *)enumerator
                              block:(nullable NSObject * _Nullable (^)(NSUInteger index, id object))block;
- (NSArray *)keys;
- (NSArray *)values;
@end

NS_ASSUME_NONNULL_END

@interface OrderedDictionaryNullabilityTests : XCTestCase
@end

@implementation OrderedDictionaryNullabilityTests

- (void)testMappingNilIsEmpty {
    iTermSwiftErasedGeneric(iTermOrderedDictionary, NSString *, NSString *) *dictionary =
        [iTermOrderedDictionary byMapping:nil block:^NSString *(NSUInteger index, NSString *object) {
            return object;
        }];
    XCTAssertEqual(dictionary.keys.count, 0);
    XCTAssertEqual(dictionary.values.count, 0);
}

- (void)testMappingNilEnumeratorIsEmpty {
    iTermSwiftErasedGeneric(iTermOrderedDictionary, NSString *, NSString *) *dictionary =
        [iTermOrderedDictionary byMappingEnumerator:nil block:^NSString *(NSUInteger index, NSString *object) {
            return object;
        }];
    XCTAssertEqual(dictionary.keys.count, 0);
}

@end
