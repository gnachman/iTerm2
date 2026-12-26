//
//  StatusBarRPCNewSessionTests.m
//  ModernTests
//
//  A script's status bar component must show its value in a session made after
//  the script registered it, as in a new tab or split pane (F-vm3-06). A
//  built-in function stands in for the script's function. It answers later on
//  the main queue, as a reply from a script does. These pass without any change
//  to the status bar, so F-vm3-06 is not in this in-process path; they guard it.
//  Run with -nullability, they also check that a successful evaluation does not
//  pass a nil script path on to the Scripts menu.
//
//  The tests are in Objective-C because the protocol buffer classes and the
//  script component classes are not visible to Swift.
//

#import <XCTest/XCTest.h>

#import "Api.pbobjc.h"
#import "ITAddressBookMgr.h"
#import "iTermBuiltInFunctions.h"
#import "iTermVariableHistory.h"
#import "iTermStatusBarComponent.h"
#import "iTermStatusBarLayout.h"
#import "iTermStatusBarRPCProvidedTextComponent.h"
#import "iTermStatusBarViewController.h"
#import "ProfileModel.h"
#import "PTYSession.h"
#import "WindowControllerInterface.h"

// Swift class (sources/Devtools/iTermRenderingComparer.swift). ModernTests cannot import
// iTerm2SharedARC-Swift.h, so declare what these tests call.
@interface iTermHeadlessWindowController : NSObject<WindowControllerInterface>
- (instancetype)initWithFrame:(NSRect)frame;
@end

static NSString *const StatusBarRPCNewSessionTestsFunctionName = @"status_bar_rpc_new_session_test";
static NSString *const StatusBarRPCNewSessionTestsIdentifier = @"com.iterm2.tests.sbnewsession";
static NSString *const StatusBarRPCNewSessionTestsValue = @"HELLO";

@interface StatusBarRPCNewSessionTests : XCTestCase
@end

@implementation StatusBarRPCNewSessionTests {
    id _savedFunctions;
    NSMutableArray *_keepAlive;
}

- (void)setUp {
    [super setUp];
    _keepAlive = [NSMutableArray array];
    _savedFunctions = [[iTermBuiltInFunctions sharedInstance] savedState];
    iTermBuiltInFunction *function =
    [[iTermBuiltInFunction alloc] initWithName:StatusBarRPCNewSessionTestsFunctionName
                                     arguments:@{ @"knobs": [NSString class] }
                             optionalArguments:[NSSet set]
                                 defaultValues:@{}
                                       context:iTermVariablesSuggestionContextNone
                        sideEffectsPlaceholder:nil
                                         block:^(NSDictionary *parameters, iTermBuiltInFunctionCompletionBlock completion) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(StatusBarRPCNewSessionTestsValue, nil);
        });
    }];
    [[iTermBuiltInFunctions sharedInstance] registerFunction:function namespace:@"statusbar.com.iterm2.tests.sbnewsession"];
}

- (void)tearDown {
    [[iTermBuiltInFunctions sharedInstance] restoreState:_savedFunctions];
    _keepAlive = nil;
    [super tearDown];
}

- (ITMRPCRegistrationRequest *)registrationRequestWithFormat:(ITMRPCRegistrationRequest_StatusBarComponentAttributes_Format)format {
    ITMRPCRegistrationRequest *request = [[ITMRPCRegistrationRequest alloc] init];
    request.name = StatusBarRPCNewSessionTestsFunctionName;
    request.role = ITMRPCRegistrationRequest_Role_StatusBarComponent;
    request.statusBarComponentAttributes.format = format;
    request.statusBarComponentAttributes.uniqueIdentifier = StatusBarRPCNewSessionTestsIdentifier;
    request.statusBarComponentAttributes.shortDescription = @"New session test";
    request.statusBarComponentAttributes.exemplar = @"HELLO";
    request.statusBarComponentAttributes.updateCadence = 1;
    return request;
}

