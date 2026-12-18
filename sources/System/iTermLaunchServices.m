//
//  iTermLaunchServices.m
//  iTerm
//
//  Created by George Nachman on 4/14/14.
//
//

#import "iTermLaunchServices.h"

#import "DebugLogging.h"
#import "ITAddressBookMgr.h"
#import "NSWorkspace+iTerm.h"
#import "iTermUserDefaults.h"
#import "iTermWarning.h"

static NSString *const kUrlHandlersUserDefaultsKey = @"URLHandlersByGuid";
static NSString *const kOldStyleUrlHandlersUserDefaultsKey = @"URLHandlers";

@interface iTermLaunchServices()<NSOpenSavePanelDelegate>
@end

@implementation iTermLaunchServices {
    NSMutableDictionary *_urlHandlersByGuid;  // NSString scheme -> NSString guid
    NSURL *_currentFileUrlForOpenPanel;
}

+ (instancetype)sharedInstance {
    static id instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSUserDefaults *userDefaults = [iTermUserDefaults userDefaults];
        ProfileModel *profileModel = [ProfileModel sharedInstance];

        // read in the handlers by converting the index back to bookmarks
        _urlHandlersByGuid = [[NSMutableDictionary alloc] init];
        NSDictionary *tempDict = [userDefaults objectForKey:kUrlHandlersUserDefaultsKey];
        if (!tempDict) {
            // Iterate over old style url handlers (which stored bookmark by index)
            // and add guid->urlkey to urlHandlersByGuid.
            tempDict = [userDefaults objectForKey:kOldStyleUrlHandlersUserDefaultsKey];

            for (id key in tempDict) {
                int theIndex = [[tempDict objectForKey:key] intValue];
                if (theIndex >= 0 &&
                    theIndex  < [profileModel numberOfBookmarks]) {
                    NSString *guid = [[profileModel profileAtIndex:theIndex] objectForKey:KEY_GUID];
                    _urlHandlersByGuid[key] = guid;
                }
            }
        } else {
            for (id key in tempDict) {
                NSString* guid = [tempDict objectForKey:key];
                if ([profileModel indexOfProfileWithGuid:guid] >= 0) {
                    _urlHandlersByGuid[key] = guid;
                }
            }
        }
    }
    return self;
}

- (void)connectBookmarkWithGuid:(NSString*)guid toScheme:(NSString*)scheme {
    NSURL *appURL = nil;
    BOOL set = YES;

    appURL = (NSURL *)LSCopyDefaultApplicationURLForURL((CFURLRef)[NSURL URLWithString:[scheme stringByAppendingString:@":"]],
                                                        kLSRolesAll,
                                                        NULL);
    [appURL autorelease];

    if (appURL == nil) {
        set = ([iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"LaunchServices.NoHandler", nil, [NSBundle mainBundle], @"There is currently no handler.", @"Alert message indicating there is currently no handler for a URL scheme")
                                          actions:@[ iTermLocalizedOK(), iTermLocalizedCancel() ]
                                    actionMapping:nil
                                        accessory:nil
                                       identifier:nil
                                      silenceable:kiTermWarningTypePersistent
                                          heading:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"LaunchServices.NotDefaultHandlerTitle", nil, [NSBundle mainBundle], @"iTerm is not the default handler for %@. Would you like to set iTerm as the default handler?", @"Alert title asking whether to make iTerm the default handler; %@ is the URL scheme"), scheme]
                                      cancelLabel:iTermLocalizedCancel()
                                           window:nil] == kiTermWarningSelection0);
    // Localization unneeded
    } else if (![[[NSFileManager defaultManager] displayNameAtPath:[appURL path]] isEqualToString:@"iTerm 2"]) {
        NSString *theTitle = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"LaunchServices.NotDefaultHandlerTitle", nil, [NSBundle mainBundle], @"iTerm is not the default handler for %@. Would you like to set iTerm as the default handler?", @"Alert title asking whether to make iTerm the default handler; %@ is the URL scheme"), scheme];
        set = ([iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"LaunchServices.CurrentHandler", nil, [NSBundle mainBundle], @"The current handler is: %@", @"Alert message; %@ is the name of the current handler application"), [[NSFileManager defaultManager] displayNameAtPath:[appURL path]]]
                                          actions:@[ iTermLocalizedOK(), iTermLocalizedCancel() ]
                                    actionMapping:nil
                                        accessory:nil
                                       identifier:nil
                                      silenceable:kiTermWarningTypePersistent
                                          heading:theTitle
                                      cancelLabel:iTermLocalizedCancel()
                                           window:nil] == kiTermWarningSelection0);
    }

    if (set) {
        _urlHandlersByGuid[scheme] = guid;
        LSSetDefaultHandlerForURLScheme((CFStringRef)scheme,
                                        (CFStringRef)[[NSBundle mainBundle] bundleIdentifier]);
    }
    [self updateUserDefaults];
}

