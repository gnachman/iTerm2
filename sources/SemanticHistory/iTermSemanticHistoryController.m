/*
 **  Copyright (c) 2011
 **
 **  Author: Jack Chen (chendo)
 **
 **  Project: iTerm
 **
 **  Description: Terminal Router
 **
 **  This program is free software; you can redistribute it and/or modify
 **  it under the terms of the GNU General Public License as published by
 **  the Free Software Foundation; either version 2 of the License, or
 **  (at your option) any later version.
 **
 **  This program is distributed in the hope that it will be useful,
 **  but WITHOUT ANY WARRANTY; without even the implied warranty of
 **  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 **  GNU General Public License for more details.
 **
 **  You should have received a copy of the GNU General Public License
 **  along with this program; if not, write to the Free Software
 **  Foundation, Inc., 675 Mass Ave, Cambridge, MA 02139, USA.
 */

#import "iTermSemanticHistoryController.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermCachingFileManager.h"
#import "iTermCommandRunner.h"
#import "iTermController.h"
#import "iTermExpressionEvaluator.h"
#import "iTermExpressionParser.h"
#import "iTermLaunchServices.h"
#import "iTermObject.h"
#import "iTermPathCleaner.h"
#import "iTermPathFinder.h"
#import "iTermSemanticHistoryPrefsController.h"
#import "iTermSlowOperationGateway.h"
#import "iTermVariableScope.h"
#import "iTermWarning.h"
#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSFileManager+iTerm.h"
#import "NSMutableData+iTerm.h"
#import "NSStringITerm.h"
#import "NSURL+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "RegexKitLite.h"
#include <sys/utsname.h>

NSString *const kSemanticHistoryPathSubstitutionKey = @"semanticHistory.path";
NSString *const kSemanticHistoryPrefixSubstitutionKey = @"semanticHistory.prefix";
NSString *const kSemanticHistorySuffixSubstitutionKey = @"semanticHistory.suffix";
NSString *const kSemanticHistoryWorkingDirectorySubstitutionKey = @"semanticHistory.workingDirectory";
NSString *const kSemanticHistoryLineNumberKey = @"semanticHistory.lineNumber";
NSString *const kSemanticHistoryColumnNumberKey = @"semanticHistory.columnNumber";

@interface iTermSemanticHistoryController()<iTermObject>
@end

@implementation iTermSemanticHistoryController {
    iTermExpressionEvaluator *_expressionEvaluator;
    NSMutableArray<iTermCommandRunner *> *_commandRunners;
}

@synthesize prefs = prefs_;
@synthesize delegate = delegate_;

- (instancetype)init {
    self = [super init];
    if (self) {
        _commandRunners = [NSMutableArray array];
    }
    return self;
}

- (NSString *)cleanedUpPathFromPath:(NSString *)path
                             suffix:(NSString *)suffix
                   workingDirectory:(NSString *)workingDirectory
                extractedLineNumber:(NSString **)lineNumber
                       columnNumber:(NSString **)columnNumber {
    iTermPathCleaner *cleaner = [[iTermPathCleaner alloc] initWithPath:path
                                                                suffix:suffix
                                                      workingDirectory:workingDirectory
                                                                ignore:[iTermAdvancedSettingsModel pathsToIgnore]
                                                    allowNetworkMounts:[iTermAdvancedSettingsModel enableSemanticHistoryOnNetworkMounts]];
    cleaner.fileManager = self.fileManager;
    [cleaner cleanSynchronously];
    if (lineNumber) {
        *lineNumber = cleaner.lineNumber;
    }
    if (columnNumber) {
        *columnNumber = cleaner.columnNumber;
    }
    return cleaner.cleanPath;
}

// Safely gets the action from prefs. Handles the case where the value might not be a string
// (e.g., due to corrupted profile data).
- (NSString *)action {
    return [NSString castFrom:prefs_[kSemanticHistoryActionKey]];
}

- (NSString *)preferredEditorIdentifier {
    if ([[self action] isEqualToString:kSemanticHistoryBestEditorAction]) {
        return [iTermSemanticHistoryPrefsController bestEditor];
    } else if ([[self action] isEqualToString:kSemanticHistoryEditorAction]) {
        return [iTermSemanticHistoryPrefsController schemeForEditor:prefs_[kSemanticHistoryEditorKey]] ?
            prefs_[kSemanticHistoryEditorKey] : nil;
    } else {
        return nil;
    }
}

- (void)launchAtomWithPath:(NSString *)path {
    [self launchAppWithBundleIdentifier:kAtomIdentifier path:path];
}

- (void)launchAppWithBundleIdentifier:(NSString *)bundleIdentifier path:(NSString *)path {
    if (!path) {
        return;
    }
    [self launchAppWithBundleIdentifier:bundleIdentifier args:@[ path ]];
}

- (NSBundle *)applicationBundleWithIdentifier:(NSString *)bundleIdentifier {
    NSString *bundlePath =
        [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:bundleIdentifier].path;
    NSBundle *bundle = [NSBundle bundleWithPath:bundlePath];
    return bundle;
}

- (NSString *)executableInApplicationBundle:(NSBundle *)bundle {
    NSString *executable = [bundle.bundlePath stringByAppendingPathComponent:@"Contents/MacOS"];
    executable = [executable stringByAppendingPathComponent:
                            [bundle objectForInfoDictionaryKey:(id)kCFBundleExecutableKey]];
    return executable;
}

- (NSString *)novaClientInApplicationBundle:(NSBundle *)bundle {
    DLog(@"Trying to find nova in %@", bundle.bundlePath);
    NSURL *url = bundle.bundleURL;
    NSArray<NSString *> *parts = @[ @"Contents", @"SharedSupport", @"nova" ];
    for (NSString *part in parts) {
        url = [url URLByAppendingPathComponent:part];
    }
    return url.path;
}

- (NSString *)zedCommandInBundle:(NSBundle *)bundle {
    DLog(@"Trying to find zed in %@", bundle.bundlePath);
    NSURL *url = bundle.bundleURL;
    NSArray<NSString *> *parts = @[ @"Contents", @"MacOS", @"cli" ];
    for (NSString *part in parts) {
        url = [url URLByAppendingPathComponent:part];
    }
    return url.path;
}

