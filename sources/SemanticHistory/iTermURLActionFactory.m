//
//  iTermURLActionFactory.m
//  iTerm2
//
//  Created by George Nachman on 2/26/17.
//
//

#import "iTermURLActionFactory.h"
#import "iTermURLActionFactory+Testing.h"

#import "ContextMenuActionPrefsController.h"
#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermCancelable.h"
#import "iTermLaunchServices.h"
#import "iTermLocatedString.h"
#import "iTermPathFinder.h"
#import "iTermSemanticHistoryController.h"
#import "iTermSlowOperationGateway.h"
#import "iTermTextExtractor.h"
#import "iTermURLStore.h"
#import "NSCharacterSet+iTerm.h"
#import "NSStringITerm.h"
#import "NSURL+iTerm.h"
#import "RegexKitLite.h"
#import "SmartSelectionController.h"
#import "URLAction.h"
#import "VT100RemoteHost.h"

typedef enum {
    iTermURLActionFactoryPhasePrompt,
    iTermURLActionFactoryPhaseHypertextLink,
    iTermURLActionFactoryPhaseExistingFile,
    iTermURLActionFactoryPhaseExistingFileRespectingHardNewlines,
    iTermURLActionFactoryPhaseSmartSelectionAction,
    iTermURLActionFactoryPhaseAnyStringSemanticHistory,
    iTermURLActionFactoryPhaseURLLike,
    iTermURLActionFactoryPhaseSecureCopy,
    iTermURLActionFactoryPhaseFailed
} iTermURLActionFactoryPhase;

@interface iTermURLActionFactory()
@property (nonatomic) VT100GridCoord coord;
@property (nonatomic) BOOL respectHardNewlines;
@property (nonatomic) BOOL alternate;
@property (nonatomic, copy) NSString *workingDirectory;
@property (nonatomic, strong) id<VT100RemoteHostReading> remoteHost;
@property (nonatomic, strong) iTermVariableScope *scope;
@property (nonatomic, strong) id<iTermObject> owner;
@property (nonatomic, copy) NSDictionary<NSNumber *, NSString *> *selectors;
@property (nonatomic, copy) NSArray *rules;
@property (nonatomic, strong) iTermTextExtractor *extractor;
@property (nonatomic, strong) iTermSemanticHistoryController *semanticHistoryController;
@property (nonatomic, copy) SCPPath *(^pathFactory)(NSString *, int);
@property (nonatomic, copy) void (^completion)(URLAction *);
@property (nonatomic) iTermURLActionFactoryPhase phase;
@property (nonatomic) BOOL workingDirectoryIsLocal;

@property (nonatomic, strong) iTermLocatedString *locatedPrefix;
@property (nonatomic, strong) iTermLocatedString *locatedSuffix;
@end

static NSMutableArray<iTermURLActionFactory *> *sFactories;

// A dotted-quad IPv4 address.
static NSString *const iTermIPv4AddressRegex = @"(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])";
// A hostname with at least two components. Labels may use any letter or digit so that
// internationalized domain names like 例子.测试 qualify; they get IDN-encoded later.
static NSString *const iTermDottedHostnameRegex = @"(([\\p{L}\\p{N}]|[\\p{L}\\p{N}][\\p{L}\\p{N}\\-]*[\\p{L}\\p{N}])\\.)+([\\p{L}\\p{N}]|[\\p{L}\\p{N}][\\p{L}\\p{N}\\-]*[\\p{L}\\p{N}])";
// A TCP port number.
static NSString *const iTermPortRegex = @"[1-9][0-9]{0,4}";

static NSString *iTermAnchored(NSString *regex) {
    return [NSString stringWithFormat:@"^%@$", regex];
}

@implementation iTermURLActionFactory {
    BOOL _finished;
    BOOL _canceled;
    id<iTermCancelable> _pathFinderCanceler;
}

+ (instancetype)urlActionAtCoord:(VT100GridCoord)coord
             respectHardNewlines:(BOOL)respectHardNewlines
                       alternate:(BOOL)alternate
                workingDirectory:(NSString *)workingDirectory
                           scope:(iTermVariableScope *)scope
                           owner:(id<iTermObject>)owner
                      remoteHost:(id<VT100RemoteHostReading>)remoteHost
                       selectors:(NSDictionary<NSNumber *, NSString *> *)selectors
                           rules:(NSArray *)rules
                       extractor:(iTermTextExtractor *)extractor
       semanticHistoryController:(iTermSemanticHistoryController *)semanticHistoryController
                     pathFactory:(SCPPath *(^)(NSString *, int))pathFactory
                      completion:(void (^)(URLAction *))completion {
    DLog(@"URLActionFactory start at %@", VT100GridCoordDescription(coord));

    iTermURLActionFactory *factory = [[iTermURLActionFactory alloc] init];
    factory.coord = coord;
    factory.respectHardNewlines = respectHardNewlines;
    factory.alternate = alternate;
    factory.workingDirectory = workingDirectory;
    factory.remoteHost = remoteHost;
    factory.scope = scope;
    factory.owner = owner;
    factory.selectors = selectors;
    factory.rules = rules;
    factory.extractor = extractor;
    factory.semanticHistoryController = semanticHistoryController;
    factory.pathFactory = pathFactory;
    factory.completion = completion;
    factory.phase = iTermURLActionFactoryPhasePrompt;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sFactories = [NSMutableArray array];
    });
    DLog(@"Created %@", self);

    [sFactories addObject:factory];
    [factory tryCurrentPhase];
    return factory;
}

+ (NSURL *)openableURLAtCoord:(VT100GridCoord)coord
          respectHardNewlines:(BOOL)respectHardNewlines
                    extractor:(iTermTextExtractor *)extractor {
    const NSInteger maxChars = [iTermAdvancedSettingsModel maxSemanticHistoryPrefixOrSuffix];
    iTermLocatedString *locatedPrefix =
        [extractor wrappedLocatedStringAt:coord
                                  forward:NO
                      respectHardNewlines:respectHardNewlines
                                 maxChars:maxChars
                        continuationChars:[NSMutableIndexSet indexSet]
                      convertNullsToSpace:NO];
    iTermLocatedString *locatedSuffix =
        [extractor wrappedLocatedStringAt:coord
                                  forward:YES
                      respectHardNewlines:respectHardNewlines
                                 maxChars:maxChars
                        continuationChars:[NSMutableIndexSet indexSet]
                      convertNullsToSpace:NO];
    NSString *joined = [locatedPrefix.string stringByAppendingString:locatedSuffix.string];
    NSString *candidate = [self urlLikeStringInString:joined
                                         aroundOffset:locatedPrefix.string.length
                                                range:NULL
                                          prefixChars:NULL];
    if (candidate.length == 0) {
        return nil;
    }
    // Require an explicit scheme so we don't offer to copy a bare hostname or a local
    // filename (which ⌘-click resolves via Semantic History, something we can't do
    // synchronously here). Then confirm the OS has a handler for it, matching the
    // openability test ⌘-click uses, except that any file URL passes: asking about one
    // would touch the filesystem on the main thread.
    NSURL *url = [NSURL URLWithUserSuppliedString:candidate];
    if (url.scheme.length == 0) {
        return nil;
    }
    if (![self urlIsOpenableWithoutTouchingFilesystem:url]) {
        return nil;
    }
    return url;
}

