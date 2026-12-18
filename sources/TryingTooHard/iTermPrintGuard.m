//
//  iTermPrintGuard.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/22/19.
//

#import "iTermPrintGuard.h"

#import "NSDate+iTerm.h"
#import "ITAddressBookMgr.h"
#import "iTermProfilePreferences.h"
#import "iTermWarning.h"

NS_ASSUME_NONNULL_BEGIN

@interface iTermPrintGuard ()

// Returns the current time, in seconds, from a clock that does not advance
// while the machine sleeps (+[NSDate it_timeSinceBoot]). Print attempts are compared
// with this clock to decide whether printing is happening too often. Tests
// replace it to choose the times.
@property (nonatomic, copy) NSTimeInterval (^clock)(void);

// Runs a block on the main queue after a delay given in nanoseconds. It is
// used to re-enable printing after it was disabled temporarily. Tests replace
// it to capture the block instead of waiting.
@property (nonatomic, copy) void (^scheduleAfterDelay)(int64_t nanoseconds, dispatch_block_t block);

@end

NS_ASSUME_NONNULL_END

@implementation iTermPrintGuard {
    NSTimeInterval _lastPrintingAttempt;
    BOOL _printingDisabled;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _clock = ^NSTimeInterval{
            return [NSDate it_timeSinceBoot];
        };
        _scheduleAfterDelay = ^(int64_t nanoseconds, dispatch_block_t block) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, nanoseconds), dispatch_get_main_queue(), block);
        };
    }
    return self;
}

- (BOOL)haveTriedToPrintRecently {
    const NSTimeInterval now = self.clock();
    const NSTimeInterval last = _lastPrintingAttempt;
    _lastPrintingAttempt = now;
    return now - last < 30;
}

- (BOOL)shouldPrintWithProfile:(Profile *)profile
                      inWindow:(NSWindow *)window
                     willPrint:(BOOL)willPrint {
    if (_printingDisabled) {
        return NO;
    }
    const BOOL okByProfile = ![[profile objectForKey:KEY_DISABLE_PRINTING] boolValue];
    if (!okByProfile) {
        return NO;
    }
    if (willPrint && [self haveTriedToPrintRecently]) {
        iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"PrintGuard.AllowPrintingMessage", nil, [NSBundle mainBundle], @"There's a lot of printing going on. Want to keep allowing it?", @"Warning asking whether to keep allowing frequent printing.")
                                   actions:@[ NSLocalizedStringWithDefaultValue(@"PrintGuard.Allow", nil, [NSBundle mainBundle], @"Allow", @"Button to allow printing."), NSLocalizedStringWithDefaultValue(@"PrintGuard.DisableTemporarily", nil, [NSBundle mainBundle], @"Disable Temporarily", @"Button to temporarily disable printing."), NSLocalizedStringWithDefaultValue(@"PrintGuard.DisablePermanently", nil, [NSBundle mainBundle], @"Disable Permanently", @"Button to permanently disable printing.") ]
                                 accessory:nil
                                identifier:@"NoSyncAllowPrinting"
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"PrintGuard.AllowPrintingHeading", nil, [NSBundle mainBundle], @"Allow Printing?", @"Heading of a warning asking whether to allow frequent printing.")
                                    window:window];
        switch (selection) {
            case kiTermWarningSelection0:
                break;
            case kiTermWarningSelection1: {
                _printingDisabled = YES;
                __weak __typeof(self) weakSelf = self;
                self.scheduleAfterDelay((int64_t)(5 * 60 * NSEC_PER_SEC), ^{
                    [weakSelf reenable];
                });
                return NO;
            }
            case kiTermWarningSelection2: {
                _printingDisabled = YES;
                NSString *guid = profile[KEY_ORIGINAL_GUID] ?: profile[KEY_GUID];
                Profile *profile = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
                // The shared profile model has no profile with this GUID when
                // the session's profile was deleted after the session started,
                // or when the session was restored from an arrangement whose
                // profile no longer exists. Printing stays disabled for this
                // session, but there is no stored profile to change.
                if (profile) {
                    [iTermProfilePreferences setBool:YES forKey:KEY_DISABLE_PRINTING inProfile:profile model:[ProfileModel sharedInstance]];
                }
                return NO;
            }
            default:
                break;
        }
    }
    return YES;
}

- (void)reenable {
    _printingDisabled = NO;
}

@end
