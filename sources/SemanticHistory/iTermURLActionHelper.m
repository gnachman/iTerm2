//
//  iTermURLActionHelper.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/16/19.
//

#import "iTermURLActionHelper.h"

#import "DebugLogging.h"
#import "FileTransferManager.h"
#import "NSEvent+iTerm.h"
#import "NSHost+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSURL+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "SCPPath.h"
#import "SmartMatch.h"
#import "URLAction.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplication.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermApplicationDelegate.h"
#import "iTermBackgroundCommandRunner.h"
#import "iTermExpressionEvaluator.h"
#import "iTermImageInfo.h"
#import "iTermLaunchServices.h"
#import "iTermPreferences.h"
#import "iTermSelection.h"
#import "iTermSemanticHistoryController.h"
#import "iTermTextExtractor.h"
#import "iTermURLActionFactory.h"
#import "iTermUserDefaults.h"
#import "iTermVariableScope.h"
#import "iTermVariables.h"
#import "iTermWarning.h"

@implementation iTermURLActionHelper {
    NSInteger _openTargetGeneration;
}

- (instancetype)initWithSemanticHistoryController:(iTermSemanticHistoryController *)semanticHistoryController {
    self = [super init];
    if (self) {
        _semanticHistoryController = semanticHistoryController;
    }
    return self;
}

#pragma mark - APIs

- (BOOL)ignoreHardNewlinesInURLs {
    if ([iTermAdvancedSettingsModel ignoreHardNewlinesInURLs]) {
        return YES;
    }
    return [self.delegate urlActionHelperShouldIgnoreHardNewlines:self];
}

- (id<iTermCancelable>)urlActionForClickAtCoord:(VT100GridCoord)coord
                                     completion:(void (^)(URLAction *))completion {
    return [self urlActionForClickAtCoord:coord
                   respectingHardNewlines:![self ignoreHardNewlinesInURLs]
                                alternate:NO
                               completion:completion];
}

- (id<iTermCancelable>)urlActionForClickAtCoord:(VT100GridCoord)visualCoord
                         respectingHardNewlines:(BOOL)respectHardNewlines
                                      alternate:(BOOL)alternate
                                     completion:(void (^)(URLAction *))completion {
    DLog(@"urlActionForClickAt:%@ respectingHardNewlines:%@",
         VT100GridCoordDescription(visualCoord), @(respectHardNewlines));
    if (visualCoord.y < 0) {
        completion(nil);
        return nil;
    }
    id<iTermImageInfoReading> imageInfo = [self.delegate urlActionHelper:self imageInfoAt:visualCoord];
    if (imageInfo) {
        completion([URLAction urlActionToOpenImage:imageInfo]);
        return nil;
    }
    iTermTextExtractor *extractor = [self.delegate urlActionHelperNewTextExtractor:self];
    extractor.supportBidi = [iTermPreferences bidiEnabled];
    VT100GridCoord logicalCoord = [extractor logicalCoordForVisualCoord:visualCoord];
    if ([extractor characterAt:logicalCoord].code == 0) {
        completion(nil);
        return nil;
    }
    // Divider columns are logical, so pick the window with the logical coord.
    [extractor restrictToLogicalWindowIncludingCoord:logicalCoord];

    __block id<iTermCancelable> urlActionFactoryCanceler = nil;
    iTermBlockCanceller *canceller = [[iTermBlockCanceller alloc] initWithBlock:^{
        [urlActionFactoryCanceler cancelOperation];
    }];
    [self.delegate urlActionHelper:self
            workingDirectoryOnLine:visualCoord.y
                        completion:^(NSString *workingDirectory) {
        urlActionFactoryCanceler =
        [iTermURLActionFactory urlActionAtCoord:logicalCoord
                            respectHardNewlines:respectHardNewlines
                                      alternate:alternate
                               workingDirectory:workingDirectory ?: @""
                                          scope:[self.delegate urlActionHelperScope:self]
                                          owner:[self.delegate urlActionHelperOwner:self]
                                     remoteHost:[self.delegate urlActionHelper:self remoteHostOnLine:visualCoord.y]
                                      selectors:[self.delegate urlActionHelperSmartSelectionActionSelectorDictionary:self]
                                          rules:[self.delegate urlActionHelperSmartSelectionRules:self]
                                      extractor:extractor
                      semanticHistoryController:self.semanticHistoryController
                                    pathFactory:^SCPPath *(NSString *path, int line) {
                                        return [self.delegate urlActionHelper:self secureCopyPathForFile:path onLine:line];
                                    }
                                     completion:completion];
    }];
    return canceller;
}

