//
//  iTermLegacyControlRemappingTests.m
//  ModernTests
//
//  Covers reading the Left and Right Control remappings from the single "Control" setting that
//  older versions wrote before Control had separate left and right settings. Its default, 1
//  (kPreferencesModifierTagLegacyRightControl), means Control is not remapped. If that value were
//  passed through, both remappings would differ from their defaults, so iTerm2 would think a
//  modifier was remapped and install filtering keyboard event taps for a user who never remapped
//  anything.
//

#import <XCTest/XCTest.h>

#import "iTermModifierRemapper.h"
#import "iTermPreferences.h"
#import "iTermUserDefaults.h"

@interface iTermLegacyControlRemappingTests : XCTestCase
@end

@implementation iTermLegacyControlRemappingTests {
    NSDictionary<NSString *, id> *_saved;
}

+ (NSArray<NSString *> *)keys {
    return @[ kPreferenceKeyControlRemapping_Deprecated,
              kPreferenceKeyLeftControlRemapping,
              kPreferenceKeyRightControlRemapping,
              kPreferenceKeyLeftOptionRemapping,
              kPreferenceKeyRightOptionRemapping,
              kPreferenceKeyLeftCommandRemapping,
              kPreferenceKeyRightCommandRemapping,
              kPreferenceKeyFunctionRemapping ];
}

- (void)setUp {
    [super setUp];
    NSUserDefaults *ud = [iTermUserDefaults userDefaults];
    NSMutableDictionary<NSString *, id> *saved = [NSMutableDictionary dictionary];
    for (NSString *key in [self.class keys]) {
        id value = [ud objectForKey:key];
        if (value) {
            saved[key] = value;
        }
        [ud removeObjectForKey:key];
    }
    _saved = saved;
}

- (void)tearDown {
    NSUserDefaults *ud = [iTermUserDefaults userDefaults];
    for (NSString *key in [self.class keys]) {
        id value = _saved[key];
        if (value) {
            [ud setObject:value forKey:key];
        } else {
            [ud removeObjectForKey:key];
        }
    }
    [super tearDown];
}

- (void)testLegacyDefaultLeavesBothControlKeysUnremapped {
    [[iTermUserDefaults userDefaults] setObject:@(kPreferencesModifierTagLegacyRightControl)
                                         forKey:kPreferenceKeyControlRemapping_Deprecated];

    XCTAssertEqual([iTermPreferences intForKey:kPreferenceKeyLeftControlRemapping],
                   kPreferencesModifierTagLeftControl);
    XCTAssertEqual([iTermPreferences intForKey:kPreferenceKeyRightControlRemapping],
                   kPreferencesModifierTagRightControl);
    XCTAssertFalse([[iTermModifierRemapper sharedInstance] isAnyModifierRemapped]);
}

// A real remapping saved in the legacy setting applied to both Control keys and still does.
- (void)testLegacyRemappingAppliesToBothControlKeys {
    [[iTermUserDefaults userDefaults] setObject:@(kPreferencesModifierTagLeftCommand)
                                         forKey:kPreferenceKeyControlRemapping_Deprecated];

    XCTAssertEqual([iTermPreferences intForKey:kPreferenceKeyLeftControlRemapping],
                   kPreferencesModifierTagLeftCommand);
    XCTAssertEqual([iTermPreferences intForKey:kPreferenceKeyRightControlRemapping],
                   kPreferencesModifierTagLeftCommand);
    XCTAssertTrue([[iTermModifierRemapper sharedInstance] isAnyModifierRemapped]);
}

// A setting saved by a newer version wins over the legacy one.
- (void)testSplitSettingsWinOverLegacySetting {
    NSUserDefaults *ud = [iTermUserDefaults userDefaults];
    [ud setObject:@(kPreferencesModifierTagLeftCommand) forKey:kPreferenceKeyControlRemapping_Deprecated];
    [ud setObject:@(kPreferencesModifierTagLeftOption) forKey:kPreferenceKeyLeftControlRemapping];
    [ud setObject:@(kPreferencesModifierTagRightControl) forKey:kPreferenceKeyRightControlRemapping];

    XCTAssertEqual([iTermPreferences intForKey:kPreferenceKeyLeftControlRemapping],
                   kPreferencesModifierTagLeftOption);
    XCTAssertEqual([iTermPreferences intForKey:kPreferenceKeyRightControlRemapping],
                   kPreferencesModifierTagRightControl);
}

@end