- (NSString *)emacsClientInApplicationBundle:(NSBundle *)bundle {
    DLog(@"Trying to find emacsclient in %@", bundle.bundlePath);
    struct utsname uts;
    int status = uname(&uts);
    if (status) {
        DLog(@"Failed to get uname: %s", strerror(errno));
        return nil;
    }
    NSString *arch = [NSString stringWithUTF8String:uts.machine];
    
    NSOperatingSystemVersion version = [[NSProcessInfo processInfo] operatingSystemVersion];
    NSMutableArray<NSString *> *bindirs = [NSMutableArray array];
    NSURL *folder = [NSURL fileURLWithPath:[bundle.bundlePath stringByAppendingPathComponent:@"Contents/MacOS"]];
    for (NSURL *url in [[iTermCachingFileManager cachingFileManager] enumeratorAtURL:folder
                                                          includingPropertiesForKeys:nil
                                                                             options:NSDirectoryEnumerationSkipsSubdirectoryDescendants
                                                                        errorHandler:nil]) {
        NSString *file = url.path.lastPathComponent;
        DLog(@"Consider: %@", file);
        if (![file hasPrefix:@"bin-"]) {
            DLog(@"Reject: does not start with bin-");
            continue;
        }
        BOOL isdir = NO;
        [[iTermCachingFileManager cachingFileManager] fileExistsAtPath:url.path isDirectory:&isdir];
        if (!isdir) {
            DLog(@"Reject: not a folder");
            continue;
        }
        [bindirs addObject:file];
    }
    
    // bin-i386-10_5
    NSString *regex = @"^bin-([^-]+)-([0-9]+)_([0-9]+)$";
    NSArray<NSString *> *contenders = [bindirs filteredArrayUsingBlock:^BOOL(NSString *dir) {
        NSArray<NSString *> *captures = [[dir arrayOfCaptureComponentsMatchedByRegex:regex] firstObject];
        DLog(@"Captures for %@ are %@", dir, captures);
        if (captures.count != 4) {
            return NO;
        }
        if (![captures[1] isEqualToString:arch]) {
            DLog(@"Reject: arch is %@, but I want %@", captures[1], arch);
            return NO;
        }
        if ([captures[2] integerValue] < version.majorVersion) {
            DLog(@"Accept: major version %@ is less than my max of %@", captures[2], @(version.majorVersion));
            return YES;
        }
        if ([captures[2] integerValue] > version.majorVersion) {
            DLog(@"Reject: major version is %@ but I want no more than %@", captures[2], @(version.majorVersion));
            return NO;
        }
        if ([captures[3] integerValue] > version.minorVersion) {
            DLog(@"Reject: minor version is %@ but I want no more than %@", captures[3], @(version.minorVersion));
            return NO;
        }
        DLog(@"It's a keeper");
        return YES;
    }];
    DLog(@"Contenders are %@", contenders);
    NSString *best = [contenders maxWithBlock:^NSComparisonResult(NSString *obj1, NSString *obj2) {
        NSArray<NSString *> *cap1 = [obj1 arrayOfCaptureComponentsMatchedByRegex:regex].firstObject;
        NSArray<NSString *> *cap2 = [obj2 arrayOfCaptureComponentsMatchedByRegex:regex].firstObject;
        
        NSInteger minor1 = [cap1[3] integerValue];
        NSInteger minor2 = [cap2[3] integerValue];
        return [@(minor1) compare:@(minor2)];
    }];
    DLog(@"Best is %@", best);
    if (!best) {
        return nil;
    }
    NSString *executable = [bundle.bundlePath stringByAppendingPathComponent:@"Contents/MacOS"];
    executable = [executable stringByAppendingPathComponent:best];
    executable = [executable stringByAppendingPathComponent:@"emacsclient"];
    DLog(@"I guess emacsclient is %@", executable);
    return executable;
}

- (void)launchAppWithBundleIdentifier:(NSString *)bundleIdentifier args:(NSArray *)args {
    NSBundle *bundle = [self applicationBundleWithIdentifier:bundleIdentifier];
    if (!bundle) {
        DLog(@"No bundle for %@", bundleIdentifier);
        return;
    }
    NSString *executable = [self executableInApplicationBundle:bundle];
    if (!executable) {
        DLog(@"No executable for %@ in %@", bundleIdentifier, bundle);
        return;
    }
    DLog(@"Launch %@: %@ %@", bundleIdentifier, executable, args);
    [self launchTaskWithPath:executable arguments:args completion:nil];
}

- (void)launchVSCodeWithPath:(NSString *)path codium:(BOOL)codium {
    assert(path);
    if (!path) {
        // I don't expect this to ever happen.
        return;
    }
    NSArray<NSString *> *possibleIdentifiers = codium ? @[ kVSCodiumIdentifier1, kVSCodiumIdentifier2 ] : @[kVSCodeIdentifier, kVSCodeInsidersIdentifier];
    NSString *identifier;
    NSString *bundlePath = nil;
    for (NSString *candidate in possibleIdentifiers) {
        identifier = candidate;
        bundlePath = [self absolutePathForAppBundleWithIdentifier:identifier];
        if (bundlePath) {
            break;
        }
    }
    if (bundlePath) {
        NSString *codeExecutable =
        [bundlePath stringByAppendingPathComponent:@"Contents/Resources/app/bin/code"];
        if ([self.fileManager fileExistsAtPath:codeExecutable]) {
            DLog(@"Launch VSCode %@ %@", codeExecutable, path);
            [self launchTaskWithPath:codeExecutable arguments:@[ path, @"-g" ] completion:nil];
        } else {
            // This isn't as good as opening "code -g" because it always opens a new instance
            // of the app but it's the OS-sanctioned way of running VSCode.  We can't
            // use AppleScript because it won't open the file to a particular line number.
            [self launchAppWithBundleIdentifier:identifier path:path];
        }
    }
}

