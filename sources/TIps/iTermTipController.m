//
//  iTermTipController.m
//  iTerm2
//
//  Created by George Nachman on 6/16/15.
//
//

#import "iTermTipController.h"
#import <Cocoa/Cocoa.h>

#import "NSApplication+iTerm.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermTip.h"
#import "iTermTipData.h"
#import "iTermTipWindowController.h"
#import "iTermUserDefaults.h"
#import "iTerm2SharedARC-Swift.h"

static NSString *const kUnshowableTipsKey = @"NoSyncTipsToNotShow";
static NSString *const kLastTipTimeKey = @"NoSyncLastTipTime";
static NSString *const kTipsDisabledKey = @"NoSyncTipsDisabled";  // There's an advanced pref with the same name.
static const NSTimeInterval kSecondsPerDay = 24 * 60 * 60;
static NSString *const kPermissionToShowTip = @"NoSyncPermissionToShowTip";

@interface iTermTipController()<iTermTipWindowDelegate>
@property(nonatomic, strong) NSDictionary *tips;
@property(nonatomic, copy) NSString *currentTipName;
@end

#define ALWAYS_SHOW_TIP 0

@implementation iTermTipController {
    BOOL _showingTip;
    iTermTipWindowController *_currentTipWindowController;
}

+ (instancetype)sharedInstance {
    // The tip of the day code uses sizeThatFits:, which is only available in 10.10.
    // It also does a lot of other stuff that doesn't work on older versions for annoying and
    // complex reasons. In the interest of getting this out in the world quickly I'm going to
    // limit the feature's availability to 10.10 and up because it's not critical. If it's
    // worthwhile I can always make a simpler version for users on older OS versions. Over 80%
    // of users on 2.1.1 are running 10.10.
    if (![[NSControl class] instancesRespondToSelector:@selector(sizeThatFits:)]) {
        return nil;
    }
    if ([[NSApplication sharedApplication] isRunningUnitTests]) {
        return nil;
    }
    static id instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        self.tips = [iTermTipData allTips];
    }
    return self;
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)startWithPermissionPromptAllowed:(BOOL)permissionPromptAllowed notBefore:(NSDate *)notBeforeDate {
    if (permissionPromptAllowed) {
        // This must be done before the delay. If it's called at the wrong time while a window is
        // becoming fullscreen, the app becomes unresponsive to mouse and keyboard events. Issue 4775.
        [self askForPermissionIfNeeded];
    } else if ([self willAskPermission]) {
        // We'll never be able to show a prompt.
        return;
    }

    // Wait until startup activity has settled down so there's enough CPU for the animation to
    // look good.
    NSTimeInterval delay = MAX(0, [notBeforeDate timeIntervalSinceNow]) + 1;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(),
                   ^{
                       [self tryToShowTip];

                       [[NSNotificationCenter defaultCenter] addObserver:self
                                                                selector:@selector(applicationDidBecomeActive:)
                                                                    name:NSApplicationDidBecomeActiveNotification
                                                                  object:nil];
                   });
}

- (BOOL)willAskPermission {
    if (![self haveAskedForPermission] &&
        ![[iTermUserDefaults userDefaults] boolForKey:kTipsDisabledKey]) {
        return YES;
    }
    return NO;
}

- (void)askForPermissionIfNeeded {
    if ([self willAskPermission]) {
        [self askForPermission];
    }
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    [self tryToShowTip];
}

- (BOOL)havePermission {
    return [[iTermUserDefaults userDefaults] boolForKey:kPermissionToShowTip];
}

- (BOOL)haveAskedForPermission {
    return [[iTermUserDefaults userDefaults] objectForKey:kPermissionToShowTip] != nil;
}

- (void)askForPermission {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedStringWithDefaultValue(@"TipController.PermissionMessage", nil, [NSBundle mainBundle], @"See Tips of the Day?", @"Alert title asking permission to show Tip of the Day messages.");
    alert.informativeText = NSLocalizedStringWithDefaultValue(@"TipController.PermissionInformative", nil, [NSBundle mainBundle], @"iTerm2 can show you a Tip of the Day message to help you learn about its many features. Are you interested?", @"Explanatory text for the alert asking permission to show Tip of the Day messages.");
    [alert addButtonWithTitle:iTermLocalizedYes()];
    [alert addButtonWithTitle:iTermLocalizedNo()];
    BOOL havePermission = ([alert runModal] == NSAlertFirstButtonReturn);
    [[iTermUserDefaults userDefaults] setBool:havePermission forKey:kPermissionToShowTip];
}

- (void)tryToShowTip {
#if ALWAYS_SHOW_TIP
    [self showTipForKey:[[self.tips.allKeys sortedArrayUsingSelector:@selector(compare:)] firstObject]];
    return;
#endif
    if (![self havePermission]) {
        return;
    }
    if ([[iTermUserDefaults userDefaults] boolForKey:kTipsDisabledKey]) {
        return;
    }
    if (![[NSApplication sharedApplication] isActive]) {
        return;
    }
    if (_showingTip || [self haveShownTipRecently]) {
        [self performSelector:@selector(tryToShowTip) withObject:nil afterDelay:[self timeBetweenTips]];
        return;
    }
    NSString *nextTipKey = [self nextTipKey];
    if (nextTipKey) {
        [self showTipForKey:nextTipKey];
        [self performSelector:@selector(tryToShowTip) withObject:nil afterDelay:[self timeBetweenTips]];
    }
}