- (URLAction *)hypertextLinkActionAtCoord:(VT100GridCoord)visualCoord {
    if (visualCoord.y < 0) {
        return nil;
    }
    if ([self.delegate urlActionHelper:self imageInfoAt:visualCoord]) {
        // A click opens the image rather than the link.
        return nil;
    }
    iTermTextExtractor *extractor = [self.delegate urlActionHelperNewTextExtractor:self];
    extractor.supportBidi = [iTermPreferences bidiEnabled];
    const VT100GridCoord logicalCoord = [extractor logicalCoordForVisualCoord:visualCoord];
    if ([extractor characterAt:logicalCoord].code == 0) {
        return nil;
    }
    // Divider columns are logical, so pick the window with the logical coord.
    [extractor restrictToLogicalWindowIncludingCoord:logicalCoord];
    URLAction *action = [iTermURLActionFactory urlActionForHypertextLinkAtCoord:logicalCoord extractor:extractor];
    // The cheap hyperlink check goes first; the prompt lookup runs only on a cell with a link.
    if (action && [iTermURLActionFactory urlActionForPromptAtCoord:logicalCoord extractor:extractor]) {
        // A click shows the prompt's command info rather than opening the link.
        return nil;
    }
    return action;
}

- (NSURL *)urlForCopyAtCoord:(VT100GridCoord)visualCoord {
    if (visualCoord.y < 0) {
        return nil;
    }
    iTermTextExtractor *extractor = [self.delegate urlActionHelperNewTextExtractor:self];
    extractor.supportBidi = [iTermPreferences bidiEnabled];
    VT100GridCoord logicalCoord = [extractor logicalCoordForVisualCoord:visualCoord];
    if ([extractor characterAt:logicalCoord].code == 0) {
        return nil;
    }
    // Divider columns are logical, so pick the window with the logical coord.
    [extractor restrictToLogicalWindowIncludingCoord:logicalCoord];
    return [iTermURLActionFactory openableURLAtCoord:logicalCoord
                                respectHardNewlines:![self ignoreHardNewlinesInURLs]
                                          extractor:extractor];
}

- (void)openTargetWithEvent:(NSEvent *)event
               inBackground:(BOOL)openInBackground
                      style:(iTermOpenStyle)style
   smartSelectionActionsOnly:(BOOL)smartSelectionActionsOnly {
    // Command click in place.
    const VT100GridCoord coord = [self.delegate urlActionHelper:self coordForEvent:event allowRightMarginOverflow:NO];
    __weak __typeof(self) weakSelf = self;
    const NSInteger generation = ++_openTargetGeneration;
    DLog(@"Look up URL action for coord %@, generation %@", VT100GridCoordDescription(coord), @(generation));
    // I tried respecting hard newlines if that is a legal URL, but that's such a broad definition
    // that it doesn't work well. Hard EOLs mid-url are very common. Let's try always ignoring them.
    [self urlActionForClickAtCoord:coord
            respectingHardNewlines:![self ignoreHardNewlinesInURLs]
                         alternate:!!(event.it_modifierFlags & NSEventModifierFlagOption)
                        completion:^(URLAction *action) {
                            [weakSelf finishOpeningTargetWithEvent:event
                                                             coord:coord
                                                      inBackground:openInBackground
                                                             style:style
                                                            action:action
                                                        generation:generation
                                            smartSelectionActionsOnly:smartSelectionActionsOnly];
                        }];
}

