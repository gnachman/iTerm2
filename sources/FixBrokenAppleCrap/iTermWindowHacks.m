//
//  iTermWindowHacks.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/21/18.
//

#import "iTermWindowHacks.h"

#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>

@implementation iTermWindowHacks

typedef struct {
    // The process identifiers of the running Character Viewer.
    __unsafe_unretained NSSet<NSNumber *> *viewerProcessIdentifiers;
    BOOL found;
} iTermCharacterPanelSearch;

void WindowListApplierFunction(const void *inputDictionary, void *context) {
    NSDictionary *entry = (__bridge NSDictionary*)inputDictionary;
    iTermCharacterPanelSearch *search = (iTermCharacterPanelSearch *)context;
    NSNumber *owner = entry[(NSString *)kCGWindowOwnerPID];
    NSString *name = entry[(NSString *)kCGWindowOwnerName];
    // The owner's name is translated, so it finds the viewer only when macOS is in English. It is
    // checked as well in case the viewer has another bundle identifier in some version of macOS.
    // If the Character Viewer owns more than one window, the last one decides.
    if ((owner != nil && [search->viewerProcessIdentifiers containsObject:owner]) ||
        [name isEqualToString:@"Emoji & Symbols"]) {
        NSNumber *level = entry[(NSString *)kCGWindowLayer];
        int n = level.intValue;
        // The panel is on window layer 20 while it is open.
        search->found = (n == 20);
    }
}

+ (NSSet<NSNumber *> *)characterViewerProcessIdentifiers {
    NSMutableSet<NSNumber *> *result = [NSMutableSet set];
    for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.CharacterPaletteIM"]) {
        [result addObject:@(app.processIdentifier)];
    }
    return result;
}

+ (BOOL)isCharacterPanelOpen {
    CGWindowListOption listOptions;
    listOptions = kCGWindowListOptionOnScreenOnly;
    NSSet<NSNumber *> *viewers = [self characterViewerProcessIdentifiers];
    iTermCharacterPanelSearch search = { .viewerProcessIdentifiers = viewers, .found = NO };
    CFArrayRef windowList = CGWindowListCopyWindowInfo(listOptions, kCGNullWindowID);
    CFArrayApplyFunction(windowList,
                         CFRangeMake(0,
                                     CFArrayGetCount(windowList)),
                         &WindowListApplierFunction,
                         (void *)&search);
    CFRelease(windowList);
    return search.found;
}

+ (void)pollForCharacterPanelToOpenOrCloseWithCompletion:(BOOL (^)(BOOL))block {
    [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer * _Nonnull timer) {
        if (!block([self isCharacterPanelOpen])) {
            [timer invalidate];
        }
    }];
}

@end
