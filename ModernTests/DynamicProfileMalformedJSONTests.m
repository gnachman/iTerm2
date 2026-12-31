//
//  DynamicProfileMalformedJSONTests.m
//  ModernTests
//
//  Dynamic Profiles files are written by hand or by scripts, so their values can be any JSON type.
//  -[iTermDynamicProfileManager profilesInFile:fileType:] trusted the types and crashed on:
//  "Profiles" not being an array, an entry not being a dictionary, a "Keyboard Map" that is an
//  array (the deprecated key mapping check subscripted it), and JSON null values (a null parent
//  name reached bookmarkWithName:, and any null made the NSUserDefaults write throw "Attempt to
//  insert non-property list object"). Bad values must be reported and skipped, not crash.
//

#import <XCTest/XCTest.h>

#import "ITAddressBookMgr.h"
#import "iTermDynamicProfileManager.h"
#import "iTermWarning.h"

@interface DynamicProfileMalformedJSONWarningHandler : NSObject<iTermWarningHandler>
// The text of each alert that would have been shown, in order.
@property (nonatomic, strong) NSMutableArray<NSString *> *messages;
@end

@implementation DynamicProfileMalformedJSONWarningHandler
- (instancetype)init {
    self = [super init];
    if (self) {
        _messages = [NSMutableArray array];
    }
    return self;
}

- (NSModalResponse)warningWouldShowAlert:(NSAlert *)alert identifier:(NSString *)identifier {
    [self.messages addObject:alert.informativeText ?: @""];
    return NSAlertFirstButtonReturn;
}
@end

@interface DynamicProfileMalformedJSONTests : XCTestCase
@end

@implementation DynamicProfileMalformedJSONTests {
    NSString *_path;
    id<iTermWarningHandler> _savedHandler;
    DynamicProfileMalformedJSONWarningHandler *_handler;
}

- (void)setUp {
    [super setUp];
    _path = [NSTemporaryDirectory() stringByAppendingPathComponent:
             [NSString stringWithFormat:@"DynamicProfileMalformedJSONTests-%@.json", [[NSUUID UUID] UUIDString]]];
    // Errors are reported with a modal warning; answer it instead of blocking the test.
    _savedHandler = [iTermWarning warningHandler];
    _handler = [[DynamicProfileMalformedJSONWarningHandler alloc] init];
    [iTermWarning setWarningHandler:_handler];
    [iTermWarning unsilenceIdentifier:@"NoSyncDynamicProfilesWarning"];
    // Let any error alert already queued by someone else go by, so that only this test's
    // errors are seen.
    [self drainMainQueue];
    [_handler.messages removeAllObjects];
}

// Errors are shown from a block dispatched to the main queue. Main queue blocks run in order, so
// once this one has run, they have too.
- (void)drainMainQueue {
    XCTestExpectation *drained = [self expectationWithDescription:@"main queue drained"];
    dispatch_async(dispatch_get_main_queue(), ^{
        [drained fulfill];
    });
    [self waitForExpectations:@[ drained ] timeout:10];
}

- (void)tearDown {
    [[NSFileManager defaultManager] removeItemAtPath:_path error:nil];
    // Let errors still queued for display run while the handler is installed.
    [self drainMainQueue];
    [iTermWarning setWarningHandler:_savedHandler];
    [super tearDown];
}

