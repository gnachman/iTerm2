//
//  iTermTouchbarMappings.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/21/20.
//

#import "iTermTouchbarMappings.h"

#import "ITAddressBookMgr.h"
#import "NSArray+iTerm.h"
#import "iTermKeyBindingAction.h"
#import "iTermKeystroke.h"
#import "iTermUserDefaults.h"
#import "iTermStrictWarnings.h"

static NSDictionary<NSString *, NSDictionary *> *gTouchBarMappings;

@implementation iTermTouchbarMappings

+ (NSArray<iTermTouchbarItem *> *)sortedTouchbarItemsInDictionary:(NSDictionary<NSString *, NSDictionary *> *)dict {
    NSArray<NSString *> *keys = dict.allKeys;
    keys = [keys sortedArrayUsingComparator:^NSComparisonResult(NSString *_Nonnull key1, NSString *_Nonnull key2) {
        // The keys come from the dictionary's own -allKeys, so each value exists.
        NSString *desc1 = [[iTermKeyBindingAction withDictionary:(NSDictionary * _Nonnull)dict[key1]] label];
        NSString *desc2 = [[iTermKeyBindingAction withDictionary:(NSDictionary * _Nonnull)dict[key2]] label];
        return [desc1 compare:desc2];
    }];
    return [keys mapWithBlock:^id(NSString *anObject) {
        return [[iTermTouchbarItem alloc] initWithIdentifier:anObject];
    }];
}

+ (void)removeTouchbarItem:(iTermTouchbarItem *)item {
    NSDictionary *dict = [self globalTouchBarMap];
    dict = [self dictionaryByRemovingTouchbarItem:item fromDictionary:dict];
    [self setGlobalTouchBarMap:dict];
}

+ (void)updateDictionary:(NSMutableDictionary *)dict
         forTouchbarItem:(iTermTouchbarItem *)touchbarItem
                  action:(iTermKeyBindingAction *)keyBindingAction {
    dict[touchbarItem.identifier] = keyBindingAction.dictionaryValue;
}

+ (void)loadGlobalTouchBarMap {
    gTouchBarMappings = [[iTermUserDefaults userDefaults] objectForKey:@"GlobalTouchBarMap"];
    if (!gTouchBarMappings) {
        NSString *plistFile = [[NSBundle bundleForClass: [self class]] pathForResource:@"DefaultGlobalTouchBarMap" ofType:@"plist"];
        // plistFile is nil when the bundle lacks the resource (a test
        // bundle, for example). -dictionaryWithContentsOfFile: is declared
        // nonnull and returns nil for nil.
        NSDictionary *defaultMappings = plistFile ? [NSDictionary dictionaryWithContentsOfFile:plistFile] : nil;
        gTouchBarMappings = defaultMappings ?: @{};
    }
}

+ (NSDictionary *)globalTouchBarMap {
    if (!gTouchBarMappings) {
        [self loadGlobalTouchBarMap];
    }
    return gTouchBarMappings;
}

+ (void)setGlobalTouchBarMap:(NSDictionary *)src {
    gTouchBarMappings = [src copy];
    [[iTermUserDefaults userDefaults] setObject:gTouchBarMappings forKey:@"GlobalTouchBarMap"];
}

+ (NSDictionary *)dictionaryByRemovingTouchbarItem:(iTermTouchbarItem *)item
                                    fromDictionary:(NSDictionary *)dictionary {
    NSMutableDictionary *temp = [dictionary mutableCopy];
    id key = [item keyInDictionary:dictionary];
    if (!key) {
        return dictionary;
    }
    [temp removeObjectForKey:key];
    return temp;
}

@end