// Whether LaunchServices has an app for `url`, asked on the calling thread. It never asks about a
// file URL: for one of those LaunchServices reads the file's extended attributes, which never
// returns if the file is on a hung network mount (issue 13327). Any file URL counts as openable
// instead, as in +urlHasOpenableScheme:. Use -checkIfURLIsOpenable:completion: to ask
// LaunchServices about a file URL safely.
+ (BOOL)urlIsOpenableWithoutTouchingFilesystem:(NSURL *)url {
    if (url.isFileURL) {
        return YES;
    }
    return [[NSWorkspace sharedWorkspace] URLForApplicationToOpenURL:url] != nil;
}

// Like +urlIsOpenableWithoutTouchingFilesystem: but really asks LaunchServices about a file URL,
// in the pidinfo service where a hung filesystem can't block the main thread. The completion may
// run synchronously.
+ (void)checkIfURLIsOpenable:(NSURL *)url completion:(void (^)(BOOL openable))completion {
    if (!url.isFileURL) {
        completion([self urlIsOpenableWithoutTouchingFilesystem:url]);
        return;
    }
    DLog(@"Ask pidinfo for the default app for %@", url);
    [[iTermSlowOperationGateway sharedInstance] fetchDefaultApplicationForURL:url
                                                                   completion:^(NSURL *appURL) {
        DLog(@"Default app for %@ is %@", url, appURL);
        completion(appURL != nil);
    }];
}

- (void)cancelOperation {
    DLog(@"Cancel %@", self);
    _canceled = YES;
    [_pathFinderCanceler cancelOperation];
    [sFactories removeObject:self];
}

- (iTermTextExtractor *)extractor {
    VT100GridRange logicalWindow = _extractor.logicalWindow;
    const int width = [_extractor.dataSource width];
    if (logicalWindow.location >= width) {
        logicalWindow.location = MAX(0, width - 1);
    }
    if (logicalWindow.location + logicalWindow.length > width) {
        logicalWindow.length = width - logicalWindow.location;
    }
    _extractor.logicalWindow = logicalWindow;
    return _extractor;
}

// This is eventually called unless the operation is canceled.
- (void)completeWithAction:(URLAction *)action {
    DLog(@"Phase completed successfully with action %@", action);
    _finished = YES;
    self.completion(action);
    [sFactories removeObject:self];
}

- (void)fail {
    DLog(@"Phase failed");
    self.phase = [self phaseAfter:self.phase];
    [self tryCurrentPhase];
}

- (iTermURLActionFactoryPhase)phaseAfter:(iTermURLActionFactoryPhase)phase {
    if ([iTermAdvancedSettingsModel disableSmartSelectionActionsOnClick]) {
        switch (phase) {
            case iTermURLActionFactoryPhasePrompt:
                return iTermURLActionFactoryPhaseHypertextLink;
            case iTermURLActionFactoryPhaseHypertextLink:
                return iTermURLActionFactoryPhaseExistingFile;
            case iTermURLActionFactoryPhaseExistingFile:
                return iTermURLActionFactoryPhaseExistingFileRespectingHardNewlines;
            case iTermURLActionFactoryPhaseExistingFileRespectingHardNewlines:
                return iTermURLActionFactoryPhaseAnyStringSemanticHistory;
            case iTermURLActionFactoryPhaseAnyStringSemanticHistory:
                return iTermURLActionFactoryPhaseURLLike;
            case iTermURLActionFactoryPhaseURLLike:
                return iTermURLActionFactoryPhaseSecureCopy;
            case iTermURLActionFactoryPhaseSecureCopy:
                return iTermURLActionFactoryPhaseFailed;
            case iTermURLActionFactoryPhaseFailed:
                return iTermURLActionFactoryPhaseFailed;

            case iTermURLActionFactoryPhaseSmartSelectionAction:
            default:
                return iTermURLActionFactoryPhaseFailed;
        }
    }
    if ([iTermAdvancedSettingsModel prioritizeSmartSelectionActions]) {
        switch (phase) {
            case iTermURLActionFactoryPhasePrompt:
                return iTermURLActionFactoryPhaseHypertextLink;
            case iTermURLActionFactoryPhaseHypertextLink:
                return iTermURLActionFactoryPhaseSmartSelectionAction;
            case iTermURLActionFactoryPhaseSmartSelectionAction:
                return iTermURLActionFactoryPhaseExistingFile;
            case iTermURLActionFactoryPhaseExistingFile:
                return iTermURLActionFactoryPhaseExistingFileRespectingHardNewlines;
            case iTermURLActionFactoryPhaseExistingFileRespectingHardNewlines:
                return iTermURLActionFactoryPhaseAnyStringSemanticHistory;
            case iTermURLActionFactoryPhaseAnyStringSemanticHistory:
                return iTermURLActionFactoryPhaseURLLike;
            case iTermURLActionFactoryPhaseURLLike:
                return iTermURLActionFactoryPhaseSecureCopy;
            case iTermURLActionFactoryPhaseSecureCopy:
                return iTermURLActionFactoryPhaseFailed;
            case iTermURLActionFactoryPhaseFailed:
                return iTermURLActionFactoryPhaseFailed;
            default:
                return iTermURLActionFactoryPhaseFailed;
        }
    }
    return phase + 1;
}

