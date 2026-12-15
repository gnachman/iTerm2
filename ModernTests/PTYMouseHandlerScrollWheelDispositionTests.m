//
//  PTYMouseHandlerScrollWheelDispositionTests.m
//  ModernTests
//
//  Tests for -[PTYMouseHandler scrollWheelDispositionForEvent:at:], which
//  decides what a scroll wheel event does while the alternate screen is
//  shown: scroll the view or report the event (the default), send arrow keys
//  or a custom string to the program, or be discarded.
//
//  With “Scroll wheel sends arrow keys when in alternate screen mode” off, a
//  mostly vertical scroll must do one of two things. If either advanced
//  setting “Scroll wheel up/down sends the specified text when in alternate
//  screen mode” is set, the scroll sends that text. Otherwise the scroll is
//  handled normally and is shown to iTermAltScreenMouseScrollInferrer, which
//  notices a scroll followed by an arrow key and makes the session offer to
//  turn on arrow keys for the scroll wheel. A mostly horizontal scroll with
//  the feature off is always handled normally.
//
//  The handler talks to a fake delegate that answers the questions the
//  disposition asks and records what it is told; every other delegate
//  method returns zero. Events are real NSEvents made from given values, so
//  nothing is put on screen and nothing depends on the machine's settings.
//  The two custom string settings are written to the user defaults for the
//  length of each test and restored afterward.
//

#import <XCTest/XCTest.h>

#import <Carbon/Carbon.h>
#import <objc/runtime.h>

#import "iTermAdvancedSettingsModel.h"
#import "iTermMouseReportingFrustrationDetector.h"
#import "iTermSelectionScrollHelper.h"
#import "iTermUserDefaults.h"
#import "PTYMouseHandler.h"
#import "ThreeFingerTapGestureRecognizer.h"
#import "PTYTextView.h"

// The values of the iTermScrollWheelDisposition enum declared in
// PTYMouseHandler.m, in declaration order.
static const NSUInteger ScrollDispositionDefault = 0;
static const NSUInteger ScrollDispositionSendData = 1;
static const NSUInteger ScrollDispositionDiscard = 2;

static NSString *const ScrollDispositionUpStringKey = @"AlternateMouseScrollStringForUp";
static NSString *const ScrollDispositionDownStringKey = @"AlternateMouseScrollStringForDown";
static NSString *const ScrollDispositionArrowKeysKey = @"AlternateMouseScroll";

@interface PTYMouseHandler (ScrollWheelDispositionTesting)
- (NSUInteger)scrollWheelDispositionForEvent:(NSEvent *)event at:(NSPoint)point;
@end

#pragma mark - Fake delegate

static struct objc_method_description ScrollDispositionFindMethod(Protocol *proto, SEL sel) {
    struct objc_method_description d = protocol_getMethodDescription(proto, sel, YES, YES);
    if (d.name != NULL) {
        return d;
    }
    return protocol_getMethodDescription(proto, sel, NO, YES);
}

// Stands in for the PTYTextView that owns a PTYMouseHandler. The methods
// below answer the questions the scroll wheel disposition asks. Any other
// method of PTYMouseHandlerDelegate is forwarded to a no-op that returns
// zero, using the type encoding the protocol declares.
@interface ScrollDispositionFakeMouseDelegate : NSObject
@property (nonatomic) BOOL showingAlternateScreen;
@property (nonatomic) BOOL alternateScroll;
@property (nonatomic) BOOL verticalOnly;
@property (nonatomic) BOOL reportingAllowed;
@property (nonatomic) MouseMode mouseMode;
@property (nonatomic) CGFloat accumulatedDelta;
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *inferredIntents;
@property (nonatomic, readonly) NSMutableArray<NSString *> *sentStrings;
@property (nonatomic, readonly) NSMutableArray<NSDictionary *> *stringRequests;
@end

@implementation ScrollDispositionFakeMouseDelegate

