//
//  PTYTextViewKeyEquivalentDeliveryTests.m
//  ModernTests
//
//  AppKit offers a key press to -[PTYTextView performKeyEquivalent:] before
//  -keyDown:. The text view takes every key without Command there, so for
//  those keys -keyDown: is never called by AppKit. Whichever way a key press
//  arrives, it must reach the terminal exactly once. A key taken as a key
//  equivalent must also reach the inferrer that notices a scroll in the
//  alternate screen followed by an arrow key and makes the session offer to
//  let the scroll wheel send arrow keys, and nothing else that -keyDown:
//  informs: web Quick Look, the accessibility selected range and the detector
//  of frustration with mouse reporting hear only about key presses that
//  arrive at -keyDown:.
//
//  The text view is real and sits in a window that is never shown, as its
//  first responder. Its key mapper is the standard one. Its delegate is a
//  fake that accepts key presses, records each key event and each string of
//  typed text the text view sends to the terminal and each offer, says
//  whether a key is bound to an action, and returns zero for every other
//  method. Its data source is nil. Some tests replace the web Quick Look
//  coordinator or the inferrer with a recorder that notes each message.
//

#import <XCTest/XCTest.h>

#import <Carbon/Carbon.h>
#import <objc/runtime.h>

#import "iTermKeyboardHandler.h"
#import "iTermStandardKeyMapper.h"
#import "PTYTextView.h"

static struct objc_method_description KeyEquivalentDeliveryFindMethod(Protocol *proto, SEL sel) {
    struct objc_method_description d = protocol_getMethodDescription(proto, sel, YES, YES);
    if (d.name != NULL) {
        return d;
    }
    return protocol_getMethodDescription(proto, sel, NO, YES);
}

// Stands in for the PTYSession that is a PTYTextView's delegate. The methods
// below accept key presses and record what the text view sends; any other
// method of PTYTextViewDelegate returns zero.
@interface KeyEquivalentDeliveryFakeTextViewDelegate : NSObject
@property (nonatomic, readonly) NSMutableArray<NSEvent *> *keysSentToTerminal;
// Text that went through the text input system, as a typed letter does.
@property (nonatomic, readonly) NSMutableArray<NSString *> *textSentToTerminal;
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *scrollWheelOffers;
// Key codes that are bound to an action, as a key binding in the profile
// would be. The keyboard handler sends such a key straight to the delegate.
@property (nonatomic, copy) NSSet<NSNumber *> *keyCodesWithActions;
@end

@implementation KeyEquivalentDeliveryFakeTextViewDelegate

- (instancetype)init {
    self = [super init];
    if (self) {
        _keysSentToTerminal = [NSMutableArray array];
        _textSentToTerminal = [NSMutableArray array];
        _scrollWheelOffers = [NSMutableArray array];
        _keyCodesWithActions = [NSSet set];
    }
    return self;
}