- (void)findUrlInString:(NSString *)aURLString
    andOpenInBackground:(BOOL)background
                  style:(iTermOpenStyle)style
         guessingScheme:(BOOL)guessScheme {
    DLog(@"findUrlInString:%@ guessingScheme:%@", aURLString, @(guessScheme));
    NSURL *url = [iTermURLActionFactory urlForUserSuppliedString:aURLString guessingScheme:guessScheme];
    if (!url) {
        DLog(@"No openable URL found");
        return;
    }
    [self openURL:url target:nil inBackground:background workingDirectory:nil style:style];
}

- (void)downloadFileAtSecureCopyPath:(SCPPath *)scpPath
                         displayName:(NSString *)name
                      locationInView:(VT100GridCoordRange)range {
    [self.delegate urlActionHelper:self startSecureCopyDownload:scpPath];

    NSDictionary *attributes = [self.delegate urlActionHelperAttributes:self];
    NSSize size = [name sizeWithAttributes:attributes];
    size.width = MAX(1, size.width);
    size.height = MAX(1, size.height);
    size.height = [self.delegate urlActionHelperLineHeight:self];
    NSImage *const image = [[NSImage alloc] initWithSize:size];
    [image lockFocus];
    [name drawAtPoint:NSMakePoint(0, 0) withAttributes:attributes];
    [image unlockFocus];

    NSPoint point = [self.delegate urlActionHelper:self pointForCoord:range.start];
    [[FileTransferManager sharedInstance] animateImage:image
                            intoDownloadsMenuFromPoint:point
                                              onScreen:[self.delegate urlActionHelperScreen:self]];
}

- (SmartMatch *)smartSelectAtAbsoluteCoord:(VT100GridAbsCoord)absCoord
                                        to:(VT100GridAbsWindowedRange *)rangePtr
                          ignoringNewlines:(BOOL)ignoringNewlines
                            actionRequired:(BOOL)actionRequired
                           respectDividers:(BOOL)respectDividers {
    const long long totalScrollbackOverflow = [self.delegate urlActionTotalScrollbackOverflow:self];
    BOOL ok;
    const VT100GridCoord coord = VT100GridCoordFromAbsCoord(absCoord,
                                                            totalScrollbackOverflow,
                                                            &ok);
    if (!ok) {
        *rangePtr = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0,
                                                                             totalScrollbackOverflow,
                                                                             0,
                                                                             totalScrollbackOverflow),
                                                  0, 0);
        return nil;
    }
    iTermTextExtractor *extractor = [self.delegate urlActionHelperNewTextExtractor:self];
    // `coord` is LOGICAL. Every caller of this shared method passes a logical
    // coordinate: the interactive smart drag/extend path converts visual->logical in
    // the mouse handler, the annotation caller (smartSelectAtX:y:) is logical, and
    // the visual gesture entry (smartSelectAtAbsoluteCoord:ignoringNewlines:)
    // converts before calling us. Converting again here double-converted and picked
    // the mirror-image word on a right-to-left line.
    if (respectDividers) {
        [extractor restrictToLogicalWindowIncludingCoord:coord];
    }
    VT100GridWindowedRange relativeRange;
    SmartMatch *result = [extractor smartSelectionAt:coord
                                           withRules:[self.delegate urlActionHelperSmartSelectionRules:self]
                                      actionRequired:actionRequired
                                               range:&relativeRange
                                    ignoringNewlines:ignoringNewlines];
    if (result) {
        *rangePtr = VT100GridAbsWindowedRangeFromWindowedRange(relativeRange,
                                                               totalScrollbackOverflow);
    } else if (relativeRange.coordRange.start.x >= 0 &&
               coord.x >= [extractor lengthOfLine:coord.y]) {
        // In trailing nulls - use word selection fallback result
        *rangePtr = VT100GridAbsWindowedRangeFromWindowedRange(relativeRange,
                                                               totalScrollbackOverflow);
    } else {
        *rangePtr = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(-1, -1, -1, -1), -1, -1);
    }
    return result;
}