- (void)tryCurrentPhase {
    if (self.extractor.dataSource == nil) {
        [self completeWithAction:nil];
        return;
    }
    DLog(@"Try phase %@", @(self.phase));
    switch (self.phase) {
        case iTermURLActionFactoryPhasePrompt:
            [self tryPrompt];
            break;
        case iTermURLActionFactoryPhaseHypertextLink:
            [self tryHypertextLink];
            break;
        case iTermURLActionFactoryPhaseExistingFile:
            [self tryExistingFileForceRespectingHardNewlines:NO];
            break;
        case iTermURLActionFactoryPhaseExistingFileRespectingHardNewlines:
            [self tryExistingFileForceRespectingHardNewlines:YES];
            break;
        case iTermURLActionFactoryPhaseSmartSelectionAction:
            [self trySmartSelectionAction];
            break;
        case iTermURLActionFactoryPhaseAnyStringSemanticHistory:
            [self tryAnyStringSemanticHistory];
            break;
        case iTermURLActionFactoryPhaseURLLike:
            [self tryURLLike];
            break;
        case iTermURLActionFactoryPhaseSecureCopy:
            [self trySecureCopy];
            break;
        case iTermURLActionFactoryPhaseFailed:
            [self completeWithAction:nil];
            break;
    }
}

- (void)tryPrompt {
    if (![iTermAdvancedSettingsModel enableCmdClickPromptForShowCommandInfo]) {
        [self fail];
        return;
    }
    URLAction *action = [self urlActionForPrompt];
    if (action) {
        [self completeWithAction:action];
    } else {
        [self fail];
    }
}
- (void)tryHypertextLink {
    URLAction *action;
    action = [self urlActionForHypertextLink];
    if (action) {
        [self completeWithAction:action];
    } else {
        [self fail];
    }
}

- (void)tryExistingFileForceRespectingHardNewlines:(BOOL)forceRespect {
    if (forceRespect && self.respectHardNewlines) {
        // No need to force it
        [self fail];
        return;
    }
    iTermLocatedString *locatedPrefix =
        [self.extractor wrappedLocatedStringAt:self.coord
                                       forward:NO
                           respectHardNewlines:forceRespect || self.respectHardNewlines
                                      maxChars:[iTermAdvancedSettingsModel maxSemanticHistoryPrefixOrSuffix]
                             continuationChars:[NSMutableIndexSet indexSet]
                           convertNullsToSpace:NO];
    if (!self.locatedPrefix) {
        self.locatedPrefix = locatedPrefix;
    }

    iTermLocatedString *locatedSuffix =
        [self.extractor wrappedLocatedStringAt:self.coord
                                       forward:YES
                           respectHardNewlines:forceRespect || self.respectHardNewlines
                                      maxChars:[iTermAdvancedSettingsModel maxSemanticHistoryPrefixOrSuffix]
                             continuationChars:[NSMutableIndexSet indexSet]
                           convertNullsToSpace:NO];
    if (!self.locatedSuffix) {
        self.locatedSuffix = locatedSuffix;
    }

    [self urlActionForExistingFileWithPrefix:locatedPrefix
                                      suffix:locatedSuffix
                                  completion:^(URLAction *action, BOOL workingDirectoryIsLocal) {
        self.workingDirectoryIsLocal = workingDirectoryIsLocal;
        if (action) {
            [self completeWithAction:action];
        } else {
            [self fail];
        }
    }];
}

- (void)trySmartSelectionAction {
    [self computeURLActionForSmartSelection:^(URLAction *action) {
        if (action) {
            [self completeWithAction:action];
        } else {
            [self fail];
        }
    }];
}

- (void)tryAnyStringSemanticHistory {
    URLAction *action = [self urlActionForAnyStringSemanticHistory];
    if (action) {
        [self completeWithAction:action];
    } else {
        [self fail];
    }
}

- (void)tryURLLike {
    // No luck. Look for something vaguely URL-like.
    [self urlActionForURLLikeWithCompletion:^(URLAction *action) {
        if (self->_canceled) {
            DLog(@"Canceled while checking a URL-like string");
            return;
        }
        // If the session went away, the action is nil and the next phase finishes.
        if (action) {
            [self completeWithAction:action];
        } else {
            [self fail];
        }
    }];
}

- (void)trySecureCopy {
    // TODO: We usually don't get here because "foo.txt" looks enough like a URL that we do a DNS
    // lookup and fail. It'd be nice to fallback to an SCP file path.
    // See if we can conjure up a secure copy path.
    URLAction *action = [self urlActionWithSecureCopy];
    if (action) {
        [self completeWithAction:action];
    } else {
        [self fail];
    }
}

#pragma mark - Sub-factories

- (URLAction *)urlActionForPrompt {
    return [iTermURLActionFactory urlActionForPromptAtCoord:self.coord extractor:self.extractor];
}

+ (URLAction *)urlActionForPromptAtCoord:(VT100GridCoord)coord
                               extractor:(iTermTextExtractor *)extractor {
    if (![iTermAdvancedSettingsModel enableCmdClickPromptForShowCommandInfo]) {
        return nil;
    }
    VT100GridWindowedRange range = { 0 };
    id<VT100ScreenMarkReading> mark = [extractor.dataSource commandMarkAt:coord
                                                          mustHaveCommand:YES
                                                                    range:&range];
    if (!mark ||
        mark.promptRange.start.x < 0 ||
        !mark.firstLineOfCommand ||
        !VT100GridWindowedRangeContainsCoord(range, coord)) {
        return nil;
    }
    URLAction *action = [URLAction actionToShowCommandInfoForMark:mark
                                                            coord:coord];
    action.logicalRange = range;
    action.visualRange = [extractor visualWindowedRangeForLogical:action.logicalRange];
    return action;
}
- (URLAction *)urlActionForHypertextLink {
    URLAction *action = [iTermURLActionFactory urlActionForHypertextLinkAtCoord:self.coord
                                                                      extractor:self.extractor];
    // file: URLs with a fragment go through semantic history and therefore need a workingDirectory.
    action.workingDirectory = self.workingDirectory;
    return action;
}

+ (URLAction *)urlActionForHypertextLinkAtCoord:(VT100GridCoord)coord
                                      extractor:(iTermTextExtractor *)extractor {
    iTermExternalAttribute *oea = [extractor externalAttributesAt:coord];
    NSString *urlId = nil;
    NSString *target = nil;
    NSURL *url = [extractor urlOfHypertextLinkAt:coord urlId:&urlId target:&target];
    if (url == nil) {
        return nil;
    }
    DLog(@"Found hypertext url %@", url);
    URLAction *action = [URLAction urlActionToOpenURL:url.absoluteString];
    action.hover = YES;
    action.osc8 = YES;
    action.target = target;
    action.logicalRange = [extractor rangeOfCoordinatesAround:coord
                                              maximumDistance:1000
                                                  passingTest:^BOOL(screen_char_t *c,
                                                                    iTermExternalAttribute *ea,
                                                                    VT100GridCoord candidate) {
        if ([NSObject object:ea.url isEqualToObject:oea.url]) {
            return YES;
        }
        NSString *thisId;
        NSString *thisTarget;
        NSURL *thisURL = [extractor urlOfHypertextLinkAt:candidate urlId:&thisId target:&thisTarget];
        // Hover together only if URL, ID, and target are equal.
        return ([thisURL isEqual:url] &&
                (thisId == urlId || [thisId isEqualToString:urlId]) &&
                [NSObject object:thisTarget isEqualToObject:target]);
    }];
    action.visualRange = [extractor visualWindowedRangeForLogical:action.logicalRange];
    return action;
}

