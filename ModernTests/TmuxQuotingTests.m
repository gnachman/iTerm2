//
//  TmuxQuotingTests.m
//  ModernTests
//
//  Text put in a tmux command must stay a single argument of a single command. Where tmux expands
//  formats in the argument, the text must not be treated as one because #(command) runs a command.
//

#import <XCTest/XCTest.h>

#import "iTermExpressionParser.h"
#import "iTermTmuxOptionMonitor.h"
#import "iTermVariableScope.h"
#import "iTermVariableScope+Tab.h"
#import "ITAddressBookMgr.h"
#import "NSStringITerm.h"
#import "PTYSession.h"
#import "PTYSplitView.h"
#import "PTYTab.h"
#import "TmuxController.h"
#import "TmuxControllerRegistry.h"
#import "TmuxGatewayTestFakes.h"

// Declared here instead of importing a header, because this target cannot import the app's
// generated Swift header, which declares iTermInitialDirectory.
typedef NS_ENUM(NSUInteger, iTermInitialDirectoryMode) {
    iTermInitialDirectoryModeHome,
    iTermInitialDirectoryModeRecycle,
    iTermInitialDirectoryModeCustom
};

@interface iTermInitialDirectory : NSObject
@property (nonatomic) iTermInitialDirectoryMode mode;
@property (nonatomic, copy) NSString *customDirectoryFormat;
- (void)tmuxNewWindowCommandRecyclingSupported:(BOOL)recyclingSupported
                                         scope:(iTermVariableScope *)scope
                                    completion:(void (^)(NSString *))completion;
@end

@interface TmuxQuotingTestsTab : PTYTab
@property (nonatomic, strong) TmuxController *fakeController;
@end

@implementation TmuxQuotingTestsTab
- (TmuxController *)tmuxController {
    return self.fakeController;
}
- (BOOL)isTmuxTab {
    return YES;
}
- (int)tmuxWindow {
    return 5;
}
@end

@interface PTYSession (TmuxQuotingTests)
- (NSDictionary *)environmentForNewJobFromEnvironment:(NSDictionary *)environment
                                        substitutions:(NSDictionary *)substitutions
                                          arrangement:(NSString *)arrangementName
                                      fromArrangement:(BOOL)fromArrangement
                                     sshConfiguration:(NSDictionary *)sshConfiguration;
@end

@interface TmuxQuotingTests : XCTestCase
@end

@implementation TmuxQuotingTests

// Returns everything sent to tmux when fetching `format`.
- (NSString *)outputForFormat:(NSString *)format {
    TmuxFakeGatewayDelegate *delegate = [[TmuxFakeGatewayDelegate alloc] init];
    TmuxRecordingGateway *gateway = [[TmuxRecordingGateway alloc] initWithDelegate:delegate dcsID:@"test"];
    gateway.minimumServerVersion = [NSDecimalNumber decimalNumberWithString:@"2.9"];
    gateway.newline = @"\n";
    [gateway feedLine:@"%session-changed $1 s"];
    iTermTmuxOptionMonitor *monitor = [[iTermTmuxOptionMonitor alloc] initWithGateway:gateway
                                                                               format:format
                                                                               target:@"%1"
                                                                                block:nil];
    [delegate.writtenStrings removeAllObjects];
    [monitor updateOnce];
    return [delegate.writtenStrings componentsJoinedByString:@""];
}

- (void)testOrdinaryFormat {
    XCTAssertEqualObjects([self outputForFormat:@"#{pane_title}"],
                          @"display-message -t '%1' -p '#{pane_title}'\n");
}

- (void)testSingleQuoteDoesNotEndArgument {
    XCTAssertEqualObjects([self outputForFormat:@"a'; kill-server; 'b"],
                          @"display-message -t '%1' -p 'a'\"'\"'; kill-server; '\"'\"'b'\n");
}

// Backslash is not special in single quotes, so it must not be doubled.
- (void)testBackslashIsLiteral {
    XCTAssertEqualObjects([self outputForFormat:@"a\\'b\\"],
                          @"display-message -t '%1' -p 'a\\'\"'\"'b\\'\n");
}

- (void)testNewlineDoesNotEndCommand {
    XCTAssertEqualObjects([self outputForFormat:@"a\nkill-server\rb"],
                          @"display-message -t '%1' -p 'a kill-server b'\n");
}

#pragma mark - Names