- (instancetype)init {
    self = [super init];
    if (self) {
        _showingAlternateScreen = YES;
        _mouseMode = MOUSE_REPORTING_NONE;
        _accumulatedDelta = 2;
        _inferredIntents = [NSMutableArray array];
        _sentStrings = [NSMutableArray array];
        _stringRequests = [NSMutableArray array];
    }
    return self;
}

- (BOOL)respondsToSelector:(SEL)aSelector {
    if ([super respondsToSelector:aSelector]) {
        return YES;
    }
    return ScrollDispositionFindMethod(@protocol(PTYMouseHandlerDelegate), aSelector).name != NULL;
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    NSMethodSignature *signature = [super methodSignatureForSelector:aSelector];
    if (signature) {
        return signature;
    }
    struct objc_method_description d =
        ScrollDispositionFindMethod(@protocol(PTYMouseHandlerDelegate), aSelector);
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

- (BOOL)mouseHandler:(PTYMouseHandler *)handler viewCoordIsReportable:(NSPoint)coord {
    return YES;
}

- (BOOL)mouseHandlerShowingAlternateScreen:(PTYMouseHandler *)mouseHandler {
    return self.showingAlternateScreen;
}

- (BOOL)mouseHandlerCanWriteToTTY:(PTYMouseHandler *)handler {
    return YES;
}

- (BOOL)mouseHandlerReportingAllowed:(PTYMouseHandler *)handler {
    return self.reportingAllowed;
}

- (BOOL)mouseHandlerShouldReportClicksAndDrags:(PTYMouseHandler *)mouseHandler {
    return YES;
}

- (BOOL)mouseHandlerShouldReportScroll:(PTYMouseHandler *)mouseHandler {
    return YES;
}

- (BOOL)mouseHandlerViewHasFocus:(PTYMouseHandler *)handler {
    return YES;
}

- (MouseMode)mouseHandlerMouseMode:(PTYMouseHandler *)handler {
    return self.mouseMode;
}

- (BOOL)mouseHandlerAlternateScrollModeIsEnabled:(PTYMouseHandler *)handler
                                    verticalOnly:(out BOOL *)verticalOnly {
    *verticalOnly = self.verticalOnly;
    return self.alternateScroll;
}

- (void)mouseHandlerDidInferScrollingIntent:(PTYMouseHandler *)handler trying:(BOOL)trying {
    [self.inferredIntents addObject:@(trying)];
}

- (CGFloat)mouseHandler:(PTYMouseHandler *)mouseHandler accumulateScrollFromEvent:(NSEvent *)event {
    return self.accumulatedDelta;
}

- (NSString *)mouseHandler:(PTYMouseHandler *)mouseHandler
        stringForUpOrRight:(BOOL)upOrRight
                  vertical:(BOOL)vertical
                     flags:(NSEventModifierFlags)flags
                    latin1:(out BOOL *)forceLatin1 {
    [self.stringRequests addObject:@{ @"upOrRight": @(upOrRight), @"vertical": @(vertical) }];
    *forceLatin1 = NO;
    return @"CUSTOM";
}

- (void)mouseHandler:(PTYMouseHandler *)handler
          sendString:(NSString *)stringToSend
              latin1:(BOOL)forceLatin1 {
    [self.sentStrings addObject:stringToSend];
}

@end

#pragma mark - Inert collaborator

// Stands in for a collaborator of the handler that the scroll wheel paths do
// not use. It answers every method of one protocol with zero, so a call that
// does reach it changes nothing instead of raising.
@interface ScrollDispositionInertCollaborator : NSObject
- (instancetype)initWithProtocol:(Protocol *)protocol;
@end

@implementation ScrollDispositionInertCollaborator {
    Protocol *_protocol;
}

- (instancetype)initWithProtocol:(Protocol *)protocol {
    self = [super init];
    if (self) {
        _protocol = protocol;
    }
    return self;
}

- (BOOL)respondsToSelector:(SEL)aSelector {
    if ([super respondsToSelector:aSelector]) {
        return YES;
    }
    return ScrollDispositionFindMethod(_protocol, aSelector).name != NULL;
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    NSMethodSignature *signature = [super methodSignatureForSelector:aSelector];
    if (signature) {
        return signature;
    }
    struct objc_method_description d = ScrollDispositionFindMethod(_protocol, aSelector);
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

@end

#pragma mark - Tests

@interface PTYMouseHandlerScrollWheelDispositionTests : XCTestCase
@end

@implementation PTYMouseHandlerScrollWheelDispositionTests {
    ScrollDispositionFakeMouseDelegate *_delegate;
    PTYMouseHandler *_handler;
    // The handler's collaborators. The handler keeps the two delegates in
    // weak or unretained references and the tap recognizer keeps its target
    // unretained, so the test holds all of them for the handler's lifetime.
    NSView *_tapTarget;
    ThreeFingerTapGestureRecognizer *_tapRecognizer;
    ScrollDispositionInertCollaborator *_pointerControllerDelegate;
    ScrollDispositionInertCollaborator *_frustrationDetectorDelegate;
    id _savedUpString;
    id _savedDownString;
    id _savedArrowKeys;
}

- (void)setUp {
    [super setUp];
    NSUserDefaults *defaults = [iTermUserDefaults userDefaults];
    _savedUpString = [defaults objectForKey:ScrollDispositionUpStringKey];
    _savedDownString = [defaults objectForKey:ScrollDispositionDownStringKey];
    _savedArrowKeys = [defaults objectForKey:ScrollDispositionArrowKeysKey];
    [self setUpString:@"" downString:@""];

    _delegate = [[ScrollDispositionFakeMouseDelegate alloc] init];
    // The handler's collaborators are not used by the scroll wheel paths
    // under test, but the initializer requires each of them. PointerController
    // declares its delegate protocol in Swift, which this target cannot
    // import, so the protocol is found by its Objective-C name.
    Protocol *pointerControllerDelegateProtocol = NSProtocolFromString(@"PointerControllerDelegate");
    XCTAssertNotNil(pointerControllerDelegateProtocol);
    _tapTarget = [[NSView alloc] initWithFrame:NSZeroRect];
    _tapRecognizer = [[ThreeFingerTapGestureRecognizer alloc] initWithTarget:_tapTarget
                                                                    selector:@selector(description)];
    _pointerControllerDelegate =
        [[ScrollDispositionInertCollaborator alloc] initWithProtocol:pointerControllerDelegateProtocol];
    _frustrationDetectorDelegate =
        [[ScrollDispositionInertCollaborator alloc] initWithProtocol:@protocol(iTermMouseReportingFrustrationDetectorDelegate)];
    _handler = [[PTYMouseHandler alloc] initWithSelectionScrollHelper:[[iTermSelectionScrollHelper alloc] init]
                                      threeFingerTapGestureRecognizer:_tapRecognizer
                                            pointerControllerDelegate:(id<PointerControllerDelegate>)_pointerControllerDelegate
                            mouseReportingFrustrationDetectorDelegate:(id<iTermMouseReportingFrustrationDetectorDelegate>)_frustrationDetectorDelegate];
    _handler.mouseDelegate = (id<PTYMouseHandlerDelegate>)_delegate;
}

- (void)tearDown {
    NSUserDefaults *defaults = [iTermUserDefaults userDefaults];
    [self restoreObject:_savedUpString forKey:ScrollDispositionUpStringKey in:defaults];
    [self restoreObject:_savedDownString forKey:ScrollDispositionDownStringKey in:defaults];
    [self restoreObject:_savedArrowKeys forKey:ScrollDispositionArrowKeysKey in:defaults];
    [iTermAdvancedSettingsModel loadAdvancedSettingsFromUserDefaults];
    _handler = nil;
    [_tapRecognizer disconnectTarget];
    _tapRecognizer = nil;
    _tapTarget = nil;
    _pointerControllerDelegate = nil;
    _frustrationDetectorDelegate = nil;
    _delegate = nil;
    [super tearDown];
}

- (void)restoreObject:(id)object forKey:(NSString *)key in:(NSUserDefaults *)defaults {
    if (object) {
        [defaults setObject:object forKey:key];
    } else {
        [defaults removeObjectForKey:key];
    }
}

- (void)setUpString:(NSString *)up downString:(NSString *)down {
    NSUserDefaults *defaults = [iTermUserDefaults userDefaults];
    [defaults setObject:up forKey:ScrollDispositionUpStringKey];
    [defaults setObject:down forKey:ScrollDispositionDownStringKey];
    [iTermAdvancedSettingsModel loadAdvancedSettingsFromUserDefaults];
    XCTAssertEqualObjects([iTermAdvancedSettingsModel alternateMouseScrollStringForUp], up);
    XCTAssertEqualObjects([iTermAdvancedSettingsModel alternateMouseScrollStringForDown], down);
}

// A scroll wheel event with the given pixel deltas, positive dy meaning up,
// with no modifier keys and no gesture or momentum phase.
- (NSEvent *)scrollEventWithDeltaY:(int32_t)dy deltaX:(int32_t)dx flags:(CGEventFlags)flags {
    CGEventRef cgEvent = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitPixel, 2, dy, dx, 0);
    CGEventSetFlags(cgEvent, flags);
    NSEvent *event = [NSEvent eventWithCGEvent:cgEvent];
    CFRelease(cgEvent);
    XCTAssertEqual(event.type, NSEventTypeScrollWheel);
    return event;
}

- (NSEvent *)verticalScrollUp {
    NSEvent *event = [self scrollEventWithDeltaY:10 deltaX:0 flags:0];
    XCTAssertGreaterThan(event.scrollingDeltaY, 0);
    XCTAssertEqual(event.scrollingDeltaX, 0);
    return event;
}

// Mostly sideways, with a little upward motion, as a trackpad swipe makes.
- (NSEvent *)mostlyHorizontalScrollWithSomeUp {
    NSEvent *event = [self scrollEventWithDeltaY:3 deltaX:20 flags:0];
    XCTAssertGreaterThan(event.scrollingDeltaY, 0);
    XCTAssertGreaterThan(fabs(event.scrollingDeltaX), fabs(event.scrollingDeltaY));
    return event;
}

- (NSEvent *)upArrowKeyDown {
    NSString *characters = [NSString stringWithFormat:@"%C", (unichar)NSUpArrowFunctionKey];
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:NSEventModifierFlagNumericPad | NSEventModifierFlagFunction
                           timestamp:0
                        windowNumber:0
                             context:nil
                          characters:characters
         charactersIgnoringModifiers:characters
                           isARepeat:NO
                             keyCode:kVK_UpArrow];
}

