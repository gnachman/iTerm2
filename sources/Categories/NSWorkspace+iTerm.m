//
//  NSWorkspace+iTerm.m
//  iTerm2
//
//  Created by George Nachman on 5/11/15.
//
//

#import "NSWorkspace+iTerm.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermMalloc.h"
#import "iTermWarning.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@implementation NSWorkspace (iTerm)

- (NSString *)temporaryFileNameWithPrefix:(NSString *)prefix suffix:(NSString *)suffix {
    NSString *template = [NSString stringWithFormat:@"%@XXXXXX%@", prefix ?: @"", suffix ?: @""];
    NSString *tempFileTemplate =
    [NSTemporaryDirectory() stringByAppendingPathComponent:template];
    const char *tempFileTemplateCString =
    [tempFileTemplate fileSystemRepresentation];
    char *tempFileNameCString = (char *)iTermMalloc(strlen(tempFileTemplateCString) + 1);
    strcpy(tempFileNameCString, tempFileTemplateCString);
    int fileDescriptor = mkstemps(tempFileNameCString, suffix.length);

    if (fileDescriptor == -1) {
        RLog(@"mkstemps failed with template %s: %s", tempFileNameCString, strerror(errno));
        free(tempFileNameCString);
        return nil;
    }
    close(fileDescriptor);
    NSString *filename = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:tempFileNameCString
                                                                                     length:strlen(tempFileNameCString)];
    free(tempFileNameCString);
    return filename;
}

- (BOOL)it_securityAgentIsActive {
    NSRunningApplication *activeApplication = [[NSWorkspace sharedWorkspace] frontmostApplication];
    NSString *bundleIdentifier = activeApplication.bundleIdentifier;
    return [bundleIdentifier isEqualToString:@"com.apple.SecurityAgent"];
}

- (void)it_openURL:(NSURL *)url
            target:target
             style:(iTermOpenStyle)style
            window:(NSWindow *)window {
    [self it_openURL:url
              target:target
       configuration:[NSWorkspaceOpenConfiguration configuration]
               style:style
              window:window];
}

- (BOOL)it_urlIsWeb:(NSURL *)url {
    if (!url) {
        return NO;
    }
    if (![@[ @"http", @"https", @"ftp", @"file" ] containsObject:url.scheme]) {
        // The browser configured in advanced settings and the built-in browser don't handle this scheme.
        return NO;
    }
    return YES;
}

// A very weak check of whether the URL is openable by the built-in browser. This can be used to
// check if it's worth nagging the user to install the plugin to open this URL.
- (BOOL)it_localBrowserCouldHypotheticallyHandleURL:(NSURL *)url {
    if (![iTermAdvancedSettingsModel browserProfiles]) {
        return NO;
    }
    if ([url.scheme isEqualToString:@"file"] && [self it_localBrowserIsCompatibleWithFileURL:url]) {
        return YES;
    }
    if (![iTermBrowserMetadata.supportedSchemes containsObject:url.scheme]) {
        return NO;
    }
    return YES;
}

// Is this URL one that would open locally, or would request consent to open locally?
- (BOOL)it_urlIsConditionallyLocallyOpenable:(NSURL *)url {
    DLog(@"%@", url);
    if (![self it_urlIsWeb:url]) {
        return NO;
    }
    if (![self it_localBrowserCouldHypotheticallyHandleURL:url]) {
        return NO;
    }
    if ([self it_isDefaultBrowserForWebURL:url]) {
        return YES;
    }
    return [self it_tryToOpenURLLocallyDespiteNotBeingDefaultBrowser:url
                                                              target:nil
                                                       configuration:nil
                                                               style:iTermOpenStyleTab
                                                            testOnly:YES
                                                              window:nil];
}

- (BOOL)it_urlIsLocallyOpenableWithUpsell:(NSURL *)url {
    DLog(@"%@", url);
    if (![self it_urlIsWeb:url]) {
        return NO;
    }
    if (![self it_localBrowserCouldHypotheticallyHandleURL:url]) {
        return NO;
    }
    return [self it_tryToOpenURLLocallyDespiteNotBeingDefaultBrowser:url
                                                              target:nil
                                                       configuration:nil
                                                               style:iTermOpenStyleTab
                                                            testOnly:YES
                                                              window:nil];
}