// Returns what is sent to tmux by `block`.
- (NSString *)outputWithVersion:(NSString *)version block:(void (^)(TmuxController *controller))block {
    TmuxFakeGatewayDelegate *delegate = [[TmuxFakeGatewayDelegate alloc] init];
    TmuxRecordingGateway *gateway = [[TmuxRecordingGateway alloc] initWithDelegate:delegate dcsID:@"test"];
    gateway.minimumServerVersion = version ? [NSDecimalNumber decimalNumberWithString:version] : nil;
    gateway.newline = @"\n";
    [gateway feedLine:@"%session-changed $1 s"];
    TmuxController *controller = [[TmuxController alloc] initWithGateway:gateway
                                                              clientName:@"quoting-test"
                                                                 profile:@{}
                                                            profileModel:nil];
    [delegate.writtenStrings removeAllObjects];
    block(controller);
    [[TmuxControllerRegistry sharedInstance] setController:nil forClient:controller.clientName];
    return [delegate.writtenStrings componentsJoinedByString:@""];
}

- (void)testNamesAreQuotedAndNotExpanded {
    NSString *name = @"a\"; kill-server; '$HOME\\\n#(id) ##(id)";
    NSString *quoted = @"'a\"; kill-server; '\"'\"'$HOME\\ ##(id) ####(id)'";

    NSString *window = [self outputWithVersion:@"3.4" block:^(TmuxController *controller) {
        [controller renameWindowWithId:5 inSessionNumber:nil toName:name];
    }];
    XCTAssertEqualObjects(window, ([NSString stringWithFormat:@"rename-window -t @5 %@\n", quoted]));

    NSString *windowInSession = [self outputWithVersion:@"3.4" block:^(TmuxController *controller) {
        [controller renameWindowWithId:5 inSessionNumber:@2 toName:name];
    }];
    XCTAssertEqualObjects(windowInSession, ([NSString stringWithFormat:@"rename-window -t \"$2:@5\" %@\n", quoted]));

    NSString *pane = [self outputWithVersion:@"3.4" block:^(TmuxController *controller) {
        [controller renamePane:7 toTitle:name];
    }];
    XCTAssertEqualObjects(pane, ([NSString stringWithFormat:@"select-pane -t %%7 -T %@\n", quoted]));

    NSString *session = [self outputWithVersion:@"3.4" block:^(TmuxController *controller) {
        [controller renameSessionNumber:2 to:name];
    }];
    XCTAssertEqualObjects(session, ([NSString stringWithFormat:@"rename-session -t \"$2\" %@\n", quoted]));

    NSString *newSession = [self outputWithVersion:@"3.4" block:^(TmuxController *controller) {
        [controller addSessionWithName:name];
    }];
    XCTAssertTrue([newSession hasPrefix:([NSString stringWithFormat:@"new-session -s %@\n", quoted])], @"%@", newSession);
}

- (void)testHashInNameIsNotDoubledWhenTmuxDoesNotExpandNames {
    NSString *(^rename)(NSString *) = ^NSString *(NSString *version) {
        return [self outputWithVersion:version block:^(TmuxController *controller) {
            [controller renameWindowWithId:5 inSessionNumber:nil toName:@"#1"];
        }];
    };
    XCTAssertEqualObjects(rename(@"2.4"), @"rename-window -t @5 '#1'\n");
    XCTAssertEqualObjects(rename(@"2.6"), @"rename-window -t @5 '#1'\n");
    XCTAssertEqualObjects(rename(@"2.7"), @"rename-window -t @5 '##1'\n");
    // A minimum below 2.4 is a guess. The real version could be one that expands names.
    XCTAssertEqualObjects(rename(@"2.3"), @"rename-window -t @5 '##1'\n");
    XCTAssertEqualObjects(rename(nil), @"rename-window -t @5 '##1'\n");
}

// tmux 3.2 and later copy #s before a [ unchanged, so doubling them would change the name.
- (void)testHashesBeforeBracketAreNotDoubled {
    NSDictionary<NSString *, NSString *> *cases = @{ @"a#[b": @"a#[b",
                                                     @"a##[b": @"a##[b",
                                                     @"a###[b": @"a###[b",
                                                     @"#[#(id)]": @"#[##(id)]",
                                                     @"##[#{x}##(id)#": @"##[##{x}####(id)##",
                                                     @"#x#[": @"##x#[" };
    [cases enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *expected, BOOL *stop) {
        XCTAssertEqualObjects([name stringByEscapingTmuxFormats], expected);
    }];
}

#pragma mark - Initial directory

- (NSString *)newWindowCommandWithDirectoryFormat:(NSString *)format path:(NSString *)path {
    iTermInitialDirectory *directory = [[iTermInitialDirectory alloc] init];
    directory.mode = iTermInitialDirectoryModeCustom;
    directory.customDirectoryFormat = format;
    iTermVariableScope *scope = [[iTermVariableScope alloc] init];
    iTermVariables *variables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextNone owner:self];
    [scope addVariables:variables toScopeNamed:nil];
    [scope setValue:path forVariableNamed:@"mypath"];
    __block NSString *result = nil;
    XCTestExpectation *expectation = [self expectationWithDescription:@"evaluated"];
    [directory tmuxNewWindowCommandRecyclingSupported:YES scope:scope completion:^(NSString *command) {
        result = command;
        [expectation fulfill];
    }];
    [self waitForExpectations:@[ expectation ] timeout:60];
    return result;
}

