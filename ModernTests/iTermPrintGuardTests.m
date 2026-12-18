//
//  iTermPrintGuardTests.m
//  ModernTests
//
//  Tests for iTermPrintGuard, which decides whether a session may print when
//  an escape sequence asks it to, and warns when printing happens too often.
//  The class is declared here rather than imported so that these tests also
//  build against an implementation that has no Objective-C header. The clock
//  and the delayed-work scheduler are replaced so that no test depends on
//  real time, and every warning is answered by a handler so that no alert is
//  ever shown.
//

#import <XCTest/XCTest.h>

#import "ITAddressBookMgr.h"
#import "PreferencePanel.h"
#import "iTermWarning.h"

NS_ASSUME_NONNULL_BEGIN

@interface iTermPrintGuard : NSObject
@property (nonatomic, copy) NSTimeInterval (^clock)(void);
@property (nonatomic, copy) void (^scheduleAfterDelay)(int64_t nanoseconds, dispatch_block_t block);
- (BOOL)shouldPrintWithProfile:(nullable NSDictionary *)profile
                      inWindow:(nullable NSWindow *)window
                     willPrint:(BOOL)willPrint;
- (void)reenable;
@end

// Answers every warning with a chosen response and counts the warnings.
@interface iTermPrintGuardTestsWarningHandler : NSObject <iTermWarningHandler>
@property (nonatomic) NSModalResponse response;
@property (nonatomic) NSInteger count;
@end

@implementation iTermPrintGuardTestsWarningHandler

- (NSModalResponse)warningWouldShowAlert:(NSAlert *)alert identifier:(nullable NSString *)identifier {
    self.count += 1;
    return self.response;
}

@end

@interface iTermPrintGuardTests : XCTestCase
@end

@implementation iTermPrintGuardTests {
    iTermPrintGuardTestsWarningHandler *_handler;
    id<iTermWarningHandler> _savedHandler;
}

- (void)setUp {
    [super setUp];
    _savedHandler = [iTermWarning warningHandler];
    _handler = [[iTermPrintGuardTestsWarningHandler alloc] init];
    _handler.response = NSAlertFirstButtonReturn;
    [iTermWarning setWarningHandler:_handler];
}

- (void)tearDown {
    [iTermWarning setWarningHandler:_savedHandler];
    _savedHandler = nil;
    _handler = nil;
    [super tearDown];
}

// Choosing Disable Permanently for a profile whose GUID is not in the shared
// profile model (its profile was deleted while the session ran) disables the
// guard, returns NO and changes no stored profile: no reload of all profiles
// is announced. The guard's last attempt starts at time 0, so an attempt at
// time 10 is within 30 seconds of it and shows the warning. Only the
// nullability sanitizer detects the other half of this fault, a nil profile
// passed to +[iTermProfilePreferences setBool:forKey:inProfile:model:],
// whose profile parameter is nonnull; without the sanitizer the
// notification check is what fails.
- (void)testDisablePermanentlyWithUnknownGuidStoresNothing {
    iTermPrintGuard *printGuard = [[iTermPrintGuard alloc] init];
    printGuard.clock = ^NSTimeInterval{
        return 10;
    };
    __block NSInteger scheduled = 0;
    printGuard.scheduleAfterDelay = ^(int64_t nanoseconds, dispatch_block_t block) {
        scheduled += 1;
    };
    _handler.response = NSAlertThirdButtonReturn;

    __block NSInteger reloads = 0;
    id observer = [[NSNotificationCenter defaultCenter] addObserverForName:kReloadAllProfiles
                                                                    object:nil
                                                                     queue:nil
                                                                usingBlock:^(NSNotification *notification) {
        reloads += 1;
    }];

    NSDictionary *profile = @{ KEY_GUID: [[NSUUID UUID] UUIDString] };
    const BOOL allowed = [printGuard shouldPrintWithProfile:profile inWindow:nil willPrint:YES];
    [[NSNotificationCenter defaultCenter] removeObserver:observer];

    XCTAssertFalse(allowed);
    XCTAssertEqual(_handler.count, 1);
    XCTAssertEqual(reloads, 0);
    XCTAssertEqual(scheduled, 0);

    // The profile does not disable printing and this attempt does not warn,
    // so only the guard's own disabled state can refuse it.
    XCTAssertFalse([printGuard shouldPrintWithProfile:profile inWindow:nil willPrint:NO]);
    XCTAssertEqual(_handler.count, 1);
}

@end

NS_ASSUME_NONNULL_END