// A high-confidence check of whether we'd open this URL ourselves.
// Assumes a web URL (see it_urlIsWeb:).
- (BOOL)it_isDefaultBrowserForWebURL:(NSURL *)url {
    if (![iTermBrowserGateway browserAllowedCheckingIfNot:YES]) {
        return NO;
    }
    NSString *bundleID = [iTermAdvancedSettingsModel browserBundleID];
    return ([bundleID isEqual:NSBundle.mainBundle.bundleIdentifier] ||
            [self it_isDefaultAppForURL:url]);
}

- (void)it_openURL:(NSURL *)url
            target:(NSString *)target
     configuration:(NSWorkspaceOpenConfiguration *)configuration
             style:(iTermOpenStyle)style
            window:(NSWindow *)window {
    [self it_openURL:url
              target:target
       configuration:configuration
               style:style
              upsell:YES
              window:window];
}


- (BOOL)it_localBrowserIsCompatibleWithFileURL:(NSURL *)url {
    NSString *ext = url.pathExtension;
    if (ext.length == 0) {
        return NO;
    }

    UTType *type = [UTType typeWithFilenameExtension:ext];
    if (!type) {
        return NO;
    }

    // Core web formats
    return ([type conformsToType:UTTypeHTML] ||
            [type conformsToType:UTTypeXML] ||
            [type conformsToType:[UTType typeWithIdentifier:@"public.svg-image"]] ||
            [type conformsToType:[UTType typeWithIdentifier:@"public.css"]] ||
            [type conformsToType:[UTType typeWithIdentifier:@"com.netscape.javascript-source"]] ||
            [type conformsToType:UTTypePDF] ||

            // Images
            [type conformsToType:UTTypePNG] ||
            [type conformsToType:UTTypeJPEG] ||
            [type conformsToType:UTTypeGIF] ||
            [type conformsToType:[UTType typeWithIdentifier:@"org.webmproject.webp"]] ||
            [type conformsToType:[UTType typeWithIdentifier:@"public.heic"]]);
}

- (BOOL)it_tryToOpenFileURLLocally:(NSURL *)url
                     configuration:(NSWorkspaceOpenConfiguration *)configuration
                             style:(iTermOpenStyle)style
                            upsell:(BOOL)upsell
                            window:(NSWindow *)window
                        completion:(void (^)(NSRunningApplication *app, NSError *error))completion {
    if (![self it_localBrowserIsCompatibleWithFileURL:url]) {
        return NO;
    }

    return [self it_tryToOpenURLLocally:url
                                 target:nil
                          configuration:configuration
                                  style:style
                                 upsell:upsell
                                 window:window];
}

- (BOOL)it_openIfNonWebURL:(NSURL *)url
             configuration:(NSWorkspaceOpenConfiguration *)configuration
                     style:(iTermOpenStyle)style
                    upsell:(BOOL)upsell
                    window:(NSWindow *)window
                completion:(void (^)(NSRunningApplication *app, NSError *error))completion {
    if ([@[ @"http", @"https", @"ftp" ] containsObject:url.scheme]) {
        return NO;
    }
    if ([url.scheme isEqualToString:@"file"]) {
        // Some files could usefully be opened locally, like PDFs.
        if ([self it_tryToOpenFileURLLocally:url
                               configuration:configuration
                                       style:style
                                      upsell:upsell
                                      window:window
                                  completion:completion]) {
            return YES;
        }
    }
    DLog(@"Non-web scheme");
    [self openURL:url
    configuration:configuration
completionHandler:^(NSRunningApplication *app, NSError *error) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(app, error);
            });
        }
    }];
    return YES;
}

- (void)it_openURL:(NSURL *)url
            target:(NSString *)target
     configuration:(NSWorkspaceOpenConfiguration *)configuration
             style:(iTermOpenStyle)style
            upsell:(BOOL)upsell
            window:(NSWindow *)window {
    RLog(@"%@", RLogRedact(url, @"[url]"));
    if (!url) {
        return;
    }
    if ([self it_openIfNonWebURL:url configuration:configuration style:style upsell:upsell window:window completion:nil]) {
        return;
    }

    if ([self it_tryToOpenURLLocally:url target:target configuration:configuration style:style upsell:upsell window:window]) {
        return;
    }

    [self it_openURLWithDefaultBrowser:url
                         configuration:configuration
                            completion:^(NSRunningApplication *app, NSError *error) {}];
}