- (void)urlActionForExistingFileWithPrefix:(iTermLocatedString *)locatedPrefix
                                  suffix:(iTermLocatedString *)locatedSuffix
                                completion:(void (^)(URLAction *, BOOL workingDirectoryIsLocal))completion {
    NSString *possibleFilePart1 =
    [locatedPrefix.string substringIncludingOffset:[locatedPrefix.string length] - 1
                                  fromCharacterSet:[NSCharacterSet filenameCharacterSet]
                              charsTakenFromPrefix:NULL];

    // Allow quotes and commas in the suffix to pick up Python line numbers like:
    //   File "/path/to/file.py", line 12, in <module>
    NSMutableCharacterSet *suffixCharacterSet = [[NSCharacterSet filenameCharacterSet] mutableCopy];
    [suffixCharacterSet formUnionWithCharacterSet:[NSCharacterSet characterSetWithCharactersInString:@"\","]];

    NSString *possibleFilePart2 =
    [locatedSuffix.string substringIncludingOffset:0
                                  fromCharacterSet:suffixCharacterSet
                              charsTakenFromPrefix:NULL];
    DLog(@"Prefix=%@", possibleFilePart1);
    DLog(@"Suffix=%@", possibleFilePart2);
    DLog(@"URLActionFactory sending request for %@ + %@",
         [possibleFilePart1 substringFromIndex:MAX(10, possibleFilePart1.length) - 10],
         [possibleFilePart2 substringToIndex:MIN(possibleFilePart2.length, 10)]);

    _pathFinderCanceler = [self.semanticHistoryController pathOfExistingFileFoundWithPrefix:possibleFilePart1
                                                                                     suffix:possibleFilePart2
                                                                           workingDirectory:self.workingDirectory
                                                                             trimWhitespace:NO
                                                                                 completion:^(NSString *filename,
                                                                                              int prefixChars,
                                                                                              int suffixChars,
                                                                                              BOOL workingDirectoryIsLocal) {
        DLog(@"Semantic history controller returned filename %@ with %@ prefix and %@ suffix chars", filename, @(prefixChars), @(suffixChars));
        URLAction *action = [self urlActionForFilename:filename
                                         locatedPrefix:locatedPrefix
                                         locatedSuffix:locatedSuffix
                                           prefixChars:prefixChars
                                           suffixChars:suffixChars];
        completion(action, workingDirectoryIsLocal);
    }];
}

- (URLAction *)urlActionForFilename:(NSString *)filename
                      locatedPrefix:(iTermLocatedString *)locatedPrefix
                      locatedSuffix:(iTermLocatedString *)locatedSuffix
                        prefixChars:(int)prefixChars
                        suffixChars:(int)suffixChars {
    if (self.extractor.dataSource == nil) {
        return nil;
    }
    // Don't consider / to be a valid filename because it's useless and single/double slashes are
    // pretty common.
    if (filename.length == 0 ||
        [[filename stringByReplacingOccurrencesOfString:@"//" withString:@"/"] isEqualToString:@"/"]) {
        DLog(@"filename is bogus, reject");
        return nil;
    }

    DLog(@"Accepting filename from brute force search: %@", filename);
    // If you clicked on an existing filename, use it.
    URLAction *action = [URLAction urlActionToOpenExistingFile:filename];
    VT100GridWindowedRange range;

    if (locatedPrefix.gridCoords.count > 0 && prefixChars > 0) {
        NSInteger i = MAX(0, (NSInteger)locatedPrefix.gridCoords.count - prefixChars);
        range.coordRange.start = [locatedPrefix.gridCoords coordAt:i];
    } else {
        // Everything is coming from the suffix (e.g., when mouse is on first char of filename)
        range.coordRange.start = [locatedSuffix.gridCoords  coordAt:0];
    }
    VT100GridCoord lastCoord;
    // Ensure we don't run off the end of suffixCoords if something unexpected happens.
    // Subtract 1 because the 0th index into suffixCoords corresponds to 1 suffix char being used, etc.
    NSInteger i = MIN((NSInteger)locatedSuffix.gridCoords.count - 1, suffixChars - 1);
    if (i >= 0) {
        lastCoord = [locatedSuffix.gridCoords coordAt:i];
    } else {
        // This shouldn't happen, but better safe than sorry
        lastCoord = [locatedPrefix.gridCoords last];
    }
    range.coordRange.end = [self.extractor successorOfCoord:lastCoord];
    range.columnWindow = self.extractor.logicalWindow;
    action.logicalRange = range;
    action.visualRange = [self.extractor visualWindowedRangeForLogical:action.logicalRange];

    NSString *lineNumber = nil;
    NSString *columnNumber = nil;
    action.rawFilename = filename;
    action.fullPath = [self.semanticHistoryController cleanedUpPathFromPath:filename
                                                                     suffix:[locatedSuffix.string substringFromIndex:suffixChars]
                                                           workingDirectory:self.workingDirectory
                                                        extractedLineNumber:&lineNumber
                                                               columnNumber:&columnNumber];
    action.lineNumber = lineNumber;
    action.columnNumber = columnNumber;
    action.workingDirectory = self.workingDirectory;
    return action;
}

- (void)computeURLActionForSmartSelection:(void (^)(URLAction *action))completion {
    // Next, see if smart selection matches anything with an action.
    VT100GridWindowedRange smartRange;
    SmartMatch *smartMatch = [self.extractor smartSelectionAt:self.coord
                                                    withRules:self.rules
                                               actionRequired:YES
                                                        range:&smartRange
                                             ignoringNewlines:!self.respectHardNewlines];
    NSArray *actions = [SmartSelectionController actionsInRule:smartMatch.rule];
    DLog(@"  Smart selection produces these actions: %@", actions);
    if (actions.count) {
        NSString *content = smartMatch.components[0];
        if (!self.respectHardNewlines) {
            content = [content stringByReplacingOccurrencesOfString:@"\n" withString:@""];
        }
        DLog(@"  Actions match this content: %@", content);
        URLAction *action = [URLAction urlActionToPerformSmartSelectionRule:smartMatch.rule
                                                                   onString:content];
        action.logicalRange = smartRange;
        action.visualRange = [self.extractor visualWindowedRangeForLogical:action.logicalRange];
        NSInteger index = 0;
        if (self.alternate && actions.count > 1) {
            DLog(@"Selecting alternate action from %@", actions);
            index = 1;
        }
        ContextMenuActions value = [ContextMenuActionPrefsController actionForActionDict:actions[index]];
        action.selector = NSSelectorFromString(self.selectors[@(value)]);
        if ([ContextMenuActionPrefsController actionForActionDict:actions[index]] == kOpenUrlContextMenuAction) {
            action.hover = YES;
        }
        action.representedObject = @{ iTermSmartSelectionActionContextKeyAction: actions[index],
                                      iTermSmartSelectionActionContextKeyComponents: smartMatch.components,
                                      iTermSmartSelectionActionContextKeyWorkingDirectory: self.workingDirectory ?: [NSNull null],
                                      iTermSmartSelectionActionContextKeyRemoteHost: (id)self.remoteHost ?: [NSNull null]};
        completion(action);
    } else {
        completion(nil);
    }
}

