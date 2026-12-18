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
#import "ProfileModel.h"
#import "iTermUserDefaults.h"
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

// Answers every warning with a chosen response, counts the warnings, and
// keeps the last alert and identifier it was shown.
@interface iTermPrintGuardTestsWarningHandler : NSObject <iTermWarningHandler>
@property (nonatomic) NSModalResponse response;
@property (nonatomic) NSInteger count;
@property (nonatomic, nullable, strong) NSAlert *lastAlert;
@property (nonatomic, nullable, copy) NSString *lastIdentifier;
@end

@implementation iTermPrintGuardTestsWarningHandler

- (NSModalResponse)warningWouldShowAlert:(NSAlert *)alert identifier:(nullable NSString *)identifier {
    self.count += 1;
    self.lastAlert = alert;
    self.lastIdentifier = identifier;
    return self.response;
}

@end

@interface iTermPrintGuardTests : XCTestCase
@end

@implementation iTermPrintGuardTests {
    iTermPrintGuardTestsWarningHandler *_handler;
    id<iTermWarningHandler> _savedHandler;

    // The time that guards made by -makeGuard read from their clock, and how
    // many times they read it.
    NSTimeInterval _now;
    NSInteger _clockReads;

    // The delays and blocks that guards made by -makeGuard asked to run
    // later. Nothing runs them unless a test does.
    NSMutableArray<NSNumber *> *_scheduledDelays;
    NSMutableArray<dispatch_block_t> *_scheduledBlocks;

    // GUIDs of profiles a test added to the shared profile model, and the
    // saved profile list as it was before the test, so that both can be put
    // back.
    NSMutableArray<NSString *> *_addedGuids;
    id _savedProfileList;
}

- (void)setUp {
    [super setUp];
    _savedHandler = [iTermWarning warningHandler];
    _handler = [[iTermPrintGuardTestsWarningHandler alloc] init];
    _handler.response = NSAlertFirstButtonReturn;
    [iTermWarning setWarningHandler:_handler];
    _now = 0;
    _clockReads = 0;
    _scheduledDelays = [NSMutableArray array];
    _scheduledBlocks = [NSMutableArray array];
    _addedGuids = [NSMutableArray array];
    _savedProfileList = [[iTermUserDefaults userDefaults] objectForKey:KEY_NEW_BOOKMARKS];
}

- (void)tearDown {
    for (NSString *guid in _addedGuids) {
        [[ProfileModel sharedInstance] removeProfileWithGuid:guid];
    }
    _addedGuids = nil;
    // Disable Permanently saves the shared profile list to the user defaults.
    // Put the test host's saved list back exactly as it was.
    NSUserDefaults *userDefaults = [iTermUserDefaults userDefaults];
    if (_savedProfileList) {
        [userDefaults setObject:_savedProfileList forKey:KEY_NEW_BOOKMARKS];
    } else {
        [userDefaults removeObjectForKey:KEY_NEW_BOOKMARKS];
    }
    _savedProfileList = nil;
    [iTermWarning setWarningHandler:_savedHandler];
    _savedHandler = nil;
    _handler = nil;
    _scheduledDelays = nil;
    _scheduledBlocks = nil;
    [super tearDown];
}

#pragma mark - Helpers

// A guard whose clock returns _now and whose delayed work is recorded in
// _scheduledDelays and _scheduledBlocks instead of being run.
- (iTermPrintGuard *)makeGuard {
    iTermPrintGuard *printGuard = [[iTermPrintGuard alloc] init];
    printGuard.clock = ^NSTimeInterval{
        self->_clockReads += 1;
        return self->_now;
    };
    printGuard.scheduleAfterDelay = ^(int64_t nanoseconds, dispatch_block_t block) {
        [self->_scheduledDelays addObject:@(nanoseconds)];
        [self->_scheduledBlocks addObject:block];
    };
    return printGuard;
}

// Runs the first block a guard asked to run later. When there is none the
// test fails instead of calling a nil block, which would end the test host
// and lose the results of the tests after it.
- (void)runFirstScheduledBlock {
    dispatch_block_t block = _scheduledBlocks.firstObject;
    if (!block) {
        XCTFail(@"No block was scheduled");
        return;
    }
    block();
}

// Asks the guard about an attempt to print at time `now`.
- (BOOL)guard:(iTermPrintGuard *)printGuard
    allowsAt:(NSTimeInterval)now
     profile:(nullable NSDictionary *)profile
   willPrint:(BOOL)willPrint {
    _now = now;
    return [printGuard shouldPrintWithProfile:profile inWindow:nil willPrint:willPrint];
}