- (void)openSemanticHistoryPath:(NSString *)path
                  orRawFilename:(NSString *)rawFileName
                       fragment:(NSString *)fragment
                         target:(NSString *)target
               workingDirectory:(NSString *)workingDirectory
                     lineNumber:(NSString *)lineNumber
                   columnNumber:(NSString *)columnNumber
                         prefix:(NSString *)prefix
                         suffix:(NSString *)suffix
                     completion:(void (^)(BOOL ok))completion {
    NSDictionary *subs = [self semanticHistorySubstitutionsWithPrefix:prefix
                                                               suffix:suffix
                                                                 path:path
                                                     workingDirectory:workingDirectory
                                                           lineNumber:lineNumber
                                                         columnNumber:columnNumber];
    [self.semanticHistoryController openPath:path
                               orRawFilename:rawFileName
                                    fragment:fragment
                                      target:target
                               substitutions:subs
                                       scope:[self.delegate urlActionHelperScope:self]
                                  lineNumber:lineNumber
                                columnNumber:columnNumber
                                      window:self.delegate.urlActionHelperWindow
                                  completion:completion];
}

- (void)smartSelectAndMaybeCopyWithEvent:(NSEvent *)event
                        ignoringNewlines:(BOOL)ignoringNewlines {
    const VT100GridAbsCoord coord = [self.delegate urlActionHelper:self absCoordForEvent:event allowRightMarginOverflow:NO];

    [self smartSelectAtAbsoluteCoord:coord ignoringNewlines:ignoringNewlines];
    [self.delegate urlActionHelperCopySelectionIfNeeded:self];
}

#pragma mark - Open Target

// If iTerm2 is the handler for the scheme, then the profile is launched directly.
// Otherwise it's passed to the OS to launch.
- (void)openURL:(NSURL *)url
         target:(NSString *)target
   inBackground:(BOOL)background
workingDirectory:(NSString *)workingDirectory
          style:(iTermOpenStyle)style {
    // The URL can embed credentials in its userinfo (user:password@host); redact it
    // for the ring while leaving the opt-in debug log complete.
    RLog(@"openURL:%@ inBackground:%@", RLogRedact(url, url.it_redactedDescription), @(background));

    Profile *profile = [[iTermLaunchServices sharedInstance] profileForScheme:[url scheme]];
    if (profile) {
        [self.delegate urlActionHelper:self
        launchProfileInCurrentTerminal:profile
                               withURL:url
                                 style:style];
        return;
    }
    if ([url.scheme isEqualToString:@"file"] && url.fragment) {
        // A fragment that isn't a line location (e.g., an HTML anchor) yields nil line and
        // column, so it is opened with the fragment intact rather than as file:fragment.
        iTermFileURLFragmentLocation *location = [[iTermFileURLFragmentLocation alloc] initWithFragment:url.fragment];
        NSString *lineNumber = location.lineNumber;
        NSString *columnNumber = location.columnNumber;
        DLog(@"File URL fragment %@ parsed as line %@ column %@", url.fragment, lineNumber, columnNumber);
        NSDictionary *subs = [self semanticHistorySubstitutionsWithPrefix:@""
                                                                   suffix:url.path
                                                                     path:url.path
                                                         workingDirectory:workingDirectory
                                                               lineNumber:lineNumber
                                                             columnNumber:columnNumber];
        [self.semanticHistoryController openPath:url.path
                                   orRawFilename:url.path
                                        fragment:url.fragment
                                          target:target
                                   substitutions:subs
                                           scope:[self.delegate urlActionHelperScope:self]
                                      lineNumber:lineNumber
                                    columnNumber:columnNumber
                                          window:self.delegate.urlActionHelperWindow
                                      completion:^(BOOL ignore) {}];
        return;
    }
    if ([url.scheme isEqualToString:@"iterm2"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[[iTermApplication sharedApplication] delegate] handleInternalURL:url];
        });
        return;
    }
    NSString *handlerCommand = [iTermAdvancedSettingsModel urlHandlerCommand];
    if (handlerCommand.length > 0) {
        [self runURLHandlerCommand:handlerCommand forURL:url inBackground:background];
        return;
    }
    if (background) {
        NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
        config.activates = NO;
        [[NSWorkspace sharedWorkspace] it_openURL:url
                                           target:target
                                    configuration:config
                                            style:style
                                           window:self.delegate.urlActionHelperWindow];
    } else {
        [[NSWorkspace sharedWorkspace] it_openURL:url
                                           target:target
                                            style:style
                                           window:self.delegate.urlActionHelperWindow];
    }
}

