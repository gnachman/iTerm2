//
//  HotKeysInUseByProfilesTests.m
//  ModernTests
//
//  Settings warns when a hotkey is already used by another profile's hotkey window. It looks for the
//  hotkey's descriptor in the list that -[iTermHotKeyController descriptorsForProfileHotKeysExcept:]
//  returns. These tests check what is in that list.
//
//  The hotkeys here are never registered with the system, and their profiles are not in the user's
//  list of profiles.
//

#import <XCTest/XCTest.h>

#import <Carbon/Carbon.h>

#import "ITAddressBookMgr.h"
#import "iTermHotKeyController.h"
#import "iTermProfileHotKey.h"
#import "iTermShortcut.h"
#import "NSDictionary+iTerm.h"

// A hotkey that does not register with the system and that holds its profile. The real class looks its
// profile up by GUID in the user's profiles.
@interface HotKeysInUseTestHotKey : iTermProfileHotKey
@property (nonatomic, copy) Profile *testProfile;
@end

@implementation HotKeysInUseTestHotKey

- (void)register {
}

- (void)unregister {
}

- (Profile *)profile {
    return self.testProfile;
}

@end

@interface HotKeysInUseByProfilesTests : XCTestCase
@end

@implementation HotKeysInUseByProfilesTests {
    iTermHotKeyController *_controller;
}

- (void)setUp {
    [super setUp];
    // A controller of its own keeps the test apart from any hotkeys the shared one has. The header
    // marks -init unavailable to steer the app to the shared instance, so this goes through id.
    _controller = [(id)[iTermHotKeyController alloc] init];
}

- (void)tearDown {
    _controller = nil;
    [super tearDown];
}

#pragma mark Helpers

- (iTermShortcut *)shortcutWithKeyCode:(NSUInteger)keyCode
                             modifiers:(NSEventModifierFlags)modifiers
                            characters:(NSString *)characters {
    return [[iTermShortcut alloc] initWithKeyCode:keyCode
                                       hasKeyCode:YES
                                        modifiers:modifiers
                                       characters:characters
                      charactersIgnoringModifiers:characters];
}

- (iTermShortcut *)functionKey:(NSUInteger)keyCode {
    return [self shortcutWithKeyCode:keyCode modifiers:0 characters:@""];
}

// Adds a hotkey for a new profile and returns the profile. `main` is nil if the profile has no main
// key combination. `doubleTap` is an iTermHotKeyModifierActivation, or nil if it has no double tap.
- (Profile *)addProfileWithMain:(iTermShortcut *)main
                     additional:(NSArray<iTermShortcut *> *)additional
                      doubleTap:(NSNumber *)doubleTap {
    NSMutableArray<NSDictionary *> *additionalDictionaries = [NSMutableArray array];
    for (iTermShortcut *shortcut in additional) {
        [additionalDictionaries addObject:shortcut.dictionaryValue];
    }
    // These are the values that the hotkey settings store. A cleared main hotkey is stored as key
    // code 0 with no modifiers and no characters.
    Profile *profile = @{ KEY_GUID: [[NSUUID UUID] UUIDString],
                          KEY_HAS_HOTKEY: @YES,
                          KEY_HOTKEY_KEY_CODE: @(main.keyCode),
                          KEY_HOTKEY_MODIFIER_FLAGS: @(main.modifiers),
                          KEY_HOTKEY_CHARACTERS: main.characters ?: @"",
                          KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS: main.charactersIgnoringModifiers ?: @"",
                          KEY_HOTKEY_ALTERNATE_SHORTCUTS: additionalDictionaries,
                          KEY_HOTKEY_ACTIVATE_WITH_MODIFIER: @(doubleTap != nil),
                          KEY_HOTKEY_MODIFIER_ACTIVATION: doubleTap ?: @0 };
    HotKeysInUseTestHotKey *hotKey =
        [[HotKeysInUseTestHotKey alloc] initWithShortcuts:[iTermShortcut shortcutsForProfile:profile]
                                    hasModifierActivation:doubleTap != nil
                                       modifierActivation:doubleTap.unsignedIntegerValue
                                                  profile:profile];
    hotKey.testProfile = profile;
    [_controller addHotKey:hotKey];
    return profile;
}

- (iTermHotKeyDescriptor *)doubleTapDescriptor:(iTermHotKeyModifierActivation)activation {
    return [iTermHotKeyDescriptor descriptorWithModifierActivation:activation];
}

#pragma mark Additional hotkeys

- (void)testAdditionalHotKeysAreInUse {
    iTermShortcut *f4 = [self functionKey:kVK_F4];
    iTermShortcut *f5 = [self functionKey:kVK_F5];
    iTermShortcut *f6 = [self functionKey:kVK_F6];
    [self addProfileWithMain:f4 additional:@[ f5, f6 ] doubleTap:@(iTermHotKeyModifierActivationOption)];

    NSArray *expected = @[ f4.descriptor, f5.descriptor, f6.descriptor, [self doubleTapDescriptor:iTermHotKeyModifierActivationOption] ];
    XCTAssertEqualObjects([_controller descriptorsForProfileHotKeysExcept:nil], expected);
}