- (BOOL)it_tryToOpenURLLocally:(NSURL *)url
                        target:(NSString *)target
                 configuration:(NSWorkspaceOpenConfiguration *)configuration
                         style:(iTermOpenStyle)style
                        upsell:(BOOL)upsell
                        window:(NSWindow *)window {
    if (!upsell && ![iTermBrowserGateway browserAllowedCheckingIfNot:YES]) {
        return NO;
    }
    if (![self it_localBrowserCouldHypotheticallyHandleURL:url]) {
        return NO;
    }
    if ([self it_isDefaultBrowserForWebURL:url]) {
        // We are the default app. Skip all the machinery and open it directly.
        if ([self it_openURLLocally:url
                             target:target
                      configuration:configuration
                          openStyle:style]) {
            return YES;
        }
    }
    if (upsell) {
        // This feature is new and this is the main way people will discover it. Sorry for the annoyance :(
        if ([self it_tryToOpenURLLocallyDespiteNotBeingDefaultBrowser:url
                                                               target:target
                                                        configuration:configuration
                                                                style:style
                                                             testOnly:NO
                                                               window:window]) {
            return YES;
        }
    }
    return NO;
}

- (void)it_openURLWithDefaultBrowser:(NSURL *)url
                       configuration:(NSWorkspaceOpenConfiguration *)configuration
                          completion:(void (^)(NSRunningApplication *app, NSError *error))completion {
    NSString *bundleID = [iTermAdvancedSettingsModel browserBundleID];
    if ([bundleID stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length == 0) {
        // No custom app configured in advanced settings so use the systemwide default.
        RLog(@"Empty custom bundle ID “%@”", bundleID);
        [self openURL:url configuration:configuration completionHandler:^(NSRunningApplication *app, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(app, error);
            });
        }];
        return;
    }
    NSURL *appURL = [self URLForApplicationWithBundleIdentifier:bundleID];
    if (!appURL) {
        // The custom app configured in advanced settings isn't installed. Use the sytemwide default.
        RLog(@"No url for bundle ID %@", bundleID);
        [self openURL:url configuration:configuration completionHandler:^(NSRunningApplication *app, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(app, error);
            });
        }];
        return;
    }

    // Open with the advanced-settings-configured default browser.
    RLog(@"Open %@ with %@", RLogRedact(url, @"[url]"), RLogRedact(appURL, @"[path]"));
    [self openURLs:@[ url ]
withApplicationAtURL:appURL
     configuration:configuration
 completionHandler:^(NSRunningApplication *app, NSError *error) {
        if (error) {
            // That didn't work so just use the default browser
            return [self openURL:url configuration:configuration completionHandler:completion];
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(app, error);
            });
        }
    }];
}

- (void)it_asyncOpenURL:(NSURL *)url
                 target:(NSString *)target
          configuration:(NSWorkspaceOpenConfiguration *)configuration
                  style:(iTermOpenStyle)style
                 upsell:(BOOL)upsell
                 window:(NSWindow *)window
             completion:(void (^)(NSRunningApplication *app, NSError *error))completion {
    DLog(@"%@", url);
    if (!url) {
        return;
    }
    if ([self it_openIfNonWebURL:url
                   configuration:configuration
                           style:style
                          upsell:upsell
                          window:window
                      completion:completion]) {
        return;
    }
    if ([self it_tryToOpenURLLocally:url target:target configuration:configuration style:style upsell:upsell window:window]) {
        completion([NSRunningApplication currentApplication], nil);
        return;
    }
    [self it_openURLWithDefaultBrowser:url
                         configuration:configuration
                            completion:completion];
}

- (BOOL)it_isDefaultAppForURL:(NSURL *)url {
    if (!url) {
        return NO;
    }

    // Ask NSWorkspace for the app that would open it
    NSURL *appURL = [[NSWorkspace sharedWorkspace] URLForApplicationToOpenURL:url];

    // Extract its bundle ID
    if (appURL != nil) {
        NSBundle *bundle = [NSBundle bundleWithURL:appURL];
        NSString *bundleID = bundle.bundleIdentifier;
        return [bundleID isEqual:NSBundle.mainBundle.bundleIdentifier];
    }
    return NO;
}