// Runs the user-configured urlHandlerCommand advanced setting (an interpolated
// string) as a background task whose output goes to the Script Console. The
// clicked URL is exposed as \(url) and whether the user requested a background
// open (by holding option) as \(background), which is 1 or 0. The command is
// responsible for actually opening the URL.
- (void)runURLHandlerCommand:(NSString *)swiftyString forURL:(NSURL *)url inBackground:(BOOL)background {
    iTermVariableScope *scope = [[self.delegate urlActionHelperScope:self] copy];
    iTermVariables *frame = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextNone
                                                              owner:[self.delegate urlActionHelperOwner:self]];
    [scope addVariables:frame toScopeNamed:nil];
    [scope setValue:url.absoluteString forVariableNamed:@"url"];
    [scope setValue:@(background) forVariableNamed:@"background"];

    iTermExpressionEvaluator *evaluator =
        [[iTermExpressionEvaluator alloc] initWithInterpolatedString:swiftyString scope:scope];
    __weak __typeof(self) weakSelf = self;
    [evaluator evaluateWithTimeout:5
                sideEffectsAllowed:YES
                        completion:^(iTermExpressionEvaluator *evaluator) {
        NSString *command = [NSString castFrom:evaluator.value];
        if (command.length == 0) {
            RLog(@"urlHandlerCommand evaluated to an empty string; not running. error=%@", evaluator.error);
            return;
        }
        [weakSelf launchURLHandlerCommand:command];
    }];
}

- (void)launchURLHandlerCommand:(NSString *)command {
    DLog(@"Run urlHandlerCommand: /bin/sh -c %@", command);
    // iTermBackgroundCommandRunner streams the command's output to the Script
    // Console and keeps itself alive until it finishes.
    iTermBackgroundCommandRunner *runner =
        [[iTermBackgroundCommandRunner alloc] initWithCommand:command
                                                        shell:[self.delegate urlActionHelperShell:self]
                                                        title:NSLocalizedStringWithDefaultValue(@"URLActionHelper.URLHandlerTitle", nil, [NSBundle mainBundle], @"URL Handler", @"Title of the background runner that executes a URL handler command.")];
    runner.notificationTitle = NSLocalizedStringWithDefaultValue(@"URLActionHelper.URLHandlerCommandFailed", nil, [NSBundle mainBundle], @"URL Handler Command Failed", @"Notification title shown when a URL handler command fails.");
    [runner run];
}

