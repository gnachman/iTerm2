//
//  HotKeyWindowSiblingTests.m
//  ModernTests
//
//  Hotkey windows opened by the same hotkey are siblings: they stay on the screen together. Any
//  other hotkey window hides when one of them takes the keyboard. These tests check which windows
//  -[iTermHotKeyController siblingWindowControllersOf:] says are siblings.
//
//  The hotkeys here are never registered with the system, and their window controllers are plain
//  objects, because the method only compares hotkeys and returns the controllers it finds.
//

#import <XCTest/XCTest.h>

#import <Carbon/Carbon.h>

#import "ITAddressBookMgr.h"
#import "iTermHotKeyController.h"
#import "iTermProfileHotKey.h"
#import "iTermShortcut.h"
#import "iTermWeakReference.h"

#pragma mark - Stand-ins

// Takes the place of a PseudoTerminal. Only its identity matters.
@interface HotKeySiblingStandInWindowController : NSObject<iTermWeaklyReferenceable>
@end

@implementation HotKeySiblingStandInWindowController
- (id)weakSelf {
    return [[iTermWeakReference alloc] initWithObject:self];
}
@end

// A hotkey that does not register with the system and whose window controller is a stand-in.
@interface HotKeySiblingTestHotKey : iTermProfileHotKey
@property (nonatomic, strong) HotKeySiblingStandInWindowController *standIn;
// While a hotkey window is being created, its controller is found in windowControllerBeingBorn and
// windowController is nil.
@property (nonatomic) BOOL isBeingBorn;
@end

@implementation HotKeySiblingTestHotKey

- (void)register {
}

- (void)unregister {
}

- (PseudoTerminal<iTermWeakReference> *)windowController {
    return self.isBeingBorn ? nil : [self.standIn weakSelf];
}

- (NSWindowController *)windowControllerBeingBorn {
    return self.isBeingBorn ? (id)self.standIn : nil;
}

@end

#pragma mark - Tests

@interface HotKeyWindowSiblingTests : XCTestCase
@end