- (void)launchBobWithPath:(NSString *)path {
    assert(path);
    if (!path) {
        // I don't expect this to ever happen.
        return;
    }
    NSString *bundlePath = nil;
    bundlePath = [self absolutePathForAppBundleWithIdentifier:kBobIdentifier];
    DLog(@"Bundle path for Bob is %@", bundlePath);
    if (bundlePath) {
        NSString *codeExecutable =
        [bundlePath stringByAppendingPathComponent:@"Contents/Resources/app/bin/bobide"];
        if ([self.fileManager fileExistsAtPath:codeExecutable]) {
            DLog(@"Launch Bob %@ %@", codeExecutable, path);
            [self launchTaskWithPath:codeExecutable arguments:@[ path, @"-g" ] completion:nil];
        } else {
            // This isn't as good as opening "code -g" because it always opens a new instance
            // of the app but it's the OS-sanctioned way of running VSCode.  We can't
            // use AppleScript because it won't open the file to a particular line number.
            [self launchAppWithBundleIdentifier:kBobIdentifier path:path];
        }
    }
}

- (void)launchEmacsWithArguments:(NSArray *)args {
    // Try to find emacsclient.
    NSBundle *bundle = [self applicationBundleWithIdentifier:kEmacsAppIdentifier];
    if (!bundle) {
        DLog(@"Failed to find emacs bundle");
        return;
    }
    NSString *emacsClient = [self emacsClientInApplicationBundle:bundle];
    if (!emacsClient) {
        DLog(@"No emacsClient in %@", bundle);
        DLog(@"Launching emacs the old-fashioned way");
        [self launchAppWithBundleIdentifier:kEmacsAppIdentifier
                                       args:[@[ @"emacs" ] arrayByAddingObjectsFromArray:args]];
        return;
    }

    // Find the regular emacs exectuable to fall back to
    NSString *emacs = [self executableInApplicationBundle:bundle];
    if (!emacs) {
        DLog(@"No executable for emacs in %@", bundle);
        return;
    }
    NSArray<NSString *> *fallbackParts = @[ emacs ];
    NSString *fallback = [[fallbackParts mapWithBlock:^id(NSString *anObject) {
        return [anObject stringWithBackslashEscapedShellCharactersIncludingNewlines:YES];
    }] componentsJoinedByString:@" "];
    
    // Run emacsclient -a "emacs <args>" <args>
    // That'll use emacsclient if possible and fall back to real emacs if it fails.
    // Normally it will fail unless you've enabled the daemon.
    [self launchTaskWithPath:emacsClient
                   arguments:[@[ @"-n", @"-a", fallback, args] flattenedArray]
                  completion:nil];

}

- (void)openDocumentInNova:(NSString *)path line:(NSString *)line column:(NSString *)column {
    NSBundle *bundle = [self applicationBundleWithIdentifier:kNovaAppIdentifier];
    if (!bundle) {
        DLog(@"Failed to find nova bundle");
        return;
    }
    NSString *novaUtil = [self novaClientInApplicationBundle:bundle];
    NSMutableArray<NSString *> *args = [@[@"open", path] mutableCopy];
    if (line) {
        [args addObject:@"-l"];
        if (column) {
            [args addObject:[NSString stringWithFormat:@"%@:%@", line, column]];
        } else {
            [args addObject:line];
        }
    }
    [self launchTaskWithPath:novaUtil arguments:args completion:nil];
}

- (void)openDocumentInZed:(NSString *)path line:(NSString *)line column:(NSString *)column {
    NSBundle *bundle = [self applicationBundleWithIdentifier:kZedAppIdentifier];
    if (!bundle) {
        DLog(@"Failed to find zed bundle");
        return;
    }
    NSString *zed = [self zedCommandInBundle:bundle];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [parts addObject:path];
    if (line.length) {
        [parts addObject:line];
        if (column.length) {
            [parts addObject:column];
        }
    }
    [self launchTaskWithPath:zed arguments:@[ [parts componentsJoinedByString:@":"] ] completion:nil];
}

- (void)openDocumentInWindsurf:(NSString *)path line:(NSString *)line column:(NSString *)column {
    NSURLComponents *components = [[NSURLComponents alloc] init];
    components.scheme = @"windsurf";
    components.host = @"file";
    NSArray<NSString *> *parts = [@[ path,
                                     line ?: [NSNull null],
                                     (line != nil && column != nil) ? column : [NSNull null] ] arrayByRemovingNulls];
    components.path = [parts componentsJoinedByString:@":"];

    [self openURL:components.URL editorIdentifier:kWindsurfIdentifier];

}

- (NSString *)absolutePathForAppBundleWithIdentifier:(NSString *)bundleId {
    return [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:bundleId].path;
}

- (void)launchSublimeTextWithBundleIdentifier:(NSString *)bundleId path:(NSString *)path {
    assert(path);
    if (!path) {
        // I don't expect this to ever happen.
        return;
    }
    NSString *bundlePath = [self absolutePathForAppBundleWithIdentifier:bundleId];
    if (bundlePath) {
        NSString *sublExecutable =
            [bundlePath stringByAppendingPathComponent:@"Contents/SharedSupport/bin/subl"];
        if ([self.fileManager fileExistsAtPath:sublExecutable]) {
            DLog(@"Launch sublime text %@ %@", sublExecutable, path);
            [self launchTaskWithPath:sublExecutable arguments:@[ path ] completion:nil];
        } else {
            // This isn't as good as opening "subl" because it always opens a new instance
            // of the app but it's the OS-sanctioned way of running Sublimetext.  We can't
            // use AppleScript because it won't open the file to a particular line number.
            [self launchAppWithBundleIdentifier:bundleId path:path];
        }
    }
}

- (void)openDocumentInXcode:(NSString *)path line:(NSString *)line {
    assert(path);
    if (!path) {
        // I don't expect this to ever happen.
        return;
    }

    NSMutableArray *args = [NSMutableArray array];
    if ([line length]) {
        [args addObjectsFromArray:@[@"--line", line]];
    }

    [args addObject:path];

    NSString *xedPath = [self xedPath];

    DLog(@"Launch Xcode: `%@ %@`", xedPath, args);
    [self launchTaskWithPath:xedPath arguments:args completion:nil];
}