// A dead key pressed with a modifier can have neither characters nor charactersIgnoringModifiers.
- (void)testAdditionalDeadKeyIsInUse {
    iTermShortcut *f4 = [self functionKey:kVK_F4];
    iTermShortcut *deadKey = [self shortcutWithKeyCode:kVK_ANSI_Equal modifiers:NSEventModifierFlagOption characters:@""];
    [self addProfileWithMain:f4 additional:@[ deadKey ] doubleTap:nil];

    NSArray *expected = @[ f4.descriptor, deadKey.descriptor ];
    XCTAssertEqualObjects([_controller descriptorsForProfileHotKeysExcept:nil], expected);
}

#pragma mark Profiles without a main hotkey

// Key code 0 is the A key, so a main hotkey that is not assigned must not be listed as key code 0.
- (void)testDoubleTapAloneDoesNotUseTheAKey {
    iTermShortcut *a = [self shortcutWithKeyCode:kVK_ANSI_A modifiers:0 characters:@"a"];
    [self addProfileWithMain:nil additional:@[] doubleTap:@(iTermHotKeyModifierActivationControl)];

    NSArray *inUse = [_controller descriptorsForProfileHotKeysExcept:nil];
    XCTAssertFalse([inUse containsObject:a.descriptor]);
    XCTAssertEqualObjects(inUse, @[ [self doubleTapDescriptor:iTermHotKeyModifierActivationControl] ]);
}

- (void)testAdditionalHotKeyWithoutAMainOneIsInUse {
    iTermShortcut *f5 = [self functionKey:kVK_F5];
    [self addProfileWithMain:nil additional:@[ f5 ] doubleTap:nil];

    XCTAssertEqualObjects([_controller descriptorsForProfileHotKeysExcept:nil], @[ f5.descriptor ]);
}

#pragma mark Main hotkeys

- (void)testMainHotKeyAndDoubleTapAreInUse {
    iTermShortcut *f4 = [self functionKey:kVK_F4];
    iTermShortcut *commandF5 = [self shortcutWithKeyCode:kVK_F5 modifiers:NSEventModifierFlagCommand characters:@""];
    [self addProfileWithMain:f4 additional:@[] doubleTap:nil];
    [self addProfileWithMain:commandF5 additional:@[] doubleTap:@(iTermHotKeyModifierActivationShift)];

    NSArray *expected = @[ f4.descriptor, commandF5.descriptor, [self doubleTapDescriptor:iTermHotKeyModifierActivationShift] ];
    XCTAssertEqualObjects([_controller descriptorsForProfileHotKeysExcept:nil], expected);
}

- (void)testMainHotKeyOnTheAKeyIsInUse {
    iTermShortcut *a = [self shortcutWithKeyCode:kVK_ANSI_A modifiers:0 characters:@"a"];
    iTermShortcut *controlA = [self shortcutWithKeyCode:kVK_ANSI_A modifiers:NSEventModifierFlagControl characters:@"a"];
    [self addProfileWithMain:a additional:@[] doubleTap:nil];
    [self addProfileWithMain:controlA additional:@[] doubleTap:nil];

    NSArray *expected = @[ a.descriptor, controlA.descriptor ];
    XCTAssertEqualObjects([_controller descriptorsForProfileHotKeysExcept:nil], expected);
}

- (void)testMainDeadKeyIsInUse {
    iTermShortcut *deadKey = [self shortcutWithKeyCode:kVK_ANSI_Equal modifiers:NSEventModifierFlagOption characters:@""];
    [self addProfileWithMain:deadKey additional:@[] doubleTap:nil];

    XCTAssertEqualObjects([_controller descriptorsForProfileHotKeysExcept:nil], @[ deadKey.descriptor ]);
}

#pragma mark The profile being edited

- (void)testHotKeysOfTheExceptedProfileAreLeftOut {
    iTermShortcut *f4 = [self functionKey:kVK_F4];
    iTermShortcut *f5 = [self functionKey:kVK_F5];
    iTermShortcut *f6 = [self functionKey:kVK_F6];
    Profile *edited = [self addProfileWithMain:f4 additional:@[ f5 ] doubleTap:@(iTermHotKeyModifierActivationControl)];
    Profile *other = [self addProfileWithMain:f6 additional:@[] doubleTap:nil];

    XCTAssertEqualObjects([_controller descriptorsForProfileHotKeysExcept:edited], @[ f6.descriptor ]);
    XCTAssertFalse([[_controller descriptorsForProfileHotKeysExcept:other] containsObject:f6.descriptor]);
}

@end