- (void)registerForiTerm2Scheme {
    LSSetDefaultHandlerForURLScheme((CFStringRef)@"iterm2",
                                    (CFStringRef)[[NSBundle mainBundle] bundleIdentifier]);
}


- (void)disconnectHandlerForScheme:(NSString*)scheme {
    [_urlHandlersByGuid removeObjectForKey:scheme];
    [self updateUserDefaults];
}

- (NSString *)guidForScheme:(NSString *)scheme {
    return _urlHandlersByGuid[scheme];
}

- (void)updateUserDefaults {
    [[iTermUserDefaults userDefaults] setObject:_urlHandlersByGuid
                                              forKey:kUrlHandlersUserDefaultsKey];
}

- (NSString *)bundleIDForDefaultHandlerForScheme:(NSString *)scheme {
    NSURL *schemeAsURL = [NSURL URLWithString:[scheme stringByAppendingString:@":"]];
    if (!schemeAsURL) {
        return nil;
    }
    NSURL *appURL = [[NSWorkspace sharedWorkspace] URLForApplicationToOpenURL:schemeAsURL];
    if (!appURL) {
        return nil;
    }
    NSBundle *bundle = [NSBundle bundleWithURL:appURL];
    return bundle.bundleIdentifier;
}

- (Profile *)profileForScheme:(NSString *)scheme {
    if (![self iTermIsDefaultForScheme:scheme]) {
        return nil;
    }
    return [[ProfileModel sharedInstance] bookmarkWithGuid:[self guidForScheme:scheme]];
}

- (BOOL)pickApplicationToOpenFile:(NSString *)fullPath {
    DLog(@"Showing app open panel");
    BOOL picked = NO;
    _currentFileUrlForOpenPanel = [NSURL fileURLWithPath:fullPath];
    NSOpenPanel* panel = [NSOpenPanel openPanel];
    panel.delegate = self;
    panel.allowsMultipleSelection = NO;
    if ([panel runModal] == NSModalResponseOK) {
        picked = YES;
        RLog(@"Selected app has url %@", RLogRedact(panel.URL, @"[path]"));
        NSBundle *appBundle = [NSBundle bundleWithURL:panel.URL];
        NSString *bundleId = [appBundle bundleIdentifier];
        DLog(@"Bundle id is %@", bundleId);
        if (bundleId) {
            NSString *uti;
            NSError *error;
            if ([_currentFileUrlForOpenPanel getResourceValue:&uti forKey:NSURLTypeIdentifierKey error:&error]) {
                RLog(@"UTI is %@. Make it the default viewer.", uti);
                LSSetDefaultRoleHandlerForContentType((CFStringRef)uti,
                                                      kLSRolesViewer,
                                                      (CFStringRef)bundleId);
                _currentFileUrlForOpenPanel = nil;
            }
        }
    }
    return picked;
}

- (BOOL)offerToPickApplicationToOpenFile:(NSString *)fullPath {
    DLog(@"Offer to pick an app to open %@", fullPath);
    const iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"LaunchServices.ChooseAppMessage", nil, [NSBundle mainBundle], @"Choose an application on your computer to open this file.", @"Alert message asking the user to choose an application to open a file")
                                   actions:@[ [iTermWarningAction localOnlyActionWithLabel:NSLocalizedStringWithDefaultValue(@"LaunchServices.ChooseApplicationButton", nil, [NSBundle mainBundle], @"Choose Application…", @"Button that lets the user choose an application to open a file")], iTermLocalizedCancel() ]
                             actionMapping:nil
                                 accessory:nil
                                identifier:nil
                               silenceable:kiTermWarningTypePersistent
                                   heading:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"LaunchServices.NoAppToOpenDocument", nil, [NSBundle mainBundle], @"There is no application set to open the document “%@”", @"Alert title; %@ is the document file name"), [fullPath lastPathComponent]]
                               cancelLabel:iTermLocalizedCancel()
                                    window:nil];
    if (selection == kiTermWarningSelection0) {
        return [self pickApplicationToOpenFile:fullPath];
    } else {
        DLog(@"Offer declined");
        return NO;
    }
}