- (BOOL)respondsToSelector:(SEL)aSelector {
    if ([super respondsToSelector:aSelector]) {
        return YES;
    }
    return KeyEquivalentDeliveryFindMethod(@protocol(PTYTextViewDelegate), aSelector).name != NULL;
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    NSMethodSignature *signature = [super methodSignatureForSelector:aSelector];
    if (signature) {
        return signature;
    }
    struct objc_method_description d =
        KeyEquivalentDeliveryFindMethod(@protocol(PTYTextViewDelegate), aSelector);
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

- (BOOL)textViewShouldAcceptKeyDownEvent:(NSEvent *)event {
    return YES;
}

- (BOOL)hasActionableKeyMappingForEvent:(NSEvent *)event {
    return [self.keyCodesWithActions containsObject:@(event.keyCode)];
}

- (void)keyDown:(NSEvent *)event {
    [self.keysSentToTerminal addObject:event];
}

- (void)insertText:(NSString *)string {
    [self.textSentToTerminal addObject:string];
}

- (void)textViewThinksUserIsTryingToSendArrowKeysWithScrollWheel:(BOOL)trying {
    [self.scrollWheelOffers addObject:@(trying)];
}

@end

// Stands in for an object of another class and records the name of every
// method of that class sent to it, returning zero from each. Before recording
// a message it calls the optional block, so a test can note the state of the
// world at the moment the message arrived.
@interface KeyEquivalentDeliveryRecorder : NSObject
@property (nonatomic, readonly) NSMutableArray<NSString *> *messages;
@property (nonatomic, copy) void (^willRecord)(NSString *message);
- (instancetype)initImitatingClass:(Class)imitatedClass;
// Returns how many times the named method has been sent to the recorder.
- (NSUInteger)countOfMessage:(NSString *)message;
@end

@implementation KeyEquivalentDeliveryRecorder {
    Class _imitatedClass;
}

- (instancetype)initImitatingClass:(Class)imitatedClass {
    self = [super init];
    if (self) {
        _imitatedClass = imitatedClass;
        _messages = [NSMutableArray array];
    }
    return self;
}

- (BOOL)respondsToSelector:(SEL)aSelector {
    return [super respondsToSelector:aSelector] || [_imitatedClass instancesRespondToSelector:aSelector];
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    return [super methodSignatureForSelector:aSelector] ?: [_imitatedClass instanceMethodSignatureForSelector:aSelector];
}

- (void)forwardInvocation:(NSInvocation *)invocation {
    NSString *message = NSStringFromSelector(invocation.selector);
    if (self.willRecord) {
        self.willRecord(message);
    }
    [self.messages addObject:message];
    const NSUInteger length = invocation.methodSignature.methodReturnLength;
    if (length > 0) {
        void *buffer = calloc(1, length);
        [invocation setReturnValue:buffer];
        free(buffer);
    }
}

- (NSUInteger)countOfMessage:(NSString *)message {
    return [[self.messages indexesOfObjectsPassingTest:^BOOL(NSString *obj, NSUInteger idx, BOOL *stop) {
        return [obj isEqualToString:message];
    }] count];
}

@end

@interface PTYTextViewKeyEquivalentDeliveryTests : XCTestCase
@end

// The value of the frustration detector's state that means the user released
// the mouse after a drag that was reported to the program. Any key press other
// than Command-C returns the detector to its ground state, zero.
static const NSUInteger KeyEquivalentDeliveryFrustrationDetectorStatePrimed = 4;

@implementation PTYTextViewKeyEquivalentDeliveryTests {
    KeyEquivalentDeliveryFakeTextViewDelegate *_delegate;
    PTYTextView *_textView;
    NSWindow *_window;
    KeyEquivalentDeliveryRecorder *_webQuickLook;
}

- (void)setUp {
    [super setUp];
    _delegate = [[KeyEquivalentDeliveryFakeTextViewDelegate alloc] init];
    _textView = [[PTYTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    _textView.delegate = (id<PTYTextViewDelegate>)_delegate;
    _textView.keyboardHandler.keyMapper = [[iTermStandardKeyMapper alloc] init];

    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                          styleMask:NSWindowStyleMaskBorderless
                                            backing:NSBackingStoreBuffered
                                              defer:YES];
    _window.releasedWhenClosed = NO;
    [_window.contentView addSubview:_textView];
    XCTAssertTrue([_window makeFirstResponder:_textView]);
    XCTAssertEqual(_window.firstResponder, _textView);

    // The text view has no web Quick Look coordinator until a link preview is
    // shown, so a recorder takes its place to observe what it is told.
    Class coordinatorClass = NSClassFromString(@"iTermWebQuickLookCoordinator");
    XCTAssertNotNil(coordinatorClass);
    _webQuickLook = [[KeyEquivalentDeliveryRecorder alloc] initImitatingClass:coordinatorClass];
    [_textView setValue:_webQuickLook forKey:@"webQuickLook"];

    // These two start in the state that a key press arriving at -keyDown:
    // changes, so that a test can tell whether the key press reached them.
    [_textView setValue:@YES forKey:@"hasAccessibilitySelectedRange"];
    [[self mouseHandler] setValue:@(KeyEquivalentDeliveryFrustrationDetectorStatePrimed)
                           forKeyPath:@"mouseReportingFrustrationDetector.state"];
}

- (void)tearDown {
    // Handling a key press hides the pointer until the mouse moves. Show it
    // again so that the tests leave the pointer as they found it.
    [NSCursor setHiddenUntilMouseMoves:NO];
    [_window makeFirstResponder:nil];
    [_textView removeFromSuperview];
    [_window close];
    _window = nil;
    [_textView setValue:nil forKey:@"webQuickLook"];
    _textView.delegate = nil;
    _textView = nil;
    _delegate = nil;
    _webQuickLook = nil;
    [super tearDown];
}

- (id)mouseHandler {
    id mouseHandler = [_textView valueForKey:@"mouseHandler"];
    XCTAssertNotNil(mouseHandler);
    return mouseHandler;
}

- (BOOL)hasAccessibilitySelectedRange {
    return [[_textView valueForKey:@"hasAccessibilitySelectedRange"] boolValue];
}

- (NSUInteger)frustrationDetectorState {
    return [[[self mouseHandler] valueForKeyPath:@"mouseReportingFrustrationDetector.state"] unsignedIntegerValue];
}

// Replaces the mouse handler's inferrer with a recorder. Each time the
// recorder hears keyDown:, the number of key events sent to the terminal so
// far is added to the returned array.
- (NSMutableArray<NSNumber *> *)replaceInferrerWithRecorder:(KeyEquivalentDeliveryRecorder **)recorderOut {
    Class inferrerClass = NSClassFromString(@"iTermAltScreenMouseScrollInferrer");
    XCTAssertNotNil(inferrerClass);
    KeyEquivalentDeliveryRecorder *recorder = [[KeyEquivalentDeliveryRecorder alloc] initImitatingClass:inferrerClass];
    NSMutableArray<NSNumber *> *keysSentWhenInferrerHeardKey = [NSMutableArray array];
    KeyEquivalentDeliveryFakeTextViewDelegate *delegate = _delegate;
    recorder.willRecord = ^(NSString *message) {
        if ([message isEqualToString:@"keyDown:"]) {
            [keysSentWhenInferrerHeardKey addObject:@(delegate.keysSentToTerminal.count)];
        }
    };
    [[self mouseHandler] setValue:recorder forKey:@"altScreenMouseScrollInferrer"];
    *recorderOut = recorder;
    return keysSentWhenInferrerHeardKey;
}

- (NSEvent *)keyDownWithCharacter:(unichar)character
                          keyCode:(unsigned short)keyCode
                            flags:(NSEventModifierFlags)flags {
    NSString *characters = [NSString stringWithFormat:@"%C", character];
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:flags
                           timestamp:0
                        windowNumber:_window.windowNumber
                             context:nil
                          characters:characters
         charactersIgnoringModifiers:characters
                           isARepeat:NO
                             keyCode:keyCode];
}

// An up arrow with no modifier keys. Like every arrow key it carries the
// function key and numeric keypad flags.
- (NSEvent *)upArrowKeyDown {
    return [self keyDownWithCharacter:NSUpArrowFunctionKey
                              keyCode:kVK_UpArrow
                                flags:NSEventModifierFlagNumericPad | NSEventModifierFlagFunction];
}

// The letter a with no modifier keys.
- (NSEvent *)letterAKeyDown {
    return [self keyDownWithCharacter:'a' keyCode:kVK_ANSI_A flags:0];
}

// Command-F19, which no menu item uses.
- (NSEvent *)commandF19KeyDown {
    return [self keyDownWithCharacter:NSF19FunctionKey
                              keyCode:kVK_F19
                                flags:NSEventModifierFlagCommand | NSEventModifierFlagFunction];
}

// Shows the inferrer that belongs to the text view's mouse handler an upward
// vertical scroll, as the mouse handler does for a scroll in the alternate
// screen when the scroll wheel does not send arrow keys.
- (void)scrollUpInAlternateScreen {
    id inferrer = [[self mouseHandler] valueForKey:@"altScreenMouseScrollInferrer"];
    XCTAssertNotNil(inferrer);
    CGEventRef cgEvent = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitPixel, 2, 10, 0, 0);
    NSEvent *scroll = [NSEvent eventWithCGEvent:cgEvent];
    CFRelease(cgEvent);
    XCTAssertGreaterThan(scroll.scrollingDeltaY, 0);
    [inferrer scrollWheel:scroll];
}