@implementation HotKeyWindowSiblingTests {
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

- (iTermShortcut *)shortcutWithKeyCode:(NSUInteger)keyCode {
    return [[iTermShortcut alloc] initWithKeyCode:keyCode
                                       hasKeyCode:YES
                                        modifiers:NSEventModifierFlagControl
                                       characters:@""
                      charactersIgnoringModifiers:@""];
}

// Adds a hotkey with a window. `doubleTap` is an iTermHotKeyModifierActivation, or nil if the
// hotkey has no double-tapped modifier.
- (HotKeySiblingTestHotKey *)addHotKeyWithKeyCodes:(NSArray<NSNumber *> *)keyCodes
                                         doubleTap:(NSNumber *)doubleTap {
    NSMutableArray<iTermShortcut *> *shortcuts = [NSMutableArray array];
    for (NSNumber *keyCode in keyCodes) {
        [shortcuts addObject:[self shortcutWithKeyCode:keyCode.unsignedIntegerValue]];
    }
    HotKeySiblingTestHotKey *hotKey =
        [[HotKeySiblingTestHotKey alloc] initWithShortcuts:shortcuts
                                     hasModifierActivation:doubleTap != nil
                                        modifierActivation:doubleTap.unsignedIntegerValue
                                                   profile:@{ KEY_GUID: [[NSUUID UUID] UUIDString] }];
    hotKey.standIn = [[HotKeySiblingStandInWindowController alloc] init];
    [_controller addHotKey:hotKey];
    return hotKey;
}

- (NSArray *)siblingsOf:(HotKeySiblingTestHotKey *)hotKey {
    return [_controller siblingWindowControllersOf:(id)hotKey.standIn];
}

#pragma mark Hotkeys that differ

- (void)testDifferentDoubleTapsAreNotSiblings {
    HotKeySiblingTestHotKey *control = [self addHotKeyWithKeyCodes:@[] doubleTap:@(iTermHotKeyModifierActivationControl)];
    HotKeySiblingTestHotKey *option = [self addHotKeyWithKeyCodes:@[] doubleTap:@(iTermHotKeyModifierActivationOption)];

    XCTAssertEqualObjects([self siblingsOf:control], @[ control.standIn ]);
    XCTAssertEqualObjects([self siblingsOf:option], @[ option.standIn ]);
}

- (void)testWindowBeingBornIsNotASiblingOfADifferentDoubleTap {
    HotKeySiblingTestHotKey *control = [self addHotKeyWithKeyCodes:@[] doubleTap:@(iTermHotKeyModifierActivationControl)];
    HotKeySiblingTestHotKey *option = [self addHotKeyWithKeyCodes:@[] doubleTap:@(iTermHotKeyModifierActivationOption)];
    option.isBeingBorn = YES;

    XCTAssertEqualObjects([self siblingsOf:control], @[ control.standIn ]);
    XCTAssertEqualObjects([self siblingsOf:option], @[ option.standIn ]);
}

// Clearing the hotkey in a profile's settings while its window exists leaves it with neither a key
// combination nor a double tap. Its window must still be in its own result, because a window that
// loses the keyboard is hidden through this list.
- (void)testHotKeyWithNeitherKeyNorDoubleTapIsOnlyItsOwnSibling {
    HotKeySiblingTestHotKey *cleared = [self addHotKeyWithKeyCodes:@[] doubleTap:nil];
    HotKeySiblingTestHotKey *otherCleared = [self addHotKeyWithKeyCodes:@[] doubleTap:nil];
    HotKeySiblingTestHotKey *control = [self addHotKeyWithKeyCodes:@[] doubleTap:@(iTermHotKeyModifierActivationControl)];

    XCTAssertEqualObjects([self siblingsOf:cleared], @[ cleared.standIn ]);
    XCTAssertEqualObjects([self siblingsOf:otherCleared], @[ otherCleared.standIn ]);
    XCTAssertEqualObjects([self siblingsOf:control], @[ control.standIn ]);
}

- (void)testDifferentKeysAreNotSiblings {
    HotKeySiblingTestHotKey *f1 = [self addHotKeyWithKeyCodes:@[ @(kVK_F1) ] doubleTap:nil];
    HotKeySiblingTestHotKey *f2 = [self addHotKeyWithKeyCodes:@[ @(kVK_F2) ] doubleTap:nil];
    HotKeySiblingTestHotKey *control = [self addHotKeyWithKeyCodes:@[] doubleTap:@(iTermHotKeyModifierActivationControl)];

    XCTAssertEqualObjects([self siblingsOf:f1], @[ f1.standIn ]);
    XCTAssertEqualObjects([self siblingsOf:f2], @[ f2.standIn ]);
    XCTAssertEqualObjects([self siblingsOf:control], @[ control.standIn ]);
}

#pragma mark Hotkeys that match

- (void)testSameDoubleTapMakesSiblings {
    HotKeySiblingTestHotKey *first = [self addHotKeyWithKeyCodes:@[] doubleTap:@(iTermHotKeyModifierActivationControl)];
    HotKeySiblingTestHotKey *second = [self addHotKeyWithKeyCodes:@[] doubleTap:@(iTermHotKeyModifierActivationControl)];
    HotKeySiblingTestHotKey *withKey = [self addHotKeyWithKeyCodes:@[ @(kVK_F1) ] doubleTap:@(iTermHotKeyModifierActivationControl)];
    NSArray *all = @[ first.standIn, second.standIn, withKey.standIn ];

    XCTAssertEqualObjects([self siblingsOf:first], all);
    XCTAssertEqualObjects([self siblingsOf:withKey], all);

    second.isBeingBorn = YES;
    XCTAssertEqualObjects([self siblingsOf:first], all);
    XCTAssertEqualObjects([self siblingsOf:second], all);
}

- (void)testSameKeyMakesSiblingsWhateverTheDoubleTap {
    HotKeySiblingTestHotKey *keyOnly = [self addHotKeyWithKeyCodes:@[ @(kVK_F1) ] doubleTap:nil];
    HotKeySiblingTestHotKey *control = [self addHotKeyWithKeyCodes:@[ @(kVK_F1) ] doubleTap:@(iTermHotKeyModifierActivationControl)];
    HotKeySiblingTestHotKey *option = [self addHotKeyWithKeyCodes:@[ @(kVK_F1) ] doubleTap:@(iTermHotKeyModifierActivationOption)];
    NSArray *all = @[ keyOnly.standIn, control.standIn, option.standIn ];

    XCTAssertEqualObjects([self siblingsOf:keyOnly], all);
    XCTAssertEqualObjects([self siblingsOf:control], all);
    XCTAssertEqualObjects([self siblingsOf:option], all);
}

// One profile has the hotkey F1 and the additional hotkey F5, and another has F2 and F5. Pressing F5
// opens both windows, so they are siblings although their other hotkeys differ. A third window whose
// only hotkey is F3 shares nothing with them.
- (void)testOneSharedKeyAmongSeveralMakesSiblings {
    HotKeySiblingTestHotKey *f1AndF5 = [self addHotKeyWithKeyCodes:@[ @(kVK_F1), @(kVK_F5) ] doubleTap:nil];
    HotKeySiblingTestHotKey *f2AndF5 = [self addHotKeyWithKeyCodes:@[ @(kVK_F2), @(kVK_F5) ] doubleTap:nil];
    HotKeySiblingTestHotKey *f3 = [self addHotKeyWithKeyCodes:@[ @(kVK_F3) ] doubleTap:nil];
    NSArray *sharingF5 = @[ f1AndF5.standIn, f2AndF5.standIn ];

    XCTAssertEqualObjects([self siblingsOf:f1AndF5], sharingF5);
    XCTAssertEqualObjects([self siblingsOf:f2AndF5], sharingF5);
    XCTAssertEqualObjects([self siblingsOf:f3], @[ f3.standIn ]);

    f2AndF5.isBeingBorn = YES;
    XCTAssertEqualObjects([self siblingsOf:f1AndF5], sharingF5);
    XCTAssertEqualObjects([self siblingsOf:f2AndF5], sharingF5);
}

// The order in which a profile lists its hotkeys does not matter.
- (void)testSameKeysInOppositeOrderMakeSiblings {
    HotKeySiblingTestHotKey *f1ThenF5 = [self addHotKeyWithKeyCodes:@[ @(kVK_F1), @(kVK_F5) ] doubleTap:nil];
    HotKeySiblingTestHotKey *f5ThenF1 = [self addHotKeyWithKeyCodes:@[ @(kVK_F5), @(kVK_F1) ] doubleTap:nil];
    NSArray *both = @[ f1ThenF5.standIn, f5ThenF1.standIn ];

    XCTAssertEqualObjects([self siblingsOf:f1ThenF5], both);
    XCTAssertEqualObjects([self siblingsOf:f5ThenF1], both);
}

#pragma mark Windows without a hotkey

- (void)testWindowWithoutAHotKeyHasNoSiblings {
    [self addHotKeyWithKeyCodes:@[] doubleTap:@(iTermHotKeyModifierActivationControl)];
    [self addHotKeyWithKeyCodes:@[] doubleTap:nil];
    [self addHotKeyWithKeyCodes:@[ @(kVK_F1) ] doubleTap:nil];
    HotKeySiblingStandInWindowController *ordinary = [[HotKeySiblingStandInWindowController alloc] init];

    XCTAssertEqualObjects([_controller siblingWindowControllersOf:(id)ordinary], @[]);
    XCTAssertEqualObjects([_controller siblingWindowControllersOf:nil], @[]);
}

@end