// /usr/bin/xed is only the xcode-select shim: it re-executes usr/bin/xed inside the active
// developer directory. When that xed exists, use the shim so the user's xcode-select choice is
// honored. When it doesn't, typically because the developer directory is a Command Line Tools
// install, the shim would fail (issue 13091), so use the real xed bundled inside whichever Xcode
// LaunchServices knows about. Fall back to the shim if that can't be found either.
- (NSString *)xedPath {
    NSString *const shim = @"/usr/bin/xed";
    NSString *developerDirectory = [self activeDeveloperDirectory];
    NSString *shimTarget = [developerDirectory stringByAppendingPathComponent:@"usr/bin/xed"];
    if (shimTarget && [self.fileManager fileExistsAtPath:shimTarget]) {
        DLog(@"Active developer directory has %@. Use %@", shimTarget, shim);
        return shim;
    }
    NSString *xcodePath = [self absolutePathForAppBundleWithIdentifier:kXcodeAppIdentifier];
    if (!xcodePath) {
        DLog(@"Developer directory is %@ and Xcode not found by bundle ID. Use %@", developerDirectory, shim);
        return shim;
    }
    NSString *bundledXed = [xcodePath stringByAppendingPathComponent:@"Contents/Developer/usr/bin/xed"];
    if (![self.fileManager fileExistsAtPath:bundledXed]) {
        DLog(@"Developer directory is %@ and no xed at %@. Use %@", developerDirectory, bundledXed, shim);
        return shim;
    }
    DLog(@"Developer directory is %@. Use %@", developerDirectory, bundledXed);
    return bundledXed;
}

// The developer directory xcode-select points at, read from the symlink it maintains. Returns
// nil if none is set.
- (NSString *)activeDeveloperDirectory {
    NSString *const symlink = @"/var/db/xcode_select_link";
    NSError *error = nil;
    NSString *destination = [self.fileManager destinationOfSymbolicLinkAtPath:symlink error:&error];
    if (!destination) {
        DLog(@"Could not read %@: %@", symlink, error);
        return nil;
    }
    // xcode-select always writes an absolute destination. Anything else is unexpected, and
    // resolving it correctly would require walking the real filesystem, so give up.
    if (!destination.isAbsolutePath) {
        DLog(@"%@ has non-absolute destination %@", symlink, destination);
        return nil;
    }
    return destination;
}

- (void)openDocumentInCursor:(NSString *)path line:(NSString *)line column:(NSString *)column {
    NSURLComponents *components = [[NSURLComponents alloc] init];
    components.scheme = @"cursor";
    components.host = @"file";
    NSArray<NSString *> *parts = [@[ path, 
                                     line ?: [NSNull null],
                                     (line != nil && column != nil) ? column : [NSNull null] ] arrayByRemovingNulls];
    components.path = [parts componentsJoinedByString:@":"];

    [self openURL:components.URL editorIdentifier:kCursorAppIdentifier];
}

+ (NSArray *)bundleIdsThatSupportOpeningToLineNumber {
    return @[ kAtomIdentifier,
              kVSCodeIdentifier,
              kVSCodiumIdentifier1,
              kVSCodiumIdentifier2,
              kVSCodeInsidersIdentifier,
              kSublimeText2Identifier,
              kSublimeText3Identifier,
              kSublimeText4Identifier,
              kMacVimIdentifier,
              kTextmateIdentifier,
              kTextmate2Identifier,
              kBBEditIdentifier,
              kEmacsAppIdentifier,
              kIntelliJIDEAIdentifierCE,
              kIntelliJIDEAIdentifierUE,
              kWebStormIdentifier,
              kWindsurfIdentifier,
              kRiderIdentifier,
              kNovaAppIdentifier,
              kXcodeAppIdentifier,
              kCursorAppIdentifier,
              kZedAppIdentifier,
              kBobIdentifier
    ];
}