- (NSArray<Profile *> *)profilesFromJSON:(NSString *)json {
    [json writeToFile:_path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    __block NSArray<Profile *> *result = nil;
    XCTAssertNoThrow(result = [[iTermDynamicProfileManager sharedInstance] profilesInFile:_path fileType:nil]);
    return result;
}

static BOOL ContainsNull(id object) {
    if ([object isKindOfClass:[NSNull class]]) {
        return YES;
    }
    if ([object isKindOfClass:[NSDictionary class]]) {
        for (id value in [object allValues]) {
            if (ContainsNull(value)) {
                return YES;
            }
        }
    }
    if ([object isKindOfClass:[NSArray class]]) {
        for (id value in object) {
            if (ContainsNull(value)) {
                return YES;
            }
        }
    }
    return NO;
}

- (void)testProfilesThatIsNotAnArray {
    NSArray *profiles = [self profilesFromJSON:@"{\"Profiles\": \"oops\"}"];
    XCTAssertEqual(profiles.count, 0);
}

- (void)testEntryThatIsNotADictionaryIsSkipped {
    NSArray *profiles = [self profilesFromJSON:
        @"{\"Profiles\": [\"oops\", {\"Guid\": \"dp-malformed-1\", \"Name\": \"Good\"}]}"];
    XCTAssertEqualObjects([profiles valueForKey:KEY_GUID], @[ @"dp-malformed-1" ]);
}

- (void)testKeyboardMapThatIsNotADictionaryIsDropped {
    NSArray<Profile *> *profiles = [self profilesFromJSON:
        @"{\"Profiles\": [{\"Guid\": \"dp-malformed-2\", \"Name\": \"Keys\", \"Keyboard Map\": []}]}"];
    XCTAssertEqual(profiles.count, 1);
    id map = profiles.firstObject[KEY_KEYBOARD_MAP];
    XCTAssertTrue(map == nil || [map isKindOfClass:[NSDictionary class]], @"%@", map);
}

- (void)testNullValuesAreRemoved {
    NSArray<Profile *> *profiles = [self profilesFromJSON:
        @"{\"Profiles\": [{\"Guid\": \"dp-malformed-3\", \"Name\": \"Nulls\", "
        @"\"Tab Color\": null, \"Dynamic Profile Parent Name\": null, "
        @"\"Ansi 0 Color\": {\"Red Component\": 0, \"Alpha Component\": null}}]}"];
    XCTAssertEqual(profiles.count, 1);
    XCTAssertFalse(ContainsNull(profiles.firstObject), @"%@", profiles.firstObject);
    XCTAssertEqualObjects(profiles.firstObject[KEY_NAME], @"Nulls");
}

// ProfileModel copies a profile's Tags with -[NSArray initWithArray:] when the profile is added,
// which raises for anything that is not an array, and the app crashes on exceptions. An array
// that holds something other than strings puts non-strings where tag code expects strings. Such
// a Tags value is dropped from the profile; a valid one is kept as it was.
- (void)testTagsThatAreNotAnArrayOfStringsAreDropped {
    NSArray<Profile *> *profiles = [self profilesFromJSON:
        @"{\"Profiles\": ["
        @"{\"Guid\": \"dp-malformed-4\", \"Name\": \"String\", \"Tags\": \"work\"}, "
        @"{\"Guid\": \"dp-malformed-5\", \"Name\": \"Number\", \"Tags\": 7}, "
        @"{\"Guid\": \"dp-malformed-6\", \"Name\": \"Dictionary\", \"Tags\": {\"a\": \"b\"}}, "
        @"{\"Guid\": \"dp-malformed-7\", \"Name\": \"Mixed\", \"Tags\": [\"work\", 1]}, "
        @"{\"Guid\": \"dp-malformed-8\", \"Name\": \"Good\", \"Tags\": [\"work\", \"home\"]}, "
        @"{\"Guid\": \"dp-malformed-9\", \"Name\": \"Empty\", \"Tags\": []}]}"];
    XCTAssertEqualObjects([profiles valueForKey:KEY_NAME],
                          (@[ @"String", @"Number", @"Dictionary", @"Mixed", @"Good", @"Empty" ]));
    for (Profile *profile in profiles) {
        id tags = profile[KEY_TAGS];
        if ([profile[KEY_NAME] isEqualToString:@"Good"]) {
            XCTAssertEqualObjects(tags, (@[ @"work", @"home" ]));
        } else if ([profile[KEY_NAME] isEqualToString:@"Empty"]) {
            XCTAssertEqualObjects(tags, @[]);
        } else {
            XCTAssertNil(tags, @"%@", profile[KEY_NAME]);
        }
    }
    // Each of the four dropped values is reported. One alert shows the first and counts the
    // other three, which go to the log.
    [self drainMainQueue];
    XCTAssertEqual(_handler.messages.count, 1, @"%@", _handler.messages);
    NSString *message = _handler.messages.firstObject;
    XCTAssertTrue([message containsString:@"the “Tags” of a profile is not an array of strings"], @"%@", message);
    XCTAssertTrue([message containsString:@"3 additional errors"], @"%@", message);
}

@end