- (URLAction *)urlActionForAnyStringSemanticHistory {
    if (self.semanticHistoryController.activatesOnAnyString) {
        DLog(@"Semantic history accepts any input. Doing a smart match.");
        // Just do smart selection and let Semantic History take it.
        VT100GridWindowedRange smartRange;
        SmartMatch *smartMatch = [self.extractor smartSelectionAt:self.coord
                                                        withRules:self.rules
                                                   actionRequired:NO
                                                            range:&smartRange
                                                 ignoringNewlines:!self.respectHardNewlines];
        if (!VT100GridCoordEquals(smartRange.coordRange.start,
                                  smartRange.coordRange.end)) {
            NSString *name = smartMatch.components[0];
            DLog(@"Good enough for me. name=%@", name);
            URLAction *action = [URLAction urlActionToOpenExistingFile:name];
            action.rawFilename = name;
            action.logicalRange = smartRange;
            action.visualRange = [self.extractor visualWindowedRangeForLogical:action.logicalRange];
            action.fullPath = name;
            action.workingDirectory = self.workingDirectory;
            return action;
        }
    }
    return nil;
}

// Extracts the URL-like substring (with surrounding punctuation, parens, brackets,
// etc. trimmed) from `joined` around `offset`, or nil if none is found. On success,
// outRange is the substring's range within the permissible-character run and
// outPrefixChars is how many of its characters fell in the prefix (before `offset`).
+ (NSString *)urlLikeStringInString:(NSString *)joined
                       aroundOffset:(NSInteger)offset
                              range:(out NSRange *)outRange
                        prefixChars:(out int *)outPrefixChars {
    int prefixChars = 0;
    NSString *possibleUrl = [joined substringIncludingOffset:offset
                                            fromCharacterSet:[NSCharacterSet urlCharacterSet]
                                        charsTakenFromPrefix:&prefixChars];
    DLog(@"String of just permissible chars is <<%@>> with prefix length %d", possibleUrl, prefixChars);

    NSRange range = [possibleUrl rangeOfURLInString];
    if (range.location == NSNotFound) {
        return nil;
    }
    prefixChars -= range.location;
    if (outRange) {
        *outRange = range;
    }
    if (outPrefixChars) {
        *outPrefixChars = prefixChars;
    }
    return [possibleUrl substringWithRange:range];
}

- (void)extendLocatedSuffixIfURLRunReachesWindowEnd {
    [iTermURLActionFactory extendLocatedSuffix:self.locatedSuffix
                                        prefix:self.locatedPrefix
                           respectHardNewlines:self.respectHardNewlines
                                     extractor:self.extractor];
}

// If the run of URL-legal characters around the click reaches the end of the captured suffix
// window, the URL may have been cut off (the window is bounded by maxSemanticHistoryPrefixOrSuffix
// and a ±10-line clamp). Rather than re-run matching on an ever-larger window, walk the grid
// forward from the last captured character, consuming URL-legal characters until a separator (or the
// 100 KB backstop), and append them to the located suffix so extraction below sees the whole URL.
+ (void)extendLocatedSuffix:(iTermLocatedString *)locatedSuffix
                     prefix:(iTermLocatedString *)locatedPrefix
        respectHardNewlines:(BOOL)respectHardNewlines
                  extractor:(iTermTextExtractor *)extractor {
    NSCharacterSet *const urlCharacterSet = [NSCharacterSet urlCharacterSet];
    NSString *joined = [locatedPrefix.string stringByAppendingString:locatedSuffix.string];
    int prefixChars = 0;
    NSString *possibleUrl = [joined substringIncludingOffset:locatedPrefix.string.length
                                            fromCharacterSet:urlCharacterSet
                                        charsTakenFromPrefix:&prefixChars];
    const NSInteger suffixChars = (NSInteger)possibleUrl.length - prefixChars;
    if (suffixChars <= 0 ||
        suffixChars < (NSInteger)locatedSuffix.string.length ||
        locatedSuffix.gridCoords.count == 0) {
        return;
    }
    const int maxURLLength = 100 * 1024;
    const VT100GridCoord lastCoord =
        [locatedSuffix.gridCoords coordAt:locatedSuffix.gridCoords.count - 1];
    iTermLocatedString *extension =
        [extractor locatedStringByWalkingForwardFrom:lastCoord
                                        characterSet:urlCharacterSet
                                            maxChars:maxURLLength
                                 respectHardNewlines:respectHardNewlines];
    if (extension.length > 0) {
        DLog(@"URL ran to end of suffix window; extended by %@ chars", @(extension.length));
        [locatedSuffix appendLocatedString:extension];
    }
}

// The URL-like string ⌘-click detects at `coord`, including the same forward-window extension the
// asynchronous ⌘-click path applies. This is the synchronous heart of
// -urlActionForURLLikeWithCompletion: (capture the prefix/suffix around the click, extend past the
// capture window if the run reaches its edge, then pull the URL-like substring out of the joined
// text) with none of the scheme guessing or openability probing that follows. Exposed for unit
// tests.
+ (NSString *)urlLikeStringAtCoord:(VT100GridCoord)coord
                respectHardNewlines:(BOOL)respectHardNewlines
                          extractor:(iTermTextExtractor *)extractor {
    const NSInteger maxChars = [iTermAdvancedSettingsModel maxSemanticHistoryPrefixOrSuffix];
    iTermLocatedString *locatedPrefix =
        [extractor wrappedLocatedStringAt:coord
                                  forward:NO
                      respectHardNewlines:respectHardNewlines
                                 maxChars:maxChars
                        continuationChars:[NSMutableIndexSet indexSet]
                      convertNullsToSpace:NO];
    iTermLocatedString *locatedSuffix =
        [extractor wrappedLocatedStringAt:coord
                                  forward:YES
                      respectHardNewlines:respectHardNewlines
                                 maxChars:maxChars
                        continuationChars:[NSMutableIndexSet indexSet]
                      convertNullsToSpace:NO];
    [self extendLocatedSuffix:locatedSuffix
                       prefix:locatedPrefix
          respectHardNewlines:respectHardNewlines
                    extractor:extractor];
    NSString *joined = [locatedPrefix.string stringByAppendingString:locatedSuffix.string];
    return [self urlLikeStringInString:joined
                         aroundOffset:locatedPrefix.string.length
                                range:NULL
                          prefixChars:NULL];
}