- (void)openFile:(NSString *)path
    inEditorWithBundleId:(NSString *)identifier
          lineNumber:(NSString *)lineNumber
        columnNumber:(NSString *)columnNumber {
    if (!identifier) {
        return;
    }
    DLog(@"openFileInEditor. editor=%@", [self preferredEditorIdentifier]);
    if ([identifier isEqualToString:kAtomIdentifier]) {
        if (lineNumber != nil) {
            path = [NSString stringWithFormat:@"%@:%@", path, lineNumber];
        }
        if (columnNumber != nil) {
            path = [path stringByAppendingFormat:@":%@", columnNumber];
        }
        [self launchAtomWithPath:path];
        return;
    }
    if ([identifier isEqualToString:kVSCodeIdentifier] ||
        [identifier isEqualToString:kVSCodiumIdentifier1] ||
        [identifier isEqualToString:kVSCodiumIdentifier2] ||
        [identifier isEqualToString:kVSCodeInsidersIdentifier]) {
        if (lineNumber != nil) {
            path = [NSString stringWithFormat:@"%@:%@", path, lineNumber];
        }
        if (columnNumber != nil) {
            path = [path stringByAppendingFormat:@":%@", columnNumber];
        }
        [self launchVSCodeWithPath:path
                            codium:([identifier isEqualToString:kVSCodiumIdentifier1] || [identifier isEqualToString:kVSCodiumIdentifier2])];
        return;
    }
    if ([identifier isEqualToString:kBobIdentifier]) {
        if (lineNumber != nil) {
            path = [NSString stringWithFormat:@"%@:%@", path, lineNumber];
        }
        if (columnNumber != nil) {
            path = [path stringByAppendingFormat:@":%@", columnNumber];
        }
        [self launchBobWithPath:path];
        return;
    }
    if ([identifier isEqualToString:kSublimeText2Identifier] ||
        [identifier isEqualToString:kSublimeText3Identifier] ||
        [identifier isEqualToString:kSublimeText4Identifier]) {
        if (lineNumber != nil) {
            path = [NSString stringWithFormat:@"%@:%@", path, lineNumber];
        }
        if (columnNumber != nil) {
            path = [path stringByAppendingFormat:@":%@", columnNumber];
        }
        NSString *bundleId;
        if ([identifier isEqualToString:kSublimeText3Identifier]) {
            bundleId = kSublimeText3Identifier;
        } else if ([identifier isEqualToString:kSublimeText4Identifier]) {
            bundleId = kSublimeText4Identifier;
        } else {
            bundleId = kSublimeText2Identifier;
        }

        [self launchSublimeTextWithBundleIdentifier:bundleId path:path];
        return;
    }
    if ([identifier isEqualToString:kEmacsAppIdentifier]) {
        NSMutableArray *args = [NSMutableArray array];
        if (path) {
            [args addObject:path];
            if (lineNumber) {
                if (columnNumber) {
                    [args insertObject:[NSString stringWithFormat:@"+%@:%@", lineNumber, columnNumber] atIndex:0];
                } else {
                    [args insertObject:[NSString stringWithFormat:@"+%@", lineNumber] atIndex:0];
                }
            }
        }
        [self launchEmacsWithArguments:args];
        return;
    }
    if ([identifier isEqualToString:kNovaAppIdentifier]) {
        [self openDocumentInNova:path line:lineNumber column:columnNumber];
        return;
    }
    if ([identifier isEqualToString:kXcodeAppIdentifier]) {
        [self openDocumentInXcode:path line:lineNumber];
        return;
    }
    if ([identifier isEqualToString:kCursorAppIdentifier]) {
        [self openDocumentInCursor:path line:lineNumber column:columnNumber];
        return;
    }
    if ([identifier isEqualToString:kZedAppIdentifier]) {
        [self openDocumentInZed:path line:lineNumber column:columnNumber];
        return;
    }
    if ([identifier isEqualToString:kWindsurfIdentifier]) {
        [self openDocumentInWindsurf:path line:lineNumber column:columnNumber];
        return;
    }
    // WebStorm doesn't actually support --line, but it's harmless to try.
    NSArray *jetbrains = @[
        kIntelliJIDEAIdentifierCE,
        kIntelliJIDEAIdentifierUE,
        kWebStormIdentifier,
        kRiderIdentifier
    ];
    if ([jetbrains containsObject:identifier]) {
        NSArray<NSString *> *args = @[];
        if (path) {
            if (lineNumber) {
                // The path must come before --line. JetBrains’ rewritten native
                // launcher rejects option-first argument order (it reports
                // “unrecognized option: --line”), while the older launcher accepts
                // either order, so path-first is safe everywhere. Issue 12958.
                args = @[ path, @"--line", lineNumber ];
            } else {
                args = @[ path ];
            }
        }
        // Invoke the IDE’s launcher binary directly (Contents/MacOS/idea, webstorm, …)
        // rather than going through `open -nb <id> --args …`. `open -n` forces a brand
        // new IDE instance instead of forwarding the open-file request to the instance
        // that is already running, so the file silently never appears in the user’s
        // project window. The launcher binary detects the running instance and forwards
        // to it, matching how VS Code, Cursor, and Zed are handled. Issue 12958.
        [self launchAppWithBundleIdentifier:identifier args:args];
        return;
    }

    // The url query value holds a file URL, and the editors disagree about its form.
    //
    // MacVim percent-decodes the value once and then parses the result with
    // +[NSURL URLWithString:], so the decoded value has to be a well-formed file URL
    // whose path is itself percent-escaped, as -[NSURL absoluteString] produces. Its
    // parser documents this double encoding as the canonical form, for example
    // mvim://open?url=file:///tmp/file%2520name.txt. A raw path breaks on “#” and “?”
    // (they start a fragment or query), on a literal “%XX” (decoded a second time), and
    // on spaces in MacVim builds whose URL parser rejects them.
    //
    // TextMate percent-decodes the value once, strips the file:// prefix, and uses the
    // rest verbatim as the path, so it needs the raw path. BBEdit is reached through
    // TextMate’s scheme and gets the same form.
    //
    // Either way the value is then percent-encoded exactly once for the query, with
    // the delimiters & = + # and the escape character % escaped as well.
    // URLQueryAllowedCharacterSet leaves & = + and # unescaped, which would truncate
    // the url value at an ampersand in the path.
    NSMutableCharacterSet *queryCharset = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
    [queryCharset removeCharactersInString:@"&=+#%"];
    NSString *(^percentEncoded)(NSString *) = ^NSString *(NSString *string) {
        return [string stringByAddingPercentEncodingWithAllowedCharacters:queryCharset];
    };
    NSURLComponents *urlComponents = [[NSURLComponents alloc] init];
    urlComponents.host = @"open";
    urlComponents.path = nil;
    urlComponents.scheme = [iTermSemanticHistoryPrefsController schemeForEditor:identifier];
    const BOOL editorParsesValueAsURL = [identifier isEqualToString:kMacVimIdentifier];
    NSString *fileURLString = (editorParsesValueAsURL ?
                               [NSURL fileURLWithPath:path].absoluteString :
                               [@"file://" stringByAppendingString:path]);
    NSArray<NSURLQueryItem *> *queryItems = @[ [NSURLQueryItem queryItemWithName:@"url"
                                                                           value:percentEncoded(fileURLString)] ];
    if (lineNumber) {
        NSURLQueryItem *lineItem = [NSURLQueryItem queryItemWithName:@"line"
                                                               value:percentEncoded(lineNumber)];
        queryItems = [queryItems arrayByAddingObject:lineItem];
    }
    urlComponents.percentEncodedQueryItems = queryItems;
    NSURL *url = urlComponents.URL;
    DLog(@"Open url %@", url);
    // BBEdit and TextMate share a URL scheme, so identifier disambiguates.
    [self openURL:url editorIdentifier:identifier];
}

- (void)openFileInEditor:(NSString *)path lineNumber:(NSString *)lineNumber columnNumber:(NSString *)columnNumber {
    [self openFile:path inEditorWithBundleId:[self preferredEditorIdentifier] lineNumber:lineNumber columnNumber:columnNumber];
}

- (BOOL)activatesOnAnyString {
    return [[self action] isEqualToString:kSemanticHistoryRawCommandAction];
}