// Asserts that web Quick Look, the accessibility selected range and the
// frustration detector have not heard about any key press since setUp.
- (void)assertKeyDownOnlyListenersUntouched {
    XCTAssertEqual([_webQuickLook countOfMessage:@"keyDown"], 0);
    XCTAssertTrue([self hasAccessibilitySelectedRange]);
    XCTAssertEqual([self frustrationDetectorState], KeyEquivalentDeliveryFrustrationDetectorStatePrimed);
}

#pragma mark - Keys taken as key equivalents

// The bug: the text view takes an unmodified arrow key as a key equivalent,
// so AppKit never calls -keyDown:, and the arrow key that follows a scroll
// must still reach the inferrer, which makes the offer once.
- (void)testArrowKeyTakenAsKeyEquivalentAfterScrollMakesTheOfferOnce {
    [self scrollUpInAlternateScreen];
    XCTAssertEqualObjects(_delegate.scrollWheelOffers, @[]);
    NSEvent *event = [self upArrowKeyDown];
    XCTAssertTrue([_textView performKeyEquivalent:event]);
    XCTAssertEqualObjects(_delegate.scrollWheelOffers, @[ @YES ]);
    XCTAssertEqual(_delegate.keysSentToTerminal.count, 1);
    XCTAssertEqual(_delegate.keysSentToTerminal.firstObject, event);
}

