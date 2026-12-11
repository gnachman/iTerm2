#import <XCTest/XCTest.h>
#import <objc/runtime.h>

#import "PTYSession.h"
#import "WindowArrangements.h"

static NSString *const kSessionGUID = @"Session GUID";
static NSString *const kContents = @"Contents";
static NSString *const kArrangementName = @"Saved Arrangement";

@interface PTYSession (OriginatingArrangementTests)
+ (void)finishInitializingArrangementOriginatedSession:(PTYSession *)session
                                           arrangement:(NSDictionary *)arrangement
                                       arrangementName:(nullable NSString *)arrangementName
                                      attachedToServer:(BOOL)attachedToServer
                                              delegate:(nullable id<PTYSessionDelegate>)delegate
                                    didRestoreContents:(BOOL)didRestoreContents
                                           needDivorce:(BOOL)needDivorce
                                            objectType:(iTermObjectType)objectType
                                           sessionView:(nullable SessionView *)sessionView
                                   shouldEnterTmuxMode:(BOOL)shouldEnterTmuxMode
                                                 state:(nullable NSDictionary *)state
                                     tmuxDCSIdentifier:(nullable NSString *)tmuxDCSIdentifier
                                        missingProfile:(BOOL)missingProfile;
- (void)changeProfileInArrangementNamed:(NSString *)name
                                   guid:(NSString *)guid
                             completion:(void (^)(Profile *))completion;
@end

@interface ArrangementProfileTestSession : PTYSession
@property(nonatomic, copy) NSString *requestedName;
@property(nonatomic, strong) id requestedGUID;
@end

@implementation ArrangementProfileTestSession
- (void)changeProfileInArrangementNamed:(NSString *)name
                                   guid:(NSString *)guid
                             completion:(void (^)(Profile *))completion {
    self.requestedName = name;
    self.requestedGUID = guid;
}
@end

@interface PTYSessionOriginatingArrangementMemoryTests : XCTestCase
@end

@implementation PTYSessionOriginatingArrangementMemoryTests

- (void)finishRestoringSession:(PTYSession *)session
                   arrangement:(NSDictionary *)arrangement
                          name:(nullable NSString *)name {
    [PTYSession finishInitializingArrangementOriginatedSession:session
                                                   arrangement:arrangement
                                               arrangementName:name
                                              attachedToServer:NO
                                                      delegate:nil
                                            didRestoreContents:NO
                                                   needDivorce:NO
                                                    objectType:iTermPaneObject
                                                   sessionView:nil
                                           shouldEnterTmuxMode:NO
                                                         state:nil
                                             tmuxDCSIdentifier:nil
                                                missingProfile:NO];
}

- (void)testSessionDoesNotKeepOriginatingArrangementContents {
    for (NSNumber *size in @[ @(64 * 1024), @(1024 * 1024), @(8 * 1024 * 1024) ]) {
        __attribute__((objc_precise_lifetime)) PTYSession *session = [[PTYSession alloc] initSynthetic:YES];
        XCTAssertNotNil(session);
        __weak NSDictionary *weakArrangement;
        __weak NSDictionary *weakContents;
        __weak NSData *weakPayload;
        @autoreleasepool {
            NSData *payload = [[NSMutableData alloc] initWithLength:size.unsignedIntegerValue];
            NSDictionary *contents = @{ @"Fixture Payload": payload };
            NSDictionary *arrangement = @{ kContents: contents, kSessionGUID: @"saved-session" };
            weakArrangement = arrangement;
            weakContents = contents;
            weakPayload = payload;
            [self finishRestoringSession:session arrangement:arrangement name:kArrangementName];
        }

        const NSUInteger retainedBytes = weakPayload.length;
        NSString *measurement = [NSString stringWithFormat:@"Arrangement payload: %@ input bytes, %lu retained bytes",
                                                           size, (unsigned long)retainedBytes];
        [XCTContext runActivityNamed:measurement block:^(id<XCTActivity> activity) {
            XCTAssertNil(weakArrangement);
            XCTAssertNil(weakContents);
            XCTAssertNil(weakPayload);
            XCTAssertEqual(retainedBytes, 0u);
        }];
    }
}

- (void)checkRestoredGUID:(nullable id)guid
                savedGUID:(id)savedGUID
                     name:(nullable NSString *)name
              shouldMatch:(BOOL)shouldMatch {
    NSDictionary *window = @{ @"Tabs": @[ @{ @"Root": @{ @"Session": @{ kSessionGUID: savedGUID } } } ] };
    Method method = class_getClassMethod([WindowArrangements class], @selector(arrangementWithName:));
    IMP standIn = imp_implementationWithBlock(^NSArray *(id receiver, NSString *requestedName) {
        // The real lookup uses the default arrangement when the name is nil.
        return !requestedName || [requestedName isEqualToString:kArrangementName] ? @[ window ] : nil;
    });
    IMP original = method_setImplementation(method, standIn);
    @try {
        ArrangementProfileTestSession *session = [[ArrangementProfileTestSession alloc] initSynthetic:YES];
        [self finishRestoringSession:session arrangement:guid ? @{ kSessionGUID: guid } : @{} name:name];
        XCTAssertEqual([session canChangeProfileInArrangement], shouldMatch);
        [session changeProfileInArrangement];
        XCTAssertEqualObjects(session.requestedName, shouldMatch ? name : nil);
        XCTAssertEqualObjects(session.requestedGUID, shouldMatch ? guid : nil);
    } @finally {
        method_setImplementation(method, original);
        imp_removeBlock(standIn);
    }
}

- (void)testChangeProfileUsesTheSavedGUID {
    NSString *restoredGUID = [NSMutableString stringWithString:@"saved-session"];
    NSString *savedGUID = @"saved-session";
    XCTAssertFalse(restoredGUID == savedGUID);
    [self checkRestoredGUID:restoredGUID savedGUID:savedGUID name:kArrangementName shouldMatch:YES];
    [self checkRestoredGUID:@"saved-session" savedGUID:@"other-session" name:kArrangementName shouldMatch:NO];
}

- (void)testMissingGUIDOrNameDisablesChangeProfile {
    [self checkRestoredGUID:nil savedGUID:@"saved-session" name:kArrangementName shouldMatch:NO];
    [self checkRestoredGUID:@"saved-session" savedGUID:@"saved-session" name:nil shouldMatch:NO];
}

- (void)testChangeProfileComparesNonStringGUIDsAsObjects {
    [self checkRestoredGUID:@42 savedGUID:@"42" name:kArrangementName shouldMatch:NO];
    [self checkRestoredGUID:@42 savedGUID:@42 name:kArrangementName shouldMatch:YES];

    NSArray *restoredGUID = [NSMutableArray arrayWithObject:@42];
    NSArray *savedGUID = [NSMutableArray arrayWithObject:@42];
    XCTAssertFalse(restoredGUID == savedGUID);
    [self checkRestoredGUID:restoredGUID savedGUID:savedGUID name:kArrangementName shouldMatch:YES];
}

- (void)testSessionReleasesItsSavedGUID {
    __weak NSString *weakGUID;
    @autoreleasepool {
        __attribute__((objc_precise_lifetime)) PTYSession *session = [[PTYSession alloc] initSynthetic:YES];
        @autoreleasepool {
            NSString *guid = [NSUUID UUID].UUIDString;
            weakGUID = guid;
            [self finishRestoringSession:session arrangement:@{ kSessionGUID: guid } name:kArrangementName];
        }
        XCTAssertNotNil(weakGUID);
    }
    XCTAssertNil(weakGUID);
}

@end