- (void)launchTaskWithPath:(NSString *)path
                 arguments:(NSArray *)arguments
                completion:(void (^)(void))completion {
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    __weak __typeof(self) weakSelf = self;
    [self _launchTaskWithPath:path arguments:arguments completion:^(iTermBufferedCommandRunner *runner, int status) {
        [weakSelf didFinishCommand:[@[path ?: @""] arrayByAddingObjectsFromArray:arguments]
                        withStatus:status
                            runner:runner];
        dispatch_group_leave(group);
    }];
    if (completion) {
        dispatch_group_notify(group, dispatch_get_main_queue(), completion);
    }
}

- (void)didFinishCommand:(NSArray *)parts
              withStatus:(int)status
                  runner:(iTermBufferedCommandRunner *)runner {
    [_commandRunners removeObject:runner];
    RLog(@"Runner %@ finished with status %@. There are now %@ runners.", runner, @(status), @(_commandRunners.count));
    if (!status) {
        return;
    }
    iTermWarning *warning = [[iTermWarning alloc] init];
    warning.title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"SemanticHistory.CommandFailedTitle", nil, [NSBundle mainBundle], @"The following command returned a non-zero exit code:\n\n“%@”", @"Alert body when a semantic history command fails; %@ is the command"),
                     [parts componentsJoinedByString:@" "]];
    warning.heading = NSLocalizedStringWithDefaultValue(@"SemanticHistory.CommandFailedHeading", nil, [NSBundle mainBundle], @"Semantic History Command Failed", @"Heading for the alert shown when a semantic history command fails");
    static const iTermSingleUseWindowOptions options = iTermSingleUseWindowOptionsShortLived;
    NSMutableData *inject = [runner.output mutableCopy];
    NSString *truncationWarning = [NSString stringWithFormat:@"\n%c[m;%@\n", 27, NSLocalizedStringWithDefaultValue(@"SemanticHistory.OutputTruncatedLabel", nil, [NSBundle mainBundle], @"[output truncated]", @"Marker shown where captured output was truncated")];
    if (runner.truncated) {
        [inject appendData:[truncationWarning dataUsingEncoding:NSUTF8StringEncoding]];
    }
    [inject it_replaceOccurrencesOfData:[NSData dataWithBytes:"\n" length:1]
                               withData:[NSData dataWithBytes:"\r\n" length:2]];
    warning.warningActions = @[ [iTermWarningAction warningActionWithLabel:iTermLocalizedOK() block:nil],
                                [iTermWarningAction warningActionWithLabel:NSLocalizedStringWithDefaultValue(@"SemanticHistory.View", nil, [NSBundle mainBundle], @"View", @"Button to view the output of a failed semantic history command") block:^(iTermWarningSelection selection) {
                                    [[iTermController sharedInstance] openSingleUseWindowWithCommand:@"/usr/bin/true"
                                                                                           arguments:nil
                                                                                              inject:inject
                                                                                         environment:nil
                                                                                                 pwd:@"/"
                                                                                             options:options
                                                                                      didMakeSession:nil
                                                                                          completion:nil];
                                }] ];
    warning.warningType = kiTermWarningTypePermanentlySilenceable;
    NSString *name;
    if ([parts[0] isEqualToString:@"/bin/sh"] && [parts[1] isEqualToString:@"-c"] && parts.count > 2) {
        name = parts[2];
    } else {
        name = parts[0];
    }
    warning.identifier = [@"NoSyncSemanticHistoryCommandFailed_" stringByAppendingString:name];
    [warning runModal];
}

- (void)_launchTaskWithPath:(NSString *)path
                  arguments:(NSArray *)arguments
                 completion:(void (^)(iTermBufferedCommandRunner *runner, int status))completion {
    iTermBufferedCommandRunner *runner =
    [[iTermBufferedCommandRunner alloc] initWithCommand:path
                                          withArguments:arguments
                                                   path:[[NSFileManager defaultManager] currentDirectoryPath]];
    DLog(@"Launch %@ %@ in runner %@", path, arguments, runner);
    runner.maximumOutputSize = @(1024 * 10);
    __weak __typeof(runner) weakRunner = runner;
    __weak __typeof(self) weakSelf = self;
    runner.completion = ^(int status) {
        __strong __typeof(runner) strongRunner = weakRunner;
        __strong __typeof(self) strongSelf = weakSelf;
        DLog(@"Command finished");
        if (strongSelf && strongRunner) {
            [strongSelf->_commandRunners removeObject:strongRunner];
            completion(strongRunner, status);
        }
    };
    [_commandRunners addObject:runner];
    [runner run];
}

- (void)openFile:(NSString *)fullPath fragment:(NSString *)fragment target:(NSString *)target window:(NSWindow *)window {
    DLog(@"Open file %@", fullPath);
    [[iTermLaunchServices sharedInstance] openFile:fullPath
                                          fragment:fragment
                                            target:target
                                            window:window
                                        completion:^(BOOL ok) {}];
}

- (void)openURL:(NSURL *)url editorIdentifier:(NSString *)editorIdentifier {
    DLog(@"Open URL %@", url);
    if (editorIdentifier) {
        NSURL *applicationURL = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:editorIdentifier];
        if (!applicationURL) {
            DLog(@"No url for %@", editorIdentifier);
            return;
        }
        [[NSWorkspace sharedWorkspace] openURLs:@[ url ]
                           withApplicationAtURL:applicationURL
                                  configuration:[NSWorkspaceOpenConfiguration configuration]
                              completionHandler:nil];
    } else {
        [[NSWorkspace sharedWorkspace] it_openURL:url
                                           target:nil
                                            style:iTermOpenStyleTab
                                           window:NSApp.keyWindow];
    }
}

- (void)openURL:(NSURL *)url {
    [self openURL:url editorIdentifier:nil];
}

- (NSDictionary *)numericSubstitutions {
    return @{ @"\\1": @"\\(semanticHistory.path)",
              @"\\2": @"\\(semanticHistory.lineNumber)",
              @"\\3": @"\\(semanticHistory.prefix)",
              @"\\4": @"\\(semanticHistory.suffix)",
              @"\\5": @"\\(semanticHistory.workingDirectory)" };
}

- (NSTimeInterval)evaluationTimeout {
    return 30;
}