- (NSUInteger)dispositionFor:(NSEvent *)event {
    return [_handler scrollWheelDispositionForEvent:event at:NSMakePoint(10, 10)];
}

#pragma mark Vertical scroll, arrow keys off

// With a custom string set, a vertical scroll sends data instead of
// scrolling the view.
- (void)testVerticalScrollWithArrowKeysOffAndUpStringSet_SendsData {
    [self setUpString:@"\\eU" downString:@""];
    XCTAssertEqual([self dispositionFor:[self verticalScrollUp]], ScrollDispositionSendData);
}

- (void)testVerticalScrollWithArrowKeysOffAndDownStringSet_SendsData {
    [self setUpString:@"" downString:@"\\eD"];
    XCTAssertEqual([self dispositionFor:[self verticalScrollUp]], ScrollDispositionSendData);
}

// Through the public entry point: the scroll asks the delegate for the
// vertical upward string and sends it once per line of accumulated delta,
// and the view does not scroll.
- (void)testScrollWheelWithArrowKeysOffAndCustomStringSendsItPerLine {
    [self setUpString:@"\\eU" downString:@"\\eD"];
    _delegate.accumulatedDelta = 2;
    const BOOL passOn = [_handler scrollWheel:[self verticalScrollUp] pointInView:NSMakePoint(10, 10)];
    XCTAssertFalse(passOn);
    NSArray *expectedRequests = @[ @{ @"upOrRight": @YES, @"vertical": @YES } ];
    XCTAssertEqualObjects(_delegate.stringRequests, expectedRequests);
    NSArray *expectedSent = @[ @"CUSTOM", @"CUSTOM" ];
    XCTAssertEqualObjects(_delegate.sentStrings, expectedSent);
}