- (void)testDirectoryIsQuotedAndNotExpanded {
    XCTAssertEqualObjects([self newWindowCommandWithDirectoryFormat:@"\\(mypath)" path:@"/a'; kill-server; '#(id)"],
                          @"new-window -PF '#{window_id}' -c '/a'\"'\"'; kill-server; '\"'\"'##(id)'");
}

- (void)testDirectoryMayUseTmuxFormat {
    XCTAssertEqualObjects([self newWindowCommandWithDirectoryFormat:@"#{pane_current_path}/x" path:@""],
                          @"new-window -PF '#{window_id}' -c '#{pane_current_path}/x'");
}

- (NSString *)directoryArgumentWithFormat:(NSString *)format path:(NSString *)path {
    NSString *command = [self newWindowCommandWithDirectoryFormat:format path:path];
    NSString *prefix = @"new-window -PF '#{window_id}' -c ";
    XCTAssertTrue([command hasPrefix:prefix], @"%@", command);
    return [command substringFromIndex:prefix.length];
}

- (void)testDirectoryMayUseTmuxFormatAliasesAndCommands {
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"~/src/#S" path:@""], @"'~/src/#S'");
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#(pwd)/#S/\\(mypath)" path:@"x"], @"'#(pwd)/#S/x'");
}

- (void)testValueInDirectoryWithTmuxFormatIsNotExpanded {
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#{pane_current_path}/\\(mypath)" path:@"#(id)"],
                          @"'#{pane_current_path}/##(id)'");
    // Expressions that take other paths through the parser and evaluator.
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#S/\\(\"a\\(mypath)\")" path:@"#(id)"],
                          @"'#S/a##(id)'");
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#S/\\(1 == 1 ? mypath : mypath)" path:@"#(id)"],
                          @"'#S/##(id)'");
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#S/\\(mypath?)" path:@"#(id)"],
                          @"'#S/##(id)'");
}

// A # in the setting must not combine with the value after it.
- (void)testHashBeforeValueInDirectoryDoesNotBeginFormat {
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#S/issue#\\(mypath)" path:@"(id)"], @"'#S/issue##(id)'");
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#S/issue#\\(mypath)" path:@"#(id)"], @"'#S/issue####(id)'");
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#S/issue##\\(mypath)" path:@"(id)"], @"'#S/issue##(id)'");
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#S/issue###\\(mypath)" path:@"(id)"], @"'#S/issue####(id)'");
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"\\(mypath)\\(mypath)" path:@"#"], @"'####'");
    // A # can also be encoded.
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#S/\\u0023\\(mypath)" path:@"(id)"], @"'#S/##(id)'");
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#S/\\u0023#\\(mypath)" path:@"(id)"], @"'#S/##(id)'");
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#S/\\\\u0023\\(mypath)" path:@"(id)"], @"'#S/\\u0023(id)'");
    // Within an expression it can't begin a format because the expression's whole value is literal.
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#S/\\(\"issue#\\(mypath)\")" path:@"5"], @"'#S/issue##5'");
    XCTAssertEqualObjects([self directoryArgumentWithFormat:@"#\\(\"#\\(mypath)\")#\\(mypath)" path:@"5"], @"'####5##5'");
}

- (void)testMissingDirectoryIsNotAnError {
    XCTAssertNotNil([self newWindowCommandWithDirectoryFormat:nil path:@"x"]);
}

- (void)testUntrustedDirectoryCannotUseTmuxFormats {
    for (NSString *format in @[ @"#{pane_current_path}#(id)", @"#{pane_current_path}\\u0023(id)" ]) {
        XCTAssertEqualObjects([self directoryArgumentWithFormat:[iTermExpressionParser untrustedDirectory:format] path:@""],
                              @"'##{pane_current_path}##(id)'");
    }
    XCTAssertEqualObjects([self directoryArgumentWithFormat:[iTermExpressionParser untrustedDirectory:@"/\\(mypath)"] path:@"#(id)"],
                          @"'/##(id)'");
    XCTAssertEqualObjects([iTermExpressionParser untrustedDirectory:@"/tmp"], @"/tmp");
}