// In test-only mode, returns whether the URL could be opened locally if the
// user were hypothetically to consent should consent be needed.
- (BOOL)it_tryToOpenURLLocallyDespiteNotBeingDefaultBrowser:(NSURL *)url
                                                     target:(NSString *)target
                                              configuration:(NSWorkspaceOpenConfiguration *)configuration
                                                      style:(iTermOpenStyle)style
                                                   testOnly:(BOOL)testOnly
                                                     window:(NSWindow *)window {
    if (![iTermBrowserGateway browserAllowedCheckingIfNot:YES]) {
        if ([iTermBrowserGateway shouldOfferPlugin]) {
            if (testOnly) {
                return [iTermBrowserGateway wouldUpsell];
            }
            switch ([iTermBrowserGateway upsell]) {
                case iTermTriStateTrue:
                    // User is downloading plugin. Return yes and you'll have to try again.
                    return YES;
                case iTermTriStateFalse:
                    // Use system browser.
                    return NO;
                case iTermTriStateOther:
                    // Cancel.
                    return YES;
            }
        } else {
            // Plugin not available, just use system browser.
            return NO;
        }
    }
    NSString *identifier;
    const BOOL isFileURL = [url.scheme isEqualToString:@"file"];
    if (isFileURL) {
        identifier = @"NoSyncOpenLinksInAppForFileURL";
    } else {
        identifier = @"NoSyncOpenLinksInApp";
    }
    if (testOnly) {
        NSNumber *n = [iTermWarning conditionalSavedSelectionForIdentifier:identifier];
        if (n) {
            return n.intValue == kiTermWarningSelection1;
        }
        return YES;
    }
    iTermWarningSelection selection = kiTermWarningSelection0;
    switch (style) {
        case iTermOpenStyleWindow:
        case iTermOpenStyleTab:
            if (isFileURL) {
                selection = [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"OpenLink.FileTitle", nil, [NSBundle mainBundle], @"iTerm2 can display files like this in its built-in web browser! Would you like to open this link in iTerm2?", @"Prompt asking whether to open a file in iTerm2 instead of the default app")
                                                      actions:@[ [iTermWarningAction localOnlyActionWithLabel:NSLocalizedStringWithDefaultValue(@"OpenLink.UseDefaultApp", nil, [NSBundle mainBundle], @"Use Default App", @"Button to open a file in the default application")], NSLocalizedStringWithDefaultValue(@"OpenLink.OpenIniTerm2", nil, [NSBundle mainBundle], @"Open in iTerm2", @"Button to open a link in iTerm2"), iTermLocalizedCancel()]
                                                    accessory:nil
                                                   identifier:identifier
                                                  silenceable:kiTermWarningTypePermanentlySilenceable
                                                      heading:NSLocalizedStringWithDefaultValue(@"OpenLink.Heading", nil, [NSBundle mainBundle], @"Open in iTerm2?", @"Heading of the prompt asking whether to open a link in iTerm2")
                                                       window:window];
            } else {
                selection = [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"OpenLink.WebTitle", nil, [NSBundle mainBundle], @"iTerm2 can display web pages! Would you like to open this link in iTerm2?", @"Prompt asking whether to open a web link in iTerm2 instead of the default browser")
                                                      actions:@[ [iTermWarningAction localOnlyActionWithLabel:NSLocalizedStringWithDefaultValue(@"OpenLink.UseDefaultBrowser", nil, [NSBundle mainBundle], @"Use Default Browser", @"Button to open a link in the default web browser")], NSLocalizedStringWithDefaultValue(@"OpenLink.OpenIniTerm2", nil, [NSBundle mainBundle], @"Open in iTerm2", @"Button to open a link in iTerm2"), iTermLocalizedCancel()]
                                                    accessory:nil
                                                   identifier:identifier
                                                  silenceable:kiTermWarningTypePermanentlySilenceable
                                                      heading:NSLocalizedStringWithDefaultValue(@"OpenLink.Heading", nil, [NSBundle mainBundle], @"Open in iTerm2?", @"Heading of the prompt asking whether to open a link in iTerm2")
                                                       window:window];
            }
            break;
        case iTermOpenStyleVerticalSplit:
        case iTermOpenStyleHorizontalSplit:
        case iTermOpenStyleFloatingPane:
            // Implied consent - no way to open in a split otherwise!
            selection = kiTermWarningSelection1;
            break;
    }
    if (selection == kiTermWarningSelection2) {
        // Cancel: do nothing. Return YES to prevent the caller from opening in the default browser.
        return YES;
    }
    if (selection != kiTermWarningSelection1) {
        return NO;
    }
    return [self it_openURLLocally:url target:target configuration:configuration openStyle:style];
}

- (BOOL)it_openURLLocally:(NSURL *)url
                   target:(NSString *)target
            configuration:(NSWorkspaceOpenConfiguration *)configuration
                openStyle:(iTermOpenStyle)openStyle {
    return [[iTermController sharedInstance] openURL:url
                                              target:target
                                           openStyle:openStyle
                                              select:configuration.activates];
}