// With no custom strings, a vertical scroll is handled normally and is
// shown to the inferrer, so a following up arrow is taken as an attempt to
// scroll, which leads to the offer to turn on arrow keys.
- (void)testVerticalScrollWithArrowKeysOffAndNoStringsReachesInferrer {
    XCTAssertEqual([self dispositionFor:[self verticalScrollUp]], ScrollDispositionDefault);
    XCTAssertEqualObjects(_delegate.inferredIntents, @[]);
    [_handler keyDown:[self upArrowKeyDown]];
    XCTAssertEqualObjects(_delegate.inferredIntents, @[ @YES ]);
}

// An up arrow with no scroll before it is not taken as an attempt to scroll.
- (void)testUpArrowWithoutScrollDoesNotInferIntent {
    [_handler keyDown:[self upArrowKeyDown]];
    XCTAssertEqualObjects(_delegate.inferredIntents, @[]);
}

// With no custom strings nothing is sent.
- (void)testScrollWheelWithArrowKeysOffAndNoStringsSendsNothing {
    XCTAssertEqual([self dispositionFor:[self verticalScrollUp]], ScrollDispositionDefault);
    XCTAssertEqualObjects(_delegate.sentStrings, @[]);
    XCTAssertEqualObjects(_delegate.stringRequests, @[]);
}