// tmux reads bytes, so a combining mark does not stop the quote before it from ending the argument.
- (void)testSingleQuoteFollowedByCombiningMarkDoesNotEndArgument {
    for (NSString *mark in @[ @"\u0301", @"\uFE0F", @"\u20E3", @"\u200D" ]) {
        NSString *string = [NSString stringWithFormat:@"a'%@; kill-server; '", mark];
        NSString *expected = [NSString stringWithFormat:@"a'\"'\"'%@; kill-server; '\"'\"'", mark];
        // Compare literally.
        XCTAssertEqualObjects([[string stringByEscapingForTmuxSingleQuotes] dataUsingEncoding:NSUTF8StringEncoding],
                              [expected dataUsingEncoding:NSUTF8StringEncoding]);
    }
}

- (void)testLiteralPathIsNotExpanded {
    NSDictionary<NSString *, NSString *> *paths = @{ @"/tmp/#(touch pwned)": @"'/tmp/##(touch pwned)'",
                                                     @"/src/#S": @"'/src/##S'",
                                                     @"/a\\(mypath)": @"'/a\\(mypath)'",
                                                     @"\\!/a": @"'\\!/a'",
                                                     @"/tmp": @"'/tmp'" };
    for (NSString *path in paths) {
        XCTAssertEqualObjects([self directoryArgumentWithFormat:[iTermExpressionParser directoryForLiteralPath:path] path:@"x"],
                              paths[path]);
    }
    XCTAssertNil([iTermExpressionParser directoryForLiteralPath:nil]);
}

#pragma mark - Tab titles saved on the server

- (NSString *)settingWithTitle:(NSString *)title {
    return [NSString stringWithFormat:@"t=%@", [title base64EncodedWithEncoding:NSUTF8StringEncoding]];
}

- (PTYTab *)tab {
    PTYSplitView *root = [[PTYSplitView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    return [[PTYTab alloc] initWithRoot:root sessions:[NSMapTable strongToStrongObjectsMapTable]];
}

- (void)testTitleFromServerCannotCallFunctions {
    PTYTab *tab = [self tab];
    NSString *setting = [self settingWithTitle:@"\\(f())"];
    // The marker must not accumulate or be saved on the server.
    for (int i = 0; i < 3; i++) {
        [tab setPerTabSettings:setting];
        XCTAssertEqualObjects(tab.variablesScope.tabTitleOverrideFormat, @"\\!\\(f())");
        XCTAssertEqualObjects([tab tmuxPerTabSetting], setting);
    }
    [tab setPerTabSettings:[self settingWithTitle:@"plain"]];
    XCTAssertEqualObjects(tab.variablesScope.tabTitleOverrideFormat, @"plain");
}

- (void)testTitleFromUserIsKeptWhenServerReturnsIt {
    PTYTab *tab = [self tab];
    tab.variablesScope.tabTitleOverrideFormat = @"\\(f())";
    [tab setPerTabSettings:[tab tmuxPerTabSetting]];
    XCTAssertEqualObjects(tab.variablesScope.tabTitleOverrideFormat, @"\\(f())");
    [tab setPerTabSettings:[self settingWithTitle:@"\\(g())"]];
    XCTAssertEqualObjects(tab.variablesScope.tabTitleOverrideFormat, @"\\!\\(g())");
}


// The Edit Tab Title panel gives back the format as it was, with the marker.
- (void)testMarkerIsNotPutInWindowName {
    NSString *output = [self outputWithVersion:@"3.4" block:^(TmuxController *controller) {
        PTYSplitView *root = [[PTYSplitView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        TmuxQuotingTestsTab *tab = [[TmuxQuotingTestsTab alloc] initWithRoot:root
                                                                  sessions:[NSMapTable strongToStrongObjectsMapTable]];
        tab.fakeController = controller;
        [tab setTitleOverride:@"\\!on \\(user.x)"];
        XCTAssertEqualObjects(tab.variablesScope.tabTitleOverrideFormat, @"\\!on \\(user.x)");
    }];
    XCTAssertTrue([output hasPrefix:@"rename-window -t @5 'on \\(user.x)'\n"], @"%@", output);
}

#pragma mark - Literal uses of the profile's name

- (void)testMarkerIsNotInProfileEnvironmentVariable {
    PTYSession *session = [[PTYSession alloc] initSynthetic:NO];
    session.profile = @{ KEY_NAME: @"\\!on \\(user.x)", KEY_GUID: @"quoting-test" };
    NSDictionary *environment = [session environmentForNewJobFromEnvironment:@{}
                                                               substitutions:@{}
                                                                 arrangement:nil
                                                             fromArrangement:NO
                                                            sshConfiguration:nil];
    XCTAssertEqualObjects(environment[@"ITERM_PROFILE"], @"on \\(user.x)");
}

@end