// An arrow key taken as a key equivalent reaches the inferrer once, after
// the keyboard handler has sent it to the terminal once.
- (void)testArrowKeyTakenAsKeyEquivalentReachesInferrerOnceAfterTerminal {
    KeyEquivalentDeliveryRecorder *inferrer = nil;
    NSMutableArray<NSNumber *> *keysSentWhenInferrerHeardKey = [self replaceInferrerWithRecorder:&inferrer];
    NSEvent *event = [self upArrowKeyDown];
    XCTAssertTrue([_textView performKeyEquivalent:event]);
    XCTAssertEqual([inferrer countOfMessage:@"keyDown:"], 1);
    XCTAssertEqualObjects(keysSentWhenInferrerHeardKey, @[ @1 ]);
    XCTAssertEqual(_delegate.keysSentToTerminal.count, 1);
    XCTAssertEqual(_delegate.keysSentToTerminal.firstObject, event);
}

// Web Quick Look, the accessibility selected range and the frustration
// detector hear nothing about an arrow key taken as a key equivalent.
- (void)testArrowKeyTakenAsKeyEquivalentLeavesKeyDownOnlyListenersAlone {
    XCTAssertTrue([_textView performKeyEquivalent:[self upArrowKeyDown]]);
    XCTAssertEqual(_delegate.keysSentToTerminal.count, 1);
    [self assertKeyDownOnlyListenersUntouched];
}

// An arrow key taken as a key equivalent makes no offer when no scroll came
// before it.
- (void)testArrowKeyTakenAsKeyEquivalentWithoutScrollMakesNoOffer {
    XCTAssertTrue([_textView performKeyEquivalent:[self upArrowKeyDown]]);
    XCTAssertEqual(_delegate.keysSentToTerminal.count, 1);
    XCTAssertEqualObjects(_delegate.scrollWheelOffers, @[]);
}

// A letter taken as a key equivalent goes through the text input system,
// which inserts it as text, and reaches the terminal exactly once. What the
// text input system does with a letter depends on the selected input source:
// an input method may compose it into marked text and send nothing yet. The
// test therefore runs only when the selected input source is a plain keyboard
// layout, which inserts the event's characters.
- (void)testLetterTakenAsKeyEquivalentIsSentToTerminalOnce {
    TISInputSourceRef source = TISCopyCurrentKeyboardInputSource();
    NSString *type = (__bridge NSString *)TISGetInputSourceProperty(source, kTISPropertyInputSourceType);
    const BOOL isKeyboardLayout = [type isEqualToString:(__bridge NSString *)kTISTypeKeyboardLayout];
    CFRelease(source);
    if (!isKeyboardLayout) {
        XCTSkip(@"The selected input source is %@, not a keyboard layout", type);
    }
    NSEvent *event = [self letterAKeyDown];
    XCTAssertTrue([_textView performKeyEquivalent:event]);
    XCTAssertEqualObjects(_delegate.textSentToTerminal, @[ @"a" ]);
    XCTAssertEqual(_delegate.keysSentToTerminal.count, 0);
    // Inserting typed text clears the accessibility selected range by itself,
    // so only web Quick Look and the frustration detector are checked here.
    XCTAssertEqual([_webQuickLook countOfMessage:@"keyDown"], 0);
    XCTAssertEqual([self frustrationDetectorState], KeyEquivalentDeliveryFrustrationDetectorStatePrimed);
}