- (void)openFile:(NSString *)fullPath
          window:(NSWindow *)window
      completion:(void (^)(BOOL ok))completion {
    [self openFile:fullPath fragment:nil target:nil window:window completion:completion];
}

- (void)openFile:(NSString *)fullPath
        fragment:(NSString *)fragment
          target:(NSString *)target
          window:(NSWindow *)window
      completion:(void (^)(BOOL ok))completion {
    RLog(@"openFile: %@ with fragment %@", RLogRedact(fullPath, @"[path]"), RLogRedact(fragment, [NSString stringWithFormat:@"[%@ characters]", @(fragment.length)]));
    NSURL *url;
    BOOL shouldOfferToPickAppOnError = NO;
    if (fragment) {
        NSURLComponents *components = [NSURLComponents componentsWithURL:[NSURL fileURLWithPath:fullPath]
                                                 resolvingAgainstBaseURL:NO];
        components.fragment = fragment;
        url = components.URL;
    } else {
        url = [NSURL fileURLWithPath:fullPath];
        shouldOfferToPickAppOnError = YES;
    }
    [[NSWorkspace sharedWorkspace] it_asyncOpenURL:url
                                            target:target
                                     configuration:[NSWorkspaceOpenConfiguration configuration]
                                             style:iTermOpenStyleTab
                                            upsell:YES
                                            window:window
                                        completion:^(NSRunningApplication *app, NSError *error) {
        if (error &&
            shouldOfferToPickAppOnError &&
            [self offerToPickApplicationToOpenFile:fullPath]) {
            DLog(@"Try to open %@ again", fullPath);
            const BOOL ok = [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:fullPath]];
            DLog(@"ok=%d", (int)ok);
            completion(ok);
            return;
        }
        completion(error == nil);
    }];
}

#pragma mark - Default Terminal

- (void)makeITermDefaultTerminal {
    NSString *iTermBundleId = [[NSBundle mainBundle] bundleIdentifier];
    [self setDefaultTerminal:iTermBundleId];
}

- (void)makeTerminalDefaultTerminal {
    [self setDefaultTerminal:@"com.apple.terminal"];
}

- (BOOL)iTermIsDefaultTerminal {
    CFStringRef unixExecutableContentType = (CFStringRef)@"public.unix-executable";
    CFStringRef unixHandler = LSCopyDefaultRoleHandlerForContentType(unixExecutableContentType, kLSRolesShell);
    NSString *iTermBundleId = [[NSBundle mainBundle] bundleIdentifier];
    BOOL result = [iTermBundleId isEqualToString:(NSString *)unixHandler];
    if (unixHandler) {
        CFRelease(unixHandler);
    }
    return result;
}

- (BOOL)iTermIsDefaultForScheme:(NSString *)scheme {
    NSString *handlerId = [self bundleIDForDefaultHandlerForScheme:scheme];
    NSString *iTermBundleId = [[NSBundle mainBundle] bundleIdentifier];
    // handlerId is nil when the scheme has no handler. -isEqualToString: is declared nonnull and
    // returns NO for nil.
    BOOL result = ((iTermBundleId && [handlerId isEqualToString:iTermBundleId]) ||
                   (handlerId && [@"net.sourceforge.iterm" isEqualToString:handlerId]));
    return result;
}

- (void)setDefaultTerminal:(NSString *)bundleId {
    CFStringRef unixExecutableContentType = (CFStringRef)@"public.unix-executable";
    LSSetDefaultRoleHandlerForContentType(unixExecutableContentType,
                                          kLSRolesShell,
                                          (CFStringRef) bundleId);
}

#pragma mark - NSOpenSavePanelDelegate

- (BOOL)panel:(id)sender shouldEnableURL:(NSURL *)url {
    Boolean acceptsItem = NO;
    LSCanURLAcceptURL((CFURLRef)_currentFileUrlForOpenPanel,
                      (CFURLRef)url,
                      kLSRolesViewer,
                      kLSAcceptDefault,
                      &acceptsItem);
    return (BOOL)acceptsItem;
}

@end