// The completion may run synchronously.
- (void)urlActionForURLLikeWithCompletion:(void (^)(URLAction * _Nullable action))completion {
    [self extendLocatedSuffixIfURLRunReachesWindowEnd];
    NSString *joined = [self.locatedPrefix.string stringByAppendingString:self.locatedSuffix.string];
    DLog(@"Smart selection found nothing. Look for URL-like things in %@ around offset %d",
         joined, (int)[self.locatedPrefix.string length]);
    NSRange rangeWithoutNearbyPunctuation = { NSNotFound, 0 };
    int prefixChars = 0;
    NSString *stringWithoutNearbyPunctuation =
        [iTermURLActionFactory urlLikeStringInString:joined
                                        aroundOffset:[self.locatedPrefix.string length]
                                               range:&rangeWithoutNearbyPunctuation
                                         prefixChars:&prefixChars];
    if (!stringWithoutNearbyPunctuation) {
        DLog(@"No URL found");
        completion(nil);
        return;
    }
    DLog(@"Range excluding punctuation is %@. Adjusted prefixChars to %d", NSStringFromRange(rangeWithoutNearbyPunctuation), prefixChars);
    DLog(@"String without nearby punctuation: %@", stringWithoutNearbyPunctuation);

    if ([iTermAdvancedSettingsModel conservativeURLGuessing]) {
        DLog(@"Using conservative URL guessing");
        if (![iTermURLActionFactory stringLooksLikeURL:stringWithoutNearbyPunctuation]) {
            DLog(@"Doesn't look URL-like to me, abort");
            completion(nil);
            return;
        }

        NSString *schemeRegex = @"^[a-z]+://";
        NSString *portRegex = [NSString stringWithFormat:@"(:%@)?", iTermPortRegex];
        NSString *pathRegex = @"(/|$)";
        NSString *urlRegex = [NSString stringWithFormat:@"%@%@%@%@", schemeRegex, iTermDottedHostnameRegex, portRegex, pathRegex];
        if ([stringWithoutNearbyPunctuation rangeOfRegex:urlRegex].location != NSNotFound) {
            DLog(@"LGTM, using %@ with range %@ and prefix %d", stringWithoutNearbyPunctuation, NSStringFromRange(rangeWithoutNearbyPunctuation), prefixChars);
            [self urlActionForString:stringWithoutNearbyPunctuation
                               range:rangeWithoutNearbyPunctuation
                         prefixChars:prefixChars
                          completion:completion];
            return;
        }

        completion(nil);
        return;
    }

    DLog(@"Not using conservative URL guessing");

    const BOOL hasColon = ([stringWithoutNearbyPunctuation rangeOfString:@":"].location != NSNotFound);
    BOOL looksLikeURL;
    if (hasColon) {
        DLog(@"Has a colon, looks like a URL to me");
        // The test later on for whether an app exists to open the URL is sufficient.
        DLog(@"Contains a colon so it looks like a URL to me");
        looksLikeURL = YES;
    } else {
        // Only try to use HTTP if the string has something especially HTTP URL-like about it, such as
        // containing a slash. This helps reduce the number of random strings that are misinterpreted
        // as URLs.
        looksLikeURL = [iTermURLActionFactory stringLooksLikeURL:stringWithoutNearbyPunctuation];

        if (looksLikeURL) {
            if (!self.workingDirectoryIsLocal && ![stringWithoutNearbyPunctuation containsString:@"/"]) {
                DLog(@"The working directory is not local and there's no slash in the filename or colon for a scheme, so this might be a file on a remote filesystem. Don't treat it as a URL.");
                completion(nil);
                return;
            }
            DLog(@"There's no colon but it seems like it could be an HTTP URL. Let's give that a try.");
            stringWithoutNearbyPunctuation = [iTermURLActionFactory stringByPrependingDefaultScheme:stringWithoutNearbyPunctuation];
        } else {
            DLog(@"Doesn't look enough like a URL to guess that it's an HTTP URL");
        }
    }

    if (looksLikeURL) {
        DLog(@"Looks like a URL. Return %@ with range %@ and prefix %d", stringWithoutNearbyPunctuation, NSStringFromRange(rangeWithoutNearbyPunctuation), prefixChars);
        // If the string contains non-ascii characters, percent escape them. URLs are limited to ASCII.
        [self urlActionForString:stringWithoutNearbyPunctuation
                           range:rangeWithoutNearbyPunctuation
                     prefixChars:prefixChars
                      completion:completion];
        return;
    }

    completion(nil);
}

// Returns the host and optional port of a scheme-less URL-like string, without any path.
+ (NSString *)hostAndPortInSchemelessPossibleURL:(NSString *)url {
    const NSInteger slashIndex = [url rangeOfString:@"/"].location;
    return (slashIndex == NSNotFound) ? url : [url substringToIndex:slashIndex];
}

// Returns the host part of a scheme-less URL-like string, without any path or port.
+ (NSString *)hostnameInSchemelessPossibleURL:(NSString *)url {
    NSString *hostAndPort = [self hostAndPortInSchemelessPossibleURL:url];
    const NSInteger colonIndex = [hostAndPort rangeOfString:@":"].location;
    if (colonIndex == NSNotFound) {
        return hostAndPort;
    }
    return [hostAndPort substringToIndex:colonIndex];
}

static BOOL (^sURLOpenabilityOverrideForTesting)(NSURL *);

+ (void)setURLOpenabilityOverrideForTesting:(BOOL (^)(NSURL *url))block {
    sURLOpenabilityOverrideForTesting = [block copy];
}