- (void)showTip {
    if (_showingTip) {
        return;
    }

    // Try to show the last-seen tip.
    NSArray *unshowableTips = [[iTermUserDefaults userDefaults] objectForKey:kUnshowableTipsKey];
    NSString *key = [iTermAITips lastSeenTipKeyInKeys:unshowableTips ?: @[]
                                        availableKeys:[self sortedTipKeys]];
    if (!key) {
        // You've never seen one that may be shown? Then show the first one.
        key = [self nextTipKey];
    }
    if (key) {  // Key should always be non-nil, but better be safe.
        [self showTipForKey:key];
    }
}

- (BOOL)haveShownTipRecently {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSTimeInterval previous = [[iTermUserDefaults userDefaults] doubleForKey:kLastTipTimeKey];
    return (now - previous) < [self timeBetweenTips];
}

// Keys of the tips that may be shown, in order.
- (NSArray<NSString *> *)sortedTipKeys {
    return [iTermAITips tipKeysFromKeys:[[_tips allKeys] sortedArrayUsingSelector:@selector(compare:)]
                              aiAllowed:[iTermAdvancedSettingsModel generativeAIAllowed]];
}

- (NSString *)nextTipKey {
    return [self tipKeyAfter:nil respectUnshowable:YES];
}

- (NSString *)tipKeyAfter:(NSString *)prev respectUnshowable:(BOOL)respectUnshowable {
    NSArray *unshowableTips = [[iTermUserDefaults userDefaults] objectForKey:kUnshowableTipsKey];
#if ALWAYS_SHOW_TIP
    unshowableTips = @[];
#endif
    if (!respectUnshowable) {
        unshowableTips = @[];
    }
    for (NSString *tipKey in [self sortedTipKeys]) {
        if ([unshowableTips containsObject:tipKey]) {
            continue;
        }
        if (!prev) {
            return tipKey;
        }
        if ([tipKey compare:prev] == NSOrderedDescending) {
            return tipKey;
        }
    }
    return nil;
}

- (NSString *)tipKeyBefore:(NSString *)successor {
    return [iTermAITips tipKeyBefore:successor inKeys:[self sortedTipKeys]];
}

- (void)showTipForKey:(NSString *)tipKey {
    NSDictionary *tipDictionary = _tips[tipKey];
    [self willShowTipWithIdentifier:tipKey];
    iTermTip *tip = [[iTermTip alloc] initWithDictionary:tipDictionary
                                              identifier:tipKey];
    _currentTipWindowController = [[iTermTipWindowController alloc] initWithTip:tip];
    _currentTipWindowController.delegate = self;
    // Cause it to load and become visible.
    [_currentTipWindowController showTipWindow];
}

- (void)willShowTipWithIdentifier:(NSString *)tipKey {
    _showingTip = YES;
    [[iTermUserDefaults userDefaults] setDouble:[NSDate timeIntervalSinceReferenceDate]
                                              forKey:kLastTipTimeKey];
    self.currentTipName = tipKey;
}

- (void)doNotShowCurrentTipAgain {
    NSArray *unshowableTips = [[iTermUserDefaults userDefaults] objectForKey:kUnshowableTipsKey];
    if (!unshowableTips) {
        unshowableTips = @[];
    }
    // Remove duplicates
    unshowableTips = [[NSSet setWithArray:unshowableTips] allObjects];
    // And append the last one because we use it to decide which tip to show next.
    unshowableTips = [unshowableTips arrayByAddingObject:_currentTipName];
    [[iTermUserDefaults userDefaults] setObject:unshowableTips forKey:kUnshowableTipsKey];
}

#pragma mark - iTermTipWindowDelegate

- (void)tipWindowDismissed {
    _showingTip = NO;
    [self doNotShowCurrentTipAgain];
    _currentTipWindowController = nil;
}

- (void)tipWindowPostponed {
    _showingTip = NO;
    _currentTipWindowController = nil;
}

- (void)tipWindowRequestsDisable {
    [[iTermUserDefaults userDefaults] setBool:YES forKey:kTipsDisabledKey];
    _showingTip = NO;
    _currentTipWindowController = nil;
}

- (void)tipWindowRequestsEnable {
    [[iTermUserDefaults userDefaults] setBool:NO forKey:kTipsDisabledKey];
}

- (BOOL)tipWindowTipsAreDisabled {
    return [[iTermUserDefaults userDefaults] boolForKey:kTipsDisabledKey];
}

- (iTermTip *)tipWindowTipAfterTipWithIdentifier:(NSString *)previousId {
    NSString *identifier = [self tipKeyAfter:previousId respectUnshowable:NO];
    if (!identifier) {
        return nil;
    } else {
        return [[iTermTip alloc] initWithDictionary:_tips[identifier]
                                          identifier:identifier];
    }
}

- (iTermTip *)tipWindowTipBeforeTipWithIdentifier:(NSString *)previousId {
    NSString *identifier = [self tipKeyBefore:previousId];
    if (!identifier) {
        return nil;
    } else {
        return [[iTermTip alloc] initWithDictionary:_tips[identifier]
                                          identifier:identifier];
    }
}

- (void)tipWindowWillShowTipWithIdentifier:(NSString *)identifier {
    [self doNotShowCurrentTipAgain];
    [self willShowTipWithIdentifier:identifier];
}

- (NSTimeInterval)timeBetweenTips {
    return [iTermAdvancedSettingsModel timeBetweenTips];
}

- (BOOL)tipFrequencyIsHigh {
    return [self timeBetweenTips] <= kSecondsPerDay;
}

- (void)toggleTipFrequency {
    if ([self tipFrequencyIsHigh]) {
        [iTermAdvancedSettingsModel setTimeBetweenTips:kSecondsPerDay * 7];
    } else {
        [iTermAdvancedSettingsModel setTimeBetweenTips:kSecondsPerDay];
    }
}

@end