// Adds a copy of the default profile with a new GUID to the shared profile
// model, to be removed when the test ends, and returns its GUID.
- (NSString *)addSharedProfile {
    NSMutableDictionary *profile = [[[ProfileModel sharedInstance] defaultBookmark] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *guid = [ProfileModel freshGuid];
    profile[KEY_GUID] = guid;
    profile[KEY_NAME] = [NSString stringWithFormat:@"iTermPrintGuardTests %@", guid];
    [profile removeObjectForKey:KEY_ORIGINAL_GUID];
    [profile removeObjectForKey:KEY_DISABLE_PRINTING];
    [[ProfileModel sharedInstance] addBookmark:profile];
    [_addedGuids addObject:guid];
    return guid;
}

// The Disable Printing value stored in the shared profile with `guid`.
- (nullable id)storedDisablePrintingForGuid:(NSString *)guid {
    return [[ProfileModel sharedInstance] bookmarkWithGuid:guid][KEY_DISABLE_PRINTING];
}

// The text a key of the app's string table has in the current language.
// Looking it up rather than writing it out keeps these tests passing in any
// language.
- (NSString *)localized:(NSString *)key defaultValue:(NSString *)defaultValue {
    return [[NSBundle mainBundle] localizedStringForKey:key value:defaultValue table:nil];
}

#pragma mark - The guard's own disabled state

// A guard that printing was disabled on refuses at once: it does not read its
// clock and shows no warning, even for a profile that allows printing and a
// time far from the last attempt.
- (void)testDisabledGuardRefusesWithoutReadingClockOrWarning {
    iTermPrintGuard *printGuard = [self makeGuard];
    _handler.response = NSAlertSecondButtonReturn;
    XCTAssertFalse([self guard:printGuard allowsAt:10 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);

    _clockReads = 0;
    NSDictionary *allowingProfile = @{ KEY_DISABLE_PRINTING: @NO };
    XCTAssertFalse([self guard:printGuard allowsAt:1000 profile:allowingProfile willPrint:YES]);
    XCTAssertFalse([self guard:printGuard allowsAt:1000 profile:nil willPrint:NO]);
    XCTAssertEqual(_clockReads, 0);
    XCTAssertEqual(_handler.count, 1);
}

#pragma mark - The profile's Disable Printing setting

// A nil profile does not disable printing, whether or not the caller will
// print. The attempt is 1000 seconds after the start of the clock, so it does
// not warn.
- (void)testNilProfileAllowsPrinting {
    iTermPrintGuard *printGuard = [self makeGuard];
    XCTAssertTrue([self guard:printGuard allowsAt:1000 profile:nil willPrint:NO]);
    XCTAssertTrue([self guard:printGuard allowsAt:1000 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 0);
}

// A profile with Disable Printing set to NO, or without the key, allows
// printing.
- (void)testProfileWithoutDisablePrintingAllowsPrinting {
    NSArray<NSDictionary *> *profiles = @[ @{ KEY_DISABLE_PRINTING: @NO }, @{} ];
    for (NSDictionary *profile in profiles) {
        iTermPrintGuard *printGuard = [self makeGuard];
        XCTAssertTrue([self guard:printGuard allowsAt:1000 profile:profile willPrint:NO], @"%@", profile);
        XCTAssertTrue([self guard:printGuard allowsAt:1000 profile:profile willPrint:YES], @"%@", profile);
    }
    XCTAssertEqual(_handler.count, 0);
}

// A profile with Disable Printing set refuses without a warning, even at a
// time that would warn. The value is read with boolValue, so a string that
// reads as true (as a hand-written dynamic profile could hold) also refuses.
- (void)testProfileWithDisablePrintingRefusesWithoutWarning {
    NSArray<NSDictionary *> *profiles = @[ @{ KEY_DISABLE_PRINTING: @YES },
                                           @{ KEY_DISABLE_PRINTING: @"YES" },
                                           @{ KEY_DISABLE_PRINTING: @"true" } ];
    for (NSDictionary *profile in profiles) {
        iTermPrintGuard *printGuard = [self makeGuard];
        XCTAssertFalse([self guard:printGuard allowsAt:10 profile:profile willPrint:YES], @"%@", profile);
        XCTAssertFalse([self guard:printGuard allowsAt:10 profile:profile willPrint:NO], @"%@", profile);
    }
    XCTAssertEqual(_handler.count, 0);
}

#pragma mark - Attempts that will not print

// A call that will not print allows printing without a warning, even at a
// time that would warn, and does not count as an attempt, so a later attempt
// is measured from time 0 of the clock and not from the call that did not
// print.
- (void)testWillPrintNoNeitherWarnsNorRecordsAnAttempt {
    iTermPrintGuard *printGuard = [self makeGuard];
    XCTAssertTrue([self guard:printGuard allowsAt:10 profile:nil willPrint:NO]);
    XCTAssertTrue([self guard:printGuard allowsAt:100 profile:nil willPrint:NO]);
    XCTAssertEqual(_handler.count, 0);

    XCTAssertTrue([self guard:printGuard allowsAt:129 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 0);
}

#pragma mark - The 30 second window

// Two attempts less than 30 seconds apart warn.
- (void)testAttemptsLessThanThirtySecondsApartWarn {
    iTermPrintGuard *printGuard = [self makeGuard];
    XCTAssertTrue([self guard:printGuard allowsAt:100 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 0);
    XCTAssertTrue([self guard:printGuard allowsAt:129.9 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
}

// Two attempts exactly 30 seconds apart do not warn.
- (void)testAttemptsThirtySecondsApartDoNotWarn {
    iTermPrintGuard *printGuard = [self makeGuard];
    XCTAssertTrue([self guard:printGuard allowsAt:100 profile:nil willPrint:YES]);
    XCTAssertTrue([self guard:printGuard allowsAt:130 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 0);
}

// The first attempt is measured from time 0 of the clock, which counts from
// boot: one less than 30 seconds after it warns, one 30 seconds after it does
// not.
- (void)testFirstAttemptIsMeasuredFromTimeZero {
    XCTAssertTrue([self guard:[self makeGuard] allowsAt:10 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
    XCTAssertTrue([self guard:[self makeGuard] allowsAt:30 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
}

// An attempt refused by the profile or by the guard's own disabled state is
// not recorded, so the next attempt is measured from the last one that
// reached the check.
- (void)testRefusedAttemptsAreNotRecorded {
    iTermPrintGuard *printGuard = [self makeGuard];
    XCTAssertTrue([self guard:printGuard allowsAt:100 profile:nil willPrint:YES]);
    XCTAssertFalse([self guard:printGuard allowsAt:120 profile:@{ KEY_DISABLE_PRINTING: @YES } willPrint:YES]);
    XCTAssertTrue([self guard:printGuard allowsAt:140 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 0);

    // Disable Temporarily at 150, which is within 30 seconds of 140.
    _handler.response = NSAlertSecondButtonReturn;
    XCTAssertFalse([self guard:printGuard allowsAt:150 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
    XCTAssertFalse([self guard:printGuard allowsAt:200 profile:nil willPrint:YES]);
    XCTAssertEqual(_scheduledBlocks.count, 1);
    [self runFirstScheduledBlock];

    _handler.response = NSAlertFirstButtonReturn;
    XCTAssertTrue([self guard:printGuard allowsAt:220 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
}

#pragma mark - The warning

// The warning has the heading, message and buttons below, in that order, the
// identifier NoSyncAllowPrinting, no accessory view and no checkbox to
// remember the choice, because it is never silenced.
- (void)testWarningContents {
    iTermPrintGuard *printGuard = [self makeGuard];
    XCTAssertTrue([self guard:printGuard allowsAt:10 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
    NSAlert *alert = _handler.lastAlert;
    XCTAssertNotNil(alert);
    XCTAssertEqualObjects(_handler.lastIdentifier, @"NoSyncAllowPrinting");
    XCTAssertEqualObjects(alert.messageText,
                          [self localized:@"PrintGuard.AllowPrintingHeading" defaultValue:@"Allow Printing?"]);
    XCTAssertEqualObjects(alert.informativeText,
                          [self localized:@"PrintGuard.AllowPrintingMessage"
                             defaultValue:@"There's a lot of printing going on. Want to keep allowing it?"]);
    NSArray<NSString *> *expectedTitles = @[
        [self localized:@"PrintGuard.Allow" defaultValue:@"Allow"],
        [self localized:@"PrintGuard.DisableTemporarily" defaultValue:@"Disable Temporarily"],
        [self localized:@"PrintGuard.DisablePermanently" defaultValue:@"Disable Permanently"] ];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSButton *button in alert.buttons) {
        [titles addObject:button.title];
    }
    XCTAssertEqualObjects(titles, expectedTitles);
    XCTAssertFalse(alert.showsSuppressionButton);
    XCTAssertNil(alert.accessoryView);
}

#pragma mark - Allow

// Allow lets this attempt print, and the next attempt within 30 seconds of it
// warns again.
- (void)testAllowPrintsAndWarnsAgain {
    iTermPrintGuard *printGuard = [self makeGuard];
    XCTAssertTrue([self guard:printGuard allowsAt:10 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
    XCTAssertTrue([self guard:printGuard allowsAt:35 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 2);
    XCTAssertEqual(_scheduledBlocks.count, 0);
}

#pragma mark - A warning closed without a choice

// A warning answered with something other than one of its three buttons, such
// as a cancel, lets the attempt print and leaves the guard enabled.
- (void)testCancelledWarningPrints {
    iTermPrintGuard *printGuard = [self makeGuard];
    _handler.response = NSModalResponseCancel;
    XCTAssertTrue([self guard:printGuard allowsAt:10 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
    XCTAssertEqual(_scheduledBlocks.count, 0);
    XCTAssertTrue([self guard:printGuard allowsAt:1000 profile:nil willPrint:NO]);
}

#pragma mark - Disable Temporarily

// Disable Temporarily refuses this attempt and every later one, without a
// warning, until the block scheduled five minutes later runs; after that
// printing is allowed again.
- (void)testDisableTemporarilyRefusesUntilTheScheduledBlockRuns {
    iTermPrintGuard *printGuard = [self makeGuard];
    _handler.response = NSAlertSecondButtonReturn;
    XCTAssertFalse([self guard:printGuard allowsAt:10 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
    XCTAssertEqualObjects(_scheduledDelays, @[ @300000000000LL ]);

    XCTAssertFalse([self guard:printGuard allowsAt:1000 profile:nil willPrint:YES]);
    XCTAssertFalse([self guard:printGuard allowsAt:1000 profile:nil willPrint:NO]);
    XCTAssertEqual(_handler.count, 1);
    XCTAssertEqual(_scheduledBlocks.count, 1);

    [self runFirstScheduledBlock];
    XCTAssertTrue([self guard:printGuard allowsAt:1000 profile:nil willPrint:NO]);
    XCTAssertTrue([self guard:printGuard allowsAt:1000 profile:nil willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
}

// The scheduled block does not keep the guard alive. A guard freed before the
// block runs is gone when it runs, and the block then does nothing.
- (void)testScheduledBlockDoesNotKeepTheGuardAlive {
    __weak iTermPrintGuard *weakGuard = nil;
    @autoreleasepool {
        iTermPrintGuard *printGuard = [self makeGuard];
        weakGuard = printGuard;
        _handler.response = NSAlertSecondButtonReturn;
        XCTAssertFalse([self guard:printGuard allowsAt:10 profile:nil willPrint:YES]);
        printGuard = nil;
    }
    XCTAssertEqual(_scheduledBlocks.count, 1);
    XCTAssertNil(weakGuard);
    [self runFirstScheduledBlock];
    XCTAssertNil(weakGuard);
}

#pragma mark - Disable Permanently

// Disable Permanently sets Disable Printing in the shared profile with the
// caller's GUID, schedules nothing, and refuses this attempt and later ones.
// The later attempt passes the same dictionary as the first, which has no
// Disable Printing key (not the stored profile, which now holds YES), within
// 30 seconds of the first, so only the guard's own disabled state can refuse
// it without a second warning.
- (void)testDisablePermanentlyStoresDisablePrintingInTheSharedProfile {
    NSString *guid = [self addSharedProfile];
    XCTAssertNil([self storedDisablePrintingForGuid:guid]);
    NSDictionary *profile = @{ KEY_GUID: guid };

    iTermPrintGuard *printGuard = [self makeGuard];
    _handler.response = NSAlertThirdButtonReturn;
    XCTAssertFalse([self guard:printGuard allowsAt:10 profile:profile willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
    XCTAssertEqual([self storedDisablePrintingForGuid:guid], (id)kCFBooleanTrue);
    XCTAssertEqual(_scheduledBlocks.count, 0);

    XCTAssertFalse([self guard:printGuard allowsAt:20 profile:profile willPrint:YES]);
    XCTAssertEqual(_handler.count, 1);
}

// A divorced session's profile names its shared profile in KEY_ORIGINAL_GUID.
// Disable Permanently changes that shared profile, not the one with the
// session's own GUID.
- (void)testDisablePermanentlyPrefersTheOriginalGuid {
    NSString *originalGuid = [self addSharedProfile];
    NSString *ownGuid = [self addSharedProfile];
    NSDictionary *profile = @{ KEY_GUID: ownGuid, KEY_ORIGINAL_GUID: originalGuid };

    iTermPrintGuard *printGuard = [self makeGuard];
    _handler.response = NSAlertThirdButtonReturn;
    XCTAssertFalse([self guard:printGuard allowsAt:10 profile:profile willPrint:YES]);
    XCTAssertEqual([self storedDisablePrintingForGuid:originalGuid], (id)kCFBooleanTrue);
    XCTAssertNil([self storedDisablePrintingForGuid:ownGuid]);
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