// Mirrors what -[iTermURLActionHelper openURL:target:inBackground:workingDirectory:style:]
// can open: a URL bound to a profile, file: and iterm2: URLs, anything when a URL handler
// command is configured, and otherwise whatever LaunchServices has an app for.
+ (BOOL)urlHasOpenableScheme:(NSURL *)url {
    NSString *scheme = url.scheme;
    if (scheme.length == 0) {
        return NO;
    }
    if (sURLOpenabilityOverrideForTesting) {
        return sURLOpenabilityOverrideForTesting(url);
    }
    if ([[iTermLaunchServices sharedInstance] profileForScheme:scheme]) {
        return YES;
    }
    if ([scheme isEqualToString:@"file"] || [scheme isEqualToString:@"iterm2"]) {
        return YES;
    }
    if ([iTermAdvancedSettingsModel urlHandlerCommand].length > 0) {
        return YES;
    }
    return [self urlIsOpenableWithoutTouchingFilesystem:url];
}

// Whether scheme-less selected text is worth guessing a scheme for. This is stricter than
// stringLooksLikeURL: because, unlike ⌘-click, the text has not first been checked against
// the filesystem: it must name a dotted host, an IP address, or localhost, and a colon before
// the path may only introduce a port (colons in the path, as in wiki/Category:Physics, are
// fine). That keeps sources/Foo.m, gemini://host/path (a scheme nothing can open), and
// git@github.com:user/repo.git from turning into web URLs.
+ (BOOL)schemelessStringLooksLikeWebURL:(NSString *)string {
    if (![self stringLooksLikeURL:string]) {
        return NO;
    }
    if ([string containsString:@"://"]) {
        DLog(@"Already has a scheme; don't guess another");
        return NO;
    }
    NSString *hostAndPort = [self hostAndPortInSchemelessPossibleURL:string];
    NSString *hostAndPortRegex = [NSString stringWithFormat:@"^[^:]+(:%@)?$", iTermPortRegex];
    if ([hostAndPort rangeOfRegex:hostAndPortRegex].location == NSNotFound) {
        DLog(@"Colon before the path is not a port; don't guess");
        return NO;
    }
    NSString *host = [self hostnameInSchemelessPossibleURL:string];
    if ([host caseInsensitiveCompare:@"localhost"] == NSOrderedSame) {
        return YES;
    }
    return ([host rangeOfRegex:iTermAnchored(iTermIPv4AddressRegex)].location != NSNotFound ||
            [host rangeOfRegex:iTermAnchored(iTermDottedHostnameRegex)].location != NSNotFound);
}

// Prepends the scheme to guess for a URL-like string that has none: http for a
// single-word host (localhost/foo) and the defaultURLScheme advanced setting otherwise.
+ (NSString *)stringByPrependingDefaultScheme:(NSString *)string {
    NSString *defaultScheme;
    if ([self stringIsSingleDomainWord:[self hostnameInSchemelessPossibleURL:string]]) {
        DLog(@"Use http because it's a single word");
        defaultScheme = @"http://";
    } else {
        defaultScheme = [[iTermAdvancedSettingsModel defaultURLScheme] stringByAppendingString:@"://"];
        DLog(@"Use default scheme of %@", defaultScheme);
    }
    return [defaultScheme stringByAppendingString:string];
}

+ (NSString *)trimmedURLInString:(NSString *)string assumingScheme:(BOOL)assumeScheme {
    const NSRange range = [string rangeOfURLInStringAssumingScheme:assumeScheme];
    if (range.location == NSNotFound) {
        return nil;
    }
    NSString *trimmed = [string substringWithRange:range];
    return trimmed.length > 0 ? trimmed : nil;
}

+ (NSURL *)urlForUserSuppliedString:(NSString *)string guessingScheme:(BOOL)guessScheme {
    DLog(@"urlForUserSuppliedString:%@ guessingScheme:%@", string, @(guessScheme));
    NSString *trimmed = [self trimmedURLInString:string assumingScheme:YES];
    if (!trimmed) {
        DLog(@"No URL found");
        return nil;
    }
    NSURL *url = [NSURL URLWithUserSuppliedString:trimmed];
    if ([trimmed containsString:@"://"]) {
        // An explicit scheme. Never guess a different one on top of it.
        return [self urlHasOpenableScheme:url] ? url : nil;
    }
    // Without ://, the text before the first colon may not be a scheme at all: it could be a
    // host with a port (localhost:8080/foo, or example.com:8080/path, which the first pass
    // cut down to com:8080/path) or a word in the path (example.com/contact/mailto:alice).
    // So prefer a web URL guessed from the whole text and only fall back to the first pass's
    // scheme (mailto:alice, or foo:bar when a URL handler command takes every scheme) if no
    // guess can be made. Issue 13092.
    if (guessScheme && ![iTermAdvancedSettingsModel conservativeURLGuessing]) {
        NSURL *guessed = [self guessedWebURLInString:string];
        if (guessed) {
            return guessed;
        }
    }
    if ([self urlHasOpenableScheme:url]) {
        return url;
    }
    DLog(@"No openable scheme");
    return nil;
}

// Re-trims `string` without treating a colon as a scheme delimiter and, if the result looks like
// a web address, gives it the default scheme the way ⌘-click does. Returns nil otherwise.
+ (NSURL *)guessedWebURLInString:(NSString *)string {
    NSString *schemeless = [self trimmedURLInString:string assumingScheme:NO];
    if (!schemeless || ![self schemelessStringLooksLikeWebURL:schemeless]) {
        DLog(@"Doesn't look like a web URL; not guessing a scheme");
        return nil;
    }
    NSURL *url = [NSURL URLWithUserSuppliedString:[self stringByPrependingDefaultScheme:schemeless]];
    if (![self urlHasOpenableScheme:url]) {
        DLog(@"Not openable after applying the default scheme: %@", url);
        return nil;
    }
    DLog(@"Applied default scheme, giving %@", url);
    return url;
}

+ (BOOL)stringIsSingleDomainWord:(NSString *)string {
    static NSCharacterSet *nonAlnum;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSCharacterSet *lowercase = [NSCharacterSet characterSetWithRange:NSMakeRange('a', 26)];
        NSCharacterSet *uppercase = [NSCharacterSet characterSetWithRange:NSMakeRange('A', 26)];
        NSCharacterSet *digits = [NSCharacterSet characterSetWithRange:NSMakeRange('0', 10)];
        NSMutableCharacterSet *temp = [[NSMutableCharacterSet alloc] init];
        [temp formUnionWithCharacterSet:lowercase];
        [temp formUnionWithCharacterSet:uppercase];
        [temp formUnionWithCharacterSet:digits];
        [temp invert];
        nonAlnum = temp;
    });
    return (string.length > 0 &&
            !isdigit([string characterAtIndex:0]) &&
            [string rangeOfCharacterFromSet:nonAlnum].location == NSNotFound);
}