#pragma mark Leaving the alternate screen

// A program can leave the alternate screen without a key press, for example
// when it finishes. A scroll made in the program must then be forgotten, so
// that the up arrow pressed at the shell prompt to recall a command is not
// taken as an attempt to scroll.
- (void)testLeavingAlternateScreenForgetsAnEarlierScroll {
    XCTAssertEqual([self dispositionFor:[self verticalScrollUp]], ScrollDispositionDefault);
    [_handler softAlternateScreenModeDidChangeTo:NO];
    _delegate.showingAlternateScreen = NO;
    [_handler keyDown:[self upArrowKeyDown]];
    XCTAssertEqualObjects(_delegate.inferredIntents, @[]);
}

// If the offer is showing when the program leaves the alternate screen, the
// delegate is told that the user stopped trying, which removes the offer.
- (void)testLeavingAlternateScreenWithdrawsTheOffer {
    XCTAssertEqual([self dispositionFor:[self verticalScrollUp]], ScrollDispositionDefault);
    [_handler keyDown:[self upArrowKeyDown]];
    XCTAssertEqualObjects(_delegate.inferredIntents, @[ @YES ]);
    [_handler softAlternateScreenModeDidChangeTo:NO];
    NSArray *expected = @[ @YES, @NO ];
    XCTAssertEqualObjects(_delegate.inferredIntents, expected);
}

// Entering the alternate screen does not end an attempt to scroll that is
// in progress.
- (void)testEnteringAlternateScreenKeepsTheOffer {
    XCTAssertEqual([self dispositionFor:[self verticalScrollUp]], ScrollDispositionDefault);
    [_handler keyDown:[self upArrowKeyDown]];
    [_handler softAlternateScreenModeDidChangeTo:YES];
    XCTAssertEqualObjects(_delegate.inferredIntents, @[ @YES ]);
}

#pragma mark Horizontal scroll, arrow keys off

// A mostly horizontal scroll with the feature off scrolls normally even
// when a custom string is set; the custom strings are only for vertical
// scrolls.
- (void)testHorizontalScrollWithArrowKeysOffAndStringSet_IsDefault {
    [self setUpString:@"\\eU" downString:@"\\eD"];
    XCTAssertEqual([self dispositionFor:[self mostlyHorizontalScrollWithSomeUp]], ScrollDispositionDefault);
}