// The profile's layout as Settings saves it. Making a component here would evaluate it with
// no session, so the dictionary is written out.
- (NSDictionary *)profileWithFormat:(ITMRPCRegistrationRequest_StatusBarComponentAttributes_Format)format {
    ITMRPCRegistrationRequest *request = [self registrationRequestWithFormat:format];
    NSString *className = (format == ITMRPCRegistrationRequest_StatusBarComponentAttributes_Format_Html) ?
        NSStringFromClass([iTermStatusBarRPCProvidedAttributedTextComponent class]) :
        NSStringFromClass([iTermStatusBarRPCProvidedTextComponent class]);
    NSDictionary *component = @{ @"class": className,
                                 @"configuration": @{ @"registration request v2": [request.data base64EncodedStringWithOptions:0],
                                                      iTermStatusBarComponentConfigurationKeyKnobValues: @{} } };
    NSMutableDictionary *profile = [[[ProfileModel sharedInstance] defaultBookmark] mutableCopy];
    profile[KEY_STATUS_BAR_LAYOUT] = @{ iTermStatusBarLayoutKeyComponents: @[ component ],
                                        iTermStatusBarLayoutKeyAdvancedConfiguration: @{} };
    profile[KEY_SHOW_STATUS_BAR] = @YES;
    return profile;
}

- (PTYSession *)sessionWithProfile:(NSDictionary *)profile {
    PTYSession *session = [[PTYSession alloc] initSynthetic:YES];
    [_keepAlive addObject:session];
    session.profile = profile;
    const NSRect frame = NSMakeRect(0, 0, 800, 400);
    iTermHeadlessWindowController *parent = [[iTermHeadlessWindowController alloc] initWithFrame:frame];
    [_keepAlive addObject:parent];
    [session setScreenSize:frame.size parent:parent];
    [session setPreferencesFromAddressBookEntry:profile];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-10000, -10000, 800, 40)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    [_keepAlive addObject:window];
    NSView *statusBarView = session.statusBarViewController.view;
    statusBarView.frame = NSMakeRect(0, 0, 800, 22);
    [window.contentView addSubview:statusBarView];
    return session;
}

// The text that the component's view shows now.
- (NSString *)shownTextInSession:(PTYSession *)session {
    iTermStatusBarViewController *controller = session.statusBarViewController;
    [controller.view layoutSubtreeIfNeeded];
    id<iTermStatusBarComponent> component = [controller componentWithIdentifier:StatusBarRPCNewSessionTestsIdentifier];
    NSView *view = component.statusBarComponentView;
    if ([view isKindOfClass:[NSTextField class]]) {
        return [(NSTextField *)view stringValue];
    }
    NSAttributedString *value = [view valueForKey:@"attributedStringValue"];
    return value.string;
}

// Spins the run loop until the component shows its value or a generous deadline passes.
- (NSString *)waitForShownTextInSession:(PTYSession *)session {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
    NSString *shown = [self shownTextInSession:session];
    while (![shown isEqualToString:StatusBarRPCNewSessionTestsValue] && [deadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        shown = [self shownTextInSession:session];
    }
    return shown;
}

- (void)testHTMLComponentShowsValueInSessionMadeAfterRegistration {
    PTYSession *session = [self sessionWithProfile:[self profileWithFormat:ITMRPCRegistrationRequest_StatusBarComponentAttributes_Format_Html]];
    XCTAssertEqualObjects([self waitForShownTextInSession:session], StatusBarRPCNewSessionTestsValue);
}

- (void)testPlainTextComponentShowsValueInSessionMadeAfterRegistration {
    PTYSession *session = [self sessionWithProfile:[self profileWithFormat:ITMRPCRegistrationRequest_StatusBarComponentAttributes_Format_PlainText]];
    XCTAssertEqualObjects([self waitForShownTextInSession:session], StatusBarRPCNewSessionTestsValue);
}

// A new session's status bar is laid out before its view has its final width: first narrow,
// while the value arrives, then at full width.
- (void)testHTMLComponentShowsValueAfterStatusBarWidens {
    PTYSession *session = [self sessionWithProfile:[self profileWithFormat:ITMRPCRegistrationRequest_StatusBarComponentAttributes_Format_Html]];
    NSView *statusBarView = session.statusBarViewController.view;
    statusBarView.frame = NSMakeRect(0, 0, 0, 22);
    [statusBarView layoutSubtreeIfNeeded];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:0.5];
    while ([deadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        [statusBarView layoutSubtreeIfNeeded];
    }
    statusBarView.frame = NSMakeRect(0, 0, 800, 22);
    XCTAssertEqualObjects([self waitForShownTextInSession:session], StatusBarRPCNewSessionTestsValue);
}

@end