#pragma mark - Keys not taken as key equivalents

// A key with Command is not taken as a key equivalent, so neither the
// terminal, the inferrer, nor any listener of -keyDown: hears about it there.
- (void)testCommandKeyIsNotTakenAsKeyEquivalentAndReachesNothing {
    _delegate.keyCodesWithActions = [NSSet setWithObject:@(kVK_F19)];
    KeyEquivalentDeliveryRecorder *inferrer = nil;
    [self replaceInferrerWithRecorder:&inferrer];
    XCTAssertFalse([_textView performKeyEquivalent:[self commandF19KeyDown]]);
    XCTAssertEqual(_delegate.keysSentToTerminal.count, 0);
    XCTAssertEqual([inferrer countOfMessage:@"keyDown:"], 0);
    [self assertKeyDownOnlyListenersUntouched];
}

// When the text view is not the first responder it takes no key
// equivalents, so nothing is sent and nothing hears about the key.
- (void)testNoKeyEquivalentWhenNotFirstResponder {
    [self scrollUpInAlternateScreen];
    [_window makeFirstResponder:nil];
    XCTAssertNotEqual(_window.firstResponder, _textView);
    // Losing first responder status tells web Quick Look; only key presses
    // matter below.
    [_webQuickLook.messages removeAllObjects];
    XCTAssertFalse([_textView performKeyEquivalent:[self upArrowKeyDown]]);
    XCTAssertEqual(_delegate.keysSentToTerminal.count, 0);
    XCTAssertEqualObjects(_delegate.scrollWheelOffers, @[]);
    [self assertKeyDownOnlyListenersUntouched];
}

#pragma mark - Keys arriving at -keyDown:

// A key press that arrives at -keyDown: makes the offer after a scroll and
// reaches the terminal once.
- (void)testArrowKeyArrivingAtKeyDownAfterScrollMakesTheOffer {
    [self scrollUpInAlternateScreen];
    NSEvent *event = [self upArrowKeyDown];
    [_textView keyDown:event];
    XCTAssertEqualObjects(_delegate.scrollWheelOffers, @[ @YES ]);
    XCTAssertEqual(_delegate.keysSentToTerminal.count, 1);
    XCTAssertEqual(_delegate.keysSentToTerminal.firstObject, event);
}

// A key press that arrives at -keyDown: tells web Quick Look, clears the
// accessibility selected range, returns the frustration detector to its
// ground state, and reaches the inferrer once before the terminal hears it.
- (void)testArrowKeyArrivingAtKeyDownReachesEveryListenerOnce {
    KeyEquivalentDeliveryRecorder *inferrer = nil;
    NSMutableArray<NSNumber *> *keysSentWhenInferrerHeardKey = [self replaceInferrerWithRecorder:&inferrer];
    NSEvent *event = [self upArrowKeyDown];
    [_textView keyDown:event];
    XCTAssertEqual([_webQuickLook countOfMessage:@"keyDown"], 1);
    XCTAssertFalse([self hasAccessibilitySelectedRange]);
    XCTAssertEqual([self frustrationDetectorState], 0);
    XCTAssertEqual([inferrer countOfMessage:@"keyDown:"], 1);
    XCTAssertEqualObjects(keysSentWhenInferrerHeardKey, @[ @0 ]);
    XCTAssertEqual(_delegate.keysSentToTerminal.count, 1);
    XCTAssertEqual(_delegate.keysSentToTerminal.firstObject, event);
}

// A key with Command that AppKit sends to -keyDown: after the text view
// declined it as a key equivalent reaches the terminal once when the key is
// bound to an action.
- (void)testCommandKeyArrivingAtKeyDownIsSentOnce {
    _delegate.keyCodesWithActions = [NSSet setWithObject:@(kVK_F19)];
    NSEvent *event = [self commandF19KeyDown];
    XCTAssertFalse([_textView performKeyEquivalent:event]);
    [_textView keyDown:event];
    XCTAssertEqual(_delegate.keysSentToTerminal.count, 1);
    XCTAssertEqual(_delegate.keysSentToTerminal.firstObject, event);
}

@end