static NSMutableSet<NSString * > *urlTokens;

- (NSString *)it_newToken {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        urlTokens = [NSMutableSet set];
    });
    NSString *token = [[NSUUID UUID] UUIDString];
    [urlTokens addObject:token];
    return token;
}

- (BOOL)it_checkToken:(NSString *)token {
    if (![urlTokens containsObject:token]) {
        return NO;
    }
    [urlTokens removeObject:token];
    return YES;
}

- (void)it_revealInFinder:(NSString *)path {
    NSURL *finderURL = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:@"com.apple.finder"];
    if (!finderURL) {
        RLog(@"Can't find Finder");
        return;
    }
    [[NSWorkspace sharedWorkspace] openURLs:@[ [NSURL fileURLWithPath:path] ]
                       withApplicationAtURL:finderURL
                              configuration:[NSWorkspaceOpenConfiguration configuration]
                          completionHandler:nil];
}

- (NSString *)it_defaultBrowserNameForURL:(NSURL *)url {
    CFErrorRef error;
    NSURL *URL = url ?: [NSURL URLWithString:@"http://example.com"];
    NSURL *appUrl = (__bridge_transfer NSURL *)LSCopyDefaultApplicationURLForURL((__bridge CFURLRef)URL,
                                                                                 kLSRolesAll,
                                                                                 &error);
    if (appUrl) {
        NSString *name = nil;
        [appUrl getResourceValue:&name forKey:NSURLLocalizedNameKey error:NULL];
        if (name) {
            return name;
        }
    }
    return NSLocalizedStringWithDefaultValue(@"WebViewWrapper.DefaultBrowser", nil, [NSBundle mainBundle], @"Default Browser", @"Name used for the user’s default web browser when its real name is unknown");
}

- (BOOL)it_linksOpenInBuiltInBrowser:(NSURL *)url {
    if (![self it_urlIsWeb:url] || ![self it_localBrowserCouldHypotheticallyHandleURL:url]) {
        return NO;
    }
    // Use the cached answer. Checking again when it is NO verifies the plugin's signature and
    // posts iTermBrowserGateway.didChange, too much to do each time a preview opens.
    if (![iTermBrowserGateway browserAllowedCheckingIfNot:NO]) {
        return NO;
    }
    // Same as it_isDefaultBrowserForWebURL:, which would check the plugin again.
    NSString *bundleID = [iTermAdvancedSettingsModel browserBundleID];
    if ([bundleID isEqual:NSBundle.mainBundle.bundleIdentifier] || [self it_isDefaultAppForURL:url]) {
        return YES;
    }
    NSNumber *saved = [iTermWarning conditionalSavedSelectionForIdentifier:@"NoSyncOpenLinksInApp"];
    return saved != nil && saved.intValue == kiTermWarningSelection1;
}

- (void)it_openURLInExternalBrowser:(NSURL *)url {
    RLog(@"Open %@ in the external browser", RLogRedact(url, @"[url]"));
    [self it_openURLWithDefaultBrowser:url
                         configuration:[NSWorkspaceOpenConfiguration configuration]
                            completion:^(NSRunningApplication *app, NSError *error) {}];
}

- (NSString *)it_externalBrowserNameForURL:(NSURL *)url {
    // Mirrors it_openURLWithDefaultBrowser:configuration:completion:.
    NSString *bundleID = [[iTermAdvancedSettingsModel browserBundleID] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (bundleID.length > 0) {
        NSURL *appURL = [self URLForApplicationWithBundleIdentifier:bundleID];
        NSString *name = nil;
        if (appURL && [appURL getResourceValue:&name forKey:NSURLLocalizedNameKey error:NULL] && name) {
            return name;
        }
    }
    return [self it_defaultBrowserNameForURL:url];
}

- (BOOL)it_externalBrowserIsITerm2ForURL:(NSURL *)url {
    // Mirrors it_openURLWithDefaultBrowser:configuration:completion:.
    NSString *bundleID = [[iTermAdvancedSettingsModel browserBundleID] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (bundleID.length > 0 && [self URLForApplicationWithBundleIdentifier:bundleID] != nil) {
        return [bundleID isEqualToString:NSBundle.mainBundle.bundleIdentifier];
    }
    return [self it_isDefaultAppForURL:url];
}

@end