- (void)openPath:(NSString *)cleanedUpPath
   orRawFilename:(NSString *)rawFileName
        fragment:(NSString *)fragment
          target:(NSString *)target
   substitutions:(NSDictionary *)substitutions
           scope:(iTermVariableScope *)originalScope
      lineNumber:(NSString *)lineNumber
    columnNumber:(NSString *)columnNumber
          window:(NSWindow *)window
      completion:(void (^)(BOOL))completion {
    RLog(@"openPath:%@ rawFileName:%@ substitutions:%@ lineNumber:%@ columnNumber:%@",
         RLogRedact(cleanedUpPath, @"[path]"), RLogRedact(rawFileName, @"[path]"), RLogRedact(substitutions, @(substitutions.count)), lineNumber, columnNumber);

    NSString *path;
    BOOL isRawAction = [[self action] isEqualToString:kSemanticHistoryRawCommandAction];
    if (isRawAction) {
        path = rawFileName;
        lineNumber = @"";
        columnNumber = @"";
        DLog(@"Is a raw action. Use path %@", rawFileName);
    } else {
        path = cleanedUpPath;
        DLog(@"Not a raw action. New path is %@, line number is %@", path, lineNumber);
    }

    // Construct a scope with semanticHistory.xxx variables based on the passed-in scope
    iTermVariables *frame = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextNone owner:self];
    iTermVariableScope *scope = [originalScope copy];
    [scope addVariables:frame toScopeNamed:@"semanticHistory"];
    [scope setValuesFromDictionary:substitutions];
    NSString *const escapedPath = [path stringWithEscapedShellCharactersIncludingNewlines:YES];
    [scope setValue:escapedPath forVariableNamed:kSemanticHistoryPathSubstitutionKey];
    [scope setValue:lineNumber forVariableNamed:kSemanticHistoryLineNumberKey];
    [scope setValue:columnNumber forVariableNamed:kSemanticHistoryColumnNumberKey];

    NSDictionary *numericSubstitutions = [self numericSubstitutions];
    NSString *script = [prefs_ objectForKey:kSemanticHistoryTextKey];
    script = [script stringByPerformingSubstitutions:numericSubstitutions];
    _expressionEvaluator = [[iTermExpressionEvaluator alloc] initWithInterpolatedString:script scope:scope];

    if (isRawAction) {
        __weak __typeof(self) weakSelf = self;
        [_expressionEvaluator evaluateWithTimeout:self.evaluationTimeout
                               sideEffectsAllowed:YES
                                       completion:^(iTermExpressionEvaluator * _Nonnull evaluator) {
            DLog(@"Launch raw action: /bin/sh -c %@", evaluator.value);
            if (evaluator.error) {
                completion(YES);
                return;
            }
            [weakSelf launchTaskWithPath:@"/bin/sh"
                               arguments:@[ @"-c", evaluator.value ?: @"" ]
                               completion:^{
                                   completion(YES);
                               }];
        }];
        return;
    }

    // Set by -fileExistsAtPath:isDirectory: whenever it returns YES, the only case that
    // reads it; the initial value is never used.
    BOOL isDirectory = NO;
    // path is nil when it could not be cleaned up. -fileExistsAtPath:isDirectory: is declared
    // nonnull; for nil it returns NO without calling any other file manager method.
    if (!path || ![self.fileManager fileExistsAtPath:path isDirectory:&isDirectory]) {
        RLog(@"No file exists at %@, not running semantic history", RLogRedact(path, @"[path]"));
        completion(NO);
        return;
    }

    if ([[self action] isEqualToString:kSemanticHistoryCommandAction]) {
        __weak __typeof(self) weakSelf = self;
        [_expressionEvaluator evaluateWithTimeout:self.evaluationTimeout
                               sideEffectsAllowed:YES
                                       completion:^(iTermExpressionEvaluator * _Nonnull evaluator) {
            DLog(@"Running /bin/sh -c %@", evaluator.value);
            if (evaluator.error) {
                completion(YES);
                return;
            }
            [weakSelf launchTaskWithPath:@"/bin/sh"
                               arguments:@[ @"-c", evaluator.value ?: @"" ]
                              completion:^{
                                  completion(YES);
                              }];
        }];
        return;
    }

    if ([[self action] isEqualToString:kSemanticHistoryCoprocessAction]) {
        __weak __typeof(self) weakSelf = self;
        [_expressionEvaluator evaluateWithTimeout:self.evaluationTimeout
                               sideEffectsAllowed:YES
                                       completion:^(iTermExpressionEvaluator * _Nonnull evaluator) {
            DLog(@"Launch coprocess with script %@", evaluator.value);
            if (evaluator.error) {
                completion(YES);
                return;
            }
            [weakSelf.delegate semanticHistoryLaunchCoprocessWithCommand:evaluator.value];
            completion(YES);
        }];
        return;
    }

    if ([[self action] isEqualToString:kSemanticHistorySendTextAction]) {
        __weak __typeof(self) weakSelf = self;
        [_expressionEvaluator evaluateWithTimeout:self.evaluationTimeout
                               sideEffectsAllowed:YES
                                       completion:^(iTermExpressionEvaluator * _Nonnull evaluator) {
            DLog(@"Send text %@", evaluator.value);
            if (evaluator.error) {
                completion(YES);
                return;
            }
            [weakSelf.delegate semanticHistorySendText:evaluator.value];
            completion(YES);
        }];
        return;
    }

    if (isDirectory) {
        DLog(@"Open directory %@", path);
        [self openFile:path fragment:fragment target:target window:window];
        completion(YES);
        return;
    }

    if ([[self action] isEqualToString:kSemanticHistoryUrlAction]) {
        NSString *url = prefs_[kSemanticHistoryTextKey];
        // Replace the path with a non-shell-escaped path since we perform escaping later in this code path.
        [scope setValue:path ?: @"" forVariableNamed:kSemanticHistoryPathSubstitutionKey];

        url = [url stringByPerformingSubstitutions:numericSubstitutions];
        NSString *(^urlEscapeFunction)(NSString *) = ^NSString *(NSString *string) {
            return [string stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]];
        };
        iTermParsedExpression *parsedExpression = [iTermExpressionParser parsedExpressionWithInterpolatedString:url
                                                                                               escapingFunction:urlEscapeFunction
                                                                                                          scope:scope
                                                                                                         strict:NO];
        _expressionEvaluator = [[iTermExpressionEvaluator alloc] initWithParsedExpression:parsedExpression
                                                                               invocation:url
                                                                                    scope:scope];
        // Add percent escapes substitutions
        _expressionEvaluator.escapingFunction = urlEscapeFunction;
        __weak __typeof(self) weakSelf = self;
        [_expressionEvaluator evaluateWithTimeout:self.evaluationTimeout
                               sideEffectsAllowed:YES
                                       completion:^(iTermExpressionEvaluator * _Nonnull evaluator) {
            DLog(@"URL format is %@. Error is %@. Evaluated value is %@.", url, evaluator.error, evaluator.value);
            if (!evaluator.error) {
                [weakSelf openURL:[NSURL URLWithUserSuppliedString:evaluator.value]];
            } else {
                [weakSelf openURL:[NSURL URLWithUserSuppliedString:url]];
            }
            completion(YES);
        }];
        return;
    }

    if ([[self action] isEqualToString:kSemanticHistoryEditorAction] &&
        [self preferredEditorIdentifier]) {
        // Action is to open in a specific editor, so open it in the editor.
        [self openFileInEditor:path lineNumber:lineNumber columnNumber:columnNumber];
        completion(YES);
        return;
    }

    if (lineNumber) {
        NSString *defaultAppBundleId = [self bundleIdForDefaultAppForFile:path];
        NSString *editorIdentifier = [iTermSemanticHistoryPrefsController editorIdentifierForBundleId:defaultAppBundleId];
        DLog(@"A line number is present. The default app for %@ is %@, which matches known editor %@",
             path, defaultAppBundleId, editorIdentifier);
        if (editorIdentifier &&
            [[self.class bundleIdsThatSupportOpeningToLineNumber] containsObject:editorIdentifier]) {
            DLog(@"I know how to open this file to the line number using %@. Do so.", editorIdentifier);
            [self openFile:path inEditorWithBundleId:editorIdentifier lineNumber:lineNumber columnNumber:columnNumber];
            completion(YES);
            return;
        }
    }

    [self openFile:path fragment:fragment target:target window:window];
    completion(YES);
}