// The completion may run synchronously.
- (void)urlActionForString:(NSString *)string
                     range:(NSRange)stringRange
               prefixChars:(int)prefixChars
                completion:(void (^)(URLAction * _Nullable action))completion {
    DLog(@"urlActionForString:%@ range:%@ prefixChars:%@", string, NSStringFromRange(stringRange), @(prefixChars));
    NSURL *url = [NSURL URLWithUserSuppliedString:string];
    if (!url || prefixChars < 0 || prefixChars > self.locatedPrefix.string.length) {
        DLog(@"%@ is not openable (couldn't convert it to a URL [%@] or prefixChars %@ is out of range)",
             string, url, @(prefixChars));
        completion(nil);
        return;
    }
    DLog(@"See if I can open %@, aka %@", string, url);
    // If something can handle the scheme then we're all set.
    [iTermURLActionFactory checkIfURLIsOpenable:url completion:^(BOOL openable) {
        if (!openable) {
            DLog(@"%@ is not openable: no scheme handler", url);
            completion(nil);
            return;
        }
        if (self->_canceled || self.extractor.dataSource == nil) {
            DLog(@"Canceled or session gone; don't build an action for %@", url);
            completion(nil);
            return;
        }
        DLog(@"%@ is openable", url);
        completion([self urlActionForOpenableString:string range:stringRange prefixChars:prefixChars]);
    }];
}

- (URLAction *)urlActionForOpenableString:(NSString *)string
                                    range:(NSRange)stringRange
                              prefixChars:(int)prefixChars {
    VT100GridWindowedRange range;
    NSInteger j = self.locatedPrefix.string.length - prefixChars;
    DLog(@"j=%@-%@=%@", @(self.locatedPrefix.string.length), @(prefixChars), @(j));
    if (j >= 0 && j < self.locatedPrefix.gridCoords.count) {
        DLog(@"j=%@ < self.locatedPrefix.gridCoords.count=%@", @(j), @(self.locatedPrefix.gridCoords.count));
        range.coordRange.start = [self.locatedPrefix.gridCoords coordAt:j];
        DLog(@"range.coordRange.start=%@", VT100GridCoordDescription(range.coordRange.start));
    } else if (j == self.locatedPrefix.gridCoords.count && j > 0) {
        DLog(@"j=%@ == self.locatedPrefix.gridCoords.count && j > 0", @(j));
        range.coordRange.start = [self.extractor successorOfCoord:[self.locatedPrefix.gridCoords coordAt:j - 1]];
        DLog(@"range.coordRange.start=%@ which is successor of last prefix coord %@",
             VT100GridCoordDescription(range.coordRange.start),
             VT100GridCoordDescription([self.locatedPrefix.gridCoords coordAt:j - 1]));
    } else {
        DLog(@"prefixCoordscount=%@ j=%@", @(self.locatedPrefix.gridCoords.count), @(j));
        return nil;
    }
    NSInteger i = stringRange.length - prefixChars;
    DLog(@"i=%@-%@=%@", @(stringRange.length), @(prefixChars), @(i));
    if (i >= 0 && i < self.locatedSuffix.gridCoords.count) {
        DLog(@"i < suffixCoords.count=%@", @(self.locatedSuffix.gridCoords.count));
        range.coordRange.end = [self.locatedSuffix.gridCoords coordAt:i];
        DLog(@"range.coordRange.end=%@", VT100GridCoordDescription([self.locatedSuffix.gridCoords coordAt:i]));
    } else if (i > 0 && i == self.locatedSuffix.gridCoords.count) {
        DLog(@"i == suffixCoords.count");
        range.coordRange.end = [self.extractor successorOfCoord:[self.locatedSuffix.gridCoords coordAt:i - 1]];
        DLog(@"range.coordRange.end=%@, successor of %@",
             VT100GridCoordDescription(range.coordRange.end),
             VT100GridCoordDescription([self.locatedSuffix.gridCoords coordAt:i - 1]));
    } else {
        DLog(@"i=%@ suffixcoords.count=%@", @(i), @(self.locatedSuffix.gridCoords.count));
        return nil;
    }
    range.columnWindow = self.extractor.logicalWindow;
    URLAction *action = [URLAction urlActionToOpenURL:string];
    action.logicalRange = range;
    action.visualRange = [self.extractor visualWindowedRangeForLogical:action.logicalRange];
    return action;
}

- (URLAction *)urlActionWithSecureCopy {
    DLog(@"Let's see if I can secure copy it. Do a smart selection");
    VT100GridWindowedRange smartRange;
    SmartMatch *smartMatch = [self.extractor smartSelectionAt:self.coord
                                                   withRules:self.rules
                                              actionRequired:NO
                                                       range:&smartRange
                                            ignoringNewlines:!self.respectHardNewlines];
    if (smartMatch) {
        DLog(@"Found a smart match");
        SCPPath *scpPath = self.pathFactory([smartMatch.components firstObject], self.coord.y);
        if (scpPath) {
            DLog(@"was able to cobble together a SCPPath of %@", scpPath);
            URLAction *action = [URLAction urlActionToSecureCopyFile:scpPath];
            action.logicalRange = smartRange;
            action.visualRange = [self.extractor visualWindowedRangeForLogical:action.logicalRange];
            return action;
        }
    }

    return nil;
}

#pragma mark - Helpers

+ (BOOL)stringLooksLikeURL:(NSString *)s {
    // This is much harder than it sounds.
    // [NSURL URLWithString] is supposed to do this, but it doesn't accept IDN-encoded domains like
    // http://例子.测试
    // Just about any word can be a URL in the local search path. The code that calls this prefers false
    // positives, so just make sure it's not empty and doesn't have illegal characters.
    if ([s rangeOfCharacterFromSet:[[NSCharacterSet urlCharacterSet] invertedSet]].location != NSNotFound) {
        return NO;
    }
    if ([s length] == 0) {
        return NO;
    }

    NSRange slashRange = [s rangeOfString:@"/"];
    if (slashRange.location == 0) {
        // URLs never start with a slash
        return NO;
    }
    if (slashRange.length > 0) {
        // Contains a slash but does not start with it.
        return YES;
    }
    if ([iTermAdvancedSettingsModel requireSlashInURLGuess] && slashRange.location == NSNotFound) {
        return NO;
    }

    if ([s rangeOfRegex:iTermAnchored(iTermIPv4AddressRegex)].location != NSNotFound) {
        // IP addresses as dotted quad
        return YES;
    }

    if ([s rangeOfRegex:iTermAnchored(iTermDottedHostnameRegex)].location != NSNotFound) {
        // A hostname with at least two components.
        return YES;
    }

    return NO;
}

@end