// A mostly horizontal scroll is not shown to the inferrer, so its small
// upward part does not make a following up arrow look like an attempt to
// scroll.
- (void)testHorizontalScrollWithArrowKeysOffDoesNotReachInferrer {
    XCTAssertEqual([self dispositionFor:[self mostlyHorizontalScrollWithSomeUp]], ScrollDispositionDefault);
    [_handler keyDown:[self upArrowKeyDown]];
    XCTAssertEqualObjects(_delegate.inferredIntents, @[]);
}

- (void)testHorizontalScrollWithArrowKeysOffAndVerticalOnly_IsDefault {
    [self setUpString:@"\\eU" downString:@"\\eD"];
    _delegate.verticalOnly = YES;
    XCTAssertEqual([self dispositionFor:[self mostlyHorizontalScrollWithSomeUp]], ScrollDispositionDefault);
}

#pragma mark Situations where the scroll is handled normally

- (void)testMainScreenIsDefault {
    [self setUpString:@"\\eU" downString:@"\\eD"];
    _delegate.showingAlternateScreen = NO;
    XCTAssertEqual([self dispositionFor:[self verticalScrollUp]], ScrollDispositionDefault);
    [_handler keyDown:[self upArrowKeyDown]];
    XCTAssertEqualObjects(_delegate.inferredIntents, @[]);
}

- (void)testMouseReportingOnIsDefault {
    [self setUpString:@"\\eU" downString:@"\\eD"];
    _delegate.reportingAllowed = YES;
    _delegate.mouseMode = MOUSE_REPORTING_NORMAL;
    XCTAssertEqual([self dispositionFor:[self verticalScrollUp]], ScrollDispositionDefault);
}

- (void)testOptionHeldIsDefault {
    [self setUpString:@"\\eU" downString:@"\\eD"];
    NSEvent *event = [self scrollEventWithDeltaY:10 deltaX:0 flags:kCGEventFlagMaskAlternate];
    XCTAssertEqual([self dispositionFor:event], ScrollDispositionDefault);
}

#pragma mark Arrow keys on

- (void)testVerticalScrollWithArrowKeysOnSendsData {
    _delegate.alternateScroll = YES;
    XCTAssertEqual([self dispositionFor:[self verticalScrollUp]], ScrollDispositionSendData);
}

- (void)testHorizontalScrollWithArrowKeysOnSendsData {
    _delegate.alternateScroll = YES;
    XCTAssertEqual([self dispositionFor:[self mostlyHorizontalScrollWithSomeUp]], ScrollDispositionSendData);
}

- (void)testHorizontalScrollWithArrowKeysOnVerticalOnlyIsDiscarded {
    _delegate.alternateScroll = YES;
    _delegate.verticalOnly = YES;
    XCTAssertEqual([self dispositionFor:[self mostlyHorizontalScrollWithSomeUp]], ScrollDispositionDiscard);
}

#pragma mark The strings PTYTextView sends

// With arrow keys off, PTYTextView answers a vertical scroll with the custom
// string for its direction, with Vim escapes expanded.
- (void)testTextViewSendsCustomStringsForVerticalScrolls {
    [[iTermUserDefaults userDefaults] setBool:NO forKey:ScrollDispositionArrowKeysKey];
    [self setUpString:@"\\eU" downString:@"\\eD"];
    XCTAssertFalse([iTermAdvancedSettingsModel alternateMouseScroll]);
    PTYTextView *textView = [[PTYTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    // PTYTextView adopts PTYMouseHandlerDelegate in a header that this test
    // target cannot import.
    id<PTYMouseHandlerDelegate> delegate = (id<PTYMouseHandlerDelegate>)textView;
    XCTAssertTrue([textView conformsToProtocol:@protocol(PTYMouseHandlerDelegate)]);
    BOOL latin1 = YES;
    NSString *up = [delegate mouseHandler:_handler stringForUpOrRight:YES vertical:YES flags:0 latin1:&latin1];
    XCTAssertEqualObjects(up, @"\033U");
    XCTAssertFalse(latin1);
    NSString *down = [delegate mouseHandler:_handler stringForUpOrRight:NO vertical:YES flags:0 latin1:&latin1];
    XCTAssertEqualObjects(down, @"\033D");
}

@end
