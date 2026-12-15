//
//  PTYTextViewAlternateScrollVerticalOnlyTests.m
//  ModernTests
//
//  PTYTextView tells its mouse handler whether the scroll wheel sends arrow
//  keys in the alternate screen, and whether only vertical scrolls count.
//  Arrow keys are on when the advanced setting “Scroll wheel sends arrow keys
//  when in alternate screen mode” is on, when the profile turns them on
//  automatically, or when the program asks for them. Whichever turned them
//  on, the profile's “Restrict alternate mouse scroll to vertical scrolling”
//  decides whether a horizontal scroll sends left and right arrows.
//
//  The text view's delegate is a fake that answers the profile's question and
//  returns zero for every other method. The advanced setting is written to
//  the user defaults for the length of each test and restored afterward.
//

#import <XCTest/XCTest.h>

#import <objc/runtime.h>

#import "iTermAdvancedSettingsModel.h"
#import "iTermUserDefaults.h"
#import "PTYMouseHandler.h"
#import "PTYTextView.h"

static NSString *const VerticalOnlyArrowKeysKey = @"AlternateMouseScroll";

static struct objc_method_description VerticalOnlyFindMethod(Protocol *proto, SEL sel) {
    struct objc_method_description d = protocol_getMethodDescription(proto, sel, YES, YES);
    if (d.name != NULL) {
        return d;
    }
    return protocol_getMethodDescription(proto, sel, NO, YES);
}

// Stands in for the PTYSession that is a PTYTextView's delegate. It answers
// the profile's alternate mouse scroll settings; any other method of
// PTYTextViewDelegate returns zero.
@interface VerticalOnlyFakeTextViewDelegate : NSObject
@property (nonatomic) BOOL profileEnablesAlternateScroll;
@property (nonatomic) BOOL profileRestrictsToVertical;
@end

@implementation VerticalOnlyFakeTextViewDelegate

- (BOOL)respondsToSelector:(SEL)aSelector {
    if ([super respondsToSelector:aSelector]) {
        return YES;
    }
    return VerticalOnlyFindMethod(@protocol(PTYTextViewDelegate), aSelector).name != NULL;
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    NSMethodSignature *signature = [super methodSignatureForSelector:aSelector];
    if (signature) {
        return signature;
    }
    struct objc_method_description d =
        VerticalOnlyFindMethod(@protocol(PTYTextViewDelegate), aSelector);
    if (d.types != NULL) {
        return [NSMethodSignature signatureWithObjCTypes:d.types];
    }
    return nil;
}

- (void)forwardInvocation:(NSInvocation *)invocation {
    const NSUInteger length = invocation.methodSignature.methodReturnLength;
    if (length > 0) {
        void *buffer = calloc(1, length);
        [invocation setReturnValue:buffer];
        free(buffer);
    }
}

- (BOOL)textViewAlternateMouseScroll:(out BOOL *)verticalOnly {
    *verticalOnly = self.profileRestrictsToVertical;
    return self.profileEnablesAlternateScroll;
}

@end

@interface PTYTextViewAlternateScrollVerticalOnlyTests : XCTestCase
@end

@implementation PTYTextViewAlternateScrollVerticalOnlyTests {
    VerticalOnlyFakeTextViewDelegate *_delegate;
    PTYTextView *_textView;
    id _savedArrowKeys;
}

- (void)setUp {
    [super setUp];
    _savedArrowKeys = [[iTermUserDefaults userDefaults] objectForKey:VerticalOnlyArrowKeysKey];
    _delegate = [[VerticalOnlyFakeTextViewDelegate alloc] init];
    _textView = [[PTYTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    _textView.delegate = (id<PTYTextViewDelegate>)_delegate;
}

- (void)tearDown {
    NSUserDefaults *defaults = [iTermUserDefaults userDefaults];
    if (_savedArrowKeys) {
        [defaults setObject:_savedArrowKeys forKey:VerticalOnlyArrowKeysKey];
    } else {
        [defaults removeObjectForKey:VerticalOnlyArrowKeysKey];
    }
    [iTermAdvancedSettingsModel loadAdvancedSettingsFromUserDefaults];
    _textView.delegate = nil;
    _textView = nil;
    _delegate = nil;
    [super tearDown];
}

- (void)setArrowKeysAdvancedSetting:(BOOL)on {
    [[iTermUserDefaults userDefaults] setBool:on forKey:VerticalOnlyArrowKeysKey];
    [iTermAdvancedSettingsModel loadAdvancedSettingsFromUserDefaults];
    XCTAssertEqual([iTermAdvancedSettingsModel alternateMouseScroll], on);
}

// Asks the text view, as its mouse handler does, and returns whether arrow
// keys are on, with the vertical-only answer in *verticalOnly. The answer
// starts as the opposite of `initial` so that a value left unwritten shows.
- (BOOL)askWithInitialVerticalOnly:(BOOL)initial verticalOnly:(BOOL *)verticalOnly {
    // PTYTextView adopts PTYMouseHandlerDelegate in a header that this test
    // target cannot import.
    id<PTYMouseHandlerDelegate> mouseDelegate = (id<PTYMouseHandlerDelegate>)_textView;
    XCTAssertTrue([_textView conformsToProtocol:@protocol(PTYMouseHandlerDelegate)]);
    *verticalOnly = initial;
    // The text view's own mouse handler is the one that asks in the app. The
    // handler is private to the text view, so it is read by key.
    PTYMouseHandler *handler = [_textView valueForKey:@"mouseHandler"];
    XCTAssertNotNil(handler);
    return [mouseDelegate mouseHandlerAlternateScrollModeIsEnabled:handler verticalOnly:verticalOnly];
}

// With the advanced setting on, the profile's restriction still holds, so a
// horizontal scroll does not send left and right arrows.
- (void)testAdvancedSettingKeepsTheProfilesVerticalOnlyRestriction {
    [self setArrowKeysAdvancedSetting:YES];
    _delegate.profileRestrictsToVertical = YES;
    BOOL verticalOnly = NO;
    XCTAssertTrue([self askWithInitialVerticalOnly:NO verticalOnly:&verticalOnly]);
    XCTAssertTrue(verticalOnly);
}

// With the advanced setting on and no restriction in the profile, horizontal
// scrolls count.
- (void)testAdvancedSettingWithoutRestrictionAllowsHorizontalScrolls {
    [self setArrowKeysAdvancedSetting:YES];
    _delegate.profileRestrictsToVertical = NO;
    BOOL verticalOnly = YES;
    XCTAssertTrue([self askWithInitialVerticalOnly:YES verticalOnly:&verticalOnly]);
    XCTAssertFalse(verticalOnly);
}

// With the advanced setting off, the profile turns arrow keys on and its
// restriction holds.
- (void)testProfileEnabledArrowKeysKeepTheRestriction {
    [self setArrowKeysAdvancedSetting:NO];
    _delegate.profileEnablesAlternateScroll = YES;
    _delegate.profileRestrictsToVertical = YES;
    BOOL verticalOnly = NO;
    XCTAssertTrue([self askWithInitialVerticalOnly:NO verticalOnly:&verticalOnly]);
    XCTAssertTrue(verticalOnly);
}

@end