- (void)finishOpeningTargetWithEvent:(NSEvent *)event
                               coord:(VT100GridCoord)coord
                        inBackground:(BOOL)openInBackground
                               style:(iTermOpenStyle)style
                              action:(URLAction *)action
                          generation:(NSInteger)generation
                smartSelectionActionsOnly:(BOOL)smartSelectionActionsOnly {
    if (generation != _openTargetGeneration) {
        DLog(@"Canceled open target for generation %@", @(generation));
        return;
    }

    iTermTextExtractor *extractor = [self.delegate urlActionHelperNewTextExtractor:self];
    if ([iTermAdvancedSettingsModel restrictSemanticHistoryPrefixAndSuffixToLogicalWindow]) {
        [extractor restrictToLogicalWindowIncludingCoord:coord];
    }

    RLog(@"openTargetWithEvent generation %@ has action=%@", @(generation), action);
    if (smartSelectionActionsOnly && action.actionType != kURLActionSmartSelectionAction) {
        DLog(@"Ignoring non-smart-selection action %@ because only smart selection actions are allowed", action);
        return;
    }
    if (action) {
        switch (action.actionType) {
            case kURLActionOpenExistingFile: {
                iTermLocatedString *locatedPrefix = [extractor wrappedLocatedStringAt:coord
                                                                              forward:NO
                                                                  respectHardNewlines:![self ignoreHardNewlinesInURLs]
                                                                             maxChars:[iTermAdvancedSettingsModel maxSemanticHistoryPrefixOrSuffix]
                                                                    continuationChars:nil
                                                                  convertNullsToSpace:YES];
                NSString *extendedPrefix = locatedPrefix.string;

                iTermLocatedString *locatedSuffix = [extractor wrappedLocatedStringAt:coord
                                                                              forward:YES
                                                                  respectHardNewlines:![self ignoreHardNewlinesInURLs]
                                                                             maxChars:[iTermAdvancedSettingsModel maxSemanticHistoryPrefixOrSuffix]
                                                                    continuationChars:nil
                                                                  convertNullsToSpace:YES];
                NSString *extendedSuffix = locatedSuffix.string;

                __weak __typeof(self) weakSelf = self;
                [self openSemanticHistoryPath:action.fullPath
                                orRawFilename:action.rawFilename
                                     fragment:nil
                                       target:nil
                             workingDirectory:action.workingDirectory
                                   lineNumber:action.lineNumber
                                 columnNumber:action.columnNumber
                                       prefix:extendedPrefix
                                       suffix:extendedSuffix
                                   completion:^(BOOL ok) {
                                       if (!ok) {
                                           // The file couldn't be opened, so see if the text is a URL
                                           // with an explicit scheme. Don't guess one: src/main.c is a
                                           // missing file, not a website.
                                           [weakSelf findUrlInString:action.string
                                                 andOpenInBackground:openInBackground
                                                               style:style
                                                      guessingScheme:NO];
                                       }
                                   }];
                break;
            }
            case kURLActionOpenURL: {
                NSURL *url = [NSURL URLWithUserSuppliedString:action.string];
                if ([url.scheme isEqualToString:@"file"] &&
                    url.host.length > 0 &&
                    url.path.length > 0 &&
                    ![NSHost it_hostnameIsThisMachine:url.host]) {
                    SCPPath *path = [[SCPPath alloc] init];
                    path.path = url.path;
                    path.hostname = url.host;
                    path.username = [self.class usernameToDownloadFileOnHost:url.host];
                    if (path.username == nil) {
                        return;
                    }
                    [self downloadFileAtSecureCopyPath:path
                                           displayName:url.path.lastPathComponent
                                        locationInView:action.visualRange.coordRange];
                } else {
                    [self openURL:url
                           target:action.target
                     inBackground:openInBackground
                 workingDirectory:action.workingDirectory
                            style:style];
                }
                break;
            }

            case kURLActionSmartSelectionAction: {
                DLog(@"Run smart selection selector %@", NSStringFromSelector(action.selector));
                [self.smartSelectionActionTarget it_performNonObjectReturningSelector:action.selector
                                                                           withObject:action];
                break;
            }

            case kURLActionOpenImage:
                DLog(@"Open image");
                [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:[(id<iTermImageInfoReading>)action.identifier nameForNewSavedTempFile]]];
                break;

            case kURLActionSecureCopyFile:
                DLog(@"Secure copy file.");
                [self downloadFileAtSecureCopyPath:action.identifier
                                       displayName:action.string
                                    locationInView:action.visualRange.coordRange];
                break;

            case kURLActionShowCommandInfo:
                [self.delegate urlActionHelperShowCommandInfoForMark:action.mark
                                                               coord:action.coord];
                break;
        }
    }
}

#pragma mark - Semantic History

- (NSDictionary *)semanticHistorySubstitutionsWithPrefix:(NSString *)prefix
                                                  suffix:(NSString *)suffix
                                                    path:(NSString *)path
                                        workingDirectory:(NSString *)workingDirectory
                                              lineNumber:(NSString *)lineNumber
                                            columnNumber:(NSString *)columnNumber {
    return
    @{ kSemanticHistoryPrefixSubstitutionKey: [prefix stringEscapedForBash] ?: @"",
       kSemanticHistorySuffixSubstitutionKey: [suffix stringEscapedForBash] ?: @"",
       kSemanticHistoryPathSubstitutionKey: [path stringEscapedForBash] ?: @"",
       kSemanticHistoryWorkingDirectorySubstitutionKey: [workingDirectory stringEscapedForBash] ?: @"",
       kSemanticHistoryLineNumberKey: lineNumber ?: @"",
       kSemanticHistoryColumnNumberKey: columnNumber ?: @""
       };
}

