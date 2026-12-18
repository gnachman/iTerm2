//
//  iTermRestorableStateDriver.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/28/20.
//

#import "iTermRestorableStateDriver.h"

#import "DebugLogging.h"
#import "NSArray+iTerm.h"
#import "PTYWindow.h"
#import "iTermUserDefaults.h"
#import "iTermWarning.h"

static NSString *const iTermRestorableStateControllerUserDefaultsKeyCount = @"NoSyncRestoreWindowsCount";

@implementation iTermRestorableStateDriver {
    BOOL _saving;
}

#pragma mark - Save

- (void)save {
    assert([NSThread isMainThread]);
    [self saveSynchronously:NO];
}

- (void)saveSynchronously {
    assert([NSThread isMainThread]);
    [self saveSynchronously:YES];
}

- (void)saveSynchronously:(BOOL)sync {
    assert([NSThread isMainThread]);
    DLog(@"save sync=%@ saver=%@", @(sync), _saver);
    if (_saving) {
        RLog(@"Currently saving. Set needsSave.");
        _needsSave = YES;
        return;
    }
    __weak __typeof(self) weakSelf = self;
    const BOOL saved = [_saver saveSynchronously:sync withCompletion:^(BOOL needsAnotherSave) {
        [weakSelf didSaveNeedingAnotherSave:needsAnotherSave];
    }];
    // Do this after saveSynchronously:withCompletion:. It guarantees not to run its completion block
    // synchronously. It could fail if it was already busy saving, in which case we don't want
    // to reset _needsSave. Considering it is busy, the other guy will eventually finish and cause
    // didSave to be called, and it will try again.
    _needsSave = !saved;
}

// Main queue
- (void)didSaveNeedingAnotherSave:(BOOL)needsAnotherSave {
    if (needsAnotherSave) {
        RLog(@"Saver asked for another save");
        _needsSave = YES;
    }
    [self didSave];
}

// Main queue
- (void)didSave {
    assert([NSThread isMainThread]);
    DLog(@"didSave");
    _saving = NO;
    if (_needsSave) {
        DLog(@"needsSave was YES");
        [self save];
    }
}

#pragma mark - Restore

- (void)restoreWithSystemCallbacks:(NSMutableDictionary<NSString *, void (^)(NSWindow *, NSError *)> *)callbacks
                             ready:(void (^)(void))ready
                        completion:(void (^)(void))completion {
    DLog(@"restoreWindows");
    if (!self.restorer) {
        RLog(@"Have no restorer.");
        ready();
        completion();
        return;
    }
    __weak __typeof(self) weakSelf = self;
    DLog(@"Loading restorable state index…");
    [self.restorer loadRestorableStateIndexWithCompletion:^(id<iTermRestorableStateIndex> index) {
        [weakSelf restoreWithIndex:index callbacks:callbacks ready:ready completion:completion];
    }];
}

- (void)restoreWithIndex:(id<iTermRestorableStateIndex>)index
               callbacks:(NSMutableDictionary<NSString *, void (^)(NSWindow *, NSError *)> *)callbacks
                   ready:(void (^)(void))ready
              completion:(void (^)(void))completion {
    DLog(@"Have an index. Proceeding to restore windows.");
    const NSInteger count = [[iTermUserDefaults userDefaults] integerForKey:iTermRestorableStateControllerUserDefaultsKeyCount];
    if (count > 1) {
        const iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"RestorableState.RestoreWindowsMessage", nil, [NSBundle mainBundle], @"Some windows had trouble restoring last time iTerm2 launched. Try again?", @"Warning asking whether to retry restoring windows after a failure.")
                                   actions:@[ iTermLocalizedOK(), iTermLocalizedCancel() ]
                                 accessory:nil
                                identifier:@"RestoreWindows"
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"RestorableState.RestoreWindowsHeading", nil, [NSBundle mainBundle], @"Restore Windows?", @"Heading of a warning asking whether to restore windows.")
                                    window:nil];
        if (selection == kiTermWarningSelection1) {
            [index restorableStateIndexUnlink];
            [[iTermUserDefaults userDefaults] setInteger:0
                                                       forKey:iTermRestorableStateControllerUserDefaultsKeyCount];
            RLog(@"Ready after warning");
            ready();
            completion();
            return;
        }
    }
    [[iTermUserDefaults userDefaults] setInteger:count + 1
                                               forKey:iTermRestorableStateControllerUserDefaultsKeyCount];
    DLog(@"set restoring to YES");
    _restoring = YES;
    [self reallyRestoreWindows:index callbacks:callbacks withCompletion:^{
        [self didRestoreFromIndex:index];
        completion();
    }];
    DLog(@"Ready - normal case");
    ready();
}

// Main queue
- (void)didRestoreFromIndex:(id<iTermRestorableStateIndex>)index {
    DLog(@"set restoring to NO");
    _restoring = NO;
    [[iTermUserDefaults userDefaults] setInteger:0
                                               forKey:iTermRestorableStateControllerUserDefaultsKeyCount];
    [index restorableStateIndexUnlink];
}

// Main queue
- (void)reallyRestoreWindows:(id<iTermRestorableStateIndex>)index
                   callbacks:(NSMutableDictionary<NSString *, void (^)(NSWindow *, NSError *)> *)callbacks
              withCompletion:(void (^)(void))completion {
    [self.restorer restoreApplicationState];

    const NSInteger count = [index restorableStateIndexNumberOfWindows];

    // When all windows have finished being restored, mark the restoration as a success.
    dispatch_group_t group = dispatch_group_create();
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            for (NSInteger i = 0; i < count; i++) {
                [[index restorableStateRecordAtIndex:i] didFinishRestoring];
            }
            completion();
        });
    });
    RLog(@"Restoring from index:\n%@", index);
    for (NSInteger i = 0; i < count; i++) {
        DLog(@"driver: restore window number %@", @(i));
        _numberOfWindowsRestored += 1;
        dispatch_group_enter(group);
        [self.restorer restoreWindowWithRecord:[index restorableStateRecordAtIndex:i]
                                    completion:^(NSString *windowIdentifier, NSWindow *window) {
            RLog(@"driver: restoration of window number %@ with identifier %@ finished", @(i), windowIdentifier);
            if (windowIdentifier) {
                void (^callback)(NSWindow *, NSError *) = callbacks[windowIdentifier];
                if (callback) {
                    DLog(@"Restorable state driver: Invoke callback callback with window %@", window);
                    [callbacks removeObjectForKey:windowIdentifier];
                    id<PTYWindow> ptyWindow = nil;
                    if ([window conformsToProtocol:@protocol(PTYWindow)]) {
                        ptyWindow = (id<PTYWindow>)window;
                    }
                    const BOOL saved = ptyWindow.it_preventFrameChange;
                    if (!(window.styleMask & NSWindowStyleMaskFullScreen)) {
                        ptyWindow.it_preventFrameChange = YES;
                    }
                    callback(window, nil);
                    ptyWindow.it_preventFrameChange = saved;

                    DLog(@"Restorable state driver: Returned from callback callback with window %@", window);
                } else {
                    DLog(@"No callback");
                }
            }
            dispatch_group_leave(group);
        }];
    }
}

#pragma mark - Erase

- (void)eraseSynchronously:(BOOL)sync {
    [self.restorer eraseStateRestorationDataSynchronously:sync];
}

@end
