//
//  BonjourProfileNameTests.m
//  ModernTests
//
//  Any host on the local network can choose the name it advertises. The name becomes a profile's
//  name, which is the default format for a session's name, so it must not contain expressions.
//

#import <XCTest/XCTest.h>

#import "ITAddressBookMgr.h"
#import "NSStringITerm.h"
#import "ProfileModel.h"

@interface ITAddressBookMgr (BonjourProfileNameTests)
- (void)_addBonjourHostProfileWithName:(NSString *)serviceName
                       ipAddressString:(NSString *)address
                                  port:(int)port
                           serviceType:(NSString *)serviceType
                              userName:(NSString *)username;
- (void)netServiceBrowser:(NSNetServiceBrowser *)aNetServiceBrowser
         didRemoveService:(NSNetService *)aNetService
               moreComing:(BOOL)moreComing;
@end

@interface BonjourProfileNameTests : XCTestCase
@end

@implementation BonjourProfileNameTests {
    NSSet<NSString *> *_originalGuids;
}

- (void)setUp {
    [super setUp];
    _originalGuids = [NSSet setWithArray:[ProfileModel.sharedInstance.bookmarks valueForKey:KEY_GUID]];
}

- (void)tearDown {
    for (Profile *profile in [self addedProfiles]) {
        [ProfileModel.sharedInstance removeProfileWithGuid:profile[KEY_GUID]];
    }
    [super tearDown];
}

- (NSArray<Profile *> *)addedProfiles {
    NSPredicate *isNew = [NSPredicate predicateWithBlock:^BOOL(Profile *profile, NSDictionary *bindings) {
        return ![self->_originalGuids containsObject:profile[KEY_GUID]];
    }];
    return [ProfileModel.sharedInstance.bookmarks filteredArrayUsingPredicate:isNew];
}

- (void)testHostNameHasNoExpressionsAndHostCanBeRemoved {
    ITAddressBookMgr *manager = [ITAddressBookMgr sharedInstance];
    NSDictionary<NSString *, NSString *> *names = @{ @"host": @"host",
                                                     @"a\\(f())": @"a\\​(f())" };
    for (NSString *serviceName in names) {
        [manager _addBonjourHostProfileWithName:serviceName
                                ipAddressString:@"192.0.2.1"
                                           port:22
                                    serviceType:@"ssh"
                                       userName:@""];
        XCTAssertEqualObjects([[self addedProfiles] valueForKey:KEY_NAME], @[ names[serviceName] ]);
        XCTAssertFalse([[self addedProfiles].firstObject[KEY_NAME] interpolatedStringContainsNonliteral]);

        NSNetService *service = [[NSNetService alloc] initWithDomain:@"local." type:@"_ssh._tcp." name:serviceName];
        [manager netServiceBrowser:[[NSNetServiceBrowser alloc] init] didRemoveService:service moreComing:NO];
        XCTAssertEqualObjects([self addedProfiles], @[]);
    }
}

@end