- (NSString *)bundleIdForDefaultAppForFile:(NSString *)file {
    NSURL *fileUrl = [NSURL fileURLWithPath:file];
    return [self bundleIdForDefaultAppForURL:fileUrl];
}

- (NSString *)bundleIdForDefaultAppForURL:(NSURL *)fileUrl {
    NSURL *appUrl = [[NSWorkspace sharedWorkspace] URLForApplicationToOpenURL:fileUrl];
    if (!appUrl) {
        return nil;
    }

    NSBundle *appBundle = [NSBundle bundleWithURL:appUrl];
    if (!appBundle) {
        return nil;
    }
    return [appBundle bundleIdentifier];
}

- (BOOL)defaultAppForFileIsEditor:(NSString *)file {
    return [iTermSemanticHistoryPrefsController bundleIdIsEditor:[self bundleIdForDefaultAppForFile:file]];
}

- (NSString *)pathOfExistingFileFoundWithPrefix:(NSString *)beforeStringIn
                                         suffix:(NSString *)afterStringIn
                               workingDirectory:(NSString *)workingDirectory
                           charsTakenFromPrefix:(int *)charsTakenFromPrefixPtr
                           charsTakenFromSuffix:(int *)charsTakenFromSuffixPtr
                                 trimWhitespace:(BOOL)trimWhitespace {
    iTermPathFinder *pathfinder = [[iTermPathFinder alloc] initWithPrefix:beforeStringIn
                                                                   suffix:afterStringIn
                                                         workingDirectory:workingDirectory
                                                           trimWhitespace:trimWhitespace
                                                                   ignore:[iTermAdvancedSettingsModel pathsToIgnore]
                                                       allowNetworkMounts:[iTermAdvancedSettingsModel enableSemanticHistoryOnNetworkMounts]];
    pathfinder.fileManager = self.fileManager;
    [pathfinder searchSynchronously];
    if (charsTakenFromPrefixPtr) {
        *charsTakenFromPrefixPtr = pathfinder.prefixChars;
    }
    if (charsTakenFromSuffixPtr) {
        *charsTakenFromSuffixPtr = pathfinder.suffixChars;
    }
    return pathfinder.path;
}

- (id<iTermCancelable>)pathOfExistingFileFoundWithPrefix:(NSString *)beforeStringIn
                                                  suffix:(NSString *)afterStringIn
                                        workingDirectory:(NSString *)workingDirectory
                                          trimWhitespace:(BOOL)trimWhitespace
                                              completion:(void (^)(NSString *path,
                                                                   int prefixChars,
                                                                   int suffixChars,
                                                                   BOOL workingDirectoryIsLocal))completion {
    DLog(@"SemanticHistoryController got request for %@ + %@",
          [beforeStringIn substringFromIndex:MAX(10, beforeStringIn.length) - 10],
          [afterStringIn substringToIndex:MIN(afterStringIn.length, 10)]);
    id<iTermCancelable> canceler =
    [[iTermSlowOperationGateway sharedInstance] findExistingFileWithPrefix:beforeStringIn
                                                                    suffix:afterStringIn
                                                          workingDirectory:workingDirectory
                                                            trimWhitespace:trimWhitespace
                                                             pathsToIgnore:[iTermAdvancedSettingsModel pathsToIgnore]
                                                        allowNetworkMounts:[iTermAdvancedSettingsModel enableSemanticHistoryOnNetworkMounts]
                                                                completion:completion];
    return canceler;
}

- (NSFileManager *)fileManager {
    return [iTermCachingFileManager cachingFileManager];
}

#pragma mark - iTermObject

- (iTermBuiltInFunctions *)objectMethodRegistry {
    return nil;
}

- (iTermVariableScope *)objectScope {
    return nil;
}

@end
