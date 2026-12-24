/*
 **  iTermNotificationController.m
 **
 **  Copyright (c) 2006
 **
 **  Author: David E. Nedrow
 **
 **  Project: iTerm
 **
 **  Description: Implements the delegate for notifications.
 **               See iTermNotificationController.h for usage information.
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

#import "iTermNotificationController.h"

#import "DebugLogging.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermController.h"
#import "iTermImage.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "NSImage+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "PreferencePanel.h"
#import "PseudoTerminal.h"
#import "PTYSession.h"
#import "PTYTab.h"

@interface iTermNotificationController ()
- (void)ensureNotificationPermissionsWithCompletion:(void (^)(BOOL granted))completion;
@property (nonatomic, strong) NSMutableArray<void (^)(BOOL granted)> *pendingPermissionCompletions;
@property (nonatomic, assign) BOOL checkingPermissions;
@end

@implementation iTermNotificationController

+ (id)sharedInstance {
    static iTermNotificationController *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        // Register as delegate for notification center
        [UNUserNotificationCenter currentNotificationCenter].delegate = self;
        _pendingPermissionCompletions = [NSMutableArray array];
        _checkingPermissions = NO;
    }
    return self;
}

- (void)ensureNotificationPermissionsWithCompletion:(void (^)(BOOL granted))completion {
    [self.pendingPermissionCompletions addObject:[completion copy]];
    
    if (self.checkingPermissions) {
        return;
    }
    
    self.checkingPermissions = YES;
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings * _Nonnull settings) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RLog(@"auth status %@", @(settings.authorizationStatus));
            switch (settings.authorizationStatus) {
                case UNAuthorizationStatusAuthorized:
                    [self invokeAllPendingCompletionsWithResult:YES];
                    break;

                case UNAuthorizationStatusNotDetermined: {
                    [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge)
                                          completionHandler:^(BOOL authGranted, NSError * _Nullable error) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (error) {
                                RLog(@"Notification authorization error: %@", error);
                            }
                            RLog(@"granted=%@", @(authGranted));
                            [self invokeAllPendingCompletionsWithResult:authGranted];
                        });
                    }];
                    break;
                }

                case UNAuthorizationStatusDenied:
                case UNAuthorizationStatusProvisional:
                default:
                    [self invokeAllPendingCompletionsWithResult:NO];
                    break;
            }
        });
    }];
}

- (void)invokeAllPendingCompletionsWithResult:(BOOL)granted {
    NSArray<void (^)(BOOL granted)> *completions = [self.pendingPermissionCompletions copy];
    [self.pendingPermissionCompletions removeAllObjects];
    self.checkingPermissions = NO;
    
    for (void (^completion)(BOOL granted) in completions) {
        completion(granted);
    }
}

- (void)notify:(NSString *)title {
    [self notify:title withDescription:nil];
}

- (void)notify:(NSString *)title withDescription:(NSString *)description {
      [self notify:title
        withDescription:description
            windowIndex:-1
               tabIndex:-1
              viewIndex:-1];
}

- (BOOL)notify:(NSString *)title
    withDescription:(NSString *)description
        windowIndex:(int)windowIndex
           tabIndex:(int)tabIndex
          viewIndex:(int)viewIndex {
    return [self notify:title
             withDescription:description
                 windowIndex:windowIndex
                    tabIndex:tabIndex
                   viewIndex:viewIndex
                      sticky:NO];
}

- (BOOL)notifyRich:(NSString *)title
      withSubtitle:(NSString *)subtitle
   withDescription:(NSString *)description
         withImage:(NSString *)image
       windowIndex:(int)windowIndex
          tabIndex:(int)tabIndex
         viewIndex:(int)viewIndex {
    RLog(@"Notify title=%@ description=%@ window=%@ tab=%@ view=%@",
            RLogRedact(title, @"[title]"), RLogRedact(description, [NSString stringWithFormat:@"[%@ characters]", @(description.length)]), @(windowIndex), @(tabIndex), @(viewIndex));

    if (description == nil) {
        DLog(@"notifyRich passed nil description.");
        return NO;
    }
    [self postNotificationAboutSessionAtWindowIndex:windowIndex
                                           tabIndex:tabIndex
                                          viewIndex:viewIndex
                                              title:title
                                           subtitle:subtitle
                                               body:description
                                          imagePath:image];
    return YES;
}

- (BOOL)notify:(NSString *)title
    withDescription:(NSString *)description
        windowIndex:(int)windowIndex
           tabIndex:(int)tabIndex
          viewIndex:(int)viewIndex
             sticky:(BOOL)sticky {
    RLog(@"Notify title=%@ description=%@ window=%@ tab=%@ view=%@ sticky=%@",
         RLogRedact(title, @"[title]"), RLogRedact(description, [NSString stringWithFormat:@"[%@ characters]", @(description.length)]), @(windowIndex), @(tabIndex), @(viewIndex), @(sticky));
    [self postNotificationAboutSessionAtWindowIndex:windowIndex
                                           tabIndex:tabIndex
                                          viewIndex:viewIndex
                                              title:title
                                           subtitle:nil
                                               body:description
                                          imagePath:nil];
    return YES;
}

// Builds and posts a notification about the session at the given indexes,
// which may be -1 for a notification about no session. Any of title,
// subtitle, body and imagePath may be nil. The image, if any, is attached only
// once permission to post is known to be granted.
- (void)postNotificationAboutSessionAtWindowIndex:(int)windowIndex
                                         tabIndex:(int)tabIndex
                                        viewIndex:(int)viewIndex
                                            title:(NSString *)title
                                         subtitle:(NSString *)subtitle
                                             body:(NSString *)body
                                        imagePath:(NSString *)image {
    NSDictionary *userInfo = [self userInfoForWindowIndex:windowIndex tabIndex:tabIndex viewIndex:viewIndex];
    [self postNotificationWithUserInfo:userInfo title:title subtitle:subtitle body:body imagePath:image];
}

- (void)notifyTrigger:(NSString *)title
      withDescription:(NSString *)description
      sessionStableID:(NSString *)stableID
         sessionEnded:(BOOL)sessionEnded {
    NSDictionary *userInfo = [iTermNotificationController userInfoForTriggerWithSessionStableID:stableID
                                                                                  sessionEnded:sessionEnded];
    [self postNotificationWithUserInfo:userInfo title:title subtitle:nil body:description imagePath:nil];
}

- (void)postNotificationWithUserInfo:(NSDictionary *)userInfo
                               title:(NSString *)title
                            subtitle:(NSString *)subtitle
                                body:(NSString *)body
                           imagePath:(NSString *)image {
    UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
    content.title = title ?: @"";
    if (subtitle != nil) {
        content.subtitle = subtitle;
    }
    content.body = body ?: @"";
    content.userInfo = userInfo;
    NSString *threadIdentifier = [iTermNotificationController threadIdentifierForUserInfo:content.userInfo];
    if (threadIdentifier) {
        content.threadIdentifier = threadIdentifier;
    }
    if (![iTermAdvancedSettingsModel silentUserNotifications]) {
        content.sound = [UNNotificationSound defaultSound];
    }

    void (^interceptor)(UNNotificationContent *) = iTermNotificationController.sessionNotificationInterceptorForTesting;
    if (interceptor) {
        interceptor(content);
        return;
    }

    [self ensureNotificationPermissionsWithCompletion:^(BOOL granted) {
        if (!granted) {
            DLog(@"Notification permission not granted");
            return;
        }
        if (image != nil) {
            NSData *data = [NSData dataWithContentsOfFile:image];
            if (data != nil) {
                NSImage *nsImage = [[[iTermImage imageWithCompressedData:data] images] firstObject];
                if (nsImage) {
                    NSString *tempDir = NSTemporaryDirectory();
                    NSString *filename = [NSString stringWithFormat:@"iterm-notification-image-%f.png", [NSDate timeIntervalSinceReferenceDate]];
                    NSString *tempPath = [tempDir stringByAppendingPathComponent:filename];
                    
                    [nsImage saveAsPNGTo:tempPath];
                    
                    NSURL *tempURL = [NSURL fileURLWithPath:tempPath];
                    NSError *error = nil;
                    UNNotificationAttachment *attachment = [UNNotificationAttachment attachmentWithIdentifier:@"image"
                                                                                                             URL:tempURL
                                                                                                         options:nil
                                                                                                           error:&error];
                    if (attachment && !error) {
                        content.attachments = @[attachment];
                    } else if (error) {
                        DLog(@"Error creating notification attachment: %@", error);
                    }
                }
            }
        }
        
        NSString *identifier = [NSString stringWithFormat:@"iterm-notification-%f", [NSDate timeIntervalSinceReferenceDate]];
        UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:identifier
                                                                              content:content
                                                                              trigger:nil];
        
        DLog(@"Post notification %@", request);
        [[UNUserNotificationCenter currentNotificationCenter] addNotificationRequest:request
                                                               withCompletionHandler:^(NSError * _Nullable error) {
            if (error) {
                RLog(@"Error posting notification: %@", error);
            }
        }];
    }];
}

- (void)postNotificationWithTitle:(NSString *)title detail:(NSString *)detail URL:(NSURL *)url {
    [self ensureNotificationPermissionsWithCompletion:^(BOOL granted) {
        if (!granted) {
            DLog(@"Notification permission not granted");
            return;
        }
        
        UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
        content.title = title ?: @"";
        content.body = detail ?: @"";
        content.userInfo = @{ @"URL": url.absoluteString ?: @"" };
        
        if (![iTermAdvancedSettingsModel silentUserNotifications]) {
            content.sound = [UNNotificationSound defaultSound];
        }
        
        NSString *identifier = [NSString stringWithFormat:@"iterm-notification-%f", [NSDate timeIntervalSinceReferenceDate]];
        UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:identifier
                                                                              content:content
                                                                              trigger:nil];
        
        DLog(@"Post notification %@", request);
        [[UNUserNotificationCenter currentNotificationCenter] addNotificationRequest:request
                                                               withCompletionHandler:^(NSError * _Nullable error) {
            if (error) {
                RLog(@"Error posting notification: %@", error);
            }
        }];
    }];
}

- (void)postNotificationWithTitle:(NSString *)title
                           detail:(NSString *)detail
         callbackNotificationName:(NSString *)name
     callbackNotificationUserInfo:(NSDictionary *)userInfo {
    [self postNotificationWithTitle:title detail:detail callbackNotificationName:name callbackNotificationUserInfo:userInfo actionButtonTitle:nil];
}

- (void)postNotificationWithTitle:(NSString *)title
                           detail:(NSString *)detail
         callbackNotificationName:(NSString *)name
     callbackNotificationUserInfo:(NSDictionary *)userInfo
                actionButtonTitle:(NSString *)actionButtonTitle {
    [self ensureNotificationPermissionsWithCompletion:^(BOOL granted) {
        if (!granted) {
            DLog(@"Notification permission not granted");
            return;
        }
        
        UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
        content.title = title ?: @"";
        content.body = detail ?: @"";
        content.userInfo = @{ @"CallbackNotificationName": name ?: @"",
                              @"CallbackUserInfo": userInfo ?: @{} };
        
        if (![iTermAdvancedSettingsModel silentUserNotifications]) {
            content.sound = [UNNotificationSound defaultSound];
        }
        
        if (actionButtonTitle) {
            UNNotificationAction *action = [UNNotificationAction actionWithIdentifier:@"action"
                                                                                title:actionButtonTitle
                                                                              options:UNNotificationActionOptionForeground];
            UNNotificationCategory *category = [UNNotificationCategory categoryWithIdentifier:@"actionable"
                                                                                       actions:@[action]
                                                                             intentIdentifiers:@[]
                                                                                       options:UNNotificationCategoryOptionNone];
            [[UNUserNotificationCenter currentNotificationCenter] setNotificationCategories:[NSSet setWithObject:category]];
            content.categoryIdentifier = @"actionable";
        }
        
        NSString *identifier = [NSString stringWithFormat:@"iterm-notification-%f", [NSDate timeIntervalSinceReferenceDate]];
        UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:identifier
                                                                              content:content
                                                                              trigger:nil];
        
        DLog(@"Post notification %@", request);
        [[UNUserNotificationCenter currentNotificationCenter] addNotificationRequest:request
                                                               withCompletionHandler:^(NSError * _Nullable error) {
            if (error) {
                RLog(@"Error posting notification: %@", error);
            }
        }];
    }];
}


- (void)notificationWasClicked:(id)clickContext {
    // The user info can hold a URL or a web page's origin, so only its keys
    // go to the retrospective log.
    NSDictionary *clickDictionary = [NSDictionary castFrom:clickContext];
    RLog(@"notificationWasClicked:%@",
         RLogRedact(clickContext,
                    [NSString stringWithFormat:@"[keys: %@]",
                     [[clickDictionary.allKeys valueForKey:@"description"] componentsJoinedByString:@", "]]));

    NSString *callbackName = clickContext[@"CallbackNotificationName"];
    NSDictionary *callbackUserInfo = clickContext[@"CallbackUserInfo"];
    if (callbackName && callbackUserInfo) {
        [[NSNotificationCenter defaultCenter] postNotificationName:callbackName object:nil userInfo:callbackUserInfo];
        return;
    }

    iTermController *controller = [iTermController sharedInstance];
    // Only a notification posted for a URL has a URL key. Without one there is nothing to
    // open, and the click goes on to reveal the notification's session, if it has one.
    NSString *urlString = clickContext[@"URL"];
    NSURL *url = urlString ? [NSURL URLWithString:urlString] : nil;
    if (url) {
        [[NSWorkspace sharedWorkspace] it_openURL:url
                                           target:nil
                                            style:iTermOpenStyleTab
                                           window:controller.currentTerminal.window];
        return;
    }

    PTYSession *theSession = [self sessionForClickContext:clickContext];
    DLog(@"Reveal %@", theSession);
    if (theSession) {
        [self revealSessionForNotificationClick:theSession];
        [self passClickOnWebNotificationWithClickContext:clickContext toSession:theSession];
    }
}

#pragma mark UNUserNotificationCenterDelegate Methods

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completionHandler {
    completionHandler(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionSound);
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))completionHandler {
    [self notificationWasClicked:response.notification.request.content.userInfo];
    completionHandler();
}

@end