#pragma mark - Secure Copy

+ (NSString *)usernameToDownloadFileOnHost:(NSString *)host {
    NSTextField *input = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 24)];
    [input setStringValue:NSUserName()];

    iTermWarning *warning = [[iTermWarning alloc] init];
    warning.heading = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"URLActionHelper.EnterUsernameForHost", nil, [NSBundle mainBundle], @"Enter username for host %@ to download file with scp", @"Prompt asking for the username to use when downloading a file with scp. %@ is the host name."), host];
    warning.title = @"";
    warning.actionLabels = @[ iTermLocalizedOK(), iTermLocalizedCancel() ];
    warning.cancelLabel = iTermLocalizedCancel();
    warning.warningType = kiTermWarningTypePersistent;
    warning.accessory = input;
    warning.remoteInputs = @[ [iTermWarningRemoteInput textInputWithIdentifier:@"username" label:nil textField:input] ];
    warning.initialFirstResponder = input;
    const iTermWarningSelection selection = [warning runModal];
    if (selection == kiTermWarningSelection0) {
        [input validateEditing];
        return [[input stringValue] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    }
    return nil;
}

#pragma mark - Smart Selection

- (void)smartSelectWithEvent:(NSEvent *)event {
    const VT100GridAbsCoord coord = [self.delegate urlActionHelper:self
                                                  absCoordForEvent:event
                                          allowRightMarginOverflow:NO];
    [self smartSelectAtAbsoluteCoord:coord ignoringNewlines:NO];
}

- (BOOL)smartSelectAtAbsoluteCoord:(VT100GridAbsCoord)visualCoord ignoringNewlines:(BOOL)ignoringNewlines {
    // The gesture entry points (right-click "Smart Select", pointer-gesture smart
    // select) hand us a VISUAL coordinate, but the shared 5-arg method works in
    // LOGICAL space (as do its interactive callers). Convert here, once, so the
    // gesture path lands on the right token on a right-to-left line. A no-op unless
    // the line is bidi-reordered.
    VT100GridAbsCoord coord = visualCoord;
    if ([iTermPreferences bidiEnabled]) {
        const long long overflow = [self.delegate urlActionTotalScrollbackOverflow:self];
        BOOL ok = NO;
        const VT100GridCoord relativeVisual = VT100GridCoordFromAbsCoord(visualCoord, overflow, &ok);
        if (ok) {
            iTermTextExtractor *extractor = [self.delegate urlActionHelperNewTextExtractor:self];
            extractor.supportBidi = YES;
            const VT100GridCoord relativeLogical = [extractor logicalCoordForVisualCoord:relativeVisual];
            coord = VT100GridAbsCoordFromCoord(relativeLogical, overflow);
        }
    }
    VT100GridAbsWindowedRange range;
    SmartMatch *smartMatch = [self smartSelectAtAbsoluteCoord:coord
                                                           to:&range
                                             ignoringNewlines:ignoringNewlines
                                               actionRequired:NO
                                              respectDividers:[[iTermUserDefaults userDefaults] boolForKey:kSelectionRespectsSoftBoundariesKey]];

    iTermSelection *selection = [self.delegate urlActionHelperSelection:self];
    // `range` is LOGICAL. Commit it directly instead of driving a character-mode
    // live selection and then flipping to smart mode: that left the live range
    // flagged visual (character + bidi), so on a right-to-left line it was re-mapped
    // and selected the wrong cells. character mode when ignoring newlines still lets
    // shift-click extend; smart mode otherwise (see the note that used to live here).
    const iTermSelectionMode mode = ignoringNewlines ? kiTermSelectionModeCharacter : kiTermSelectionModeSmart;
    [selection setSelectedLogicalRange:range mode:mode];
    return smartMatch != nil;
}

@end
